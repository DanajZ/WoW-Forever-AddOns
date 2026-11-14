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
	sub:SetText("Ticked message types show as normal, then get deleted from the chat window after the delay. "
		.. "A delay of 0 means \"when the line has faded out\" (the window's fade time, normally about 2 minutes). "
		.. "Scrolling up or hovering the chat makes faded lines visible again; deleted lines are gone for good. "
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

	-- Message types ------------------------------------------------------
	local hint = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	hint:SetPoint("TOPLEFT", 16, y)
	hint:SetText("Tick a type to delete it. The box is the delay in seconds (0 = when faded).")
	y = y - 20

	local function MakeTypeRow(e, x, yy)
		local setting = db.types[e.key]
		local cb = MakeCheck(content, e.label, x, yy,
			function() return setting.on end,
			function(v)
				setting.on = v
				if not v then ns.ForgetKey(e.key) end
			end)

		local box = CreateFrame("EditBox", nil, content, "InputBoxTemplate")
		box:SetSize(44, 20)
		box:SetPoint("TOPLEFT", x + 210, yy - 2)
		box:SetAutoFocus(false)
		box:SetNumeric(true)
		box:SetMaxLetters(5)
		box:SetJustifyH("RIGHT")
		local function Save(self)
			local v = tonumber(self:GetText())
			if v then setting.delay = v end
			self:SetText(tostring(setting.delay))
			self:ClearFocus()
		end
		box:SetScript("OnEnterPressed", Save)
		box:SetScript("OnEditFocusLost", Save)
		-- InputBoxTemplate highlights all text on focus; just place the cursor instead.
		box:SetScript("OnEditFocusGained", function(self)
			self:HighlightText(0, 0)
			self:SetCursorPosition(#(self:GetText() or ""))
		end)
		box:SetScript("OnEscapePressed", function(self)
			self:SetText(tostring(setting.delay))
			self:ClearFocus()
		end)
		local unit = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		unit:SetPoint("LEFT", box, "RIGHT", 4, 0)
		unit:SetText("s")
		box.Refresh = function()
			if not box:HasFocus() then box:SetText(tostring(setting.delay)) end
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
