local _, ns = ...

-- Name colors
--
-- Colors friendly players' names by who they are to you: party members,
-- raid members, guild members, everyone else. Highest match wins
-- (party > raid > guild > others).
--
-- Names above players' heads are drawn by the game engine unless friendly
-- player nameplates are on, and addons can't recolor the engine's names. So
-- this works on Blizzard's friendly player nameplates, best in their "Show
-- Only Name" mode (Options > Nameplates), which looks like the engine's names.
-- The module can turn those two CVars on for you.
--
-- Blizzard sets the name's color in CompactUnitFrame_UpdateName; a
-- hooksecurefunc runs right after it and sets ours (hooks don't taint
-- Blizzard's code). Group/guild changes recolor the visible plates directly.
-- Default colors are WoW's own chat colors for raid and guild, and a brighter,
-- more saturated sky blue for party (party chat's lavender is too close to
-- white to stand out on names).

local M = {
	key = "nameColors",
	title = "Name colors",
	defaults = {
		enabled = true,
		party = { on = true, r = 0.30, g = 0.70, b = 1.00 },  -- sky blue
		raid = { on = true, r = 1.00, g = 0.50, b = 0.00 },   -- RAID chat orange
		guild = { on = true, r = 0.25, g = 1.00, b = 0.25 },  -- GUILD chat green
		others = { on = false, r = 1.00, g = 1.00, b = 1.00 }, -- Blizzard's default (white)
		hintShown = false,
	},
	GROUPS = { "party", "raid", "guild", "others" },
	CVAR_SHOW = "nameplateShowFriendlyPlayers",
	CVAR_ONLY_NAME = "nameplateShowOnlyNameForFriendlyPlayerUnits",
	HelpLines = {
		"/fui names on | off  (color friendly players' names by party / raid / guild)",
		"/fui names plates on | off  (Blizzard's friendly player nameplates, names only; needed for the colors)",
	},
}
ns.NameColors = M

local db
local stats = { hooked = false, colored = 0, restored = 0, skippedForbidden = 0 }
local blizzColor = setmetatable({}, { __mode = "k" }) -- [name fontstring] = { r, g, b } Blizzard set last
local ourColor = setmetatable({}, { __mode = "k" })   -- [name fontstring] = group we colored it for

local function Accessible(v)
	if canaccessvalue then return canaccessvalue(v) end
	return true
end

-- Calls fn(...) and returns its first result only if it's a plain value.
local function Plain(fn, ...)
	if not fn then return nil end
	local ok, v = pcall(fn, ...)
	if ok and Accessible(v) then return v end
	return nil
end

---------------------------------------------------------------------------
-- Which group a unit is in
---------------------------------------------------------------------------
local function InMySubgroup(unit)
	for i = 1, 4 do
		if Plain(UnitIsUnit, unit, "party" .. i) then return true end
	end
	return false
end

-- "party" | "raid" | "guild" | "others" | nil (not a friendly player)
local function GroupOf(unit)
	if not Plain(UnitIsPlayer, unit) then return nil end
	if not Plain(UnitIsFriend, "player", unit) then return nil end
	if Plain(UnitIsUnit, unit, "player") then return nil end
	if IsInRaid and IsInRaid() then
		-- In a raid, partyN are the members of your own subgroup.
		if InMySubgroup(unit) then return "party" end
		if Plain(UnitInRaid, unit) then return "raid" end
	elseif Plain(UnitInParty, unit) then
		return "party"
	end
	if Plain(UnitIsInMyGuild, unit) then return "guild" end
	return "others"
end
M.GroupOf = GroupOf

---------------------------------------------------------------------------
-- Coloring
---------------------------------------------------------------------------
local function IsPlateFrame(frame)
	local unit = frame and frame.unit
	return type(unit) == "string" and unit:find("^nameplate") ~= nil and frame.name ~= nil
end

-- Blizzard's mouseover highlight color wins while the mouse is over the unit.
local function MouseoverColored(frame)
	local opts = frame.optionTable
	if not (opts and opts.nameMouseoverColor) then return false end
	return Plain(UnitIsUnit, frame.displayedUnit or frame.unit, "mouseover") == true
end

local function RememberBlizzardColor(name)
	local ok, r, g, b = pcall(name.GetVertexColor, name)
	if ok and Accessible(r) and Accessible(g) and Accessible(b) and r then
		blizzColor[name] = { r, g, b }
	end
end

local function Restore(name)
	if not ourColor[name] then return end
	ourColor[name] = nil
	local c = blizzColor[name]
	if c then
		pcall(name.SetVertexColor, name, c[1], c[2], c[3])
		stats.restored = stats.restored + 1
	end
end

-- Sets the name color on one nameplate unit frame. fromBlizzard: called
-- right after Blizzard set its own color (so that color is worth keeping).
local function ColorFrame(frame, fromBlizzard)
	if frame.IsForbidden and frame:IsForbidden() then
		stats.skippedForbidden = stats.skippedForbidden + 1
		return
	end
	if not IsPlateFrame(frame) then return end
	local name = frame.name
	if fromBlizzard then
		ourColor[name] = nil
		RememberBlizzardColor(name)
	end

	local group = db and db.enabled and GroupOf(frame.unit)
	local c = group and db[group]
	if not (c and c.on) or MouseoverColored(frame) then
		Restore(name)
		return
	end
	pcall(name.SetVertexColor, name, c.r, c.g, c.b)
	ourColor[name] = group
	stats.colored = stats.colored + 1
end

local function SafeColorFrame(frame, fromBlizzard)
	ns.Try("nameColors color", ColorFrame, frame, fromBlizzard)
end

local function ColorAllPlates()
	if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
	for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
		if plate.UnitFrame then SafeColorFrame(plate.UnitFrame, false) end
	end
end

---------------------------------------------------------------------------
-- Blizzard's friendly player nameplates (CVars)
---------------------------------------------------------------------------
local pendingPlates -- true/false waiting for combat to end
local cvarErr

local function CVarBool(name)
	local v = Plain(C_CVar and C_CVar.GetCVar, name)
	return v == "1"
end

function M.PlatesAvailable()
	return C_CVar and C_CVar.GetCVar and Plain(C_CVar.GetCVar, M.CVAR_SHOW) ~= nil
end

-- true while friendly player nameplates show (names only or full plates).
function M.PlatesOn()
	if pendingPlates ~= nil then return pendingPlates end
	return CVarBool(M.CVAR_SHOW)
end

local function ApplyPlates()
	local v = pendingPlates and "1" or "0"
	pendingPlates = nil
	local ok, err = pcall(C_CVar.SetCVar, M.CVAR_SHOW, v)
	if ok and v == "1" and Plain(C_CVar.GetCVar, M.CVAR_ONLY_NAME) ~= nil then
		ok, err = pcall(C_CVar.SetCVar, M.CVAR_ONLY_NAME, "1")
	end
	if not ok then
		cvarErr = tostring(err)
		ns.SetError("nameColors cvar", err)
	end
	C_Timer.After(0, function() ns.Try("nameColors update", ColorAllPlates) end)
	if ns.RefreshOptions then ns.RefreshOptions() end
end

local regenFrame
-- Turns friendly player names (nameplates, names only) on or off. Returns
-- true if applied now, false if it waits for combat to end.
function M.SetPlates(on)
	if not M.PlatesAvailable() then
		ns.Msg("friendly player nameplates aren't available on this client.")
		return false
	end
	pendingPlates = on and true or false
	if InCombatLockdown() then
		if not regenFrame then
			regenFrame = CreateFrame("Frame")
			regenFrame:SetScript("OnEvent", function(self)
				self:UnregisterEvent("PLAYER_REGEN_ENABLED")
				ApplyPlates()
			end)
		end
		regenFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
		return false
	end
	ApplyPlates()
	return true
end

---------------------------------------------------------------------------
-- Module
---------------------------------------------------------------------------
function M.OnLogin(saved)
	db = saved
	if type(CompactUnitFrame_UpdateName) == "function" then
		hooksecurefunc("CompactUnitFrame_UpdateName", function(frame) SafeColorFrame(frame, true) end)
		stats.hooked = true
	else
		ns.SetError("nameColors", "CompactUnitFrame_UpdateName not found")
	end

	local ev = CreateFrame("Frame")
	for _, e in ipairs({ "GROUP_ROSTER_UPDATE", "PLAYER_GUILD_UPDATE", "GUILD_ROSTER_UPDATE",
		"NAME_PLATE_UNIT_ADDED", "PLAYER_ENTERING_WORLD" }) do
		pcall(ev.RegisterEvent, ev, e)
	end
	ev:SetScript("OnEvent", function(_, event)
		if not (db and db.enabled) then return end
		if event == "NAME_PLATE_UNIT_ADDED" then return end -- Blizzard's UpdateName runs (and our hook) on its own
		-- Let Blizzard finish its own update first.
		C_Timer.After(0, function() ns.Try("nameColors update", ColorAllPlates) end)
	end)

	-- One-time hint: without friendly player nameplates there's nothing to color.
	if db.enabled and not db.hintShown and M.PlatesAvailable() and not M.PlatesOn() then
		db.hintShown = true
		ns.Msg("name colors (party / raid / guild) need Blizzard's friendly player nameplates. "
			.. "Turn them on with |cffffd200/fui names plates on|r or in /fui > Nameplates.")
	end
	ns.Try("nameColors update", ColorAllPlates)
end

function M.OnSettingChanged(saved)
	db = saved
	ns.Try("nameColors update", ColorAllPlates)
end

local function ParseSwitch(rest, current)
	if rest == "on" then return true end
	if rest == "off" then return false end
	if rest == "" or rest == "toggle" then return not current end
	return nil
end

function M.Slash(saved, msg)
	local cmd, rest = msg:match("^names%s*(%a*)%s*(%a*)$")
	if not cmd then return false end
	if cmd == "plates" then
		local v = ParseSwitch(rest, M.PlatesOn())
		if v == nil then
			for _, line in ipairs(M.HelpLines) do ns.Msg(line) end
			return true
		end
		local now = M.SetPlates(v)
		ns.Msg(("friendly player names %s%s"):format(v and "on (names only)" or "off", now and "." or " after combat."))
	else
		local v = ParseSwitch(cmd, saved.enabled)
		if v == nil then
			for _, line in ipairs(M.HelpLines) do ns.Msg(line) end
			return true
		end
		saved.enabled = v
		ns.SettingChanged(M)
		ns.Msg("name colors " .. (v and "on." or "off."))
	end
	if ns.RefreshOptions then ns.RefreshOptions() end
	return true
end

function M.Debug(saved)
	local parts = {}
	for _, g in ipairs(M.GROUPS) do
		local c = saved[g]
		parts[#parts + 1] = ("%s=%s(%.2f %.2f %.2f)"):format(g, c.on and "on" or "off", c.r, c.g, c.b)
	end
	ns.Msg(("enabled=%s hooked=%s %s"):format(tostring(saved.enabled), tostring(stats.hooked),
		table.concat(parts, " ")))
	ns.Msg(("%s=%s %s=%s pending=%s cvarErr=%s"):format(M.CVAR_SHOW,
		tostring(Plain(C_CVar and C_CVar.GetCVar, M.CVAR_SHOW)), M.CVAR_ONLY_NAME,
		tostring(Plain(C_CVar and C_CVar.GetCVar, M.CVAR_ONLY_NAME)), tostring(pendingPlates),
		tostring(cvarErr or "none")))
	ns.Msg(("colored=%d restored=%d skippedForbidden=%d inRaid=%s"):format(stats.colored, stats.restored,
		stats.skippedForbidden, tostring(IsInRaid and IsInRaid() or false)))
	-- Every visible friendly player plate: who and which group.
	local count = 0
	for _, plate in ipairs((C_NamePlate and C_NamePlate.GetNamePlates and C_NamePlate.GetNamePlates()) or {}) do
		local uf = plate.UnitFrame
		local unit = uf and uf.unit
		if unit and Plain(UnitIsPlayer, unit) then
			count = count + 1
			if count <= 10 then
				local nm = Plain(UnitName, unit) or "?"
				ns.Msg(("  %s %s: group=%s colored=%s"):format(unit, tostring(nm), tostring(GroupOf(unit)),
					tostring(uf.name and ourColor[uf.name] or "no")))
			end
		end
	end
	if count == 0 then ns.Msg("  no player nameplates visible") end
end

ns.RegisterModule(M)
