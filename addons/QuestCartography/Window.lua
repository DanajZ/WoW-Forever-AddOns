local _, ns = ...

-- The quest route window (/qcart): find and add quests, import the quest log, and see
--   Quests   every quest in the route, its status and everything that limits it for you
--            (red: left out of the route; yellow: warnings; gray: parts with no known location)
--   Route    every step in order (click: waypoint, right-click: mark done, quest page, remove)
local W = {}
ns.Window = W
local Q, T, PL = ns.Quests, ns.Travel, ns.Plan

local FRAME_W, FRAME_H = 460, 560
local ROW_GAP = 6
local MAX_RESULTS = 8

local frame, content, search
local rows, results = {}, {}
local usedRows = 0

---------------------------------------------------------------------------
-- Rows: a clickable block with a title and lines under it
---------------------------------------------------------------------------
local function AcquireRow()
	usedRows = usedRows + 1
	local r = rows[usedRows]
	if not r then
		r = CreateFrame("Button", nil, content)
		r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		r.Highlight = r:CreateTexture(nil, "HIGHLIGHT")
		r.Highlight:SetAllPoints()
		r.Highlight:SetAtlas("Options_List_Hover")
		r.Highlight:SetAlpha(0.5)
		r.Title = r:CreateFontString(nil, "ARTWORK", "GameFontNormal")
		r.Title:SetPoint("TOPLEFT", 6, -3)
		r.Title:SetJustifyH("LEFT")
		r.Right = r:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
		r.Right:SetPoint("TOPRIGHT", -6, -4)
		r.Right:SetJustifyH("RIGHT")
		r.Body = r:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		r.Body:SetPoint("TOPLEFT", r.Title, "BOTTOMLEFT", 10, -3)
		r.Body:SetJustifyH("LEFT")
		r.Body:SetSpacing(2)
		r.Check = r:CreateTexture(nil, "ARTWORK")
		r.Check:SetAtlas("ui-questtracker-tracker-check", false)
		r.Check:SetSize(14, 14)
		r.Check:SetPoint("RIGHT", r.Title, "LEFT", -1, 0)
		rows[usedRows] = r
	end
	r:SetScript("OnClick", nil)
	r:SetScript("OnEnter", nil)
	r:SetScript("OnLeave", nil)
	r.Check:Hide()
	return r
end

local function Header(y, text)
	local r = AcquireRow()
	r:EnableMouse(false)
	r.Highlight:Hide()
	r:ClearAllPoints()
	r:SetPoint("TOPLEFT", 0, y)
	r:SetWidth(content:GetWidth())
	r.Title:SetFontObject("GameFontNormalLarge")
	r.Title:SetWidth(content:GetWidth() - 12)
	r.Title:SetText(text)
	r.Right:SetText("")
	r.Body:SetText("")
	r.Body:Hide()
	local h = r.Title:GetStringHeight() + 8
	r:SetHeight(h)
	r:Show()
	return y - h
end

local function Row(y, title, right, body, color)
	local r = AcquireRow()
	r:EnableMouse(true)
	r.Highlight:Show()
	r:ClearAllPoints()
	r:SetPoint("TOPLEFT", 0, y)
	local width = content:GetWidth()
	r:SetWidth(width)
	r.Title:SetFontObject("GameFontNormal")
	r.Right:SetText(right or "")
	r.Title:SetWidth(width - 16 - (r.Right:GetStringWidth() or 0) - 8)
	r.Title:SetText(title)
	if color then r.Title:SetTextColor(color:GetRGB()) else r.Title:SetTextColor(NORMAL_FONT_COLOR:GetRGB()) end
	local h = r.Title:GetStringHeight() + 6
	if body and body ~= "" then
		r.Body:SetWidth(width - 26)
		r.Body:SetText(body)
		r.Body:Show()
		h = h + r.Body:GetStringHeight() + 3
	else
		r.Body:SetText("")
		r.Body:Hide()
	end
	r:SetHeight(h)
	r:Show()
	return r, y - h - ROW_GAP
end

---------------------------------------------------------------------------
-- Content
---------------------------------------------------------------------------
local function LimitLines(limits)
	local out = {}
	for _, l in ipairs(limits) do
		local color = l.blocking and RED_FONT_COLOR or (l.note and GRAY_FONT_COLOR or NORMAL_FONT_COLOR)
		out[#out + 1] = color:WrapTextInColorCode(l.text)
	end
	return table.concat(out, "\n")
end

local STATUS_COLOR = { done = GRAY_FONT_COLOR, ready = GREEN_FONT_COLOR, log = HIGHLIGHT_FONT_COLOR, new = NORMAL_FONT_COLOR }

local function QuestMenu(owner, id)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(Q.Label(id))
		root:CreateButton("Show in World Gazetteer", function() WorldGazetteer.Open("quest", id) end)
		ns.Tracker.AddBuyOptions(root, id)
		root:CreateButton("Remove from route", function() ns.SafeCall("remove", PL.Remove, id) end)
	end)
end

local function Fill()
	usedRows = 0
	local y = -4

	local entries = PL.Entries()
	y = Header(y, ("Quests (%d)"):format(#entries))
	if #entries == 0 then
		local _, ny = Row(y, "No quests yet", nil,
			"Search above to add any quest by name or id, press Import Quest Log, or use Add to Quest Route on a World Gazetteer quest page. Quests they need first are added too.")
		y = ny
	end
	for _, e in ipairs(entries) do
		local right = e.statusText
		if e.auto then right = right .. " · needed first" end
		local color = e.blocked and RED_FONT_COLOR or STATUS_COLOR[e.status]
		local r, ny = Row(y, Q.Label(e.id), right, LimitLines(e.limits), color)
		r.questID = e.id
		r:SetScript("OnClick", function(self, button)
			if button == "RightButton" then QuestMenu(self, self.questID) else WorldGazetteer.Open("quest", self.questID) end
		end)
		r:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip_SetTitle(GameTooltip, Q.Label(self.questID))
			if e.auto then GameTooltip_AddNormalLine(GameTooltip, "Added because " .. Q.Name(e.forQuest) .. " needs it first.") end
			GameTooltip_AddInstructionLine(GameTooltip, "Click: open in World Gazetteer. Right-click: remove")
			GameTooltip:Show()
		end)
		r:SetScript("OnLeave", GameTooltip_Hide)
		y = ny
	end

	local s = PL.State()
	if s and #s.steps > 0 then
		y = y - 6
		y = Header(y, ("Route (%d steps, about %s left)"):format(#s.steps, T.TimeText(s.timeLeft)))
		for _, step in ipairs(s.steps) do
			local lines = {}
			for _, e in ipairs(step.tasks) do
				local text = ns.Tracker.TaskText(e)
				lines[#lines + 1] = e.done and GRAY_FONT_COLOR:WrapTextInColorCode(text) or text
				for _, m in ipairs(ns.Tracker.MaterialLines(e)) do
					lines[#lines + 1] = m.done and GRAY_FONT_COLOR:WrapTextInColorCode(m.text) or m.text
				end
			end
			local how = T.LegText(PL.StepLeg(step.index))
			if how and not step.done then lines[#lines + 1] = GRAY_FONT_COLOR:WrapTextInColorCode(how) end
			local right = step.done and "done" or (step.index == s.current and "next" or nil)
			local color = step.done and GRAY_FONT_COLOR or (step.index == s.current and HIGHLIGHT_FONT_COLOR or NORMAL_FONT_COLOR)
			local r, ny = Row(y, ("%d. %s"):format(step.index, ns.Tracker.StepTitle(step)), right, table.concat(lines, "\n"), color)
			r.Check:SetShown(step.done)
			r.step = step
			r:SetScript("OnClick", function(self, button)
				if button == "RightButton" then ns.Tracker.StepMenu(self, self.step) else PL.GoTo(self.step) end
			end)
			r:SetScript("OnEnter", function(self) ns.Tracker.ShowStepTooltip(self, self.step) end)
			r:SetScript("OnLeave", GameTooltip_Hide)
			y = ny
		end
	end

	for i = usedRows + 1, #rows do rows[i]:Hide() end
	content:SetHeight(math.max(1, -y))
end

---------------------------------------------------------------------------
-- Search
---------------------------------------------------------------------------
local function HideResults()
	for _, b in ipairs(results) do b:Hide() end
	frame.Results:Hide()
end

local function ShowResults(text)
	text = strtrim(text or "")
	if text == "" then
		HideResults()
		return
	end
	local ids = {}
	local direct = tonumber(text:match("quest:(%d+)") or text:match("^(%d+)$"))
	if direct then
		ids = { direct }
	else
		local ok, found = pcall(WorldGazetteer.Query, text, "quest")
		if ok and type(found) == "table" then ids = found end
	end
	-- same-named results (A Taste of Flame is three quests) show their ids
	local nameCount = {}
	for i = 1, math.min(#ids, MAX_RESULTS) do
		local name = Q.Get(ids[i]) and Q.Name(ids[i])
		if name then nameCount[name] = (nameCount[name] or 0) + 1 end
	end
	local shown = 0
	for i = 1, math.min(#ids, MAX_RESULTS) do
		local id = ids[i]
		if Q.Get(id) then
			shown = shown + 1
			local b = results[shown]
			if not b then
				b = CreateFrame("Button", nil, frame.Results)
				b:SetHeight(18)
				b:SetPoint("LEFT", 6, 0)
				b:SetPoint("RIGHT", -6, 0)
				b:SetHighlightAtlas("Options_List_Hover")
				b.Text = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
				b.Text:SetPoint("LEFT", 4, 0)
				b.Text:SetPoint("RIGHT", -4, 0)
				b.Text:SetJustifyH("LEFT")
				b.Text:SetWordWrap(false)
				b:SetScript("OnClick", function(self)
					ns.SafeCall("add", PL.Add, self.questID)
					search:SetText("")
					search:ClearFocus()
					HideResults()
				end)
				results[shown] = b
			end
			b.questID = id
			local alt = not PL.Has(id) and PL.AlternativeInPlan(id)
			local mark = PL.Has(id) and GRAY_FONT_COLOR:WrapTextInColorCode("  (in route)")
				or (alt and GRAY_FONT_COLOR:WrapTextInColorCode(("  (route has #%d instead: only one can be done)"):format(alt)))
				or (Q.Blocked(id) and RED_FONT_COLOR:WrapTextInColorCode("  (not available to you)") or "")
			local label = (nameCount[Q.Name(id)] or 0) > 1 and Q.LabelWithID(id) or Q.Label(id)
			b.Text:SetText("+ " .. label .. mark)
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", 6, -6 - (shown - 1) * 18)
			b:SetPoint("RIGHT", -6, 0)
			b:Show()
		end
	end
	for i = shown + 1, #results do results[i]:Hide() end
	if shown == 0 then
		HideResults()
		return
	end
	frame.Results:SetHeight(12 + shown * 18)
	frame.Results:Show()
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function Build()
	frame = CreateFrame("Frame", "QuestCartographyFrame", UIParent, "ButtonFrameTemplate")
	frame:SetSize(FRAME_W, FRAME_H)
	frame:SetPoint("CENTER", -160, 40)
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:Hide()
	tinsert(UISpecialFrames, "QuestCartographyFrame")
	if frame.SetTitle then frame:SetTitle("Quest Cartography") end
	if frame.SetPortraitToAsset then frame:SetPortraitToAsset("Interface\\AddOns\\QuestCartography\\Media\\IconRound") end

	local bg = frame:CreateTexture(nil, "BACKGROUND")
	bg:SetAtlas("QuestLog-main-background")
	bg:SetPoint("TOPLEFT", frame.Inset)
	bg:SetPoint("BOTTOMRIGHT", frame.Inset)

	search = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
	search:SetSize(FRAME_W - 90, 20)
	search:SetPoint("TOPLEFT", 70, -32)
	search:SetAutoFocus(false)
	if search.Instructions then search.Instructions:SetText("Add a quest: name or id") end
	search:HookScript("OnTextChanged", function(self, user)
		if user then ShowResults(self:GetText()) end
	end)
	search:SetScript("OnEnterPressed", function(self)
		local first = results[1]
		if frame.Results:IsShown() and first and first:IsShown() then first:Click() else self:ClearFocus() end
	end)

	local res = CreateFrame("Frame", nil, frame, "TooltipBackdropTemplate")
	res:SetPoint("TOPLEFT", search, "BOTTOMLEFT", -6, -2)
	res:SetPoint("RIGHT", search, "RIGHT", 6, 0)
	res:SetFrameLevel(frame:GetFrameLevel() + 20)
	res:Hide()
	frame.Results = res

	local scroll = CreateFrame("ScrollFrame", nil, frame, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", frame.Inset, "TOPLEFT", 6, -6)
	scroll:SetPoint("BOTTOMRIGHT", frame.Inset, "BOTTOMRIGHT", -26, 6)
	content = CreateFrame("Frame", nil, scroll)
	content:SetSize(FRAME_W - 60, 1)
	scroll:SetScrollChild(content)
	scroll:HookScript("OnSizeChanged", function(_, w) content:SetWidth(w) end)

	local x = 4
	for _, def in ipairs({
		{ "Import Quest Log", function() ns.SafeCall("import", PL.ImportLog) end, "Add every quest in your quest log." },
		{ "Recalculate", function() ns.SafeCall("route", PL.Build, true) end, "Plan the route again from where you stand." },
		{ "Clear", function() StaticPopup_Show("QUESTCARTOGRAPHY_CLEAR") end, "Remove every quest." },
	}) do
		local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
		b:SetText(def[1])
		b:SetSize(b:GetTextWidth() + 30, 22)
		b:SetPoint("BOTTOMLEFT", x, 4)
		b:SetScript("OnClick", def[2])
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip_SetTitle(GameTooltip, def[1])
			GameTooltip_AddNormalLine(GameTooltip, def[3])
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", GameTooltip_Hide)
		x = x + b:GetWidth() + 4
	end
	local opts = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	opts:SetText(SETTINGS or "Options")
	opts:SetSize(opts:GetTextWidth() + 30, 22)
	opts:SetPoint("BOTTOMRIGHT", -4, 4)
	opts:SetScript("OnClick", function() ns.Options.Open() end)

	frame:SetScript("OnShow", function() ns.SafeCall("window", Fill) end)
	frame:SetScript("OnHide", HideResults)
end

function W.Refresh()
	if frame and frame:IsShown() then Fill() end
end

function W.Show()
	if not ns.Enabled() then
		ns.Print("Quest Cartography is off. /qcart enable turns it on.")
		return
	end
	if not frame then Build() end
	frame:Show()
end

function W.Toggle()
	if frame and frame:IsShown() then frame:Hide() else W.Show() end
end
