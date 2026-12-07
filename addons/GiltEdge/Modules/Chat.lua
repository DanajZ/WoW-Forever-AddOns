local _, ns = ...

-- Chat window
--
-- Fade: after a few seconds with the mouse away from the chat, no new
-- messages and nothing being typed, the chat windows (text, background, side
-- buttons, the docked tabs and the chat box) fade to a chosen opacity. Moving the mouse
-- over the chat, a new message or opening the edit box brings them back.
-- Only SetAlpha on the chat frames themselves and on GeneralDockManager (the
-- docked tabs' parent): Blizzard fades the background, tabs and button frame
-- inside them, so our alpha multiplies with theirs instead of fighting it.
-- Undocked tabs are left alone; Blizzard already hides them on mouse out.
-- New messages are seen through hooksecurefunc on AddMessage, which never
-- taints Blizzard's code, and the message itself is never read.
--
-- Social button: QuickJoinToastButton (friends count, above the chat's side
-- buttons). Hidden like the micro menu buttons: Hide() plus an OnShow hook
-- that hides it again when Blizzard shows it. We only show it again if we
-- were the ones who hid it.

local CHECK_INTERVAL = 0.1
local FADE_OUT_TIME = 1.5 -- seconds from full to faded
local FADE_IN_TIME = 0.2

local M = {
	key = "chat",
	title = "Chat",
	defaults = {
		fade = false,
		fadeDelay = 10,     -- seconds before fading
		fadeAlpha = 0,      -- percent opacity when faded
		showOnMessage = true,
		hideSocial = false,
	},
	HelpLines = {
		"/gilt chat fade on | off  (fade the chat window while you're not using it)",
		"/gilt chat social show | hide  (the social / friends button above the chat)",
	},
}
ns.Chat = M

local db
local hooked = false
local alpha = 1          -- current alpha of the faded frames
local idle = 0           -- seconds since the chat was last in use
local touched = {}       -- [frame] = true, frames we've set an alpha on
local msgHooked = {}     -- [chatFrame] = true
local socialHiddenByUs = false
local stats = { messages = 0 }

---------------------------------------------------------------------------
-- Fade
---------------------------------------------------------------------------
local function ChatFrames()
	local list = {}
	if CHAT_FRAMES then
		for _, name in pairs(CHAT_FRAMES) do
			local f = _G[name]
			if f then list[#list + 1] = f end
		end
	else
		for i = 1, (NUM_CHAT_WINDOWS or 10) do
			local f = _G["ChatFrame" .. i]
			if f then list[#list + 1] = f end
		end
	end
	return list
end

local function EditBoxOf(f)
	return f.editBox or _G[f:GetName() .. "EditBox"]
end

local function OnMessage(frame)
	if db and db.fade and db.showOnMessage and frame:IsVisible() then
		idle = 0
		stats.messages = stats.messages + 1
	end
end

local function HookMessages(frames)
	for _, f in ipairs(frames) do
		if not msgHooked[f] and f.AddMessage then
			msgHooked[f] = true
			hooksecurefunc(f, "AddMessage", OnMessage)
		end
	end
end

-- Is the player using the chat right now?
local function InUse(frames)
	if MOVING_CHATFRAME then return "moving" end
	if GeneralDockManager and GeneralDockManager:IsVisible() and GeneralDockManager:IsMouseOver() then
		return "tabs"
	end
	if QuickJoinToastButton and QuickJoinToastButton:IsVisible() and QuickJoinToastButton:IsMouseOver() then
		return "social"
	end
	for _, f in ipairs(frames) do
		if f:IsVisible() then
			-- Same margins Blizzard's FCF_OnUpdate uses (room for the tab above).
			if f:IsMouseOver(28, -2, -2, 2) then return "mouse" end
			if f.buttonFrame and f.buttonFrame:IsMouseOver() then return "buttons" end
		end
		local edit = EditBoxOf(f)
		if edit and edit:HasFocus() then return "typing" end
		if edit and edit:IsVisible() and edit:IsMouseOver() then return "chat box" end
	end
	if ChatConfigFrame and ChatConfigFrame:IsShown() then return "settings" end
	return nil
end

-- The chat boxes (ChatFrameNEditBox) are parented to UIParent, so the chat
-- frame's alpha doesn't reach them, and Blizzard sets their alpha itself
-- (0.35 inactive, 1 while typing). Remember the alpha Blizzard asks for and
-- apply ours on top of it, from a SetAlpha post-hook and on every update.
local editBase = {}      -- [editBox] = alpha Blizzard last set
local settingEdit = false

local function SetEditAlpha(box)
	settingEdit = true
	box:SetAlpha((editBase[box] or 1) * alpha)
	settingEdit = false
end

local function HookEditBox(box)
	if editBase[box] then return end
	editBase[box] = box:GetAlpha()
	hooksecurefunc(box, "SetAlpha", function(self, a)
		if settingEdit then return end
		editBase[self] = a
		if alpha ~= 1 then SetEditAlpha(self) end
	end)
end

local function SetAlphaAll(frames, a)
	for _, f in ipairs(frames) do
		f:SetAlpha(a)
		touched[f] = true
		local box = EditBoxOf(f)
		if box then
			HookEditBox(box)
			SetEditAlpha(box)
		end
	end
	if GeneralDockManager then
		GeneralDockManager:SetAlpha(a)
		touched[GeneralDockManager] = true
	end
end

local function RestoreAlpha()
	for f in pairs(touched) do f:SetAlpha(1) end
	wipe(touched)
	alpha = 1
	for box in pairs(editBase) do SetEditAlpha(box) end
end

local acc = 0
local function OnUpdate(_, dt)
	acc = acc + dt
	local animating = alpha ~= 1 and alpha ~= (db.fadeAlpha / 100)
	if acc < CHECK_INTERVAL and not animating then return end
	local step = acc
	acc = 0

	local frames = ChatFrames()
	HookMessages(frames)
	local why = InUse(frames)
	stats.inUse = why
	if why then idle = 0 else idle = idle + step end

	local target = (idle >= db.fadeDelay) and (db.fadeAlpha / 100) or 1
	if alpha ~= target then
		if target > alpha then
			alpha = math.min(target, alpha + step / FADE_IN_TIME)
		else
			alpha = math.max(target, alpha - step / FADE_OUT_TIME)
		end
	end
	SetAlphaAll(frames, alpha)
end

local driver = CreateFrame("Frame")

local function SafeUpdate(self, dt)
	local ok, err = pcall(OnUpdate, self, dt)
	if not ok then
		ns.SetError("chat fade", err)
		self:SetScript("OnUpdate", nil) -- stop instead of erroring every frame
		RestoreAlpha()
	end
end

local function ApplyFade()
	if db.fade then
		idle = 0
		driver:SetScript("OnUpdate", SafeUpdate)
	else
		driver:SetScript("OnUpdate", nil)
		RestoreAlpha()
	end
end

---------------------------------------------------------------------------
-- Social button
---------------------------------------------------------------------------
local function ApplySocial()
	local b = QuickJoinToastButton
	if not b then return end
	if db.hideSocial then
		if b:IsShown() then
			socialHiddenByUs = true
			b:Hide()
		end
	elseif socialHiddenByUs then
		socialHiddenByUs = false
		b:Show()
	end
end

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------
function M.OnLogin(savedDB)
	db = savedDB
	if QuickJoinToastButton then
		-- Blizzard shows it on login and on input-mode changes; hide it again.
		QuickJoinToastButton:HookScript("OnShow", function()
			if db.hideSocial then ns.Try("chat social", ApplySocial) end
		end)
	end
	hooked = true
	ApplyFade()
	ApplySocial()
end

function M.OnSettingChanged(savedDB)
	db = savedDB
	if not hooked then return end
	ApplyFade()
	ApplySocial()
end

function M.Slash(savedDB, msg)
	local what, arg = msg:match("^chat (%a+) (%a+)$")
	if what == "fade" and (arg == "on" or arg == "off") then
		savedDB.fade = (arg == "on")
		ns.Msg("chat fade: " .. arg)
	elseif what == "social" and (arg == "show" or arg == "hide") then
		savedDB.hideSocial = (arg == "hide")
		ns.Msg("social button: " .. (savedDB.hideSocial and "hidden" or "shown"))
	else
		return false
	end
	ns.SettingChanged(M)
	if ns.RefreshOptions then ns.RefreshOptions() end
	return true
end

function M.Debug(savedDB)
	local n = 0
	for _ in pairs(msgHooked) do n = n + 1 end
	ns.Msg(("fade: %s | delay: %ds | faded opacity: %d%% | on message: %s | alpha now: %.2f | idle: %.1fs | in use: %s"):format(
		tostring(savedDB.fade), savedDB.fadeDelay, savedDB.fadeAlpha, tostring(savedDB.showOnMessage),
		alpha, idle, tostring(stats.inUse or "no")))
	ns.Msg(("  chat frames hooked: %d | messages seen: %d"):format(n, stats.messages))
	local b = QuickJoinToastButton
	ns.Msg(("  social button: %s | hide option: %s | hidden by us: %s"):format(
		b and (b:IsShown() and "shown" or "hidden") or "not on this client",
		tostring(savedDB.hideSocial), tostring(socialHiddenByUs)))
end

ns.RegisterModule(M)
