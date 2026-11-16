-- QuestMobMarker
-- Shows a quest icon above enemy nameplates for mobs you need for a quest
-- (kill objective or quest item drop).

local ADDON_NAME = ...
local QMM = {}
_G.QuestMobMarker = QMM

local ICON_TEXTURE = "Interface\\GossipFrame\\AvailableQuestIcon"
local PREFIX = "|cffffd100QuestMobMarker:|r "

if not (C_NamePlate and C_NamePlate.GetNamePlateForUnit) then
	print(PREFIX .. "this client has no nameplate API (needs Classic Era 1.14+, Cata/MoP Classic or Retail). Addon disabled.")
	return
end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
local defaults = {
	showIcons  = true,
	size       = 32,
	alpha      = 1,
	yOffset    = 4,
	avoidAuras = true,
}

local function CopyDefaults(src, dst)
	for k, v in pairs(src) do
		if type(v) == "table" then
			if type(dst[k]) ~= "table" then dst[k] = {} end
			CopyDefaults(v, dst[k])
		elseif dst[k] == nil then
			dst[k] = v
		end
	end
end

local db
local function Msg(text) print(PREFIX .. text) end

---------------------------------------------------------------------------
-- Text helpers
---------------------------------------------------------------------------
local function Clean(s)
	s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	s = s:gsub("•", ""):gsub("●", "")
	s = s:gsub("^[%s%-%*]+", ""):gsub("%s+$", "")
	return s
end

-- In combat the unit tooltip gains a "40% Threat" line, which the percent
-- pattern below would otherwise read as an unfinished quest objective.
local THREAT_PATTERN = "^%d+%% Threat$"
if type(THREAT_TOOLTIP) == "string" then
	THREAT_PATTERN = "^" .. THREAT_TOOLTIP:gsub("([%(%)%.%[%]%*%+%-%?%^%$])", "%%%1"):gsub("%%d", "%%d+") .. "$"
end
local function IsThreatLine(s)
	return s:match(THREAT_PATTERN) ~= nil or s:match("^%d+%% Threat$") ~= nil
end

-- Returns name, current, max for an objective line (or nil)
local function ParseObjective(text)
	local s = Clean(text)
	if IsThreatLine(s) then return nil end
	-- "3/8 Kobold Worker slain"
	local cur, max, name = s:match("^(%d+)%s*/%s*(%d+)%s+(.+)$")
	if cur then return name, tonumber(cur), tonumber(max) end
	-- "Kobold Worker slain: 3/8"
	name, cur, max = s:match("^(.-):?%s*(%d+)%s*/%s*(%d+)$")
	if cur and name and name ~= "" then return name, tonumber(cur), tonumber(max) end
	-- progress bar style "Escort: (45%)"
	if s:find("%%") then
		local p = s:match("(%d+)%%")
		if p then
			local n = s:gsub("%(?%d+%%%)?", "")
			n = n:gsub("^[:%s]+", ""):gsub("[:%s]+$", "")
			if n ~= "" then return n, tonumber(p), 100 end
		end
	end
	return nil
end

---------------------------------------------------------------------------
-- Tooltip scanning (is this unit needed for one of my quests?)
---------------------------------------------------------------------------
local tip = CreateFrame("GameTooltip", "QMMScanTooltip", UIParent, "GameTooltipTemplate")
local myName
local groupNames = {}

local function BuildGroupNames()
	wipe(groupNames)
	if IsInGroup and IsInGroup() then
		local prefix, n
		if IsInRaid and IsInRaid() then
			prefix, n = "raid", GetNumGroupMembers()
		else
			prefix, n = "party", GetNumSubgroupMembers and GetNumSubgroupMembers() or 4
		end
		for i = 1, n do
			local nm = UnitName(prefix .. i)
			if nm and nm ~= myName then groupNames[nm] = true end
		end
	end
end

local function GetTooltipLines(unit)
	local out = {}
	-- Modern API (Retail / WoW Forever)
	if C_TooltipInfo and C_TooltipInfo.GetUnit then
		local data = C_TooltipInfo.GetUnit(unit)
		if data and data.lines then
			if TooltipUtil and TooltipUtil.SurfaceArgs then TooltipUtil.SurfaceArgs(data) end
			local threatType = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.UnitThreat
			for _, line in ipairs(data.lines) do
				if TooltipUtil and TooltipUtil.SurfaceArgs then TooltipUtil.SurfaceArgs(line) end
				if threatType and line.type == threatType then
					out[#out + 1] = ""  -- keep line numbering, drop the threat text
				else
					out[#out + 1] = line.leftText or ""
				end
			end
			if #out > 0 then return out end
		end
	end
	-- Fallback: hidden tooltip
	tip:SetOwner(UIParent, "ANCHOR_NONE")
	tip:ClearLines()
	tip:SetUnit(unit)
	for i = 1, tip:NumLines() do
		local fs = _G["QMMScanTooltipTextLeft" .. i]
		out[#out + 1] = (fs and fs:GetText()) or ""
	end
	return out
end
QMM.GetTooltipLines = GetTooltipLines

-- In a group, the tooltip lists each member's progress under their name;
-- only objectives under my own name (or before any name) count.
local function ScanTooltip(unit)
	local lines = GetTooltipLines(unit)
	local mine = true
	for i = 2, #lines do
		local text = lines[i]
		if text and text ~= "" then
			local clean = Clean(text)
			if clean == myName then
				mine = true
			elseif groupNames[clean] then
				mine = false
			elseif mine then
				local name, cur, max = ParseObjective(clean)
				if name and cur < max then return true end
			end
		end
	end
	return false
end

---------------------------------------------------------------------------
-- Icons on nameplates
---------------------------------------------------------------------------
local active  = {}  -- unit token -> { plate=, icon=, quest= }
local iconFor = {}  -- plate -> icon frame

local function GetIcon(plate)
	local f = iconFor[plate]
	if not f then
		f = CreateFrame("Frame", nil, plate)
		f:SetFrameStrata("HIGH")
		f.tex = f:CreateTexture(nil, "ARTWORK")
		f.tex:SetAllPoints()
		f.tex:SetTexture(ICON_TEXTURE)
		iconFor[plate] = f
	end
	f:SetSize(db.size, db.size)
	f:SetAlpha(db.alpha)
	return f
end

-- Nameplate frames are "restricted" on WoW Forever: addons cannot measure them
-- (GetTop/GetHeight fail). Anchoring to them still works, so instead of measuring we
-- anchor the icon to the TOP of the aura frame (which grows with your buff/debuff
-- settings), falling back to the name, health bar or the plate itself.
local function SafeShown(f)
	if not f or not f.IsShown then return false end
	local ok, r = pcall(f.IsShown, f)
	return ok and r and true or false
end

local function FindAnchor(plate)
	local uf = plate.UnitFrame
	if uf then
		if db.avoidAuras then
			for _, k in ipairs({ "AurasFrame", "BuffFrame", "aurasFrame", "buffFrame" }) do
				local f = uf[k]
				if type(f) == "table" and SafeShown(f) then return f end
			end
			for k, v in pairs(uf) do
				if type(k) == "string" and type(v) == "table" and v.GetChildren then
					local lk = k:lower()
					if (lk:find("aura") or lk:find("buff")) and SafeShown(v) then return v end
				end
			end
		end
		for _, k in ipairs({ "name", "Name", "HealthBarsContainer", "healthBar", "healthbar" }) do
			local f = uf[k]
			if type(f) == "table" and SafeShown(f) then return f end
		end
	end
	return plate
end

local function LayoutIcon(d)
	local plate, icon = d.plate, d.icon
	if not (plate and icon) then return end
	local anchor = FindAnchor(plate)
	local y = db.yOffset
	if d.anchor ~= anchor or d.lastOff ~= y then
		icon:ClearAllPoints()
		icon:SetPoint("BOTTOM", anchor, "TOP", 0, y)
		d.anchor, d.lastOff = anchor, y
	end
end

local function RefreshIcon(d)
	if db.showIcons and d.quest then
		if not d.icon then d.icon = GetIcon(d.plate) end
		d.icon:Show()
		local ok, err = pcall(LayoutIcon, d)
		if not ok then QMM.lastErr = "layout: " .. tostring(err) end
	elseif d.icon then
		d.icon:Hide()
	end
end

local function ScanUnitInner(unit)
	local d = active[unit]
	if not d then return end
	local isQuest = false
	if UnitExists(unit) and UnitCanAttack("player", unit) and not UnitIsDead(unit) and not UnitIsPlayer(unit) then
		local ok, res = pcall(ScanTooltip, unit)
		if ok then
			isQuest = res
		else
			QMM.lastErr = "tooltip scan: " .. tostring(res)
		end
		-- Fallback: ask the game directly whether this unit relates to one of my quests
		if not isQuest and C_QuestLog and C_QuestLog.UnitIsRelatedToActiveQuest then
			local ok2, rel = pcall(C_QuestLog.UnitIsRelatedToActiveQuest, unit)
			if ok2 and rel then isQuest = true end
		end
	end
	d.quest = isQuest
	RefreshIcon(d)
end

local function ScanUnit(unit)
	local ok, err = pcall(ScanUnitInner, unit)
	if not ok then QMM.lastErr = "scan: " .. tostring(err) end
end

function QMM.ApplyStyle()
	for _, f in pairs(iconFor) do
		f:SetSize(db.size, db.size)
		f:SetAlpha(db.alpha)
	end
	for _, d in pairs(active) do
		d.lastOff, d.anchor = nil, nil
		RefreshIcon(d)
	end
end

---------------------------------------------------------------------------
-- Options panel
---------------------------------------------------------------------------
local widgets = {}

local function BuildOptions()
	local panel = CreateFrame("Frame")
	panel.name = "QuestMobMarker"

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("QuestMobMarker")

	local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
	sub:SetWidth(520)
	sub:SetJustifyH("LEFT")
	sub:SetText("Shows a quest icon above enemy nameplates for mobs you still need for a quest. Icons only appear where nameplates are shown. /qmm help lists slash commands.")

	local function MakeCheck(label, x, y, get, set)
		local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
		cb:SetPoint("TOPLEFT", x, y)
		local t = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		t:SetPoint("LEFT", cb, "RIGHT", 2, 0)
		t:SetText(label)
		cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
		cb.Refresh = function() cb:SetChecked(get()) end
		widgets[#widgets + 1] = cb
		return cb
	end

	local function MakeSlider(label, x, y, minV, maxV, step, key, fmt, onChange)
		local lbl = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
		lbl:SetPoint("TOPLEFT", x, y)
		lbl:SetText(label)
		local s = CreateFrame("Slider", nil, panel)
		s:SetOrientation("HORIZONTAL")
		s:SetSize(220, 16)
		s:SetPoint("TOPLEFT", lbl, "BOTTOMLEFT", 0, -8)
		local track = s:CreateTexture(nil, "BACKGROUND")
		track:SetColorTexture(0.25, 0.25, 0.25, 0.9)
		track:SetPoint("LEFT")
		track:SetPoint("RIGHT")
		track:SetHeight(4)
		s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
		s:SetMinMaxValues(minV, maxV)
		s:SetValueStep(step)
		if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
		local val = s:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		val:SetPoint("LEFT", s, "RIGHT", 10, 0)
		s.Refresh = function()
			s.updating = true
			s:SetValue(db[key])
			val:SetText(string.format(fmt, db[key]))
			s.updating = false
		end
		s:SetScript("OnValueChanged", function(self, v)
			if self.updating then return end
			v = math.floor(v / step + 0.5) * step
			db[key] = v
			val:SetText(string.format(fmt, v))
			if onChange then onChange() end
		end)
		widgets[#widgets + 1] = s
		return s
	end

	-- Preview
	local preview = panel:CreateTexture(nil, "ARTWORK")
	preview:SetTexture(ICON_TEXTURE)
	preview:SetPoint("TOPLEFT", 400, -130)
	local previewLbl = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	previewLbl:SetPoint("TOP", preview, "BOTTOM", 0, -4)
	previewLbl:SetText("Preview")
	local function UpdatePreview()
		preview:SetSize(db.size, db.size)
		preview:SetAlpha(db.alpha)
	end
	widgets[#widgets + 1] = { Refresh = UpdatePreview }

	local function Style() QMM.ApplyStyle(); UpdatePreview() end

	MakeCheck("Show quest icons above enemies", 16, -80,
		function() return db.showIcons end,
		function(v) db.showIcons = v; QMM.ApplyStyle() end)
	MakeSlider("Icon size", 20, -125, 12, 80, 1, "size", "%d px", Style)
	MakeSlider("Icon transparency (opacity)", 20, -175, 0.1, 1, 0.05, "alpha", "%.2f", Style)
	MakeSlider("Extra height above buffs/debuffs", 20, -225, -20, 60, 1, "yOffset", "%d", Style)

	MakeCheck("Keep icon above buffs/debuffs", 16, -258,
		function() return db.avoidAuras end,
		function(v) db.avoidAuras = v; QMM.ApplyStyle() end)

	function QMM.RefreshOptions()
		for _, w in ipairs(widgets) do w.Refresh() end
	end
	panel:SetScript("OnShow", QMM.RefreshOptions)
	QMM.RefreshOptions()

	if Settings and Settings.RegisterCanvasLayoutCategory then
		local cat = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
		Settings.RegisterAddOnCategory(cat)
		QMM.category = cat
	elseif InterfaceOptions_AddCategory then
		InterfaceOptions_AddCategory(panel)
	end
	QMM.panel = panel
end

local function OpenOptions()
	if Settings and Settings.OpenToCategory and QMM.category then
		local ok = pcall(Settings.OpenToCategory, QMM.category:GetID())
		if ok then return end
	end
	if InterfaceOptionsFrame_OpenToCategory and QMM.panel then
		InterfaceOptionsFrame_OpenToCategory(QMM.panel)
		InterfaceOptionsFrame_OpenToCategory(QMM.panel)
	end
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
SLASH_QUESTMOBMARKER1 = "/qmm"
SLASH_QUESTMOBMARKER2 = "/questmob"
SlashCmdList["QUESTMOBMARKER"] = function(msg)
	msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
	if msg == "debug" then
		local plates, qplates = 0, 0
		for _, d in pairs(active) do plates = plates + 1; if d.quest then qplates = qplates + 1 end end
		Msg("Interface " .. tostring((select(4, GetBuildInfo())))
			.. " | nameplate events: " .. tostring(QMM.addedCount or 0)
			.. " | plates tracked: " .. plates .. " | quest plates: " .. qplates)
		Msg("enemy nameplates CVar: " .. tostring(GetCVar and GetCVar("nameplateShowEnemies"))
			.. " | nameplate distance: " .. tostring(GetCVar and GetCVar("nameplateMaxDistance")))
		Msg("last error: " .. tostring(QMM.lastErr or "none"))
		if UnitExists("target") then
			local rel = "n/a"
			if C_QuestLog and C_QuestLog.UnitIsRelatedToActiveQuest then
				local ok, r = pcall(C_QuestLog.UnitIsRelatedToActiveQuest, "target")
				rel = ok and tostring(r) or ("error: " .. tostring(r))
			end
			Msg("target related to active quest (game says): " .. rel)
			local ok, lines = pcall(GetTooltipLines, "target")
			if ok then
				for i, t in ipairs(lines) do
					local ok2, name, cur, max = pcall(ParseObjective, t)
					Msg(i .. ": " .. tostring(t) .. ((ok2 and name) and ("   -> objective '" .. name .. "' " .. cur .. "/" .. max) or ""))
				end
			else
				Msg("Could not read target tooltip: " .. tostring(lines))
			end
		else
			Msg("Target a quest mob and run /qmm debug again to see how its tooltip is read.")
		end
	elseif msg == "help" or msg == "?" then
		Msg("/qmm  (options)  |  /qmm debug  |  /qmm help")
	else
		OpenOptions()
	end
end

---------------------------------------------------------------------------
-- Events / update loop
---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
QMM.frame = frame

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")

local function RegisterRuntimeEvents()
	frame:RegisterEvent("NAME_PLATE_UNIT_ADDED")
	frame:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
	frame:RegisterEvent("QUEST_LOG_UPDATE")
	frame:RegisterEvent("QUEST_ACCEPTED")
	frame:RegisterEvent("QUEST_REMOVED")
	frame:RegisterEvent("UNIT_QUEST_LOG_CHANGED")
	frame:RegisterEvent("GROUP_ROSTER_UPDATE")
end

local forceScan = false

frame:SetScript("OnEvent", function(self, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then
			QuestMobMarkerDB = QuestMobMarkerDB or {}
			CopyDefaults(defaults, QuestMobMarkerDB)
			db = QuestMobMarkerDB
		end
	elseif event == "PLAYER_LOGIN" then
		myName = UnitName("player")
		BuildOptions()
		RegisterRuntimeEvents()
		BuildGroupNames()
		Msg("loaded. Type /qmm for options.")
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		local plate = C_NamePlate.GetNamePlateForUnit(arg1)
		QMM.addedCount = (QMM.addedCount or 0) + 1
		if plate and not UnitIsUnit(arg1, "player") then
			active[arg1] = { plate = plate }
			ScanUnit(arg1)
		end
	elseif event == "NAME_PLATE_UNIT_REMOVED" then
		local d = active[arg1]
		if d and d.icon then d.icon:Hide() end
		active[arg1] = nil
	elseif event == "GROUP_ROSTER_UPDATE" then
		BuildGroupNames()
	elseif event == "UNIT_QUEST_LOG_CHANGED" then
		if arg1 == "player" then forceScan = true end
	else -- QUEST_LOG_UPDATE, QUEST_ACCEPTED, QUEST_REMOVED
		forceScan = true
	end
end)

local layoutAcc, scanAcc = 0, 0
frame:SetScript("OnUpdate", function(self, dt)
	if not db or not myName then return end
	layoutAcc = layoutAcc + dt
	scanAcc = scanAcc + dt

	if scanAcc >= 1 or (forceScan and scanAcc >= 0.3) then
		scanAcc, forceScan = 0, false
		for unit in pairs(active) do ScanUnit(unit) end
	end
	if layoutAcc >= 0.2 then
		layoutAcc = 0
		for _, d in pairs(active) do
			if d.icon and d.icon:IsShown() then
				local ok, err = pcall(LayoutIcon, d)
				if not ok then QMM.lastErr = "layout: " .. tostring(err) end
			end
		end
	end
end)
