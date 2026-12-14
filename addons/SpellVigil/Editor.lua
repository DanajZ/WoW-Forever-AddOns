local _, ns = ...

---------------------------------------------------------------------------
-- Rule editor
---------------------------------------------------------------------------
-- A side panel next to the Spell Vigil window, built like Blizzard's
-- Cooldown Settings alert editor (CooldownViewerEditAlertBase.xml): dark dialog
-- border, 64px icon, huge title, labeled fields and a Save button at the
-- bottom. Edits go into a working copy; nothing changes until Save.

local W = 350
local PAD = 20
local FIELD_W = W - 2 * PAD - 6
local MAX_CONDITIONS = 6
local ROW_H = 30          -- condition row with just the dropdown
local NAMES_H = 26        -- extra height when the condition takes names
local LABEL_W = 116       -- label column of the dropdown rows below the conditions
local LEAD_CHOICES = { 30, 60, 120, 300, 600 }

local editor
local work      -- working copy of the rule
local editingID -- reminder id, or nil for a new rule
local condRows = {}

local function Label(parent, text, font)
	local fs = parent:CreateFontString(nil, "ARTWORK", font or "GameFontNormal")
	fs:SetJustifyH("LEFT")
	fs:SetText(text)
	return fs
end

local function InputBox(parent, width, onChange)
	local eb = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
	eb:SetSize(width, 20)
	eb:SetAutoFocus(false)
	eb:SetMaxLetters(300)
	eb:SetScript("OnTextChanged", function(self, userInput)
		if userInput then onChange(self:GetText() or "") end
	end)
	eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	-- InputBoxTemplate selects everything on focus; put the cursor at the end instead.
	eb:SetScript("OnEditFocusGained", function(self)
		self:HighlightText(0, 0)
		self:SetCursorPosition(#(self:GetText() or ""))
	end)
	return eb
end

local function Join(list) return table.concat(list or {}, ", ") end

local function SetError(text)
	editor.Error:SetText(text or "")
end

---------------------------------------------------------------------------
-- Condition rows
---------------------------------------------------------------------------
local Layout -- forward

local function ConditionMenu(row)
	return function(_, root)
		for _, def in ipairs(ns.CONDITIONS) do
			root:CreateRadio(def.text,
				function() return work and work.conditions[row.index] and work.conditions[row.index].type == def.key end,
				function()
					local c = work and work.conditions[row.index]
					if not c then return end
					c.type = def.key
					if not def.names then c.names = {} end
					Layout()
				end)
		end
	end
end

local function GetRow(i)
	local row = condRows[i]
	if row then return row end
	row = CreateFrame("Frame", nil, editor)
	row:SetSize(FIELD_W, ROW_H)
	row.index = i

	row.Dropdown = CreateFrame("DropdownButton", nil, row, "WowStyle1DropdownTemplate")
	row.Dropdown:SetPoint("TOPLEFT", 0, 0)
	row.Dropdown:SetWidth(FIELD_W - 28)
	row.Dropdown:SetupMenu(ConditionMenu(row))

	row.Remove = CreateFrame("Button", nil, row)
	row.Remove:SetSize(18, 18)
	row.Remove:SetPoint("LEFT", row.Dropdown, "RIGHT", 6, 0)
	row.Remove:SetNormalAtlas("common-icon-redx")
	row.Remove:SetHighlightAtlas("common-icon-redx", "ADD")
	row.Remove:SetScript("OnClick", function()
		table.remove(work.conditions, row.index)
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
		Layout()
	end)
	row.Remove:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, "Remove condition")
		GameTooltip:Show()
	end)
	row.Remove:SetScript("OnLeave", GameTooltip_Hide)

	row.Names = InputBox(row, FIELD_W - 34, function(text)
		local c = work.conditions[row.index]
		if c then c.names = ns.SplitNames(text) end
	end)
	row.Names:SetPoint("TOPLEFT", row.Dropdown, "BOTTOMLEFT", 26, -4)
	row.NamesLabel = Label(row, "", "GameFontHighlightSmall")
	row.NamesLabel:SetPoint("RIGHT", row.Names, "LEFT", -8, 0)

	condRows[i] = row
	return row
end

function Layout()
	local y = editor.condTop
	for i = 1, MAX_CONDITIONS do
		local row = condRows[i]
		local c = work.conditions[i]
		if c then
			row = GetRow(i)
			local def = ns.CONDITION_BY_KEY[c.type]
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", editor, "TOPLEFT", PAD, y)
			row.Dropdown:GenerateMenu()
			local takesNames = def and def.names
			row.Names:SetShown(takesNames and true or false)
			row.NamesLabel:SetShown(takesNames and true or false)
			if takesNames then
				row.NamesLabel:SetText(def.names == "item" and "Item" or def.names == "enchant" and "Enchant" or "Buff")
				if not row.Names:HasFocus() then row.Names:SetText(Join(c.names)) end
			end
			local h = ROW_H + (takesNames and NAMES_H or 0)
			row:SetHeight(h)
			row:Show()
			y = y - h - 8
		elseif row then
			row:Hide()
		end
	end
	if #work.conditions == 0 then
		editor.NoConditions:ClearAllPoints()
		editor.NoConditions:SetPoint("TOPLEFT", editor, "TOPLEFT", PAD + 4, y - 2)
		editor.NoConditions:Show()
		y = y - 22
	else
		editor.NoConditions:Hide()
	end
	editor.AddCondition:ClearAllPoints()
	editor.AddCondition:SetPoint("TOPLEFT", editor, "TOPLEFT", PAD, y - 6)
	editor.AddCondition:SetEnabled(#work.conditions < MAX_CONDITIONS)
	y = y - 44
	editor.ExpireLabel:ClearAllPoints()
	editor.ExpireLabel:SetPoint("TOPLEFT", editor, "TOPLEFT", PAD, y - 6)
	y = y - 40
	editor.Hint:ClearAllPoints()
	editor.Hint:SetPoint("TOPLEFT", editor, "TOPLEFT", PAD, y)
	y = y - editor.Hint:GetStringHeight() - 18
	editor.AlertTitle:ClearAllPoints()
	editor.AlertTitle:SetPoint("TOPLEFT", editor, "TOPLEFT", PAD, y)
	y = y - 34
	editor.SoundLabel:ClearAllPoints()
	editor.SoundLabel:SetPoint("TOPLEFT", editor, "TOPLEFT", PAD, y - 6)
	y = y - 38
	editor.VisualLabel:ClearAllPoints()
	editor.VisualLabel:SetPoint("TOPLEFT", editor, "TOPLEFT", PAD, y - 6)
	y = y - 38
	editor.TestAlert:ClearAllPoints()
	editor.TestAlert:SetPoint("TOPLEFT", editor, "TOPLEFT", PAD + LABEL_W, y)
	y = y - 40
	editor.Error:ClearAllPoints()
	editor.Error:SetPoint("TOPLEFT", editor, "TOPLEFT", PAD, y)
	editor:SetHeight(-y + 70)
end

---------------------------------------------------------------------------
-- Panel
---------------------------------------------------------------------------
local function Build(owner)
	editor = CreateFrame("Frame", "SpellVigilRuleEditor", owner)
	editor:SetWidth(W)
	editor:SetToplevel(true)
	editor:EnableMouse(true)
	editor:Hide()

	local bg = CreateFrame("Frame", nil, editor, "DialogBorderDarkTemplate")
	bg:SetAllPoints()
	local close = CreateFrame("Button", nil, editor, "UIPanelCloseButtonDefaultAnchors")
	close:SetScript("OnClick", function() editor:Hide() end)

	editor.Icon = editor:CreateTexture(nil, "BORDER")
	editor.Icon:SetSize(64, 64)
	editor.Icon:SetPoint("TOPLEFT", PAD, -PAD)
	editor.Title = Label(editor, "Edit Reminder", "GameFontHighlightHuge")
	editor.Title:SetPoint("TOPLEFT", editor.Icon, "TOPRIGHT", 10, -10)
	editor.Name = Label(editor, "", "GameFontNormalLarge")
	editor.Name:SetPoint("TOPLEFT", editor.Title, "BOTTOMLEFT", 0, -10)
	editor.Name:SetPoint("RIGHT", -25, 0)
	editor.Name:SetWordWrap(false)

	local y = -PAD - 64 - 18
	local function Field(text, key, tip)
		local l = Label(editor, text)
		l:SetPoint("TOPLEFT", PAD, y)
		local eb = InputBox(editor, FIELD_W, function(t)
			if key == "label" then
				work.label = ns.Trim(t)
				editor.Name:SetText(work.label)
			else
				work[key] = ns.SplitNames(t)
			end
		end)
		eb:SetPoint("TOPLEFT", PAD + 6, y - 18)
		if tip then
			eb:SetScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip_SetTitle(GameTooltip, text)
				GameTooltip_AddNormalLine(GameTooltip, tip)
				GameTooltip:Show()
			end)
			eb:SetScript("OnLeave", GameTooltip_Hide)
		end
		y = y - 48
		return eb
	end
	editor.LabelBox = Field("Name", "label")
	editor.SpellsBox = Field("Glow these spells", "spells",
		"Spells on your action bars that glow while they're ready. Separate names with commas.")
	editor.ItemsBox = Field("Glow these items", "items",
		"Items on your action bars that glow while you carry them and they're off cooldown.")

	local cb = CreateFrame("CheckButton", nil, editor, "UICheckButtonTemplate")
	cb:SetSize(24, 24)
	cb:SetPoint("TOPLEFT", PAD - 4, y + 4)
	local cbText = Label(cb, "While I carry one of these items, only the item glows (not the spells)", "GameFontHighlightSmall")
	cbText:SetPoint("LEFT", cb, "RIGHT", 2, 0)
	cbText:SetWidth(FIELD_W - 30)
	cb:SetScript("OnClick", function(self) work.itemFirst = self:GetChecked() and true or nil end)
	editor.ItemFirst = cb
	y = y - 34

	local whenLabel = Label(editor, "Glow when all of these are true", "GameFontNormalLarge")
	whenLabel:SetPoint("TOPLEFT", PAD, y)
	y = y - 32
	editor.condTop = y

	editor.NoConditions = Label(editor, "No conditions: glows whenever the spell is ready.", "GameFontDisableSmall")

	local add = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
	add:SetSize(140, 22)
	add:SetText("Add Condition")
	add:SetScript("OnClick", function()
		if #work.conditions >= MAX_CONDITIONS then return end
		work.conditions[#work.conditions + 1] = { type = "self", names = {} }
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		Layout()
		local row = condRows[#work.conditions]
		if row and row.Names:IsShown() then row.Names:SetFocus() end
	end)
	editor.AddCondition = add

	editor.Hint = Label(editor, "Names are matched without caring about case or rank. "
		.. "* is a wildcard: |cffffffffCreate Soulstone*|r matches every rank, "
		.. "|cffffffff*Healthstone|r matches Minor, Lesser, Greater... Healthstone.", "GameFontHighlightSmall")
	editor.Hint:SetWidth(FIELD_W)

	-- Dropdown rows: label on the left, dropdown in the rest of the width.
	local function DropdownRow(text, selectionText, tip)
		local l = Label(editor, text, "GameFontHighlight")
		local dd = CreateFrame("DropdownButton", nil, editor, "WowStyle1DropdownTemplate")
		dd:SetWidth(FIELD_W - LABEL_W)
		dd:SetPoint("LEFT", l, "LEFT", LABEL_W, 0)
		if dd.SetSelectionText then
			dd:SetSelectionText(function() return work and selectionText() or "" end)
		end
		if tip then
			dd:HookScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip_SetTitle(GameTooltip, text)
				GameTooltip_AddNormalLine(GameTooltip, tip)
				GameTooltip:Show()
			end)
			dd:HookScript("OnLeave", GameTooltip_Hide)
		end
		return l, dd
	end

	-- "About to expire" for this rule only; overrides the global setting.
	local function GlobalLeadText()
		return ns.db.expiring and (ns.LeadText(ns.db.expiringSeconds) .. " or less left") or "off"
	end
	local function LeadChoiceText(v)
		if v == nil then return "Use global setting (" .. GlobalLeadText() .. ")" end
		if v == 0 then return "Never for this reminder" end
		return ns.LeadText(v) .. " or less left"
	end
	editor.ExpireLabel, editor.ExpireDD = DropdownRow("About to expire",
		function() return LeadChoiceText(work.expiringSeconds) end,
		"Glow again when one of this reminder's buffs or weapon enchants has this little time left. "
		.. "Overrides the global setting in the Display tab, also while that is off.")
	editor.ExpireDD:SetupMenu(function(_, root)
		local choices = {}
		for i, v in ipairs(LEAD_CHOICES) do choices[i] = v end
		local cur = work and work.expiringSeconds
		if cur and cur > 0 and not tContains(choices, cur) then
			choices[#choices + 1] = cur
			table.sort(choices)
		end
		root:CreateRadio(LeadChoiceText(nil),
			function() return work and work.expiringSeconds == nil end,
			function() work.expiringSeconds = nil end)
		root:CreateRadio(LeadChoiceText(0),
			function() return work and work.expiringSeconds == 0 end,
			function() work.expiringSeconds = 0 end)
		for _, v in ipairs(choices) do
			root:CreateRadio(LeadChoiceText(v),
				function() return work and work.expiringSeconds == v end,
				function() work.expiringSeconds = v end)
		end
	end)

	-- Alerts, like Cooldown Settings: a sound and/or an on-screen visual.
	editor.AlertTitle = Label(editor, "Alert when it starts glowing", "GameFontNormalLarge")
	local test = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
	test:SetSize(90, 22)
	test:SetText("Test")
	test:SetScript("OnClick", function()
		if work.sound == nil and work.visual == nil then
			SetError("pick a sound or a visual to test.")
			return
		end
		SetError(nil)
		local label = (work.label ~= "" and work.label) or "Spell Vigil"
		ns.PlayAlert(label, editor.Icon:GetTexture(), work.sound, work.visual)
	end)
	test:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, "Test alert")
		GameTooltip_AddNormalLine(GameTooltip, "Plays the sound and shows the on-screen alert as picked here. "
			.. "Move and size the on-screen alert in HUD Edit Mode.")
		GameTooltip:Show()
	end)
	test:SetScript("OnLeave", GameTooltip_Hide)
	editor.TestAlert = test

	editor.SoundLabel, editor.SoundDD = DropdownRow("Sound",
		function() return work and ns.SoundText(work.sound) or "" end,
		"Plays once each time this reminder starts glowing. Same sounds as Cooldown Settings; "
		.. "click the speaker in the list to hear one.")
	editor.SoundDD:SetupMenu(function(_, root)
		ns.BuildSoundMenu(root,
			function(v) return work ~= nil and work.sound == v end,
			function(v) if work then work.sound = v end end,
			work and work.label)
	end)

	editor.VisualLabel, editor.VisualDD = DropdownRow("Visual",
		function() return work and ns.VisualText(work.visual) or "" end,
		"Shows the reminder's icon on screen with this border while it glows. "
		.. "Action bar border is the same border as on your action bars.")
	editor.VisualDD:SetupMenu(function(_, root)
		ns.BuildVisualMenu(root,
			function(v) return work ~= nil and work.visual == v end,
			function(v) if work then work.visual = v end end)
	end)

	editor.Error = Label(editor, "", "GameFontHighlightSmall")
	editor.Error:SetWidth(FIELD_W)
	editor.Error:SetTextColor(RED_FONT_COLOR.r, RED_FONT_COLOR.g, RED_FONT_COLOR.b)

	local save = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
	save:SetSize(164, 22)
	save:SetPoint("BOTTOM", 0, 20)
	save:SetScript("OnClick", function()
		local r, err = ns.SaveRule(editingID and ns.FindReminder(editingID), work)
		if not r then
			SetError(err)
			PlaySound(SOUNDKIT.IG_QUEST_LOG_ABANDON_QUEST or 846)
			return
		end
		ns.Msg(("saved %s."):format(r.label))
		editor:Hide()
	end)
	editor.Save = save

	editor:SetScript("OnHide", function(self)
		-- Closing the Spell Vigil window hides the editor with it. Close it for
		-- real, or it would come back with the window without a rule loaded.
		self:Hide()
		work, editingID = nil, nil
		for _, row in ipairs(condRows) do row.Names:ClearFocus() end
	end)
end

-- Opens the editor for reminder r, or for a new rule (r = nil, template = starting rule).
function ns.OpenRuleEditor(r, template)
	local owner = ns.GetSettingsFrame and ns.GetSettingsFrame()
	if not owner then return end
	if not editor then Build(owner) end
	if not owner:IsShown() then owner:Show() end

	editingID = r and r.id or nil
	work = ns.CopyRule(r and r.rule or template or ns.NewRule("self"))
	work.label = (r and r.label) or work.label or ""

	editor:ClearAllPoints()
	local tab = owner.TabButtons and owner.TabButtons[1]
	editor:SetPoint("TOPLEFT", owner, "TOPRIGHT", (tab and tab:GetWidth() or 40) + 7, 0)

	editor.Title:SetText(r and "Edit Reminder" or "New Reminder")
	editor.Name:SetText(work.label)
	editor.Icon:SetTexture(r and ns.ReminderIcon(r) or 134400)
	editor.LabelBox:SetText(work.label)
	editor.SpellsBox:SetText(Join(work.spells))
	editor.ItemsBox:SetText(Join(work.items))
	editor.ItemFirst:SetChecked(work.itemFirst and true or false)
	editor.ExpireDD:GenerateMenu()
	editor.SoundDD:GenerateMenu()
	editor.VisualDD:GenerateMenu()
	editor.Save:SetText(r and "Save Changes" or "Add Reminder")
	SetError(nil)
	Layout()
	editor:Show()
	if not r and work.label == "" then editor.LabelBox:SetFocus() end
end

function ns.CloseRuleEditor()
	if editor then editor:Hide() end
end

function ns.EditingReminderID()
	return editor and editor:IsShown() and editingID or nil
end
