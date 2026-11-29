local _, ns = ...

---------------------------------------------------------------------------
-- Options panel (Settings > AddOns > PartyLedger)
---------------------------------------------------------------------------
local ROW_H = 28
local MAX_TEMPLATES = 10
local TEMPLATE_W = 520
local widgets = {}

local COOLDOWNS = { 0, 5, 10, 30, 60 }

local function Refresh()
	for _, w in ipairs(widgets) do w.Refresh() end
end
ns.RefreshOptions = Refresh

-- Template i was removed: flags using it fall back to template 1, later ones shift up.
local function RemoveTemplate(i)
	local db = ns.db
	table.remove(db.templates, i)
	for _, p in pairs(db.players) do
		local f = p.flag
		if f and f.template == i then
			f.template = 1
		elseif f and f.template > i then
			f.template = f.template - 1
		end
	end
	if db.defaultTemplate == i then
		db.defaultTemplate = 1
	elseif db.defaultTemplate > i then
		db.defaultTemplate = db.defaultTemplate - 1
	end
end

function ns.BuildOptions()
	local db = ns.db

	local panel = CreateFrame("Frame")
	panel.name = "PartyLedger"

	local scroll = CreateFrame("ScrollFrame", "PartyLedgerOptionsScroll", panel, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 0, -8)
	scroll:SetPoint("BOTTOMRIGHT", -30, 8)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(640, 100)
	scroll:SetScrollChild(content)

	local y = -8
	local function Text(text, font, x, width)
		local t = content:CreateFontString(nil, "ARTWORK", font)
		t:SetPoint("TOPLEFT", x or 16, y)
		t:SetJustifyH("LEFT")
		if width then t:SetWidth(width) end
		t:SetText(text)
		return t
	end

	Text("PartyLedger", "GameFontNormalLarge")
	y = y - 24
	Text("Remembers who you grouped with and warns you (or your group) when a player you flagged shows up again. "
		.. "Players are recognised by their character ID, so a rename doesn't hide them. Open the list with /pledger.",
		"GameFontHighlightSmall", 16, 600)
	y = y - 40

	local function Check(label, tip, key, onChange)
		local cb = CreateFrame("CheckButton", nil, content, "UICheckButtonTemplate")
		cb:SetPoint("TOPLEFT", 16, y)
		cb:SetSize(24, 24)
		local t = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		t:SetPoint("LEFT", cb, "RIGHT", 2, 0)
		t:SetText(label)
		cb:SetScript("OnClick", function(self)
			db[key] = self:GetChecked() and true or false
			if onChange then onChange() end
			if ns.RefreshUI then ns.RefreshUI() end
		end)
		cb:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip_SetTitle(GameTooltip, label)
			GameTooltip_AddNormalLine(GameTooltip, tip, true)
			GameTooltip:Show()
		end)
		cb:SetScript("OnLeave", GameTooltip_Hide)
		cb.Refresh = function() cb:SetChecked(db[key] and true or false) end
		widgets[#widgets + 1] = cb
		y = y - ROW_H
		return cb
	end

	local function Dropdown(label, width, choices, get, set)
		local t = Text(label, "GameFontHighlight", 20)
		t:SetPoint("TOPLEFT", 20, y - 4)
		local dd = CreateFrame("DropdownButton", nil, content, "WowStyle1DropdownTemplate")
		dd:SetPoint("TOPLEFT", 200, y)
		dd:SetWidth(width)
		dd:SetupMenu(function(_, root)
			for _, c in ipairs(choices()) do
				root:CreateRadio(c.text, function() return get() == c.value end, function() set(c.value) end)
			end
		end)
		dd.Refresh = function() dd:GenerateMenu() end
		widgets[#widgets + 1] = dd
		y = y - ROW_H - 4
		return dd
	end

	local function Header(text)
		y = y - 8
		Text(text, "GameFontNormal")
		y = y - 22
	end

	-- Modules ------------------------------------------------------------
	Header("What PartyLedger does")
	Check("Record everyone I group with",
		"Saves each party and raid member: name, class, level, when and where you grouped, and how often "
		.. "they rolled Need, Greed or Pass. Flagged players are always kept up to date.",
		"history", function() ns.QueueScan(0.2) end)
	Check("Warn me about flagged players",
		"When a flagged player is in your group (they join yours or you join theirs) or invites you, "
		.. "show their warning. Each flag chooses whether only you see it or your group does.",
		"alerts", function() ns.QueueScan(0.2) end)
	Check("Show flags and notes on player tooltips",
		"Adds a red \"flagged\" line, how often you grouped and your note to recorded players' tooltips.",
		"tooltip")
	Check("Add PartyLedger to player right-click menus",
		"Adds \"Flag player\" to the menu you get when right-clicking a player's portrait, or their name in chat.",
		"menu")
	Check("Show minimap button",
		"A round PartyLedger button on the minimap: click opens the list, right-click opens a menu, drag to move it.",
		"minimapButton", function() ns.UpdateMinimapButton() end)

	-- Group chat ---------------------------------------------------------
	Header("Group chat warnings")
	Dropdown("Posting", 300, function()
		return {
			{ value = "auto", text = "Send automatically" },
			{ value = "chatbox", text = "Put in my chat box (I press Enter)" },
		}
	end, function() return db.partySend end, function(v) db.partySend = v end)
	Dropdown("Repeat for the same player", 300, function()
		local out = {}
		for _, m in ipairs(COOLDOWNS) do
			out[#out + 1] = { value = m * 60, text = m == 0 and "Every time they join" or ("At most every " .. m .. " min") }
		end
		return out
	end, function() return db.partyCooldown end, function(v) db.partyCooldown = v end)

	-- New flags ----------------------------------------------------------
	Header("Newly flagged players start with")
	Dropdown("Warn", 300, function()
		return {
			{ value = "private", text = "Only me (a chat line only you see)" },
			{ value = "party", text = "My group (posted in party/raid chat)" },
		}
	end, function() return db.defaultMode end, function(v) db.defaultMode = v end)
	Dropdown("Message", 300, function()
		local out = {}
		for i, t in ipairs(db.templates) do
			out[#out + 1] = { value = i, text = (#t > 50 and (t:sub(1, 47) .. "...") or t) }
		end
		return out
	end, function() return db.defaultTemplate end, function(v) db.defaultTemplate = v end)

	-- Templates ----------------------------------------------------------
	Header("Message templates")
	Text("{name} becomes their full name (first name and surname), {reason} the reason you typed, {needs} how many Need rolls PartyLedger saw "
		.. "from them, {class} and {level} their class and level. Group chat messages are cut at 255 characters.",
		"GameFontHighlightSmall", 16, 600)
	y = y - 34

	local rowsTop = y
	local rows = {}
	local addButton, resetButton
	local function Layout()
		local n = #db.templates
		for i, row in ipairs(rows) do
			row:SetShown(i <= n)
			if i <= n then
				row.Number:SetText(i .. ".")
				if not row.Box:HasFocus() then
					row.Box:SetText(db.templates[i])
					row.Box:SetCursorPosition(0)
				end
				row.Remove:SetShown(n > 1)
			end
		end
		local below = rowsTop - n * ROW_H - 6
		addButton:SetPoint("TOPLEFT", 40, below)
		addButton:SetEnabled(n < MAX_TEMPLATES)
		content:SetHeight(-below + 50)
	end

	for i = 1, MAX_TEMPLATES do
		local row = CreateFrame("Frame", nil, content)
		row:SetSize(TEMPLATE_W + 80, ROW_H)
		row:SetPoint("TOPLEFT", 16, rowsTop - (i - 1) * ROW_H)
		row.Number = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		row.Number:SetPoint("LEFT", 4, 0)
		row.Box = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
		row.Box:SetSize(TEMPLATE_W, 20)
		row.Box:SetPoint("LEFT", 30, 0)
		row.Box:SetAutoFocus(false)
		row.Box:SetMaxLetters(240)
		row.Box:SetScript("OnTextChanged", function(self, userInput)
			if not userInput then return end
			local text = self:GetText() or ""
			if text:find("%S") then db.templates[i] = text end
			if ns.RefreshUI then ns.RefreshUI() end
		end)
		row.Box:SetScript("OnEnterPressed", row.Box.ClearFocus)
		row.Box:SetScript("OnEscapePressed", row.Box.ClearFocus)
		row.Box:SetScript("OnEditFocusLost", function(self)
			self:SetText(db.templates[i] or "")
			self:SetCursorPosition(0)
		end)
		row.Remove = CreateFrame("Button", nil, row)
		row.Remove:SetSize(18, 18)
		row.Remove:SetPoint("LEFT", row.Box, "RIGHT", 8, 0)
		row.Remove:SetNormalAtlas("common-icon-redx")
		row.Remove:SetHighlightAtlas("common-icon-redx", "ADD")
		row.Remove:SetScript("OnClick", function()
			RemoveTemplate(i)
			Refresh()
			if ns.RefreshUI then ns.RefreshUI() end
		end)
		row.Remove:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip_SetTitle(GameTooltip, "Remove template")
			GameTooltip_AddNormalLine(GameTooltip, "Flagged players using it switch to template 1.", true)
			GameTooltip:Show()
		end)
		row.Remove:SetScript("OnLeave", GameTooltip_Hide)
		rows[i] = row
	end

	addButton = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
	addButton:SetSize(140, 22)
	addButton:SetText("Add template")
	addButton:SetScript("OnClick", function()
		if #db.templates >= MAX_TEMPLATES then return end
		tinsert(db.templates, "{name}: {reason}")
		Refresh()
	end)
	resetButton = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
	resetButton:SetSize(160, 22)
	resetButton:SetPoint("LEFT", addButton, "RIGHT", 10, 0)
	resetButton:SetText("Reset templates")
	resetButton:SetScript("OnClick", function() StaticPopup_Show("PARTYLEDGER_RESET_TEMPLATES") end)
	widgets[#widgets + 1] = { Refresh = Layout }

	panel:SetScript("OnShow", Refresh)
	panel:SetScript("OnHide", function()
		for _, row in ipairs(rows) do
			if row.Box:HasFocus() then row.Box:ClearFocus() end
		end
	end)
	Refresh()

	if Settings and Settings.RegisterCanvasLayoutCategory then
		local cat = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
		Settings.RegisterAddOnCategory(cat)
		ns.category = cat
	elseif InterfaceOptions_AddCategory then
		InterfaceOptions_AddCategory(panel)
	end
	ns.panel = panel
end

StaticPopupDialogs.PARTYLEDGER_RESET_TEMPLATES = {
	text = "Replace your message templates with the defaults? Custom messages on flagged players stay.",
	button1 = YES,
	button2 = NO,
	OnAccept = function()
		local db = ns.db
		wipe(db.templates)
		for i, t in ipairs(ns.DEFAULT_TEMPLATES) do db.templates[i] = t end
		for _, p in pairs(db.players) do
			if p.flag and p.flag.template > #db.templates then p.flag.template = 1 end
		end
		if db.defaultTemplate > #db.templates then db.defaultTemplate = 1 end
		Refresh()
		if ns.RefreshUI then ns.RefreshUI() end
	end,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
}

function ns.OpenOptions()
	if Settings and Settings.OpenToCategory and ns.category then
		local ok = pcall(Settings.OpenToCategory, ns.category:GetID())
		if ok then return end
	end
	if InterfaceOptionsFrame_OpenToCategory and ns.panel then
		InterfaceOptionsFrame_OpenToCategory(ns.panel)
	end
end
