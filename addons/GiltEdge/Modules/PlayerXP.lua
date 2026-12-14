local _, ns = ...

-- XP in the player frame's name strip
--
-- Fills the strip behind the player's name (between the portrait and the
-- health bar) with experience progress, using the same atlases as Blizzard's
-- XP bar: purple fill normally, blue fill while rested, and the lighter
-- "prediction" segment showing how far rested XP reaches.
--
-- Layout (Camelot PlayerFrame.lua): PlayerName is centered at (149, -37) from
-- the frame's top left and the health bar starts at x=87, 124 wide, top at
-- y=-43. The strip is that space.
--
-- Frame levels: PlayerFrameContainer (frame art) sits at PlayerFrame+1 and
-- PlayerFrameContentMain (name, level circle, bars) at +2. The XP fill uses
-- the +1 level so it draws over the frame art but under the name text.
--
-- Text works like Blizzard's bar text: "1,234 / 5,678" where the name is
-- (the name is faded out while it shows) and the percent at the right end.
-- It shows on mouseover of the strip, always, or never. Hover is detected
-- with a throttled IsMouseOver check while the mouse is on the PlayerFrame,
-- so nothing of ours takes mouse input from the secure unit button.

local ANIM_TIME = 0.6     -- seconds for the fill to catch up after an XP gain
local TEST_TIME = 2.5     -- seconds for the /gilt xp test sweep
local HOVER_CHECK = 0.05  -- seconds between strip mouseover checks

local STRIP_LEFT = 87
local STRIP_BOTTOM = -43
local STRIP_WIDTH = 124
local STRIP_HEIGHT = 12   -- the name's row; the text uses it whatever the fill height
local TEXT_INSET = 4      -- gap between the percent and the strip's right end

local ATLAS_XP = "UI-HUD-ExperienceBar-Fill-Experience"
local ATLAS_RESTED = "UI-HUD-ExperienceBar-Fill-Rested"
local ATLAS_PREDICTION = "UI-HUD-ExperienceBar-Fill-Prediction"

local M = {
	key = "playerXP",
	title = "Player frame XP",
	defaults = {
		enabled = false,
		height = 11,
		alpha = 60,     -- percent
		x = 0,
		y = 0,
		widthAdjust = 0,
		rested = true,
		tooltip = true,
		text = "hover",  -- hover | always | never
		hideName = false,
		hideStockBar = false,  -- Blizzard's experience bar at the bottom of the screen
	},
	TEXT_MODES = {
		{ value = "hover", text = "On mouseover" },
		{ value = "always", text = "Always" },
		{ value = "never", text = "Never" },
	},
	HelpLines = {
		"/gilt xp on | off  (XP fill behind your name on the player frame)",
		"/gilt xp text hover | always | never  (XP numbers in the name strip)",
		"/gilt xp name show | hide  (always hide your name on the player frame)",
		"/gilt xp bar show | hide  (Blizzard's experience bar at the bottom of the screen)",
		"/gilt xp height <n>  |  /gilt xp move <x> <y>  |  /gilt xp width <+/-n>",
		"/gilt xp test  (sweep the fill 0-100% to preview it)",
	},
}
ns.PlayerXP = M

local db
local bar, prediction
local textFrame, valueText, pctText
local hovering = false
local nameHiddenByUs = false
local hoverWatcher
local shown = 0
local target = 0
local wrapPending = false
local lastLevel
local testElapsed
local stats = { updates = 0, hidden = "" }

---------------------------------------------------------------------------
-- XP state
---------------------------------------------------------------------------
local function AtMaxLevel()
	local level = UnitLevel("player")
	local maxLevel
	if GameRulesUtil and GameRulesUtil.GetEffectiveMaxLevelForPlayer then
		local ok, v = pcall(GameRulesUtil.GetEffectiveMaxLevelForPlayer)
		if ok then maxLevel = v end
	end
	if not maxLevel and GetMaxLevelForPlayerExpansion then
		local ok, v = pcall(GetMaxLevelForPlayerExpansion)
		if ok then maxLevel = v end
	end
	return maxLevel and level >= maxLevel
end

-- Why the fill shouldn't show right now, or nil if it should.
local function HiddenReason()
	if not db.enabled then return "disabled" end
	if IsXPUserDisabled and IsXPUserDisabled() then return "xp gain turned off" end
	if AtMaxLevel() then return "max level" end
	if (UnitXPMax("player") or 0) <= 0 then return "no xp data" end
	if UnitHasVehiclePlayerFrameUI and UnitHasVehiclePlayerFrameUI("player") then return "in vehicle" end
	return nil
end

local function XPFractions()
	local cur, max = UnitXP("player") or 0, UnitXPMax("player") or 0
	if max <= 0 then return 0, 0 end
	local rested = GetXPExhaustion and GetXPExhaustion() or 0
	return cur / max, math.min((cur + (rested or 0)) / max, 1)
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local function UpdatePrediction()
	local cur, withRested = XPFractions()
	if db.rested and withRested > cur and not testElapsed then
		local w = bar:GetWidth()
		prediction:ClearAllPoints()
		prediction:SetPoint("TOPLEFT", bar, "TOPLEFT", w * shown, 0)
		prediction:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", w * shown, 0)
		prediction:SetWidth(math.max(w * (withRested - shown), 0.01))
		prediction:SetTexCoord(shown, withRested, 0, 1)
		prediction:Show()
	else
		prediction:Hide()
	end
end

local function Draw(fraction)
	bar:SetValue(math.max(0, math.min(fraction, 1)))
	UpdatePrediction()
end

local function OnUpdate(_, elapsed)
	if testElapsed then
		testElapsed = testElapsed + elapsed
		local f = testElapsed / TEST_TIME
		if f >= 1.4 then
			testElapsed = nil
			shown = 0
			M.Refresh()
			return
		end
		Draw(math.min(f, 1))
		return
	end

	local goal = wrapPending and 1 or target
	local step = elapsed / ANIM_TIME
	if shown < goal then
		shown = math.min(shown + step, goal)
	else
		shown = math.max(shown - step, goal)
	end
	if wrapPending and shown >= 1 then
		wrapPending = false
		shown = 0
	end
	Draw(shown)
	if not wrapPending and shown == target then
		bar:SetScript("OnUpdate", nil)
	end
end

---------------------------------------------------------------------------
-- Text and the player's name
---------------------------------------------------------------------------
local function FormatNumber(n)
	if BreakUpLargeNumbers then return BreakUpLargeNumbers(n) end
	return tostring(n)
end

local function AbbreviateNumber(n)
	if AbbreviateLargeNumbers then return AbbreviateLargeNumbers(n) end
	return FormatNumber(n)
end

local function SetNameHidden(hide)
	if not PlayerName then return end
	if hide then
		pcall(PlayerName.SetAlpha, PlayerName, 0)
		nameHiddenByUs = true
	elseif nameHiddenByUs then
		-- Only undo our own change, so other addons' name tweaks are left alone.
		pcall(PlayerName.SetAlpha, PlayerName, 1)
		nameHiddenByUs = false
	end
end

local function UpdateText()
	if not textFrame then return end
	local active = not HiddenReason()
	local showText = active and (db.text == "always" or (db.text == "hover" and hovering))
	SetNameHidden(active and (db.hideName or showText))
	if not showText then
		textFrame:Hide()
		return
	end

	local cur, max = UnitXP("player") or 0, UnitXPMax("player") or 0
	pctText:SetText(math.floor(cur / max * 100) .. "%")

	-- Full numbers when they fit beside the percent, else abbreviated
	-- ("178 K / 210 K") so they stay inside the frame's border.
	local room = textFrame:GetWidth() - TEXT_INSET * 2 - pctText:GetStringWidth() - 4
	valueText:SetText(FormatNumber(cur) .. " / " .. FormatNumber(max))
	if valueText:GetStringWidth() > room then
		valueText:SetText(AbbreviateNumber(cur) .. " / " .. AbbreviateNumber(max))
	end

	-- Centered where the name is, unless that would run into the percent;
	-- never past the strip's left end.
	valueText:ClearAllPoints()
	local half = textFrame:GetWidth() / 2
	local width = valueText:GetStringWidth()
	if width > room then
		valueText:SetPoint("LEFT", textFrame, "LEFT", TEXT_INSET, 0)
	elseif width / 2 > half - TEXT_INSET - pctText:GetStringWidth() - 4 then
		valueText:SetPoint("RIGHT", pctText, "LEFT", -4, 0)
	else
		valueText:SetPoint("CENTER", textFrame, "CENTER", 0, 0)
	end
	textFrame:Show()
end

-- Throttled check of whether the mouse is on the name strip. Runs only while
-- the mouse is somewhere on the PlayerFrame.
local function HoverTick(self, elapsed)
	self.elapsed = (self.elapsed or 0) + elapsed
	if self.elapsed < HOVER_CHECK then return end
	self.elapsed = 0
	local over = textFrame:IsMouseOver() and true or false
	if over ~= hovering then
		hovering = over
		UpdateText()
	end
end

local function OnPlayerFrameEnter()
	if db.enabled and db.text == "hover" then
		hoverWatcher:SetScript("OnUpdate", HoverTick)
	end
end

local function OnPlayerFrameLeave()
	hoverWatcher:SetScript("OnUpdate", nil)
	if hovering then
		hovering = false
		UpdateText()
	end
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------
local function Layout()
	bar:ClearAllPoints()
	bar:SetPoint("BOTTOMLEFT", PlayerFrame, "TOPLEFT", STRIP_LEFT + db.x, STRIP_BOTTOM + db.y)
	bar:SetSize(STRIP_WIDTH + db.widthAdjust, db.height)
	bar:SetAlpha(db.alpha / 100)

	-- The text sits on the name's row, whatever height the fill has.
	textFrame:ClearAllPoints()
	textFrame:SetPoint("BOTTOMLEFT", PlayerFrame, "TOPLEFT", STRIP_LEFT + db.x, STRIP_BOTTOM)
	textFrame:SetSize(STRIP_WIDTH + db.widthAdjust, STRIP_HEIGHT)

	local container = PlayerFrame.PlayerFrameContainer
	if container then bar:SetFrameLevel(container:GetFrameLevel()) end
	local content = PlayerFrame.PlayerFrameContent
	local main = content and content.PlayerFrameContentMain
	if main then textFrame:SetFrameLevel(main:GetFrameLevel() + 1) end
end

local function Build()
	if bar or not PlayerFrame then return end
	bar = CreateFrame("StatusBar", "GiltEdgePlayerXPBar", PlayerFrame)
	bar:SetMinMaxValues(0, 1)
	local fillTex = bar:CreateTexture(nil, "ARTWORK")
	fillTex:SetAtlas(ATLAS_XP)
	bar:SetStatusBarTexture(fillTex)
	bar.fillTex = fillTex
	prediction = bar:CreateTexture(nil, "BORDER")
	prediction:SetAtlas(ATLAS_PREDICTION)
	prediction:Hide()

	-- Separate frame so the text keeps full opacity when the fill is faded.
	textFrame = CreateFrame("Frame", nil, PlayerFrame)
	local font = TextStatusBarText and "TextStatusBarText" or "GameFontHighlightSmall"
	pctText = textFrame:CreateFontString(nil, "OVERLAY", font)
	pctText:SetPoint("RIGHT", textFrame, "RIGHT", -TEXT_INSET, 0)
	pctText:SetJustifyH("RIGHT")
	valueText = textFrame:CreateFontString(nil, "OVERLAY", font)
	valueText:SetPoint("CENTER")
	textFrame:Hide()

	hoverWatcher = CreateFrame("Frame")
end

function M.Refresh()
	if not bar then return end
	stats.updates = stats.updates + 1
	local reason = HiddenReason()
	stats.hidden = reason or ""
	UpdateText()
	if reason then
		bar:Hide()
		bar:SetScript("OnUpdate", nil)
		testElapsed = nil
		return
	end
	bar:Show()
	if testElapsed then return end

	local cur, withRested = XPFractions()
	local isRested = withRested > cur
	local atlas = isRested and ATLAS_RESTED or ATLAS_XP
	if bar.SetStatusBarAtlas then
		bar:SetStatusBarAtlas(atlas)
	else
		bar:GetStatusBarTexture():SetAtlas(atlas)
	end

	local level = UnitLevel("player")
	if lastLevel and level > lastLevel then wrapPending = true end
	lastLevel = level

	target = cur
	if shown ~= target or wrapPending then
		bar:SetScript("OnUpdate", OnUpdate)
	else
		Draw(shown)
	end
end

local function FullUpdate()
	if not bar then return end
	Layout()
	M.Refresh()
end

---------------------------------------------------------------------------
-- Tooltip: XP lines under the player frame's unit tooltip
---------------------------------------------------------------------------
local function AddTooltipLines()
	if not (db.enabled and db.tooltip) or HiddenReason() then return end
	if not (GameTooltip:IsShown() and GameTooltip:GetOwner() == PlayerFrame) then return end
	local cur, max = UnitXP("player") or 0, UnitXPMax("player") or 0
	if max <= 0 then return end
	local rested = GetXPExhaustion and GetXPExhaustion() or 0
	local n, h = NORMAL_FONT_COLOR, HIGHLIGHT_FONT_COLOR

	GameTooltip:AddLine(" ")
	GameTooltip:AddDoubleLine("Experience",
		("%s / %s (%.1f%%)"):format(FormatNumber(cur), FormatNumber(max), cur / max * 100),
		n.r, n.g, n.b, h.r, h.g, h.b)
	GameTooltip:AddDoubleLine("To next level", FormatNumber(max - cur), n.r, n.g, n.b, h.r, h.g, h.b)
	if rested and rested > 0 then
		GameTooltip:AddDoubleLine("Rested",
			("%s (%.0f%% of a level)"):format(FormatNumber(rested), rested / max * 100),
			n.r, n.g, n.b, 0.3, 0.6, 1.0)
	end
	GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Blizzard's experience bar (bottom of the screen)
---------------------------------------------------------------------------
-- StatusTrackingBarManager has two containers (Main/Secondary); each holds
-- one of every bar and shows the one it was assigned (shownBarIndex). We
-- don't change which bars Blizzard picks (that code positions the action
-- bars and must stay untainted). We only make the XP bar and its container's
-- frame art invisible and mouse-transparent while the XP bar is the one
-- shown, re-applied after Blizzard's own updates via secure post-hooks.
-- In Edit Mode the hidden bar shows faintly so it can still be selected.
local EDIT_MODE_ALPHA = 0.35
local WATCH_INTERVAL = 0.1 -- seconds between watchdog alpha checks
local watchdog           -- frame whose OnUpdate runs the watchdog while a bar is hidden
local watchFixes = 0     -- times the watchdog had to hide the bar again

local containersHooked = false
local stockFaded = {}   -- [container] = true while we've faded it
local fadedDividers = {} -- [divider frame] = true; the bar's notches, which live in a pool on the container
local editCheck         -- our checkbox in the Edit Mode settings dialog
local stockReapplies = 0 -- delayed re-applies after login (for /gilt debug)
local settingAlpha = false -- true while we change the bar's alpha, so the trace skips our own calls

local function ExpBarIndex()
	return StatusTrackingBarInfo and StatusTrackingBarInfo.BarsEnum and StatusTrackingBarInfo.BarsEnum.Experience
end

local function StatusContainers()
	return { MainStatusTrackingBarContainer, SecondaryStatusTrackingBarContainer }
end

local function ShowsXP(container)
	local idx = ExpBarIndex()
	return container and idx and container.shownBarIndex == idx
end

-- The segment notches are frames from container.HorizontalDividersPool,
-- re-acquired on every layout change (UpdateDividers).
local function SetDividersAlpha(container, alpha)
	local pool = container.HorizontalDividersPool
	if alpha < 1 then
		if pool and pool.EnumerateActive then
			for divider in pool:EnumerateActive() do
				divider:SetAlpha(alpha)
				fadedDividers[divider] = container
			end
		end
	else
		-- Includes released dividers, so they aren't invisible when reused.
		for divider, owner in pairs(fadedDividers) do
			if owner == container then
				divider:SetAlpha(1)
				fadedDividers[divider] = nil
			end
		end
	end
end

local function ContainerName(container)
	return container and (container:GetName() or "?") or "nil"
end

-- One line describing a container and its XP bar, for the trace and debug.
local function DescribeStock(container)
	if not container then return "missing" end
	local xpBar = container.bars and container.bars[ExpBarIndex()]
	return ("%s idx=%s pending=%s shown=%s alpha=%.2f edit=%s | xpBar shown=%s alpha=%s"):format(
		ContainerName(container), tostring(container.shownBarIndex), tostring(container.pendingBarToShowIndex),
		tostring(container:IsShown()), container:GetAlpha(), tostring(container.isInEditMode),
		xpBar and tostring(xpBar:IsShown()) or "-", xpBar and ("%.2f"):format(xpBar:GetAlpha()) or "-")
end

local function ApplyStockBar(container, source)
	if not (container and container.bars) then
		ns.Trace(("stock bar [%s] %s: no bars table"):format(tostring(source), ContainerName(container)))
		return
	end
	local xpBar = container.bars[ExpBarIndex()]
	if not xpBar then
		ns.Trace(("stock bar [%s] %s: no xp bar (index %s)"):format(tostring(source), ContainerName(container),
			tostring(ExpBarIndex())))
		return
	end
	ns.Trace(("stock bar [%s] before: %s"):format(tostring(source), DescribeStock(container)))
	if db.hideStockBar and ShowsXP(container) then
		local alpha = container.isInEditMode and EDIT_MODE_ALPHA or 0
		settingAlpha = true
		xpBar:SetAlpha(alpha)
		if container.BarFrameTexture then container.BarFrameTexture:SetAlpha(alpha) end
		settingAlpha = false
		SetDividersAlpha(container, alpha)
		xpBar:EnableMouse(alpha > 0)
		stockFaded[container] = true
	elseif stockFaded[container] then
		settingAlpha = true
		xpBar:SetAlpha(1)
		if container.BarFrameTexture then container.BarFrameTexture:SetAlpha(1) end
		settingAlpha = false
		SetDividersAlpha(container, 1)
		xpBar:EnableMouse(true)
		stockFaded[container] = nil
	end
	ns.Trace(("stock bar [%s] after: faded=%s"):format(tostring(source), tostring(stockFaded[container] and true or false)))
	if watchdog then watchdog:SetShown(next(stockFaded) ~= nil) end
end

-- Watchdog: after a /reload the client puts the bar's alpha back to 1
-- without any Lua call we can hook (see the debug log trace), so while the
-- bar is hidden, check its alpha a few times a second and hide it again.
-- The frame is only shown (so OnUpdate only runs) while a bar is faded.
local function WatchStockBars(self, elapsed)
	self.elapsed = (self.elapsed or 0) + elapsed
	if self.elapsed < WATCH_INTERVAL then return end
	self.elapsed = 0
	for container in pairs(stockFaded) do
		local xpBar = container.bars and container.bars[ExpBarIndex()]
		local want = container.isInEditMode and EDIT_MODE_ALPHA or 0
		local frameTex = container.BarFrameTexture
		if xpBar and container:IsShown() and (math.abs(xpBar:GetAlpha() - want) > 0.01
			or (frameTex and math.abs(frameTex:GetAlpha() - want) > 0.01)) then
			watchFixes = watchFixes + 1
			if watchFixes <= 20 then
				ns.Trace(("watchdog: %s xpBar alpha %.2f frame alpha %.2f, hiding again"):format(
					ContainerName(container), xpBar:GetAlpha(), frameTex and frameTex:GetAlpha() or -1))
			end
			ns.Try("playerXP stock bar", ApplyStockBar, container, "watchdog")
		end
	end
end

local function ApplyAllStockBars(source)
	for _, container in ipairs(StatusContainers()) do
		ns.Try("playerXP stock bar", ApplyStockBar, container, source or "apply all")
	end
end

local function HookContainers()
	if containersHooked or not ExpBarIndex() then return end
	for _, container in ipairs(StatusContainers()) do
		if container then
			for _, method in ipairs({ "ApplyPendingBarToShow", "UpdateShownState", "UpdateDividers",
				"OnEditModeEnter", "OnEditModeExit" }) do
				if type(container[method]) == "function" then
					hooksecurefunc(container, method, function(self)
						ns.Try("playerXP stock bar", ApplyStockBar, self, method)
					end)
				end
			end
			-- Also catch the bar or its container being shown by any other path.
			container:HookScript("OnShow", function(self)
				ns.Try("playerXP stock bar", ApplyStockBar, self, "container OnShow")
			end)
			local xpBar = container.bars and container.bars[ExpBarIndex()]
			-- Trace alpha changes made by anything other than us, with the caller.
			local function TraceAlpha(what)
				return function(_, alpha)
					if settingAlpha then return end
					local caller = debugstack and debugstack(3, 1, 0) or "?"
					ns.Trace(("%s %s SetAlpha(%s) from %s"):format(ContainerName(container), what, tostring(alpha),
						(caller:gsub("%s+$", ""))))
				end
			end
			if xpBar then hooksecurefunc(xpBar, "SetAlpha", TraceAlpha("xpBar")) end
			if container.BarFrameTexture then
				hooksecurefunc(container.BarFrameTexture, "SetAlpha", TraceAlpha("BarFrameTexture"))
			end
			if xpBar then
				xpBar:HookScript("OnShow", function()
					ns.Try("playerXP stock bar", ApplyStockBar, container, "xpBar OnShow")
				end)
			end
		end
	end
	watchdog = CreateFrame("Frame")
	watchdog:Hide()
	watchdog:SetScript("OnUpdate", WatchStockBars)
	containersHooked = true
end

-- After a /reload the bar can be set up again after PLAYER_LOGIN (the world
-- and the Edit Mode layout load later), so re-apply then, a frame late.
local function ApplyStockBarsSoon(_, event)
	stockReapplies = stockReapplies + 1
	ns.Trace("stock bar: re-apply queued by " .. tostring(event or "login"))
	C_Timer.After(0, function() ApplyAllStockBars("next frame after " .. tostring(event or "login")) end)
end

-- Checkbox in Edit Mode's settings dialog when the Experience Bar is selected.
-- Built from Blizzard's own checkbox template; it sits under the dialog's
-- buttons with our own anchor, so Blizzard's layout code isn't touched (the
-- dialog's own resize grows it to fit).
local function UpdateEditModeCheck(dialog)
	if not editCheck then return end
	local system = dialog.attachedToSystem
	local isOurs = false
	for _, container in ipairs(StatusContainers()) do
		if system and system == container and ShowsXP(container) then isOurs = true end
	end
	editCheck:SetShown(isOurs)
	if isOurs then
		editCheck.checked = db.hideStockBar and true or false
		editCheck.Button:SetChecked(editCheck.checked)
	end
end

local function BuildEditModeCheck()
	local dialog = EditModeSystemSettingsDialog
	if editCheck or not (dialog and dialog.Buttons and dialog.UpdateSettings) then return end
	local ok, frame = pcall(CreateFrame, "Frame", nil, dialog, "EditModeSettingCheckboxTemplate")
	if not ok or not frame or not frame.Button then
		ns.SetError("playerXP edit mode", "couldn't create the Edit Mode checkbox: " .. tostring(frame))
		return
	end
	editCheck = frame
	editCheck:SetPoint("TOPLEFT", dialog.Buttons, "BOTTOMLEFT", 0, -4)
	editCheck.Label:SetText("Hide Experience Bar")
	if editCheck.Layout then editCheck:Layout() end

	-- Our own handlers instead of the template's, which would write into
	-- Edit Mode's layout settings.
	editCheck.OnCheckButtonClick = function(self)
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		self.checked = not self.checked
		db.hideStockBar = self.checked
		ApplyAllStockBars()
		if ns.RefreshOptions then ns.RefreshOptions() end
	end
	editCheck.OnEnter = function(self)
		GameTooltip:SetOwner(self.Button, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, "Hide Experience Bar")
		GameTooltip_AddNormalLine(GameTooltip, "Added by Gilt Edge. Hides this bar while it shows experience; "
			.. "your XP stays on the player frame. Other bars (reputation, ...) still show here.")
		GameTooltip:Show()
	end
	editCheck.OnLeave = function(self)
		if GameTooltip:GetOwner() == self.Button then GameTooltip:Hide() end
	end
	editCheck:Hide()

	hooksecurefunc(dialog, "UpdateSettings", function(self)
		ns.Try("playerXP edit mode", UpdateEditModeCheck, self)
	end)
end

---------------------------------------------------------------------------
-- Module hooks
---------------------------------------------------------------------------
local function SafeRegister(frame, event, unit)
	return pcall(function()
		if unit then frame:RegisterUnitEvent(event, unit) else frame:RegisterEvent(event) end
	end)
end

function M.OnLogin(saved)
	db = saved
	-- Settings from the portrait ring this replaced (never released).
	if GiltEdgeDB then GiltEdgeDB.xpRing = nil end
	Build()
	if not bar then
		ns.SetError("playerXP", "PlayerFrame not found")
		return
	end
	lastLevel = UnitLevel("player")
	shown = XPFractions() -- start drawn, no sweep on login

	local ev = CreateFrame("Frame")
	for _, e in ipairs({ "PLAYER_XP_UPDATE", "PLAYER_LEVEL_UP", "UPDATE_EXHAUSTION", "PLAYER_UPDATE_RESTING",
		"ENABLE_XP_GAIN", "DISABLE_XP_GAIN", "PLAYER_ENTERING_WORLD" }) do
		SafeRegister(ev, e)
	end
	SafeRegister(ev, "UNIT_ENTERED_VEHICLE", "player")
	SafeRegister(ev, "UNIT_EXITED_VEHICLE", "player")
	ev:SetScript("OnEvent", function()
		ns.Try("playerXP update", M.Refresh)
	end)

	-- Blizzard rebuilds the unit tooltip every ~0.2s through
	-- UnitFrame_UpdateTooltip, so add the lines after each rebuild.
	if UnitFrame_UpdateTooltip then
		hooksecurefunc("UnitFrame_UpdateTooltip", function(frame)
			if frame == PlayerFrame then ns.Try("playerXP tooltip", AddTooltipLines) end
		end)
	else
		PlayerFrame:HookScript("OnEnter", function()
			ns.Try("playerXP tooltip", AddTooltipLines)
		end)
	end

	PlayerFrame:HookScript("OnEnter", function()
		ns.Try("playerXP hover", OnPlayerFrameEnter)
	end)
	PlayerFrame:HookScript("OnLeave", function()
		ns.Try("playerXP hover", OnPlayerFrameLeave)
	end)

	ns.Try("playerXP build", FullUpdate)

	ns.Try("playerXP stock bar hooks", HookContainers)
	ns.Try("playerXP edit mode", BuildEditModeCheck)
	ApplyAllStockBars("login")
	local late = CreateFrame("Frame")
	SafeRegister(late, "PLAYER_ENTERING_WORLD")
	SafeRegister(late, "EDIT_MODE_LAYOUTS_UPDATED")
	late:SetScript("OnEvent", ApplyStockBarsSoon)
	ApplyStockBarsSoon()
end

function M.OnSettingChanged(saved)
	db = saved
	ns.Try("playerXP settings", FullUpdate)
	ApplyAllStockBars()
end

function M.Slash(saved, msg)
	local cmd, rest = msg:match("^xp%s*(%S*)%s*(.-)$")
	if not cmd then return false end
	db = saved
	if cmd == "on" or cmd == "off" then
		db.enabled = cmd == "on"
		ns.Msg("player frame XP " .. (db.enabled and "on." or "off."))
	elseif cmd == "text" and (rest == "hover" or rest == "always" or rest == "never") then
		db.text = rest
		ns.Msg("XP numbers: " .. rest)
	elseif cmd == "name" and (rest == "show" or rest == "hide") then
		db.hideName = rest == "hide"
		ns.Msg("player name " .. (db.hideName and "always hidden." or "shown (hidden only while XP numbers show)."))
	elseif cmd == "bar" and (rest == "show" or rest == "hide") then
		db.hideStockBar = rest == "hide"
		ns.Msg("Blizzard's experience bar " .. (db.hideStockBar and "hidden." or "shown."))
	elseif cmd == "height" and tonumber(rest) then
		db.height = math.max(1, math.min(20, tonumber(rest)))
		ns.Msg("XP fill height: " .. db.height)
	elseif cmd == "width" and tonumber(rest) then
		db.widthAdjust = math.max(-60, math.min(40, tonumber(rest)))
		ns.Msg("XP fill width adjust: " .. db.widthAdjust)
	elseif cmd == "move" then
		local x, y = rest:match("^(%-?[%d%.]+)%s+(%-?[%d%.]+)$")
		if not x then
			ns.Msg("usage: /gilt xp move <x> <y>   (e.g. /gilt xp move 0 1)")
			return true
		end
		db.x, db.y = tonumber(x), tonumber(y)
		ns.Msg(("XP fill offset: %s, %s"):format(db.x, db.y))
	elseif cmd == "test" then
		if bar and not HiddenReason() then
			testElapsed = 0
			prediction:Hide()
			bar:SetScript("OnUpdate", OnUpdate)
		else
			ns.Msg("the XP fill is hidden right now (" .. (bar and HiddenReason() or "not built") .. ").")
		end
		return true
	else
		for _, line in ipairs(M.HelpLines) do ns.Msg(line) end
		return true
	end
	ns.SettingChanged(M)
	if ns.RefreshOptions then ns.RefreshOptions() end
	return true
end

function M.Debug(saved)
	local cur, withRested = XPFractions()
	ns.Msg(("enabled=%s height=%d alpha=%d%% offset=%s,%s width%+d rested=%s tooltip=%s"):format(
		tostring(saved.enabled), saved.height, saved.alpha, tostring(saved.x), tostring(saved.y),
		saved.widthAdjust, tostring(saved.rested), tostring(saved.tooltip)))
	ns.Msg(("xp=%.3f withRested=%.3f shown=%.3f hidden=%s updates=%d"):format(
		cur, withRested, shown, stats.hidden ~= "" and stats.hidden or "no", stats.updates))
	ns.Msg(("text=%s hideName=%s hovering=%s nameHiddenByUs=%s textShown=%s nameAlpha=%s"):format(
		tostring(saved.text), tostring(saved.hideName), tostring(hovering), tostring(nameHiddenByUs),
		tostring(textFrame and textFrame:IsShown()), PlayerName and ("%.2f"):format(PlayerName:GetAlpha()) or "?"))
	local parts = {}
	for i, container in ipairs(StatusContainers()) do
		parts[#parts + 1] = ("%d:%s idx=%s xp=%s faded=%s edit=%s"):format(i, container and "ok" or "missing",
			container and tostring(container.shownBarIndex) or "-", tostring(ShowsXP(container) and true or false),
			tostring(stockFaded[container] and true or false), container and tostring(container.isInEditMode) or "-")
		ns.Msg("  " .. DescribeStock(container))
	end
	ns.Msg(("  xp index=%s watchdog running=%s fixes=%d"):format(tostring(ExpBarIndex()),
		tostring(watchdog and watchdog:IsShown() or false), watchFixes))
	ns.Msg(("stock bar: hide=%s hooked=%s editCheck=%s reapplies=%d | %s"):format(tostring(saved.hideStockBar),
		tostring(containersHooked), tostring(editCheck ~= nil), stockReapplies, table.concat(parts, " | ")))
	if bar then
		local container = PlayerFrame.PlayerFrameContainer
		local content = PlayerFrame.PlayerFrameContent
		ns.Msg(("levels: bar=%d container=%s contentMain=%s visible=%s atlasAPI=%s"):format(bar:GetFrameLevel(),
			container and container:GetFrameLevel() or "?",
			content and content.PlayerFrameContentMain and content.PlayerFrameContentMain:GetFrameLevel() or "?",
			tostring(bar:IsVisible()), tostring(bar.SetStatusBarAtlas ~= nil)))
	end
end

ns.RegisterModule(M)
