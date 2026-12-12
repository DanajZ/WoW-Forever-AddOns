local _, ns = ...

---------------------------------------------------------------------------
-- Spell Vigil window
---------------------------------------------------------------------------
-- Modeled on Blizzard's Cooldown Settings (Blizzard_CooldownViewer/
-- CooldownViewerSettings.xml): a ButtonFrameTemplate with the class portrait,
-- large side tabs, a search box with a gear menu, and collapsible
-- ListHeaderThreeSlice sections holding 38px icons (7 per row, 8px apart).
-- Reminders are sorted into sections by their conditions. Drag an icon (or
-- click it, then click a section) into "Not reminded" and back to turn it off
-- and on; right-click to edit its rule. Icons needed right now show the glow.

local FRAME_W, FRAME_H = 399, 609
local SECTION_W = 344
local ICON = 38
local ICON_GAP = 8
local STRIDE = 7
local SECTION_GAP = 18
local HEADER_H = 22

local SECTIONS = {
	{ key = "self", title = "Your own buffs",
		tip = "Rules that check a buff on you, like Demon Armor." },
	{ key = "group", title = "Group buffs",
		tip = "Rules that check buffs on your group, like Soulstone or Arcane Intellect." },
	{ key = "items", title = "Items",
		tip = "Rules that check what's in your bags, like Create Healthstone." },
	{ key = "other", title = "Other rules",
		tip = "Rules with other conditions (combat, group, pet) or none at all.", hideEmpty = true },
	{ key = "disabled", title = "Not reminded",
		tip = "These never glow. Drag one into another section to turn it back on." },
}

local frame           -- the window
local sectionFrames = {}
local itemPool = {}   -- icon buttons, reused
local usedItems = 0
local filterText = ""
local pages = {}

local function NaturalSection(r) return ns.RuleGroup(r.rule) end

local function SectionOf(r)
	if not ns.IsReminderEnabled(r) then return "disabled" end
	return NaturalSection(r)
end

-- Like Cooldown Settings, only some moves are allowed: into "Not reminded",
-- or out of it back into the reminder's own section.
local function CanMoveTo(r, key)
	local current = SectionOf(r)
	if key == current then return false end
	if key == "disabled" then return true end
	return current == "disabled" and key == NaturalSection(r)
end

---------------------------------------------------------------------------
-- Adding reminders
---------------------------------------------------------------------------
-- A spell picked up from the spellbook or an action bar.
local function SpellOnCursor()
	if not GetCursorInfo then return nil end
	local what, a, _, d = GetCursorInfo()
	if what ~= "spell" then return nil end
	local id = (type(d) == "number" and d) or (type(a) == "number" and a) or nil
	return id and ns.SpellName(id)
end

-- New rule in the editor, shaped for the section it was started from.
local function StartNewRule(sectionKey, spellName)
	local group = (sectionKey == "disabled" or not sectionKey) and "self" or sectionKey
	ns.OpenRuleEditor(nil, ns.NewRule(group, spellName))
end

local function TryDropSpell(sectionKey)
	local name = SpellOnCursor()
	if not name then return false end
	ClearCursor()
	PlaySound(SOUNDKIT.UI_CURSOR_DROP_OBJECT)
	StartNewRule(sectionKey, name)
	return true
end

---------------------------------------------------------------------------
-- Dragging an icon to another section
---------------------------------------------------------------------------
local drag = { reminder = nil, eatNextUp = nil }
local dragIcon

local function SectionUnderCursor()
	for _, s in ipairs(sectionFrames) do
		if s:IsVisible() and s:IsMouseOver() then return s end
	end
end

local function StopDrag()
	drag.reminder, drag.eatNextUp = nil, nil
	if dragIcon then dragIcon:Hide() end
	for _, s in ipairs(sectionFrames) do s.DropHighlight:Hide() end
	frame:UnregisterEvent("GLOBAL_MOUSE_UP")
	frame:SetScript("OnUpdate", nil)
	ns.RefreshList()
end

local function MoveTo(r, key)
	if not CanMoveTo(r, key) then return false end
	ns.SetReminderEnabled(r, key ~= "disabled")
	return true
end

local function OnDragUpdate()
	local topLevel = UIParent
	local scale = topLevel:GetEffectiveScale()
	local x, y = GetCursorPosition()
	dragIcon:ClearAllPoints()
	dragIcon:SetPoint("TOPLEFT", topLevel, "BOTTOMLEFT", x / scale, y / scale)
	local target = SectionUnderCursor()
	local legal = target and (target.def.key == SectionOf(drag.reminder) or CanMoveTo(drag.reminder, target.def.key))
	for _, s in ipairs(sectionFrames) do
		s.DropHighlight:SetShown(s == target and legal and s.def.key ~= SectionOf(drag.reminder))
	end
	if legal then
		dragIcon.Icon:SetVertexColor(1, 1, 1)
	else
		dragIcon.Icon:SetVertexColor(ERROR_COLOR:GetRGB())
	end
end

local function StartDrag(item, eatNextUp)
	if drag.reminder then return end
	if not dragIcon then
		dragIcon = CreateFrame("Frame", nil, UIParent)
		dragIcon:SetFrameStrata("TOOLTIP")
		dragIcon:SetSize(ICON, ICON)
		dragIcon.Icon = dragIcon:CreateTexture(nil, "OVERLAY", nil, 6)
		dragIcon.Icon:SetAllPoints()
	end
	drag.reminder, drag.eatNextUp = item.reminder, eatNextUp
	dragIcon.Icon:SetTexture(item.Icon:GetTexture())
	dragIcon:Show()
	item.Icon:SetDesaturated(true)
	PlaySound(SOUNDKIT.UI_CURSOR_PICKUP_OBJECT)
	frame:RegisterEvent("GLOBAL_MOUSE_UP")
	frame:SetScript("OnUpdate", OnDragUpdate)
	OnDragUpdate()
end

local function OnGlobalMouseUp(button)
	if drag.eatNextUp == button then
		drag.eatNextUp = nil
		return
	end
	local r = drag.reminder
	if button == "LeftButton" and r then
		local target = SectionUnderCursor()
		if target and target.def.key ~= SectionOf(r) and not MoveTo(r, target.def.key) then
			PlaySound(SOUNDKIT.COOLDOWN_LAYOUT_MANAGER_PLACEMENT_ERROR or SOUNDKIT.UI_CURSOR_DROP_OBJECT)
		else
			PlaySound(SOUNDKIT.UI_CURSOR_DROP_OBJECT)
		end
	else
		PlaySound(SOUNDKIT.UI_CURSOR_DROP_OBJECT)
	end
	StopDrag()
end

---------------------------------------------------------------------------
-- Icons
---------------------------------------------------------------------------
local function GrayLine(text)
	GameTooltip:AddLine(text, GRAY_FONT_COLOR.r, GRAY_FONT_COLOR.g, GRAY_FONT_COLOR.b, true)
end

local function ShowItemTooltip(item)
	local r = item.reminder
	GameTooltip:SetOwner(item, "ANCHOR_RIGHT")
	if not r then
		GameTooltip_SetTitle(GameTooltip, "Empty")
		GameTooltip_AddNormalLine(GameTooltip, "Drop a spell from your spellbook here to make a new reminder.")
		GameTooltip:Show()
		return
	end
	local rule, s = r.rule, ns.state[r.id] or {}
	GameTooltip_SetTitle(GameTooltip, r.label)
	GameTooltip_AddNormalLine(GameTooltip, "Glows when:")
	if #rule.conditions == 0 then
		GameTooltip:AddLine("  the spell is ready (no conditions)", 1, 1, 1, true)
	end
	for _, c in ipairs(rule.conditions) do
		GameTooltip:AddLine("  " .. ns.ConditionText(c), 1, 1, 1, true)
	end
	GameTooltip_AddNormalLine(GameTooltip, "Glowing:")
	if #rule.spells > 0 then GameTooltip:AddLine("  Spells: " .. table.concat(rule.spells, ", "), 1, 1, 1, true) end
	if #(rule.items or {}) > 0 then
		GameTooltip:AddLine("  Items: " .. table.concat(rule.items, ", ")
			.. (rule.itemFirst and " (first; spells wait while you carry one)" or ""), 1, 1, 1, true)
	end
	if rule.expiringSeconds then
		GameTooltip:AddLine("  About to expire: " .. (rule.expiringSeconds == 0 and "never for this reminder"
			or (ns.LeadText(rule.expiringSeconds) .. " or less left")), 1, 1, 1, true)
	end
	if rule.sound or rule.visual then
		GameTooltip_AddNormalLine(GameTooltip, "Alert when it starts glowing:")
		if rule.sound then GameTooltip:AddLine("  Sound: " .. ns.SoundText(rule.sound), 1, 1, 1, true) end
		if rule.visual then GameTooltip:AddLine("  On screen: " .. ns.VisualText(rule.visual), 1, 1, 1, true) end
	end
	if not item.onBar then
		GameTooltip:AddLine("Not on your action bars, so there's nothing to glow.", RED_FONT_COLOR.r, RED_FONT_COLOR.g, RED_FONT_COLOR.b, true)
	end
	if ns.IsReminderEnabled(r) and s.reason then
		local c = s.need and GREEN_FONT_COLOR or GRAY_FONT_COLOR
		GameTooltip:AddLine("Right now: " .. s.reason, c.r, c.g, c.b, true)
	end
	GameTooltip:AddLine(" ")
	GrayLine("Right-click to edit the rule. Drag to Not reminded to turn it off.")
	GameTooltip:Show()
end

-- Deleting is final (examples don't come back), so it asks first.
StaticPopupDialogs["SPELLVIGIL_DELETE"] = {
	text = "Delete the reminder \"%s\"? This can't be undone.",
	button1 = DELETE or "Delete",
	button2 = CANCEL or "Cancel",
	OnAccept = function(_, id)
		if ns.EditingReminderID() == id then ns.CloseRuleEditor() end
		ns.DeleteReminder(id)
	end,
	showAlert = true,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	preferredIndex = 3,
}

local function ShowContextMenu(item)
	local r = item.reminder
	if not (r and MenuUtil and MenuUtil.CreateContextMenu) then return end
	MenuUtil.CreateContextMenu(item, function(_, root)
		root:CreateTitle(r.label)
		root:CreateButton("Edit rule...", function() ns.OpenRuleEditor(r) end)
		root:CreateButton("Duplicate", function()
			local copy = ns.CopyRule(r.rule)
			copy.label = r.label .. " (copy)"
			ns.OpenRuleEditor(nil, copy)
		end)
		if ns.IsReminderEnabled(r) then
			root:CreateButton("Stop reminding", function() ns.SetReminderEnabled(r, false) end)
		else
			root:CreateButton("Remind again", function() ns.SetReminderEnabled(r, true) end)
		end
		root:CreateDivider()
		root:CreateButton("|cffff2020Delete reminder|r", function()
			StaticPopup_Show("SPELLVIGIL_DELETE", r.label, nil, r.id)
		end)
	end)
end

local function GetItem(i)
	local item = itemPool[i]
	if item then return item end
	item = CreateFrame("Button", nil, frame.Scroll.Content)
	item:SetSize(ICON, ICON)
	item:SetFrameLevel(frame.Scroll.Content:GetFrameLevel() + 5)
	item.Icon = item:CreateTexture(nil, "ARTWORK")
	item.Icon:SetAllPoints()
	item:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	item:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	item:RegisterForDrag("LeftButton")
	item:SetScript("OnEnter", ShowItemTooltip)
	item:SetScript("OnLeave", GameTooltip_Hide)
	item:SetScript("OnDragStart", function(self)
		if self.reminder then StartDrag(self) end
	end)
	item:SetScript("OnReceiveDrag", function(self) TryDropSpell(self.section.def.key) end)
	item:SetScript("OnClick", function(self, button)
		if TryDropSpell(self.section.def.key) then return end
		if drag.reminder or not self.reminder then return end
		if button == "LeftButton" then
			StartDrag(self, "LeftButton")
		elseif button == "RightButton" then
			ShowContextMenu(self)
		end
	end)
	itemPool[i] = item
	return item
end

local function MatchesFilter(r)
	if filterText == "" then return true end
	if r.label:lower():find(filterText, 1, true) then return true end
	local rule = r.rule
	for _, list in ipairs({ rule.spells, rule.items or {} }) do
		for _, n in ipairs(list) do
			if n:lower():find(filterText, 1, true) then return true end
		end
	end
	for _, c in ipairs(rule.conditions) do
		for _, n in ipairs(c.names or {}) do
			if n:lower():find(filterText, 1, true) then return true end
		end
	end
	return false
end

---------------------------------------------------------------------------
-- Sections
---------------------------------------------------------------------------
local function CreateSection(def)
	local s = CreateFrame("Frame", nil, frame.Scroll.Content)
	s.def = def
	s:SetWidth(SECTION_W)
	s:EnableMouse(true)
	s:SetScript("OnReceiveDrag", function() TryDropSpell(def.key) end)
	s:SetScript("OnMouseUp", function() TryDropSpell(def.key) end)

	s.Header = CreateFrame("Button", nil, s, "ListHeaderThreeSliceTemplate")
	s.Header:SetHeight(HEADER_H)
	s.Header:SetPoint("TOPLEFT")
	s.Header:SetPoint("TOPRIGHT")
	if s.Header.SetTitleColor then
		s.Header:SetTitleColor(false, NORMAL_FONT_COLOR)
		s.Header:SetTitleColor(true, NORMAL_FONT_COLOR)
	end
	if s.Header.SetTooltipText then s.Header:SetTooltipText(def.tip) end
	s.Header:SetClickHandler(function(_, button)
		if button == "LeftButton" then
			ns.db.collapsed[def.key] = not ns.db.collapsed[def.key] or nil
			ns.RefreshList()
		end
	end)

	-- Shown behind the icons while something is dragged over this section.
	s.DropHighlight = s:CreateTexture(nil, "BACKGROUND")
	s.DropHighlight:SetTexture("Interface\\ChatFrame\\UI-ChatFrame-DockHighlight")
	s.DropHighlight:SetBlendMode("ADD")
	s.DropHighlight:SetAlpha(0.5)
	s.DropHighlight:SetPoint("TOPLEFT", s.Header, "BOTTOMLEFT", 4, -4)
	s.DropHighlight:SetPoint("BOTTOMRIGHT", 0, -6)
	s.DropHighlight:Hide()
	return s
end

function ns.RefreshList()
	if not (frame and frame:IsShown()) then return end
	local bySection = {}
	for _, def in ipairs(SECTIONS) do bySection[def.key] = {} end
	for _, r in ipairs(ns.reminders) do
		local list = bySection[SectionOf(r)]
		if list then list[#list + 1] = r end
	end

	usedItems = 0
	local prev
	local totalH = 0
	for i, def in ipairs(SECTIONS) do
		local s = sectionFrames[i]
		local list = bySection[def.key]
		local collapsed = ns.db.collapsed[def.key]
		if def.hideEmpty and #list == 0 then
			s:Hide()
		else
			s.Header:SetHeaderText(("%s (%d)"):format(def.title, #list))
			s.Header:UpdateCollapsedState(collapsed and true or false)

			local h = HEADER_H
			if not collapsed then
				local count = math.max(#list, 1)
				for n = 1, count do
					usedItems = usedItems + 1
					local item = GetItem(usedItems)
					local r = list[n]
					item.reminder, item.section = r, s
					local col, row = (n - 1) % STRIDE, math.floor((n - 1) / STRIDE)
					item:ClearAllPoints()
					item:SetPoint("TOPLEFT", s.Header, "BOTTOMLEFT", 13 + col * (ICON + ICON_GAP), -15 - row * (ICON + ICON_GAP))
					if r then
						local tex, onBar = ns.ReminderIcon(r)
						item.Icon:SetTexture(tex)
						item.onBar = onBar
						item.Icon:SetDesaturated(def.key == "disabled" or not onBar or (drag.reminder and drag.reminder.id == r.id) or false)
						item:SetAlpha(MatchesFilter(r) and 1 or 0.25)
					else
						item.Icon:SetAtlas("cdm-empty")
						item.Icon:SetDesaturated(false)
						item.onBar = true
						item:SetAlpha(filterText == "" and 1 or 0.25)
					end
					item:Show()
				end
				local rows = math.ceil(count / STRIDE)
				h = HEADER_H + 15 + rows * ICON + (rows - 1) * ICON_GAP
			end
			s:SetHeight(h)
			s:ClearAllPoints()
			if prev then
				s:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -SECTION_GAP)
			else
				s:SetPoint("TOPLEFT", frame.Scroll.Content, "TOPLEFT", 0, 0)
			end
			s:Show()
			totalH = totalH + h + (prev and SECTION_GAP or 0)
			prev = s
		end
	end
	for i = usedItems + 1, #itemPool do
		itemPool[i]:Hide()
		ns.SetGlow(itemPool[i], false)
	end
	frame.Scroll.Content:SetHeight(totalH + SECTION_GAP)
	ns.RefreshItemGlows()
end

-- Icons of reminders that are needed right now get the reminder glow.
function ns.RefreshItemGlows()
	if not (frame and frame:IsShown()) then return end
	for i = 1, usedItems do
		local item = itemPool[i]
		local r = item.reminder
		local s = r and ns.state[r.id]
		ns.SetGlow(item, (r and ns.IsReminderEnabled(r) and s and s.need and not ns.suppressed) and true or false)
	end
end

---------------------------------------------------------------------------
-- Display tab
---------------------------------------------------------------------------
local displayWidgets = {}

local function BuildDisplayPage(page)
	local y = -12
	local function Title(text)
		local fs = page:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
		fs:SetPoint("TOPLEFT", 12, y)
		fs:SetText(text)
		y = y - 28
	end
	local function Check(label, get, set)
		local cb = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
		cb:SetPoint("TOPLEFT", 12, y)
		cb:SetSize(24, 24)
		local t = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		t:SetPoint("LEFT", cb, "RIGHT", 2, 0)
		t:SetText(label)
		cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
		cb.Refresh = function() cb:SetChecked(get() and true or false) end
		cb.Refresh()
		displayWidgets[#displayWidgets + 1] = cb
		y = y - 28
	end

	Title("Reminders")
	Check("Show reminders", function() return ns.db.enabled end,
		function(v) ns.db.enabled = v; ns.ForceUpdate() end)
	Check("Hide reminders in combat", function() return ns.db.hideInCombat end,
		function(v) ns.db.hideInCombat = v; ns.ForceUpdate() end)
	Check("Also glow when a buff is about to expire", function() return ns.db.expiring end,
		function(v) ns.db.expiring = v; ns.ForceUpdate(); ns.RefreshOptions() end)

	-- How much time left counts as "about to expire".
	local leftLabel = page:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	leftLabel:SetPoint("TOPLEFT", 40, y - 6)
	leftLabel:SetText("Time left")
	local leftDD = CreateFrame("DropdownButton", nil, page, "WowStyle1DropdownTemplate")
	leftDD:SetPoint("LEFT", leftLabel, "RIGHT", 10, 0)
	leftDD:SetWidth(120)
	local function SecondsText(s)
		if s >= 60 and s % 60 == 0 then return (s / 60) .. " min or less" end
		return s .. " sec or less"
	end
	leftDD:SetupMenu(function(_, root)
		local list = { 30, 60, 120, 300, 600 }
		local cur = tonumber(ns.db.expiringSeconds) or 60
		if not tContains(list, cur) then
			list[#list + 1] = cur
			table.sort(list)
		end
		for _, s in ipairs(list) do
			root:CreateRadio(SecondsText(s),
				function() return ns.db.expiringSeconds == s end,
				function() ns.db.expiringSeconds = s; ns.ForceUpdate() end)
		end
	end)
	leftDD.Refresh = function()
		leftDD:GenerateMenu()
		leftDD:SetEnabled(ns.db.expiring and true or false)
		local c = ns.db.expiring and HIGHLIGHT_FONT_COLOR or GRAY_FONT_COLOR
		leftLabel:SetTextColor(c:GetRGB())
	end
	displayWidgets[#displayWidgets + 1] = leftDD
	y = y - 30
	local leadNote = page:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	leadNote:SetPoint("TOPLEFT", 40, y)
	leadNote:SetWidth(300)
	leadNote:SetJustifyH("LEFT")
	leadNote:SetText("A reminder can set its own time in its rule (right-click > Edit rule); that overrides this.")
	y = y - 28

	Title("Border")
	-- Sample action button, drawn with the stock action button art.
	local sample = CreateFrame("Frame", nil, page)
	sample:SetSize(45, 45)
	sample:SetPoint("TOPLEFT", 20, y - 4)
	local bg = sample:CreateTexture(nil, "BACKGROUND")
	bg:SetAtlas("UI-HUD-ActionBar-IconFrame-Background")
	bg:SetAllPoints()
	local icon = sample:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints()
	local mask = sample:CreateMaskTexture()
	mask:SetAtlas("UI-HUD-ActionBar-IconFrame-Mask", false)
	mask:SetAllPoints(icon)
	icon:AddMaskTexture(mask)
	local border = sample:CreateTexture(nil, "OVERLAY")
	border:SetAtlas("UI-HUD-ActionBar-IconFrame")
	border:SetSize(46, 45)
	border:SetPoint("TOPLEFT")
	sample.Refresh = function()
		local r = ns.reminders[1]
		icon:SetTexture(r and ns.ReminderIcon(r) or 136210)
		ns.SetGlow(sample, page:IsVisible())
	end
	displayWidgets[#displayWidgets + 1] = sample

	local colorLabel = page:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	colorLabel:SetPoint("TOPLEFT", sample, "TOPRIGHT", 20, -2)
	colorLabel:SetText("Color")
	local dd = CreateFrame("DropdownButton", nil, page, "WowStyle1DropdownTemplate")
	dd:SetPoint("TOPLEFT", colorLabel, "BOTTOMLEFT", 0, -4)
	dd:SetWidth(170)
	local choices = {
		{ value = "class", text = "Class color" },
		{ value = "gold", text = "Gold (like pet autocast)" },
		{ value = "custom", text = "Custom" },
	}
	dd:SetupMenu(function(_, root)
		for _, c in ipairs(choices) do
			root:CreateRadio(c.text,
				function() return ns.db.colorMode == c.value end,
				function()
					ns.db.colorMode = c.value
					ns.RecolorGlows()
					ns.RefreshOptions()
				end)
		end
	end)
	dd.Refresh = function() dd:GenerateMenu() end
	displayWidgets[#displayWidgets + 1] = dd

	-- Color swatch (opens the color picker; picking a color switches to Custom).
	local sw = CreateFrame("Button", nil, page)
	sw:SetSize(22, 22)
	sw:SetPoint("LEFT", dd, "RIGHT", 10, 0)
	local swBg = sw:CreateTexture(nil, "BACKGROUND")
	swBg:SetAllPoints()
	swBg:SetColorTexture(0, 0, 0, 1)
	local swColor = sw:CreateTexture(nil, "ARTWORK")
	swColor:SetPoint("TOPLEFT", 2, -2)
	swColor:SetPoint("BOTTOMRIGHT", -2, 2)
	sw.Refresh = function()
		local c = ns.CurrentGlowColor()
		swColor:SetColorTexture(c.r, c.g, c.b, 1)
	end
	sw:SetScript("OnClick", function()
		if not (ColorPickerFrame and ColorPickerFrame.SetupColorPickerAndShow) then
			ns.Msg("the color picker isn't available on this client.")
			return
		end
		local c = ns.db.color
		local function Apply(r, g, b)
			c.r, c.g, c.b = r, g, b
			ns.db.colorMode = "custom"
			ns.RecolorGlows()
			ns.RefreshOptions()
		end
		local start = ns.CurrentGlowColor()
		ColorPickerFrame:SetupColorPickerAndShow({
			r = start.r, g = start.g, b = start.b,
			hasOpacity = false,
			swatchFunc = function() Apply(ColorPickerFrame:GetColorRGB()) end,
			cancelFunc = function(prev)
				if type(prev) == "table" then Apply(prev.r or c.r, prev.g or c.g, prev.b or c.b) end
			end,
		})
	end)
	displayWidgets[#displayWidgets + 1] = sw
	y = y - 70

	local preview = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
	preview:SetSize(200, 22)
	preview:SetPoint("TOPLEFT", 16, y)
	preview:SetText("Preview on action bars")
	preview:SetScript("OnClick", function() SlashCmdList.SPELLVIGIL("test") end)
	y = y - 28

	-- The on-screen alerts are placed and sized in HUD Edit Mode (EditMode.lua).
	Check("Show the alert frame in HUD Edit Mode", function() return ns.db.alertLayout.showInEditMode end,
		function(v) ns.db.alertLayout.showInEditMode = v; ns.RefreshEditMode() end)
	local moveNote = page:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	moveNote:SetPoint("TOPLEFT", 40, y + 4)
	moveNote:SetWidth(300)
	moveNote:SetJustifyH("LEFT")
	moveNote:SetText("Then in Edit Mode (Esc > Edit Mode), drag the Spell Vigil Alerts box to move it, "
		.. "or click it for size, opacity, padding and columns.")
	y = y - 36

	local note = page:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	note:SetPoint("TOPLEFT", 16, y)
	note:SetWidth(320)
	note:SetJustifyH("LEFT")
	note:SetText("The border uses the pet autocast art, tinted and spinning the other way, "
		.. "so it's never mistaken for pet autocast.")

	page:SetScript("OnShow", function() for _, w in ipairs(displayWidgets) do w.Refresh() end end)
	page:SetScript("OnHide", function() ns.SetGlow(sample, false) end)
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function SetPage(key)
	frame.page = key
	for _, tab in ipairs(frame.TabButtons) do tab:SetChecked(tab.pageKey == key) end
	for k, p in pairs(pages) do p:SetShown(k == key) end
	local isList = key == "reminders"
	frame.SearchBox:SetShown(isList)
	frame.AddButton:SetShown(isList)
	frame.Hint:SetShown(isList)
	if isList then ns.RefreshList() elseif ns.CloseRuleEditor then ns.CloseRuleEditor() end
end

local function CreateTab(key, atlas, tooltip, anchorTo)
	local tab = CreateFrame("Frame", nil, frame, "LargeSideTabButtonTemplate")
	tab.pageKey = key
	tab.activeAtlas, tab.inactiveAtlas = atlas, atlas
	tab.tooltipText = tooltip
	if anchorTo then
		tab:SetPoint("TOP", anchorTo, "BOTTOM", 0, -3)
	else
		tab:SetPoint("TOPLEFT", frame, "TOPRIGHT", 0, -28)
	end
	tab:SetCustomOnMouseUpHandler(function(_, button, upInside)
		if button == "LeftButton" and upInside then SetPage(key) end
	end)
	frame.TabButtons[#frame.TabButtons + 1] = tab
	return tab
end

local function BuildWindow()
	frame = CreateFrame("Frame", "SpellVigilFrame", UIParent, "ButtonFrameTemplate")
	frame:SetSize(FRAME_W, FRAME_H)
	frame:SetPoint("TOPLEFT", 16, -116)
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:Hide()
	tinsert(UISpecialFrames, "SpellVigilFrame")

	if frame.SetTitle then frame:SetTitle("Spell Vigil") end
	if frame.SetPortraitToAsset then
		frame:SetPortraitToAsset("Interface\\AddOns\\SpellVigil\\Media\\IconRound")
	end

	-- Same background as Cooldown Settings.
	local bg = frame:CreateTexture(nil, "BACKGROUND")
	bg:SetAtlas("character-panel-background")
	bg:SetPoint("TOPLEFT", frame.Inset)
	bg:SetPoint("BOTTOMRIGHT", frame.Inset)

	-- Search + gear menu
	local search = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
	search:SetSize(290, 30)
	search:SetPoint("TOPLEFT", 72, -30)
	if search.Instructions then search.Instructions:SetText("Search reminders") end
	search:HookScript("OnTextChanged", function(self)
		filterText = (self:GetText() or ""):lower()
		ns.RefreshList()
	end)
	frame.SearchBox = search

	local gear = CreateFrame("DropdownButton", nil, frame, "UIPanelIconDropdownButtonTemplate")
	gear:SetPoint("LEFT", search, "RIGHT", 5, 0)
	gear:SetupMenu(function(_, root)
		root:CreateCheckbox("Show reminders",
			function() return ns.db.enabled end,
			function() ns.db.enabled = not ns.db.enabled; ns.ForceUpdate() end)
		root:CreateCheckbox("Hide reminders in combat",
			function() return ns.db.hideInCombat end,
			function() ns.db.hideInCombat = not ns.db.hideInCombat; ns.ForceUpdate() end)
		root:CreateCheckbox("Also glow when a buff is about to expire",
			function() return ns.db.expiring end,
			function() ns.db.expiring = not ns.db.expiring; ns.ForceUpdate(); ns.RefreshOptions() end)
		root:CreateDivider()
		root:CreateButton("Preview on action bars", function() SlashCmdList.SPELLVIGIL("test") end)
		if ns.HasExamples() then
			root:CreateButton("Add example reminders", function()
				local n = ns.AddExamples(true)
				ns.BuildReminders()
				ns.ForceUpdate()
				ns.Msg(n > 0 and ("added %d example reminder%s."):format(n, n == 1 and "" or "s")
					or "you already have all the example reminders.")
			end)
		end
	end)

	-- Reminders page: scrolling sections
	local scroll = CreateFrame("ScrollFrame", nil, frame, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 17, -72)
	scroll:SetPoint("BOTTOMRIGHT", -30, 29)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(SECTION_W, 1)
	scroll:SetScrollChild(content)
	scroll.Content = content
	frame.Scroll = scroll
	pages.reminders = scroll
	for i, def in ipairs(SECTIONS) do sectionFrames[i] = CreateSection(def) end

	-- Display page
	local display = CreateFrame("Frame", nil, frame)
	display:SetPoint("TOPLEFT", frame.Inset, "TOPLEFT", 4, -4)
	display:SetPoint("BOTTOMRIGHT", frame.Inset, "BOTTOMRIGHT", -4, 4)
	BuildDisplayPage(display)
	pages.display = display

	-- Bottom bar
	local add = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	add:SetSize(164, 22)
	add:SetPoint("BOTTOMRIGHT", -3, 4)
	add:SetText("Add Reminder")
	add:SetScript("OnClick", function()
		if not TryDropSpell("self") then StartNewRule("self") end
	end)
	frame.AddButton = add

	add:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, "Add Reminder")
		GameTooltip_AddNormalLine(GameTooltip, "Or drag a spell from your spellbook onto a section to start a reminder for it.")
		GameTooltip:Show()
	end)
	add:SetScript("OnLeave", function() GameTooltip:Hide() end)

	-- One line, centered on the Add Reminder button (two lines spilled over the frame's edge).
	local hint = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	hint:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 14, 4)  -- the button's row (it sits 4 up)
	hint:SetPoint("TOPRIGHT", add, "TOPLEFT", -8, 0)
	hint:SetJustifyH("LEFT")
	hint:SetJustifyV("MIDDLE")
	hint:SetWordWrap(false)
	hint:SetText("Tip: drag spells onto a section")
	frame.Hint = hint

	frame.TabButtons = {}
	local t1 = CreateTab("reminders", "icon_trackedbuffs", "Reminders")
	CreateTab("display", "icon_cooldownmanager", "Display", t1)

	frame:SetScript("OnEvent", function(_, event, button)
		if event == "GLOBAL_MOUSE_UP" then OnGlobalMouseUp(button) end
	end)
	frame:SetScript("OnShow", function()
		PlaySound(SOUNDKIT.UI_CLASS_TALENT_OPEN_WINDOW)
		SetPage(frame.page or "reminders")
	end)
	frame:SetScript("OnHide", function()
		PlaySound(SOUNDKIT.UI_CLASS_TALENT_CLOSE_WINDOW)
		if drag.reminder then StopDrag() end
		for i = 1, #itemPool do ns.SetGlow(itemPool[i], false) end
	end)
end

---------------------------------------------------------------------------
-- Hooks from Core
---------------------------------------------------------------------------
function ns.OnRemindersChanged()
	ns.RefreshList()
end

function ns.OnStateUpdated()
	ns.RefreshItemGlows()
end

function ns.RefreshOptions()
	if not frame then return end
	if frame.page == "display" and pages.display:IsVisible() then
		for _, w in ipairs(displayWidgets) do w.Refresh() end
	end
	ns.RefreshList()
end

function ns.OpenOptions()
	if not frame then BuildWindow() end
	frame:SetShown(not frame:IsShown())
end

-- The window, built on first use (the rule editor docks to it).
function ns.GetSettingsFrame()
	if not frame then BuildWindow() end
	return frame
end

---------------------------------------------------------------------------
-- Settings > AddOns > SpellVigil: points to the window (like Blizzard's
-- "Advanced Cooldown Settings" button).
---------------------------------------------------------------------------
function ns.BuildOptions()
	local panel = CreateFrame("Frame")
	panel.name = "Spell Vigil"

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("Spell Vigil")
	local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
	sub:SetWidth(560)
	sub:SetJustifyH("LEFT")
	sub:SetText("Action bar buttons get a moving border when a buff spell is ready and the buff is missing. "
		.. "Manage which buffs are reminded, and how, in the Spell Vigil window (/vigil).")
	local open = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	open:SetSize(200, 26)
	open:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", 0, -16)
	open:SetText("Open Spell Vigil")
	open:SetScript("OnClick", function()
		if not frame then BuildWindow() end
		frame:Show()
	end)

	if Settings and Settings.RegisterCanvasLayoutCategory then
		local cat = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
		Settings.RegisterAddOnCategory(cat)
		ns.category = cat
	end
	ns.panel = panel
end
