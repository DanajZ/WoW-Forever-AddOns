local _, ns = ...

-- The farm tracker: each tracked plan's next steps and the items they still need, styled like
-- Blizzard's objective tracker (its header art, fonts, colors and collapse button), in a frame
-- of its own, like Quest Cartography's route tracker. It is NOT a module of Blizzard's tracker:
-- that runs module code inside Edit Mode's layout update and taints it (the old "Farm Plans"
-- section did exactly that and was removed).
--   header      "Resource Survey", collapse button; drag to move, right-click for a menu
--   each plan   "Copper Bar x20  ·  1/3 ready"
--   each step   "1. Farm in Dun Morogh  ·  320 yd", then its items ("Copper Ore: 12/40"),
--               and for the current step the mob to farm
--   leftovers   "Not on the route": items no farm or vendor was found for
-- Click a step: waypoint. Right-click: menu.
local TR = {}
ns.Tracker = TR
local S, PL = ns.Sources, ns.Plans

local WIDTH = 260               -- Blizzard's tracker width (ObjectiveTrackerContainerHeaderTemplate)
local HEADER_H = 32
local LINE_GAP = 2
local STEP_GAP = 4
local PLAN_GAP = 10
local INDENT = 12
local REFRESH_EVERY = 2         -- seconds: the current step's distance while you move

local frame, header, body
local planHeads, stepBlocks = {}, {}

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
local function ItemName(itemID)
	return C_Item.GetItemNameByID(itemID) or ("item " .. itemID)
end

local function DistanceText(step)
	if step.otherContinent then return "other continent" end
	if not step.distance then return nil end
	if step.distance >= 1000 then return ("%.1fk yd"):format(step.distance / 1000) end
	return ("%d yd"):format(step.distance)
end

local function StepTitle(stop)
	if stop.kind == "buy" then return "Buy from " .. (stop.label or "vendor") end
	return "Farm in " .. S.ZoneName(stop.area)
end

-- "Copper Ore: 12/40" (or just the name when the plan has no amount)
local function ItemText(itemID, have, need)
	if not need then return ItemName(itemID) end
	return ("%s: %d/%d"):format(ItemName(itemID), math.min(have, need), need)
end

-- "Rockjaw Trogg (7-8)  ·  12 spawns  ·  ~1.2 per clear"
local function MobText(step)
	local m = step.mobs[1]
	if not m then return nil end
	return ("%s%s  ·  %d spawns  ·  ~%.1f per clear"):format(m.name,
		(m.level and m.level ~= "") and (" (" .. m.level .. ")") or "", m.spawns or 0, step.perClear)
end

local function PlanTitle(plan, state)
	local amount = (tonumber(plan.count) or 0) > 0 and (" x" .. plan.count) or ""
	local icon = PL.Icon(plan)
	local prefix = icon and ("|T" .. icon .. ":14:14:0:0|t ") or ""
	local ready = state.total > 0 and ("  ·  %d/%d ready"):format(state.ready, state.total) or ""
	return prefix .. plan.title .. amount .. ready
end

---------------------------------------------------------------------------
-- Actions, tooltips and menus
---------------------------------------------------------------------------
-- Waypoint to a step; the map tab and overlay select it too (the map isn't opened from here)
local function GoToStep(plan, index)
	local stop = plan.route and plan.route[index]
	if not stop then return end
	ns.db.mapPlanID = plan.id
	if ns.MapPanel and ns.MapPanel.SelectStep then
		ns.MapPanel.SelectStep(index, true)
	else
		PL.GoTo(stop)
	end
end

local function ShowStepTooltip(owner, plan, step)
	GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
	GameTooltip_SetTitle(GameTooltip, ("%d. %s"):format(step.index, StepTitle(step.stop)))
	GameTooltip_AddNormalLine(GameTooltip, plan.title)
	for _, it in ipairs(step.items) do
		local text = ItemText(it.itemID, it.need and (it.need - it.short) or 0, it.need)
		if it.short == 0 then
			GameTooltip_AddDisabledLine(GameTooltip, text)
		else
			GameTooltip_AddHighlightLine(GameTooltip, text)
		end
	end
	if step.stop.kind == "buy" then
		GameTooltip_AddNormalLine(GameTooltip, S.ZoneName(step.stop.area))
	else
		for _, m in ipairs(step.mobs) do
			GameTooltip_AddNormalLine(GameTooltip, ("%s%s  ·  %d spawns"):format(m.name,
				(m.level and m.level ~= "") and (" (" .. m.level .. ")") or "", m.spawns or 0))
		end
	end
	local dist = DistanceText(step)
	if dist then GameTooltip_AddNormalLine(GameTooltip, "Distance: " .. dist) end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	GameTooltip_AddInstructionLine(GameTooltip, "Click: waypoint. Right-click: more")
	GameTooltip:Show()
end

local function PlanMenuEntries(root, plan)
	root:CreateButton("Recalculate route from here", function() ns.SafeCall("route", PL.BuildRoute, plan) end)
	root:CreateButton("Open in the planner", function() ns.UI.ShowSaved(plan) end)
	root:CreateButton("Show plan on map", function()
		ns.db.mapPlanID = plan.id
		ns.SafeCall("open map", ns.MapPanel.Open, plan)
	end)
	root:CreateButton("Stop tracking", function() PL.SetTracked(plan.id, false) end)
	PL.AddDeleteEntry(root, plan)
end

local function StepMenu(owner, plan, step)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(("%d. %s"):format(step.index, StepTitle(step.stop)))
		root:CreateButton("Set waypoint", function() GoToStep(plan, step.index) end)
		root:CreateButton("Remove this step", function()
			tremove(plan.route, step.index)
			PL.Changed()
		end)
		root:CreateDivider()
		root:CreateTitle(plan.title)
		PlanMenuEntries(root, plan)
	end)
end

local function PlanMenu(owner, plan)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(plan.title)
		PlanMenuEntries(root, plan)
	end)
end

---------------------------------------------------------------------------
-- Placement
---------------------------------------------------------------------------
local function SavePosition()
	local point, _, _, x, y = frame:GetPoint(1)
	ns.db.trackerPoint = { point, x, y }
end

-- Quest Cartography's route tracker, when it's attached below Blizzard's tracker too: this one
-- then goes below it, so the two never overlap.
local function RouteTracker()
	local qc = rawget(_G, "QuestCartographyTracker")
	local qdb = rawget(_G, "QuestCartographyDB")
	if qc and qc:IsShown() and type(qdb) == "table" and qdb.trackerAttach then return qc end
end

-- Attached: right under Blizzard's tracker (or the route tracker below it), in line with its
-- header and at its scale. Where its content ends: the bottom of its last section (its
-- NineSlice is kept there), just its header while collapsed, or its top while it's hidden.
local ATTACH_GAP = 10
local ATTACH_MARGIN = 10  -- kept free above the bottom edge of the screen
local function AttachPosition(bt, qc)
	if qc then return qc:GetLeft(), qc:GetBottom() and (qc:GetBottom() - ATTACH_GAP) end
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

-- No room below: to the left instead, top-aligned with the frame above
local function SidePosition(bt, qc)
	local anchor = qc or bt.Header or bt
	local left, top = anchor:GetLeft(), anchor:GetTop()
	return left and (left - WIDTH - ATTACH_GAP), top
end

-- Returns, while attached, the height the tracker may use below where it's placed.
local sideBySide = false
local function Place()
	local bt = ns.db.trackerAttach and rawget(_G, "ObjectiveTrackerFrame")
	if bt then
		frame:SetScale(bt:GetEffectiveScale() / UIParent:GetEffectiveScale())
		local qc = RouteTracker()
		local left, top
		if sideBySide then left, top = SidePosition(bt, qc) else left, top = AttachPosition(bt, qc) end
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

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------
local function HeaderMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("Resource Survey")
		root:CreateButton("Open the planner", function() ns.UI.Toggle() end)
		root:CreateButton("Show plan on map", function() ns.SafeCall("open map", ns.MapPanel.Open) end)
		root:CreateButton("Recalculate routes from here", function() SlashCmdList.RESOURCESURVEY("route") end)
		local steps = root:CreateButton("Steps per plan")
		for _, n in ipairs({ 1, 2, 3, 5, 10 }) do
			steps:CreateRadio(tostring(n), function() return ns.db.trackerSteps == n end,
				function()
					ns.db.trackerSteps = n
					TR.Refresh()
				end, n)
		end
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
			ns.Print("tracker hidden. /survey tracker shows it again.")
		end)
	end)
end

local function Build()
	frame = CreateFrame("Frame", "ResourceSurveyTracker", UIParent)
	frame:SetSize(WIDTH, HEADER_H)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:SetFrameStrata("LOW")
	frame:Hide()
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
	header.Text:SetText("Resource Survey")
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
		GameTooltip_SetTitle(GameTooltip, "Resource Survey")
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
end

-- A plan's title line: click opens the plan on the map tab, right-click a menu
local function AcquirePlanHead(i)
	local h = planHeads[i]
	if h then return h end
	h = CreateFrame("Button", nil, body)
	h:SetWidth(WIDTH - 4)
	h:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	h.Title = h:CreateFontString(nil, "ARTWORK", LineFont())
	h.Title:SetPoint("TOPLEFT")
	h.Title:SetWidth(WIDTH - 10)
	h.Title:SetJustifyH("LEFT")
	h.Title:SetWordWrap(false)
	h:SetScript("OnClick", function(self, button)
		if button == "RightButton" then
			PlanMenu(self, self.plan)
		else
			ns.db.mapPlanID = self.plan.id
			ns.SafeCall("open map", ns.MapPanel.Open, self.plan)
		end
	end)
	h:SetScript("OnEnter", function(self)
		self.Title:SetTextColor(Color("HeaderHighlight", HIGHLIGHT_FONT_COLOR))
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip_SetTitle(GameTooltip, self.plan.title)
		GameTooltip_AddInstructionLine(GameTooltip, "Click: show on the map. Right-click: more")
		GameTooltip:Show()
	end)
	h:SetScript("OnLeave", function(self)
		self.Title:SetTextColor(Color("Header", NORMAL_FONT_COLOR))
		GameTooltip_Hide()
	end)
	planHeads[i] = h
	return h
end

-- A step (or the "Not on the route" list): its title, then one line per item
local function AcquireStep(i)
	local b = stepBlocks[i]
	if b then return b end
	b = CreateFrame("Button", nil, body)
	b:SetWidth(WIDTH - 4 - INDENT)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b.lines = {}
	b.Title = b:CreateFontString(nil, "ARTWORK", LineFont())
	b.Title:SetPoint("TOPLEFT")
	b.Title:SetWidth(WIDTH - 10 - INDENT)
	b.Title:SetJustifyH("LEFT")
	b:SetScript("OnClick", function(self, button)
		if not self.step then return end
		if button == "RightButton" then StepMenu(self, self.plan, self.step) else GoToStep(self.plan, self.step.index) end
	end)
	b:SetScript("OnEnter", function(self)
		if not self.step then return end
		self.Title:SetTextColor(Color("NormalHighlight", HIGHLIGHT_FONT_COLOR))
		ShowStepTooltip(self, self.plan, self.step)
	end)
	b:SetScript("OnLeave", function(self)
		if not self.step then return end
		self.Title:SetTextColor(Color("Normal", HIGHLIGHT_FONT_COLOR))
		GameTooltip_Hide()
	end)
	stepBlocks[i] = b
	return b
end

local function AcquireLine(b, i)
	local l = b.lines[i]
	if l then return l end
	l = b:CreateFontString(nil, "ARTWORK", LineFont())
	l:SetJustifyH("LEFT")
	l:SetWidth(WIDTH - 2 * INDENT - 10)
	l.Check = b:CreateTexture(nil, "ARTWORK")
	l.Check:SetAtlas("ui-questtracker-tracker-check", false)
	l.Check:SetSize(12, 12)
	l.Check:SetPoint("TOPRIGHT", l, "TOPLEFT", -1, 0)
	b.lines[i] = l
	return l
end

-- Fills a step block. lines = { { text, r, g, b, done } }. Returns its height.
local function FillStep(b, title, r, g, bl, lines)
	b.Title:SetText(title)
	b.Title:SetTextColor(r, g, bl)
	local y = -(b.Title:GetStringHeight() + LINE_GAP)
	for i, line in ipairs(lines) do
		local l = AcquireLine(b, i)
		l:ClearAllPoints()
		l:SetPoint("TOPLEFT", INDENT, y)
		l:SetText(line[1])
		l:SetTextColor(line[2], line[3], line[4])
		l.Check:SetShown(line[5] or false)
		l:Show()
		y = y - (l:GetStringHeight() + LINE_GAP)
	end
	for i = #lines + 1, #b.lines do
		b.lines[i]:Hide()
		b.lines[i].Check:Hide()
	end
	local h = -y
	b:SetHeight(h)
	return h
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------
-- Lays out every tracked plan; returns the body's height
local function Layout()
	local nh, nsb = 0, 0
	local y = 0
	local nr, ng, nb = Color("Normal", HIGHLIGHT_FONT_COLOR)
	local dr, dg, db = Color("Complete", GRAY_FONT_COLOR)
	local gr, gg, gb = GRAY_FONT_COLOR:GetRGB()
	local maxSteps = ns.db.trackerSteps or 3

	local function Step(plan, step, title, lines)
		nsb = nsb + 1
		local b = AcquireStep(nsb)
		b.plan, b.step = plan, step
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", 4 + INDENT, y)
		local h = FillStep(b, title, nr, ng, nb, lines)
		b:Show()
		y = y - h - STEP_GAP
	end

	for p, plan in ipairs(PL.Tracked()) do
		if p > 1 then y = y - (PLAN_GAP - STEP_GAP) end
		local state = PL.State(plan)
		nh = nh + 1
		local h = AcquirePlanHead(nh)
		h.plan = plan
		h:ClearAllPoints()
		h:SetPoint("TOPLEFT", 4, y)
		h.Title:SetText(PlanTitle(plan, state))
		h.Title:SetTextColor(Color("Header", NORMAL_FONT_COLOR))
		h:SetHeight(h.Title:GetStringHeight())
		h:Show()
		y = y - h:GetHeight() - LINE_GAP

		local missing = {}
		for _, itemID in ipairs(plan.unsourced or {}) do
			local e = state.byItem[itemID]
			if e and (e.short or 0) > 0 then missing[#missing + 1] = e end
		end

		if state.current then
			local shown = 0
			for i = state.current, #state.steps do
				local step = state.steps[i]
				if not step.done then
					if shown >= maxSteps then break end
					shown = shown + 1
					local isCurrent = i == state.current
					local dist = isCurrent and DistanceText(step)
					local lines = {}
					for _, it in ipairs(step.items) do
						local text = ItemText(it.itemID, it.need and (it.need - it.short) or 0, it.need)
						if it.short == 0 then
							lines[#lines + 1] = { text, dr, dg, db, true }
						else
							lines[#lines + 1] = { "- " .. text, nr, ng, nb }
						end
					end
					local mob = isCurrent and step.stop.kind == "farm" and MobText(step)
					if mob then lines[#lines + 1] = { mob, gr, gg, gb } end
					if isCurrent and step.stop.kind == "buy" then lines[#lines + 1] = { S.ZoneName(step.stop.area), gr, gg, gb } end
					Step(plan, step, ("%d. %s%s"):format(i, StepTitle(step.stop), dist and ("  ·  " .. dist) or ""), lines)
				end
			end
		elseif #missing == 0 then
			Step(plan, nil, #state.steps == 0 and "No route yet. Right-click the plan: Recalculate route."
				or "Everything is gathered. Time to craft!", {})
		end

		if #missing > 0 then
			local lines = {}
			for _, e in ipairs(missing) do
				lines[#lines + 1] = { "- " .. ItemText(e.itemID, e.have, e.need), nr, ng, nb }
			end
			Step(plan, nil, "Not on the route (auction house?)", lines)
		end
	end

	for i = nh + 1, #planHeads do planHeads[i]:Hide() end
	for i = nsb + 1, #stepBlocks do stepBlocks[i]:Hide() end
	return -y
end

function TR.Refresh()
	if not frame then return end
	if not (ns.db.showTracker and #PL.Tracked() > 0) then
		frame:Hide()
		return
	end
	frame:Show()
	sideBySide = false
	local room = Place()
	local collapsed = ns.db.trackerCollapsed
	header.Min:SetNormalAtlas(collapsed and "ui-questtrackerbutton-expand-all" or "ui-questtrackerbutton-collapse-all")
	header.Min:SetPushedAtlas(collapsed and "ui-questtrackerbutton-expand-all-pressed" or "ui-questtrackerbutton-collapse-all-pressed")
	local h = 0
	if collapsed then
		for i = 1, #planHeads do planHeads[i]:Hide() end
		for i = 1, #stepBlocks do stepBlocks[i]:Hide() end
	else
		h = Layout()
	end
	body:SetHeight(math.max(1, h))
	body:SetShown(not collapsed)
	local total = HEADER_H + (collapsed and 0 or (4 + h))
	frame:SetHeight(total)
	-- attached and no room below the frame above: go beside it
	if room and total > room then
		sideBySide = true
		Place()
	end
end

-- A refresh in a moment, so bursts of events (bags, item info, layout) redraw once
local pending
local function RefreshSoon()
	if pending then return end
	pending = true
	C_Timer.After(0.2, function()
		pending = false
		ns.SafeCall("tracker", TR.Refresh)
	end)
end
TR.RefreshSoon = RefreshSoon

function TR.SetAttached(on)
	ns.db.trackerAttach = on and true or false
	if frame then
		Place()
		TR.Refresh()
	end
end

-- The attached tracker follows Blizzard's (and Quest Cartography's) as they lay out, collapse,
-- show and hide (post-hooks; the move waits a moment so their layout has settled)
local hookedRoute = false
local function Follow()
	if ns.db.trackerAttach then RefreshSoon() end
end

local function HookRouteTracker()
	local qc = not hookedRoute and rawget(_G, "QuestCartographyTracker")
	if not qc then return end
	hookedRoute = true
	qc:HookScript("OnShow", Follow)
	qc:HookScript("OnHide", Follow)
	qc:HookScript("OnSizeChanged", Follow)
	hooksecurefunc(qc, "SetPoint", Follow)
end

function TR.Status()
	if not frame then return "not built" end
	return ("%s, %s%s, %d steps per plan"):format(ns.db.showTracker and "on" or "off",
		frame:IsShown() and "shown" or "hidden", ns.db.trackerAttach and (", attached" .. (sideBySide and " (beside)" or "")) or "",
		ns.db.trackerSteps or 3)
end

function TR.Init()
	if frame then return end
	Build()
	local bt = rawget(_G, "ObjectiveTrackerFrame")
	if bt then
		bt:HookScript("OnShow", Follow)
		bt:HookScript("OnHide", Follow)
		if bt.Update then hooksecurefunc(bt, "Update", Follow) end
		if bt.SetCollapsed then hooksecurefunc(bt, "SetCollapsed", Follow) end
	end
	HookRouteTracker()
	-- Quest Cartography may build its tracker later (when it's enabled)
	C_Timer.After(3, HookRouteTracker)

	frame:RegisterEvent("BAG_UPDATE_DELAYED")
	frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
	frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
	frame:SetScript("OnEvent", RefreshSoon)
	-- the current step's distance, while you move
	local elapsed = 0
	frame:SetScript("OnUpdate", function(_, dt)
		elapsed = elapsed + dt
		if elapsed < REFRESH_EVERY then return end
		elapsed = 0
		if not ns.db.trackerCollapsed then RefreshSoon() end
	end)
	TR.Refresh()
end
