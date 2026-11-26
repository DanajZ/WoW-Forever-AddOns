local _, ns = ...

---------------------------------------------------------------------------
-- Options panel (Settings > AddOns > ForeverUI)
---------------------------------------------------------------------------
-- Laid out like Blizzard's own settings pages (Blizzard_SettingsList.xml):
-- a GameFontHighlightHuge title, a Defaults button at the top right and the
-- Options_HorizontalDivider under the header. Below the title sits a row of
-- MinimalTabTemplate tabs (the same tabs as the Settings window's Game /
-- AddOns and the Graphics page's Base / Raid). Each tab is a scroll page of
-- sections, one per feature, with GameFontHighlightLarge headers like
-- SettingsListSectionHeaderTemplate.

local ROW_H = 28
local CONTENT_W = 620
local HEADER_H = 92 -- title + tabs + divider
local widgets = {}  -- every widget with a Refresh(), across all pages

---------------------------------------------------------------------------
-- Page: one tab's scrolling content. Widgets are placed top-down from the
-- cursor page.y; each helper moves the cursor past what it placed.
---------------------------------------------------------------------------
local Page = {}
Page.__index = Page

local function CreateScroll(parent)
	-- ScrollFrameTemplate gets the thin MinimalScrollBar that Settings uses.
	local ok, scroll = pcall(CreateFrame, "ScrollFrame", nil, parent, "ScrollFrameTemplate")
	if ok and scroll then return scroll, 0 end
	return CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate"), -8
end

local function NewPage(panel, tab)
	local scroll, barShift = CreateScroll(panel)
	scroll:SetPoint("TOPLEFT", 0, -HEADER_H - 4)
	scroll:SetPoint("BOTTOMRIGHT", -24 + barShift, 8)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(CONTENT_W, 100)
	scroll:SetScrollChild(content)
	scroll:Hide()
	return setmetatable({ tab = tab, scroll = scroll, content = content, y = -4, modules = {} }, Page)
end

function Page:Finish()
	self.content:SetHeight(-self.y + 20)
end

-- Starts a section for `module` (its options reset with the page's Defaults).
function Page:Section(module, title, note)
	if #self.modules > 0 then self.y = self.y - 16 end
	self.modules[#self.modules + 1] = module
	local h = self.content:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
	h:SetPoint("TOPLEFT", 16, self.y)
	h:SetText(title or module.title)
	self.y = self.y - 26
	if note then self:Note(note) end
end

function Page:Note(text, indent)
	local n = self.content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	n:SetPoint("TOPLEFT", 16 + (indent or 0), self.y)
	n:SetWidth(CONTENT_W - 30 - (indent or 0))
	n:SetJustifyH("LEFT")
	n:SetText(text)
	local hgt = n:GetStringHeight() or 0
	if hgt < 10 then hgt = 24 end -- not measured yet; assume two lines
	self.y = self.y - math.ceil(hgt) - 8
end

function Page:Gap(px)
	self.y = self.y - px
end

function Page:Check(label, indent, get, set)
	local cb = CreateFrame("CheckButton", nil, self.content, "UICheckButtonTemplate")
	cb:SetPoint("TOPLEFT", 16 + (indent or 0), self.y)
	cb:SetSize(24, 24)
	local t = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	t:SetPoint("LEFT", cb, "RIGHT", 2, 0)
	t:SetText(label)
	cb:SetScript("OnClick", function(b) set(b:GetChecked() and true or false) end)
	cb.Refresh = function() cb:SetChecked(get() and true or false) end
	widgets[#widgets + 1] = cb
	self.y = self.y - ROW_H
	return cb
end

local function MakeSlider(parent, x, y, spec)
	local s = CreateFrame("Slider", nil, parent, "UISliderTemplateWithLabels")
	s:SetPoint("TOPLEFT", x, y)
	s:SetSize(220, 17)
	s:SetMinMaxValues(spec.min, spec.max)
	s:SetValueStep(spec.step)
	s:SetObeyStepOnDrag(true)
	s.Low:SetText(spec.min)
	s.High:SetText(spec.max)
	local function Label(v) s.Text:SetText((spec.fmt or "%s: %d"):format(spec.label, v)) end
	s:SetScript("OnValueChanged", function(_, v, userInput)
		v = math.floor(v / spec.step + 0.5) * spec.step
		Label(v)
		if userInput then spec.set(v) end
	end)
	s.Refresh = function()
		local v = spec.get()
		s:SetValue(v)
		Label(v)
	end
	widgets[#widgets + 1] = s
	return s
end

-- One or two sliders side by side. spec = { label, min, max, step, get, set, fmt }
function Page:Sliders(left, right)
	self.y = self.y - 18 -- room for the label above the bar
	MakeSlider(self.content, 24, self.y, left)
	if right then MakeSlider(self.content, 284, self.y, right) end
	self.y = self.y - 42 -- bar + min/max labels under it
end

function Page:Button(label, indent, width, onClick)
	local b = CreateFrame("Button", nil, self.content, "UIPanelButtonTemplate")
	b:SetPoint("TOPLEFT", 16 + (indent or 0), self.y)
	b:SetSize(width, 22)
	b:SetText(label)
	b:SetScript("OnClick", onClick)
	self.y = self.y - 32
	return b
end

-- A dropdown choosing one of `choices` ({ value, text } list).
function Page:Dropdown(label, indent, width, choices, get, set)
	local x = 24 + (indent or 0)
	local t = self.content:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	t:SetPoint("TOPLEFT", x, self.y - 4)
	t:SetText(label)
	local dd = CreateFrame("DropdownButton", nil, self.content, "WowStyle1DropdownTemplate")
	dd:SetPoint("TOPLEFT", x + 150, self.y)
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
	self.y = self.y - ROW_H
	return dd
end

-- A small square showing a color; click to open the color picker.
-- noOpacity: the picker has no opacity slider and c.a is left alone.
function Page:Color(label, indent, getColor, onChange, noOpacity)
	local b = CreateFrame("Button", nil, self.content)
	b:SetPoint("TOPLEFT", 20 + (indent or 0), self.y)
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
			c.r, c.g, c.b = r, g, bl
			if not noOpacity then c.a = a end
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
			hasOpacity = not noOpacity,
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
	self.y = self.y - ROW_H
	return b
end

---------------------------------------------------------------------------
-- Tab: Bags
---------------------------------------------------------------------------
local function BuildBags(page, db)
	do
		local M = ns.ReagentBag
		local rdb = db[M.key]
		local function Changed() ns.SettingChanged(M) end
		page:Section(M, "Reagent bag",
			"Shows your reagent bag's slots at the end (bottom) of the combined bag window instead of in a "
			.. "separate window. Needs \"Combine bags\" on (click the bag icon at the top-left of your bags).")
		page:Check("Show the reagent bag inside the combined bags", 0,
			function() return rdb.enabled end, function(v) rdb.enabled = v; Changed() end)
		page:Check("Draw a border around reagent slots", 0,
			function() return rdb.border end, function(v) rdb.border = v; Changed() end)
		page:Color("Border color", 24, function() return rdb.color end, Changed)
		page:Sliders(
			{ label = "Border thickness", min = 1, max = 6, step = 1,
				get = function() return rdb.thickness end, set = function(v) rdb.thickness = v; Changed() end },
			{ label = "Space above reagent slots", min = 0, max = 30, step = 1,
				get = function() return rdb.gap end, set = function(v) rdb.gap = v; Changed() end })
	end

	do
		local M = ns.BagWindow
		local wdb = db[M.key]
		local function Changed() ns.SettingChanged(M) end
		page:Section(M, "Bag window")
		page:Sliders({ label = "Bag window size", min = 50, max = 150, step = 5, fmt = "%s: %d%%",
			get = function() return wdb.scale end, set = function(v) wdb.scale = v; Changed() end })
		page:Check("Let me drag the bag window (by its title bar or border)", 0,
			function() return wdb.movable end, function(v) wdb.movable = v; Changed() end)
		page:Button("Reset bag window position", 24, 190, function()
			M.ResetPosition()
			ns.RefreshOptions()
		end)
		page:Check("Show a Disenchant button left of the bag search box (if you know Disenchant)", 0,
			function() return wdb.disenchant end, function(v) wdb.disenchant = v; Changed() end)
		page:Sliders({ label = "Disenchant button size", min = 14, max = 36, step = 1,
			get = function() return wdb.disenchantSize end, set = function(v) wdb.disenchantSize = v; Changed() end })
		page:Note("Click it, then click the item. Blizzard doesn't let addons show or move spell buttons in combat, "
			.. "so it's hidden while you're in combat.")
	end

	do
		local M = ns.BagBar
		local bdb = db[M.key]
		local function Changed() ns.SettingChanged(M) end
		page:Section(M, "Bag slots bar",
			"The backpack and bag slot buttons (bottom right). Attached, the bar sits under your money "
			.. "while the bags are open, so you can swap bags right there.")
		page:Check("Hide it from its normal spot", 0,
			function() return bdb.hide end, function(v) bdb.hide = v; Changed() end)
		page:Check("Show it under the bag window while bags are open", 0,
			function() return bdb.attach end, function(v) bdb.attach = v; Changed() end)
		page:Check("Make it as wide as the bag window", 24,
			function() return bdb.matchWidth end, function(v) bdb.matchWidth = v; Changed() end)
	end
end

---------------------------------------------------------------------------
-- Tab: Action Bars
---------------------------------------------------------------------------
local function BuildActionBars(page, db)
	do
		local M = ns.BarArt
		local adb = db[M.key]
		local function Changed() ns.SettingChanged(M) end
		page:Section(M, "Action bar art",
			"Gives action bars 2-8 the main action bar's art: the frame behind the bar, the button slots and "
			.. "the dividers between buttons. Each bar also gets a \"Hide Bar Art\" checkbox in Edit Mode.")
		for _, entry in ipairs(M.BARS) do
			page:Check("Show bar art on " .. (entry.label or entry.fallback), 0,
				function() return not adb.hideArt[entry.name] end,
				function(v) adb.hideArt[entry.name] = not v; Changed() end)
		end
	end

	do
		local M = ns.MicroMenu
		local mdb = db[M.key]
		local function Changed() ns.SettingChanged(M) end
		page:Section(M, "Micro menu",
			"The small buttons at the bottom right (Character, Talents, Legacy, ...). \"Notification\" means "
			.. "the button's red badge or flashing border. Buttons not listed with that choice never get one on "
			.. "this client. Keybindings still work for hidden buttons.")
		page:Check("Hide micro menu buttons as chosen below", 0,
			function() return mdb.enabled end, function(v) mdb.enabled = v; Changed() end)
		page:Check("Hide the menu's frame when no buttons are showing", 24,
			function() return mdb.hideBorderWhenEmpty end, function(v) mdb.hideBorderWhenEmpty = v; Changed() end)
		page:Gap(6)
		for _, info in ipairs(M.BUTTONS) do
			local choices = { { value = "show", text = M.MODE_LABELS.show }, { value = "hide", text = M.MODE_LABELS.hide } }
			if info.notify then choices[#choices + 1] = { value = "notify", text = M.MODE_LABELS.notify } end
			if info.points then choices[#choices + 1] = { value = "points", text = M.MODE_LABELS.points } end
			page:Dropdown(info.label, 0, 260, choices,
				function() return mdb.buttons[info.name] or info.default end,
				function(v) mdb.buttons[info.name] = v; Changed() end)
		end
	end
end

---------------------------------------------------------------------------
-- Tab: Player Frame
---------------------------------------------------------------------------
local function BuildPlayerFrame(page, db)
	local M = ns.PlayerXP
	local xdb = db[M.key]
	local function Changed() ns.SettingChanged(M) end
	page:Section(M, "Experience",
		"Fills the strip behind your name on the player frame with your experience, using the XP bar's "
		.. "colors (purple, or blue while rested). Hidden at max level. /fui xp test sweeps it so you can see it.")
	page:Check("Show XP behind the name on the player frame", 0,
		function() return xdb.enabled end, function(v) xdb.enabled = v; Changed() end)
	page:Check("Show how far rested XP reaches", 0,
		function() return xdb.rested end, function(v) xdb.rested = v; Changed() end)
	page:Check("Add XP details to the player frame tooltip", 0,
		function() return xdb.tooltip end, function(v) xdb.tooltip = v; Changed() end)
	page:Check("Hide Blizzard's experience bar (also in Edit Mode when you select the Experience Bar)", 0,
		function() return xdb.hideStockBar end, function(v) xdb.hideStockBar = v; Changed() end)

	page:Section(M, "Text")
	page:Dropdown("Show XP numbers", 0, 160, M.TEXT_MODES,
		function() return xdb.text end, function(v) xdb.text = v; Changed() end)
	page:Note("The numbers (1,234 / 5,678) take your name's place, and the percent sits at the right end. "
		.. "Your name is hidden while they show.")
	page:Check("Always hide my name on the player frame", 0,
		function() return xdb.hideName end, function(v) xdb.hideName = v; Changed() end)

	page:Section(M, "Look and position")
	page:Sliders(
		{ label = "Opacity", min = 10, max = 100, step = 5, fmt = "%s: %d%%",
			get = function() return xdb.alpha end, set = function(v) xdb.alpha = v; Changed() end },
		{ label = "Height", min = 1, max = 20, step = 1,
			get = function() return xdb.height end, set = function(v) xdb.height = v; Changed() end })
	page:Sliders(
		{ label = "Move right / left", min = -20, max = 20, step = 1,
			get = function() return xdb.x end, set = function(v) xdb.x = v; Changed() end },
		{ label = "Move up / down", min = -20, max = 20, step = 1,
			get = function() return xdb.y end, set = function(v) xdb.y = v; Changed() end })
	page:Sliders({ label = "Width adjust", min = -60, max = 40, step = 1,
		get = function() return xdb.widthAdjust end, set = function(v) xdb.widthAdjust = v; Changed() end })

	local H = ns.HealthText
	local hdb = db[H.key]
	local function HChanged() ns.SettingChanged(H) end
	page:Section(H, "Health text",
		"Shows your health on the player frame's health bar. With both on, it's laid out like the target frame: "
		.. "the value at the left and the percent at the right below full health, and your total health at full "
		.. "health while you mouse over the bar. Blizzard's own status text on "
		.. "this bar is hidden while either is on. /fui health percent and /fui health value toggle them.")
	page:Check("Show my health percentage", 0,
		function() return hdb.percent end, function(v) hdb.percent = v; HChanged() end)
	page:Check("Show my health value", 0,
		function() return hdb.value end, function(v) hdb.value = v; HChanged() end)

	local T = ns.TargetHealth
	local tdb = db[T.key]
	local function TChanged() ns.SettingChanged(T) end
	page:Section(T, "Target health text",
		"Shows your target's health on the target frame the same way as on nameplates: the value at the left and "
		.. "the percent at the right while it's below full health, and its total health at full health. "
		.. "/fui target and /fui tot toggle them.")
	page:Check("Show health on the target frame", 0,
		function() return tdb.target end, function(v) tdb.target = v; TChanged() end)
	page:Check("Show health on the target of target frame", 0,
		function() return tdb.tot end, function(v) tdb.tot = v; TChanged() end)
end

---------------------------------------------------------------------------
-- Tab: Nameplates
---------------------------------------------------------------------------
local function BuildNameplates(page, db)
	local M = ns.QuestMobs
	local qdb = db[M.key]
	local function Changed() ns.SettingChanged(M) end
	page:Section(M, "Quest mob icons",
		"Shows a quest icon above enemy nameplates for mobs you still need for a quest (kill objective or "
		.. "quest item drop). Icons only appear where nameplates are shown. /fui quest target shows how "
		.. "your target's tooltip is read.")
	local top = page.y
	page:Check("Show quest icons above enemies", 0,
		function() return qdb.showIcons end, function(v) qdb.showIcons = v; Changed() end)
	page:Check("Keep the icon above buffs and debuffs", 0,
		function() return qdb.avoidAuras end, function(v) qdb.avoidAuras = v; Changed() end)
	page:Sliders(
		{ label = "Icon size", min = 12, max = 80, step = 1, fmt = "%s: %d px",
			get = function() return qdb.size end, set = function(v) qdb.size = v; Changed() end },
		{ label = "Opacity", min = 10, max = 100, step = 5, fmt = "%s: %d%%",
			get = function() return math.floor(qdb.alpha * 100 + 0.5) end,
			set = function(v) qdb.alpha = v / 100; Changed() end })
	page:Sliders({ label = "Extra height", min = -20, max = 60, step = 1,
		get = function() return qdb.yOffset end, set = function(v) qdb.yOffset = v; Changed() end })

	-- Preview of the icon at the chosen size and opacity, right of the checkboxes.
	local preview = page.content:CreateTexture(nil, "ARTWORK")
	preview:SetTexture(M.ICON_TEXTURE)
	preview:SetPoint("CENTER", page.content, "TOPLEFT", 470, top - 30)
	local label = page.content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	label:SetPoint("TOP", page.content, "TOPLEFT", 470, top - 74)
	label:SetText("Preview")
	widgets[#widgets + 1] = { Refresh = function()
		preview:SetSize(qdb.size, qdb.size)
		preview:SetAlpha(qdb.alpha)
	end }

	local P = ns.PlateHealth
	local pdb = db[P.key]
	page:Section(P, "Health text",
		"Blizzard's own health text on nameplates. The two checkboxes are the same setting as Options > Nameplates > "
		.. "Info Display, so changing it there changes it here too (Defaults leaves those two alone). Small simplified "
		.. "nameplates only show it on your target. A change made in combat applies when combat ends. "
		.. "/fui plates percent, /fui plates value and /fui plates hurt toggle them.")
	page:Check("Show health percentage on nameplates", 0,
		function() return P.Get("percent") end, function(v) P.Set("percent", v) end)
	page:Check("Show health value on nameplates", 0,
		function() return P.Get("value") end, function(v) P.Set("value", v) end)
	page:Check("Only while they're below full health", 24,
		function() return pdb.onlyHurt end, function(v) pdb.onlyHurt = v; ns.SettingChanged(P) end)
	page:Check("Hide their name while they're below full health", 24,
		function() return pdb.hideName end, function(v) pdb.hideName = v; ns.SettingChanged(P) end)

	local N = ns.NameColors
	local ndb = db[N.key]
	local function NChanged() ns.SettingChanged(N) end
	page:Section(N, "Name colors",
		"Colors friendly players' names by who they are to you, so party members stand out from everyone else. "
		.. "Names above heads are drawn by the game unless friendly player nameplates are on, and the game's own "
		.. "names can't be recolored, so this needs the first checkbox (Blizzard's friendly player nameplates in "
		.. "\"Show Only Name\" mode, the same settings as Options > Nameplates). Party wins over raid, raid over guild. "
		.. "/fui names and /fui names plates toggle them.")
	page:Check("Show friendly player names (Blizzard's friendly player nameplates, names only)", 0,
		function() return N.PlatesOn() end, function(v) N.SetPlates(v) end)
	page:Check("Color friendly players' names", 0,
		function() return ndb.enabled end, function(v) ndb.enabled = v; NChanged() end)
	local LABELS = {
		party = "Party members",
		raid = "Raid members (other groups)",
		guild = "Guild members",
		others = "Other players (off: Blizzard's color)",
	}
	for _, g in ipairs(N.GROUPS) do
		local cb = page:Check(LABELS[g], 24,
			function() return ndb[g].on end, function(v) ndb[g].on = v; NChanged() end)
		local sw = page:Color("", 0, function() return ndb[g] end, NChanged, true)
		-- Swatch at the right end of the checkbox row instead of on its own row.
		page.y = page.y + ROW_H
		sw:ClearAllPoints()
		sw:SetPoint("LEFT", cb, "LEFT", 300, 0)
	end
end

---------------------------------------------------------------------------
-- Tab: Chat
---------------------------------------------------------------------------
local function BuildChat(page, db)
	local M = ns.Chat
	local cdb = db[M.key]
	local function Changed() ns.SettingChanged(M) end
	page:Section(M, "Fade",
		"Fades the chat windows (text, background, buttons, tabs and the chat box) while you're not using them. Moving the "
		.. "mouse over the chat or opening the chat box brings them back right away.")
	page:Check("Fade the chat window when it's not in use", 0,
		function() return cdb.fade end, function(v) cdb.fade = v; Changed() end)
	page:Check("Show it again when a new message arrives", 24,
		function() return cdb.showOnMessage end, function(v) cdb.showOnMessage = v; Changed() end)
	page:Sliders(
		{ label = "Fade after", min = 1, max = 60, step = 1, fmt = "%s: %d sec",
			get = function() return cdb.fadeDelay end, set = function(v) cdb.fadeDelay = v; Changed() end },
		{ label = "Opacity when faded", min = 0, max = 90, step = 5, fmt = "%s: %d%%",
			get = function() return cdb.fadeAlpha end, set = function(v) cdb.fadeAlpha = v; Changed() end })

	page:Section(M, "Social button",
		"The friends button above the chat's side buttons (shows how many friends are online). "
		.. "The social window still opens with its keybinding (O by default).")
	page:Check("Hide the social button", 0,
		function() return cdb.hideSocial end, function(v) cdb.hideSocial = v; Changed() end)
end

---------------------------------------------------------------------------
-- Tab: Damage Meter
---------------------------------------------------------------------------
local function BuildDamageMeter(page, db)
	local M = ns.DamageMeter
	local ddb = db[M.key]
	local function Changed() ns.SettingChanged(M) end
	page:Section(M, "Hide when collapsed",
		"Hides Blizzard's damage meter while it's collapsed to its title bar (the arrow at its top right). "
		.. "Move the mouse over its spot to see it again and expand it. Always shown in Edit Mode.")
	page:Check("Hide the damage meter while it's collapsed", 0,
		function() return ddb.hideCollapsed end, function(v) ddb.hideCollapsed = v; Changed() end)
	page:Check("Show it anyway while I'm in combat", 24,
		function() return ddb.showInCombat end, function(v) ddb.showInCombat = v; Changed() end)
	page:Sliders({ label = "Opacity while hidden", min = 0, max = 90, step = 5, fmt = "%s: %d%%",
		get = function() return ddb.hiddenAlpha end, set = function(v) ddb.hiddenAlpha = v; Changed() end })
end

---------------------------------------------------------------------------
-- Tab: World Map
---------------------------------------------------------------------------
local function BuildWorldMap(page, db)
	local M = ns.MapNPCs
	local mdb = db[M.key]
	local function Changed() ns.SettingChanged(M) end
	page:Section(M, "NPC icons",
		"Shows town NPCs on zone and city maps, with the minimap tracking icons: vendors, trainers, auctioneers, "
		.. "bankers, innkeepers, flight masters and more. NPCs hostile to your faction are left out. The button "
		.. "in the map's top-left corner picks what's shown, like the minimap's tracking button.")
	page:Check("Show NPC icons on the world map", 0,
		function() return mdb.enabled end, function(v) mdb.enabled = v; Changed() end)
	page:Check("Show the NPC icon button on the world map", 0,
		function() return mdb.button end, function(v) mdb.button = v; Changed() end)
	page:Check("Show class trainers for every class (not just yours)", 0,
		function() return mdb.allClasses end, function(v) mdb.allClasses = v; Changed() end)
	page:Sliders({ label = "Icon size", min = 10, max = 32, step = 1, fmt = "%s: %d px",
		get = function() return mdb.iconSize end, set = function(v) mdb.iconSize = v; Changed() end })

	page:Section(M, "Shown on the map")
	for _, role in ipairs(M.ROLES) do
		local cb = page:Check(M.RoleName(role), 0,
			function() return mdb.show[role.key] end, function(v) mdb.show[role.key] = v; Changed() end)
		local icon = cb:CreateTexture(nil, "ARTWORK")
		icon:SetSize(18, 18)
		icon:SetPoint("LEFT", cb, "RIGHT", 180, 0)
		icon:SetTexture(M.RoleIcon(role))
	end

	local L = ns.LibraryBooks
	local ldb = db[L.key]
	local function LChanged() ns.SettingChanged(L) end
	page:Section(L, "Library books",
		"Marks the library books (\"a fine addition to any library's collection\") on the world map until you turn them "
		.. "in to the librarian. Books in your bags or bank keep a check mark, and the librarian gets a turn-in mark while "
		.. "you hold books for them. The bank is read whenever you open it. Click a book to set a waypoint; /fui books lists them.")
	page:Check("Show library books on the world map", 0,
		function() return ldb.enabled end, function(v) ldb.enabled = v; LChanged() end)
	page:Check("Also on continent and world maps", 24,
		function() return ldb.continent end, function(v) ldb.continent = v; LChanged() end)
	page:Check("Keep books I already have (bags or bank) on the map", 24,
		function() return ldb.owned end, function(v) ldb.owned = v; LChanged() end)
	page:Check("Show a turn-in mark on the librarian while I hold books", 24,
		function() return ldb.turnIn end, function(v) ldb.turnIn = v; LChanged() end)
	page:Check("Also on the minimap", 24,
		function() return ldb.minimap end, function(v) ldb.minimap = v; LChanged() end)
	page:Check("Chat message when I pick up or turn in a book", 0,
		function() return ldb.announce end, function(v) ldb.announce = v; LChanged() end)
	page:Sliders({ label = "Book icon size", min = 12, max = 32, step = 1, fmt = "%s: %d px",
		get = function() return ldb.iconSize end, set = function(v) ldb.iconSize = v; LChanged() end },
		{ label = "Minimap icon size", min = 8, max = 24, step = 1, fmt = "%s: %d px",
		get = function() return ldb.minimapIconSize end, set = function(v) ldb.minimapIconSize = v; LChanged() end })

	local Z = ns.MapZoom
	local zdb = db[Z.key]
	local function ZChanged() ns.SettingChanged(Z) end
	page:Section(Z, "Map zoom (experimental)",
		"Lets zone and city maps zoom in further than Blizzard allows; the map art gets blurrier past Blizzard's limit. "
		.. "Changes apply the next time the map opens or changes zone. Experimental: if shift-clicking the waypoint pin "
		.. "to copy /way gets blocked, turn this off and /reload.")
	page:Check("Let the world map zoom in further", 0,
		function() return zdb.enabled end, function(v) zdb.enabled = v; ZChanged() end)
	page:Sliders({ label = "Deepest zoom", min = 150, max = 400, step = 50, fmt = "%s: %d%%",
		get = function() return zdb.maxZoom end, set = function(v) zdb.maxZoom = v; ZChanged() end })
end

local TABS = {
	{ key = "bags",        text = "Bags",         build = BuildBags },
	{ key = "actionbars",  text = "Action Bars",  build = BuildActionBars },
	{ key = "playerframe", text = "Player Frame", build = BuildPlayerFrame },
	{ key = "nameplates",  text = "Nameplates",   build = BuildNameplates },
	{ key = "chat",        text = "Chat",         build = BuildChat },
	{ key = "damagemeter", text = "Damage Meter", build = BuildDamageMeter },
	{ key = "worldmap",    text = "World Map",    build = BuildWorldMap },
}

---------------------------------------------------------------------------
-- Panel
---------------------------------------------------------------------------
local pages = {}
local currentPage
local LayoutTabs

local function SelectTab(key)
	local found
	for _, page in ipairs(pages) do
		if page.tab.key == key then found = page end
	end
	found = found or pages[1]
	for _, page in ipairs(pages) do
		local on = page == found
		page.scroll:SetShown(on)
		page.tabButton:SetSelected(on)
	end
	currentPage = found
	ns.db.optionsTab = found.tab.key
end

-- "Defaults" resets the features on the current tab (after a confirmation,
-- like Blizzard's Defaults button).
local function ResetCurrentTab()
	if not currentPage then return end
	local done = {}
	for _, module in ipairs(currentPage.modules) do
		if not done[module] then
			done[module] = true
			ns.ResetModule(module)
		end
	end
	ns.RefreshOptions()
	ns.Msg(currentPage.tab.text .. " options reset to defaults.")
end

StaticPopupDialogs["FOREVERUI_RESET_TAB"] = {
	text = "Reset all %s options to their defaults?",
	button1 = YES,
	button2 = NO,
	OnAccept = function() ns.Try("options reset", ResetCurrentTab) end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
}

-- Tabs get TAB_PAD around their label and TAB_GAP between them. When they
-- don't all fit across the panel, the padding shrinks evenly (to TAB_PAD_MIN)
-- so the last tab doesn't run off the edge.
local TAB_LEFT, TAB_RIGHT = 12, 12
local TAB_PAD, TAB_PAD_MIN, TAB_GAP = 40, 16, 5

function LayoutTabs(panel)
	if #pages == 0 or not pages[1].tabButton then return end
	local textW = 0
	for _, page in ipairs(pages) do textW = textW + page.tabButton.Text:GetStringWidth() end
	local gaps = TAB_GAP * (#pages - 1)
	local avail = (panel:GetWidth() or 0) - TAB_LEFT - TAB_RIGHT
	local pad = TAB_PAD
	if avail > 0 and textW + gaps + TAB_PAD * #pages > avail then
		pad = math.max(TAB_PAD_MIN, math.floor((avail - textW - gaps) / #pages))
	end
	local prev
	for _, page in ipairs(pages) do
		local tab = page.tabButton
		tab:SetSize(tab.Text:GetStringWidth() + pad, 37)
		tab:ClearAllPoints()
		if prev then
			tab:SetPoint("BOTTOMLEFT", prev, "BOTTOMRIGHT", TAB_GAP, 0)
		else
			tab:SetPoint("BOTTOMLEFT", panel, "TOPLEFT", TAB_LEFT, -HEADER_H + 4)
		end
		prev = tab
	end
end

local function BuildHeader(panel)
	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightHuge")
	title:SetPoint("TOPLEFT", 7, -22)
	title:SetText("ForeverUI")

	local hint = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	hint:SetPoint("BOTTOMLEFT", title, "BOTTOMRIGHT", 12, 2)
	hint:SetText("/fui help  ·  /fui debug")

	local defaults = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	defaults:SetSize(96, 22)
	defaults:SetPoint("TOPRIGHT", -36, -16)
	defaults:SetText(SETTINGS_DEFAULTS or "Defaults")
	defaults:SetScript("OnClick", function()
		if currentPage then StaticPopup_Show("FOREVERUI_RESET_TAB", currentPage.tab.text) end
	end)

	local divider = panel:CreateTexture(nil, "ARTWORK")
	divider:SetAtlas("Options_HorizontalDivider", true)
	divider:SetPoint("TOP", 0, -HEADER_H + 4)

	for _, page in ipairs(pages) do
		local tab = CreateFrame("Button", nil, panel, "MinimalTabTemplate")
		tab.tabText = page.tab.text
		tab.Text:SetText(page.tab.text)
		tab:SetScript("OnClick", function()
			if PlaySound and SOUNDKIT then PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB) end
			SelectTab(page.tab.key)
		end)
		page.tabButton = tab
	end
	LayoutTabs(panel)
	panel:HookScript("OnSizeChanged", LayoutTabs)
end

function ns.BuildOptions()
	local db = ns.db

	local panel = CreateFrame("Frame")
	panel.name = "ForeverUI"

	for _, tab in ipairs(TABS) do
		local page = NewPage(panel, tab)
		ns.Try("options " .. tab.key, tab.build, page, db)
		page:Finish()
		pages[#pages + 1] = page
	end
	BuildHeader(panel)

	function ns.RefreshOptions()
		for _, w in ipairs(widgets) do w.Refresh() end
	end
	panel:SetScript("OnShow", function(self)
		LayoutTabs(self) -- the panel's width is only known once Settings shows it
		ns.RefreshOptions()
	end)
	ns.RefreshOptions()
	SelectTab(db.optionsTab)

	if Settings and Settings.RegisterCanvasLayoutCategory then
		local cat = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
		Settings.RegisterAddOnCategory(cat)
		ns.category = cat
	elseif InterfaceOptions_AddCategory then
		InterfaceOptions_AddCategory(panel)
	end
	ns.panel = panel
end

-- Opens the options, optionally on a tab ("bags", "actionbars", "playerframe", "nameplates", "chat", "damagemeter").
function ns.OpenOptions(tabKey)
	if tabKey and #pages > 0 then SelectTab(tabKey) end
	if Settings and Settings.OpenToCategory and ns.category then
		local ok = pcall(Settings.OpenToCategory, ns.category:GetID())
		if ok then return end
	end
	if InterfaceOptionsFrame_OpenToCategory and ns.panel then
		InterfaceOptionsFrame_OpenToCategory(ns.panel)
		InterfaceOptionsFrame_OpenToCategory(ns.panel)
	end
end
