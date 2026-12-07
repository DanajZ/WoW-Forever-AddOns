local _, ns = ...

-- Damage meter
--
-- Hide when collapsed: while a damage meter window (Blizzard_DamageMeter's
-- DamageMeterSessionWindow1..3) is collapsed to its header bar, fade it out.
-- It comes back while the mouse is over the header's spot (so it can be
-- expanded again), in combat (optional) and in Edit Mode.
--
-- Blizzard sets each session window's alpha itself (its "window transparency"
-- setting, sessionWindow:SetAlpha), so, like the chat box in Chat.lua, we
-- remember the alpha Blizzard asks for from a SetAlpha post-hook and apply
-- ours on top of it. The window stays shown and clickable while faded; only
-- its alpha changes. hooksecurefunc never taints Blizzard's code.

local CHECK_INTERVAL = 0.1
local FADE_OUT_TIME = 0.5 -- seconds from full to hidden
local FADE_IN_TIME = 0.15
local LINGER = 1          -- seconds it stays after the mouse leaves
local MAX_WINDOWS = 3     -- MAX_DAMAGE_METER_SESSION_WINDOWS in DamageMeter.lua

local M = {
	key = "damageMeter",
	title = "Damage meter",
	defaults = {
		hideCollapsed = false,
		showInCombat = true,
		hiddenAlpha = 0, -- percent opacity while hidden
	},
	HelpLines = {
		"/gilt meter on | off  (hide the damage meter while it's collapsed; hover its spot to see it)",
		"/gilt meter combat on | off  (show it anyway while you're in combat)",
	},
}
ns.DamageMeter = M

local db
local hooked = false
local state = {}    -- [window] = { base = alpha Blizzard set, alpha = our alpha, idle = seconds unused, why = reason shown }
local setting = false
local driver = CreateFrame("Frame")

---------------------------------------------------------------------------
-- Alpha
---------------------------------------------------------------------------
local function Apply(win, s)
	setting = true
	win:SetAlpha((s.base or 1) * s.alpha)
	setting = false
end

local function Track(win)
	local s = state[win]
	if s then return s end
	s = { base = win:GetAlpha(), alpha = 1, idle = 0 }
	state[win] = s
	hooksecurefunc(win, "SetAlpha", function(self, a)
		if setting then return end
		local st = state[self]
		st.base = a
		if st.alpha ~= 1 then Apply(self, st) end
	end)
	return s
end

local function RestoreAll()
	for win, s in pairs(state) do
		s.alpha, s.idle, s.why = 1, 0, nil
		Apply(win, s)
	end
end

---------------------------------------------------------------------------
-- Update
---------------------------------------------------------------------------
local function Windows()
	local list = {}
	for i = 1, MAX_WINDOWS do
		local w = _G["DamageMeterSessionWindow" .. i]
		if w then list[#list + 1] = w end
	end
	return list
end

-- The collapsed window is just its header bar; the window frame keeps its full
-- size, so test the header (falling back to the whole window).
local function MouseOverHeader(win)
	if win.Header then
		local ok, over = pcall(win.Header.IsMouseOver, win.Header)
		if ok then return over end
	end
	return win:IsMouseOver()
end

-- Why the window should show right now, or nil to hide it.
local function ShowReason(win)
	if not (win.IsMinimized and win:IsMinimized()) then return "expanded" end
	local owner = DamageMeter
	if owner and owner.IsEditing and owner:IsEditing() then return "edit mode" end
	if db.showInCombat and (InCombatLockdown() or UnitAffectingCombat("player")) then return "combat" end
	if MouseOverHeader(win) then return "mouse" end
	if win.IsResizing and win:IsResizing() then return "resizing" end
	return nil
end

local acc = 0
local function OnUpdate(_, dt)
	acc = acc + dt
	local target = db.hiddenAlpha / 100
	local animating = false
	for _, s in pairs(state) do
		if s.alpha ~= 1 and s.alpha ~= target then animating = true end
	end
	if acc < CHECK_INTERVAL and not animating then return end
	local step = acc
	acc = 0

	for _, win in ipairs(Windows()) do
		local s = Track(win)
		if win:IsVisible() then
			s.why = ShowReason(win)
			-- Expanded windows show at once; otherwise linger a moment after the
			-- mouse leaves (e.g. while the header's dropdown menu is open).
			if s.why then s.idle = 0 else s.idle = s.idle + step end
			local want = (s.why == "expanded" or s.idle < LINGER) and 1 or target
			if s.why == "expanded" then
				s.alpha = 1
			elseif want > s.alpha then
				s.alpha = math.min(want, s.alpha + step / FADE_IN_TIME)
			elseif want < s.alpha then
				s.alpha = math.max(want, s.alpha - step / FADE_OUT_TIME)
			end
			Apply(win, s)
		end
	end
end

local function SafeUpdate(self, dt)
	local ok, err = pcall(OnUpdate, self, dt)
	if not ok then
		ns.SetError("damage meter", err)
		self:SetScript("OnUpdate", nil) -- stop instead of erroring every frame
		RestoreAll()
	end
end

local function ApplySetting()
	if db.hideCollapsed then
		driver:SetScript("OnUpdate", SafeUpdate)
	else
		driver:SetScript("OnUpdate", nil)
		RestoreAll()
	end
end

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------
function M.OnLogin(savedDB)
	db = savedDB
	hooked = true
	ApplySetting()
end

function M.OnSettingChanged(savedDB)
	db = savedDB
	if not hooked then return end
	ApplySetting()
end

function M.Slash(savedDB, msg)
	local arg = msg:match("^meter (%a+)$")
	local combat = msg:match("^meter combat (%a+)$")
	if arg == "on" or arg == "off" then
		savedDB.hideCollapsed = (arg == "on")
		ns.Msg("hide collapsed damage meter: " .. arg)
	elseif combat == "on" or combat == "off" then
		savedDB.showInCombat = (combat == "on")
		ns.Msg("show damage meter in combat: " .. combat)
	else
		return false
	end
	ns.SettingChanged(M)
	if ns.RefreshOptions then ns.RefreshOptions() end
	return true
end

function M.Debug(savedDB)
	ns.Msg(("hide collapsed: %s | show in combat: %s | hidden opacity: %d%% | loaded: %s"):format(
		tostring(savedDB.hideCollapsed), tostring(savedDB.showInCombat), savedDB.hiddenAlpha,
		tostring(DamageMeter ~= nil)))
	for i, win in ipairs(Windows()) do
		local s = state[win]
		ns.Msg(("  window %d: %s, %s | blizzard alpha: %s | ours: %s | shown because: %s"):format(i,
			win:IsVisible() and "visible" or "not visible",
			(win.IsMinimized and win:IsMinimized()) and "collapsed" or "expanded",
			s and ("%.2f"):format(s.base or 1) or "-",
			s and ("%.2f"):format(s.alpha) or "-",
			s and tostring(s.why or "hidden") or "-"))
	end
end

ns.RegisterModule(M)
