local _, ns = ...

---------------------------------------------------------------------------
-- Options panel (Settings > AddOns > FavoriteItems)
---------------------------------------------------------------------------
function ns.BuildOptions()
	local panel = CreateFrame("Frame")
	panel.name = "FavoriteItems"

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("FavoriteItems")

	local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
	sub:SetWidth(600)
	sub:SetJustifyH("LEFT")
	sub:SetText("Click an item in your bags with the key(s) chosen below held down to mark it as a "
		.. "favorite (a star appears on it). Favorites can't be sold to a merchant, put on the auction house, or deleted. "
		.. "You can still put them in your bank. Favorites are shared by all your characters. "
		.. "/fav help lists slash commands.")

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
	keyLabel:SetText("Mark / unmark with: hold")

	local dd = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
	dd:SetPoint("LEFT", keyLabel, "RIGHT", 10, 0)
	dd:SetWidth(220)
	dd:SetupMenu(function(_, root)
		for _, m in ipairs(ns.MODIFIERS) do
			root:CreateRadio(m.text,
				function() return ns.db.clickModifier == m.key end,
				function() ns.SetModifier(m.key) end)
		end
	end)

	local keyNote = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	keyNote:SetPoint("LEFT", dd, "RIGHT", 10, 0)
	keyNote:SetText("+ left-click a bag item")

	local count = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	count:SetPoint("TOPLEFT", keyLabel, "BOTTOMLEFT", 0, -22)

	local listBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	listBtn:SetSize(140, 22)
	listBtn:SetPoint("LEFT", count, "RIGHT", 12, 0)
	listBtn:SetText("List in chat")
	listBtn:SetScript("OnClick", function() SlashCmdList["FAVORITEITEMS"]("list") end)

	function ns.RefreshOptions()
		cb:SetChecked(ns.db.enabled and true or false)
		count:SetText(("Favorites: %d"):format(ns.NumFavorites()))
		if dd.GenerateMenu then dd:GenerateMenu() end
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
	SlashCmdList["FAVORITEITEMS"]("help")
end
