local _, ns = ...

-- Records as the exporter writes them (field list per kind at the top of each builder in
-- tools/dropdata/worldgazetteer.py), plus helpers that unpack their flat arrays into readable lists.
local R = {}
ns.Records = R

local abs = math.abs
R.DROP_KIND = { "kill", "skin", "pickpocket", "object", "item", "fishing", "disenchant" }

-- The raw record (shared; don't modify it), or nil
function R.Get(kind, id)
	local def = ns.Kinds.Get(kind)
	if not (def and id) then return nil end
	return ns.Store.Get(def.letter .. "-" .. id)
end

-- A name for anything; items prefer the client's (localized) name
function R.Name(kind, id)
	local def = ns.Kinds.Get(kind)
	if not def then return tostring(id) end
	if def.key == "item" then
		local name = C_Item.GetItemNameByID(id)
		if name then return name end
	end
	local index = ns.Index.Get(def.index)
	local name = index and index:Name(id)
	if name then return name end
	if def.key == "zone" then
		name = C_Map.GetAreaInfo and C_Map.GetAreaInfo(id)
		if name then return name end
	end
	return def.one .. " " .. id
end

---------------------------------------------------------------------------
-- Flat arrays
---------------------------------------------------------------------------
local function Chance(value)
	return abs(value) / 10000, value < 0
end
R.Chance = Chance

-- kind, id, chance triples -> { { kind = "kill", id, chance (0..1), quest } }
function R.Triples(flat)
	local out = {}
	for i = 1, #(flat or {}) - 2, 3 do
		local chance, quest = Chance(flat[i + 2])
		out[#out + 1] = { kind = R.DROP_KIND[flat[i]] or "?", id = flat[i + 1], chance = chance, quest = quest }
	end
	return out
end

-- id, chance pairs -> { { id, chance, quest } }
function R.ChancePairs(flat)
	local out = {}
	for i = 1, #(flat or {}) - 1, 2 do
		local chance, quest = Chance(flat[i + 1])
		out[#out + 1] = { id = flat[i], chance = chance, quest = quest }
	end
	return out
end

-- Groups a flat array into rows with the given field names: R.Rows(r.ven, "item", "max")
function R.Rows(flat, ...)
	local names = { ... }
	local width = #names
	local out = {}
	for i = 1, #(flat or {}) - width + 1, width do
		local row = {}
		for j, name in ipairs(names) do row[name] = flat[i + j - 1] end
		out[#out + 1] = row
	end
	return out
end

---------------------------------------------------------------------------
-- Zones and spawns
---------------------------------------------------------------------------
-- name, uiMapID (nil without a map) of a zone id (an AreaTable id)
function R.Zone(area)
	local record = R.Get("zone", area)
	return R.Name("zone", area), record and record.ui
end

-- { { area, name, uiMap, points = { { x, y } } (percent), count } }, most spawns first
function R.Spawns(sp)
	local out = {}
	for area, value in pairs(sp or {}) do
		local name, uiMap = R.Zone(area)
		local entry = { area = area, name = name, uiMap = uiMap, points = {}, count = 0 }
		if type(value) == "table" then
			for i = 1, #value - 1, 2 do
				entry.points[#entry.points + 1] = { value[i] / 10, value[i + 1] / 10 }
			end
			entry.count = #entry.points
		else
			entry.count = value
		end
		out[#out + 1] = entry
	end
	table.sort(out, function(a, b)
		if a.count ~= b.count then return a.count > b.count end
		return a.area < b.area
	end)
	return out
end

---------------------------------------------------------------------------
-- Drops, both directions
---------------------------------------------------------------------------
local function ByChance(a, b)
	if a.chance ~= b.chance then return a.chance > b.chance end
	return a.id < b.id
end

-- Every source of an item: { { kind, id, chance, quest } }, best chance first.
-- kind: kill / skin / pickpocket (id = creature), object, item (a container), fishing (id = zone), disenchant (id = item)
function R.ItemSources(itemID)
	local r = R.Get("item", itemID)
	local list = R.Triples(r and r.src)
	table.sort(list, ByChance)
	return list
end

-- A creature's drops: { { kind = kill / skin / pickpocket, itemID, chance, quest } }, best first
function R.NpcDrops(npcID)
	local r = R.Get("npc", npcID)
	local list = R.Triples(r and r.loot)
	for _, d in ipairs(list) do d.itemID = d.id end
	table.sort(list, ByChance)
	return list
end

-- An object's contents: { { kind = "object", itemID, chance, quest } }
function R.ObjectDrops(objectID)
	local r = R.Get("object", objectID)
	local list = R.ChancePairs(r and r.loot)
	for _, d in ipairs(list) do d.kind, d.itemID = "object", d.id end
	table.sort(list, ByChance)
	return list
end
