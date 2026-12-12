local _, ns = ...

-- A "Resource Survey" tab in the world map's side panel, next to the quest log.
-- Forever hides the side panel's tabs, so the Quests tab is shown again to switch back.
-- The panel copies the quest log's layout: a top row (plan picker and settings, where the
-- quest log has its search box and gear) over a scroll frame on the quest log background,
-- holding the plan's header, its steps as numbered cards, and what the route doesn't cover.
local MP = {}
ns.MapPanel = MP
local S, PL = ns.Sources, ns.Plans

local DISPLAY_MODE = "ResourceSurvey"
local ROW_H, ICON = 16, 14
local panel, tab, content
local selectedStep
local cards, rows, texts = {}, {}, {}

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function ItemName(itemID)
	return C_Item.GetItemNameByID(itemID) or ("item " .. itemID)
end

local function DistanceText(step)
	if step.otherContinent then return "other continent" end
	if not step.distance then return "" end
	if step.distance >= 1000 then return ("%.1fk yd"):format(step.distance / 1000) end
	return ("%d yd"):format(step.distance)
end

local function StepTitle(stop)
	if stop.kind == "buy" then return "Buy from " .. (stop.label or "vendor") end
	return "Farm in " .. S.ZoneName(stop.area)
end

-- The plan shown: the one picked last, else the first tracked, else the newest
function MP.Selected()
	local plan = ns.db.mapPlanID and ns.db.plans[ns.db.mapPlanID]
	if plan then return plan end
	return PL.Tracked()[1] or PL.List()[1]
end

function MP.SelectedStep()
	return selectedStep
end

---------------------------------------------------------------------------
-- Opening
---------------------------------------------------------------------------
-- Shows the Resource Survey tab on the plan's current (or a given) step. ResourceSurvey doesn't open or
-- switch the world map itself (from addon code that taints the map's zoom state, and waypoints
-- placed on it then can't be shift-clicked to copy /way): with the map closed it says so.
function MP.Open(plan, stepIndex)
	if plan then ns.db.mapPlanID = plan.id end
	plan = MP.Selected()
	local state = plan and PL.State(plan)
	selectedStep = stepIndex or (state and state.current) or 1
	local step = state and state.steps[selectedStep]
	if not WorldMapFrame:IsShown() then
		local zone = step and step.stop and step.stop.area and S.ZoneName(step.stop.area)
		ns.Print("open your map (" .. (GetBindingKey("TOGGLEWORLDMAP") or "M") .. "): the plan is in its Resource Survey tab"
			.. (zone and (", next step in " .. zone) or "") .. ".")
		return
	end
	if QuestMapFrame_Open then QuestMapFrame_Open(false) end
	if panel and QuestMapFrame.SetDisplayMode then QuestMapFrame:SetDisplayMode(DISPLAY_MODE) end
	MP.Refresh()
	if ns.MapOverlay then ns.MapOverlay.Refresh() end
end

-- Selects a step and shows its spawns (on its zone's map; the map isn't switched from here)
function MP.SelectStep(index, goTo)
	selectedStep = index
	local plan = MP.Selected()
	local stop = plan and plan.route and plan.route[index]
	if ns.MapOverlay and ns.MapOverlay.AreasInfo() == false then ns.MapOverlay.SetAreasHidden(false) end
	if stop and goTo then ns.SetWaypoint(stop.area, stop.x, stop.y, stop.label) end
	MP.Refresh()
	if ns.MapOverlay then ns.MapOverlay.Refresh() end
end

---------------------------------------------------------------------------
-- Pools
---------------------------------------------------------------------------
local function AcquireText(i, font)
	local t = texts[i]
	if not t then
		t = content:CreateFontString(nil, "ARTWORK")
		t:SetJustifyH("LEFT")
		texts[i] = t
	end
	t:SetFontObject(font)
	t:SetTextColor(1, 1, 1)
	t:ClearAllPoints()
	t:Show()
	return t
end

-- An item row inside a card: icon + "16/36 Silk Cloth"
local function AcquireRow(i)
	local r = rows[i]
	if r then return r end
	r = CreateFrame("Frame", nil, content)
	r:SetHeight(ROW_H)
	r.Icon = r:CreateTexture(nil, "ARTWORK")
	r.Icon:SetSize(ICON, ICON)
	r.Icon:SetPoint("LEFT")
	r.Text = r:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	r.Text:SetPoint("LEFT", r.Icon, "RIGHT", 5, 0)
	r.Text:SetPoint("RIGHT")
	r.Text:SetJustifyH("LEFT")
	r.Check = r:CreateTexture(nil, "OVERLAY")
	r.Check:SetAtlas("ui-questtracker-tracker-check", true)
	r.Check:SetPoint("CENTER", r.Icon, "CENTER")
	r:EnableMouse(true)
	r:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetItemByID(self.itemID)
		GameTooltip:Show()
	end)
	r:SetScript("OnLeave", GameTooltip_Hide)
	rows[i] = r
	return r
end

local function AcquireCard(i)
	local c = cards[i]
	if c then return c end
	c = CreateFrame("Button", nil, content)
	c:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	c.Selected = c:CreateTexture(nil, "BACKGROUND")
	c.Selected:SetTexture("Interface\\QuestFrame\\UI-QuestLogTitleHighlight")
	c.Selected:SetBlendMode("ADD")
	c.Selected:SetVertexColor(NORMAL_FONT_COLOR:GetRGB())
	c.Selected:SetAlpha(0.35)
	c.Selected:SetAllPoints()
	c:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestLogTitleHighlight", "ADD")
	c:GetHighlightTexture():SetAlpha(0.2)

	-- step number: its own column, on the title's baseline (a check once the step is done)
	c.Number = c:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	c.Number:SetPoint("TOPLEFT", 6, -7)
	c.Number:SetWidth(18)
	c.Number:SetJustifyH("RIGHT")
	c.Done = c:CreateTexture(nil, "OVERLAY")
	c.Done:SetAtlas("ui-questtracker-tracker-check", true)
	c.Done:SetPoint("RIGHT", c.Number, "RIGHT", 2, 0)

	c.Title = c:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	c.Title:SetPoint("TOPLEFT", c.Number, "TOPRIGHT", 6, 0)
	c.Title:SetPoint("RIGHT", -90, 0)
	c.Title:SetJustifyH("LEFT")
	c.Title:SetWordWrap(false)

	-- waypoint: the map pin button, as in the planner
	if C_Texture.GetAtlasInfo("Waypoint-MapPin-Untracked") then
		c.Go = CreateFrame("Button", nil, c)
		c.Go:SetSize(20, 20)
		c.Go:SetNormalAtlas("Waypoint-MapPin-Untracked")
		c.Go:SetPushedAtlas("Waypoint-MapPin-Tracked")
		c.Go:SetHighlightAtlas("Waypoint-MapPin-Untracked", "ADD")
	else
		c.Go = CreateFrame("Button", nil, c, "UIPanelButtonTemplate")
		c.Go:SetSize(60, 18)
		c.Go:SetText("Go")
	end
	c.Go:SetPoint("TOPRIGHT", -4, -3)
	c.Go:SetScript("OnClick", function(self) MP.SelectStep(self:GetParent().index, true) end)
	c.Go:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, "Set waypoint")
		GameTooltip_AddNormalLine(GameTooltip, "And show this step on the map")
		GameTooltip:Show()
	end)
	c.Go:SetScript("OnLeave", GameTooltip_Hide)

	c.Distance = c:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	c.Distance:SetPoint("RIGHT", c.Go, "LEFT", -4, 0)
	c.Detail = c:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	c.Detail:SetJustifyH("LEFT")
	c.Detail:SetTextColor(GRAY_FONT_COLOR:GetRGB())

	c:SetScript("OnClick", function(self, button)
		if button == "RightButton" then
			local plan = MP.Selected()
			MenuUtil.CreateContextMenu(self, function(_, root)
				root:CreateButton("Set waypoint", function() MP.SelectStep(self.index, true) end)
				root:CreateButton("Remove this step", function()
					tremove(plan.route, self.index)
					selectedStep = nil
					PL.Changed()
				end)
			end)
		else
			MP.SelectStep(self.index)
		end
	end)
	cards[i] = c
	return c
end

---------------------------------------------------------------------------
-- Refresh
---------------------------------------------------------------------------
function MP.Refresh()
	if not (panel and panel:IsShown()) then return end
	local width = content:GetWidth()
	local y = -6
	local nc, nr, nt = 0, 0, 0
	local function Text(text, font, x, gap)
		nt = nt + 1
		local t = AcquireText(nt, font or "GameFontHighlightSmall")
		t:SetPoint("TOPLEFT", x or 8, y)
		t:SetWidth(width - (x or 8) - 8)
		t:SetText(text)
		y = y - t:GetStringHeight() - (gap or 6)
		return t
	end

	-- What's drawn on the map and what's tracked, with a button that clears the marks
	-- (the planner's farm area, WorldGazetteer's Mark on Map pins)
	local function OnTheMap()
		local tracked = {}
		for _, p in ipairs(PL.Tracked()) do tracked[#tracked + 1] = p.title end
		local marks = {}
		local routeAreas = ns.MapOverlay and ns.MapOverlay.AreasInfo()
		if routeAreas then marks[#marks + 1] = "Farm areas: " .. routeAreas .. "'s route" end
		local area = ns.MapOverlay and ns.MapOverlay.PreviewInfo()
		if area then marks[#marks + 1] = "Farm area: " .. area end
		local fdb = rawget(_G, "WorldGazetteer")
		local pins = fdb and fdb.MapMarks and fdb.MapMarks()
		if pins then marks[#marks + 1] = "World Gazetteer pins: " .. pins end
		Text("On the map", "GameFontNormal", 8, 4)
		Text("Tracking: " .. (#tracked > 0 and table.concat(tracked, ", ") or "no plans"), "GameFontHighlightSmall", 12, 3)
		for _, m in ipairs(marks) do Text(m, "GameFontHighlightSmall", 12, 3) end
		if routeAreas == false then Text("Farm areas: hidden", "GameFontDisableSmall", 12, 3) end
		local b = panel.ClearMarks
		-- with nothing left to clear but hidden route areas, the button brings them back
		b.restore = #marks == 0 and routeAreas == false
		b:SetText(b.restore and "Show farm areas" or "Clear map marks")
		b:SetWidth(b:GetTextWidth() + 30)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", 10, y - 2)
		b:SetEnabled(#marks > 0 or b.restore)
		b:Show()
		y = y - 32
	end

	local plan = MP.Selected()
	panel.Header:SetShown(plan ~= nil)
	if not plan then
		panel.Picker:SetDefaultText("No plans")
		y = -10
		Text("No plans yet.", "GameFontNormalLarge")
		Text("Type /survey and an item, or /survey recipe with a recipe open in your profession window. "
			.. "Then press Save Plan in the planner, and the route shows up here and on the map.", "GameFontHighlight")
		y = y - 6
		OnTheMap()
		for i = nc + 1, #cards do cards[i]:Hide() end
		for i = nr + 1, #rows do rows[i]:Hide() end
		for i = nt + 1, #texts do texts[i]:Hide() end
		content:SetHeight(-y)
		return
	end

	local state = PL.State(plan)
	if not selectedStep or not state.steps[selectedStep] then selectedStep = state.current or 1 end
	if panel.Picker.GenerateMenu then panel.Picker:GenerateMenu() end  -- show the plan picked from elsewhere

	-- header: icon, title, progress
	local h = panel.Header
	h.Icon:SetTexture(PL.Icon(plan))
	h.Title:SetText(plan.title)
	local stepsLeft = 0
	for _, step in ipairs(state.steps) do
		if not step.done then stepsLeft = stepsLeft + 1 end
	end
	h.Sub:SetText(("%d of %d reagents ready  ·  %d of %d steps left"):format(state.ready, state.total, stepsLeft, #state.steps))
	h.Bar:SetMinMaxValues(0, math.max(1, state.total))
	h.Bar:SetValue(state.ready)
	h.Bar.Text:SetText(("%d / %d"):format(state.ready, state.total))
	local recipe = PL.IsRecipe(plan)
	h.AmountLabel:SetText(recipe and "Crafts" or "Amount")
	h.syncing = true
	h.Amount:SetMinMaxValues(recipe and 1 or 0, ns.MAX_COUNT)
	if h.Delete.armedFor and h.Delete.armedFor ~= plan.id then h.Delete.Disarm(h.Delete) end
	if not h.Amount:HasFocus() then h.Amount:SetValue(plan.count or (recipe and 1 or 0)) end
	h.syncing = false
	y = y - h:GetHeight() - 6
	OnTheMap()

	-- materials: the recipe's reagents, with the base materials of crafted ones indented under them
	Text("Materials", "GameFontNormal", 8, 4)
	for _, e in ipairs(state.entries) do
		if e.need then
			nr = nr + 1
			local r = AcquireRow(nr)
			r.itemID = e.itemID
			r:SetParent(content)
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", 10 + e.depth * 16, y)
			r:SetPoint("RIGHT", content, "RIGHT", -8, 0)
			r.Icon:SetTexture(C_Item.GetItemIconByID(e.itemID))
			local got = (e.short or 0) == 0
			r.Icon:SetDesaturated(got)
			r.Check:SetShown(got)
			local text = ("%d/%d  %s"):format(math.min(e.have, e.need), e.need, ItemName(e.itemID))
			if e.crafts then
				text = text .. GRAY_FONT_COLOR:WrapTextInColorCode(("  craft %d (%s)"):format(e.crafts * e.craft.count,
					ns.Planner.SkillName(e.craft.skill)))
			elseif e.converted > 0 then
				text = text .. GRAY_FONT_COLOR:WrapTextInColorCode(("  %d by converting"):format(e.converted))
			end
			r.Text:SetText(text)
			r.Text:SetFontObject(got and "GameFontDisableSmall" or "GameFontHighlightSmall")
			r:Show()
			y = y - ROW_H - 1
		end
	end
	y = y - 8
	Text("Route", "GameFontNormal", 8, 4)

	if #state.steps == 0 then
		Text("No route yet. Use Recalculate route in the settings menu (gear).", "GameFontHighlight")
	elseif not state.current then
		Text("Everything is gathered. Time to craft " .. plan.title .. "!", "GameFontNormal")
	end

	-- steps
	for i, step in ipairs(state.steps) do
		nc = nc + 1
		local c = AcquireCard(nc)
		c.index = i
		c:ClearAllPoints()
		c:SetPoint("TOPLEFT", 2, y)
		c:SetWidth(width - 4)
		local isCurrent = i == state.current
		c.Number:SetText(i .. ".")
		c.Number:SetFontObject(isCurrent and "GameFontHighlight" or "GameFontNormal")
		c.Number:SetShown(not step.done)
		c.Done:SetShown(step.done)
		c.Title:SetText(StepTitle(step.stop))
		c.Title:SetFontObject(step.done and "GameFontDisable" or (isCurrent and "GameFontHighlight" or "GameFontNormal"))
		c.Distance:SetText(step.done and "" or DistanceText(step))
		c.Selected:SetShown(i == selectedStep)

		local cy = -26
		for _, it in ipairs(step.items) do
			nr = nr + 1
			local r = AcquireRow(nr)
			r.itemID = it.itemID
			r:SetParent(c)
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", c, "TOPLEFT", 30, cy)
			r:SetPoint("RIGHT", c, "RIGHT", -8, 0)
			r.Icon:SetTexture(C_Item.GetItemIconByID(it.itemID))
			local got = it.short == 0
			r.Icon:SetDesaturated(got)
			r.Check:SetShown(got)
			if it.need then
				local have = math.min(it.need, it.need - it.short)
				r.Text:SetText(("%d/%d  %s"):format(have, it.need, ItemName(it.itemID)))
			else
				r.Text:SetText(ItemName(it.itemID))
			end
			r.Text:SetFontObject(got and "GameFontDisableSmall" or "GameFontHighlightSmall")
			r:Show()
			cy = cy - ROW_H
		end

		local detail
		if step.stop.kind == "buy" then
			detail = S.ZoneName(step.stop.area)
		elseif step.mobs[1] then
			local m = step.mobs[1]
			detail = ("%s%s  ·  %d spawns  ·  ~%.1f per clear"):format(m.name,
				(m.level and m.level ~= "") and (" (" .. m.level .. ")") or "", m.spawns or 0, step.perClear)
		end
		c.Detail:ClearAllPoints()
		c.Detail:SetPoint("TOPLEFT", c, "TOPLEFT", 30, cy - 2)
		c.Detail:SetPoint("RIGHT", c, "RIGHT", -8, 0)
		c.Detail:SetText(detail or "")
		cy = cy - (detail and (c.Detail:GetStringHeight() + 2) or 0)
		c.Go:SetShown(not step.done and PL.StopMap(step.stop) ~= nil)
		c:SetHeight(-cy + 8)
		c:Show()
		y = y - c:GetHeight() - 4
	end

	-- what the route doesn't cover
	local missing = {}
	for _, itemID in ipairs(plan.unsourced or {}) do
		local e = state.byItem[itemID]
		if e and (e.short or 0) > 0 then missing[#missing + 1] = e end
	end
	if #missing > 0 then
		y = y - 6
		Text("Not on the route", "GameFontNormal")
		for _, e in ipairs(missing) do
			nr = nr + 1
			local r = AcquireRow(nr)
			r.itemID = e.itemID
			r:SetParent(content)
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", 10, y)
			r:SetPoint("RIGHT", content, "RIGHT", -8, 0)
			r.Icon:SetTexture(C_Item.GetItemIconByID(e.itemID))
			r.Icon:SetDesaturated(false)
			r.Check:Hide()
			local price = ns.Planner.AuctionPrice(e.itemID)
			r.Text:SetText(("%d/%d  %s  ·  %s"):format(math.min(e.have, e.need), e.need, ItemName(e.itemID),
				price and ("Auction " .. C_CurrencyInfo.GetCoinTextureString(price)) or "no farm source known"))
			r.Text:SetFontObject("GameFontHighlightSmall")
			r:Show()
			y = y - ROW_H - 2
		end
	end

	for i = nc + 1, #cards do cards[i]:Hide() end
	for i = nr + 1, #rows do rows[i]:Hide() end
	for i = nt + 1, #texts do texts[i]:Hide() end
	content:SetHeight(math.max(1, -y + 8))
end

---------------------------------------------------------------------------
-- Building the tab and panel
---------------------------------------------------------------------------
local function BuildHeader()
	local h = CreateFrame("Frame", nil, content)
	h:SetHeight(98)
	h:SetPoint("TOPLEFT", 6, -6)
	h:SetPoint("RIGHT", content, "RIGHT", -6, 0)
	h.Icon = h:CreateTexture(nil, "ARTWORK")
	h.Icon:SetSize(36, 36)
	h.Icon:SetPoint("TOPLEFT", 2, -2)
	local mask = h:CreateMaskTexture()
	mask:SetAtlas("UI-HUD-ActionBar-IconFrame-Mask", false)
	mask:SetAllPoints(h.Icon)
	h.Icon:AddMaskTexture(mask)
	h.Frame = h:CreateTexture(nil, "OVERLAY")
	h.Frame:SetAtlas("UI-HUD-ActionBar-IconFrame")
	h.Frame:SetPoint("TOPLEFT", h.Icon, "TOPLEFT")
	h.Frame:SetSize(36 * 46 / 45, 36)
	h.Title = h:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	h.Title:SetPoint("TOPLEFT", h.Icon, "TOPRIGHT", 8, -1)
	h.Title:SetPoint("RIGHT")
	h.Title:SetJustifyH("LEFT")
	h.Title:SetWordWrap(false)
	h.Sub = h:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	h.Sub:SetPoint("TOPLEFT", h.Title, "BOTTOMLEFT", 0, -3)
	h.Sub:SetPoint("RIGHT")
	h.Sub:SetJustifyH("LEFT")

	-- progress: the classic status bar art the skill and reputation bars use
	local bar = CreateFrame("StatusBar", nil, h)
	bar:SetPoint("TOPLEFT", h.Icon, "BOTTOMLEFT", 2, -8)
	bar:SetPoint("RIGHT", -2, 0)
	bar:SetHeight(16)
	bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	bar:SetStatusBarColor(0.26, 0.42, 1)
	local bg = bar:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0, 0, 0, 0.5)
	local ok, border = pcall(CreateFrame, "Frame", nil, bar, "TooltipBorderBackdropTemplate")
	if ok and border then
		border:SetPoint("TOPLEFT", -3, 3)
		border:SetPoint("BOTTOMRIGHT", 3, -3)
	end
	bar.Text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	bar.Text:SetPoint("CENTER", 0, 0)
	h.Bar = bar

	-- amount: the planner's spinner (the profession window's craft count box)
	h.AmountLabel = h:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	h.AmountLabel:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -14)
	local amount = CreateFrame("EditBox", nil, h, "NumericInputSpinnerTemplate")
	amount:SetPoint("LEFT", h.AmountLabel, "RIGHT", 34, 0)
	amount.clampIfInputExceedsRange = true
	amount:SetOnValueChangedCallback(function(_, value)
		local plan = MP.Selected()
		if h.syncing or not plan then return end
		PL.SetCount(plan, value)
		MP.Refresh()
		if ns.Tracker then ns.Tracker.RefreshSoon() end
	end)
	amount:HookScript("OnEnter", function(self)
		local plan = MP.Selected()
		if not plan then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if PL.IsRecipe(plan) then
			GameTooltip_SetTitle(GameTooltip, "Crafts")
			GameTooltip_AddNormalLine(GameTooltip, "How many times you want to craft " .. plan.title .. ". Reagent counts and the route follow it.", true)
		else
			GameTooltip_SetTitle(GameTooltip, "Amount")
			GameTooltip_AddNormalLine(GameTooltip, "How many " .. plan.title .. " you want to have (bags and bank count). 0: no target.", true)
		end
		GameTooltip:Show()
	end)
	amount:HookScript("OnLeave", GameTooltip_Hide)
	h.Amount = amount

	h.Delete = CreateFrame("Button", nil, h, "UIPanelButtonTemplate")
	h.Delete:SetText(DELETE .. " Plan")
	h.Delete:SetSize(h.Delete:GetTextWidth() + 30, 22)
	h.Delete:SetPoint("RIGHT", h, "RIGHT", -2, 0)
	h.Delete:SetPoint("TOP", amount, "TOP", 0, 2)
	-- two clicks: the first arms it for a few seconds (no StaticPopup, see Plans.AddDeleteEntry)
	local function Disarm(b)
		b.armedFor = nil
		if b.timer then b.timer:Cancel() end
		b.timer = nil
		b:SetText(DELETE .. " Plan")
	end
	h.Delete.Disarm = Disarm
	h.Delete:SetScript("OnClick", function(self)
		local plan = MP.Selected()
		if not plan then return end
		if self.armedFor == plan.id then
			Disarm(self)
			PL.Delete(plan.id)
			return
		end
		self.armedFor = plan.id
		self:SetText("Click to Confirm")
		if self.timer then self.timer:Cancel() end
		self.timer = C_Timer.NewTimer(3, function() Disarm(self) end)
	end)
	h.Delete:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, "Delete this plan")
		GameTooltip_AddNormalLine(GameTooltip, "Removes the plan and its route. Click twice to confirm.", true)
		GameTooltip:Show()
	end)
	h.Delete:SetScript("OnLeave", GameTooltip_Hide)
	return h
end

local function BuildMenus()
	panel.Picker = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
	panel.Picker:SetPoint("TOPLEFT", 6, -3)
	panel.Picker:SetPoint("RIGHT", panel, "RIGHT", -36, 0)
	panel.Picker:SetupMenu(function(_, root)
		local list = PL.List()
		for _, p in ipairs(list) do
			root:CreateRadio(p.title .. (p.tracked and "" or "  (not tracked)"),
				function() return MP.Selected() == p end,
				function()
					ns.db.mapPlanID = p.id
					selectedStep = nil
					MP.Refresh()
					if ns.MapOverlay then ns.MapOverlay.Refresh() end
				end)
		end
		if #list == 0 then root:CreateTitle("No plans yet") end
	end)

	panel.Gear = CreateFrame("DropdownButton", nil, panel, "UIPanelIconDropdownButtonTemplate")
	panel.Gear:SetPoint("LEFT", panel.Picker, "RIGHT", 4, 0)
	panel.Gear:SetupMenu(function(_, root)
		local plan = MP.Selected()
		if plan then
			root:CreateButton("Recalculate route from here", function() ns.SafeCall("route", PL.BuildRoute, plan) end)
			root:CreateButton("Open in Resource Survey", function() ns.UI.ShowSaved(plan) end)
			root:CreateCheckbox("Track this plan",
				function() return plan.tracked end,
				function() PL.SetTracked(plan.id, not plan.tracked) end)
			PL.AddDeleteEntry(root, plan)
			root:CreateDivider()
		end
		root:CreateCheckbox("Show farm areas on the map",
			function() return ns.db.showFarmAreas end,
			function()
				ns.db.showFarmAreas = not ns.db.showFarmAreas
				if ns.MapOverlay then ns.MapOverlay.Refresh() end
			end)
		root:CreateCheckbox("Show farm spawns on the minimap",
			function() return ns.db.minimapSpawns end,
			function()
				ns.db.minimapSpawns = not ns.db.minimapSpawns
				if ns.MapOverlay then ns.MapOverlay.Refresh() end
			end)
		root:CreateCheckbox("Show the next step on the minimap",
			function() return ns.db.minimapStep end,
			function()
				ns.db.minimapStep = not ns.db.minimapStep
				if ns.MapOverlay then ns.MapOverlay.Refresh() end
			end)
		root:CreateCheckbox("Draw route on the map",
			function() return ns.db.showRouteOnMap end,
			function()
				ns.db.showRouteOnMap = not ns.db.showRouteOnMap
				if ns.MapOverlay then ns.MapOverlay.Refresh() end
			end)
	end)
end

function MP.Init()
	if panel or not ns.db.mapTab then return end
	local qmf = rawget(_G, "QuestMapFrame")
	if not (qmf and qmf.TabButtons and qmf.ContentFrames and qmf.SetDisplayMode and qmf.ContentsAnchor and qmf.QuestsTab) then
		ns.Log("map side panel not found; no Resource Survey tab")
		return
	end

	-- the tab (QuestLogTabButtonTemplate puts itself in qmf.TabButtons)
	tab = CreateFrame("Frame", nil, qmf, "QuestLogTabButtonTemplate")
	tab.displayMode = DISPLAY_MODE
	tab.tooltipText = "Resource Survey"
	tab:SetPoint("TOP", qmf.QuestsTab, "BOTTOM", 0, -3)
	tab.Icon:SetTexture("Interface\\AddOns\\ResourceSurvey\\Media\\Icon")
	tab.Icon:SetSize(24, 24)
	tab.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	hooksecurefunc(tab, "SetChecked", function(self, checked) self.Icon:SetDesaturated(not checked) end)
	tab:SetCustomOnMouseUpHandler(function(_, button, upInside)
		if button == "LeftButton" and upInside then qmf:SetDisplayMode(DISPLAY_MODE) end
	end)
	tab:SetChecked(false)
	local function ShowTabs()
		qmf.QuestsTab:Show()
		tab:Show()
	end
	hooksecurefunc(qmf, "ValidateTabs", ShowTabs)
	ShowTabs()

	-- the panel (a content frame, shown by SetDisplayMode like the quest list)
	panel = CreateFrame("Frame", "ResourceSurveyMapPanel", qmf)
	panel.displayMode = DISPLAY_MODE
	panel:SetPoint("TOPLEFT", qmf.ContentsAnchor, "TOPLEFT")
	panel:SetPoint("BOTTOMRIGHT", qmf.ContentsAnchor, "BOTTOMRIGHT", -22, 0)
	panel:Hide()
	tinsert(qmf.ContentFrames, panel)

	local scroll = CreateFrame("ScrollFrame", nil, panel, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 0, -29)
	scroll:SetPoint("BOTTOMRIGHT")
	local bg = scroll:CreateTexture(nil, "BACKGROUND")
	-- stretched to the scroll frame, as the map legend does (at atlas size it hangs below the map)
	bg:SetAtlas("QuestLog-main-background", false)
	bg:SetPoint("TOPLEFT")
	bg:SetPoint("BOTTOMRIGHT")
	content = CreateFrame("Frame", nil, scroll)
	content:SetSize(math.max(200, (qmf:GetWidth() or 290) - 30), 1)
	scroll:SetScrollChild(content)
	scroll:HookScript("OnSizeChanged", function(self, w)
		if w and w > 0 then content:SetWidth(w) end
		MP.Refresh()
	end)
	panel.Scroll = scroll

	BuildMenus()
	panel.Header = BuildHeader()
	panel.ClearMarks = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
	panel.ClearMarks:SetText("Clear map marks")
	panel.ClearMarks:SetSize(panel.ClearMarks:GetTextWidth() + 30, 22)
	panel.ClearMarks:SetScript("OnClick", function(self)
		if self.restore then
			ns.MapOverlay.SetAreasHidden(false)
		else
			ns.MapOverlay.SetAreasHidden(true)
			ns.MapOverlay.ClearPreview()
			local fdb = rawget(_G, "WorldGazetteer")
			if fdb and fdb.ClearMapMarks then fdb.ClearMapMarks() end
		end
		MP.Refresh()
	end)
	panel.ClearMarks:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if self.restore then
			GameTooltip_SetTitle(GameTooltip, "Show farm areas")
			GameTooltip_AddNormalLine(GameTooltip, "Draws your plan's farm areas on the map again.", true)
		else
			GameTooltip_SetTitle(GameTooltip, "Clear map marks")
			GameTooltip_AddNormalLine(GameTooltip, "Removes the red farm areas (your plan's route steps and the planner's), "
				.. "and World Gazetteer's Mark on Map pins. The route line and numbered steps stay. "
				.. "Selecting a step shows its farm areas again.", true)
		end
		GameTooltip:Show()
	end)
	panel.ClearMarks:SetScript("OnLeave", GameTooltip_Hide)

	panel:SetScript("OnShow", MP.Refresh)
	local pending
	panel:RegisterEvent("BAG_UPDATE_DELAYED")
	panel:RegisterEvent("GET_ITEM_INFO_RECEIVED")
	panel:SetScript("OnEvent", function()
		if pending then return end
		pending = true
		C_Timer.After(0.3, function()
			pending = false
			MP.Refresh()
			if ns.MapOverlay then ns.MapOverlay.Refresh() end
		end)
	end)
	ns.Log("map panel added")
end
