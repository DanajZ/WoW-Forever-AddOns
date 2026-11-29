local _, ns = ...

---------------------------------------------------------------------------
-- Options panel (Settings > AddOns > ChatSweeper)
---------------------------------------------------------------------------
local ROW_H = 26
local COL_W = 300
local widgets = {}

local function WindowName(i)
	local name
	if FCF_GetChatWindowInfo then
		local ok, n = pcall(FCF_GetChatWindowInfo, i)
		if ok then name = n end
	end
	if (not name or name == "") and GetChatWindowInfo then
		local ok, n = pcall(GetChatWindowInfo, i)
		if ok then name = n end
	end
	return name
end

local function ChannelName(i)
	if not GetChannelName then return nil end
	local ok, id, name = pcall(GetChannelName, i)
	if ok and id and id ~= 0 and name then return name end
end

function ns.BuildOptions()
	local db = ns.db

	local panel = CreateFrame("Frame")
	panel.name = "ChatSweeper"

	local scroll = CreateFrame("ScrollFrame", "ChatSweeperOptionsScroll", panel, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 0, -8)
	scroll:SetPoint("BOTTOMRIGHT", -30, 8)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(640, 100)
	scroll:SetScrollChild(content)

	local y = -8

	local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, y)
	title:SetText("ChatSweeper")
	y = y - 24

	local sub = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", 16, y)
	sub:SetWidth(600)
	sub:SetJustifyH("LEFT")
	sub:SetText("Ticked message types show as normal, then get deleted from the chat window "
		.. "when they have faded out (the window's fade time, normally about 2 minutes), "
		.. "or a set number of seconds after they arrived, whichever comes first. "
		.. "Hovering or scrolling the chat makes faded lines visible again; deleted lines are gone for good. "
		.. "/csweep help lists slash commands.")
	y = y - 52

	local function MakeCheck(parent, label, x, yy, get, set)
		local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
		cb:SetPoint("TOPLEFT", x, yy)
		cb:SetSize(24, 24)
		local t = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		t:SetPoint("LEFT", cb, "RIGHT", 2, 0)
		t:SetText(label)
		cb.label = t
		cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
		cb.Refresh = function() cb:SetChecked(get() and true or false) end
		widgets[#widgets + 1] = cb
		return cb
	end

	local function Header(text, x, yy)
		local h = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
		h:SetPoint("TOPLEFT", x, yy)
		h:SetText(text)
		return h
	end

	-- General ------------------------------------------------------------
	MakeCheck(content, "Enable ChatSweeper", 16, y,
		function() return db.enabled end,
		function(v)
			db.enabled = v
			if not v then wipe(ns.queues) end
		end)
	y = y - ROW_H
	MakeCheck(content, "Don't delete while a window is scrolled up (wait until it's back at the bottom)", 16, y,
		function() return db.pauseWhenScrolled end,
		function(v) db.pauseWhenScrolled = v end)
	y = y - ROW_H - 10

	-- Windows ------------------------------------------------------------
	Header("Chat windows to clean", 16, y)
	y = y - 22
	local maxWin = NUM_CHAT_WINDOWS or 10
	local perCol = math.ceil(maxWin / 2)
	for i = 1, maxWin do
		local frameName = "ChatFrame" .. i
		local col = (i - 1) >= perCol and 1 or 0
		local row = (i - 1) % perCol
		local cb = MakeCheck(content, frameName, 24 + col * COL_W, y - row * ROW_H,
			function() return db.windows[frameName] ~= false end,
			function(v)
				db.windows[frameName] = v and nil or false
				if not v and _G[frameName] then ns.ForgetFrame(_G[frameName]) end
			end)
		local baseRefresh = cb.Refresh
		cb.Refresh = function()
			baseRefresh()
			local name = WindowName(i)
			if name and name ~= "" then
				cb.label:SetText(i .. ". " .. name)
				cb.label:SetTextColor(1, 1, 1)
			else
				cb.label:SetText(i .. ". (unused)")
				cb.label:SetTextColor(0.5, 0.5, 0.5)
			end
		end
	end
	y = y - perCol * ROW_H - 10

	-- Loot kinds ---------------------------------------------------------
	Header("Hide loot messages", 16, y)
	y = y - 18
	local lootHint = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	lootHint:SetPoint("TOPLEFT", 16, y)
	lootHint:SetWidth(600)
	lootHint:SetJustifyH("LEFT")
	lootHint:SetText("Ticked kinds of Item Loot lines never show up in the cleaned chat windows. "
		.. "Everything else (your own loot, other roll kinds) follows the Item Loot setting below.")
	y = y - 20
	local kinds = ns.LOOT_KINDS
	local lootPerCol = math.ceil(#kinds / 2)
	for i, k in ipairs(kinds) do
		local col = (i - 1) >= lootPerCol and 1 or 0
		local row = (i - 1) % lootPerCol
		local cb = MakeCheck(content, k.label, 24 + col * COL_W, y - row * ROW_H,
			function() return db.lootHide[k.key] end,
			function(v) db.lootHide[k.key] = v end)
		cb:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip_SetTitle(GameTooltip, "Hide " .. k.label .. " lines")
			GameTooltip_AddHighlightLine(GameTooltip, k.tip, true)
			if (k.count or 0) == 0 then
				GameTooltip_AddErrorLine(GameTooltip, "This client has no such messages.", true)
			end
			GameTooltip:Show()
		end)
		cb:SetScript("OnLeave", GameTooltip_Hide)
		local baseRefresh = cb.Refresh
		cb.Refresh = function()
			baseRefresh()
			local missing = (k.count or 0) == 0
			cb.label:SetFontObject(missing and "GameFontDisable" or "GameFontHighlight")
		end
	end
	y = y - lootPerCol * ROW_H - 10

	-- Message types ------------------------------------------------------
	local hint = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	hint:SetPoint("TOPLEFT", 16, y)
	hint:SetText("Tick a type to delete it. Faded: delete once the line fades out. "
		.. "Secs: delete that many seconds after it arrives (0 = off).")
	y = y - 20

	local FADE_X, BOX_X = 196, 228   -- offsets of the "faded" checkbox and seconds box in a row
	local BOX_W = 48                 -- fits 4 digits plus the right text inset

	local function MakeTypeRow(e, x, yy)
		local setting = db.types[e.key]
		local cb = MakeCheck(content, e.label, x, yy,
			function() return setting.on end,
			function(v)
				setting.on = v
				if not v then ns.ForgetKey(e.key) end
			end)
		cb.label:SetWidth(FADE_X - 30)
		cb.label:SetJustifyH("LEFT")
		cb.label:SetWordWrap(false)

		-- With no seconds set, "when faded" is the only trigger and stays on.
		local fadeCb = MakeCheck(content, "", x + FADE_X, yy,
			function() return setting.fade or setting.delay <= 0 end,
			function(v)
				setting.fade = v or setting.delay <= 0
				ns.RefreshOptions()
			end)
		fadeCb:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText("Delete when faded")
			GameTooltip:AddLine("Delete the line once it has faded out of the chat window.", 1, 1, 1, true)
			GameTooltip:AddLine("Always on when Secs is 0.", nil, nil, nil, true)
			GameTooltip:Show()
		end)
		fadeCb:SetScript("OnLeave", GameTooltip_Hide)

		local box = CreateFrame("EditBox", nil, content, "InputBoxTemplate")
		box:SetSize(BOX_W, 20)
		box:SetPoint("TOPLEFT", x + BOX_X + 6, yy - 2)
		box:SetAutoFocus(false)
		box:SetMultiLine(false)
		box:SetNumeric(true)
		box:SetMaxLetters(ns.MAX_DELAY_DIGITS)
		-- Left-justified like Blizzard's own input boxes. Right-justified text set while
		-- the panel is hidden (no width yet) scrolls out of view until the cursor moves.
		box:SetJustifyH("LEFT")
		-- InputBoxVisualTemplate draws its right border inside the box; keep digits clear of it.
		box:SetTextInsets(0, 6, 0, 0)
		-- Show the saved value scrolled to its start.
		local function ShowValue()
			box:SetText(tostring(setting.delay))
			box:SetCursorPosition(0)
		end
		-- Save on every keystroke: Escape (e.g. to close Settings) or closing the
		-- panel doesn't reliably fire OnEditFocusLost, so a commit-on-exit loses input.
		box:SetScript("OnTextChanged", function(self, userInput)
			if not userInput then return end
			local v = tonumber(self:GetText())
			if v then
				setting.delay = v
				fadeCb.Refresh()
			end
		end)
		local function Done(self)
			self:ClearFocus()
			ShowValue()
			fadeCb.Refresh()
		end
		box:SetScript("OnEnterPressed", Done)
		box:SetScript("OnEscapePressed", Done)
		box:SetScript("OnEditFocusLost", function()
			ShowValue()
			fadeCb.Refresh()
		end)
		-- InputBoxTemplate highlights all text on focus; just place the cursor instead.
		box:SetScript("OnEditFocusGained", function(self)
			self:HighlightText(0, 0)
			self:SetCursorPosition(#(self:GetText() or ""))
		end)
		local unit = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		unit:SetPoint("LEFT", box, "RIGHT", 4, 0)
		unit:SetText("s")
		box.Refresh = function()
			if not box:HasFocus() then ShowValue() end
		end
		widgets[#widgets + 1] = box

		if e.channel then
			local baseRefresh = cb.Refresh
			cb.Refresh = function()
				baseRefresh()
				local name = ChannelName(e.channel)
				cb.label:SetText(e.channel .. ". " .. (name or "(not joined)"))
				cb.label:SetTextColor(name and 1 or 0.5, name and 1 or 0.5, name and 1 or 0.5)
			end
		end
	end

	-- Two columns: sections flow down the left column until it is about as
	-- long as the right one would be, like Blizzard's chat settings.
	local colY = { y, y }
	local total = 0
	for _, s in ipairs(ns.SECTIONS) do total = total + #s.entries + 2 end
	local col = 1
	local leftRows = 0
	for _, section in ipairs(ns.SECTIONS) do
		local rows = #section.entries + 2
		if col == 1 and leftRows > 0 and leftRows + rows / 2 > total / 2 then col = 2 end
		if col == 1 then leftRows = leftRows + rows end
		local x = 16 + (col - 1) * COL_W
		Header(section.title, x, colY[col])
		local fadeHdr = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
		fadeHdr:SetPoint("TOP", content, "TOPLEFT", x + 8 + FADE_X + 12, colY[col] - 2)
		fadeHdr:SetText("Faded")
		local secsHdr = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
		secsHdr:SetPoint("TOP", content, "TOPLEFT", x + 8 + BOX_X + 6 + BOX_W / 2, colY[col] - 2)
		secsHdr:SetText("Secs")
		colY[col] = colY[col] - 20
		for _, e in ipairs(section.entries) do
			MakeTypeRow(e, x + 8, colY[col])
			colY[col] = colY[col] - ROW_H
		end
		colY[col] = colY[col] - 14
	end
	content:SetHeight(-math.min(colY[1], colY[2]) + 20)

	function ns.RefreshOptions()
		for _, w in ipairs(widgets) do w.Refresh() end
	end
	panel:SetScript("OnShow", function()
		ns.RefreshOptions()
		-- Again next frame, once the boxes have their size, so their text scrolls into view.
		if C_Timer and C_Timer.After then C_Timer.After(0, ns.RefreshOptions) end
	end)
	-- A hidden EditBox can keep keyboard focus; drop it so the boxes show saved values.
	panel:SetScript("OnHide", function()
		for _, w in ipairs(widgets) do
			if w.HasFocus and w:HasFocus() then w:ClearFocus() end
		end
	end)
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
