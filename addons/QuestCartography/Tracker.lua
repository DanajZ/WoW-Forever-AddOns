local _, ns = ...

-- The route tracker: the next few steps, styled like Blizzard's objective tracker (its header art,
-- fonts, colors and collapse button), in a frame of its own. It is NOT a module of Blizzard's
-- tracker: that runs module code inside Edit Mode's layout update and taints it (ResourceSurvey
-- learned that the hard way).
--   header      "Quest Route", collapse button; drag to move, right-click for a menu
--   each step   "3. Elwynn Forest  ·  2 min", then its tasks ("Turn in Wanted: Hogger",
--               "Kill Kobold Vermin: 3/10"), and for the current step how to get there
--   footer      steps and time left
-- Click a step: waypoint. Right-click: mark done, quest page, remove the quest.
local TR = {}
ns.Tracker = TR
local Q, T, PL = ns.Quests, ns.Travel, ns.Plan

local WIDTH = 260               -- Blizzard's tracker width (ObjectiveTrackerContainerHeaderTemplate)
local HEADER_H = 32
local LINE_GAP = 2
local BLOCK_GAP = 8
local INDENT = 12

local frame, header, body
local blocks = {}

local function Font(name, fallback)
	return (_G[name] and name) or fallback
end

local function HeaderFont() return Font("ObjectiveTrackerHeaderFont", "GameFontNormalMed2") end
local function LineFont() return Font("ObjectiveTrackerLineFont", "GameFontHighlight") end

local function Color(key, fallback)
	local c = OBJECTIVE_TRACKER_COLOR and OBJECTIVE_TRACKER_COLOR[key]
	if c then return c.r, c.g, c.b end
	return fallback:GetRGB()
end

---------------------------------------------------------------------------
-- Texts
---------------------------------------------------------------------------
local function ZoneName(uiMap)
	local info = uiMap and C_Map.GetMapInfo(uiMap)
	return info and info.name or "?"
end
TR.ZoneName = ZoneName

-- One line for a task: what to do, with progress
function TR.TaskText(e)
	local t = e.task
	if t.kind == "pickup" then
		if t.startItem then return ("Loot %s: starts %s"):format(ns.Places.Name("item", t.startItem), Q.Name(t.quest)) end
		return "Pick up " .. Q.Name(t.quest)
	elseif t.kind == "turnin" then
		return "Turn in " .. Q.Name(t.quest)
	end
	local text = t.label
	if e.need and e.need > 0 then text = ("%s: %d/%d"):format(text:gsub(" x%d+", ""), math.min(e.have or 0, e.need), e.need) end
	return text
end

-- The quest's first unfinished step past the pickup
local function FirstOpenTask(quest)
	local s = PL.State()
	for _, step in ipairs(s and s.steps or {}) do
		for _, e in ipairs(step.tasks) do
			if e.task.quest == quest and e.task.kind ~= "pickup" and not e.task.mat and not e.done then return e.task end
		end
	end
end

-- Lines under a task for what its quest item takes to use: { { text, done } }. Shown at the pickup
-- and at the quest's next step after it, until the quest is ready to turn in.
function TR.MaterialLines(e)
	local out = {}
	local t = e.task
	if e.done or t.mat or Q.InLog(t.quest) and Q.ReadyToTurnIn(t.quest) then return out end
	local list = Q.Materials(t.quest)
	if #list == 0 or t.kind ~= "pickup" and FirstOpenTask(t.quest) ~= t then return out end
	for _, m in ipairs(list) do
		out[#out + 1] = { text = ("Needs %s%s: %d/%d"):format(m.name, m.perUse and " per use" or "", m.have, m.need),
			done = m.have >= m.need }
	end
	return out
end

-- "Elwynn Forest" (objectives) or "Marshal Dughan, Elwynn Forest" (people to talk to)
function TR.StepTitle(step)
	local zone = ZoneName(step.place.uiMap)
	local first = step.tasks[1].task
	if (first.kind == "objective" and not (first.buy or first.bank)) or first.startItem then return zone end
	return (step.place.name or "?") .. ", " .. zone
end

local function AddMaterialLines(e)
	for _, m in ipairs(TR.MaterialLines(e)) do
		if m.done then
			GameTooltip_AddDisabledLine(GameTooltip, "  " .. m.text)
		else
			GameTooltip_AddNormalLine(GameTooltip, "  " .. m.text)
		end
	end
end

-- more: later steps at the same spot on the map, which share this step's marker
function TR.ShowStepTooltip(owner, step, more)
	GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
	GameTooltip_SetTitle(GameTooltip, ("%d. %s"):format(step.index, TR.StepTitle(step)))
	for _, e in ipairs(step.tasks) do
		local line = TR.TaskText(e) .. "  " .. GRAY_FONT_COLOR:WrapTextInColorCode(Q.Label(e.task.quest))
		if e.done then
			GameTooltip_AddDisabledLine(GameTooltip, line)
		else
			GameTooltip_AddHighlightLine(GameTooltip, line)
		end
		AddMaterialLines(e)
		-- items you chose to buy: a reminder at the turn-in
		if e.task.kind == "turnin" and not e.done then
			for _, item in ipairs(Q.ItemObjectives(e.task.quest)) do
				if Q.Buying(item.id) and item.tradeable then
					local have = C_Item and C_Item.GetItemCount and C_Item.GetItemCount(item.id) or 0
					local text = ("  Buy first: %s %d/%d (auction house)"):format(item.name, math.min(have, item.count), item.count)
					if have >= item.count then
						GameTooltip_AddDisabledLine(GameTooltip, text)
					else
						GameTooltip_AddNormalLine(GameTooltip, text)
					end
				end
			end
		end
	end
	local leg = PL.StepLeg(step.index)
	local how = T.LegText(leg)
	if leg then GameTooltip_AddNormalLine(GameTooltip, ("Travel: %s%s"):format(T.TimeText(leg.cost), how and (" (" .. how .. ")") or "")) end
	for _, later in ipairs(more or {}) do
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		GameTooltip_AddNormalLine(GameTooltip, ("Later, step %d here:"):format(later.index))
		for _, e in ipairs(later.tasks) do
			GameTooltip_AddHighlightLine(GameTooltip, TR.TaskText(e) .. "  " .. GRAY_FONT_COLOR:WrapTextInColorCode(Q.Label(e.task.quest)))
			AddMaterialLines(e)
		end
	end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	GameTooltip_AddInstructionLine(GameTooltip, "Click: waypoint. Right-click: more")
	GameTooltip:Show()
end

-- Checkboxes in a quest's menu: buy an item it asks for instead of gathering it, or a material its
-- quest item takes (only items that can be traded; one ticked before stays, so it can be unticked)
function TR.AddBuyOptions(menu, qid)
	local function Add(item, text)
		local itemID = item.id
		if item.tradeable or Q.Buying(itemID) then menu:CreateCheckbox(text,
			function() return Q.Buying(itemID) end,
			function() ns.SafeCall("buy", PL.SetBuying, itemID, not Q.Buying(itemID)) end) end
	end
	for _, item in ipairs(Q.ItemObjectives(qid)) do Add(item, "Buy " .. item.name .. " instead (auction house)") end
	for _, item in ipairs(Q.MaterialItems(qid)) do Add(item, "Buy " .. item.name .. " (auction house)") end
end

-- A submenu choosing which auction houses items are bought at (PL.SetAuctionHouse)
function TR.AddAuctionHouseChoice(menu)
	local sub = menu:CreateButton("Auction house")
	for _, a in ipairs(PL.AUCTION_HOUSES) do
		local which = a[1]
		sub:CreateRadio(a[2], function() return (ns.db.auctionHouse or "any") == which end,
			function() ns.SafeCall("auction house", PL.SetAuctionHouse, which) end)
	end
end

function TR.StepMenu(owner, step)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(("%d. %s"):format(step.index, TR.StepTitle(step)))
		root:CreateButton("Set waypoint", function() PL.GoTo(step) end)
		if step.done then
			root:CreateButton("Not done", function() PL.SetSkipped(step, false) end)
		else
			root:CreateButton("Mark as done (skip)", function() PL.SetSkipped(step, true) end)
		end
		for _, e in ipairs(step.tasks) do
			if e.task.buy then TR.AddAuctionHouseChoice(root) break end
		end
		local seen = {}
		for _, e in ipairs(step.tasks) do
			local qid = e.task.quest
			if not seen[qid] then
				seen[qid] = true
				local sub = root:CreateButton(Q.Label(qid))
				sub:CreateButton("Show in World Gazetteer", function() WorldGazetteer.Open("quest", qid) end)
				TR.AddBuyOptions(sub, qid)
				sub:CreateButton("Remove from route", function() ns.SafeCall("remove", PL.Remove, qid) end)
			end
		end
	end)
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------
local function SavePosition()
	local point, _, _, x, y = frame:GetPoint(1)
	ns.db.trackerPoint = { point, x, y }
end

-- Attached: right under Blizzard's tracker, in line with its header and at its scale.
-- Where its content ends: the bottom of its last section (its NineSlice is kept there), just
-- its header while collapsed, or its top while it's hidden (no tracked quests). Placed again
-- after Blizzard lays the tracker out (post-hooks on Update / SetCollapsed: our code runs after
-- Blizzard's has finished, which doesn't taint it) and on each refresh.
local ATTACH_GAP = 10
local function AttachPosition(bt)
	local left = (bt.Header and bt.Header:GetLeft()) or bt:GetLeft()
	local bottom
	if bt:IsShown() then
		local collapsed = bt.IsCollapsed and bt:IsCollapsed()
		if not collapsed and bt.NineSlice and bt.NineSlice:IsShown() then bottom = bt.NineSlice:GetBottom() end
		if not bottom and bt.Header then bottom = bt.Header:GetBottom() end
		if bottom then bottom = bottom - ATTACH_GAP end
	else
		bottom = bt:GetTop()
	end
	return left, bottom
end

-- When Blizzard's tracker is full it reaches down to the bottom of the screen, leaving no room
-- below it: then the route tracker sits to its left instead, top-aligned with its header.
local ATTACH_MARGIN = 10  -- kept free above the bottom edge of the screen
local sideBySide = false
local function SidePosition(bt)
	local left = (bt.Header and bt.Header:GetLeft()) or bt:GetLeft()
	local top = (bt.Header and bt.Header:GetTop()) or bt:GetTop()
	return left and (left - WIDTH - ATTACH_GAP), top
end

-- Returns, while attached, the height the route tracker may use below where it's placed.
local function Place()
	local bt = ns.db.trackerAttach and rawget(_G, "ObjectiveTrackerFrame")
	if bt then
		frame:SetScale(bt:GetEffectiveScale() / UIParent:GetEffectiveScale())
		local left, top
		if sideBySide then left, top = SidePosition(bt) else left, top = AttachPosition(bt) end
		if left and top then
			-- in the tracker's units, which are ours now that the scales match
			frame:ClearAllPoints()
			frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
			return top - ATTACH_MARGIN
		end
	end
	frame:SetScale(1)
	frame:ClearAllPoints()
	local p = ns.db.trackerPoint
	if type(p) == "table" and p[1] then
		frame:SetPoint(p[1], UIParent, p[1], p[2] or 0, p[3] or 0)
	else
		-- left of Blizzard's tracker, below the minimap
		frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -340, -230)
	end
end

local function HeaderMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("Quest Cartography")
		root:CreateButton("Open quest route window", function() ns.Window.Show() end)
		root:CreateButton("Recalculate route from here", function() ns.SafeCall("route", PL.Build, true) end)
		root:CreateButton("Waypoint to the next step", function() PL.GoToCurrent() end)
		root:CreateCheckbox("Attach below the quest tracker", function() return ns.db.trackerAttach end,
			function() TR.SetAttached(not ns.db.trackerAttach) end)
		if not ns.db.trackerAttach then
			root:CreateCheckbox("Lock position", function() return ns.db.trackerLocked end,
				function() ns.db.trackerLocked = not ns.db.trackerLocked end)
			root:CreateButton("Reset position", function()
				ns.db.trackerPoint = nil
				Place()
			end)
		end
		root:CreateButton("Hide tracker", function()
			ns.db.showTracker = false
			TR.Refresh()
			ns.Print("tracker hidden. /qcart tracker shows it again.")
		end)
	end)
end

local function Build()
	frame = CreateFrame("Frame", "QuestCartographyTracker", UIParent)
	frame:SetSize(WIDTH, HEADER_H)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:SetFrameStrata("LOW")
	Place()

	header = CreateFrame("Button", nil, frame)
	header:SetSize(WIDTH, HEADER_H)
	header:SetPoint("TOPLEFT")
	local bg = header:CreateTexture(nil, "BACKGROUND")
	bg:SetAtlas("ui-questtracker-primary-objective-header", true)
	bg:SetPoint("CENTER")
	header.Text = header:CreateFontString(nil, "ARTWORK", HeaderFont())
	header.Text:SetPoint("LEFT", 7, 0)
	header.Text:SetWidth(208)
	header.Text:SetJustifyH("LEFT")
	header.Text:SetWordWrap(false)
	header.Text:SetText("Quest Route")
	header:RegisterForDrag("LeftButton")
	header:RegisterForClicks("RightButtonUp")
	header:SetScript("OnDragStart", function()
		if not (ns.db.trackerLocked or ns.db.trackerAttach) then
			frame:StartMoving()
			frame.moving = true
		end
	end)
	header:SetScript("OnDragStop", function()
		if not frame.moving then return end
		frame.moving = nil
		frame:StopMovingOrSizing()
		SavePosition()
	end)
	header:SetScript("OnClick", function(self) HeaderMenu(self) end)
	header:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip_SetTitle(GameTooltip, "Quest Cartography")
		GameTooltip_AddNormalLine(GameTooltip, ns.db.trackerAttach and "Attached below the quest tracker. Right-click for options."
			or "Drag to move. Right-click for options.")
		GameTooltip:Show()
	end)
	header:SetScript("OnLeave", GameTooltip_Hide)

	-- Blizzard's collapse button (ObjectiveTrackerContainerMinimizeButtonTemplate)
	local min = CreateFrame("Button", nil, header)
	min:SetSize(18, 19)
	min:SetPoint("RIGHT", -1, 0)
	min:SetHighlightAtlas("ui-questtrackerbutton-red-highlight", "ADD")
	min:SetScript("OnClick", function()
		ns.db.trackerCollapsed = not ns.db.trackerCollapsed
		TR.Refresh()
	end)
	header.Min = min

	body = CreateFrame("Frame", nil, frame)
	body:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -4)
	body:SetWidth(WIDTH)
	body:SetHeight(1)
	body.Footer = body:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	body.Footer:SetJustifyH("LEFT")
	body.Footer:SetWidth(WIDTH - INDENT)
end

local function AcquireBlock(i)
	local b = blocks[i]
	if b then return b end
	b = CreateFrame("Button", nil, body)
	b:SetWidth(WIDTH - 4)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b.lines = {}
	b.Title = b:CreateFontString(nil, "ARTWORK", LineFont())
	b.Title:SetPoint("TOPLEFT", 0, 0)
	b.Title:SetWidth(WIDTH - 10)
	b.Title:SetJustifyH("LEFT")
	b:SetScript("OnClick", function(self, button)
		if button == "RightButton" then TR.StepMenu(self, self.step) else PL.GoTo(self.step) end
	end)
	b:SetScript("OnEnter", function(self)
		self.Title:SetTextColor(Color("HeaderHighlight", HIGHLIGHT_FONT_COLOR))
		TR.ShowStepTooltip(self, self.step)
	end)
	b:SetScript("OnLeave", function(self)
		self.Title:SetTextColor(Color("Header", NORMAL_FONT_COLOR))
		GameTooltip_Hide()
	end)
	blocks[i] = b
	return b
end

local function AcquireLine(b, i)
	local l = b.lines[i]
	if l then return l end
	l = b:CreateFontString(nil, "ARTWORK", LineFont())
	l:SetJustifyH("LEFT")
	l:SetWidth(WIDTH - INDENT - 10)
	l.Check = b:CreateTexture(nil, "ARTWORK")
	l.Check:SetAtlas("ui-questtracker-tracker-check", false)
	l.Check:SetSize(12, 12)
	l.Check:SetPoint("TOPRIGHT", l, "TOPLEFT", -1, 0)
	b.lines[i] = l
	return l
end

-- Fills a block; returns its height
local function FillBlock(b, step, isCurrent)
	b.step = step
	local leg = isCurrent and PL.StepLeg(step.index)
	local time = leg and T.TimeText(leg.cost)
	b.Title:SetText(("%d. %s%s"):format(step.index, TR.StepTitle(step), time and ("  ·  " .. time) or ""))
	b.Title:SetTextColor(Color("Header", NORMAL_FONT_COLOR))
	local y = -(b.Title:GetStringHeight() + LINE_GAP)
	local n = 0
	local function Line(text, r, g, bl, done)
		n = n + 1
		local l = AcquireLine(b, n)
		l:ClearAllPoints()
		l:SetPoint("TOPLEFT", INDENT, y)
		l:SetText(text)
		l:SetTextColor(r, g, bl)
		l.Check:SetShown(done or false)
		l:Show()
		y = y - (l:GetStringHeight() + LINE_GAP)
	end
	local dr, dg, db = Color("Complete", GRAY_FONT_COLOR)
	for _, e in ipairs(step.tasks) do
		if e.done then
			Line(TR.TaskText(e), dr, dg, db, true)
		else
			Line("- " .. TR.TaskText(e), Color("Normal", HIGHLIGHT_FONT_COLOR))
		end
		for _, m in ipairs(TR.MaterialLines(e)) do
			if m.done then
				Line(m.text, dr, dg, db, true)
			else
				Line("- " .. m.text, Color("Normal", HIGHLIGHT_FONT_COLOR))
			end
		end
	end
	local how = isCurrent and T.LegText(leg)
	if how then Line(how, GRAY_FONT_COLOR:GetRGB()) end
	for i = n + 1, #b.lines do
		b.lines[i]:Hide()
		b.lines[i].Check:Hide()
	end
	local h = -y
	b:SetHeight(h)
	return h
end

-- Lays out the steps from the current one: as many as trackerSteps asks for and, when room is
-- given, as fit in it (header and footer included). Returns the body's y and the steps shown.
local function LayoutSteps(s, room)
	local left = 0
	for i = s.current, #s.steps do
		if not s.steps[i].done then left = left + 1 end
	end
	body.Footer:SetText(("%d steps, %d quests, about %s left"):format(left, s.questsLeft, T.TimeText(s.timeLeft)))
	local footerH = body.Footer:GetStringHeight()
	local used, y = 0, 0
	local last = math.min(#s.steps, s.current + (ns.db.trackerSteps or 5) - 1)
	for i = s.current, last do
		local b = AcquireBlock(used + 1)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", 4, y)
		local h = FillBlock(b, s.steps[i], i == s.current)
		if room and HEADER_H + 4 - (y - h) + footerH > room then break end
		used = used + 1
		b:Show()
		y = y - h - BLOCK_GAP
	end
	for i = used + 1, #blocks do blocks[i]:Hide() end
	body.Footer:ClearAllPoints()
	body.Footer:SetPoint("TOPLEFT", INDENT, y)
	return y - footerH, used
end

function TR.Refresh()
	if not frame then return end
	local s = ns.Enabled() and ns.db.showTracker and PL.State()
	if not (s and #s.steps > 0) then
		frame:Hide()
		return
	end
	frame:Show()
	local room
	if ns.db.trackerAttach then
		sideBySide = false
		room = Place()
	end
	local collapsed = ns.db.trackerCollapsed
	header.Min:SetNormalAtlas(collapsed and "ui-questtrackerbutton-expand-all" or "ui-questtrackerbutton-collapse-all")
	header.Min:SetPushedAtlas(collapsed and "ui-questtrackerbutton-expand-all-pressed" or "ui-questtrackerbutton-collapse-all-pressed")
	local y = 0
	if not collapsed then
		if not s.current then
			for i = 1, #blocks do blocks[i]:Hide() end
			body.Footer:ClearAllPoints()
			body.Footer:SetPoint("TOPLEFT", INDENT, 0)
			body.Footer:SetText("Every step is done. Add more quests: /qcart")
			y = -body.Footer:GetStringHeight()
			if room and HEADER_H + 4 - y > room then
				sideBySide = true
				Place()
			end
		else
			local shown
			y, shown = LayoutSteps(s, room)
			if room and shown == 0 then
				-- not even the current step fits below Blizzard's tracker: go beside it
				sideBySide = true
				room = Place()
				y = LayoutSteps(s, room)
			end
		end
		body.Footer:Show()
	else
		for i = 1, #blocks do blocks[i]:Hide() end
		body.Footer:Hide()
		if room and HEADER_H > room then
			sideBySide = true
			Place()
		end
	end
	body:SetHeight(math.max(1, -y))
	body:SetShown(not collapsed)
	frame:SetHeight(HEADER_H + (collapsed and 0 or (4 - y)))
end

function TR.SetAttached(on)
	ns.db.trackerAttach = on and true or false
	if frame then
		Place()
		TR.Refresh()
	end
end

function TR.Init()
	if frame then return end
	Build()
	-- the attached tracker follows Blizzard's as it lays out, collapses, shows and hides
	-- (post-hooks; the move waits a frame so Blizzard's layout has settled)
	local bt = rawget(_G, "ObjectiveTrackerFrame")
	if bt then
		local pending
		local function Follow()
			if not ns.db.trackerAttach or pending then return end
			pending = true
			C_Timer.After(0, function()
				pending = false
				ns.SafeCall("tracker", TR.Refresh)
			end)
		end
		bt:HookScript("OnShow", Follow)
		bt:HookScript("OnHide", Follow)
		if bt.Update then hooksecurefunc(bt, "Update", Follow) end
		if bt.SetCollapsed then hooksecurefunc(bt, "SetCollapsed", Follow) end
	end
	TR.Refresh()
end
