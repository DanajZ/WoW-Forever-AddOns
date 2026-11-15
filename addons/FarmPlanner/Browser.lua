local _, ns = ...

-- The mob & drop database window: search by name, and pages for mobs, items and
-- chests/nodes that link to each other, with back/forward like a browser.
--   mob page:    level, rank, the zones it spawns in (map with its spawn area, waypoint),
--                every drop with its chance (Classic, Forever and your own loot)
--   item page:   auction price, Plan Farming, how it's made, every mob and object that drops it
--   object page: where it is, what it holds
local B = {}
ns.Browser = B
local S, DB = ns.Sources, ns.DB

local FRAME_W, FRAME_H = 460, 560
local ROW_H = 20
local RANK_LABEL = { [1] = "Elite", [2] = "Rare Elite", [3] = "Boss", [4] = "Rare" }
local KIND_LABEL = { k = "", s = "skinning", p = "pickpocket", o = "" }
local ICON_MOB = "Interface\\Icons\\INV_Misc_Head_Dragon_01"
local ICON_OBJECT = "Interface\\Icons\\INV_Box_01"
local SKULL = "Interface\\TargetingFrame\\UI-TargetingFrame-Skull"

local frame, content
local history, at = {}, 0
local rows, texts, buttons = {}, {}, {}
local searchText = ""

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function Pct(rate)
	local pct = rate * 100
	if pct >= 10 then return ("%.0f%%"):format(pct) end
	if pct >= 1 then return ("%.1f%%"):format(pct) end
	return ("%.2f%%"):format(pct)
end

local function LevelText(minL, maxL)
	if not minL then return "" end
	if maxL and maxL ~= minL then return minL .. "-" .. maxL end
	return tostring(minL)
end

-- Estimated chance of a drop, as the planner estimates it: Classic chance pulled toward
-- what Everloot and your own loot measured on Forever.
local function Estimate(kind, sourceID, itemID, classic)
	local src = { kind = kind, id = sourceID, classic = classic }
	local f = DB.ForeverDrops(kind, sourceID)[itemID]
	if f then src.fLoots, src.fDrops, src.fPlayers = f.loots, f.drops, f.players end
	local own = ns.db.loot[kind .. sourceID]
	if own and own.n and own.n > 0 then src.oLoots, src.oDrops = own.n, own.items and own.items[itemID] or 0 end
	local rate, loots, basis = S.Rate(src, classic or 0.05)
	return rate, loots, basis
end

local function RateText(rate, loots, basis)
	if basis == "measured" then return GREEN_FONT_COLOR:WrapTextInColorCode(Pct(rate) .. "  " .. loots .. " loots") end
	if basis == "classic" then return Pct(rate) .. GRAY_FONT_COLOR:WrapTextInColorCode(loots > 0 and ("  " .. loots .. " loots") or "") end
	if basis == "few" then return Pct(rate) .. GRAY_FONT_COLOR:WrapTextInColorCode("  " .. loots .. " loots") end
	return GRAY_FONT_COLOR:WrapTextInColorCode("~" .. Pct(rate))
end

-- Zones an NPC or object spawns in (QuestieDB): { { area, name, uiMap, points } }, most spawns first
local function SpawnZones(spawns)
	local list = {}
	for area, points in pairs(spawns or {}) do
		if type(points) == "table" and #points > 0 then
			list[#list + 1] = { area = area, name = S.ZoneName(area), uiMap = S.UiMap(area), points = points }
		end
	end
	table.sort(list, function(a, b) return #a.points > #b.points end)
	return list
end

---------------------------------------------------------------------------
-- Navigation
---------------------------------------------------------------------------
local Render

function B.Navigate(page, keepForward)
	if not frame then B.Build() end
	if not keepForward then
		for i = #history, at + 1, -1 do history[i] = nil end
		history[#history + 1] = page
		at = #history
	end
	frame:Show()
	ns.SafeCall("database page", Render)
end

function B.Back()
	if at > 1 then
		at = at - 1
		B.Navigate(history[at], true)
	end
end

function B.Forward()
	if at < #history then
		at = at + 1
		B.Navigate(history[at], true)
	end
end

function B.OpenNpc(id) B.Navigate({ kind = "npc", id = id }) end
function B.OpenItem(id) B.Navigate({ kind = "item", id = id }) end
function B.OpenObject(id) B.Navigate({ kind = "object", id = id }) end

function B.Toggle()
	if frame and frame:IsShown() then
		frame:Hide()
	elseif at > 0 then
		B.Navigate(history[at], true)
	else
		B.Navigate({ kind = "search" })
	end
end

---------------------------------------------------------------------------
-- Pools
---------------------------------------------------------------------------
local function AcquireText(i)
	local t = texts[i]
	if not t then
		t = content:CreateFontString(nil, "ARTWORK")
		t:SetJustifyH("LEFT")
		texts[i] = t
	end
	t:ClearAllPoints()
	t:SetTextColor(1, 1, 1)
	t:Show()
	return t
end

local function RowEnter(self)
	if not self.tip then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	self.tip(GameTooltip)
	GameTooltip:Show()
end

local function AcquireRow(i)
	local r = rows[i]
	if r then return r end
	r = CreateFrame("Button", nil, content)
	r:SetHeight(ROW_H)
	r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	r:GetHighlightTexture():SetAlpha(0.3)
	r.Icon = r:CreateTexture(nil, "ARTWORK")
	r.Icon:SetSize(16, 16)
	r.Icon:SetPoint("LEFT", 6, 0)
	r.Skull = r:CreateTexture(nil, "OVERLAY")
	r.Skull:SetTexture(SKULL)
	r.Skull:SetSize(12, 12)
	r.Skull:SetPoint("BOTTOMRIGHT", r.Icon, "BOTTOMRIGHT", 4, -3)
	r.Name = r:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	r.Name:SetPoint("LEFT", r.Icon, "RIGHT", 6, 0)
	r.Name:SetPoint("RIGHT", -150, 0)
	r.Name:SetJustifyH("LEFT")
	r.Name:SetWordWrap(false)
	r.Extra = r:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	r.Extra:SetPoint("RIGHT", -8, 0)
	r.Extra:SetJustifyH("RIGHT")
	r:SetScript("OnEnter", RowEnter)
	r:SetScript("OnLeave", GameTooltip_Hide)
	r:SetScript("OnClick", function(self, button)
		if self.onClick then self.onClick(button) end
	end)
	rows[i] = r
	return r
end

local function AcquireButton(i)
	local b = buttons[i]
	if not b then
		b = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
		b:SetHeight(22)
		buttons[i] = b
	end
	b:ClearAllPoints()
	b:Show()
	return b
end

---------------------------------------------------------------------------
-- Rendering
---------------------------------------------------------------------------
local y, nr, nt, nb, width

local function Text(text, font, gap, x)
	nt = nt + 1
	local t = AcquireText(nt)
	t:SetFontObject(font or "GameFontHighlightSmall")
	t:SetPoint("TOPLEFT", x or 8, y)
	t:SetWidth(width - (x or 8) - 8)
	t:SetText(text)
	y = y - t:GetStringHeight() - (gap or 6)
	return t
end

local function Header(text)
	y = y - 6
	Text(text, "GameFontNormal", 4)
end

local function Row(icon, name, extra, onClick, tip, elite)
	nr = nr + 1
	local r = AcquireRow(nr)
	r:ClearAllPoints()
	r:SetPoint("TOPLEFT", 0, y)
	r:SetPoint("RIGHT", content, "RIGHT")
	r.Icon:SetTexture(icon)
	r.Skull:SetShown(elite and true or false)
	r.Name:SetText(name)
	r.Extra:SetText(extra or "")
	r.onClick, r.tip = onClick, tip
	r:Show()
	y = y - ROW_H
	return r
end

local function Buttons(list)
	local x = 8
	for _, def in ipairs(list) do
		nb = nb + 1
		local b = AcquireButton(nb)
		b:SetText(def[1])
		b:SetWidth(b:GetTextWidth() + 30)
		b:SetPoint("TOPLEFT", x, y)
		b:SetScript("OnClick", def[2])
		x = x + b:GetWidth() + 6
	end
	y = y - 28
end

local function ItemLinkClick(itemID, button)
	if IsModifiedClick("CHATLINK") then
		local _, link = C_Item.GetItemInfo(itemID)
		if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
	elseif button == "LeftButton" then
		B.OpenItem(itemID)
	end
end

local function ZoneRows(spawns, label)
	local zones = SpawnZones(spawns)
	if #zones == 0 then
		Text(S.Q() and "Spawn locations unknown." or "Spawn locations need QuestieDB.", "GameFontDisableSmall")
		return
	end
	for _, z in ipairs(zones) do
		Row("Interface\\Icons\\INV_Misc_Map_01", z.name, #z.points .. " spawns  ·  click: map",
			function(button)
				local x, py = ns.Planner.CampPoint(z.points)
				if button == "RightButton" then
					ns.SetWaypoint(z.area, x, py, label)
				else
					ns.MapOverlay.Preview(z.area, z.points, label)
				end
			end,
			function(tip)
				GameTooltip_SetTitle(tip, z.name)
				GameTooltip_AddNormalLine(tip, #z.points .. " spawn points")
				GameTooltip_AddInstructionLine(tip, "Click: show the spawn area on the map.  Right-click: waypoint")
			end)
	end
end

local function DropRows(kind, id, drops)
	local list = {}
	for _, d in ipairs(drops) do
		local rate, loots, basis = Estimate(d.kind, id, d.itemID, d.chance)
		list[#list + 1] = { d = d, rate = rate, loots = loots, basis = basis }
	end
	-- Forever drops the Classic table doesn't have
	local seen = {}
	for _, e in ipairs(list) do seen[e.d.kind .. e.d.itemID] = true end
	for itemID, f in pairs(DB.ForeverDrops(kind, id)) do
		if not seen[kind .. itemID] then
			local rate, loots, basis = Estimate(kind, id, itemID, nil)
			list[#list + 1] = { d = { kind = kind, itemID = itemID }, rate = rate, loots = loots, basis = basis, forever = f }
		end
	end
	table.sort(list, function(a, b) return a.rate > b.rate end)
	if #list == 0 then
		Text("No known drops.", "GameFontDisableSmall")
		return
	end
	for _, e in ipairs(list) do
		local itemID = e.d.itemID
		local label = KIND_LABEL[e.d.kind] ~= "" and GRAY_FONT_COLOR:WrapTextInColorCode("  (" .. KIND_LABEL[e.d.kind] .. ")") or ""
		if e.d.quest then label = label .. GRAY_FONT_COLOR:WrapTextInColorCode("  (quest)") end
		Row(C_Item.GetItemIconByID(itemID), DB.ItemColor(itemID):WrapTextInColorCode(DB.ItemName(itemID)) .. label,
			RateText(e.rate, e.loots, e.basis),
			function(button) ItemLinkClick(itemID, button) end,
			function(tip) tip:SetItemByID(itemID) end)
	end
end

local function RenderSearch(page)
	frame.Search:SetText(page.text or "")
	local text = page.text or ""
	if #strtrim(text) < 2 then
		Text("Search mobs, items, chests and herb or ore nodes by name.", "GameFontHighlight", 8)
		Text("You can also right-click a target's portrait and pick Show Drops.", "GameFontHighlightSmall", 12)
		local npcID = DB.UnitNpcID("target")
		local npc = npcID and DB.Npc(npcID)
		if npc then
			Header("Your target")
			Row(ICON_MOB, npc.name, "Level " .. LevelText(npc.minLevel, npc.maxLevel), function() B.OpenNpc(npcID) end, nil, npc.rank ~= 0)
		end
		return
	end
	local results, more = DB.Search(text)
	if #results == 0 then
		Text("Nothing found for \"" .. text .. "\".", "GameFontHighlight")
		return
	end
	for _, r in ipairs(results) do
		if r.kind == "item" then
			Row(C_Item.GetItemIconByID(r.id), DB.ItemColor(r.id):WrapTextInColorCode(r.name), "Item",
				function(button) ItemLinkClick(r.id, button) end, function(tip) tip:SetItemByID(r.id) end)
		elseif r.kind == "npc" then
			local npc = DB.Npc(r.id)
			Row(ICON_MOB, r.name, "Mob  ·  " .. LevelText(npc and npc.minLevel, npc and npc.maxLevel),
				function() B.OpenNpc(r.id) end, nil, npc and npc.rank ~= 0)
		else
			Row(ICON_OBJECT, r.name, "Object", function() B.OpenObject(r.id) end)
		end
	end
	if more then Text("More results: type more of the name.", "GameFontDisableSmall") end
end

local function RenderNpc(page)
	local npc = DB.Npc(page.id)
	local q = S.Npc(page.id)
	local name = (npc and npc.name) or (q and q.name) or ("NPC " .. page.id)
	Text(name, "GameFontNormalLarge", 2)
	local minL, maxL = npc and npc.minLevel or q and q.minLevel, npc and npc.maxLevel or q and q.maxLevel
	local rank = npc and npc.rank or q and q.rank or 0
	local sub = minL and ("Level " .. LevelText(minL, maxL)) or ""
	if RANK_LABEL[rank] then sub = sub .. "  ·  |T" .. SKULL .. ":14|t " .. RANK_LABEL[rank] end
	Text(sub, "GameFontHighlightSmall", 8)
	Header("Spawns")
	ZoneRows(q and q.spawns, name)
	Header("Drops")
	DropRows("k", page.id, npc and npc.drops or {})
end

local function RenderObject(page)
	local obj = DB.Object(page.id)
	local q = S.Object(page.id)
	local name = (obj and obj.name) or (q and q.name) or ("Object " .. page.id)
	Text(name, "GameFontNormalLarge", 8)
	Header("Locations")
	ZoneRows(q and q.spawns, name)
	Header("Contains")
	DropRows("o", page.id, obj and obj.drops or {})
end

local function RenderItem(page)
	local itemID = page.id
	Text(DB.ItemColor(itemID):WrapTextInColorCode("|T" .. C_Item.GetItemIconByID(itemID) .. ":20|t  " .. DB.ItemName(itemID)),
		"GameFontNormalLarge", 2)
	local price = ns.Planner.AuctionPrice(itemID)
	Text(price and ("Auction " .. C_CurrencyInfo.GetCoinTextureString(price)) or "", "GameFontHighlightSmall", 6)
	Buttons({
		{ "Plan Farming", function() ns.SafeCall("plan", ns.PlanItemOrRecipe, itemID) end },
	})
	local recipes = ns.Planner.Recipes(itemID)
	if #recipes > 0 then
		Header("Made from")
		for _, r in ipairs(recipes) do
			local parts = {}
			for _, input in ipairs(r.inputs) do parts[#parts + 1] = input.count .. " " .. DB.ItemName(input.item) end
			local how = r.kind == "u" and "Right-click" or ns.Planner.SkillName(r.skill)
			Text(("%s: %d from %s"):format(how, r.count, table.concat(parts, " + ")), "GameFontHighlightSmall", 3, 12)
		end
	end
	Header("Dropped by")
	local list = {}
	for _, src in ipairs(S.ItemSources(itemID)) do
		local rate, loots, basis = S.Rate(src, S.ItemPrior({ src }))
		list[#list + 1] = { src = src, rate = rate, loots = loots, basis = basis }
	end
	table.sort(list, function(a, b) return a.rate > b.rate end)
	if #list == 0 then Text("No known sources.", "GameFontDisableSmall") end
	for i, e in ipairs(list) do
		if i > 150 then
			Text((#list - 150) .. " more sources not shown.", "GameFontDisableSmall")
			break
		end
		local src = e.src
		if src.kind == "o" then
			local q = S.Object(src.id)
			Row(ICON_OBJECT, q and q.name or ("Object " .. src.id), RateText(e.rate, e.loots, e.basis), function() B.OpenObject(src.id) end)
		elseif src.kind == "k" or src.kind == "s" or src.kind == "p" then
			local npc = DB.Npc(src.id) or S.Npc(src.id)
			local name = npc and npc.name or ("NPC " .. src.id)
			if src.kind ~= "k" then name = name .. GRAY_FONT_COLOR:WrapTextInColorCode("  (" .. KIND_LABEL[src.kind] .. ")") end
			local level = npc and npc.minLevel and (GRAY_FONT_COLOR:WrapTextInColorCode(LevelText(npc.minLevel, npc.maxLevel) .. "   ")) or ""
			Row(ICON_MOB, name, level .. RateText(e.rate, e.loots, e.basis), function() B.OpenNpc(src.id) end, nil,
				npc and npc.rank and npc.rank ~= 0)
		end
	end
end

Render = function()
	local page = history[at] or { kind = "search" }
	width = content:GetWidth()
	y, nr, nt, nb = -6, 0, 0, 0
	frame.BackButton:SetEnabled(at > 1)
	frame.ForwardButton:SetEnabled(at < #history)
	if page.kind == "search" then
		RenderSearch(page)
	elseif page.kind == "npc" then
		RenderNpc(page)
	elseif page.kind == "item" then
		RenderItem(page)
	elseif page.kind == "object" then
		RenderObject(page)
	end
	for i = nr + 1, #rows do rows[i]:Hide() end
	for i = nt + 1, #texts do texts[i]:Hide() end
	for i = nb + 1, #buttons do buttons[i]:Hide() end
	content:SetHeight(math.max(1, -y + 8))
	frame.Scroll:SetVerticalScroll(0)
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

function B.Build()
	if frame then return end
	frame = CreateFrame("Frame", "FarmPlannerDatabaseFrame", UIParent, "ButtonFrameTemplate")
	frame:SetSize(FRAME_W, FRAME_H)
	frame:SetPoint("CENTER", -200, 40)
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:Hide()
	tinsert(UISpecialFrames, "FarmPlannerDatabaseFrame")
	if frame.SetTitle then frame:SetTitle("Mob & Drop Database") end
	if frame.SetPortraitToAsset then frame:SetPortraitToAsset("Interface\\Icons\\INV_Misc_Book_09") end

	local bg = frame:CreateTexture(nil, "BACKGROUND")
	bg:SetAtlas("character-panel-background")
	bg:SetPoint("TOPLEFT", frame.Inset)
	bg:SetPoint("BOTTOMRIGHT", frame.Inset)

	frame.BackButton = PageButton("Prev")
	frame.BackButton:SetPoint("TOPLEFT", 64, -30)
	frame.BackButton:SetScript("OnClick", B.Back)
	frame.ForwardButton = PageButton("Next")
	frame.ForwardButton:SetPoint("LEFT", frame.BackButton, "RIGHT", 2, 0)
	frame.ForwardButton:SetScript("OnClick", B.Forward)

	local search = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
	search:SetPoint("LEFT", frame.ForwardButton, "RIGHT", 10, 0)
	search:SetPoint("RIGHT", frame, "RIGHT", -14, 0)
	search:SetHeight(24)
	if search.Instructions then search.Instructions:SetText("Search mobs, items, chests, nodes") end
	local pending
	search:HookScript("OnTextChanged", function(self, userInput)
		if not userInput then return end
		searchText = self:GetText() or ""
		if pending then return end
		pending = true
		C_Timer.After(0.25, function()
			pending = false
			local page = history[at]
			if page and page.kind == "search" then
				page.text = searchText
				ns.SafeCall("database search", Render)
			else
				B.Navigate({ kind = "search", text = searchText })
			end
		end)
	end)
	frame.Search = search

	local scroll = CreateFrame("ScrollFrame", nil, frame, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", frame.Inset, "TOPLEFT", 4, -4)
	scroll:SetPoint("BOTTOMRIGHT", frame.Inset, "BOTTOMRIGHT", -26, 4)
	content = CreateFrame("Frame", nil, scroll)
	content:SetSize(FRAME_W - 50, 1)
	scroll:SetScrollChild(content)
	frame.Scroll = scroll

	local credit = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	credit:SetPoint("BOTTOMLEFT", 12, 9)
	credit:SetPoint("RIGHT", -12, 0)
	credit:SetJustifyH("LEFT")
	credit:SetWordWrap(false)
	credit:SetText("Drops: CMaNGOS (Classic), Everloot (Forever, CC BY-SA 4.0) and your loot. Spawns: QuestieDB.")
end
