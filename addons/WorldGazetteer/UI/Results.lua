local _, ns = ...

-- The results table: sortable column headers over a scroll box, built like the Auction House's
-- browse results (its header buttons, row stripes, highlight and sort arrow). Rows are drawn
-- only while visible, so a 26,000-row result costs no more than a short one.
local Results = {}
ns.Results = Results

local U, Kinds = ns.UIUtil, ns.Kinds

local ROW_H = 20
local HEADER_H = 19
local ICON = 16

---------------------------------------------------------------------------
-- Columns per kind. A column: key (sort key: "name" or an index field), title, width (0 = the rest),
-- text(index, pos) for the cell, sortKey(index, pos) when it doesn't sort by an index field,
-- justify, and desc = true to sort high-to-low first.
---------------------------------------------------------------------------
local function Field(field)
	return function(index, pos)
		local v = index:Value(pos, field)
		return v > 0 and tostring(v) or ""
	end
end

local function LevelRange(index, pos)
	return U.Levels(index:Value(pos, "minLevel"), index:Value(pos, "maxLevel"))
end

local function ZoneText(index, pos)
	return U.ZoneName(index:Value(pos, "zone"))
end

local function ZoneSort(index, pos)
	local name = U.ZoneName(index:Value(pos, "zone"))
	return name == "" and "\255" or name
end

local function EnumText(kind, filterKey, field)
	local filter = Kinds.Filter(kind, filterKey)
	return function(index, pos)
		local v = index:Value(pos, field)
		if v == 0 then return "" end
		local label = Kinds.ValueLabel(filter, v)
		return label ~= tostring(v) and label or ""
	end
end

local NAME = { key = "name", title = NAME or "Name", width = 0 }
local COLUMNS = {
	item = {
		NAME,
		{ key = "itemLevel", title = "Item Level", width = 74, text = Field("itemLevel"), justify = "CENTER", desc = true },
		{ key = "requiredLevel", title = LEVEL or "Level", width = 56, text = Field("requiredLevel"), justify = "CENTER" },
		{ key = "type", title = TYPE or "Type", width = 130,
			text = function(index, pos) return U.ItemType(index:Value(pos, "class"), index:Value(pos, "subclass")) end,
			sortKey = function(index, pos) return index:Value(pos, "class") * 100 + index:Value(pos, "subclass") end },
	},
	npc = {
		NAME,
		{ key = "minLevel", title = LEVEL or "Level", width = 60, text = LevelRange, justify = "CENTER" },
		{ key = "type", title = TYPE or "Type", width = 90, text = EnumText("npc", "type", "type") },
		{ key = "zone", title = ZONE or "Zone", width = 130, text = ZoneText, sortKey = ZoneSort },
	},
	quest = {
		NAME,
		{ key = "level", title = LEVEL or "Level", width = 52, text = Field("level"), justify = "CENTER" },
		{ key = "requiredLevel", title = "Req", width = 44, text = Field("requiredLevel"), justify = "CENTER" },
		{ key = "zone", title = ZONE or "Zone", width = 140, text = ZoneText, sortKey = ZoneSort },
	},
	object = {
		NAME,
		{ key = "gather", title = TYPE or "Type", width = 90, text = function(index, pos) return U.GATHER[index:Value(pos, "gather")] or "" end },
		{ key = "skill", title = SKILL or "Skill", width = 50, text = Field("skill"), justify = "CENTER" },
		{ key = "zone", title = ZONE or "Zone", width = 140, text = ZoneText, sortKey = ZoneSort },
	},
	spell = {
		NAME,
		{ key = "skill", title = "Profession", width = 150, text = function(index, pos)
			local skills = index.extra.skills or {}
			local v = index:Value(pos, "skill")
			return v > 0 and (skills[v] or skills[tostring(v)] or "") or ""
		end, sortKey = function(index, pos)
			local skills = index.extra.skills or {}
			local v = index:Value(pos, "skill")
			return v > 0 and (skills[v] or skills[tostring(v)] or "") or "\255"
		end },
	},
	zone = {
		NAME,
		{ key = "minLevel", title = LEVEL or "Level", width = 64, text = LevelRange, justify = "CENTER" },
		{ key = "itype", title = TYPE or "Type", width = 110, text = function(index, pos) return U.ITYPE[index:Value(pos, "itype")] or "" end },
	},
	faction = { NAME },
}

function Results.Column(kind, key)
	for _, col in ipairs(COLUMNS[kind] or {}) do
		if col.key == key then return col end
	end
end

-- The sort part of a query spec for a kind's sort state
function Results.SortSpec(kind, sort, desc)
	local col = Results.Column(kind, sort) or NAME
	return col.key, desc, col.sortKey
end

---------------------------------------------------------------------------
-- Header buttons (AuctionHouseTableHeaderStringTemplate: column tab art + sort arrow)
---------------------------------------------------------------------------
local list -- the results frame

local function HeaderClick(self)
	if list.onSort then list.onSort(self.column) end
end

local function AcquireHeader(i)
	local h = list.headers[i]
	if not h then
		h = CreateFrame("Button", nil, list.HeaderContainer, "ColumnDisplayButtonShortTemplate")
		h:SetHeight(HEADER_H)
		h.Arrow = h:CreateTexture(nil, "OVERLAY")
		U.SetAtlas(h.Arrow, "auctionhouse-ui-sortarrow", "Interface\\Buttons\\UI-SortArrow", true)
		if not U.HasAtlas("auctionhouse-ui-sortarrow") then h.Arrow:SetSize(9, 8) end
		h.Arrow:SetPoint("LEFT", h:GetFontString() or h, "RIGHT", 3, 0)
		h:SetScript("OnClick", HeaderClick)
		list.headers[i] = h
	end
	return h
end

-- Lays out the headers; returns each column's x and width for the rows
local function LayoutHeaders(kind, sort, desc)
	local columns = COLUMNS[kind] or { NAME }
	local total = list.HeaderContainer:GetWidth()
	if not total or total <= 0 then total = 560 end -- not laid out yet
	local fixed = 0
	for _, col in ipairs(columns) do fixed = fixed + col.width end
	local x = 0
	local layout = {}
	for i, col in ipairs(columns) do
		local h = AcquireHeader(i)
		local width = col.width > 0 and col.width or math.max(80, total - fixed)
		h:ClearAllPoints()
		h:SetPoint("BOTTOMLEFT", list.HeaderContainer, "BOTTOMLEFT", x, 0)
		h:SetWidth(width + (i < #columns and 2 or 0))
		h:SetText(col.title)
		h.column = col
		local active = (sort or "name") == col.key
		h.Arrow:SetShown(active)
		if active then
			-- as AuctionHouseTableHeaderStringMixin:SetArrowState: flipped when ascending
			if desc then h.Arrow:SetTexCoord(0, 1, 0, 1) else h.Arrow:SetTexCoord(0, 1, 1, 0) end
		end
		h:Show()
		layout[i] = { x = x, width = width, col = col }
		x = x + width
	end
	for i = #columns + 1, #list.headers do list.headers[i]:Hide() end
	return layout
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
local function RowEnter(row)
	row.HighlightTexture:Show()
	if row.kind and row.id then U.ShowTooltip(row, row.kind, row.id) end
end

local function RowLeave(row)
	row.HighlightTexture:Hide()
	GameTooltip_Hide()
end

local function RowClick(row, button)
	if row.kind == "item" and U.ItemModifiedClick(row.id) then return end
	if list.onOpen then list.onOpen(row.kind, row.id, button) end
end

local function SetupRow(row)
	row:SetHeight(ROW_H)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	row.Stripe = row:CreateTexture(nil, "BACKGROUND")
	row.Stripe:SetAllPoints()
	row.HighlightTexture = row:CreateTexture(nil, "OVERLAY")
	row.HighlightTexture:SetAllPoints()
	U.SetAtlas(row.HighlightTexture, "auctionhouse-ui-row-highlight", "Interface\\QuestFrame\\UI-QuestTitleHighlight")
	row.HighlightTexture:SetBlendMode("ADD")
	row.HighlightTexture:Hide()
	row.Icon = row:CreateTexture(nil, "ARTWORK")
	row.Icon:SetSize(ICON, ICON)
	row.Skull = row:CreateTexture(nil, "OVERLAY")
	row.Skull:SetTexture("Interface\\TargetingFrame\\UI-TargetingFrame-Skull")
	row.Skull:SetSize(12, 12)
	row.Skull:SetPoint("BOTTOMRIGHT", row.Icon, "BOTTOMRIGHT", 4, -3)
	row.Check = U.QuestCheck(row, row.Icon, 12)
	row.cells = {}
	row:SetScript("OnEnter", RowEnter)
	row:SetScript("OnLeave", RowLeave)
	row:SetScript("OnClick", RowClick)
	row.ready = true
end

local function Cell(row, i)
	local c = row.cells[i]
	if not c then
		c = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		c:SetWordWrap(false)
		row.cells[i] = c
	end
	return c
end

local function InitRow(row, n)
	if not row.ready then SetupRow(row) end
	local result, layout = list.result, list.layout
	local pos = result.positions[n]
	local index, kind = result.index, result.kind
	local id = index.ids[pos]
	row.kind, row.id = kind, id
	-- alternating stripes, as AuctionHouseItemListMixin does
	U.SetAtlas(row.Stripe, n % 2 == 1 and "auctionhouse-rowstripe-1" or "auctionhouse-rowstripe-2")
	row.Icon:SetTexture(U.Icon(kind, id))
	local elite = kind == "npc" and index:Value(pos, "rank") > 0
	row.Skull:SetShown(elite)
	row.Check:SetShown(kind == "quest" and U.QuestDone(id))
	for i, l in ipairs(layout) do
		local c = Cell(row, i)
		c:ClearAllPoints()
		if i == 1 then
			row.Icon:ClearAllPoints()
			row.Icon:SetPoint("LEFT", row, "LEFT", l.x + 4, 0)
			c:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
			c:SetPoint("RIGHT", row, "LEFT", l.x + l.width - 4, 0)
			c:SetJustifyH("LEFT")
			local name = index.names[pos]
			if kind == "item" then
				local q = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[index:Value(pos, "quality")]
				if q and q.color then name = q.color:WrapTextInColorCode(name) end
			end
			c:SetText(name)
		else
			c:SetPoint("LEFT", row, "LEFT", l.x + 6, 0)
			c:SetWidth(l.width - 10)
			c:SetJustifyH(l.col.justify or "LEFT")
			c:SetText(l.col.text and l.col.text(index, pos) or "")
		end
		c:Show()
	end
	for i = #layout + 1, #row.cells do row.cells[i]:Hide() end
end

---------------------------------------------------------------------------
-- The frame
---------------------------------------------------------------------------
-- parent: the window; onOpen(kind, id, button) when a row is clicked; onSort(column) for headers
function Results.Create(parent, onOpen, onSort)
	list = CreateFrame("Frame", nil, parent, "InsetFrameTemplate")
	list.onOpen, list.onSort = onOpen, onSort
	list.headers = {}
	list.Background = list:CreateTexture(nil, "BACKGROUND")
	list.Background:SetPoint("TOPLEFT", 3, -3 - HEADER_H)
	list.Background:SetPoint("BOTTOMRIGHT", -3, 3)
	U.SetAtlas(list.Background, "auctionhouse-background-index", nil)

	list.HeaderContainer = CreateFrame("Frame", nil, list)
	list.HeaderContainer:SetHeight(HEADER_H)
	list.HeaderContainer:SetPoint("TOPLEFT", 4, -1)
	list.HeaderContainer:SetPoint("TOPRIGHT", -26, -1)

	list.ScrollBox = CreateFrame("Frame", nil, list, "WowScrollBoxList")
	list.ScrollBox:SetPoint("TOPLEFT", list.HeaderContainer, "BOTTOMLEFT", 0, -6)
	list.ScrollBox:SetPoint("RIGHT", list.HeaderContainer, "RIGHT")
	list.ScrollBox:SetPoint("BOTTOM", 0, 3)
	list.ScrollBar = CreateFrame("EventFrame", nil, list, "MinimalScrollBar")
	list.ScrollBar:SetPoint("TOPLEFT", list.ScrollBox, "TOPRIGHT", 9, 0)
	list.ScrollBar:SetPoint("BOTTOMLEFT", list.ScrollBox, "BOTTOMRIGHT", 9, 4)

	local view = CreateScrollBoxListLinearView()
	view:SetElementExtent(ROW_H)
	view:SetElementInitializer("Button", function(row, n)
		ns.SafeCall("result row", InitRow, row, n)
	end)
	ScrollUtil.InitScrollBoxListWithScrollBar(list.ScrollBox, list.ScrollBar, view)

	list.ResultsText = list:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	list.ResultsText:SetPoint("TOP", list.ScrollBox, "TOP", 0, -45)
	list.ResultsText:SetPoint("LEFT", 45, 0)
	list.ResultsText:SetPoint("RIGHT", -67, 0)
	list.ResultsText:SetShadowOffset(1, -1)
	list.ResultsText:Hide()
	return list
end

-- Shows a query result (from ns.Query.Run); message replaces an empty list's "no results"
function Results.Show(result, sort, desc, message, keepScroll)
	list.result = result
	list.layout = LayoutHeaders(result.kind, sort, desc)
	local provider = CreateIndexRangeDataProvider(result.total)
	list.ScrollBox:SetDataProvider(provider, keepScroll and ScrollBoxConstants and ScrollBoxConstants.RetainScrollPosition or nil)
	list.ResultsText:SetShown(result.total == 0)
	list.ResultsText:SetText(message or (BROWSE_NO_RESULTS or "No results found."))
end

-- Redraws the visible rows (item names arrive as the client caches them)
function Results.Refresh()
	if list and list.result and list:IsVisible() then
		list.ScrollBox:ForEachFrame(function(row, n) ns.SafeCall("result row", InitRow, row, n) end)
	end
end
