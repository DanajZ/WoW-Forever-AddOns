local _, ns = ...

-- Quest mob icons (formerly the QuestMobMarker addon)
--
-- Shows a quest icon above enemy nameplates for mobs you still need for a
-- quest (kill objective or quest item drop). Whether a unit is needed is read
-- from its tooltip (the "3/8 Kobold Worker slain" lines the client adds under
-- quest mobs), with C_QuestLog.UnitIsRelatedToActiveQuest as a fallback.
--
-- Nameplates are restricted on this client: anchoring to them works, but
-- measuring them (GetTop/GetHeight) errors. The icon is anchored to the top of
-- the plate's aura frame (or name / health bar / the plate) and never measures.

local ICON_TEXTURE = "Interface\\GossipFrame\\AvailableQuestIcon"
local OLD_ADDON = "QuestMobMarker"

local M = {
	key = "questMobs",
	title = "Quest mob icons",
	defaults = {
		showIcons  = true,
		size       = 32,
		alpha      = 1,
		yOffset    = 4,
		avoidAuras = true,
	},
	ICON_TEXTURE = ICON_TEXTURE,
	HelpLines = {
		"/fui quest on | off  (quest icons above enemy nameplates)",
		"/fui quest target  (how your target's tooltip is read; also /qmm debug)",
	},
}
ns.QuestMobs = M

local db
local frame          -- event frame, created on login
local tip            -- hidden scan tooltip (fallback when C_TooltipInfo is missing)
local myName
local groupNames = {}
local active  = {}   -- unit token -> { plate=, icon=, quest=, anchor=, lastOff= }
local iconFor = {}   -- plate -> icon frame
local stats = { added = 0, scans = 0, disabled = nil }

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

-- Returns name, current, max for an objective line (or nil).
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
	if C_TooltipInfo and C_TooltipInfo.GetUnit then
		local data = C_TooltipInfo.GetUnit(unit)
		if data and data.lines then
			local surface = TooltipUtil and TooltipUtil.SurfaceArgs
			if surface then surface(data) end
			local threatType = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.UnitThreat
			for _, line in ipairs(data.lines) do
				if surface then surface(line) end
				if threatType and line.type == threatType then
					out[#out + 1] = "" -- keep line numbering, drop the threat text
				else
					out[#out + 1] = line.leftText or ""
				end
			end
			if #out > 0 then return out end
		end
	end
	-- Fallback: hidden tooltip
	if not tip then
		tip = CreateFrame("GameTooltip", "ForeverUIQuestScanTooltip", UIParent, "GameTooltipTemplate")
	end
	tip:SetOwner(UIParent, "ANCHOR_NONE")
	tip:ClearLines()
	tip:SetUnit(unit)
	for i = 1, tip:NumLines() do
		local fs = _G["ForeverUIQuestScanTooltipTextLeft" .. i]
		out[#out + 1] = (fs and fs:GetText()) or ""
	end
	return out
end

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

local function SafeShown(f)
	if not f or not f.IsShown then return false end
	local ok, r = pcall(f.IsShown, f)
	return ok and r and true or false
end

local AURA_KEYS = { "AurasFrame", "BuffFrame", "aurasFrame", "buffFrame" }
local FALLBACK_KEYS = { "name", "Name", "HealthBarsContainer", "healthBar", "healthbar" }

local function FindAnchor(plate)
	local uf = plate.UnitFrame
	if uf then
		if db.avoidAuras then
			for _, k in ipairs(AURA_KEYS) do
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
		for _, k in ipairs(FALLBACK_KEYS) do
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
		ns.Try("questMobs layout", LayoutIcon, d)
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
			ns.SetError("questMobs tooltip scan", res)
		end
		-- Fallback: ask the game whether this unit relates to one of my quests
		if not isQuest and C_QuestLog and C_QuestLog.UnitIsRelatedToActiveQuest then
			local ok2, rel = pcall(C_QuestLog.UnitIsRelatedToActiveQuest, unit)
			if ok2 and rel then isQuest = true end
		end
	end
	d.quest = isQuest
	RefreshIcon(d)
end

local function ScanUnit(unit)
	stats.scans = stats.scans + 1
	ns.Try("questMobs scan", ScanUnitInner, unit)
end

local function ApplyStyle()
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
-- Events / update loop
---------------------------------------------------------------------------
local forceScan = false
local layoutAcc, scanAcc = 0, 0

local function OnEvent(_, event, arg1)
	if event == "NAME_PLATE_UNIT_ADDED" then
		local plate = C_NamePlate.GetNamePlateForUnit(arg1)
		stats.added = stats.added + 1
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
end

local function OnUpdate(_, dt)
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
				ns.Try("questMobs layout", LayoutIcon, d)
			end
		end
	end
end

local function IsOldAddonLoaded()
	if C_AddOns and C_AddOns.IsAddOnLoaded then
		local ok, loaded = pcall(C_AddOns.IsAddOnLoaded, OLD_ADDON)
		return ok and loaded and true or false
	end
	return false
end

-- Nameplates that were already up before we started (e.g. after /reload).
local function AdoptExistingPlates()
	for i = 1, 40 do
		local unit = "nameplate" .. i
		if UnitExists(unit) and not active[unit] and not UnitIsUnit(unit, "player") then
			local plate = C_NamePlate.GetNamePlateForUnit(unit)
			if plate then
				active[unit] = { plate = plate }
				ScanUnit(unit)
			end
		end
	end
end

function M.OnLogin(saved)
	db = saved
	M.RegisterShortcut()
	if not (C_NamePlate and C_NamePlate.GetNamePlateForUnit) then
		stats.disabled = "this client has no nameplate API"
		return
	end
	if IsOldAddonLoaded() then
		stats.disabled = "the separate QuestMobMarker addon is loaded"
		ns.Msg("quest mob icons are now part of ForeverUI. Disable the old QuestMobMarker addon "
			.. "(it's drawing its own icons, so ForeverUI's are off until you do).")
		return
	end
	myName = UnitName("player")
	BuildGroupNames()

	frame = CreateFrame("Frame")
	frame:RegisterEvent("NAME_PLATE_UNIT_ADDED")
	frame:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
	frame:RegisterEvent("QUEST_LOG_UPDATE")
	frame:RegisterEvent("QUEST_ACCEPTED")
	frame:RegisterEvent("QUEST_REMOVED")
	frame:RegisterEvent("UNIT_QUEST_LOG_CHANGED")
	frame:RegisterEvent("GROUP_ROSTER_UPDATE")
	frame:SetScript("OnEvent", OnEvent)
	frame:SetScript("OnUpdate", OnUpdate)
	ns.Try("questMobs adopt plates", AdoptExistingPlates)
	ns.Trace("questMobs: started")
end

function M.OnSettingChanged(saved)
	db = saved
	if frame then ApplyStyle() end
end

---------------------------------------------------------------------------
-- Slash commands / debug
---------------------------------------------------------------------------
local function DebugTarget()
	if not UnitExists("target") then
		ns.Msg("target a quest mob and run /fui quest target again to see how its tooltip is read.")
		return
	end
	local rel = "n/a"
	if C_QuestLog and C_QuestLog.UnitIsRelatedToActiveQuest then
		local ok, r = pcall(C_QuestLog.UnitIsRelatedToActiveQuest, "target")
		rel = ok and tostring(r) or ("error: " .. tostring(r))
	end
	ns.Msg("target related to active quest (game says): " .. rel)
	local ok, lines = pcall(GetTooltipLines, "target")
	if not ok then
		ns.Msg("could not read the target's tooltip: " .. tostring(lines))
		return
	end
	for i, t in ipairs(lines) do
		local ok2, name, cur, max = pcall(ParseObjective, t)
		ns.Msg(i .. ": " .. tostring(t)
			.. ((ok2 and name) and ("   -> objective '" .. name .. "' " .. cur .. "/" .. max) or ""))
	end
end
M.DebugTarget = DebugTarget

function M.Slash(saved, msg)
	local cmd = msg:match("^quest%s*(%S*)")
	if not cmd then return false end
	db = saved
	if cmd == "on" or cmd == "off" then
		db.showIcons = cmd == "on"
		ns.Msg("quest mob icons " .. (db.showIcons and "on." or "off."))
		ns.SettingChanged(M)
		if ns.RefreshOptions then ns.RefreshOptions() end
	elseif cmd == "target" or cmd == "debug" then
		DebugTarget()
	else
		for _, line in ipairs(M.HelpLines) do ns.Msg(line) end
	end
	return true
end

function M.Debug(saved)
	local plates, quest = 0, 0
	for _, d in pairs(active) do
		plates = plates + 1
		if d.quest then quest = quest + 1 end
	end
	ns.Msg(("running=%s%s showIcons=%s size=%d alpha=%.2f yOffset=%d avoidAuras=%s"):format(
		tostring(frame ~= nil), stats.disabled and (" (" .. stats.disabled .. ")") or "",
		tostring(saved.showIcons), saved.size, saved.alpha, saved.yOffset, tostring(saved.avoidAuras)))
	ns.Msg(("nameplate events=%d scans=%d plates tracked=%d quest plates=%d enemy plates CVar=%s"):format(
		stats.added, stats.scans, plates, quest, tostring(GetCVar and GetCVar("nameplateShowEnemies"))))
end

-- /qmm: the old addon's command, kept as a shortcut. Registered on login and
-- only when the old addon isn't loaded (it owns /qmm then).
function M.RegisterShortcut()
	if IsOldAddonLoaded() then return end
	SLASH_FOREVERUIQMM1 = "/qmm"
	SlashCmdList["FOREVERUIQMM"] = function(msg)
		msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
		if msg == "debug" then
			M.Debug(ns.db[M.key])
			DebugTarget()
		elseif msg == "help" or msg == "?" then
			for _, line in ipairs(M.HelpLines) do ns.Msg(line) end
		elseif ns.OpenOptions then
			ns.OpenOptions("nameplates")
		end
	end
end

ns.RegisterModule(M)
