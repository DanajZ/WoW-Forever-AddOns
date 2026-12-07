local _, ns = ...

-- The database window, laid out like the Auction House: a tab per kind along the bottom, the
-- search bar on top (search box, filter dropdown with its reset button), the category tree on
-- the left and the results table or a detail page on the right, with back/forward history.
local UI = {}
ns.UI = UI

local U, Kinds, Query = ns.UIUtil, ns.Kinds, ns.Query

local FRAME_W, FRAME_H = 800, 538           -- AuctionHouseFrame
local CATEGORIES_W = 168
local SEARCH_DELAY = 0.25
local CATEGORY_H = 20

local frame
local current = { kind = "item" }           -- the tab, and the page shown (nil: the results)
local history, at = {}, 0
local states = {}                           -- per kind: text, category, extra (filters from a link)

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
local function State(kind)
	local st = states[kind]
	if not st then
		local db = ns.db or {}
		db.filters = db.filters or {}
		db.sorts = db.sorts or {}
		db.filters[kind] = type(db.filters[kind]) == "table" and db.filters[kind] or {}
		db.sorts[kind] = type(db.sorts[kind]) == "table" and db.sorts[kind] or {}
		st = { text = "", filters = db.filters[kind], sort = db.sorts[kind] }
		states[kind] = st
	end
	return st
end

-- Sets the search box without it counting as typing
local settingText
local function SetSearchText(text)
	settingText = true
	frame.searchBox:SetText(text or "")
	settingText = false
end

local function Merge(into, from)
	for k, v in pairs(from or {}) do into[k] = v end
	return into
end

-- The query for a kind: category, then the filter dropdown, then extra filters, then the search box
local function Spec(kind)
	local st = State(kind)
	local spec, problems = Query.Parse(st.text, kind)
	local filters = Merge({}, ns.Categories.Filters(kind, st.category))
	Merge(filters, st.filters)
	Merge(filters, st.extra)
	Merge(filters, spec.filters)
	spec.filters = filters
	spec.kind = kind
	spec.sort, spec.desc, spec.sortKey = ns.Results.SortSpec(kind, st.sort.key, st.sort.desc)
	return spec, problems
end

---------------------------------------------------------------------------
-- Showing results / pages
---------------------------------------------------------------------------
local RefreshCategories, UpdateNav

local function SetFooter(text)
	frame.Footer:SetText(text or "")
end

local function ShowResults(keepScroll)
	local kind = current.kind
	local st = State(kind)
	local spec, problems = Spec(kind)
	local started = debugprofilestop()
	local result, err = Query.Run(spec)
	local ms = debugprofilestop() - started
	frame.Page:Hide()
	frame.Results:Show()
	if not result then
		ns.Results.Show({ kind = kind, index = { ids = {}, names = {} }, positions = {}, total = 0 }, nil, nil, err)
		SetFooter(err)
		return
	end
	ns.Results.Show(result, st.sort.key, st.sort.desc, nil, keepScroll)
	local parts = { ("%s %s"):format(BreakUpLargeNumbers(result.total), Kinds[kind].label:lower()) }
	if st.category then parts[#parts + 1] = ns.Categories.Path(kind, st.category) end
	if st.extraLabel then parts[#parts + 1] = st.extraLabel end
	if #problems > 0 then parts[#parts + 1] = RED_FONT_COLOR:WrapTextInColorCode(table.concat(problems, "; ")) end
	SetFooter(table.concat(parts, "   ·   "))
	ns.lastQueryMs = ms
end

local function ShowCurrent(keepScroll)
	if not frame then return end
	UpdateNav()
	RefreshCategories()
	if current.id then
		frame.Results:Hide()
		frame.Page:Show()
		ns.SafeCall("page", ns.Pages.Show, current.kind, current.id)
		SetFooter(Kinds[current.kind].one .. " " .. current.id)
	else
		ns.SafeCall("results", ShowResults, keepScroll)
	end
end

-- Adds a history step (dropping anything forward of here) and shows it
local function Go(kind, id)
	for i = #history, at + 1, -1 do history[i] = nil end
	local top = history[at]
	if not (top and top.kind == kind and top.id == id) then
		history[#history + 1] = { kind = kind, id = id }
		if #history > 100 then table.remove(history, 1) end
		at = #history
	end
	current.kind, current.id = kind, id
	ShowCurrent()
end

local function Step(delta)
	local target = history[at + delta]
	if not target then return end
	at = at + delta
	current.kind, current.id = target.kind, target.id
	ShowCurrent(true)
end

---------------------------------------------------------------------------
-- Tabs
---------------------------------------------------------------------------
local function SelectTabFor(kind)
	for i, key in ipairs(Kinds.order) do
		if key == kind then PanelTemplates_SetTab(frame, i) end
	end
	if frame.searchBox:GetText() ~= State(kind).text then SetSearchText(State(kind).text) end
	if ns.db then ns.db.lastKind = kind end
end

UpdateNav = function()
	SelectTabFor(current.kind)
	frame.BackButton:SetEnabled(at > 1)
	frame.ForwardButton:SetEnabled(at < #history)
	frame.FilterButton:ValidateResetState()
end

---------------------------------------------------------------------------
-- Category list (the Auction House's category buttons, three levels)
---------------------------------------------------------------------------
local function SetupCategoryButton(button, depth, selected)
	if not button.ready then
		button:SetSize(132, 21)
		button.Lines = button:CreateTexture(nil, "BACKGROUND")
		U.SetAtlas(button.Lines, "auctionhouse-nav-button-tertiary-filterline", nil, true)
		button.Lines:SetPoint("LEFT", 18, 3)
		button.NormalTexture = button:CreateTexture(nil, "BACKGROUND")
		button.HighlightTexture = button:CreateTexture(nil, "BORDER")
		button.HighlightTexture:Hide()
		button.SelectedTexture = button:CreateTexture(nil, "ARTWORK")
		button.SelectedTexture:SetBlendMode("ADD")
		button.Text = button:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
		button.Text:SetJustifyH("LEFT")
		button.Text:SetPoint("RIGHT", -4, 0)
		button.Text:SetWordWrap(false)
		button.Text:SetShadowOffset(1, -1)
		button:SetScript("OnEnter", function(self)
			self.HighlightTexture:Show()
			if self.Text:IsTruncated() then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetText(self.Text:GetText())
				GameTooltip:Show()
			end
		end)
		button:SetScript("OnLeave", function(self)
			self.HighlightTexture:Hide()
			GameTooltip_Hide()
		end)
		button.ready = true
	end
	-- sizes and atlases from AuctionHouseFilterButton_SetUp (Mainline)
	local n, s, h = button.NormalTexture, button.SelectedTexture, button.HighlightTexture
	n:ClearAllPoints()
	s:ClearAllPoints()
	h:ClearAllPoints()
	if depth == 1 then
		button.Text:SetFontObject("GameFontNormalSmall")
		U.SetAtlas(n, "auctionhouse-nav-button")
		n:SetSize(136, 32)
		n:SetPoint("TOPLEFT", -2, 0)
		n:SetAlpha(1)
		U.SetAtlas(s, "auctionhouse-nav-button-select")
		s:SetSize(132, 21)
		s:SetPoint("LEFT")
		U.SetAtlas(h, "auctionhouse-nav-button-highlight")
		h:SetSize(132, 21)
		h:SetPoint("LEFT")
		h:SetBlendMode("BLEND")
		button.Text:SetPoint("LEFT", 8, 0)
		button.Lines:Hide()
	elseif depth == 2 then
		button.Text:SetFontObject("GameFontHighlightSmall")
		U.SetAtlas(n, "auctionhouse-nav-button-secondary")
		n:SetSize(133, 32)
		n:SetPoint("TOPLEFT", 1, 0)
		n:SetAlpha(1)
		U.SetAtlas(s, "auctionhouse-nav-button-secondary-select")
		s:SetSize(122, 21)
		s:SetPoint("TOPLEFT", 10, 0)
		U.SetAtlas(h, "auctionhouse-nav-button-secondary-highlight")
		h:SetSize(122, 21)
		h:SetPoint("TOPLEFT", 10, 0)
		h:SetBlendMode("BLEND")
		button.Text:SetPoint("LEFT", 18, 0)
		button.Lines:Hide()
	else
		button.Text:SetFontObject("GameFontHighlightSmall")
		n:SetPoint("TOPLEFT", 10, 0)
		n:SetAlpha(0)
		U.SetAtlas(s, "auctionhouse-ui-row-select")
		s:SetSize(116, 18)
		s:SetPoint("TOPRIGHT", 0, -2)
		U.SetAtlas(h, "auctionhouse-ui-row-highlight")
		h:SetSize(116, 18)
		h:SetPoint("TOPRIGHT", 0, -2)
		h:SetBlendMode("ADD")
		button.Text:SetPoint("LEFT", 26, 0)
		button.Lines:Show()
	end
	s:SetShown(selected)
end

local function CategoryClick(button)
	local kind = current.kind
	local st = State(kind)
	local node = button.node
	if st.category == node.id then
		-- clicking the open category again closes it, back to its parent (or everything)
		st.category = node.parent and node.parent.id or nil
	else
		st.category = node.id
	end
	PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	Go(kind, nil)
end

local function InitCategory(button, data)
	SetupCategoryButton(button, data.depth, data.selected)
	button.node = data.node
	button.Text:SetText(data.node.name)
	button:SetScript("OnClick", CategoryClick)
end

RefreshCategories = function()
	local kind = current.kind
	local st = State(kind)
	local list = {}
	for _, v in ipairs(ns.Categories.Visible(kind, st.category)) do
		list[#list + 1] = { node = v.node, depth = v.depth, selected = v.node.id == st.category }
	end
	frame.Categories.ScrollBox:SetDataProvider(CreateDataProvider(list), ScrollBoxConstants and ScrollBoxConstants.RetainScrollPosition or nil)
	frame.Categories.Empty:SetShown(#list == 0)
end

local function BuildCategories()
	local c = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
	c:SetWidth(CATEGORIES_W)
	c.Background = c:CreateTexture(nil, "BACKGROUND")
	c.Background:SetPoint("TOPLEFT", 3, -3)
	c.Background:SetPoint("BOTTOMRIGHT", -3, 3)
	U.SetAtlas(c.Background, "auctionhouse-background-categories", "Interface\\QuestFrame\\UI-TextBackground-BackdropBackground")
	c.ScrollBox = CreateFrame("Frame", nil, c, "WowScrollBoxList")
	c.ScrollBox:SetPoint("TOPLEFT", 3, -6)
	c.ScrollBox:SetPoint("BOTTOMRIGHT", -25, 2)
	c.ScrollBar = CreateFrame("EventFrame", nil, c, "MinimalScrollBar")
	c.ScrollBar:SetPoint("TOPLEFT", c.ScrollBox, "TOPRIGHT", 6, 0)
	c.ScrollBar:SetPoint("BOTTOMLEFT", c.ScrollBox, "BOTTOMRIGHT", 6, 4)
	local view = CreateScrollBoxListLinearView()
	view:SetElementExtent(CATEGORY_H)
	view:SetElementInitializer("Button", function(button, data) ns.SafeCall("category", InitCategory, button, data) end)
	ScrollUtil.InitScrollBoxListWithScrollBar(c.ScrollBox, c.ScrollBar, view)
	c.Empty = c:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	c.Empty:SetPoint("TOP", 0, -20)
	c.Empty:SetText("No categories")
	return c
end

---------------------------------------------------------------------------
-- Filter dropdown (the Auction House filter button: ranges on top, then a submenu per filter)
---------------------------------------------------------------------------
local refreshTimer
local function RefreshSoon()
	if refreshTimer then refreshTimer:Cancel() end
	refreshTimer = C_Timer.NewTimer(SEARCH_DELAY, function()
		refreshTimer = nil
		if frame and frame:IsShown() then
			if current.id then Go(current.kind, nil) else ShowCurrent() end
			frame.FilterButton:ValidateResetState()
		end
	end)
end

local function ToggleValue(filters, key, value)
	filters[key] = filters[key] or {}
	filters[key][value] = not filters[key][value] or nil
	if not next(filters[key]) then filters[key] = nil end
	RefreshSoon()
end

local function AddValueCheckboxes(parent, filters, filter, values)
	for _, v in ipairs(values) do
		parent:CreateCheckbox(v.label,
			function() return filters[filter.key] and filters[filter.key][v.value] or false end,
			function() ToggleValue(filters, filter.key, v.value) end)
	end
end

local function ZoneSubmenu(parent, filters, filter)
	local zones = ns.Index.Get("Zone")
	if not zones then return end
	local groups = {}
	for _, root in ipairs(ns.Categories.Tree("zone")) do groups[#groups + 1] = root end
	for _, g in ipairs(groups) do
		local sub = parent:CreateButton(g.name)
		local list = {}
		for i = 1, zones.n do
			local ok = true
			for key, set in pairs(g.filters) do
				if not set[zones:Value(i, key)] then ok = false end
			end
			if ok then list[#list + 1] = { value = zones.ids[i], label = zones.names[i] } end
		end
		table.sort(list, function(a, b) return a.label < b.label end)
		if sub.SetScrollMode then sub:SetScrollMode(400) end
		AddValueCheckboxes(sub, filters, filter, list)
	end
end

local function SetupFilterMenu(_, root)
	root:SetTag("MENU_WORLDGAZETTEER_FILTER")
	local kind = current.kind
	local filters = State(kind).filters
	local def = Kinds[kind]
	for _, f in ipairs(def.filters) do
		if f.type == "range" or f.type == "overlap" then
			root:CreateTitle(f.label)
			local range = root:CreateTemplate("LevelRangeFrameTemplate")
			range:AddInitializer(function(rangeFrame)
				-- menu frames are recycled: drop the last menu's callback before filling the boxes
				rangeFrame:SetLevelRangeChangedCallback(nil)
				rangeFrame:Reset()
				local v = filters[f.key]
				if v and v[1] then rangeFrame:SetMinLevel(v[1]) end
				if v and v[2] then rangeFrame:SetMaxLevel(v[2]) end
				rangeFrame:SetLevelRangeChangedCallback(function(lo, hi)
					if lo > 0 or hi > 0 then
						filters[f.key] = { lo > 0 and lo or nil, hi > 0 and hi or nil }
					else
						filters[f.key] = nil
					end
					RefreshSoon()
				end)
			end)
		end
	end
	for _, f in ipairs(def.filters) do
		if f.type ~= "range" and f.type ~= "overlap" then
			local sub = root:CreateButton(f.label)
			if f.type == "zone" then
				ZoneSubmenu(sub, filters, f)
			elseif f.type == "subclass" then
				local byClass = {}
				for _, v in ipairs(f.values()) do
					local class = math.floor(v.value / 100)
					byClass[class] = byClass[class] or {}
					tinsert(byClass[class], v)
				end
				for _, c in ipairs(Kinds.Filter("item", "class").values()) do
					if byClass[c.value] and #byClass[c.value] > 1 then
						AddValueCheckboxes(sub:CreateButton(c.label), filters, f, byClass[c.value])
					end
				end
			else
				local values = f.values and f.values() or {}
				if #values > 25 and sub.SetScrollMode then sub:SetScrollMode(400) end
				AddValueCheckboxes(sub, filters, f, values)
			end
		end
	end
end

local function BuildFilterButton(parent)
	local b = CreateFrame("DropdownButton", nil, parent, "WowStyle1FilterDropdownTemplate")
	b:SetWidth(93)
	b:SetupMenu(SetupFilterMenu)
	b:SetDefaultCallback(function()
		wipe(State(current.kind).filters)
		RefreshSoon()
	end)
	b:SetIsDefaultCallback(function()
		return next(State(current.kind).filters) == nil
	end)
	return b
end

---------------------------------------------------------------------------
-- Search box
---------------------------------------------------------------------------
-- "mobs lvl:20" typed on the Items tab: switch to Creatures and drop the kind word. Only a finished
-- word of 3+ letters (followed by a space) switches, so typing "mob..." or "s..." doesn't.
local function KindFromText(text)
	local first, rest = text:match("^%s*(%S+)%s+(.*)$")
	local kind = first and #first >= 3 and Kinds.FromWord(first)
	if kind then return kind, rest end
	local spec = Query.Parse(text, current.kind)
	if spec.kind and spec.kind ~= current.kind then return spec.kind, text end
end

-- Typing, pasting and the box's clear button all land here
local function OnSearchChanged(box)
	if settingText then return end
	local text = box:GetText() or ""
	local kind, rest = KindFromText(text)
	if kind then
		text = rest
		SetSearchText(text)
		box:SetCursorPosition(#text)
	end
	kind = kind or current.kind
	local st = State(kind)
	if st.text == text and kind == current.kind then return end
	st.text = text
	if kind ~= current.kind then
		Go(kind, nil)
	else
		RefreshSoon()
	end
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function PageButton(dir)
	local b = CreateFrame("Button", nil, frame)
	b:SetSize(26, 26)
	b:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-" .. dir .. "Page-Up")
	b:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-" .. dir .. "Page-Down")
	b:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-" .. dir .. "Page-Disabled")
	b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	return b
end

local function SavePosition()
	if not ns.db then return end
	local point, _, relPoint, x, y = frame:GetPoint(1)
	ns.db.window = { point = point, relPoint = relPoint, x = x, y = y }
end

local function Build()
	frame = CreateFrame("Frame", "WorldGazetteerFrame", UIParent, "PortraitFrameTemplate")
	frame:SetSize(FRAME_W, FRAME_H)
	local pos = ns.db and ns.db.window
	if pos and pos.point then
		frame:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
	else
		frame:SetPoint("CENTER")
	end
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		SavePosition()
	end)
	frame:SetScript("OnShow", function() PlaySound(SOUNDKIT.AUCTION_WINDOW_OPEN or SOUNDKIT.IG_CHARACTER_INFO_OPEN) end)
	frame:SetScript("OnHide", function() PlaySound(SOUNDKIT.AUCTION_WINDOW_CLOSE or SOUNDKIT.IG_CHARACTER_INFO_CLOSE) end)
	frame:Hide()
	tinsert(UISpecialFrames, "WorldGazetteerFrame")
	if frame.SetTitle then frame:SetTitle("World Gazetteer") end
	if frame.SetPortraitToAsset then
		frame:SetPortraitToAsset("Interface\\AddOns\\WorldGazetteer\\Media\\IconRound")
	elseif frame.PortraitContainer and frame.PortraitContainer.portrait then
		frame.PortraitContainer.portrait:SetTexture("Interface\\AddOns\\WorldGazetteer\\Media\\IconRound")
	end

	-- search bar: back, forward, search box, filter (AuctionHouseSearchBarTemplate's place and height)
	local bar = CreateFrame("Frame", nil, frame)
	bar:SetSize(618, 40)
	bar:SetPoint("TOPRIGHT", -12, -29)
	frame.BackButton = PageButton("Prev")
	frame.BackButton:SetPoint("LEFT", bar, "LEFT", 0, 0)
	frame.BackButton:SetScript("OnClick", function() Step(-1) end)
	frame.BackButton:SetMotionScriptsWhileDisabled(true)
	frame.ForwardButton = PageButton("Next")
	frame.ForwardButton:SetPoint("LEFT", frame.BackButton, "RIGHT", 2, 0)
	frame.ForwardButton:SetScript("OnClick", function() Step(1) end)
	frame.FilterButton = BuildFilterButton(bar)
	frame.FilterButton:SetPoint("RIGHT", bar, "RIGHT", -2, 0)
	local box = CreateFrame("EditBox", nil, bar, "SearchBoxTemplate")
	box:SetHeight(22)
	box:SetPoint("LEFT", frame.ForwardButton, "RIGHT", 12, 0)
	box:SetPoint("RIGHT", frame.FilterButton, "LEFT", -14, 0)
	box:SetAutoFocus(false)
	if box.Instructions then box.Instructions:SetText("Search: names, or filters like lvl:20-30 zone:duskwood q:rare") end
	box:HookScript("OnTextChanged", OnSearchChanged)
	box:SetScript("OnEnterPressed", function(self)
		self:ClearFocus()
		if current.id then Go(current.kind, nil) end
	end)
	box:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip_SetTitle(GameTooltip, "Search")
		GameTooltip_AddNormalLine(GameTooltip, "Words match names. Filters: key:value, lists with commas, ranges 20-30, 20+ or <30.", true)
		local parts = {}
		for _, f in ipairs(Kinds[current.kind].filters) do parts[#parts + 1] = f.tokens[1] end
		if #parts > 0 then GameTooltip_AddHighlightLine(GameTooltip, Kinds[current.kind].label .. ": " .. table.concat(parts, ", "), true) end
		GameTooltip_AddInstructionLine(GameTooltip, "Start with mobs, items, quests, nodes, spells or zones to switch tabs.", true)
		GameTooltip:Show()
	end)
	box:HookScript("OnLeave", GameTooltip_Hide)
	frame.searchBox = box

	-- categories (left) and results / page (right), as the Auction House's browse frame
	frame.Categories = BuildCategories()
	frame.Categories:SetPoint("LEFT", 4, 0)
	frame.Categories:SetPoint("TOP", bar, "BOTTOM", 0, -4)
	frame.Categories:SetPoint("BOTTOM", 0, 29)

	local function OpenEntry(kind, id) UI.Open(kind, id) end
	local function Sort(column)
		local st = State(current.kind)
		if (st.sort.key or "name") == column.key then
			st.sort.desc = not st.sort.desc
		else
			st.sort.key = column.key ~= "name" and column.key or nil
			st.sort.desc = column.desc or nil
		end
		ShowCurrent()
	end
	frame.Results = ns.Results.Create(frame, OpenEntry, Sort)
	frame.Page = ns.Pages.Create(frame)
	for _, area in ipairs({ frame.Results, frame.Page }) do
		area:SetPoint("TOPLEFT", frame.Categories, "TOPRIGHT", 2, 0)
		area:SetPoint("BOTTOMLEFT", frame.Categories, "BOTTOMRIGHT", 2, 0)
		area:SetPoint("RIGHT", -4, 0)
	end
	frame.Page:Hide()
	ns.Pages.onOpen = OpenEntry
	ns.Pages.onList = function(kind, filters, label)
		local st = State(kind)
		st.extra, st.extraLabel, st.category, st.text = filters, label, nil, ""
		Go(kind, nil)
	end

	-- footer: result count and what's filtering, credits on the right
	frame.Footer = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	frame.Footer:SetPoint("BOTTOMLEFT", 14, 9)
	frame.Footer:SetJustifyH("LEFT")
	frame.Footer:SetWordWrap(false)
	local credit = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	credit:SetPoint("BOTTOMRIGHT", -12, 9)
	credit:SetJustifyH("RIGHT")
	credit:SetText("CMaNGOS · QuestieDB · Everloot · game data via wago.tools")
	frame.Footer:SetPoint("RIGHT", credit, "LEFT", -12, 0)
	frame.Credit = credit

	-- tabs along the bottom, one per kind
	for i, key in ipairs(Kinds.order) do
		local tab = CreateFrame("Button", "WorldGazetteerFrameTab" .. i, frame, "PanelTabButtonTemplate")
		tab:SetID(i)
		tab:SetText(Kinds[key].label)
		if i == 1 then
			tab:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 11, 2)
		else
			tab:SetPoint("LEFT", _G["WorldGazetteerFrameTab" .. (i - 1)], "RIGHT", -16, 0)
		end
		tab:SetScript("OnClick", function()
			PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
			local st = State(key)
			st.extra, st.extraLabel = nil, nil
			Go(key, nil)
		end)
	end
	PanelTemplates_SetNumTabs(frame, #Kinds.order)
end

---------------------------------------------------------------------------
-- API (WorldGazetteer.Open / Search / Toggle land here)
---------------------------------------------------------------------------
local function Ensure()
	if not frame then Build() end
	frame:Show()
end

function UI.Toggle()
	if frame and frame:IsShown() then
		frame:Hide()
		return
	end
	Ensure()
	if at == 0 then
		local kind = ns.db and Kinds.Get(ns.db.lastKind) and ns.db.lastKind or "item"
		Go(kind, nil)
	else
		ShowCurrent(true)
	end
end

function UI.Open(kind, id)
	local def = Kinds.Get(kind)
	if not def then return end
	Ensure()
	Go(def.key, id)
end

-- Opens the list for search text; kind optional (else the text's kind word, else the current tab).
-- filters: extra filters ({ zone = { [1519] = true } }) shown until the tab is clicked again.
function UI.Search(text, kind, filters, label)
	Ensure()
	text = strtrim(text or "")
	local textKind, rest = KindFromText(text)
	if not textKind and Kinds.FromWord(text) then textKind, rest = Kinds.FromWord(text), "" end -- just "mobs"
	kind = Kinds.Get(kind) and Kinds.Get(kind).key or textKind or current.kind
	if textKind == kind then text = rest end
	if filters and not label then
		-- name what the extra filters do, for the footer
		local parts = {}
		for key, value in pairs(filters) do
			local f = Kinds.Filter(kind, key)
			if f and f.type == "zone" and type(value) == "table" then
				for zone in pairs(value) do parts[#parts + 1] = ns.Records.Name("zone", zone) end
			elseif f then
				parts[#parts + 1] = f.label
			end
		end
		table.sort(parts)
		label = table.concat(parts, ", ")
	end
	local st = State(kind)
	st.text, st.extra, st.extraLabel = text, filters, label
	st.category = nil
	Go(kind, nil)
end

function UI.IsShown()
	return frame and frame:IsShown()
end

-- Item names arrive as the client caches them: redraw the visible rows
local events = CreateFrame("Frame")
events:RegisterEvent("GET_ITEM_INFO_RECEIVED")
local pendingRedraw
events:SetScript("OnEvent", function()
	if pendingRedraw or not (frame and frame:IsShown()) then return end
	pendingRedraw = true
	C_Timer.After(0.2, function()
		pendingRedraw = false
		ns.Results.Refresh()
	end)
end)

function UI.Debug()
	return ("window %s, tab %s%s, history %d/%d, last query %.1f ms"):format(frame and (frame:IsShown() and "open" or "closed") or "not built",
		current.kind, current.id and (" page " .. current.id) or "", at, #history, ns.lastQueryMs or 0)
end
