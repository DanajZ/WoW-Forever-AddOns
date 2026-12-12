local _, ns = ...

-- Detail pages: one per kind, every name on them a link to its own page.
-- A page is built top to bottom with a small builder; addons get the same builder through
-- WorldGazetteer.RegisterPageExtension(owner, kind, function(page, id, record) ... end):
--   page:Header(text)                          a section title
--   page:Text(text [, fontObject])             a paragraph
--   page:Row(icon, text, extra, onClick, onEnter)   a clickable line (onClick(button), onEnter(row))
--   page:Link(kind, id [, extra])              a line for any entry, opening its page
--   page:Button(text, onClick [, tooltip])     a panel button; consecutive buttons share a line
local Pages = {}
ns.Pages = Pages

local U, R, Kinds = ns.UIUtil, ns.Records, ns.Kinds

local ROW_H = 20
local LIMIT = 100            -- rows per section before "and N more"
local PAD = 10

local TAB_ROW_H = 30         -- section tabs: height of one row of tabs
local TAB_GAP = 2

local frame, scroll, content
local texts, rows, buttons = {}, {}, {}
local nt, nr, nb, y, width, lastButton
local sections = {}          -- this page's headers: { text, offset (scroll value that puts it on top), count }

---------------------------------------------------------------------------
-- Builder
---------------------------------------------------------------------------
local B = {}

local function AcquireText()
	nt = nt + 1
	local t = texts[nt]
	if not t then
		t = content:CreateFontString(nil, "ARTWORK")
		t:SetJustifyH("LEFT")
		t:SetJustifyV("TOP")
		texts[nt] = t
	end
	t:ClearAllPoints()
	t:Show()
	return t
end

function B:Space(h)
	y = y - (h or 6)
	lastButton = nil
end

function B:Text(text, font, indent, gap)
	if not text or text == "" then return end
	local t = AcquireText()
	t:SetFontObject(font or "GameFontHighlightSmall")
	if font == "GameFontNormal" or font == "GameFontNormalLarge" then
		t:SetTextColor(NORMAL_FONT_COLOR:GetRGB())
	else
		t:SetTextColor(HIGHLIGHT_FONT_COLOR:GetRGB())
	end
	t:SetPoint("TOPLEFT", PAD + (indent or 0), y)
	t:SetWidth(width - PAD * 2 - (indent or 0))
	t:SetText(text)
	y = y - t:GetStringHeight() - (gap or 6)
	lastButton = nil
	return t
end

function B:Header(text)
	if text and text ~= "" then sections[#sections + 1] = { text = text, offset = math.max(0, -y), count = 0 } end
	y = y - 8
	self:Text(text, "GameFontNormal", 0, 4)
end

local function CountRows(n)
	local section = sections[#sections]
	if section then section.count = section.count + n end
end

local function RowEnter(row)
	row.Highlight:Show()
	if row.onEnter then row.onEnter(row) end
end

local function RowLeave(row)
	row.Highlight:Hide()
	GameTooltip_Hide()
end

local function RowClick(row, button)
	if row.onClick then row.onClick(button) end
end

local function AcquireRow()
	nr = nr + 1
	local r = rows[nr]
	if not r then
		r = CreateFrame("Button", nil, content)
		r:SetHeight(ROW_H)
		r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		r.Highlight = r:CreateTexture(nil, "OVERLAY")
		r.Highlight:SetAllPoints()
		U.SetAtlas(r.Highlight, "auctionhouse-ui-row-highlight", "Interface\\QuestFrame\\UI-QuestTitleHighlight")
		r.Highlight:SetBlendMode("ADD")
		r.Highlight:Hide()
		r.Icon = r:CreateTexture(nil, "ARTWORK")
		r.Icon:SetSize(16, 16)
		r.Icon:SetPoint("LEFT", PAD, 0)
		r.Skull = r:CreateTexture(nil, "OVERLAY")
		r.Skull:SetTexture("Interface\\TargetingFrame\\UI-TargetingFrame-Skull")
		r.Skull:SetSize(12, 12)
		r.Skull:SetPoint("BOTTOMRIGHT", r.Icon, "BOTTOMRIGHT", 4, -3)
		r.Check = U.QuestCheck(r, r.Icon, 12)
		r.Extra = r:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		r.Extra:SetPoint("RIGHT", -PAD, 0)
		r.Extra:SetJustifyH("RIGHT")
		r.Extra:SetWordWrap(false)
		r.Name = r:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		r.Name:SetPoint("LEFT", r.Icon, "RIGHT", 6, 0)
		r.Name:SetPoint("RIGHT", r.Extra, "LEFT", -8, 0)
		r.Name:SetJustifyH("LEFT")
		r.Name:SetWordWrap(false)
		r:SetScript("OnEnter", RowEnter)
		r:SetScript("OnLeave", RowLeave)
		r:SetScript("OnClick", RowClick)
		rows[nr] = r
	end
	r:ClearAllPoints()
	r:SetPoint("TOPLEFT", 0, y)
	r:SetPoint("RIGHT", content, "RIGHT")
	r:Show()
	return r
end

function B:Row(icon, text, extra, onClick, onEnter, elite)
	local r = AcquireRow()
	r.Icon:SetTexture(icon)
	r.Icon:SetShown(icon ~= nil)
	r.Skull:SetShown(elite and true or false)
	r.questID = nil
	r.Check:Hide()
	r.Name:SetText(text)
	r.Extra:SetText(extra or "")
	r.onClick, r.onEnter = onClick, onEnter
	y = y - ROW_H
	CountRows(1)
	lastButton = nil
	return r
end

-- A row for any entry; click opens its page (items: shift-click links)
function B:Link(kind, id, extra, note)
	local name
	if kind == "item" then
		name = U.ItemText(id)
	elseif kind == "quest" then
		local r = R.Get("quest", id)
		name = ((r and r.lvl and r.lvl > 0) and ("[" .. r.lvl .. "] ") or "") .. R.Name("quest", id)
	else
		name = R.Name(kind, id)
	end
	if note and note ~= "" then name = name .. "  " .. U.Gray(note) end
	local elite
	if kind == "npc" then
		local index = ns.Index.Get("Npc")
		local pos = index and index:Find(id)
		elite = pos and index:Value(pos, "rank") > 0
	end
	local row = self:Row(U.Icon(kind, id), name, extra, function(button)
		if kind == "item" and U.ItemModifiedClick(id) then return end
		if Pages.onOpen then Pages.onOpen(kind, id, button) end
	end, function(r) U.ShowTooltip(r, kind, id) end, elite)
	if kind == "quest" then
		row.questID = id
		row.Check:SetShown(U.QuestDone(id))
	end
	return row
end

function B:More(count)
	if count > 0 then
		self:Text(U.Gray(("and %d more"):format(count)), "GameFontHighlightSmall", 0, 4)
		CountRows(count)
	end
end

local function AcquireButton()
	nb = nb + 1
	local b = buttons[nb]
	if not b then
		b = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
		b:SetHeight(22)
		b:SetScript("OnEnter", function(self)
			if not self.tip then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip_SetTitle(GameTooltip, self:GetText())
			GameTooltip_AddNormalLine(GameTooltip, self.tip, true)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", GameTooltip_Hide)
		buttons[nb] = b
	end
	b:ClearAllPoints()
	b:Show()
	return b
end

function B:Button(text, onClick, tip)
	local b = AcquireButton()
	b:SetText(text)
	b:SetWidth(math.max(80, b:GetTextWidth() + 30))
	b.tip = tip
	b:SetScript("OnClick", function() ns.SafeCall("page button", onClick) end)
	if lastButton then
		b:SetPoint("LEFT", lastButton, "RIGHT", 6, 0)
	else
		y = y - 2
		b:SetPoint("TOPLEFT", PAD, y)
		y = y - 28
	end
	lastButton = b
	return b
end

---------------------------------------------------------------------------
-- Page header: the icon with the action-button frame, the title and subtitle lines
---------------------------------------------------------------------------
local header

local function BuildHeader()
	header = CreateFrame("Button", nil, content)
	header:SetSize(40, 40)
	header.Background = header:CreateTexture(nil, "BACKGROUND")
	header.Background:SetAllPoints()
	U.SetAtlas(header.Background, "UI-HUD-ActionBar-IconFrame-Background")
	header.Icon = header:CreateTexture(nil, "ARTWORK")
	header.Icon:SetAllPoints()
	if U.HasAtlas("UI-HUD-ActionBar-IconFrame-Mask") then
		header.Mask = header:CreateMaskTexture()
		header.Mask:SetAtlas("UI-HUD-ActionBar-IconFrame-Mask", false)
		header.Mask:SetAllPoints(header.Icon)
		header.Icon:AddMaskTexture(header.Mask)
	end
	header.Border = header:CreateTexture(nil, "OVERLAY")
	-- 46x45 frame art around a 45x45 icon, scaled to 40
	header.Border:SetSize(41, 40)
	header.Border:SetPoint("TOPLEFT")
	header.Check = U.QuestCheck(header, header.Icon, 18)
	U.SetAtlas(header.Border, "UI-HUD-ActionBar-IconFrame", "Interface\\Buttons\\UI-Quickslot2")
	if U.HasAtlas("UI-HUD-ActionBar-IconFrame-Mouseover") then
		header:SetHighlightAtlas("UI-HUD-ActionBar-IconFrame-Mouseover")
	else
		header:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	end
	header:SetScript("OnEnter", function(self)
		if self.kind then U.ShowTooltip(self, self.kind, self.id) end
	end)
	header:SetScript("OnLeave", GameTooltip_Hide)
	header:SetScript("OnClick", function(self)
		if self.kind == "item" then U.ItemModifiedClick(self.id) end
	end)
	header.Title = header:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	header.Title:SetPoint("TOPLEFT", header, "TOPRIGHT", 10, -2)
	header.Title:SetJustifyH("LEFT")
	header.Sub = header:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	header.Sub:SetPoint("TOPLEFT", header.Title, "BOTTOMLEFT", 0, -4)
	header.Sub:SetJustifyH("LEFT")
	header.Sub:SetJustifyV("TOP")
end

-- Joins the non-empty parts (nil and "" skipped)
local function Join(sep, ...)
	local out = {}
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if v and v ~= "" then out[#out + 1] = v end
	end
	return table.concat(out, sep)
end

-- title, then subtitle lines (nil or "" lines skipped)
local function Head(kind, id, title, ...)
	header:ClearAllPoints()
	header:SetPoint("TOPLEFT", PAD, y)
	header.kind, header.id = kind, id
	header.Icon:SetTexture(U.Icon(kind, id))
	header.Check:SetShown(kind == "quest" and U.QuestDone(id))
	header.Title:SetWidth(width - PAD * 2 - 52)
	header.Title:SetText(title)
	header.Sub:SetWidth(width - PAD * 2 - 52)
	local text = Join("\n", ...)
	header.Sub:SetText(text)
	header:Show()
	local h = header.Title:GetStringHeight() + 4 + (text ~= "" and header.Sub:GetStringHeight() or 0)
	y = y - math.max(44, h + 4) - 6
	lastButton = nil
end

---------------------------------------------------------------------------
-- Shared sections
---------------------------------------------------------------------------
-- Rows for a list, up to LIMIT, then "and N more"
local function Each(list, fn)
	for i, v in ipairs(list) do
		if i > LIMIT then
			B:More(#list - LIMIT)
			return
		end
		fn(v)
	end
end

local function Spawns(label, kind, sp, elite)
	local spawns = R.Spawns(sp)
	if #spawns == 0 then return spawns end
	B:Header("Locations")
	Each(spawns, function(s)
		local mapped = s.uiMap and #s.points > 0
		local extra = #s.points > 0 and (#s.points .. (#s.points == 1 and " spawn" or " spawns")) or (s.count .. " in the instance")
		B:Row("Interface\\Icons\\INV_Misc_Map_01", s.name, extra, function(button)
			if button == "RightButton" then
				local x, py = ns.Map.BestPoint(s.points)
				if x then ns.Map.Waypoint(s.uiMap, x, py, label, s.name) end
			elseif mapped then
				ns.Map.Show(s, label, kind, elite)
			elseif Pages.onOpen then
				Pages.onOpen("zone", s.area)
			end
		end, function(row)
			GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
			GameTooltip_SetTitle(GameTooltip, s.name)
			GameTooltip_AddNormalLine(GameTooltip, extra)
			if mapped then
				GameTooltip_AddInstructionLine(GameTooltip, "Click: mark on the map.  Right-click: waypoint")
			else
				GameTooltip_AddInstructionLine(GameTooltip, "Click: open the zone")
			end
			GameTooltip:Show()
		end)
	end)
	return spawns
end

-- Buttons for the first mapped zone of a spawn list
local function MapButtons(spawns, label, kind, elite)
	for _, s in ipairs(spawns) do
		if s.uiMap and #s.points > 0 then
			B:Button("Mark on Map", function() ns.Map.Show(s, label, kind, elite) end,
				"Pins on " .. s.name .. "'s world map for every spawn point. Open your map on " .. s.name .. " to see them.")
			B:Button("Waypoint", function()
				local x, py = ns.Map.BestPoint(s.points)
				ns.Map.Waypoint(s.uiMap, x, py, label, s.name)
			end, "A map pin at the spawn point nearest the middle of " .. s.name .. "'s spawns.")
			return
		end
	end
end

local function Rate(f)
	if not f or not f.loots or f.loots == 0 then return "" end
	return GREEN_FONT_COLOR:WrapTextInColorCode(("%s on Forever (%d)"):format(U.Pct(f.drops / f.loots), f.loots))
end

local function RateTip(f)
	return function(tip)
		if f and f.loots and f.loots > 0 then
			GameTooltip_AddBlankLineToTooltip(tip)
			GameTooltip_AddColoredLine(tip, ("Seen on Forever: %d of %d loots, by %d players"):format(f.drops, f.loots, f.players or 0), GREEN_FONT_COLOR)
			-- Everloot's data policy asks for its credit line wherever its data appears
			GameTooltip_AddDisabledLine(tip, ns.Rates.Credit())
		end
	end
end

-- A drop table merged with what Everloot saw on Forever.
-- drops: { { kind, itemID, chance, quest } }; rates: { [itemID] = { loots, drops, players } } for the kill/object loot
local function Drops(title, drops, rates, rateKind)
	local list, seen = {}, {}
	for _, d in ipairs(drops) do
		list[#list + 1] = d
		if d.kind == rateKind then seen[d.itemID] = true end
	end
	for itemID, f in pairs(rates or {}) do
		if not seen[itemID] then list[#list + 1] = { kind = rateKind, itemID = itemID, chance = f.loots > 0 and f.drops / f.loots or 0, foreverOnly = true } end
	end
	if #list == 0 then return end
	table.sort(list, function(a, b)
		if a.chance ~= b.chance then return a.chance > b.chance end
		return a.itemID < b.itemID
	end)
	B:Header(title)
	Each(list, function(d)
		local f = d.kind == rateKind and rates and rates[d.itemID]
		local note = U.SOURCE_LABEL[d.kind] or ""
		if d.quest then note = note .. (note ~= "" and ", " or "") .. "quest" end
		local extra = d.foreverOnly and Rate(f) or (U.Pct(d.chance) .. (f and ("   " .. Rate(f)) or ""))
		local row = B:Link("item", d.itemID, extra, note)
		local base = row.onEnter
		row.onEnter = function(r)
			base(r)
			RateTip(f)(GameTooltip)
			GameTooltip:Show()
		end
	end)
end

local function QuestList(title, ids)
	if not ids or #ids == 0 then return end
	B:Header(title)
	Each(ids, function(q) B:Link("quest", q) end)
end

local function AsList(v)
	if type(v) == "table" then return v end
	if v and v ~= 0 then return { math.abs(v) } end
	return {}
end

local function Standing(n)
	return _G["FACTION_STANDING_LABEL" .. ((n or 0) + 1)] or ""
end

---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------
local Render = {}

function Render.item(id, r)
	local typeText = U.ItemType(r.c or 0, r.sc or 0)
	local slotFilter = Kinds.Filter("item", "slot")
	local slot = r.inv and r.inv > 0 and Kinds.ValueLabel(slotFilter, r.inv) or nil
	local bind = r.bind and r.bind > 0 and Kinds.ValueLabel(Kinds.Filter("item", "bind"), r.bind) or nil
	Head("item", id, U.ItemText(id),
		Join("  ·  ", "Item Level " .. (r.il or 0), (r.rl and r.rl > 0) and ("Requires level " .. r.rl) or nil),
		Join("  ·  ", typeText, slot, bind),
		U.Money(r.sell) and ("Sells for " .. U.Money(r.sell)) or nil)
	return true
end

function Render.itemBody(id, r)
	-- where it comes from
	local sources = R.ItemSources(id)
	if #sources > 0 then
		B:Header("Sources")
		Each(sources, function(s)
			local note = U.SOURCE_LABEL[s.kind] or ""
			if s.quest then note = note .. (note ~= "" and ", " or "") .. "quest" end
			if s.kind == "kill" or s.kind == "skin" or s.kind == "pickpocket" then
				local index = ns.Index.Get("Npc")
				local pos = index and index:Find(s.id)
				local level = pos and U.Levels(index:Value(pos, "minLevel"), index:Value(pos, "maxLevel")) or ""
				B:Link("npc", s.id, (level ~= "" and U.Gray(level .. "   ") or "") .. U.Pct(s.chance), note)
			elseif s.kind == "object" then
				B:Link("object", s.id, U.Pct(s.chance), note)
			elseif s.kind == "fishing" then
				B:Link("zone", s.id, U.Pct(s.chance), note)
			else
				B:Link("item", s.id, U.Pct(s.chance), note)
			end
		end)
	end
	local forever = ns.Rates.Item(id)
	if #forever > 0 then
		B:Header("Seen dropping on Forever")
		Each(forever, function(f)
			local row = B:Link(f.kind == "object" and "object" or "npc", f.id, Rate(f))
			local base = row.onEnter
			row.onEnter = function(rw)
				base(rw)
				RateTip(f)(GameTooltip)
				GameTooltip:Show()
			end
		end)
	end
	local vendors = R.Rows(r.ven, "npc", "max")
	if #vendors > 0 then
		B:Header("Sold by")
		local price = U.Money(r.buy)
		Each(vendors, function(v)
			B:Link("npc", v.npc, (price or "") .. ((v.max and v.max > 0) and U.Gray("  limited " .. v.max) or ""))
		end)
	end
	QuestList("Reward from", r.rew)
	if r.sq and r.sq > 0 then QuestList("Starts a quest", { r.sq }) end
	QuestList("Needed for", r.need)
	QuestList("Given by quest", r.qgive)
	local made = R.Rows(r.cr, "spell", "count")
	if #made > 0 then
		B:Header("Created by")
		Each(made, function(c) B:Link("spell", c.spell, c.count > 1 and ("x" .. c.count) or "") end)
	end
	if r.teach and r.teach > 0 then
		B:Header("Teaches")
		B:Link("spell", r.teach)
	end
	local used = R.Rows(r.use, "spell", "count")
	if #used > 0 then
		B:Header("Reagent for")
		Each(used, function(c) B:Link("spell", c.spell, "x" .. c.count) end)
	end
	local contains = R.ChancePairs(r.cont)
	if #contains > 0 then
		B:Header("Contains")
		table.sort(contains, function(a, b) return a.chance > b.chance end)
		Each(contains, function(d) B:Link("item", d.id, U.Pct(d.chance)) end)
	end
	local de = R.ChancePairs(r.de)
	if #de > 0 then
		B:Header("Disenchants into")
		table.sort(de, function(a, b) return a.chance > b.chance end)
		Each(de, function(d) B:Link("item", d.id, U.Pct(d.chance)) end)
	end
	if type(r.set) == "table" and #r.set > 2 then
		B:Header("Set: " .. tostring(r.set[2]))
		for i = 3, #r.set do B:Link("item", r.set[i]) end
	end
end

function Render.npc(id, r)
	local typeName = r.type and Kinds.ValueLabel(Kinds.Filter("npc", "type"), r.type)
	if typeName == tostring(r.type) then typeName = nil end
	local family = r.fam and Kinds.ValueLabel(Kinds.Filter("npc", "family"), r.fam)
	if family == tostring(r.fam) then family = nil end
	local react = ("%s %s   %s %s"):format(FACTION_ALLIANCE or "Alliance", U.REACT_COLOR[r.ally or 0]:WrapTextInColorCode(U.REACT[r.ally or 0]),
		FACTION_HORDE or "Horde", U.REACT_COLOR[r.horde or 0]:WrapTextInColorCode(U.REACT[r.horde or 0]))
	local hp = type(r.hp) == "table" and r.hp[1] and ("Health " .. BreakUpLargeNumbers(r.hp[1]) .. ((r.hp[2] and r.hp[2] > r.hp[1]) and ("-" .. BreakUpLargeNumbers(r.hp[2])) or "")) or nil
	local gold = type(r.gold) == "table" and r.gold[2] and r.gold[2] > 0 and ("Money " .. (U.Money(r.gold[1]) or "0") .. " - " .. U.Money(r.gold[2])) or nil
	Head("npc", id, r.n .. (r.sub and ("  " .. U.Gray("<" .. r.sub .. ">")) or ""),
		Join("  ·  ", (LEVEL or "Level") .. " " .. U.Levels(r.lmin, r.lmax) .. (U.RANK[r.rank or 0] and (" " .. U.RANK[r.rank]) or ""),
			typeName, family),
		react,
		Join("   ", hp, gold))
	return true
end

function Render.npcBody(id, r)
	Drops("Drops", R.NpcDrops(id), ns.Rates.Source("kill", id), "kill")
	local sells = R.Rows(r.ven, "item", "max")
	if #sells > 0 then
		B:Header("Sells")
		Each(sells, function(v)
			local ir = R.Get("item", v.item)
			B:Link("item", v.item, (U.Money(ir and ir.buy) or "") .. ((v.max and v.max > 0) and U.Gray("  limited " .. v.max) or ""))
		end)
	end
	local trains = R.Rows(r.tr, "spell", "cost", "skill", "skillValue", "level")
	if #trains > 0 then
		B:Header("Trains")
		Each(trains, function(t)
			local req = {}
			if t.level and t.level > 0 then req[#req + 1] = "level " .. t.level end
			if t.skillValue and t.skillValue > 0 then req[#req + 1] = "skill " .. t.skillValue end
			B:Link("spell", t.spell, (U.Money(t.cost) or "") .. (#req > 0 and U.Gray("  " .. table.concat(req, ", ")) or ""))
		end)
	end
	QuestList("Starts", r.qs)
	QuestList("Ends", r.qe)
	local rep = R.Rows(r.rep, "faction", "value", "max")
	if #rep > 0 then
		B:Header(REPUTATION or "Reputation")
		Each(rep, function(x)
			B:Link("faction", x.faction, (x.value > 0 and "+" or "") .. x.value .. U.Gray("  up to " .. Standing(x.max)))
		end)
	end
end

function Render.object(id, r)
	Head("object", id, r.n,
		U.GATHER[r.gather or 0] and (U.GATHER[r.gather] .. ((r.skill and r.skill > 0) and ("  ·  requires skill " .. r.skill) or "")) or "Object",
		r.zone and r.zone > 0 and U.ZoneName(r.zone) or nil)
	return true
end

function Render.objectBody(id, r)
	Drops("Contains", R.ObjectDrops(id), ns.Rates.Source("object", id), "object")
	QuestList("Starts", r.qs)
	QuestList("Ends", r.qe)
end

local QUEST_TYPE = {}
function Render.quest(id, r)
	if not next(QUEST_TYPE) then
		for _, v in ipairs(Kinds.Filter("quest", "type").values()) do QUEST_TYPE[v.value] = v.label end
	end
	Head("quest", id, ((r.lvl and r.lvl > 0) and ("[" .. r.lvl .. "] ") or "") .. r.n,
		Join("  ·  ", "Requires level " .. (r.rl or 0), U.SIDE[r.side or 0], QUEST_TYPE[r.type or 0]),
		r.zone and r.zone > 0 and U.ZoneName(r.zone) or nil,
		U.QuestDone(id) and GREEN_FONT_COLOR:WrapTextInColorCode(U.COMPLETED) or nil)
	return true
end

function Render.questBody(id, r)
	local objective = U.QuestText(r.obj)
	if objective then
		B:Header(QUEST_OBJECTIVES or "Objectives")
		B:Text(objective)
	end
	if type(r.ot) == "table" then
		for _, line in ipairs(r.ot) do B:Text("- " .. U.QuestText(tostring(line)), nil, 8, 2) end
	end
	local kills, items = R.Rows(r.kill, "id", "count"), R.Rows(r.item, "id", "count")
	if #kills + #items > 0 or r.cast or r.rrep then
		B:Header("Requires")
		for _, k in ipairs(kills) do
			if k.id < 0 then B:Link("object", -k.id, "x" .. k.count) else B:Link("npc", k.id, "x" .. k.count) end
		end
		for _, it in ipairs(items) do B:Link("item", it.id, "x" .. it.count) end
		for _, s in ipairs(AsList(r.cast)) do B:Link("spell", s, "cast") end
		if type(r.rrep) == "table" and r.rrep[1] then B:Link("faction", r.rrep[1], tostring(r.rrep[2] or "")) end
	end
	local given = R.Rows(r.srcitem, "id", "count")
	if #given > 0 then
		B:Header("Provided")
		for _, it in ipairs(given) do B:Link("item", it.id, "x" .. it.count) end
	end
	local starts = { { "npc", r.sn }, { "object", r.so }, { "item", r.si } }
	local ends = { { "npc", r.en }, { "object", r.eo } }
	for _, group in ipairs({ { "Starts at", starts }, { "Ends at", ends } }) do
		local any = false
		for _, e in ipairs(group[2]) do if e[2] and #e[2] > 0 then any = true end end
		if any then
			B:Header(group[1])
			for _, e in ipairs(group[2]) do
				for _, sid in ipairs(e[2] or {}) do
					local extra = ""
					if e[1] ~= "item" then
						local er = R.Get(e[1], sid)
						extra = er and er.zone and er.zone > 0 and U.ZoneName(er.zone) or ""
					end
					B:Link(e[1], sid, extra)
				end
			end
		end
	end
	local rew, choice = R.Rows(r.rew, "id", "count"), R.Rows(r.ch, "id", "count")
	if #rew + #choice > 0 or (r.money and r.money > 0) or r.spell or r.rep then
		B:Header(REWARDS or "Rewards")
		if #choice > 0 then B:Text(U.Gray("Choose one:"), nil, 0, 2) end
		for _, it in ipairs(choice) do B:Link("item", it.id, it.count > 1 and ("x" .. it.count) or "") end
		if #rew > 0 and #choice > 0 then B:Text(U.Gray("You also get:"), nil, 0, 2) end
		for _, it in ipairs(rew) do B:Link("item", it.id, it.count > 1 and ("x" .. it.count) or "") end
		if r.money and r.money > 0 then B:Text(U.Money(r.money)) end
		if r.spell and r.spell ~= 0 then B:Link("spell", math.abs(r.spell)) end
		for _, x in ipairs(R.Rows(r.rep, "faction", "value")) do
			B:Link("faction", x.faction, (x.value > 0 and "+" or "") .. x.value)
		end
	end
	local chain = {}
	for _, q in ipairs(AsList(r.prev)) do chain[#chain + 1] = { q, "previous" } end
	for _, q in ipairs(AsList(r.ps)) do chain[#chain + 1] = { q, "required" } end
	for _, q in ipairs(AsList(r.pg)) do chain[#chain + 1] = { q, "all required" } end
	for _, q in ipairs(AsList(r.bc)) do chain[#chain + 1] = { q, "leads to" } end
	for _, q in ipairs(AsList(r.nic or r.next)) do chain[#chain + 1] = { q, "next" } end
	for _, q in ipairs(AsList(r.child)) do chain[#chain + 1] = { q, "part" } end
	if #chain > 0 then
		B:Header("Quest chain")
		local seen = {}
		for _, c in ipairs(chain) do
			if not seen[c[1]] and R.Get("quest", c[1]) then
				seen[c[1]] = true
				B:Link("quest", c[1], U.Gray(c[2]))
			end
		end
	end
	local desc = U.QuestText(r.det)
	if desc then
		B:Header(QUEST_DESCRIPTION or "Description")
		B:Text(desc)
	end
	local done = U.QuestText(r.ofr)
	if done then
		B:Header(COMPLETE or "Completion")
		B:Text(done)
	end
end

function Render.spell(id, r)
	local index = ns.Index.Get("Spell")
	local skills = index and index.extra.skills or {}
	local skill = r.skill and (skills[r.skill] or skills[tostring(r.skill)])
	Head("spell", id, r.n .. (r.sub and r.sub ~= "" and ("  " .. U.Gray("(" .. r.sub .. ")")) or ""), skill)
	return true
end

function Render.spellBody(id, r)
	if type(r.cr) == "table" and r.cr[1] then
		B:Header("Creates")
		B:Link("item", r.cr[1], (r.cr[2] or 1) > 1 and ("x" .. r.cr[2]) or "")
	end
	local reagents = R.Rows(r.re, "id", "count")
	if #reagents > 0 then
		B:Header("Reagents")
		for _, re in ipairs(reagents) do B:Link("item", re.id, "x" .. re.count) end
	end
	local trainers = R.Rows(r.tb, "npc", "cost", "level", "skill")
	if #trainers > 0 then
		B:Header("Taught by")
		Each(trainers, function(t)
			local req = {}
			if t.level and t.level > 0 then req[#req + 1] = "level " .. t.level end
			if t.skill and t.skill > 0 then req[#req + 1] = "skill " .. t.skill end
			B:Link("npc", t.npc, (U.Money(t.cost) or "") .. (#req > 0 and U.Gray("  " .. table.concat(req, ", ")) or ""))
		end)
	end
	if r.ti and #r.ti > 0 then
		B:Header("Learned from")
		Each(r.ti, function(item) B:Link("item", item) end)
	end
	QuestList("Quest reward from", r.rq)
end

local function Count(kind, zone)
	local result = ns.Query.Run({ kind = kind, filters = { zone = { [zone] = true } } })
	return result and result.total or 0
end

function Render.zone(id, r)
	Head("zone", id, r.n,
		Join("  ·  ", U.ITYPE[r.itype or 0], (r.lmin and r.lmin > 0) and ((LEVEL or "Level") .. " " .. U.Levels(r.lmin, r.lmax)) or nil,
			(r.players and r.players > 0) and (r.players .. " players") or nil))
	return true
end

function Render.zoneBody(id, r)
	for _, def in ipairs({ { "npc", "Creatures" }, { "quest", "Quests" }, { "object", "Objects" } }) do
		local n = Count(def[1], id)
		if n > 0 then
			B:Button(("%s (%d)"):format(def[2], n), function()
				if Pages.onList then Pages.onList(def[1], { zone = { [id] = true } }, r.n) end
			end)
		end
	end
	local fish = R.ChancePairs(r.fish)
	if #fish > 0 then
		table.sort(fish, function(a, b) return a.chance > b.chance end)
		B:Header("Fishing")
		Each(fish, function(f) B:Link("item", f.id, U.Pct(f.chance)) end)
	end
end

function Render.faction(id, r)
	Head("faction", id, r.n, r.parent and r.parent > 0 and R.Name("faction", r.parent) or nil)
	return true
end

function Render.factionBody(id, r)
	if r.desc and r.desc ~= "" then B:Text(r.desc) end
	local kills = R.Rows(r.kills, "npc", "value", "max")
	if #kills > 0 then
		table.sort(kills, function(a, b) return a.value > b.value end)
		B:Header("Kills")
		Each(kills, function(k) B:Link("npc", k.npc, (k.value > 0 and "+" or "") .. k.value .. U.Gray("  up to " .. Standing(k.max))) end)
	end
	local quests = R.Rows(r.quests, "quest", "value")
	if #quests > 0 then
		table.sort(quests, function(a, b) return a.value > b.value end)
		B:Header(QUESTS_LABEL or "Quests")
		Each(quests, function(q) B:Link("quest", q.quest, (q.value > 0 and "+" or "") .. q.value) end)
	end
end

---------------------------------------------------------------------------
-- Section tabs: one per header above the page (the Settings panel's tabs); a click scrolls to
-- that section, and the tab of the section at the top of the view is highlighted
---------------------------------------------------------------------------
local strip
local tabs = {}
local selectedTab, pinned -- pinned: { index, offset } after a click, until the view scrolls away

local function SelectTab(index)
	if selectedTab == index then return end
	selectedTab = index
	for i, tab in ipairs(tabs) do
		if tab.SetSelected then tab:SetSelected(i == index) end
	end
end

local function OnScroll(_, offset)
	offset = offset or scroll:GetVerticalScroll()
	if pinned then
		if math.abs(offset - pinned.offset) < 1 then return SelectTab(pinned.index) end
		pinned = nil
	end
	local index
	for i, section in ipairs(sections) do
		if section.offset <= offset + 2 then index = i else break end
	end
	SelectTab(index)
end

local function JumpTo(index)
	local section = sections[index]
	if not section then return end
	local target = math.min(section.offset, scroll:GetVerticalScrollRange() or section.offset)
	pinned = { index = index, offset = target }
	scroll:SetVerticalScroll(target)
	SelectTab(index)
end

local function AcquireTab(i)
	local tab = tabs[i]
	if tab then return tab end
	local ok, made = pcall(CreateFrame, "Button", nil, strip, "MinimalTabTemplate")
	if ok and made then
		tab = made
	else
		tab = CreateFrame("Button", nil, strip, "UIPanelButtonTemplate")
		tab:SetHeight(22)
	end
	tab:SetScript("OnClick", function(self)
		PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
		JumpTo(self.index)
	end)
	tabs[i] = tab
	return tab
end

local function TabLabel(section)
	return section.count > 0 and ("%s (%d)"):format(section.text, section.count) or section.text
end

-- Lays out the tabs for this page's sections; returns the strip's height (0 when hidden)
local function LayoutTabs()
	selectedTab, pinned = nil, nil
	if #sections < 2 then
		strip:Hide()
		return 0
	end
	strip:Show()
	local maxW = frame:GetWidth() - 16
	local x, row = 0, 0
	for i, section in ipairs(sections) do
		local tab = AcquireTab(i)
		tab.index = i
		if tab.SetSelected then
			tab.selected = nil -- reused tab: redraw it unselected (sets the small font measured below)
			tab:OnSelected(false)
		end
		-- MinimalTabTemplate's label is its own Text font string, not the button's
		local text = tab.Text
		if text then text:SetText(TabLabel(section)) else tab:SetText(TabLabel(section)) text = tab:GetFontString() end
		local w = (text and text:GetStringWidth() or 60) + 30
		tab:SetWidth(w)
		if x > 0 and x + w > maxW then x, row = 0, row + 1 end
		tab:ClearAllPoints()
		tab:SetPoint("BOTTOMLEFT", strip, "TOPLEFT", x, -(row + 1) * TAB_ROW_H)
		tab:Show()
		x = x + w + TAB_GAP
	end
	for i = #sections + 1, #tabs do tabs[i]:Hide() end
	return (row + 1) * TAB_ROW_H + 2
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------
function Pages.Create(parent)
	frame = CreateFrame("Frame", nil, parent, "InsetFrameTemplate")
	frame.Background = frame:CreateTexture(nil, "BACKGROUND")
	frame.Background:SetPoint("TOPLEFT", 3, -3)
	frame.Background:SetPoint("BOTTOMRIGHT", -3, 3)
	U.SetAtlas(frame.Background, "auctionhouse-background-index", nil)
	strip = CreateFrame("Frame", nil, frame)
	strip:SetPoint("TOPLEFT", 8, -4)
	strip:SetPoint("RIGHT", -8, 0)
	strip:SetHeight(1)
	strip:Hide()
	scroll = CreateFrame("ScrollFrame", nil, frame, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 4, -6)
	scroll:SetPoint("BOTTOMRIGHT", -26, 6)
	scroll:HookScript("OnVerticalScroll", function(self, offset) ns.SafeCall("section tabs", OnScroll, self, offset) end)
	content = CreateFrame("Frame", nil, scroll)
	content:SetSize(400, 1)
	scroll:SetScrollChild(content)
	BuildHeader()
	return frame
end

-- Updates the completed checks on the page shown (after a turn-in or the option changing),
-- without rebuilding it; the quest page's "Completed" line waits for the next time it opens
function Pages.RefreshQuestStatus()
	if not (frame and frame:IsVisible()) then return end
	for i = 1, nr or 0 do
		local r = rows[i]
		if r.questID then r.Check:SetShown(U.QuestDone(r.questID)) end
	end
	if header:IsShown() then header.Check:SetShown(header.kind == "quest" and U.QuestDone(header.id)) end
end

-- Renders kind/id's page. Returns false when there's no such entry.
function Pages.Show(kind, id)
	local def = Kinds.Get(kind)
	local r = def and R.Get(def.key, id)
	width = scroll:GetWidth()
	if not width or width <= 0 then width = 560 end
	content:SetWidth(width)
	y, nt, nr, nb, lastButton = -PAD, 0, 0, 0, nil
	wipe(sections)
	header:Hide()
	local ok = false
	if r then
		ok = Render[def.key](id, r)
		-- creatures and objects: map buttons and spawns come first
		local spawns
		if def.key == "npc" or def.key == "object" then
			local elite = def.key == "npc" and (r.rank or 0) > 0
			spawns = R.Spawns(r.sp)
			MapButtons(spawns, r.n, def.key, elite)
		end
		for owner, fn in pairs(ns.extensions.pages[def.key] or {}) do
			ns.SafeCall("page extension " .. owner, fn, B, id, r)
		end
		if spawns then Spawns(r.n, def.key, r.sp, def.key == "npc" and (r.rank or 0) > 0) end
		Render[def.key .. "Body"](id, r)
	else
		B:Text(("No %s with id %s."):format(def and def.one:lower() or "entry", tostring(id)), "GameFontNormal")
	end
	y = y - PAD
	for i = nt + 1, #texts do texts[i]:Hide() end
	for i = nr + 1, #rows do rows[i]:Hide() end
	for i = nb + 1, #buttons do buttons[i]:Hide() end
	content:SetHeight(math.max(1, -y))
	local stripH = LayoutTabs()
	scroll:SetPoint("TOPLEFT", 4, -6 - stripH)
	scroll:SetVerticalScroll(0)
	OnScroll(scroll, 0)
	return ok
end
