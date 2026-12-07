local _, ns = ...

-- Micro menu buttons (Character, Talents, Legacy, ... at the bottom right)
--
-- Each button can be shown, hidden, or shown only while it has something for
-- you. "Notification" means Blizzard's own signals for that button: the red
-- badge (SetHasNotification, e.g. Legacy's unviewed challenges or Guild
-- invites) or the flashing border (MicroButtonPulse, e.g. talent alerts or
-- new currencies). Talents and Legacy can also follow "points to spend".
--
-- The menu re-lays itself out around hidden buttons (MicroMenuContainer does
-- that on every button OnShow/OnHide), so hidden buttons leave no gaps. The
-- container then shrinks toward its Edit Mode anchor point, which is often not
-- its right edge, so the visible buttons would drift left. While we hide
-- buttons, we re-anchor the menu so its right edge stays where the full
-- menu's right edge is, and shown buttons fill in leftwards from there. We
-- only ever show buttons we hid ourselves, so buttons Blizzard hides (e.g.
-- disabled by a game rule) stay hidden. Notifications are watched with secure
-- post-hooks, not EventRegistry callbacks, so Blizzard's code isn't tainted.

local CHECK_INTERVAL = 5

-- notify: the button has a notification or flash on this client.
-- points: "when points to spend" makes sense for it.
local BUTTONS = {
	{ name = "CharacterMicroButton", label = "Character", notify = true, default = "notify" },
	{ name = "ProfessionMicroButton", label = "Professions", notify = true, default = "notify" },
	{ name = "SpellbookMicroButton", label = "Spellbook", notify = true, default = "notify" },
	{ name = "TalentMicroButton", label = "Talents", notify = true, points = true, default = "points" },
	{ name = "LegacyMicroButton", label = "Legacy", notify = true, points = true, default = "points" },
	{ name = "QuestLogMicroButton", label = "Quest Log", default = "hide" },
	{ name = "HousingMicroButton", label = "Housing", notify = true, default = "notify" },
	{ name = "GuildMicroButton", label = "Guild & Communities", notify = true, default = "notify" },
	{ name = "LFDMicroButton", label = "Group Finder", default = "hide" },
	{ name = "CollectionsMicroButton", label = "Collections", default = "hide" },
	{ name = "EJMicroButton", label = "Adventure Guide", notify = true, default = "notify" },
	{ name = "HelpMicroButton", label = "Help", default = "hide" },
	{ name = "StoreMicroButton", label = "Shop", notify = true, default = "notify" },
	{ name = "MainMenuMicroButton", label = "Game Menu", notify = true, default = "show" },
}

local MODE_LABELS = {
	show = "Always show",
	hide = "Hide",
	notify = "Show when it has a notification",
	points = "Show when there are points to spend",
}

local defaults = { enabled = false, hideBorderWhenEmpty = true, buttons = {} }
for _, b in ipairs(BUTTONS) do defaults.buttons[b.name] = b.default end

local M = {
	key = "microMenu",
	title = "Micro menu",
	defaults = defaults,
	BUTTONS = BUTTONS,
	MODE_LABELS = MODE_LABELS,
	HelpLines = {
		"/gilt micro on | off  (hide micro menu buttons as set in the options)",
	},
}
ns.MicroMenu = M

local db
local hooked = false
local hiddenByUs = {}  -- [button] = true
local enforcing = false
local queued = false
local stats = { checks = 0 }

---------------------------------------------------------------------------
-- What each button has going on
---------------------------------------------------------------------------
local function TalentPoints()
	if not C_ClassTalents then return false end
	local ok, a = pcall(C_ClassTalents.HasUnspentTalentPoints)
	if ok and a then return true end
	if C_ClassTalents.HasUnspentHeroTalentPoints then
		local ok2, b = pcall(C_ClassTalents.HasUnspentHeroTalentPoints)
		if ok2 and b then return true end
	end
	return false
end

local LEGACY_TREES = { "LEGACY_TREE_PROFESSIONS_ID", "LEGACY_TREE_ADVENTURE_ID", "LEGACY_TREE_PROGRESSION_ID" }

-- Unspent Legacy points (the trees share one currency; take the largest).
local function LegacyPoints()
	local consts = Constants and Constants.LegacyConsts
	if not (consts and C_Traits and C_Traits.GetConfigIDByTreeID and C_Traits.GetTreeCurrencyInfo) then return 0 end
	local best = 0
	for _, key in ipairs(LEGACY_TREES) do
		local treeID = consts[key]
		if treeID then
			local ok, configID = pcall(C_Traits.GetConfigIDByTreeID, treeID)
			if ok and configID then
				local ok2, info = pcall(C_Traits.GetTreeCurrencyInfo, configID, treeID, false)
				local q = ok2 and type(info) == "table" and info[1] and info[1].quantity
				if type(q) == "number" and q > best then best = q end
			end
		end
	end
	return best
end

local function HasPoints(name)
	if name == "TalentMicroButton" then return TalentPoints() end
	if name == "LegacyMicroButton" then return LegacyPoints() > 0 end
	return false
end

local function HasNotification(button)
	local note = button.HasNotification and button:HasNotification() or false
	local pulse = button.IsPulsing and button:IsPulsing() or false
	return note or pulse
end

local function Wanted(info, button)
	local mode = db.buttons[info.name] or info.default
	if mode == "hide" then return false end
	if mode == "notify" then return HasNotification(button) end
	if mode == "points" then return HasPoints(info.name) end
	return true
end

---------------------------------------------------------------------------
-- Show / hide
---------------------------------------------------------------------------
local function UpdateBorder()
	local menu = MicroMenu
	if not menu then return end
	local any = false
	for _, child in ipairs({ menu:GetChildren() }) do
		if child.layoutIndex and child:IsShown() then
			any = true
			break
		end
	end
	local show = any or not (db.enabled and db.hideBorderWhenEmpty)
	for _, key in ipairs({ "BorderArt", "BackgroundArt" }) do
		if menu[key] then menu[key]:SetShown(show) end
	end
end

-- Width the menu would have with every button we hid shown again, in the
-- container's units (nil if it doesn't apply: vertical/stacked/moved menu).
local function FullMenuWidth(menu)
	if not menu.isHorizontal or menu.isStacked then return nil end
	local total, n = 0, 0
	for _, child in ipairs({ menu:GetChildren() }) do
		if child.layoutIndex and (child:IsShown() or hiddenByUs[child]) then
			total = total + child:GetWidth()
			n = n + 1
		end
	end
	if n == 0 then return nil end
	return (total + (menu.childXPadding or 0) * (n - 1)) * menu:GetScale()
end

-- Runs after Blizzard's own layout, which anchors the menu to a corner of the
-- (shrunken) container. Pin the menu's right edge to where the full-size
-- container's right edge is instead.
local function AlignRight()
	if not (db and db.enabled and next(hiddenByUs)) then return end
	local menu, container = MicroMenu, MicroMenuContainer
	if not (menu and container) or menu:GetParent() ~= container then return end
	local full = FullMenuWidth(menu)
	if not full then return end
	local containerPoint = container:GetPoint(1)
	if not containerPoint then return end
	-- The container's anchor point stays put when it resizes; measure from it.
	local horiz, dx
	if containerPoint:find("LEFT") then
		horiz, dx = "LEFT", full
	elseif containerPoint:find("RIGHT") then
		horiz, dx = "RIGHT", 0
	else
		horiz, dx = "", full / 2
	end
	local menuPoint = menu:GetPoint(1)
	local vert = (menuPoint and menuPoint:find("TOP")) and "TOP" or "BOTTOM"
	menu:ClearAllPoints()
	menu:SetPoint(vert .. "RIGHT", container, vert .. horiz, dx / menu:GetScale(), 0)
	stats.aligned = ("%sRIGHT -> container %s%s %+.1f (container anchored %s)"):format(
		vert, vert, horiz, dx, containerPoint)
end

local function AlignRightSafe()
	ns.Try("micro menu align", AlignRight)
end

local function Enforce()
	queued = false
	if not hooked or enforcing then return end
	enforcing = true
	stats.checks = stats.checks + 1
	if not db.enabled then
		for button in pairs(hiddenByUs) do button:Show() end
		wipe(hiddenByUs)
	else
		for _, info in ipairs(BUTTONS) do
			local button = _G[info.name]
			-- Only buttons Blizzard actually put in the menu.
			if button and button:GetParent() == MicroMenu then
				local want = Wanted(info, button)
				if not want and button:IsShown() then
					hiddenByUs[button] = true
					button:Hide()
				elseif want and hiddenByUs[button] then
					hiddenByUs[button] = nil
					button:Show()
				end
			end
		end
	end
	UpdateBorder()
	enforcing = false
	AlignRight()
end

-- Coalesce bursts of updates into one check on the next frame.
local function Queue()
	if queued or not hooked then return end
	queued = true
	C_Timer.After(0, function() ns.Try("micro menu", Enforce) end)
end

-- Right away, inside Blizzard's own update: a button Blizzard just showed is
-- hidden again before the frame is drawn, so it never flickers on screen.
local function EnforceNow()
	if not hooked or enforcing then return end
	ns.Try("micro menu", Enforce)
end

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:SetScript("OnEvent", Queue)

function M.OnLogin(savedDB)
	db = savedDB
	if not MicroMenu then
		ns.SetError("micro menu setup", "MicroMenu not found on this client")
		return
	end
	for _, info in ipairs(BUTTONS) do
		local button = _G[info.name]
		if button then
			-- Blizzard showing a button we want hidden: hide it again.
			button:HookScript("OnShow", EnforceNow)
			if button.SetHasNotification then
				hooksecurefunc(button, "SetHasNotification", EnforceNow)
			end
		end
	end
	-- Re-align after every Blizzard layout pass (button shown/hidden, Edit Mode).
	if MicroMenuContainer and MicroMenuContainer.Layout then
		hooksecurefunc(MicroMenuContainer, "Layout", AlignRightSafe)
	end
	if MicroMenu.Layout then
		hooksecurefunc(MicroMenu, "Layout", AlignRightSafe)
	end
	for _, fn in ipairs({ "UpdateMicroButtons", "MicroButtonPulse", "MicroButtonPulseStop",
		"MicroMenuBar_SetFullScreenFrame", "MicroMenuBar_ClearFullScreenFrame" }) do
		if _G[fn] then hooksecurefunc(fn, EnforceNow) end
	end
	for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_LEVEL_CHANGED", "PLAYER_TALENT_UPDATE",
		"TRAIT_CONFIG_UPDATED", "TRAIT_TREE_CURRENCY_INFO_UPDATED", "CURRENCY_DISPLAY_UPDATE" }) do
		pcall(events.RegisterEvent, events, ev)
	end
	-- Safety net for signals without an event (cheap: 14 buttons).
	local acc = 0
	events:SetScript("OnUpdate", function(_, dt)
		acc = acc + dt
		if acc < CHECK_INTERVAL then return end
		acc = 0
		if db.enabled then Queue() end
	end)
	hooked = true
	Queue()
end

function M.OnSettingChanged(savedDB)
	db = savedDB
	Queue()
end

function M.Slash(savedDB, msg)
	if msg == "micro on" or msg == "micro off" then
		savedDB.enabled = (msg == "micro on")
		ns.SettingChanged(M)
		ns.Msg("micro menu hiding: " .. (savedDB.enabled and "on" or "off"))
		if ns.RefreshOptions then ns.RefreshOptions() end
		return true
	end
end

function M.Debug(savedDB)
	ns.Msg(("enabled: %s | checks: %d | legacy points: %d | talent points: %s"):format(
		tostring(savedDB.enabled), stats.checks, LegacyPoints(), tostring(TalentPoints())))
	ns.Msg("  right-align: " .. (stats.aligned or "not applied yet"))
	for _, info in ipairs(BUTTONS) do
		local button = _G[info.name]
		if button then
			ns.Msg(("  %s: %s | in menu: %s | shown: %s | hidden by us: %s | badge: %s | flashing: %s"):format(
				info.label, savedDB.buttons[info.name] or info.default, tostring(button:GetParent() == MicroMenu),
				tostring(button:IsShown()), tostring(hiddenByUs[button] or false),
				tostring(button.HasNotification and button:HasNotification() or false),
				tostring(button.IsPulsing and button:IsPulsing() or false)))
		else
			ns.Msg("  " .. info.label .. ": not on this client")
		end
	end
end

ns.RegisterModule(M)
