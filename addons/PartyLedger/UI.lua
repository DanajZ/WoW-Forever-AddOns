local _, ns = ...

---------------------------------------------------------------------------
-- PartyLedger window (/pledger)
---------------------------------------------------------------------------
-- Left: everyone recorded, newest first, with a search box and a filter.
-- Right: the selected player's details, the flag (reason, who gets warned,
-- which message) and a private note.

local FRAME_W, FRAME_H = 800, 660
local LIST_W = 300
local ROW_H = 22
local LABEL_W = 92     -- left column of the flag fields
local FIELD_W = 330
local NOTE_W, NOTE_H = 436, 56  -- multi-line note box (its border sits 5 px outside)
local NOTE_MAX = 500
local MESSAGE_H = 30   -- two lines of the warning message box

local frame, list, detail
local selected                 -- guid shown on the right
local filter, search = "all", ""

local FILTERS = {
	{ value = "all", text = "Everyone" },
	{ value = "flagged", text = "Flagged players" },
	{ value = "group", text = "In my group now" },
}

local MODES = {
	{ value = "private", text = "Only me (a chat line only you see)" },
	{ value = "party", text = "My group (posted in party/raid chat)" },
}

local function SetAtlas(tex, atlas, fallback)
	if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) then
		tex:SetAtlas(atlas)
	else
		tex:SetTexture(fallback)
	end
end

local function FormatDate(t)
	return t and date("%Y-%m-%d", t) or "?"
end

local function Short(text, n)
	text = text or ""
	if #text <= n then return text end
	return text:sub(1, n - 3):gsub("[\192-\255][\128-\191]*$", "") .. "..."
end

---------------------------------------------------------------------------
-- List
---------------------------------------------------------------------------
local function Matches(guid, p)
	if filter == "flagged" and not p.flag then return false end
	if filter == "group" and not ns.present[guid] then return false end
	if search == "" then return true end
	local hay = { ns.DisplayName(p), p.note or "", p.flag and p.flag.reason or "" }
	for _, old in ipairs(p.oldNames or {}) do hay[#hay + 1] = old.name end
	for _, s in ipairs(hay) do
		if s:lower():find(search, 1, true) then return true end
	end
	return false
end

local function SortedPlayers()
	local out = {}
	for guid, p in pairs(ns.db.players) do
		if Matches(guid, p) then out[#out + 1] = { guid = guid } end
	end
	local players = ns.db.players
	table.sort(out, function(a, b)
		local la, lb = players[a.guid].last or 0, players[b.guid].last or 0
		if la ~= lb then return la > lb end
		return a.guid < b.guid
	end)
	return out
end

local RefreshDetail

local function Select(guid)
	selected = guid
	if list then
		list.ScrollBox:ForEachFrame(function(row)
			if row.Selected then row.Selected:SetShown(row.guid == selected) end
		end)
	end
	RefreshDetail()
end

local function SetupRow(row)
	row:SetHeight(ROW_H)
	row.Highlight = row:CreateTexture(nil, "HIGHLIGHT")
	row.Highlight:SetAllPoints()
	SetAtlas(row.Highlight, "auctionhouse-ui-row-highlight", "Interface\\QuestFrame\\UI-QuestTitleHighlight")
	row.Highlight:SetBlendMode("ADD")
	row.Selected = row:CreateTexture(nil, "ARTWORK")
	row.Selected:SetAllPoints()
	SetAtlas(row.Selected, "auctionhouse-ui-row-select", "Interface\\QuestFrame\\UI-QuestTitleHighlight")
	row.Selected:SetBlendMode("ADD")
	row.Skull = row:CreateTexture(nil, "OVERLAY")
	row.Skull:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_8")
	row.Skull:SetSize(14, 14)
	row.Skull:SetPoint("LEFT", 4, 0)
	row.Name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	row.Name:SetPoint("LEFT", 22, 0)
	row.Name:SetPoint("RIGHT", -86, 0)
	row.Name:SetJustifyH("LEFT")
	row.Name:SetWordWrap(false)
	row.Info = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	row.Info:SetPoint("RIGHT", -6, 0)
	row.Info:SetJustifyH("RIGHT")
	row:SetScript("OnClick", function(self) Select(self.guid) end)
	row.ready = true
end

local function InitRow(row, data)
	if not row.ready then SetupRow(row) end
	local p = ns.db.players[data.guid]
	row.guid = data.guid
	row.Selected:SetShown(data.guid == selected)
	if not p then
		row.Name:SetText("?")
		row.Skull:Hide()
		row.Info:SetText("")
		return
	end
	row.Name:SetText(ns.ClassColored(p))
	row.Skull:SetShown(p.flag ~= nil)
	if ns.present[data.guid] then
		row.Info:SetText(GREEN_FONT_COLOR:WrapTextInColorCode("in group"))
	elseif ns.IsPending(data.guid) then
		row.Info:SetText("not seen yet")
	else
		row.Info:SetText(FormatDate(p.last))
	end
end

local function RefreshList()
	if not (list and list.ScrollBox) then return end
	local items = SortedPlayers()
	list.ScrollBox:SetDataProvider(CreateDataProvider(items),
		ScrollBoxConstants and ScrollBoxConstants.RetainScrollPosition or nil)
	local total, flagged = 0, 0
	for _, p in pairs(ns.db.players) do
		total = total + 1
		if p.flag then flagged = flagged + 1 end
	end
	frame.Count:SetText(("%d recorded, %d flagged"):format(total, flagged))
	list.Empty:SetShown(#items == 0)
	if total == 0 then
		list.Empty:SetText("Nobody recorded yet.\n\nTick \"Record everyone I group with\" below, "
			.. "or target a player and type /pledger flag.")
	else
		list.Empty:SetText(BROWSE_NO_RESULTS or "No results found.")
	end
end

---------------------------------------------------------------------------
-- Detail
---------------------------------------------------------------------------
local function Label(parent, text, font)
	local t = parent:CreateFontString(nil, "ARTWORK", font or "GameFontNormal")
	t:SetText(text)
	t:SetJustifyH("LEFT")
	return t
end

local function SetBoxText(box, text)
	if box:HasFocus() then return end
	box:SetText(text or "")
	box:SetCursorPosition(0)
end

local function Current()
	return selected and ns.db.players[selected]
end

local function InfoText(guid, p)
	local lines = {}
	if ns.IsPending(guid) then
		lines[1] = ("Added by name on %s. Not seen yet."):format(FormatDate(p.first))
		lines[2] = "PartyLedger finds their character ID the first time they're in your group, invite you, "
			.. "or you mouse over or right-click them. Until then they're matched by name only, so check the spelling."
		lines[3] = GRAY_FONT_COLOR:WrapTextInColorCode("ID: not known yet")
		return table.concat(lines, "\n")
	end
	local who = {}
	if p.level then who[#who + 1] = "Level " .. p.level end
	if p.class then who[#who + 1] = ns.ClassName(p) end
	if p.race then table.insert(who, p.level and 2 or 1, ns.RaceName(p)) end -- "Level 41 Tauren Warrior"
	lines[#lines + 1] = #who > 0 and table.concat(who, " ") or "Level and class not seen yet"
	if (p.groups or 0) > 0 then
		lines[#lines + 1] = ("Grouped with you %s  ·  first %s  ·  last %s%s"):format(
			p.groups == 1 and "once" or (p.groups .. " times"), FormatDate(p.first), FormatDate(p.last),
			p.zone and (" in " .. p.zone) or "")
	else
		lines[#lines + 1] = "Added " .. FormatDate(p.first) .. " (not grouped with you while recording)"
	end
	if ns.present[guid] then lines[#lines + 1] = GREEN_FONT_COLOR:WrapTextInColorCode("In your group now") end
	local r = p.rolls or {}
	lines[#lines + 1] = ("Loot rolls seen: Need %d  ·  Greed %d  ·  Pass %d"):format(r.need or 0, r.greed or 0, r.pass or 0)
	if p.needItems and #p.needItems > 0 then
		local items = {}
		for i = 1, math.min(3, #p.needItems) do items[i] = p.needItems[i].link end
		lines[#lines + 1] = "Last Need rolls: " .. table.concat(items, ", ")
	end
	if p.oldNames and #p.oldNames > 0 then
		local names = {}
		for i, old in ipairs(p.oldNames) do names[i] = old.name end
		lines[#lines + 1] = ORANGE_FONT_COLOR:WrapTextInColorCode("Previously named: " .. table.concat(names, ", "))
	end
	lines[#lines + 1] = GRAY_FONT_COLOR:WrapTextInColorCode("ID: " .. guid)
	return table.concat(lines, "\n")
end

RefreshDetail = function()
	if not detail then return end
	local p = Current()
	detail.Content:SetShown(p ~= nil)
	detail.Hint:SetShown(p == nil)
	if not p then return end
	local d = detail
	local f = p.flag
	d.Name:SetText(ns.ClassColored(p, ns.DisplayName(p)))
	d.Info:SetText(InfoText(selected, p))

	-- Flag section
	d.FlagCheck:SetChecked(f ~= nil)
	d.FlagFields:SetShown(f ~= nil)
	if f then
		d.FlagHint:SetText(("Flagged since %s. Say why, who sees the warning, and what it says."):format(FormatDate(f.since)))
		SetBoxText(d.Reason, f.reason)
		SetBoxText(d.Message, ns.TemplateText(p))
		d.Mode:GenerateMenu()
		d.Template:GenerateMenu()
		d.Preview:SetText(NORMAL_FONT_COLOR:WrapTextInColorCode("Preview: ") .. ns.MessageFor(p))
		d.Send:SetEnabled(ns.GroupChannel() ~= nil)
		if not ns.db.alerts then
			d.ModeHint:SetText(RED_FONT_COLOR:WrapTextInColorCode("Warnings are off: tick \"Warn me about flagged players\" below."))
		elseif f.mode == "party" then
			d.ModeHint:SetText(("Posted in group chat when they're in your group (%s). Invites only warn you."):format(
				ns.db.partyCooldown > 0 and ("at most every " .. math.floor(ns.db.partyCooldown / 60) .. " min")
				or "every time"))
		else
			d.ModeHint:SetText("Shown in your chat when they're in your group or invite you.")
		end
	else
		d.FlagHint:SetText("Tick to mark them as someone you don't want to group with. PartyLedger then warns you "
			.. "(or your group) when they join your group, you join theirs, or they invite you.")
	end

	-- Note section sits right under whatever the flag section shows.
	d.NoteDivider:ClearAllPoints()
	d.NoteDivider:SetPoint("TOPLEFT", f and d.Test or d.FlagHint, "BOTTOMLEFT", 0, -12)
	d.NoteDivider:SetPoint("RIGHT", d.Content, "RIGHT")
	d.NoteHint:SetText("Only you can see this. It's saved as you type"
		.. (ns.db.tooltip and " and shows on their tooltip." or "."))
	SetBoxText(d.Note, p.note)
end

local function TemplateMenu(_, root)
	local db = ns.db
	for i, t in ipairs(db.templates) do
		root:CreateRadio(Short(t, 60),
			function() local p = Current() return p and p.flag and p.flag.template == i end,
			function()
				local p = Current()
				if p and p.flag then
					p.flag.template = i
					RefreshDetail()
				end
			end)
	end
	root:CreateRadio("Custom message (type it below)",
		function() local p = Current() return p and p.flag and p.flag.template == 0 end,
		function()
			local p = Current()
			if p and p.flag then
				if not p.flag.custom:find("%S") then p.flag.custom = ns.TemplateText(p) end
				p.flag.template = 0
				RefreshDetail()
			end
		end)
end

local function ModeMenu(_, root)
	for _, m in ipairs(MODES) do
		root:CreateRadio(m.text,
			function() local p = Current() return p and p.flag and p.flag.mode == m.value end,
			function()
				local p = Current()
				if p and p.flag then
					p.flag.mode = m.value
					RefreshDetail()
				end
			end)
	end
end

-- A thin line between sections, as in Blizzard's settings panels.
local function Divider(parent)
	local line = parent:CreateTexture(nil, "ARTWORK")
	line:SetHeight(2)
	SetAtlas(line, "Options_HorizontalDivider", nil)
	return line
end

local function BuildDetail()
	detail = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
	detail:SetPoint("TOPLEFT", frame.Inset, "TOPRIGHT", 4, 0)
	detail:SetPoint("BOTTOMRIGHT", -6, 26)

	detail.Hint = detail:CreateFontString(nil, "ARTWORK", "GameFontDisable")
	detail.Hint:SetPoint("CENTER")
	detail.Hint:SetText("Select a player on the left.")

	local c = CreateFrame("Frame", nil, detail)
	c:SetPoint("TOPLEFT", 14, -12)
	c:SetPoint("BOTTOMRIGHT", -14, 10)
	detail.Content = c

	-- Header: name, details, forget -------------------------------------
	detail.Forget = CreateFrame("Button", nil, c, "UIPanelButtonTemplate")
	detail.Forget:SetSize(110, 22)
	detail.Forget:SetPoint("TOPRIGHT")
	detail.Forget:SetText("Forget player")
	detail.Forget:SetScript("OnClick", function()
		local p = Current()
		if p then StaticPopup_Show("PARTYLEDGER_FORGET", ns.DisplayName(p), nil, selected) end
	end)
	detail.Forget:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, "Forget player")
		GameTooltip_AddNormalLine(GameTooltip, "Deletes everything PartyLedger knows about them: history, flag and note.", true)
		GameTooltip:Show()
	end)
	detail.Forget:SetScript("OnLeave", GameTooltip_Hide)

	detail.Name = Label(c, "", "GameFontNormalLarge")
	detail.Name:SetPoint("TOPLEFT", 0, -2)
	detail.Name:SetPoint("RIGHT", detail.Forget, "LEFT", -8, 0)
	detail.Name:SetWordWrap(false)

	detail.Info = Label(c, "", "GameFontHighlightSmall")
	detail.Info:SetPoint("TOPLEFT", detail.Name, "BOTTOMLEFT", 0, -8)
	detail.Info:SetPoint("RIGHT")
	detail.Info:SetSpacing(3)

	-- Flag section --------------------------------------------------------
	local flagDivider = Divider(c)
	flagDivider:SetPoint("TOPLEFT", detail.Info, "BOTTOMLEFT", 0, -10)
	flagDivider:SetPoint("RIGHT")

	local check = CreateFrame("CheckButton", nil, c, "UICheckButtonTemplate")
	check:SetSize(26, 26)
	check:SetPoint("TOPLEFT", flagDivider, "BOTTOMLEFT", -4, -6)
	local checkText = Label(check, "Flag this player", "GameFontNormal")
	checkText:SetPoint("LEFT", check, "RIGHT", 2, 0)
	check:SetScript("OnClick", function(self)
		if selected then ns.SetFlag(selected, self:GetChecked() and true or false) end
		RefreshDetail()
	end)
	detail.FlagCheck = check

	detail.FlagHint = Label(c, "", "GameFontHighlightSmall")
	detail.FlagHint:SetPoint("TOPLEFT", check, "BOTTOMLEFT", 4, 0)
	detail.FlagHint:SetPoint("RIGHT")

	local ff = CreateFrame("Frame", nil, c)
	ff:SetPoint("TOPLEFT", detail.FlagHint, "BOTTOMLEFT", 0, -10)
	ff:SetPoint("RIGHT")
	ff:SetHeight(1) -- the rows hang below it; the note section anchors to the Test button
	detail.FlagFields = ff

	local function Row(text, y)
		local l = Label(ff, text, "GameFontHighlight")
		l:SetPoint("TOPLEFT", 0, y - 4)
		return l
	end

	Row("Reason", 0)
	detail.Reason = CreateFrame("EditBox", nil, ff, "InputBoxInstructionsTemplate")
	detail.Reason:SetSize(FIELD_W, 20)
	detail.Reason:SetPoint("TOPLEFT", LABEL_W + 6, 0)
	detail.Reason:SetAutoFocus(false)
	detail.Reason:SetMaxLetters(80)
	detail.Reason.Instructions:SetText("e.g. rolled Need on everything")
	detail.Reason:HookScript("OnTextChanged", function(self, userInput)
		if not userInput then return end
		local p = Current()
		if p and p.flag then p.flag.reason = self:GetText() or "" end
		RefreshDetail()
	end)
	detail.Reason:SetScript("OnEnterPressed", detail.Reason.ClearFocus)
	detail.Reason:SetScript("OnEscapePressed", detail.Reason.ClearFocus)

	Row("Who sees it", -32)
	detail.Mode = CreateFrame("DropdownButton", nil, ff, "WowStyle1DropdownTemplate")
	detail.Mode:SetPoint("TOPLEFT", LABEL_W, -28)
	detail.Mode:SetWidth(FIELD_W + 6)
	detail.Mode:SetupMenu(ModeMenu)
	detail.ModeHint = Label(ff, "", "GameFontDisableSmall")
	detail.ModeHint:SetPoint("TOPLEFT", detail.Mode, "BOTTOMLEFT", 2, -3)
	detail.ModeHint:SetWidth(FIELD_W)

	-- From here on each row hangs off the one above, so a one- or two-line
	-- hint doesn't leave a gap.
	detail.Template = CreateFrame("DropdownButton", nil, ff, "WowStyle1DropdownTemplate")
	detail.Template:SetPoint("TOPLEFT", detail.ModeHint, "BOTTOMLEFT", -2, -10)
	detail.Template:SetWidth(FIELD_W + 6)
	detail.Template:SetupMenu(TemplateMenu)
	local msgLabel = Label(ff, "Message", "GameFontHighlight")
	msgLabel:SetWidth(LABEL_W)
	msgLabel:SetPoint("TOPRIGHT", detail.Template, "TOPLEFT", 0, -4)

	-- Two-line box so the whole message shows. Typing here turns it into a
	-- custom message, starting from the template. Enter finishes (chat
	-- messages are one line).
	local msg = CreateFrame("ScrollFrame", nil, ff, "InputScrollFrameTemplate")
	msg:SetPoint("TOPLEFT", detail.Template, "BOTTOMLEFT", 8, -10)
	msg:SetSize(FIELD_W - 6, MESSAGE_H)
	msg.EditBox:SetWidth(FIELD_W - 24)
	msg.EditBox:SetMaxLetters(240)
	msg.CharCount:Hide()
	msg.EditBox:SetScript("OnEnterPressed", msg.EditBox.ClearFocus)
	msg.EditBox:HookScript("OnTextChanged", function(self, userInput)
		if not userInput then return end
		local p = Current()
		if not (p and p.flag) then return end
		p.flag.custom = (self:GetText() or ""):gsub("[\r\n]+", " ")
		p.flag.template = 0
		RefreshDetail()
	end)
	detail.Message = msg.EditBox
	local ph = Label(ff, "Edit to customise. {name} {reason} {needs} {class} {level} are filled in.", "GameFontDisableSmall")
	ph:SetPoint("TOPLEFT", msg, "BOTTOMLEFT", -6, -7)

	detail.Preview = Label(ff, "", "GameFontHighlightSmall")
	detail.Preview:SetPoint("TOPLEFT", ph, "BOTTOMLEFT", -(LABEL_W + 2), -8)
	detail.Preview:SetPoint("RIGHT")

	detail.Test = CreateFrame("Button", nil, ff, "UIPanelButtonTemplate")
	detail.Test:SetSize(130, 22)
	detail.Test:SetPoint("TOPLEFT", detail.Preview, "BOTTOMLEFT", 0, -10)
	detail.Test:SetText("Test (only me)")
	detail.Test:SetScript("OnClick", function()
		local p = Current()
		if p and p.flag then ns.PrivateAlert(p, "(test)") end
	end)
	detail.Test:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, "Test (only me)")
		GameTooltip_AddNormalLine(GameTooltip, "Prints the warning in your chat so you can check it. Nobody else sees it.", true)
		GameTooltip:Show()
	end)
	detail.Test:SetScript("OnLeave", GameTooltip_Hide)

	detail.Send = CreateFrame("Button", nil, ff, "UIPanelButtonTemplate")
	detail.Send:SetSize(130, 22)
	detail.Send:SetPoint("LEFT", detail.Test, "RIGHT", 8, 0)
	detail.Send:SetText("Send to group")
	detail.Send:SetMotionScriptsWhileDisabled(true)
	detail.Send:SetScript("OnClick", function()
		local p = Current()
		if p and p.flag then ns.SendToGroup(p, true) end
	end)
	detail.Send:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, "Send to group")
		GameTooltip_AddNormalLine(GameTooltip, "Posts this warning to your party or raid chat now.", true)
		if not self:IsEnabled() then GameTooltip_AddErrorLine(GameTooltip, "You're not in a group.") end
		GameTooltip:Show()
	end)
	detail.Send:SetScript("OnLeave", GameTooltip_Hide)

	-- Note section (anchored in RefreshDetail) --------------------------
	detail.NoteDivider = Divider(c)

	local noteHeader = Label(c, "Private note", "GameFontNormal")
	noteHeader:SetPoint("TOPLEFT", detail.NoteDivider, "BOTTOMLEFT", 0, -8)
	detail.NoteHint = Label(c, "", "GameFontHighlightSmall")
	detail.NoteHint:SetPoint("TOPLEFT", noteHeader, "BOTTOMLEFT", 0, -3)
	detail.NoteHint:SetPoint("RIGHT")

	-- Blizzard's multi-line input (as the Communities message of the day).
	-- Its OnLoad ran before we sized it, so size the edit box ourselves.
	local note = CreateFrame("ScrollFrame", nil, c, "InputScrollFrameTemplate")
	note:SetPoint("TOPLEFT", detail.NoteHint, "BOTTOMLEFT", 6, -10)
	note:SetSize(NOTE_W, NOTE_H)
	note.EditBox:SetWidth(NOTE_W - 18)
	note.EditBox:SetMaxLetters(NOTE_MAX)
	note.EditBox.Instructions:SetWidth(NOTE_W - 18)
	if InputScrollFrame_SetInstructions then
		InputScrollFrame_SetInstructions(note, "Click here and type anything you want to remember about this player.")
	end
	note.EditBox:HookScript("OnTextChanged", function(self, userInput)
		if not userInput then return end
		local p = Current()
		if p then
			local text = self:GetText() or ""
			p.note = text:find("%S") and text or nil
		end
	end)
	detail.NoteFrame = note
	detail.Note = note.EditBox
end

local function PopupEditBox(dialog)
	return (dialog.GetEditBox and dialog:GetEditBox()) or dialog.editBox
end

local function AddFromText(text)
	local key, existed = ns.AddByName(text)
	if not key then return end
	if existed then ns.Msg((text or "") .. " is already in your list.") end
	ns.ShowPlayer(key)
end

StaticPopupDialogs.PARTYLEDGER_ADD = {
	text = "Add a player by name\n\nType their first name and surname. "
		.. "You can flag them and add a note once they're in the list.",
	button1 = ADD or "Add",
	button2 = CANCEL,
	hasEditBox = 1,
	maxLetters = 48,
	OnShow = function(dialog)
		local box = PopupEditBox(dialog)
		if box then box:SetText(""); box:SetFocus() end
	end,
	OnAccept = function(dialog)
		local box = PopupEditBox(dialog)
		if box then AddFromText(box:GetText()) end
	end,
	EditBoxOnEnterPressed = function(editBox)
		AddFromText(editBox:GetText())
		editBox:GetParent():Hide()
	end,
	EditBoxOnEscapePressed = function(editBox) editBox:GetParent():Hide() end,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
}

function ns.ShowAddDialog()
	StaticPopup_Show("PARTYLEDGER_ADD")
end

-- A name-only record found its GUID: keep it selected under the new key.
function ns.OnRelinked(oldKey, newKey)
	if selected == oldKey then selected = newKey end
	ns.RefreshUI()
end

StaticPopupDialogs.PARTYLEDGER_FORGET = {
	text = "Forget %s? Their history, flag and note are deleted.",
	button1 = YES,
	button2 = NO,
	OnAccept = function(self, guid)
		if selected == guid then selected = nil end
		ns.Forget(guid)
	end,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
}

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function FooterCheck(text, key, x)
	local cb = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
	cb:SetSize(24, 24)
	cb:SetPoint("BOTTOMLEFT", x, 1)
	local t = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	t:SetPoint("LEFT", cb, "RIGHT", 0, 1)
	t:SetText(text)
	cb:SetScript("OnClick", function(self)
		ns.db[key] = self:GetChecked() and true or false
		ns.QueueScan(0.2)
		if ns.RefreshOptions then ns.RefreshOptions() end
		RefreshDetail()
	end)
	return cb
end

local function BuildWindow()
	frame = CreateFrame("Frame", "PartyLedgerFrame", UIParent, "ButtonFrameTemplate")
	frame:SetSize(FRAME_W, FRAME_H)
	frame:SetPoint("CENTER")
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:Hide()
	tinsert(UISpecialFrames, "PartyLedgerFrame")
	if frame.SetTitle then frame:SetTitle("PartyLedger") end
	if frame.SetPortraitToAsset then frame:SetPortraitToAsset(ns.ICON) end

	-- The template's inset becomes the list; the detail inset sits to its right.
	frame.Inset:ClearAllPoints()
	frame.Inset:SetPoint("TOPLEFT", 4, -60)
	frame.Inset:SetPoint("BOTTOMLEFT", 4, 26)
	frame.Inset:SetWidth(LIST_W)

	local searchBox = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
	searchBox:SetSize(200, 30)
	searchBox:SetPoint("TOPLEFT", 72, -30)
	if searchBox.Instructions then searchBox.Instructions:SetText("Search names, notes, reasons") end
	searchBox:HookScript("OnTextChanged", function(self)
		search = (self:GetText() or ""):lower()
		RefreshList()
	end)
	frame.SearchBox = searchBox

	local filterDD = CreateFrame("DropdownButton", nil, frame, "WowStyle1DropdownTemplate")
	filterDD:SetPoint("LEFT", searchBox, "RIGHT", 10, 0)
	filterDD:SetWidth(170)
	filterDD:SetupMenu(function(_, root)
		for _, f in ipairs(FILTERS) do
			root:CreateRadio(f.text, function() return filter == f.value end, function()
				filter = f.value
				RefreshList()
			end)
		end
	end)
	frame.Filter = filterDD

	local gear = CreateFrame("DropdownButton", nil, frame, "UIPanelIconDropdownButtonTemplate")
	gear:SetPoint("TOPRIGHT", -10, -30)

	local add = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	add:SetSize(110, 22)
	add:SetPoint("RIGHT", gear, "LEFT", -6, 0)
	add:SetText("Add player")
	add:SetScript("OnClick", function() ns.ShowAddDialog() end)
	add:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip_SetTitle(GameTooltip, "Add player")
		GameTooltip_AddNormalLine(GameTooltip, "Add someone by name, e.g. a player you want to flag before you meet them again.", true)
		GameTooltip_AddInstructionLine(GameTooltip, "To add someone you can see, target them and use Flag my target in the gear menu.", true)
		GameTooltip:Show()
	end)
	add:SetScript("OnLeave", GameTooltip_Hide)

	gear:SetupMenu(function(_, root)
		root:CreateButton("Add player by name", function() ns.ShowAddDialog() end)
		root:CreateButton("Flag my target", function() SlashCmdList.PARTYLEDGER("flag") end)
		root:CreateDivider()
		root:CreateCheckbox("Show flags and notes on player tooltips",
			function() return ns.db.tooltip end,
			function() ns.db.tooltip = not ns.db.tooltip; if ns.RefreshOptions then ns.RefreshOptions() end end)
		root:CreateCheckbox("Add PartyLedger to player right-click menus",
			function() return ns.db.menu end,
			function() ns.db.menu = not ns.db.menu; if ns.RefreshOptions then ns.RefreshOptions() end end)
		root:CreateCheckbox("Show minimap button",
			function() return ns.db.minimapButton end,
			function() SlashCmdList.PARTYLEDGER("minimap") end)
		local chat = root:CreateButton("Group chat warnings")
		chat:CreateRadio("Send automatically", function() return ns.db.partySend ~= "chatbox" end,
			function() ns.db.partySend = "auto"; if ns.RefreshOptions then ns.RefreshOptions() end end)
		chat:CreateRadio("Put in my chat box (I press Enter)", function() return ns.db.partySend == "chatbox" end,
			function() ns.db.partySend = "chatbox"; if ns.RefreshOptions then ns.RefreshOptions() end end)
		root:CreateDivider()
		root:CreateButton("Settings and message templates", function() if ns.OpenOptions then ns.OpenOptions() end end)
	end)

	-- List
	list = frame.Inset
	list.ScrollBox = CreateFrame("Frame", nil, list, "WowScrollBoxList")
	list.ScrollBox:SetPoint("TOPLEFT", 4, -4)
	list.ScrollBox:SetPoint("BOTTOMRIGHT", -22, 4)
	list.ScrollBar = CreateFrame("EventFrame", nil, list, "MinimalScrollBar")
	list.ScrollBar:SetPoint("TOPLEFT", list.ScrollBox, "TOPRIGHT", 6, 0)
	list.ScrollBar:SetPoint("BOTTOMLEFT", list.ScrollBox, "BOTTOMRIGHT", 6, 4)
	local view = CreateScrollBoxListLinearView()
	view:SetElementExtent(ROW_H)
	view:SetElementInitializer("Button", function(row, data)
		ns.SafeCall("row", InitRow, row, data)
	end)
	ScrollUtil.InitScrollBoxListWithScrollBar(list.ScrollBox, list.ScrollBar, view)
	list.Empty = list:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	list.Empty:SetPoint("TOPLEFT", 20, -60)
	list.Empty:SetPoint("TOPRIGHT", -20, -60)

	BuildDetail()

	-- Footer: the two main switches, so they're hard to miss.
	frame.HistoryCheck = FooterCheck("Record everyone I group with", "history", 8)
	frame.AlertsCheck = FooterCheck("Warn me about flagged players", "alerts", 230)
	frame.Count = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	frame.Count:SetPoint("BOTTOMRIGHT", -12, 8)

	frame:SetScript("OnShow", function()
		ns.SafeCall("ui", ns.RefreshUI)
	end)
	frame:SetScript("OnHide", function()
		for _, box in ipairs({ detail.Reason, detail.Message, detail.Note, frame.SearchBox }) do
			if box:HasFocus() then box:ClearFocus() end
		end
	end)
end

function ns.RefreshUI()
	if not (frame and frame:IsShown()) then return end
	frame.HistoryCheck:SetChecked(ns.db.history)
	frame.AlertsCheck:SetChecked(ns.db.alerts)
	frame.Filter:GenerateMenu()
	RefreshList()
	if selected and not ns.db.players[selected] then selected = nil end
	RefreshDetail()
end

function ns.ToggleWindow()
	if not frame then BuildWindow() end
	frame:SetShown(not frame:IsShown())
end

-- Opens the window on one player, clearing the search and filter so they're listed.
function ns.ShowPlayer(guid)
	if not frame then BuildWindow() end
	selected = guid
	filter = "all"
	search = ""
	frame.SearchBox:SetText("")
	frame:Show()
	ns.RefreshUI()
	if list.ScrollBox.ScrollToElementDataByPredicate then
		list.ScrollBox:ScrollToElementDataByPredicate(function(data) return data.guid == guid end)
	end
end
