local _, ns = ...

---------------------------------------------------------------------------
-- Options panel (Settings > AddOns > ForeverUI)
---------------------------------------------------------------------------
local ROW_H = 28
local widgets = {}
local content -- scroll child; every widget lives on it

local function MakeCheck(label, x, y, get, set)
	local cb = CreateFrame("CheckButton", nil, content, "UICheckButtonTemplate")
	cb:SetPoint("TOPLEFT", x, y)
	cb:SetSize(24, 24)
	local t = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	t:SetPoint("LEFT", cb, "RIGHT", 2, 0)
	t:SetText(label)
	cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
	cb.Refresh = function() cb:SetChecked(get() and true or false) end
	widgets[#widgets + 1] = cb
	return cb
end

local function MakeSlider(label, x, y, minV, maxV, step, get, set, fmt)
	local s = CreateFrame("Slider", nil, content, "UISliderTemplateWithLabels")
	s:SetPoint("TOPLEFT", x, y)
	s:SetSize(220, 17)
	s:SetMinMaxValues(minV, maxV)
	s:SetValueStep(step)
	s:SetObeyStepOnDrag(true)
	s.Low:SetText(minV)
	s.High:SetText(maxV)
	local function Label(v) s.Text:SetText((fmt or "%s: %d"):format(label, v)) end
	s:SetScript("OnValueChanged", function(self, v, userInput)
		v = math.floor(v / step + 0.5) * step
		Label(v)
		if userInput then set(v) end
	end)
	s.Refresh = function()
		local v = get()
		s:SetValue(v)
		Label(v)
	end
	widgets[#widgets + 1] = s
	return s
end

local function MakeButton(label, x, y, width, onClick)
	local b = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
	b:SetPoint("TOPLEFT", x, y)
	b:SetSize(width, 22)
	b:SetText(label)
	b:SetScript("OnClick", onClick)
	return b
end

-- A small square showing a color; click to open the color picker.
local function MakeColorSwatch(label, x, y, getColor, onChange)
	local b = CreateFrame("Button", nil, content)
	b:SetPoint("TOPLEFT", x, y)
	b:SetSize(22, 22)
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0, 0, 0, 1)
	local sw = b:CreateTexture(nil, "ARTWORK")
	sw:SetPoint("TOPLEFT", 2, -2)
	sw:SetPoint("BOTTOMRIGHT", -2, 2)
	local t = b:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	t:SetPoint("LEFT", b, "RIGHT", 6, 0)
	t:SetText(label)

	b.Refresh = function()
		local c = getColor()
		sw:SetColorTexture(c.r, c.g, c.b, c.a or 1)
	end

	b:SetScript("OnClick", function()
		if not (ColorPickerFrame and ColorPickerFrame.SetupColorPickerAndShow) then
			ns.Msg("the color picker isn't available on this client.")
			return
		end
		local c = getColor()
		local function Apply(r, g, bl, a)
			c.r, c.g, c.b, c.a = r, g, bl, a
			b.Refresh()
			onChange()
		end
		local function FromPicker()
			local r, g, bl = ColorPickerFrame:GetColorRGB()
			Apply(r, g, bl, ColorPickerFrame:GetColorAlpha() or c.a or 1)
		end
		ColorPickerFrame:SetupColorPickerAndShow({
			r = c.r, g = c.g, b = c.b,
			opacity = c.a or 1,
			hasOpacity = true,
			swatchFunc = FromPicker,
			opacityFunc = FromPicker,
			cancelFunc = function(prev)
				if type(prev) == "table" then
					Apply(prev.r or c.r, prev.g or c.g, prev.b or c.b, prev.a or c.a or 1)
				end
			end,
		})
	end)
	widgets[#widgets + 1] = b
	return b
end

-- A dropdown choosing one of `choices` ({ value, text } list).
local function MakeDropdown(label, x, y, width, choices, get, set)
	local t = content:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	t:SetPoint("TOPLEFT", x, y - 4)
	t:SetText(label)
	local dd = CreateFrame("DropdownButton", nil, content, "WowStyle1DropdownTemplate")
	dd:SetPoint("TOPLEFT", x + 150, y)
	dd:SetWidth(width)
	dd:SetupMenu(function(_, root)
		for _, c in ipairs(choices) do
			root:CreateRadio(c.text,
				function() return get() == c.value end,
				function() set(c.value) end)
		end
	end)
	dd.Refresh = function() dd:GenerateMenu() end
	widgets[#widgets + 1] = dd
	return dd
end

local function Header(text, y)
	local h = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	h:SetPoint("TOPLEFT", 16, y)
	h:SetText(text)
	return y - 24
end

local function Note(text, y, height)
	local n = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	n:SetPoint("TOPLEFT", 16, y)
	n:SetWidth(600)
	n:SetJustifyH("LEFT")
	n:SetText(text)
	return y - (height or 30)
end

function ns.BuildOptions()
	local db = ns.db

	local panel = CreateFrame("Frame")
	panel.name = "ForeverUI"

	local scroll = CreateFrame("ScrollFrame", "ForeverUIOptionsScroll", panel, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 0, -8)
	scroll:SetPoint("BOTTOMRIGHT", -30, 8)
	content = CreateFrame("Frame", nil, scroll)
	content:SetSize(640, 100)
	scroll:SetScrollChild(content)

	local y = -8
	local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalHuge")
	title:SetPoint("TOPLEFT", 16, y)
	title:SetText("ForeverUI")
	y = y - 30
	y = Note("Small UI improvements. /fui help lists slash commands; /fui debug shows what each feature is doing.", y, 26)

	-- Reagent bag ----------------------------------------------------------
	do
		local M = ns.ReagentBag
		local rdb = db[M.key]
		local function Changed() ns.SettingChanged(M) end
		y = Header("Reagent bag", y)
		y = Note("Shows your reagent bag's slots at the end (bottom) of the combined bag window instead of in a "
			.. "separate window. Needs \"Combine bags\" on (click the bag icon at the top-left of your bags).", y)
		MakeCheck("Show the reagent bag inside the combined bags", 16, y,
			function() return rdb.enabled end, function(v) rdb.enabled = v; Changed() end)
		y = y - ROW_H
		MakeCheck("Draw a border around reagent slots", 16, y,
			function() return rdb.border end, function(v) rdb.border = v; Changed() end)
		y = y - ROW_H
		MakeColorSwatch("Border color", 20, y, function() return rdb.color end, Changed)
		y = y - ROW_H - 18
		MakeSlider("Border thickness", 24, y, 1, 6, 1,
			function() return rdb.thickness end, function(v) rdb.thickness = v; Changed() end)
		y = y - 50
		MakeSlider("Space above reagent slots", 24, y, 0, 30, 1,
			function() return rdb.gap end, function(v) rdb.gap = v; Changed() end)
		y = y - 40
		MakeButton("Reset reagent options", 16, y, 170, function()
			ns.ResetModule(M)
			ns.RefreshOptions()
		end)
		y = y - 40
	end

	-- Bag window -----------------------------------------------------------
	do
		local M = ns.BagWindow
		local wdb = db[M.key]
		local function Changed() ns.SettingChanged(M) end
		y = Header("Bag window", y)
		y = y - 14
		MakeSlider("Bag window size", 24, y, 50, 150, 5,
			function() return wdb.scale end, function(v) wdb.scale = v; Changed() end, "%s: %d%%")
		y = y - 40
		MakeCheck("Let me drag the bag window (by its title bar or border)", 16, y,
			function() return wdb.movable end, function(v) wdb.movable = v; Changed() end)
		y = y - ROW_H + 2
		MakeButton("Reset bag window position", 40, y, 190, function()
			M.ResetPosition()
			ns.RefreshOptions()
		end)
		y = y - 34
		MakeCheck("Show a Disenchant button left of the bag search box (if you know Disenchant)", 16, y,
			function() return wdb.disenchant end, function(v) wdb.disenchant = v; Changed() end)
		y = y - ROW_H - 18
		MakeSlider("Disenchant button size", 24, y, 14, 36, 1,
			function() return wdb.disenchantSize end, function(v) wdb.disenchantSize = v; Changed() end)
		y = y - 40
		y = Note("Click it, then click the item. Blizzard doesn't let addons show or move spell buttons in combat, "
			.. "so it's hidden while you're in combat.", y, 36)
	end

	-- Bag slots bar --------------------------------------------------------
	do
		local M = ns.BagBar
		local bdb = db[M.key]
		local function Changed() ns.SettingChanged(M) end
		y = Header("Bag slots bar", y)
		y = Note("The backpack and bag slot buttons (bottom right). Attached, the bar sits under your money "
			.. "while the bags are open, so you can swap bags right there.", y)
		MakeCheck("Hide it from its normal spot", 16, y,
			function() return bdb.hide end, function(v) bdb.hide = v; Changed() end)
		y = y - ROW_H
		MakeCheck("Show it under the bag window while bags are open", 16, y,
			function() return bdb.attach end, function(v) bdb.attach = v; Changed() end)
		y = y - ROW_H
		MakeCheck("Make it as wide as the bag window", 40, y,
			function() return bdb.matchWidth end, function(v) bdb.matchWidth = v; Changed() end)
		y = y - ROW_H
		y = y - 12
	end

	-- Micro menu -----------------------------------------------------------
	do
		local M = ns.MicroMenu
		local mdb = db[M.key]
		local function Changed() ns.SettingChanged(M) end
		y = Header("Micro menu", y)
		y = Note("The small buttons at the bottom right (Character, Talents, Legacy, ...). \"Notification\" means "
			.. "the button's red badge or flashing border. Buttons not listed with that choice never get one on "
			.. "this client. Keybindings still work for hidden buttons.", y, 40)
		MakeCheck("Hide micro menu buttons as chosen below", 16, y,
			function() return mdb.enabled end, function(v) mdb.enabled = v; Changed() end)
		y = y - ROW_H
		MakeCheck("Hide the menu's frame when no buttons are showing", 40, y,
			function() return mdb.hideBorderWhenEmpty end, function(v) mdb.hideBorderWhenEmpty = v; Changed() end)
		y = y - ROW_H - 6
		for _, info in ipairs(M.BUTTONS) do
			local choices = { { value = "show", text = M.MODE_LABELS.show }, { value = "hide", text = M.MODE_LABELS.hide } }
			if info.notify then choices[#choices + 1] = { value = "notify", text = M.MODE_LABELS.notify } end
			if info.points then choices[#choices + 1] = { value = "points", text = M.MODE_LABELS.points } end
			MakeDropdown(info.label, 24, y, 260, choices,
				function() return mdb.buttons[info.name] or info.default end,
				function(v) mdb.buttons[info.name] = v; Changed() end)
			y = y - ROW_H
		end
		y = y - 10
	end

	-- Player frame XP ---------------------------------------------------------
	do
		local M = ns.PlayerXP
		local xdb = db[M.key]
		local function Changed() ns.SettingChanged(M) end
		y = Header("Player frame XP", y)
		y = Note("Fills the strip behind your name on the player frame with your experience, using the XP bar's "
			.. "colors (purple, or blue while rested). Hidden at max level. /fui xp test sweeps it so you can see it.", y)
		MakeCheck("Show XP behind the name on the player frame", 16, y,
			function() return xdb.enabled end, function(v) xdb.enabled = v; Changed() end)
		y = y - ROW_H
		MakeCheck("Show how far rested XP reaches", 16, y,
			function() return xdb.rested end, function(v) xdb.rested = v; Changed() end)
		y = y - ROW_H
		MakeCheck("Add XP details to the player frame tooltip", 16, y,
			function() return xdb.tooltip end, function(v) xdb.tooltip = v; Changed() end)
		y = y - ROW_H - 4
		MakeDropdown("Show XP numbers", 24, y, 160, M.TEXT_MODES,
			function() return xdb.text end, function(v) xdb.text = v; Changed() end)
		y = y - ROW_H - 2
		y = Note("The numbers (1,234 / 5,678) take your name's place, and the percent sits at the right end. "
			.. "Your name is hidden while they show.", y, 22)
		MakeCheck("Always hide my name on the player frame", 16, y,
			function() return xdb.hideName end, function(v) xdb.hideName = v; Changed() end)
		y = y - ROW_H
		MakeCheck("Hide Blizzard's experience bar (also in Edit Mode when you select the Experience Bar)", 16, y,
			function() return xdb.hideStockBar end, function(v) xdb.hideStockBar = v; Changed() end)
		y = y - ROW_H - 18
		MakeSlider("Opacity", 24, y, 10, 100, 5,
			function() return xdb.alpha end, function(v) xdb.alpha = v; Changed() end, "%s: %d%%")
		MakeSlider("Height", 284, y, 1, 20, 1,
			function() return xdb.height end, function(v) xdb.height = v; Changed() end)
		y = y - 50
		MakeSlider("Move right / left", 24, y, -20, 20, 1,
			function() return xdb.x end, function(v) xdb.x = v; Changed() end)
		MakeSlider("Move up / down", 284, y, -20, 20, 1,
			function() return xdb.y end, function(v) xdb.y = v; Changed() end)
		y = y - 50
		MakeSlider("Width adjust", 24, y, -60, 40, 1,
			function() return xdb.widthAdjust end, function(v) xdb.widthAdjust = v; Changed() end)
		y = y - 40
		MakeButton("Reset player frame XP options", 16, y, 220, function()
			ns.ResetModule(M)
			ns.RefreshOptions()
		end)
		y = y - 40
	end

	-- Action bar art -----------------------------------------------------------
	do
		local M = ns.BarArt
		local adb = db[M.key]
		local function Changed() ns.SettingChanged(M) end
		y = Header("Action bar art", y)
		y = Note("Gives action bars 2-8 the main action bar's art: the frame behind the bar, the button slots and "
			.. "the dividers between buttons. Each bar also gets a \"Hide Bar Art\" checkbox in Edit Mode.", y)
		for _, entry in ipairs(M.BARS) do
			MakeCheck("Show bar art on " .. (entry.label or entry.fallback), 16, y,
				function() return not adb.hideArt[entry.name] end,
				function(v) adb.hideArt[entry.name] = not v; Changed() end)
			y = y - ROW_H
		end
		y = y - 12
	end

	content:SetHeight(-y + 20)

	function ns.RefreshOptions()
		for _, w in ipairs(widgets) do w.Refresh() end
	end
	panel:SetScript("OnShow", ns.RefreshOptions)
	ns.RefreshOptions()

	if Settings and Settings.RegisterCanvasLayoutCategory then
		local cat = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
		Settings.RegisterAddOnCategory(cat)
		ns.category = cat
	elseif InterfaceOptions_AddCategory then
		InterfaceOptions_AddCategory(panel)
	end
	ns.panel = panel
end

function ns.OpenOptions()
	if Settings and Settings.OpenToCategory and ns.category then
		local ok = pcall(Settings.OpenToCategory, ns.category:GetID())
		if ok then return end
	end
	if InterfaceOptionsFrame_OpenToCategory and ns.panel then
		InterfaceOptionsFrame_OpenToCategory(ns.panel)
		InterfaceOptionsFrame_OpenToCategory(ns.panel)
	end
end
