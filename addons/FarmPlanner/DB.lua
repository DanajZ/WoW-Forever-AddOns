local _, ns = ...

-- The mob & drop database (Data\Database.lua, built by tools/dropdata): names of every
-- spawned NPC, lootable object and droppable item, and each NPC's and object's drops.
-- Entries stay packed strings until something asks for one.
local DB = {}
ns.DB = DB

local npcCache, objectCache = {}, {}

local function Data()
	return ns.Database or { npcs = {}, objects = {}, items = {} }
end

local function ParseDrops(packed)
	local drops = {}
	for kind, item, pct, quest in (packed or ""):gmatch("(%a)(%d+):([%d%.]+)(q?)") do
		drops[#drops + 1] = { kind = kind, itemID = tonumber(item), chance = tonumber(pct) / 100, quest = quest == "q" }
	end
	return drops
end

-- { id, name, minLevel, maxLevel, rank, drops = { { kind, itemID, chance, quest } } } or nil
function DB.Npc(id)
	local c = npcCache[id]
	if c == nil then
		local packed = Data().npcs[id]
		if packed then
			local name, minL, maxL, rank, drops = strsplit("|", packed)
			c = { id = id, name = name, minLevel = tonumber(minL), maxLevel = tonumber(maxL), rank = tonumber(rank) or 0,
				drops = ParseDrops(drops) }
		else
			c = false
		end
		npcCache[id] = c
	end
	return c or nil
end

function DB.Object(id)
	local c = objectCache[id]
	if c == nil then
		local packed = Data().objects[id]
		if packed then
			local name, drops = strsplit("|", packed)
			c = { id = id, name = name, drops = ParseDrops(drops) }
		else
			c = false
		end
		objectCache[id] = c
	end
	return c or nil
end

function DB.ItemName(itemID)
	local packed = Data().items[itemID]
	return C_Item.GetItemNameByID(itemID) or (packed and strsplit("|", packed)) or ("item " .. itemID)
end

function DB.ItemQuality(itemID)
	local q = C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(itemID)
	if q then return q end
	local packed = Data().items[itemID]
	return packed and tonumber(select(2, strsplit("|", packed))) or 1
end

function DB.ItemColor(itemID)
	local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[DB.ItemQuality(itemID)]
	return color and color.color or HIGHLIGHT_FONT_COLOR
end

-- Every NPC and object that drops an item: { { kind, id, chance, quest } }, best first.
-- A scan of the packed strings: fast enough on a click, so no reverse index is kept.
function DB.ItemSources(itemID)
	local list = {}
	local needle = itemID .. ":"
	for kindTable, isObject in pairs({ [Data().npcs] = false, [Data().objects] = true }) do
		for id, packed in pairs(kindTable) do
			if packed:find(needle, 1, true) then
				local drops = isObject and select(2, strsplit("|", packed)) or select(5, strsplit("|", packed))
				for kind, item, pct, quest in (drops or ""):gmatch("(%a)(%d+):([%d%.]+)(q?)") do
					if tonumber(item) == itemID then
						list[#list + 1] = { kind = kind, id = id, chance = tonumber(pct) / 100, quest = quest == "q" }
					end
				end
			end
		end
	end
	table.sort(list, function(a, b) return a.chance > b.chance end)
	return list
end

-- What Everloot measured on Forever for one source: { [itemID] = { loots, drops, players } }
local foreverBySource
function DB.ForeverDrops(kind, id)
	if not foreverBySource then
		foreverBySource = {}
		for itemID, packed in pairs(ns.DropData and ns.DropData.forever or {}) do
			for k, sid, loots, drops, players in packed:gmatch("(%a)(%d+):(%d+):(%d+):(%d+)") do
				local key = k .. sid
				foreverBySource[key] = foreverBySource[key] or {}
				foreverBySource[key][itemID] = { loots = tonumber(loots), drops = tonumber(drops), players = tonumber(players) }
			end
		end
	end
	return foreverBySource[kind .. id] or {}
end

---------------------------------------------------------------------------
-- Search: names containing the text, names starting with it first
---------------------------------------------------------------------------
function DB.Search(text, limit)
	text = strtrim(text or ""):lower()
	if #text < 2 then return {} end
	limit = limit or 200
	local starts, contains = {}, {}
	local function Consider(kind, id, name)
		local lower = name:lower()
		local at = lower:find(text, 1, true)
		if at then
			local list = at == 1 and starts or contains
			list[#list + 1] = { kind = kind, id = id, name = name }
		end
	end
	for id, packed in pairs(Data().items) do Consider("item", id, (strsplit("|", packed))) end
	for id, packed in pairs(Data().npcs) do Consider("npc", id, (strsplit("|", packed))) end
	for id, packed in pairs(Data().objects) do Consider("object", id, (strsplit("|", packed))) end
	local function ByName(a, b) return a.name < b.name end
	table.sort(starts, ByName)
	table.sort(contains, ByName)
	local out = {}
	for _, list in ipairs({ starts, contains }) do
		for _, r in ipairs(list) do
			if #out >= limit then return out, true end
			out[#out + 1] = r
		end
	end
	return out, false
end

-- The NPC id in a unit's GUID ("Creature-0-...-npcID-spawnUID"), or nil for players and pets
function DB.UnitNpcID(unit)
	local guid = unit and UnitGUID(unit)
	if not guid then return nil end
	local unitType, _, _, _, _, id = strsplit("-", guid)
	if unitType == "Creature" or unitType == "Vehicle" then return tonumber(id) end
end
