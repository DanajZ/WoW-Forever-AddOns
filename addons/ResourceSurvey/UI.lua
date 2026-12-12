local _, ns = ...

-- The planner window: a row of reagent buttons (action-button art), the selected
-- item's summary, and a scrolling list of zones (collapsible headers like the
-- Cooldown Settings lists) with the mobs or nodes to farm in each.
local UI = {}
ns.UI = UI
local S, P = ns.Sources, ns.Planner

local FRAME_W, FRAME_H = 620, 560
local BUTTON = 40          -- reagent button; action-button art is drawn 46x45 on a 45x45 button
local HEADER_H, LINE_H = 24, 18
local EXPANDED_BY_DEFAULT = 3

local CHILD_GAP = 14        -- extra space before a reagent's base reagents in the bar
local MAX_BUTTONS = 11

local frame
local plan                  -- { title, icon, items = { { itemID, need } }, count? } (Plans.lua)
local entries = {}          -- plan.items times the amount, expanded into base reagents (Planner.Expand)
local selected = 1
local selectedItem          -- kept by item, since the expanded list changes with your bags
local rankCache = {}
local expanded = {}         -- [area] = true/false, per selected item
local reagentButtons, headerPool, linePool, textPool = {}, {}, {}, {}
local syncingAmount         -- set while Refresh puts the plan's amount into the box
local routeTimer            -- rebuilds a saved plan's route once the amount stops changing

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function Pct(rate)
	local pct = rate * 100
	if pct >= 10 then return ("%.0f%%"):format(pct) end
	if pct >= 1 then return ("%.1f%%"):format(pct) end
	return ("%.2f%%"):format(pct)
end

local function RateText(line)
	local text = Pct(line.rate)
	if line.basis == "measured" then
		return GREEN_FONT_COLOR:WrapTextInColorCode(text .. "  " .. line.loots .. " loots")
	elseif line.basis == "classic" then
		return text .. GRAY_FONT_COLOR:WrapTextInColorCode(line.loots > 0 and ("  Classic, " .. line.loots .. " loots") or "  Classic")
	elseif line.basis == "few" then
		return text .. GRAY_FONT_COLOR:WrapTextInColorCode("  " .. line.loots .. " loots")
	end
	return GRAY_FONT_COLOR:WrapTextInColorCode("~" .. text .. "  guess")
end

local function ItemName(itemID)
	return C_Item.GetItemNameByID(itemID) or ("item " .. itemID)
end

local function QualityColor(itemID)
	local quality = C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(itemID)
	local color = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
	return color and color.color or HIGHLIGHT_FONT_COLOR
end

local function Have(itemID)
	return C_Item.GetItemCount(itemID, true) or 0
end

local function Rank(itemID)
	local r = rankCache[itemID]
	if not r then
		r = ns.SafeCall("rank", P.Rank, itemID) or { zones = {}, others = {}, vendors = {}, skipped = {}, sourceCount = 0 }
		rankCache[itemID] = r
	end
	return r
end

-- Returns true when the waypoint was set. Also used by the tracker's route stops.
local function SetWaypoint(area, x, y, label)
	local map = S.UiMap(area)
	if not (map and x and UiMapPoint and C_Map.CanSetUserWaypointOnMap and C_Map.CanSetUserWaypointOnMap(map)) then
		ns.Print("can't place a waypoint in " .. S.ZoneName(area) .. " (dungeon, or map unknown).")
		return false
	end
	C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(map, x / 100, y / 100))
	if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
	-- The same map pin link a shift-click puts in chat, printed only to your own chat frame:
	-- clicking it re-sets the waypoint and opens the map on it (Blizzard's worldmap link handler).
	local link = C_Map.GetUserWaypointHyperlink and C_Map.GetUserWaypointHyperlink()
	ns.Print(("waypoint: %s%s %.1f, %.1f%s"):format(link and (link .. " ") or "", S.ZoneName(area), x, y,
		label and (" (" .. label .. ")") or ""))
	return true
end
ns.SetWaypoint = SetWaypoint

---------------------------------------------------------------------------
-- Reagent buttons: rebuilt action-button art (CLAUDE.md, ActionButtonTemplate.xml)
---------------------------------------------------------------------------
local function ArtTexture(tex)
	tex:ClearAllPoints()
	tex:SetPoint("TOPLEFT")
	tex:SetSize(BUTTON * 46 / 45, BUTTON)
end

local function CreateReagentButton(i)
	local b = CreateFrame("Button", nil, frame.ReagentBar)
	b:SetSize(BUTTON, BUTTON)

	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAtlas("UI-HUD-ActionBar-IconFrame-Background")
	bg:SetAllPoints()
	b.Icon = b:CreateTexture(nil, "ARTWORK")
	b.Icon:SetAllPoints()
	local mask = b:CreateMaskTexture()
	mask:SetAtlas("UI-HUD-ActionBar-IconFrame-Mask", false)
	mask:SetAllPoints(b.Icon)
	b.Icon:AddMaskTexture(mask)

	b:SetNormalAtlas("UI-HUD-ActionBar-IconFrame")
	ArtTexture(b:GetNormalTexture())
	b:SetPushedAtlas("UI-HUD-ActionBar-IconFrame-Down")
	ArtTexture(b:GetPushedTexture())
	b:SetHighlightAtlas("UI-HUD-ActionBar-IconFrame-Mouseover")
	ArtTexture(b:GetHighlightTexture())
	b.Selected = b:CreateTexture(nil, "OVERLAY")
	b.Selected:SetAtlas("UI-HUD-ActionBar-IconFrame-Mouseover")
	ArtTexture(b.Selected)

	b.Count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	b.Count:SetPoint("BOTTOMRIGHT", -3, 3)

	b:SetScript("OnClick", function(self)
		selectedItem = self.itemID
		wipe(expanded)
		UI.Refresh()
	end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetItemByID(self.itemID)
		local e = self.entry
		if e and e.parentID then
			GameTooltip_AddBlankLineToTooltip(GameTooltip)
			GameTooltip_AddNormalLine(GameTooltip, "Reagent for " .. ItemName(e.parentID))
		end
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", GameTooltip_Hide)
	reagentButtons[i] = b
	return b
end

---------------------------------------------------------------------------
-- List rows (pooled)
---------------------------------------------------------------------------
local function AcquireHeader(i)
	local h = headerPool[i]
	if h then return h end
	h = CreateFrame("Button", nil, frame.Scroll.Content, "ListHeaderThreeSliceTemplate")
	h:SetHeight(HEADER_H)
	if h.SetTitleColor then
		h:SetTitleColor(false, NORMAL_FONT_COLOR)
		h:SetTitleColor(true, NORMAL_FONT_COLOR)
	end
	h:SetClickHandler(function(self, button)
		if button == "LeftButton" then
			expanded[self.zone.area] = not self.isExpanded
			UI.RefreshList()
		end
	end)

	-- waypoint: the map pin button (Blizzard's waypoint pin art), else a text button
	if C_Texture.GetAtlasInfo("Waypoint-MapPin-Untracked") then
		h.Waypoint = CreateFrame("Button", nil, h)
		h.Waypoint:SetSize(22, 22)
		h.Waypoint:SetNormalAtlas("Waypoint-MapPin-Untracked")
		h.Waypoint:SetPushedAtlas("Waypoint-MapPin-Tracked")
		h.Waypoint:SetHighlightAtlas(C_Texture.GetAtlasInfo("Waypoint-MapPin-Highlight") and "Waypoint-MapPin-Highlight"
			or "Waypoint-MapPin-Untracked", "ADD")
	else
		h.Waypoint = CreateFrame("Button", nil, h, "UIPanelButtonTemplate")
		h.Waypoint:SetSize(76, 20)
		h.Waypoint:SetText("Waypoint")
	end
	h.Waypoint:SetPoint("RIGHT", -6, 0)
	h.Waypoint:SetScript("OnClick", function(self)
		local z = self:GetParent().zone
		SetWaypoint(z.area, z.campX, z.campY, z.mobs[1] and z.mobs[1].name)
		-- and show where in the zone: every listed mob's spawn points
		local points = {}
		for _, mob in ipairs(z.mobs) do
			for _, p in ipairs(mob.points or {}) do points[#points + 1] = p end
		end
		ns.MapOverlay.Preview(z.area, points, z.name)
	end)
	h.Waypoint:SetScript("OnEnter", function(self)
		local z = self:GetParent().zone
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, "Set waypoint")
		GameTooltip_AddNormalLine(GameTooltip, "To the best camp in " .. z.name .. (z.mobs[1] and (": " .. z.mobs[1].name) or ""))
		GameTooltip:Show()
	end)
	h.Waypoint:SetScript("OnLeave", GameTooltip_Hide)

	-- one click to make this the zone the plan farms the selected item in
	h.Use = CreateFrame("Button", nil, h, "UIPanelButtonTemplate")
	h.Use:SetSize(108, 20)
	h.Use:SetPoint("RIGHT", h.Waypoint, "LEFT", -6, 0)
	h.Use:SetMotionScriptsWhileDisabled(true)
	h.Use:SetScript("OnClick", function(self)
		local z, entry = self:GetParent().zone, entries[selected]
		if not (plan and entry) then return end
		ns.Plans.Pin(plan, entry.itemID, z.area)
		ns.Print(plan.id and ("route updated: %s is now farmed in %s."):format(ItemName(entry.itemID), z.name)
			or ("%s will be farmed in %s when you save the plan."):format(ItemName(entry.itemID), z.name))
		UI.RefreshList()
	end)
	h.Use:SetScript("OnEnter", function(self)
		local entry = entries[selected]
		if not entry then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if self:IsEnabled() then
			GameTooltip_SetTitle(GameTooltip, "Farm Here")
			GameTooltip_AddNormalLine(GameTooltip, ("Make your route farm %s in %s instead. The route is rebuilt "
				.. "around it. You don't need to pick mobs: all of them in the zone count."):format(
				ItemName(entry.itemID), self:GetParent().zone.name), true)
		else
			GameTooltip_SetTitle(GameTooltip, "In Route")
			GameTooltip_AddNormalLine(GameTooltip, ("Your route farms %s here."):format(ItemName(entry.itemID)), true)
		end
		GameTooltip:Show()
	end)
	h.Use:SetScript("OnLeave", GameTooltip_Hide)
	headerPool[i] = h
	return h
end

-- The zone the plan farms an item in: the one you picked, else the one its route uses
local function PlanZone(itemID)
	if not plan then return nil end
	if plan.pins and plan.pins[itemID] then return plan.pins[itemID] end
	local saved = plan.id and ns.db.plans[plan.id]
	for _, stop in ipairs(saved and saved.route or {}) do
		if stop.kind == "farm" then
			for _, id in ipairs(stop.items) do
				if id == itemID then return stop.area end
			end
		end
	end
end

local RANK_LABEL = { [1] = "Elite", [2] = "Rare elite", [3] = "Boss", [4] = "Rare" }

local function ShowLineTooltip(self)
	local line = self.line
	if not line then return end
	local src = line.src
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, line.name)
	GameTooltip_AddNormalLine(GameTooltip, S.KIND_LABEL[src.kind] .. ((line.level and line.level ~= "") and ("  ·  level " .. line.level) or ""))
	if line.rank and RANK_LABEL[line.rank] then GameTooltip_AddErrorLine(GameTooltip, RANK_LABEL[line.rank]) end
	if line.spawns then GameTooltip_AddHighlightLine(GameTooltip, line.spawns .. " spawn points in this zone") end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	GameTooltip_AddHighlightLine(GameTooltip, "Estimated chance per loot: " .. Pct(line.rate))
	if src.fLoots then
		GameTooltip_AddNormalLine(GameTooltip, ("Forever (Everloot): %d of %d loots, %d players"):format(src.fDrops, src.fLoots, src.fPlayers or 0))
		-- Everloot's data policy asks for its credit line wherever its data appears
		local meta = ns.DropData and ns.DropData.meta
		GameTooltip_AddDisabledLine(GameTooltip, meta and meta.credit or "Data from Everloot (https://everloot.app), CC BY-SA 4.0.")
	end
	if src.oLoots then
		GameTooltip_AddNormalLine(GameTooltip, ("Your loot: %d of %d"):format(src.oDrops, src.oLoots))
	end
	if src.classic then
		GameTooltip_AddNormalLine(GameTooltip, "Classic chance: " .. Pct(src.classic) .. (src.quest and " (quest drop)" or ""))
	end
	if src.questieOnly then GameTooltip_AddNormalLine(GameTooltip, "Known dropper (QuestieDB), no rate data") end
	if line.note then GameTooltip_AddNormalLine(GameTooltip, line.note) end
	if src.fLoots and ns.DropData then
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		GameTooltip_AddDisabledLine(GameTooltip, ns.DropData.meta.credit)
	end
	if line.points then
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		GameTooltip_AddInstructionLine(GameTooltip, "Click: waypoint and its spawn area on the map")
	end
	GameTooltip:Show()
end

local function AcquireLine(i)
	local l = linePool[i]
	if l then return l end
	l = CreateFrame("Button", nil, frame.Scroll.Content)
	l:SetHeight(LINE_H)
	l:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	l:GetHighlightTexture():SetAlpha(0.35)
	-- the skull Blizzard puts on elite and too-high nameplates
	l.Skull = l:CreateTexture(nil, "ARTWORK")
	l.Skull:SetTexture("Interface\\TargetingFrame\\UI-TargetingFrame-Skull")
	l.Skull:SetSize(14, 14)
	l.Skull:SetPoint("LEFT", 5, 0)
	l.Name = l:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	l.Name:SetPoint("LEFT", 22, 0)
	l.Name:SetWidth(230)
	l.Name:SetJustifyH("LEFT")
	l.Name:SetWordWrap(false)
	l.Level = l:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	l.Level:SetPoint("LEFT", 256, 0)
	l.Level:SetWidth(60)
	l.Level:SetJustifyH("LEFT")
	l.Spawns = l:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	l.Spawns:SetPoint("LEFT", 318, 0)
	l.Spawns:SetWidth(70)
	l.Spawns:SetJustifyH("LEFT")
	l.Rate = l:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	l.Rate:SetPoint("RIGHT", -8, 0)
	l.Rate:SetJustifyH("RIGHT")
	l:SetScript("OnEnter", ShowLineTooltip)
	l:SetScript("OnLeave", GameTooltip_Hide)
	l:SetScript("OnClick", function(self)
		local line = self.line
		if line and line.points and self.area then
			local x, y = P.CampPoint(line.points)
			SetWaypoint(self.area, x, y, line.name)
			ns.MapOverlay.Preview(self.area, line.points, line.name)
		end
	end)
	linePool[i] = l
	return l
end

local function AcquireText(i)
	local t = textPool[i]
	if t then return t end
	t = frame.Scroll.Content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	t:SetJustifyH("LEFT")
	textPool[i] = t
	return t
end

---------------------------------------------------------------------------
-- Refresh
---------------------------------------------------------------------------
function UI.RefreshList()
	if not (frame and frame:IsShown() and plan) then return end
	local entry = entries[selected]
	if not entry then return end
	local r = Rank(entry.itemID)
	local content = frame.Scroll.Content
	local width = content:GetWidth()
	local y = 0
	local nh, nl, nt = 0, 0, 0
	local remaining = entry.short

	local function Text(text, font)
		nt = nt + 1
		local t = AcquireText(nt)
		t:SetFontObject(font or "GameFontNormal")
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", 6, -y - 4)
		t:SetWidth(width - 12)
		t:SetText(text)
		t:Show()
		y = y + t:GetStringHeight() + 10
	end

	local function Line(line, spawns, area)
		nl = nl + 1
		local l = AcquireLine(nl)
		l.line, l.area = line, area
		l:ClearAllPoints()
		l:SetPoint("TOPLEFT", 0, -y)
		l:SetPoint("RIGHT", content, "RIGHT")
		local name = line.name
		if line.src.kind ~= "k" and line.src.kind ~= "o" then name = name .. " (" .. S.KIND_LABEL[line.src.kind] .. ")" end
		local elite = line.rank and line.rank ~= 0
		l.Skull:SetShown(elite)
		if elite and line.rank == 4 then
			l.Skull:SetVertexColor(0.75, 0.75, 0.85)  -- rare: a silver skull, as rare nameplates are silver
		else
			l.Skull:SetVertexColor(1, 1, 1)
		end
		l.Name:SetText(name)
		l.Level:SetText(line.level ~= "" and line.level and ("Lvl " .. line.level) or "")
		l.Spawns:SetText(spawns and (spawns .. " spawns") or (line.note or ""))
		l.Rate:SetText(RateText(line))
		l:Show()
		y = y + LINE_H
	end

	-- what the zone list is for: the route picks a zone per material by itself; Farm Here overrides it
	if not entry.craft then
		local area = PlanZone(entry.itemID)
		if plan.id and area then
			local pinned = plan.pins and plan.pins[entry.itemID] == area
			Text(("Your route farms %s in %s (%s). To farm it somewhere else, click Farm Here on that zone. "
				.. "Clicking a mob only sets a waypoint."):format(ItemName(entry.itemID), S.ZoneName(area),
				pinned and "your pick" or "picked automatically"), "GameFontHighlightSmall")
		elseif not plan.id then
			Text("Save Plan builds a route that picks the best zone for each material by itself. "
				.. "Farm Here makes it use a zone you choose instead.", "GameFontHighlightSmall")
		end
	end

	if not entry.need and entry.depth == 0 then
		Text("Set an amount at the bottom to see how many clears it takes and to give a saved plan a route.",
			"GameFontDisableSmall")
	end

	if entry.craft then
		local from = {}
		for _, input in ipairs(entry.craft.inputs) do from[#from + 1] = ItemName(input.item) end
		Text(("You'll craft this with %s, so farm %s instead (next to it in the bar). "
			.. "Places the item itself drops are below, collapsed."):format(P.SkillName(entry.craft.skill),
			table.concat(from, " and ")), "GameFontHighlight")
	end

	if #r.zones == 0 then
		Text(S.Q() and "No zones found for this item with the current filters." or
			"QuestieDB isn't loaded, so spawn locations are unknown. Install or enable QuestieDB.", "GameFontHighlight")
	end

	for i, z in ipairs(r.zones) do
		nh = nh + 1
		local h = AcquireHeader(nh)
		h.zone = z
		local isExpanded = expanded[z.area]
		if isExpanded == nil then isExpanded = not entry.craft and i <= EXPANDED_BY_DEFAULT end
		h.isExpanded = isExpanded
		local per = z.perClear >= 10 and ("%.0f"):format(z.perClear) or ("%.1f"):format(z.perClear)
		local levels = ""
		if z.minLevel then
			local range = z.minLevel == z.maxLevel and tostring(z.minLevel) or (z.minLevel .. "-" .. z.maxLevel)
			-- colored like quest levels: how hard the zone's toughest mobs are for you
			local difficulty = rawget(_G, "GetCreatureDifficultyColor")
			local color = difficulty and difficulty(z.maxLevel)
			levels = " " .. (color and CreateColor(color.r, color.g, color.b):WrapTextInColorCode("(" .. range .. ")") or ("(" .. range .. ")"))
		end
		local text = ("%d. %s%s   ~%s per clear"):format(i, z.name, levels, per)
		if remaining and remaining > 0 and z.perClear > 0 then
			text = text .. (", %d clears for %d"):format(math.ceil(remaining / z.perClear), remaining)
		end
		h:SetHeaderText(text)
		h:UpdateCollapsedState(not isExpanded)
		h.Waypoint:SetShown(z.campX ~= nil and S.UiMap(z.area) ~= nil)
		-- the plan's zone for this item shows "In Plan"; any other offers "Use for Plan"
		local inPlan = PlanZone(entry.itemID) == z.area
		h.Use:SetShown(not entry.craft)
		h.Use:SetEnabled(not inPlan)
		h.Use:SetText(inPlan and (CreateAtlasMarkup and CreateAtlasMarkup("ui-questtracker-tracker-check", 14, 14) .. " In Route" or "In Route")
			or "Farm Here")
		h:ClearAllPoints()
		h:SetPoint("TOPLEFT", 0, -y)
		h:SetPoint("RIGHT", content, "RIGHT")
		h:Show()
		y = y + HEADER_H + 2
		if isExpanded then
			for _, mob in ipairs(z.mobs) do Line(mob, mob.spawns, z.area) end
			y = y + 6
		end
	end

	if #r.others > 0 then
		y = y + 6
		Text("Other sources")
		for _, line in ipairs(r.others) do Line(line, nil, nil) end
	end

	local skipped = {}
	for why, n in pairs(r.skipped) do skipped[#skipped + 1] = n .. " " .. why end
	if #skipped > 0 then
		y = y + 6
		Text("Hidden: " .. table.concat(skipped, ", ") .. ". Change this in the gear menu.", "GameFontDisableSmall")
	end

	for i = nh + 1, #headerPool do headerPool[i]:Hide() end
	for i = nl + 1, #linePool do linePool[i]:Hide() end
	for i = nt + 1, #textPool do textPool[i]:Hide() end
	content:SetHeight(math.max(1, y))
end

-- "4 Silk Cloth" / "4 Silk Cloth + 1 Coarse Thread"
local function InputsText(recipe, times)
	local parts = {}
	for _, input in ipairs(recipe.inputs) do
		parts[#parts + 1] = (input.count * (times or 1)) .. " " .. ItemName(input.item)
	end
	return table.concat(parts, " + ")
end

local function RefreshSummary()
	local entry = entries[selected]
	local itemID = entry.itemID
	local r = Rank(itemID)
	frame.ItemName:SetText(QualityColor(itemID):WrapTextInColorCode(ItemName(itemID)))

	-- line 1: how many, and where they come from in the plan
	local parts = {}
	local have = Have(itemID)
	parts[#parts + 1] = entry.need and ("Have %d / need %d"):format(have, entry.need) or ("Have %d"):format(have)
	if entry.converted > 0 then
		parts[#parts + 1] = ("%d from your %s (right-click)"):format(entry.converted, ItemName(entry.convertFrom))
	end
	if entry.crafts then
		parts[#parts + 1] = ("craft %d with %s from %s"):format(entry.crafts * entry.craft.count,
			P.SkillName(entry.craft.skill), InputsText(entry.craft, entry.crafts))
	elseif entry.craft then
		parts[#parts + 1] = ("%s: %d from %s"):format(P.SkillName(entry.craft.skill), entry.craft.count, InputsText(entry.craft))
	end
	if entry.parentID then parts[#parts + 1] = "for " .. ItemName(entry.parentID) end
	frame.ItemInfo:SetText(table.concat(parts, "   ·   "))

	-- line 2: buying it, and the other ways to make it
	parts = {}
	local price = P.AuctionPrice(itemID)
	if price then parts[#parts + 1] = "Auction " .. C_CurrencyInfo.GetCoinTextureString(price) end
	local v = r.vendors[1]
	if v then
		parts[#parts + 1] = "Sold by " .. v.name .. (v.zone and (" (" .. v.zone .. ")") or "")
			.. (#r.vendors > 1 and (" and " .. (#r.vendors - 1) .. " more") or "")
	end
	for _, recipe in ipairs(P.Recipes(itemID)) do
		if recipe.kind == "u" then
			parts[#parts + 1] = ("Right-click %s: %d"):format(InputsText(recipe), recipe.count)
		elseif recipe ~= entry.craft then
			parts[#parts + 1] = ("%s: %d from %s"):format(P.SkillName(recipe.skill), recipe.count, InputsText(recipe))
		end
	end
	frame.ItemInfo2:SetText(table.concat(parts, "   ·   "))
end

function UI.Refresh()
	if not (frame and frame:IsShown() and plan) then return end
	UI.SyncAmount()
	entries = ns.SafeCall("expand", P.Expand, ns.Plans.Roots(plan)) or {}
	if #entries == 0 then return end
	selected = 1
	for i, e in ipairs(entries) do
		if e.itemID == selectedItem then selected = i end
	end
	selectedItem = entries[selected].itemID

	local x, shown = 0, math.min(#entries, MAX_BUTTONS)
	for i = 1, shown do
		local entry = entries[i]
		local b = reagentButtons[i] or CreateReagentButton(i)
		if i > 1 and entry.depth > entries[i - 1].depth then x = x + CHILD_GAP end
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", x, 0)
		x = x + BUTTON + 8
		b.index, b.itemID, b.entry = i, entry.itemID, entry
		b.Icon:SetTexture(C_Item.GetItemIconByID(entry.itemID))
		local have = entry.have
		b.Count:SetText(entry.need and (have .. "/" .. entry.need) or (have > 0 and have or ""))
		if entry.need and (entry.short or 0) == 0 then
			b.Count:SetTextColor(GREEN_FONT_COLOR:GetRGB())
		else
			b.Count:SetTextColor(HIGHLIGHT_FONT_COLOR:GetRGB())
		end
		b.Selected:SetShown(i == selected)
		b:Show()
	end
	for i = shown + 1, #reagentButtons do reagentButtons[i]:Hide() end
	if #entries > MAX_BUTTONS then ns.Log("plan has " .. #entries .. " items; showing " .. MAX_BUTTONS) end
	if frame.SetTitle then frame:SetTitle("Resource Survey: " .. plan.title) end
	-- the crafted item's icon (the recipe schematic's own icon was what left this empty)
	if frame.SetPortraitToAsset then frame:SetPortraitToAsset(ns.Plans.Icon(plan)) end
	RefreshSummary()
	UI.UpdateSaveButton()
	UI.RefreshList()
end

---------------------------------------------------------------------------
-- Amount: how many crafts of a recipe, or how many of a single item to have
---------------------------------------------------------------------------
function UI.SyncAmount()
	local box = frame.Amount
	local recipe = ns.Plans.IsRecipe(plan)
	frame.AmountLabel:SetText(recipe and "Crafts" or "Amount")
	syncingAmount = true
	box:SetMinMaxValues(recipe and 1 or 0, ns.MAX_COUNT)
	if not box:HasFocus() then box:SetValue(plan.count or (recipe and 1 or 0)) end
	syncingAmount = false
end

function UI.SetCount(value)
	if syncingAmount or not plan then return end
	value = (value and value > 0) and value or nil
	if plan.count == value then return end
	plan.count = value
	local saved = plan.id and ns.db.plans[plan.id]
	if saved then
		saved.count = value
		-- the route covers what is still short, so it follows the amount; wait for the typing to stop
		if routeTimer then routeTimer:Cancel() end
		routeTimer = C_Timer.NewTimer(0.6, function()
			routeTimer = nil
			ns.SafeCall("route", ns.Plans.BuildRoute, saved)
		end)
	end
	UI.Refresh()
end

-- A saved plan's amount was changed elsewhere (the map tab): the planner follows when it shows that plan
function UI.SavedCountChanged(id, count)
	if plan and plan.id == id then
		plan.count = count
		UI.Refresh()
	end
end

local function ShowAmountTooltip(owner)
	if not plan then return end
	GameTooltip:SetOwner(owner, "ANCHOR_TOP")
	if ns.Plans.IsRecipe(plan) then
		GameTooltip_SetTitle(GameTooltip, "Crafts")
		GameTooltip_AddNormalLine(GameTooltip, "How many times you want to craft " .. plan.title
			.. ". The reagents needed are multiplied by it.", true)
	else
		GameTooltip_SetTitle(GameTooltip, "Amount")
		GameTooltip_AddNormalLine(GameTooltip, "How many " .. plan.title .. " you want to have, counting what's "
			.. "in your bags and bank. 0: no target, just where it drops.", true)
	end
	if plan.id then GameTooltip_AddNormalLine(GameTooltip, "The saved plan and its route follow it.", true) end
	GameTooltip_AddInstructionLine(GameTooltip, "Mouse wheel: change by 1, shift: by 10")
	GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function ClearRanks()
	wipe(rankCache)
	ns.Plans.ClearCache()
	UI.Refresh()
end

local function BuildWindow()
	frame = CreateFrame("Frame", "ResourceSurveyFrame", UIParent, "ButtonFrameTemplate")
	frame:SetSize(FRAME_W, FRAME_H)
	frame:SetPoint("CENTER", 120, 40)
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:Hide()
	tinsert(UISpecialFrames, "ResourceSurveyFrame")

	local bg = frame:CreateTexture(nil, "BACKGROUND")
	bg:SetAtlas("character-panel-background")
	bg:SetPoint("TOPLEFT", frame.Inset)
	bg:SetPoint("BOTTOMRIGHT", frame.Inset)

	local gear = CreateFrame("DropdownButton", nil, frame, "UIPanelIconDropdownButtonTemplate")
	gear:SetPoint("TOPRIGHT", -10, -30)
	gear:SetupMenu(function(_, root)
		root:CreateCheckbox("Include elite and rare mobs",
			function() return ns.db.includeElites end,
			function() ns.db.includeElites = not ns.db.includeElites; ClearRanks() end)
		local levels = root:CreateButton("Highest mob level")
		for _, n in ipairs({ 0, 2, 4, 6, 10 }) do
			levels:CreateRadio(n == 0 and "My level" or ("My level +" .. n),
				function() return ns.db.levelsAbove == n end,
				function() ns.db.levelsAbove = n; ClearRanks() end)
		end
		root:CreateCheckbox("Break crafted reagents into base reagents",
			function() return ns.db.expandCrafts end,
			function() ns.db.expandCrafts = not ns.db.expandCrafts; UI.Refresh() end)
		root:CreateDivider()
		local saved = root:CreateButton("Saved plans")
		local list = ns.Plans.List()
		if #list == 0 then saved:CreateTitle("None yet: press Save Plan") end
		for _, p in ipairs(list) do
			local entry = saved:CreateButton(p.title .. (p.tracked and " (tracked)" or ""), function() UI.ShowSaved(p) end)
			entry:CreateButton("Open", function() UI.ShowSaved(p) end)
			entry:CreateButton("Show on Map", function() ns.MapPanel.Open(p) end)
			entry:CreateButton(p.tracked and "Untrack" or "Track", function()
				ns.Plans.SetTracked(p.id, not p.tracked)
				UI.UpdateSaveButton()
			end)
			entry:CreateButton("Delete", function()
				ns.Plans.Delete(p.id)
				if plan and plan.id == p.id then plan.id = nil end
				UI.UpdateSaveButton()
			end)
		end
		root:CreateButton("Recalculate", ClearRanks)
		root:CreateButton("Plan selected recipe", function() ns.SafeCall("recipe", ns.PlanSelectedRecipe) end)
		root:CreateButton("Forget my recorded loot"):CreateButton("Yes, delete all recorded loot", function() SlashCmdList.RESOURCESURVEY("forget yes") end)
	end)

	local bar = CreateFrame("Frame", nil, frame)
	bar:SetPoint("TOPLEFT", frame.Inset, "TOPLEFT", 10, -10)
	bar:SetSize(FRAME_W - 40, BUTTON)
	frame.ReagentBar = bar

	local name = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	name:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -10)
	name:SetPoint("RIGHT", frame.Inset, "RIGHT", -10, 0)
	name:SetJustifyH("LEFT")
	frame.ItemName = name
	local info = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	info:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -4)
	info:SetPoint("RIGHT", frame.Inset, "RIGHT", -10, 0)
	info:SetJustifyH("LEFT")
	frame.ItemInfo = info
	local info2 = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	info2:SetPoint("TOPLEFT", info, "BOTTOMLEFT", 0, -3)
	info2:SetPoint("RIGHT", frame.Inset, "RIGHT", -10, 0)
	info2:SetJustifyH("LEFT")
	info2:SetWordWrap(false)
	frame.ItemInfo2 = info2

	local scroll = CreateFrame("ScrollFrame", nil, frame, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", frame.Inset, "TOPLEFT", 6, -BUTTON - 78)
	scroll:SetPoint("BOTTOMRIGHT", frame.Inset, "BOTTOMRIGHT", -26, 6)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(FRAME_W - 70, 1)
	scroll:SetScrollChild(content)
	scroll.Content = content
	frame.Scroll = scroll

	local save = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	save:SetSize(130, 22)
	save:SetPoint("BOTTOMRIGHT", -3, 4)
	save:SetScript("OnClick", function()
		if not plan then return end
		local savedPlan = plan.id and ns.db.plans[plan.id]
		if not savedPlan then
			savedPlan = ns.SafeCall("save", ns.Plans.Save, plan)
			if savedPlan then
				ns.Print(("saved %s: a route of %d steps. It's in the map's Resource Survey tab.")
					:format(savedPlan.title, #(savedPlan.route or {})))
			end
		end
		UI.UpdateSaveButton()
		if savedPlan then
			frame:Hide()
			ns.SafeCall("open map", ns.MapPanel.Open, savedPlan)
		end
	end)
	frame.SaveButton = save

	-- the amount, placed like the craft count box left of the profession window's Create button
	local amount = CreateFrame("EditBox", nil, frame, "NumericInputSpinnerTemplate")
	amount:SetPoint("RIGHT", save, "LEFT", -30, 0)
	amount.clampIfInputExceedsRange = true
	amount:SetOnValueChangedCallback(function(_, value) UI.SetCount(value) end)
	for _, region in ipairs({ amount, amount.MouseWheelCatcher }) do
		if region then
			region:HookScript("OnEnter", function() ShowAmountTooltip(amount) end)
			region:HookScript("OnLeave", GameTooltip_Hide)
		end
	end
	frame.Amount = amount
	local amountLabel = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	amountLabel:SetPoint("RIGHT", amount, "LEFT", -34, 0)
	frame.AmountLabel = amountLabel

	local credit = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	credit:SetPoint("BOTTOMLEFT", 12, 9)
	credit:SetPoint("RIGHT", amountLabel, "LEFT", -12, 0)
	credit:SetJustifyH("LEFT")
	credit:SetWordWrap(false)
	credit:SetText("Data from Everloot (https://everloot.app), CC BY-SA 4.0  ·  Classic rates: CMaNGOS  ·  Spawns: QuestieDB  ·  Recipes: Forever game files")

	-- Counts follow your bags; names fill in as the client caches items.
	local pending
	local function Soon()
		if pending then return end
		pending = true
		C_Timer.After(0.3, function()
			pending = false
			UI.Refresh()
		end)
	end
	frame:RegisterEvent("BAG_UPDATE_DELAYED")
	frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
	frame:SetScript("OnEvent", Soon)
	frame:SetScript("OnShow", function()
		wipe(rankCache)  -- new loot may have been recorded since the last look
		UI.Refresh()
	end)
end

function UI.Show(newPlan)
	if not frame then BuildWindow() end
	-- a recipe you already saved opens as that saved plan (its route, its zone picks)
	if not newPlan.id then
		for _, saved in pairs(ns.db.plans) do
			if saved.title == newPlan.title then
				newPlan.id, newPlan.pins = saved.id, saved.pins
				saved.outputItemID = saved.outputItemID or newPlan.outputItemID
				-- no amount asked for: keep the saved one; a new amount (/survey 20 <item>) updates the plan
				if newPlan.count == nil then
					newPlan.count = saved.count
				elseif newPlan.count ~= saved.count then
					saved.count = newPlan.count > 0 and newPlan.count or nil
					ns.SafeCall("route", ns.Plans.BuildRoute, saved)
				end
			end
		end
	end
	plan, selected, selectedItem = newPlan, 1, nil
	wipe(expanded)
	wipe(rankCache)
	frame:Show()
	UI.Refresh()
end

function UI.UpdateSaveButton()
	if not (frame and plan) then return end
	local savedPlan = plan.id and ns.db.plans[plan.id]
	frame.SaveButton:SetText(savedPlan and "Show on Map" or "Save Plan")
end

-- Opens a saved plan; saving and pins then apply to it
function UI.ShowSaved(saved)
	UI.Show({ id = saved.id, title = saved.title, icon = saved.icon, outputItemID = saved.outputItemID,
		items = saved.items, pins = saved.pins, count = saved.count })
end

function UI.Toggle()
	if not frame then BuildWindow() end
	if frame:IsShown() then
		frame:Hide()
	elseif plan then
		frame:Show()
	else
		ns.Print("nothing planned yet. /survey <item>, /survey recipe, or the Farm button in your profession window.")
	end
end

function UI.Describe()
	if not plan then return "none" end
	local ids = {}
	for _, e in ipairs(entries) do
		ids[#ids + 1] = string.rep(">", e.depth) .. e.itemID .. (e.need and (" " .. e.have .. "/" .. e.need
			.. (e.converted > 0 and (" conv " .. e.converted) or "") .. (e.crafts and (" craft " .. e.crafts) or "")) or "")
	end
	return plan.title .. " x" .. tostring(plan.count or "-") .. " [" .. table.concat(ids, ", ") .. "], selected " .. tostring(selectedItem)
end
