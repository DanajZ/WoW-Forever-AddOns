-- QuestMobMarker
-- Shows a quest icon above enemy nameplates for mobs you need for a quest
-- (kill objective or quest item drop), plus an optional auto lock-on mode.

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
	showIcons   = true,
	size        = 32,
	alpha       = 1,
	yOffset     = 4,
	avoidAuras  = true,
	manageDist  = false,
	plateDist   = 60,
	autoTarget  = false,
	cooldown    = 3,
	range       = 40,
	skipMounted = true,
	tabLock     = true,
	showButton  = true,
	button      = { point = "CENTER", relPoint = "CENTER", x = 0, y = -180 },
	flagged     = {},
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

local function NormName(s)
	s = Clean(s):lower()
	s = s:gsub("^[:%s]+", ""):gsub("[:%s]+$", "")
	return s
end

-- Returns name, current, max for an objective line (or nil)
local function ParseObjective(text)
	local s = Clean(text)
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
-- Quest log cache
---------------------------------------------------------------------------
local entries  = {}  -- { key=, id=, title=, index= }
local titleKey = {}  -- normalized title -> quest key
local objKey   = {}  -- normalized objective name -> { [questKey]=true }
local questDirty = true

local function GetEntries()
	local list = {}
	if C_QuestLog and C_QuestLog.GetInfo and C_QuestLog.GetNumQuestLogEntries then
		for i = 1, C_QuestLog.GetNumQuestLogEntries() do
			local info = C_QuestLog.GetInfo(i)
			if info and not info.isHeader and info.title then
				list[#list + 1] = { id = info.questID, title = info.title, index = i }
			end
		end
	elseif GetNumQuestLogEntries and GetQuestLogTitle then
		local n = GetNumQuestLogEntries()
		for i = 1, n do
			local title, _, _, isHeader, _, _, _, questID = GetQuestLogTitle(i)
			if title and not isHeader then
				list[#list + 1] = { id = questID, title = title, index = i }
			end
		end
	end
	return list
end

local function RebuildQuests()
	questDirty = false
	wipe(titleKey)
	wipe(objKey)
	entries = GetEntries()
	for _, e in ipairs(entries) do
		e.key = tostring((e.id and e.id > 0) and e.id or e.title)
		titleKey[NormName(e.title)] = e.key

		local texts = {}
		if C_QuestLog and C_QuestLog.GetQuestObjectives and e.id and e.id > 0 then
			local objs = C_QuestLog.GetQuestObjectives(e.id)
			if objs then
				for _, o in ipairs(objs) do
					if o.text and not o.finished then texts[#texts + 1] = o.text end
				end
			end
		elseif GetNumQuestLeaderBoards and GetQuestLogLeaderBoard then
			for j = 1, (GetNumQuestLeaderBoards(e.index) or 0) do
				local desc, _, done = GetQuestLogLeaderBoard(j, e.index)
				if desc and not done then texts[#texts + 1] = desc end
			end
		end
		for _, t in ipairs(texts) do
			local name = ParseObjective(t)
			if name then
				local nn = NormName(name)
				objKey[nn] = objKey[nn] or {}
				objKey[nn][e.key] = true
			end
		end
	end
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
			for _, line in ipairs(data.lines) do
				if TooltipUtil and TooltipUtil.SurfaceArgs then TooltipUtil.SurfaceArgs(line) end
				out[#out + 1] = line.leftText or ""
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

local function ScanTooltip(unit)
	local lines = GetTooltipLines(unit)
	local isQuest, keys = false, nil
	local mine, curKey = true, nil
	for i = 2, #lines do
		local text = lines[i]
		if text and text ~= "" then
			local clean = Clean(text)
			local nrm = NormName(clean)
			if clean == myName then
				mine, curKey = true, nil
			elseif groupNames[clean] then
				mine = false
			elseif titleKey[nrm] then
				curKey = titleKey[nrm]
			elseif mine then
				local name, cur, max = ParseObjective(clean)
				if name and cur < max then
					isQuest = true
					keys = keys or {}
					if curKey then
						keys[curKey] = true
					else
						local set = objKey[NormName(name)]
						if set then for k in pairs(set) do keys[k] = true end end
					end
				end
			end
		end
	end
	return isQuest, keys
end

---------------------------------------------------------------------------
-- Icons on nameplates
---------------------------------------------------------------------------
local active  = {}  -- unit token -> { plate=, icon=, quest=, keys= }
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
	local isQuest, keys, fallback = false, nil, false
	if UnitExists(unit) and UnitCanAttack("player", unit) and not UnitIsDead(unit) and not UnitIsPlayer(unit) then
		local ok, a, b = pcall(ScanTooltip, unit)
		if ok then
			isQuest, keys = a, b
		else
			QMM.lastErr = "tooltip scan: " .. tostring(a)
		end
		-- Fallback: ask the game directly whether this unit relates to one of my quests
		if not isQuest and C_QuestLog and C_QuestLog.UnitIsRelatedToActiveQuest then
			local ok2, rel = pcall(C_QuestLog.UnitIsRelatedToActiveQuest, unit)
			if ok2 and rel then isQuest, fallback = true, true end
		end
	end
	d.quest, d.keys, d.fallback = isQuest, keys, fallback
	RefreshIcon(d)
end

local function ScanUnit(unit)
	local ok, err = pcall(ScanUnitInner, unit)
	if not ok then QMM.lastErr = "scan: " .. tostring(err) end
end

function QMM.ApplyStyle()
	for plate, f in pairs(iconFor) do
		f:SetSize(db.size, db.size)
		f:SetAlpha(db.alpha)
	end
	for _, d in pairs(active) do
		d.lastOff, d.anchor = nil, nil
		RefreshIcon(d)
	end
end

---------------------------------------------------------------------------
-- Auto lock-on
--
-- Blizzard does not let addons change your target on their own (TargetUnit is
-- protected). What addons CAN do is prepare a secure button that targets a chosen
-- unit when YOU press a key. So: the addon keeps QMMTargetButton pointed at the
-- closest flagged quest mob, and a key press (TAB, or a key you bind) locks on.
---------------------------------------------------------------------------
local lastSwitch = 0
local assigned, assignedAt = nil, 0
local tabOn = false

local targetBtn = CreateFrame("Button", "QMMTargetButton", UIParent, "SecureActionButtonTemplate")
targetBtn:RegisterForClicks("AnyUp", "AnyDown")
targetBtn:SetAttribute("type", "target")
targetBtn:Hide()

-- Clears TAB override automatically the moment combat starts (restricted code, runs in combat)
local driver = CreateFrame("Frame", "QMMDriver", UIParent, "SecureHandlerStateTemplate")
driver:SetAttribute("_onstate-qmmcombat", [[ if newstate == "1" then self:ClearBindings() end ]])
RegisterStateDriver(driver, "qmmcombat", "[combat] 1; 0")

local function DistanceInner(unit)
	if UnitDistanceSquared then
		local d, ok = UnitDistanceSquared(unit)
		if ok and d then return math.sqrt(d) end
	end
	if UnitPosition then
		local py, px = UnitPosition("player")
		local uy, ux = UnitPosition(unit)
		if px and ux then
			local dx, dy = px - ux, py - uy
			return math.sqrt(dx * dx + dy * dy)
		end
	end
	return nil
end

local function Distance(unit)
	local ok, d = pcall(DistanceInner, unit)
	if ok and type(d) == "number" then return d end
	return nil
end

local function IsFlaggedMatch(keys, fallback)
	if fallback then return true end
	if not keys then return false end
	for k in pairs(keys) do
		if db.flagged[k] then return true end
	end
	return false
end

-- returns distance if this plate is a valid lock-on candidate, else nil
local function Eligible(unit, d)
	if not (d and d.quest and IsFlaggedMatch(d.keys, d.fallback)) then return nil end
	if not (UnitExists(unit) and UnitCanAttack("player", unit) and not UnitIsDead(unit)) then return nil end
	if UnitIsTapDenied and UnitIsTapDenied(unit) then return nil end
	local dist = Distance(unit) or 30
	if dist > db.range then return nil end
	return dist
end

local function UpdateTargetButton()
	if InCombatLockdown() then return end  -- secure attributes can't change in combat

	local want
	if db.autoTarget and next(db.flagged) and not UnitIsDeadOrGhost("player")
		and not (db.skipMounted and IsMounted and IsMounted()) then
		local now = GetTime()
		-- keep the current pick for a while so it doesn't flip-flop
		if assigned and active[assigned] and Eligible(assigned, active[assigned]) and (now - assignedAt) < db.cooldown then
			want = assigned
		else
			local bestDist
			for unit, d in pairs(active) do
				local dist = Eligible(unit, d)
				if dist and (not bestDist or dist < bestDist) then want, bestDist = unit, dist end
			end
			if want ~= assigned then assignedAt = now end
		end
	end

	if want ~= assigned then
		assigned = want
		targetBtn:SetAttribute("unit", want)
	end

	-- TAB locks on only while you have no living target (never overrides an existing target)
	local hasTarget = UnitExists("target") and not UnitIsDead("target")
	local needTab = db.tabLock and want and not hasTarget
	if needTab and not tabOn then
		SetOverrideBindingClick(driver, true, "TAB", "QMMTargetButton")
		tabOn = true
	elseif not needTab and tabOn then
		ClearOverrideBindings(driver)
		tabOn = false
	end
end

---------------------------------------------------------------------------
-- Toggle button + toggling logic
---------------------------------------------------------------------------
local toggleButton

local function UpdateButton()
	if not toggleButton then return end
	toggleButton:SetShown(db.showButton)
	toggleButton.icon:SetDesaturated(not db.autoTarget)
	toggleButton.icon:SetAlpha(db.autoTarget and 1 or 0.5)
	if db.autoTarget then
		toggleButton.label:SetText("|cff33ff33LOCK ON|r")
	else
		toggleButton.label:SetText("|cffff5555LOCK OFF|r")
	end
end

local function SetAuto(v)
	db.autoTarget = v and true or false
	UpdateButton()
	if QMM.RefreshOptions then QMM.RefreshOptions() end
	Msg("Auto lock-on " .. (db.autoTarget and "|cff33ff33ON|r" or "|cffff5555OFF|r"))
end

function QuestMobMarker_ToggleAuto()
	SetAuto(not db.autoTarget)
end

local function ToggleQuestFlag(key, title)
	if not key then return end
	if db.flagged[key] then
		db.flagged[key] = nil
		Msg("Auto lock-on |cffff5555disabled|r for quest: " .. tostring(title))
	else
		db.flagged[key] = title or key
		Msg("Auto lock-on |cff33ff33enabled|r for quest: " .. tostring(title))
		if not db.autoTarget then SetAuto(true) end
	end
end

local function CreateToggleButton()
	local b = CreateFrame("Button", "QuestMobMarkerToggle", UIParent)
	b:SetSize(36, 36)
	b:SetFrameStrata("MEDIUM")
	b:SetMovable(true)
	b:SetClampedToScreen(true)
	b:RegisterForClicks("LeftButtonUp")
	b:RegisterForDrag("LeftButton")

	b.bg = b:CreateTexture(nil, "BACKGROUND")
	b.bg:SetAllPoints()
	b.bg:SetColorTexture(0, 0, 0, 0.5)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetPoint("CENTER")
	b.icon:SetSize(28, 28)
	b.icon:SetTexture(ICON_TEXTURE)
	b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	b.label:SetPoint("TOP", b, "BOTTOM", 0, -1)

	local p = db.button
	b:SetPoint(p.point, UIParent, p.relPoint, p.x, p.y)

	b:SetScript("OnClick", function() SetAuto(not db.autoTarget) end)
	b:SetScript("OnDragStart", function(self)
		if IsShiftKeyDown() then self:StartMoving() end
	end)
	b:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint()
		db.button.point, db.button.relPoint, db.button.x, db.button.y = point, relPoint, x, y
	end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("QuestMobMarker")
		GameTooltip:AddLine("Click: toggle auto lock-on", 1, 1, 1)
		GameTooltip:AddLine("Shift+drag: move", 1, 1, 1)
		GameTooltip:AddLine("Right-click a quest in your quest log to choose which quests lock on.", 0.7, 0.7, 0.7, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)

	toggleButton = b
	UpdateButton()
end

---------------------------------------------------------------------------
-- Quest log right-click
---------------------------------------------------------------------------
local hookedButtons = {}

local function OnQuestLogButtonClick(self, button)
	if button ~= "RightButton" then return end
	if questDirty then RebuildQuests() end
	local text = self.GetText and self:GetText()
	local match
	if text then
		text = Clean(text)
		for _, e in ipairs(entries) do
			if text:find(e.title, 1, true) and (not match or #e.title > #match.title) then
				match = e
			end
		end
	end
	if not match then
		local id = self.GetID and self:GetID()
		if id then
			if FauxScrollFrame_GetOffset and QuestLogListScrollFrame then
				id = id + FauxScrollFrame_GetOffset(QuestLogListScrollFrame)
			end
			for _, e in ipairs(entries) do
				if e.index == id then match = e break end
			end
		end
	end
	if match then ToggleQuestFlag(match.key, match.title) end
end

local function HookQuestLogButtons()
	for i = 1, 60 do
		local b = _G["QuestLogTitleButton" .. i]
		if not b then break end
		if not hookedButtons[b] then
			hookedButtons[b] = true
			pcall(b.RegisterForClicks, b, "LeftButtonUp", "RightButtonUp")
			b:HookScript("OnClick", OnQuestLogButtonClick)
		end
	end
end

-- Finds the quest under the mouse for the objective tracker's right-click menu
local function QuestIDFromMenu(owner, ctx)
	if type(ctx) == "number" then return ctx end
	if type(ctx) == "table" then
		if ctx.questID then return ctx.questID end
	end
	if owner and owner.questID then return owner.questID end

	local foci
	if GetMouseFoci then
		foci = GetMouseFoci()
	elseif GetMouseFocus then
		foci = { GetMouseFocus() }
	end
	for _, f in ipairs(foci or {}) do
		local x = f
		for _ = 1, 8 do
			if not x then break end
			if x.questID then return x.questID end
			local mod = x.parentModule
			if x.id and mod and mod.GetExistingBlock and mod:GetExistingBlock(x.id) == x then
				return x.id
			end
			x = x.GetParent and x:GetParent() or nil
		end
	end
	return nil
end

local function AddQuestMenuEntry(owner, root, ctx)
	local qid = QuestIDFromMenu(owner, ctx)
	if not qid then return end
	local title = (C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(qid)) or tostring(qid)
	local key = tostring(qid)
	root:CreateDivider()
	root:CreateCheckbox("Auto lock-on (QuestMobMarker)",
		function() return db.flagged[key] ~= nil end,
		function() ToggleQuestFlag(key, title) end)
end

local function HookRetailMenu()
	if not (Menu and Menu.ModifyMenu) then return end
	-- Quest journal / map quest list, and the floating objective tracker on the right
	pcall(Menu.ModifyMenu, "MENU_QUEST_MAP_LOG_TITLE", AddQuestMenuEntry)
	pcall(Menu.ModifyMenu, "MENU_QUEST_OBJECTIVE_TRACKER", AddQuestMenuEntry)
end

---------------------------------------------------------------------------
-- Nameplate draw distance (icons only exist where nameplates exist)
---------------------------------------------------------------------------
local function ApplyPlateDistance()
	if not (db and db.manageDist) or InCombatLockdown() then return end
	local ok, err = pcall(SetCVar, "nameplateMaxDistance", db.plateDist)
	if not ok then QMM.lastErr = "SetCVar: " .. tostring(err) end
end
QMM.ApplyPlateDistance = ApplyPlateDistance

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
	sub:SetText("Right-click a quest (journal or objective tracker) to include it in auto lock-on. Blizzard blocks addons from changing your target by themselves, so lock-on prepares the closest flagged quest mob and you press TAB (or the key you bind under Key Bindings) to lock on. Shift+drag the on-screen button to move it. /qmm toggle also works, and you can bind a key under Key Bindings.")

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

	MakeCheck("Enable auto lock-on", 16, -290,
		function() return db.autoTarget end,
		function(v) SetAuto(v) end)
	MakeCheck("Use TAB to lock on while you have no target", 16, -320,
		function() return db.tabLock end,
		function(v) db.tabLock = v end)
	MakeCheck("Skip auto lock-on while mounted", 16, -350,
		function() return db.skipMounted end,
		function(v) db.skipMounted = v end)
	MakeCheck("Show on-screen toggle button", 16, -380,
		function() return db.showButton end,
		function(v) db.showButton = v; UpdateButton() end)
	MakeSlider("Lock-on cooldown (seconds before re-picking a mob)", 20, -425, 1, 15, 0.5, "cooldown", "%.1f s")
	MakeSlider("Lock-on max range (yards)", 20, -475, 10, 1000, 1, "range", "%d yd")

	MakeCheck("Extend nameplate distance (icons need nameplates)", 330, -290,
		function() return db.manageDist end,
		function(v) db.manageDist = v; ApplyPlateDistance() end)
	local ps = MakeSlider("Nameplate distance (yards)", 334, -335, 20, 1000, 5, "plateDist", "%d yd", ApplyPlateDistance)

	local clear = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	clear:SetSize(180, 24)
	clear:SetPoint("TOPLEFT", 20, -530)
	clear:SetText("Clear all quest lock-ons")
	clear:SetScript("OnClick", function()
		wipe(db.flagged)
		Msg("Cleared auto lock-on for all quests.")
	end)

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
	if msg == "toggle" or msg == "t" then
		SetAuto(not db.autoTarget)
	elseif msg == "on" then
		SetAuto(true)
	elseif msg == "off" then
		SetAuto(false)
	elseif msg == "list" then
		local any = false
		for k, title in pairs(db.flagged) do
			Msg("Lock-on quest: " .. tostring(title))
			any = true
		end
		if not any then Msg("No quests flagged. Right-click a quest in your quest log.") end
	elseif msg == "clear" then
		wipe(db.flagged)
		Msg("Cleared auto lock-on for all quests.")
	elseif msg == "debug" then
		if questDirty then RebuildQuests() end
		local plates, qplates = 0, 0
		for _, d in pairs(active) do plates = plates + 1; if d.quest then qplates = qplates + 1 end end
		local nflag = 0
		for _ in pairs(db.flagged) do nflag = nflag + 1 end
		Msg("Interface " .. tostring((select(4, GetBuildInfo()))) .. " | quests in log: " .. #entries
			.. " | nameplate events: " .. tostring(QMM.addedCount or 0)
			.. " | plates tracked: " .. plates .. " | quest plates: " .. qplates)
		Msg("auto: " .. tostring(db.autoTarget) .. " | flagged quests: " .. nflag
			.. " | enemy nameplates CVar: " .. tostring(GetCVar and GetCVar("nameplateShowEnemies"))
			.. " | nameplate distance: " .. tostring(GetCVar and GetCVar("nameplateMaxDistance"))
			.. " | in combat: " .. tostring(InCombatLockdown()))
		Msg("lock-on pick: " .. tostring(assigned) .. " | TAB override: " .. tostring(tabOn))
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
		Msg("/qmm  (options)  |  /qmm toggle|on|off  |  /qmm list  |  /qmm clear  |  /qmm debug")
	else
		OpenOptions()
	end
end

BINDING_HEADER_QUESTMOBMARKER = "QuestMobMarker"
BINDING_NAME_QMM_TOGGLEAUTO = "Toggle Auto Lock-On"
_G["BINDING_NAME_CLICK QMMTargetButton:LeftButton"] = "Lock On: Target Nearest Flagged Quest Mob"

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
	frame:RegisterEvent("PLAYER_TARGET_CHANGED")
	frame:RegisterEvent("QUEST_LOG_UPDATE")
	frame:RegisterEvent("QUEST_ACCEPTED")
	frame:RegisterEvent("QUEST_REMOVED")
	frame:RegisterEvent("UNIT_QUEST_LOG_CHANGED")
	frame:RegisterEvent("GROUP_ROSTER_UPDATE")
	frame:RegisterEvent("PLAYER_REGEN_ENABLED")
	frame:RegisterEvent("PLAYER_ENTERING_WORLD")
end

local forceScan = false

frame:SetScript("OnEvent", function(self, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then
			QuestMobMarkerDB = QuestMobMarkerDB or {}
			CopyDefaults(defaults, QuestMobMarkerDB)
			db = QuestMobMarkerDB
		elseif arg1 and arg1:find("^Blizzard_") then
			if db then HookQuestLogButtons() end
		end
	elseif event == "PLAYER_LOGIN" then
		myName = UnitName("player")
		BuildOptions()
		CreateToggleButton()
		HookQuestLogButtons()
		HookRetailMenu()
		if QuestLogFrame and QuestLogFrame.HookScript then
			QuestLogFrame:HookScript("OnShow", HookQuestLogButtons)
		end
		if hooksecurefunc and QuestLog_Update then
			hooksecurefunc("QuestLog_Update", HookQuestLogButtons)
		end
		RegisterRuntimeEvents()
		BuildGroupNames()
		Msg("loaded. Type /qmm for options, /qmm toggle for lock-on.")
		ApplyPlateDistance()
		questDirty = true
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		local plate = C_NamePlate.GetNamePlateForUnit(arg1)
		QMM.addedCount = (QMM.addedCount or 0) + 1
		if plate and not UnitIsUnit(arg1, "player") then
			active[arg1] = { plate = plate }
			if questDirty then RebuildQuests() end
			ScanUnit(arg1)
		end
	elseif event == "NAME_PLATE_UNIT_REMOVED" then
		local d = active[arg1]
		if d and d.icon then d.icon:Hide() end
		active[arg1] = nil
	elseif event == "PLAYER_TARGET_CHANGED" then
		-- any target change restarts the cooldown so we never flip-flop
		lastSwitch = GetTime()
	elseif event == "QUEST_REMOVED" then
		if arg1 then db.flagged[tostring(arg1)] = nil end
		questDirty, forceScan = true, true
	elseif event == "GROUP_ROSTER_UPDATE" then
		BuildGroupNames()
	elseif event == "PLAYER_ENTERING_WORLD" then
		ApplyPlateDistance()
	elseif event == "PLAYER_REGEN_ENABLED" then
		tabOn = false  -- the combat driver cleared any TAB override
		ApplyPlateDistance()
	elseif event == "UNIT_QUEST_LOG_CHANGED" then
		if arg1 == "player" then questDirty, forceScan = true, true end
	else -- QUEST_LOG_UPDATE, QUEST_ACCEPTED
		questDirty, forceScan = true, true
	end
end)

local fastAcc, scanAcc = 0, 0
frame:SetScript("OnUpdate", function(self, dt)
	if not db or not myName then return end
	fastAcc = fastAcc + dt
	scanAcc = scanAcc + dt

	if questDirty and fastAcc >= 0.2 then
		RebuildQuests()
	end
	if scanAcc >= 1 or (forceScan and scanAcc >= 0.3) then
		scanAcc, forceScan = 0, false
		for unit in pairs(active) do ScanUnit(unit) end
	end
	if fastAcc >= 0.2 then
		fastAcc = 0
		for _, d in pairs(active) do
			if d.icon and d.icon:IsShown() then
				local ok, err = pcall(LayoutIcon, d)
				if not ok then QMM.lastErr = "layout: " .. tostring(err) end
			end
		end
		local ok, err = pcall(UpdateTargetButton)
		if not ok then QMM.lastErr = "lock-on: " .. tostring(err) end
	end
end)
