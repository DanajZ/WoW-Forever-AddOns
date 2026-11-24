local ADDON_NAME, ns = ...

-- Turns an item's sources into zones ranked for farming.
--   zone score = sum over its sources of (spawns in the zone x chance per loot x fitness)
--   fitness    = 0 for friendly mobs or ones too far above you, lower for elites/rares
-- "per clear" is the same sum without the fitness factor: how many of the item
-- killing (or gathering) everything in the zone once should give.
local P = {}
ns.Planner = P
local S = ns.Sources

local RANK_FACTOR = { [0] = 1, [1] = 0.25, [2] = 0.05, [3] = 0.1, [4] = 0.05 }  -- normal, elite, rare elite, boss, rare
local RANK_LABEL = { [1] = "elite", [2] = "rare elite", [3] = "boss", [4] = "rare" }
local FACTION_LETTER = { Alliance = "A", Horde = "H" }
local MAX_ZONES = 12

local function LevelText(npc)
	if not npc.minLevel then return "" end
	if npc.maxLevel and npc.maxLevel ~= npc.minLevel then return npc.minLevel .. "-" .. npc.maxLevel end
	return tostring(npc.minLevel)
end

-- 0..1: how well a mob suits the player. Returns factor and, when 0, why.
local function Fitness(npc, kind)
	if type(npc.friendly) == "string" then
		local mine = FACTION_LETTER[UnitFactionGroup("player")]
		if mine and npc.friendly:find(mine, 1, true) then return 0, "friendly" end
	end
	if kind == "p" and select(2, UnitClass("player")) ~= "ROGUE" then return 0, "rogues only" end
	local level = npc.maxLevel or npc.minLevel
	if level and level > UnitLevel("player") + ns.db.levelsAbove then return 0, "too high" end
	local rank = npc.rank or 0
	if rank ~= 0 and not ns.db.includeElites then return 0, RANK_LABEL[rank] or "elite" end
	return RANK_FACTOR[rank] or 0.1
end

local function CountSpawns(spawns)
	local zones = {}
	for area, points in pairs(spawns or {}) do
		if type(points) == "table" and #points > 0 then zones[area] = points end
	end
	return zones
end

-- The spawn point nearest the middle of a mob's points in one zone: a waypoint inside the camp.
function P.CampPoint(points)
	local sx, sy, n = 0, 0, 0
	for _, p in ipairs(points) do
		if p[1] and p[1] >= 0 then sx, sy, n = sx + p[1], sy + p[2], n + 1 end
	end
	if n == 0 then return nil end
	local cx, cy = sx / n, sy / n
	local best, bestD
	for _, p in ipairs(points) do
		if p[1] and p[1] >= 0 then
			local d = (p[1] - cx) ^ 2 + (p[2] - cy) ^ 2
			if not bestD or d < bestD then best, bestD = p, d end
		end
	end
	if best then return best[1], best[2] end
end

function P.Rank(itemID)
	local sources = S.ItemSources(itemID)
	local prior = S.ItemPrior(sources)
	local zones, zoneList, others, skipped = {}, {}, {}, {}

	local function Zone(area)
		local z = zones[area]
		if not z then
			z = { area = area, name = S.ZoneName(area), uiMap = S.UiMap(area), score = 0, perClear = 0, mobs = {} }
			zones[area] = z
			zoneList[#zoneList + 1] = z
		end
		return z
	end

	for _, src in ipairs(sources) do
		local rate, loots, basis = S.Rate(src, prior)
		local line = { src = src, rate = rate, loots = loots, basis = basis }
		if src.kind == "k" or src.kind == "s" or src.kind == "p" then
			local npc = S.Npc(src.id)
			line.name = npc and npc.name or ("NPC " .. src.id)
			local fit, why = 1, nil
			if npc then fit, why = Fitness(npc, src.kind) end
			line.level = npc and LevelText(npc) or ""
			line.rank = npc and npc.rank or 0
			local spawnZones = npc and CountSpawns(npc.spawns)
			if fit == 0 then
				skipped[why] = (skipped[why] or 0) + 1
			elseif not spawnZones or not next(spawnZones) then
				line.note = "spawn points unknown"
				others[#others + 1] = line
			else
				for area, points in pairs(spawnZones) do
					local z = Zone(area)
					local mob = setmetatable({ spawns = #points, points = points, fit = fit }, { __index = line })
					z.mobs[#z.mobs + 1] = mob
					z.score = z.score + #points * rate * fit
					z.perClear = z.perClear + #points * rate
					-- the zone's level range, from the mobs listed in it
					if npc.minLevel then
						z.minLevel = math.min(z.minLevel or npc.minLevel, npc.minLevel)
						z.maxLevel = math.max(z.maxLevel or 0, npc.maxLevel or npc.minLevel)
					end
				end
			end
		elseif src.kind == "o" then
			local obj = S.Object(src.id)
			line.name = obj and obj.name or ("object " .. src.id)
			line.level = ""
			local spawnZones = obj and CountSpawns(obj.spawns)
			if not spawnZones or not next(spawnZones) then
				line.note = "locations unknown"
				others[#others + 1] = line
			else
				for area, points in pairs(spawnZones) do
					local z = Zone(area)
					z.mobs[#z.mobs + 1] = setmetatable({ spawns = #points, points = points, fit = 1 }, { __index = line })
					z.score = z.score + #points * rate
					z.perClear = z.perClear + #points * rate
				end
			end
		elseif src.kind == "i" then
			line.name = C_Item.GetItemNameByID(src.id) or ("item " .. src.id)
			line.level, line.note = "", "inside this container"
			others[#others + 1] = line
		elseif src.kind == "f" then
			line.name = "Fishing in " .. S.ZoneName(src.id)
			line.level = ""
			others[#others + 1] = line
		end
	end

	for _, z in ipairs(zoneList) do
		table.sort(z.mobs, function(a, b) return a.spawns * a.rate * a.fit > b.spawns * b.rate * b.fit end)
		local best = z.mobs[1]
		if best and best.points then z.campX, z.campY = P.CampPoint(best.points) end
	end
	table.sort(zoneList, function(a, b) return a.score > b.score end)
	for i = #zoneList, MAX_ZONES + 1, -1 do zoneList[i] = nil end
	table.sort(others, function(a, b) return a.rate > b.rate end)

	local vendors = {}
	for _, id in ipairs(S.ItemField(itemID, "vendors") or {}) do
		local npc = S.Npc(id)
		if npc then
			local area = npc.spawns and next(npc.spawns)
			vendors[#vendors + 1] = { name = npc.name, area = area, zone = area and S.ZoneName(area) }
		end
	end

	return { itemID = itemID, zones = zoneList, others = others, vendors = vendors, skipped = skipped, sourceCount = #sources }
end

---------------------------------------------------------------------------
-- Auction price through Auctionator, when it's installed
---------------------------------------------------------------------------
function P.AuctionPrice(itemID)
	local auctionator = rawget(_G, "Auctionator")
	local api = auctionator and auctionator.API and auctionator.API.v1
	if not (api and api.GetAuctionPriceByItemID) then return nil end
	local ok, price = pcall(api.GetAuctionPriceByItemID, ADDON_NAME, itemID)
	return ok and price or nil
end

---------------------------------------------------------------------------
-- Recipes and conversions (Data\Drops.lua recipes, from Forever's game files)
--   craft ("c"): a profession recipe; needs of its output turn into needs of its reagents
--   use   ("u"): a right-click conversion (1 Greater Essence -> 3 Lesser, 2 Lesser -> 1
--                Greater); only ever spends items you already have
---------------------------------------------------------------------------
local NO_AUTO_CRAFT_SKILL = { [171] = true }  -- Alchemy transmutes: the item is normally farmed itself
local MAX_DEPTH = 4
local recipeCache = {}

function P.Recipes(itemID)
	local list = recipeCache[itemID]
	if not list then
		list = {}
		local packed = ns.DropData and ns.DropData.recipes and ns.DropData.recipes[itemID]
		for way in (packed or ""):gmatch("[^|]+") do
			local kind, spell, count, skill, inputs = way:match("^(%a)(%d+):(%d+):(%d+):(.+)$")
			if kind then
				local r = { kind = kind, spell = tonumber(spell), count = tonumber(count), skill = tonumber(skill), inputs = {} }
				for item, n in inputs:gmatch("(%d+)%*(%d+)") do
					r.inputs[#r.inputs + 1] = { item = tonumber(item), count = tonumber(n) }
				end
				list[#list + 1] = r
			end
		end
		recipeCache[itemID] = list
	end
	return list
end

-- The profession recipe used to break an item into its reagents, if any
function P.CraftRecipe(itemID)
	if not ns.db.expandCrafts then return nil end
	for _, r in ipairs(P.Recipes(itemID)) do
		if r.kind == "c" and not NO_AUTO_CRAFT_SKILL[r.skill] then return r end
	end
end

function P.SkillName(skill)
	return ns.DropData and ns.DropData.skills and ns.DropData.skills[skill] or "Crafting"
end

-- Flattens a plan's items into what to gather, parent first then its reagents:
--   { itemID, depth, parentID, need?, have, short?, converted, convertFrom?, crafts?, craft? }
-- Bag counts are shared across the plan, so an item two reagents both use isn't counted twice.
-- need = nil (planning a single item) lists the base reagents without quantities.
function P.Expand(roots)
	local entries, byItem, stock = {}, {}, {}
	local function Stock(id)
		if stock[id] == nil then stock[id] = C_Item.GetItemCount(id, true) or 0 end
		return stock[id]
	end
	local function Entry(id, depth, parentID)
		local e = byItem[id]
		if not e then
			e = { itemID = id, depth = depth, parentID = parentID, have = Stock(id), converted = 0 }
			byItem[id] = e
			entries[#entries + 1] = e
		end
		return e
	end

	local path = {}
	local function Need(id, qty, depth, parentID)
		local e = Entry(id, depth, parentID)
		local craft = depth < MAX_DEPTH and not path[id] and P.CraftRecipe(id)
		if qty == nil then
			if craft then
				e.craft = craft
				path[id] = true
				for _, input in ipairs(craft.inputs) do Need(input.item, nil, depth + 1, id) end
				path[id] = nil
			end
			return
		end

		e.need = (e.need or 0) + qty
		local take = math.min(Stock(id), qty)
		stock[id] = stock[id] - take
		local short = qty - take

		for _, r in ipairs(P.Recipes(id)) do
			if short <= 0 then break end
			local input = r.kind == "u" and #r.inputs == 1 and r.inputs[1]
			if input and not path[input.item] then
				local uses = math.min(math.ceil(short / r.count), math.floor(Stock(input.item) / input.count))
				if uses > 0 then
					stock[input.item] = stock[input.item] - uses * input.count
					local made = math.min(uses * r.count, short)
					e.converted = e.converted + made
					e.convertFrom = input.item
					short = short - made
				end
			end
		end

		e.short = (e.short or 0) + short
		if short > 0 and craft then
			local crafts = math.ceil(short / craft.count)
			e.craft, e.crafts = craft, (e.crafts or 0) + crafts
			path[id] = true
			for _, input in ipairs(craft.inputs) do Need(input.item, crafts * input.count, depth + 1, id) end
			path[id] = nil
		end
	end

	for _, root in ipairs(roots) do Need(root.itemID, root.need, 0, nil) end
	return entries
end

---------------------------------------------------------------------------
-- What to plan: an item, a recipe item's reagents, or a profession recipe
---------------------------------------------------------------------------
local RECIPE_CLASS = 9

-- count: how many crafts (recipe) or how many of the item to have; nil keeps a saved plan's amount
function ns.PlanRecipe(recipeID, count)
	local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
	if not ok or not schematic then
		ns.Print("couldn't read the reagents of recipe " .. tostring(recipeID) .. ".")
		return
	end
	local items = {}
	local basic = Enum.CraftingReagentType and Enum.CraftingReagentType.Basic
	for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
		local reagent = slot.reagents and slot.reagents[1]
		if reagent and reagent.itemID and slot.required ~= false
			and (basic == nil or slot.reagentType == nil or slot.reagentType == basic) then
			items[#items + 1] = { itemID = reagent.itemID, need = slot.quantityRequired }
		end
	end
	if #items == 0 then
		ns.Print((schematic.name or "That recipe") .. " has no reagents to farm.")
		return
	end
	-- the crafted item's icon: the schematic's own icon field isn't a usable texture on this client
	local output = schematic.outputItemID
	ns.UI.Show({ title = schematic.name or ("Recipe " .. recipeID), outputItemID = output,
		icon = output and C_Item.GetItemIconByID(output), items = items, count = count })
end

function ns.PlanItemOrRecipe(itemID, count)
	local _, _, _, _, icon, classID = C_Item.GetItemInfoInstant(itemID)
	if classID == RECIPE_CLASS then
		local spellID = S.ItemField(itemID, "teachesSpell")
		if not spellID and C_Item.GetItemSpell then spellID = select(2, C_Item.GetItemSpell(itemID)) end
		if spellID then
			ns.PlanRecipe(spellID, count)
			return
		end
		ns.Print("couldn't tell which recipe that item teaches; planning the item itself.")
	end
	ns.UI.Show({ title = C_Item.GetItemNameByID(itemID) or ("Item " .. itemID), outputItemID = itemID, icon = icon,
		items = { { itemID = itemID } }, count = count })
end

function ns.PlanSelectedRecipe()
	local form = ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.SchematicForm
	local info = form and form:GetRecipeInfo()
	if not info then
		ns.Print("open your profession window and select a recipe first.")
		return
	end
	-- the amount in the profession window's craft count box, when it's above 1
	local count
	local box = ProfessionsFrame.CraftingPage.CreateMultipleInputBox
	if box and box:IsShown() and box.GetValue then
		local ok, n = pcall(box.GetValue, box)
		if ok and type(n) == "number" and n > 1 then count = n end
	end
	ns.PlanRecipe(info.recipeID, count)
end
