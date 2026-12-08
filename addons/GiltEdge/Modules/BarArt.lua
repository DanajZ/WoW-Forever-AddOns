local _, ns = ...

-- Bar art on the other action bars
--
-- Only the main action bar has bar art on this client, with a "Hide Bar Art"
-- setting in Edit Mode. This gives action bars 2-8 the same art (off by
-- default), each with its own "Hide Bar Art" checkbox in Edit Mode.
--
-- The main bar's art (Blizzard_ActionBar Mainline/MainActionBar.xml and
-- ActionButtonOverrides.lua) is:
--   * BorderArt: the UI-HUD-ActionBar-Frame atlas behind the bar, from
--     (-6, 6) to (4, -5) around it, scaled with the Icon Size setting.
--   * Per button: SlotArt shown instead of SlotBackground, and the
--     IconFrame / IconFrame-Down atlases (46x45) instead of the "AddRow"
--     ones (51x51) that the other bars use.
--   * Divider notches between neighboring shown buttons, only on a single
--     row with the minimum icon padding.
-- The gryphons (end caps) belong to the main bar only and aren't copied.
--
-- Taint: nothing here writes fields on Blizzard's bars or buttons, and the
-- art lives in our own frames (parented to UIParent and anchored to the
-- bar), so the bars' layout code never sees our regions. Blizzard's code is
-- followed with secure post-hooks only. Vertical bars (4 and 5 by default)
-- get the same frame texture rotated a quarter turn.

local ATLAS_FRAME = "UI-HUD-ActionBar-Frame"
local DIVIDER_H = "HorizontalDividerTemplate" -- between buttons on a horizontal bar
local DIVIDER_V = "VerticalDividerTemplate"

-- BorderArt's offsets from MainActionBar.xml.
local INSET_LEFT, INSET_TOP, INSET_RIGHT, INSET_BOTTOM = -6, 6, 4, -5

local BARS = {
	{ name = "MultiBarBottomLeft", fallback = "Action Bar 2" },
	{ name = "MultiBarBottomRight", fallback = "Action Bar 3" },
	{ name = "MultiBarRight", fallback = "Action Bar 4" },
	{ name = "MultiBarLeft", fallback = "Action Bar 5" },
	{ name = "MultiBar5", fallback = "Action Bar 6" },
	{ name = "MultiBar6", fallback = "Action Bar 7" },
	{ name = "MultiBar7", fallback = "Action Bar 8" },
}

local hideArtDefaults = {}
for _, entry in ipairs(BARS) do hideArtDefaults[entry.name] = true end -- off until the player turns it on

local M = {
	key = "barArt",
	title = "Action bar art",
	defaults = {
		hideArt = hideArtDefaults, -- [bar frame name] = true to hide that bar's art
	},
	BARS = BARS,
	HelpLines = {
		"/gilt barart show | hide  (bar art on action bars 2-8; per bar in Edit Mode or the options)",
	},
}
ns.BarArt = M

local db
local states = {}      -- [bar] = { entry, bar, art, border, dividersH = {}, dividersV = {}, styled, ... }
local pending = false
local editCheck
local stats = { refreshes = 0, rotation = "untested" }

---------------------------------------------------------------------------
-- Buttons
---------------------------------------------------------------------------
-- Same as BaseActionButtonMixin:UpdateButtonArt (Mainline) with and without art.
local function StyleButton(button, withArt)
	local normal = button.NormalTexture or button:GetNormalTexture()
	local pushed = button.PushedTexture or button:GetPushedTexture()
	if not (button.SlotArt and button.SlotBackground and normal and pushed) then return end
	button.SlotArt:SetShown(withArt)
	button.SlotBackground:SetShown(not withArt)
	if withArt then
		button:SetNormalAtlas("UI-HUD-ActionBar-IconFrame")
		normal:SetDrawLayer("OVERLAY")
		normal:SetSize(46, 45)
		button:SetPushedAtlas("UI-HUD-ActionBar-IconFrame-Down")
		pushed:SetDrawLayer("OVERLAY")
		pushed:SetSize(46, 45)
	else
		button:SetNormalAtlas("UI-HUD-ActionBar-IconFrame-AddRow")
		normal:SetDrawLayer("OVERLAY")
		normal:SetSize(51, 51)
		button:SetPushedAtlas("UI-HUD-ActionBar-IconFrame-AddRow-Down")
		pushed:SetDrawLayer("OVERLAY")
		pushed:SetSize(51, 51)
	end
end

local function WantsArt(state)
	return not db.hideArt[state.entry.name]
end

-- Restyles the buttons only when the setting changes, so a bar left at the
-- stock look is never touched.
local function StyleButtons(state)
	local want = WantsArt(state)
	if state.styled == want then return end
	if not want and state.styled == nil then
		state.styled = false
		return
	end
	for _, button in ipairs(state.bar.actionButtons or {}) do
		StyleButton(button, want)
	end
	state.styled = want
end

---------------------------------------------------------------------------
-- Frame texture and dividers
---------------------------------------------------------------------------
local function IconScale(bar)
	local first = bar.actionButtons and bar.actionButtons[1]
	local container = first and first.container
	return container and container:GetScale() or 1
end

local function PlaceBorder(state)
	local bar, art, border = state.bar, state.art, state.border
	border:ClearAllPoints()
	if bar.isHorizontal ~= false then
		if border.SetRotation then border:SetRotation(0) end
		border:SetPoint("TOPLEFT", bar, "TOPLEFT", INSET_LEFT, INSET_TOP)
		border:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", INSET_RIGHT, INSET_BOTTOM)
		border:Show()
		return
	end

	-- Vertical: the horizontal art turned a quarter turn counterclockwise,
	-- so its top edge faces left, toward the middle of the screen. The
	-- texture's own rect stays unrotated, so its size is given lying down.
	if not border.SetRotation then
		border:Hide()
		stats.rotation = "not available"
		return
	end
	local w, h = bar:GetSize()
	local k = bar:GetEffectiveScale() / art:GetEffectiveScale()
	border:SetSize(h * k + (INSET_RIGHT - INSET_LEFT), w * k + (INSET_TOP - INSET_BOTTOM))
	-- The horizontal art's center offset (-1, 0.5) turned the same way.
	border:SetPoint("CENTER", bar, "CENTER", -0.5, -1)
	local ok, err = pcall(border.SetRotation, border, math.pi / 2)
	stats.rotation = ok and "ok" or tostring(err)
	border:SetShown(ok)
end

local function AcquireDivider(state, list, template, index)
	local divider = list[index]
	if divider then return divider end
	local ok, frame = pcall(CreateFrame, "Frame", nil, state.dividerParent, template)
	if not ok or not frame then
		ns.SetError("barArt dividers", "couldn't create " .. template .. ": " .. tostring(frame))
		return nil
	end
	list[index] = frame
	return frame
end

-- MainActionBarMixin:UpdateDividers, with our own frames.
local function PlaceDividers(state)
	local bar = state.bar
	local horizontal = bar.isHorizontal ~= false
	local list = horizontal and state.dividersH or state.dividersV
	local count = 0

	local minPadding = bar.minButtonPadding or 2
	if (bar.numRows or 1) <= 1 and (bar.buttonPadding or minPadding) <= minPadding then
		local lastShown = false
		for _, button in ipairs(bar.actionButtons or {}) do
			if button:IsShown() then
				if lastShown then
					local divider = AcquireDivider(state, list, horizontal and DIVIDER_H or DIVIDER_V, count + 1)
					if divider then
						count = count + 1
						divider:ClearAllPoints()
						if horizontal then
							divider:SetPoint("TOP", button, "TOP", 0, 0)
							divider:SetPoint("BOTTOM", button, "BOTTOM", 0, 0)
							divider:SetPoint("RIGHT", button, "LEFT", 5, 0)
						else
							divider:SetPoint("LEFT", button, "LEFT", 0, 0)
							divider:SetPoint("RIGHT", button, "RIGHT", 0, 0)
							divider:SetPoint("BOTTOM", button, "TOP", 0, -5)
						end
						divider:Show()
					end
				end
				lastShown = true
			else
				lastShown = false
			end
		end
	end

	for i = count + 1, #list do list[i]:Hide() end
	local other = horizontal and state.dividersV or state.dividersH
	for _, divider in ipairs(other) do divider:Hide() end
	state.numDividers = count
end

local function UpdateBar(state)
	StyleButtons(state)
	local bar, art = state.bar, state.art
	if not WantsArt(state) or not bar:IsShown() then
		art:Hide()
		return
	end
	-- BorderArt and the buttons share the Icon Size scale on the main bar.
	art:SetScale(IconScale(bar))
	art:SetFrameStrata(bar:GetFrameStrata())
	art:SetFrameLevel(bar:GetFrameLevel())
	state.dividerParent:SetFrameLevel(bar:GetFrameLevel() + 1) -- above the frame, under the buttons
	art:Show()
	PlaceBorder(state)
	PlaceDividers(state)
end

local function RefreshAll()
	pending = false
	stats.refreshes = stats.refreshes + 1
	for _, state in pairs(states) do
		ns.Try("barArt " .. state.entry.name, UpdateBar, state)
	end
end

-- Many Blizzard updates come in bursts (a settings change re-lays out every
-- bar), so they're gathered into one refresh on the next frame.
local function QueueRefresh()
	if pending then return end
	pending = true
	C_Timer.After(0, RefreshAll)
end

---------------------------------------------------------------------------
-- Setup per bar
---------------------------------------------------------------------------
local function BarLabel(entry, bar)
	if bar.GetSystemName then
		local ok, name = pcall(bar.GetSystemName, bar)
		if ok and type(name) == "string" and name ~= "" then return name end
	end
	return entry.fallback
end

local function SetupBar(entry)
	local bar = _G[entry.name]
	if not (bar and bar.actionButtons) then return end
	entry.label = BarLabel(entry, bar)

	local art = CreateFrame("Frame", nil, UIParent)
	art:Hide()
	local border = art:CreateTexture(nil, "BACKGROUND", nil, -3)
	border:SetAtlas(ATLAS_FRAME)
	local dividerParent = CreateFrame("Frame", nil, art)
	dividerParent:SetAllPoints()

	local state = {
		entry = entry, bar = bar, art = art, border = border, dividerParent = dividerParent,
		dividersH = {}, dividersV = {}, numDividers = 0,
	}
	states[bar] = state

	bar:HookScript("OnShow", QueueRefresh)
	bar:HookScript("OnHide", function() art:Hide() end)
	bar:HookScript("OnSizeChanged", QueueRefresh)
	for _, method in ipairs({ "UpdateGridLayout", "UpdateShownButtons", "UpdateFrameStrata",
		"UpdateSystemSettingIconSize", "UpdateSystemSettingIconPadding", "UpdateSystemSettingNumRows",
		"UpdateSystemSettingOrientation" }) do
		if type(bar[method]) == "function" then
			hooksecurefunc(bar, method, QueueRefresh)
		end
	end
	-- Empty buttons come and go (Always Show Buttons off, dragging a spell).
	for _, button in ipairs(bar.actionButtons) do
		button:HookScript("OnShow", QueueRefresh)
		button:HookScript("OnHide", QueueRefresh)
	end
end

---------------------------------------------------------------------------
-- Edit Mode: "Hide Bar Art" for the selected bar
---------------------------------------------------------------------------
-- Same approach as the Experience Bar checkbox (PlayerXP.lua): Blizzard's
-- checkbox template, under the dialog's buttons, with our own handlers so
-- nothing is written into Edit Mode's layout data.
local function CheckLabel()
	return HUD_EDIT_MODE_SETTING_ACTION_BAR_HIDE_BAR_ART or "Hide Bar Art"
end

local function UpdateEditModeCheck(dialog)
	if not editCheck then return end
	local state = dialog.attachedToSystem and states[dialog.attachedToSystem]
	editCheck.state = state
	editCheck:SetShown(state ~= nil)
	if state then
		editCheck.checked = db.hideArt[state.entry.name] and true or false
		editCheck.Button:SetChecked(editCheck.checked)
	end
end

local function BuildEditModeCheck()
	local dialog = EditModeSystemSettingsDialog
	if editCheck or not (dialog and dialog.Buttons and dialog.UpdateSettings) then return end
	local ok, frame = pcall(CreateFrame, "Frame", nil, dialog, "EditModeSettingCheckboxTemplate")
	if not ok or not frame or not frame.Button then
		ns.SetError("barArt edit mode", "couldn't create the Edit Mode checkbox: " .. tostring(frame))
		return
	end
	editCheck = frame
	editCheck:SetPoint("TOPLEFT", dialog.Buttons, "BOTTOMLEFT", 0, -4)
	editCheck.Label:SetText(CheckLabel())
	if editCheck.Layout then editCheck:Layout() end

	editCheck.OnCheckButtonClick = function(self)
		if not self.state then return end
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		self.checked = not self.checked
		db.hideArt[self.state.entry.name] = self.checked
		ns.SettingChanged(M)
		if ns.RefreshOptions then ns.RefreshOptions() end
	end
	editCheck.OnEnter = function(self)
		GameTooltip:SetOwner(self.Button, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, CheckLabel())
		GameTooltip_AddNormalLine(GameTooltip, "Added by Gilt Edge. Hides this bar's frame art, button slots "
			.. "and dividers, like the main action bar's setting.")
		GameTooltip:Show()
	end
	editCheck.OnLeave = function(self)
		if GameTooltip:GetOwner() == self.Button then GameTooltip:Hide() end
	end
	editCheck:Hide()

	hooksecurefunc(dialog, "UpdateSettings", function(self)
		ns.Try("barArt edit mode", UpdateEditModeCheck, self)
	end)
end

---------------------------------------------------------------------------
-- Module hooks
---------------------------------------------------------------------------
function M.OnLogin(saved)
	db = saved
	for _, entry in ipairs(BARS) do
		ns.Try("barArt setup " .. entry.name, SetupBar, entry)
	end
	ns.Try("barArt edit mode", BuildEditModeCheck)
	-- Edit Mode applies the layout (orientation, rows, icon size) after login.
	local ev = CreateFrame("Frame")
	ev:RegisterEvent("PLAYER_ENTERING_WORLD")
	ev:RegisterEvent("EDIT_MODE_LAYOUTS_UPDATED")
	ev:SetScript("OnEvent", QueueRefresh)
	RefreshAll()
end

function M.OnSettingChanged(saved)
	db = saved
	RefreshAll()
	if editCheck and editCheck:IsShown() and EditModeSystemSettingsDialog then
		UpdateEditModeCheck(EditModeSystemSettingsDialog)
	end
end

function M.Slash(saved, msg)
	local cmd = msg:match("^barart%s*(%S*)")
	if not cmd then return false end
	db = saved
	if cmd == "show" or cmd == "hide" then
		for _, entry in ipairs(BARS) do db.hideArt[entry.name] = cmd == "hide" end
		ns.Msg("bar art on action bars 2-8 " .. (cmd == "hide" and "hidden." or "shown."))
		ns.SettingChanged(M)
		if ns.RefreshOptions then ns.RefreshOptions() end
	else
		for _, line in ipairs(M.HelpLines) do ns.Msg(line) end
	end
	return true
end

function M.Debug(saved)
	ns.Msg(("refreshes=%d rotation=%s editCheck=%s"):format(stats.refreshes, stats.rotation,
		tostring(editCheck ~= nil)))
	for _, entry in ipairs(BARS) do
		local bar = _G[entry.name]
		local state = bar and states[bar]
		if not state then
			ns.Msg(("%s: %s"):format(entry.name, bar and "not set up" or "missing"))
		else
			ns.Msg(("%s (%s): hide=%s shown=%s art=%s styled=%s horiz=%s rows=%s pad=%s scale=%.2f dividers=%d"):format(
				entry.name, entry.label or "?", tostring(saved.hideArt[entry.name]), tostring(bar:IsShown()),
				tostring(state.art:IsShown()), tostring(state.styled), tostring(bar.isHorizontal ~= false),
				tostring(bar.numRows), tostring(bar.buttonPadding), IconScale(bar), state.numDividers or 0))
		end
	end
end

ns.RegisterModule(M)
