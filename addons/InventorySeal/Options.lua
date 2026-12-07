local _, ns = ...

---------------------------------------------------------------------------
-- Options panel (Settings > AddOns > InventorySeal)
---------------------------------------------------------------------------
function ns.BuildOptions()
	local panel = CreateFrame("Frame")
	panel.name = "Inventory Seal"

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("Inventory Seal")

	local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
	sub:SetWidth(600)
	sub:SetJustifyH("LEFT")
	sub:SetText("Click an item in your bags or bank with the button and key(s) chosen below to mark it as a "
		.. "favorite (a red wax seal appears on it). Favorites can't be sold to a merchant, put on the auction house, or deleted. "
		.. "You can still put them in your bank. Favorites are shared by all your characters. "
		.. "/seal help lists slash commands.")

	local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
	cb:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", -2, -14)
	cb:SetSize(24, 24)
	local label = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	label:SetPoint("LEFT", cb, "RIGHT", 2, 0)
	label:SetText("Protect favorite items")
	cb:SetScript("OnClick", function(self)
		ns.db.enabled = self:GetChecked() and true or false
		ns.Changed()
	end)

	local keyLabel = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	keyLabel:SetPoint("TOPLEFT", cb, "BOTTOMLEFT", 2, -14)
	keyLabel:SetText("Mark / unmark with:")

	local modDD = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
	modDD:SetPoint("LEFT", keyLabel, "RIGHT", 10, 0)
	modDD:SetWidth(150)
	modDD:SetupMenu(function(_, root)
		for _, m in ipairs(ns.MODIFIERS) do
			local radio = root:CreateRadio(m.text,
				function() return ns.db.clickModifier == m.key end,
				function() ns.SetClick(nil, m.key) end)
			if not ns.IsValidCombo(ns.db.clickButton, m.key) and radio.SetEnabled then
				radio:SetEnabled(false)
			end
		end
	end)

	local plus = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	plus:SetPoint("LEFT", modDD, "RIGHT", 8, 0)
	plus:SetText("+")

	local btnDD = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
	btnDD:SetPoint("LEFT", plus, "RIGHT", 8, 0)
	btnDD:SetWidth(240)
	btnDD:SetupMenu(function(_, root)
		for _, b in ipairs(ns.BUTTONS) do
			root:CreateRadio(b.text,
				function() return ns.db.clickButton == b.key end,
				function()
					-- Plain left/right click isn't allowed; fall back to Alt.
					local mod = ns.IsValidCombo(b.key, ns.db.clickModifier) and nil or "ALT"
					ns.SetClick(b.key, mod)
				end)
		end
	end)

	local keyNote = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	keyNote:SetPoint("TOPLEFT", keyLabel, "BOTTOMLEFT", 0, -12)
	keyNote:SetWidth(600)
	keyNote:SetJustifyH("LEFT")

	local only = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
	only:SetPoint("TOPLEFT", keyNote, "BOTTOMLEFT", -4, -10)
	only:SetSize(24, 24)
	local onlyLabel = only:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	onlyLabel:SetPoint("LEFT", only, "RIGHT", 2, 0)
	onlyLabel:SetText("The mark click only marks (doesn't also split stacks, link the item, ...)")
	only:SetScript("OnClick", function(self)
		ns.SetSuppress(self:GetChecked())
	end)
	local onlyNote = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	onlyNote:SetPoint("TOPLEFT", only, "BOTTOMLEFT", 28, -2)
	onlyNote:SetWidth(572)
	onlyNote:SetJustifyH("LEFT")
	onlyNote:SetText("Only on item slots in your bags and bank, and only while exactly the keys above are held. "
		.. "Anywhere else the click works as usual. Middle-click and mouse buttons 4/5 never do anything else on item slots.")

	local cornerLabel = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	cornerLabel:SetPoint("TOPLEFT", onlyNote, "BOTTOMLEFT", -24, -18)
	cornerLabel:SetText("Wax seal position:")

	local cornerDD = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
	cornerDD:SetPoint("LEFT", cornerLabel, "RIGHT", 10, 0)
	cornerDD:SetWidth(150)
	cornerDD:SetupMenu(function(_, root)
		for _, c in ipairs(ns.MARKER_CORNERS) do
			root:CreateRadio(c.text,
				function() return ns.db.markerCorner == c.key end,
				function() ns.SetMarkerCorner(c.key) end)
		end
	end)

	local cornerNote = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	cornerNote:SetPoint("TOPLEFT", cornerLabel, "BOTTOMLEFT", 0, -12)
	cornerNote:SetWidth(600)
	cornerNote:SetJustifyH("LEFT")
	cornerNote:SetText("Move it if another icon (an upgrade arrow, a quest marker, ...) covers it. "
		.. "The bottom right also holds the stack count.")

	local gear = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
	gear:SetPoint("TOPLEFT", cornerNote, "BOTTOMLEFT", -4, -10)
	gear:SetSize(24, 24)
	local gearLabel = gear:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	gearLabel:SetPoint("LEFT", gear, "RIGHT", 2, 0)
	gearLabel:SetText("Also show the wax seal on equipped favorites in the character sheet")
	gear:SetScript("OnClick", function(self)
		ns.SetMarkCharacter(self:GetChecked())
	end)

	local bindNote = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	bindNote:SetPoint("TOPLEFT", gear, "BOTTOMLEFT", 4, -14)
	bindNote:SetWidth(600)
	bindNote:SetJustifyH("LEFT")

	local count = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	count:SetPoint("TOPLEFT", bindNote, "BOTTOMLEFT", 0, -22)

	local listBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	listBtn:SetSize(140, 22)
	listBtn:SetPoint("LEFT", count, "RIGHT", 12, 0)
	listBtn:SetText("List in chat")
	listBtn:SetScript("OnClick", function() SlashCmdList["INVENTORYSEAL"]("list") end)

	function ns.RefreshOptions()
		cb:SetChecked(ns.db.enabled and true or false)
		count:SetText(("Favorites: %d"):format(ns.NumFavorites()))
		if modDD.GenerateMenu then modDD:GenerateMenu() end
		if btnDD.GenerateMenu then btnDD:GenerateMenu() end
		keyNote:SetText(ns.DescribeToggle())
		only:SetChecked(ns.db.suppressOther and true or false)
		if cornerDD.GenerateMenu then cornerDD:GenerateMenu() end
		gear:SetChecked(ns.db.markerCharacter and true or false)
		local key = ns.BindingKey()
		bindNote:SetText(("Any keyboard key or combination: bind \"Mark / unmark the item under the mouse\" in "
			.. "Options > Keybindings > AddOns > Inventory Seal. Current key: %s"):format(
			key and (NORMAL_FONT_COLOR:WrapTextInColorCode(key)) or GRAY_FONT_COLOR:WrapTextInColorCode("not bound")))
	end
	panel:SetScript("OnShow", ns.RefreshOptions)
	ns.RefreshOptions()

	if Settings and Settings.RegisterCanvasLayoutCategory then
		local cat = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
		Settings.RegisterAddOnCategory(cat)
		ns.category = cat
	end
	ns.panel = panel
end

function ns.OpenOptions()
	if Settings and Settings.OpenToCategory and ns.category then
		local ok = pcall(Settings.OpenToCategory, ns.category:GetID())
		if ok then return end
	end
	SlashCmdList["INVENTORYSEAL"]("help")
end
