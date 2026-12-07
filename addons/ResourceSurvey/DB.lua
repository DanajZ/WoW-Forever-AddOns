local _, ns = ...

-- The mob & drop database, now WorldGazetteer's (a required dependency). This adapter keeps the
-- shapes the rest of ResourceSurvey was written against:
--   DB.Npc(id)    { id, name, minLevel, maxLevel, rank, drops = { { kind = "k"|"s"|"p", itemID, chance, quest } } }
--   DB.Object(id) { id, name, drops = { { kind = "o", itemID, chance, quest } } }
--   DB.ItemSources(itemID)  { { kind = "k"|"s"|"p"|"o", id, chance, quest } }, best first
-- Chances are 0..1.
local DB = {}
ns.DB = DB

local KIND = { kill = "k", skin = "s", pickpocket = "p", object = "o" }
local MIN_CHANCE = 0.005 -- the planner's fallback sources: what the old database kept (0.5%+)

local npcCache, objectCache = {}, {}

local function FDB()
	local api = rawget(_G, "WorldGazetteer")
	return api and api.IsReady() and api or nil
end

function DB.Ready()
	return FDB() ~= nil
end

function DB.Npc(id)
	local c = npcCache[id]
	if c == nil then
		local api = FDB()
		local r = api and api.Get("npc", id)
		if r then
			local drops = {}
			for _, d in ipairs(api.NpcDrops(id)) do
				drops[#drops + 1] = { kind = KIND[d.kind], itemID = d.itemID, chance = d.chance, quest = d.quest }
			end
			c = { id = id, name = r.n, minLevel = r.lmin, maxLevel = r.lmax, rank = r.rank or 0, drops = drops }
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
		local api = FDB()
		local r = api and api.Get("object", id)
		if r then
			local drops = {}
			for _, d in ipairs(api.ObjectDrops(id)) do
				drops[#drops + 1] = { kind = "o", itemID = d.itemID, chance = d.chance, quest = d.quest }
			end
			c = { id = id, name = r.n, drops = drops }
		else
			c = false
		end
		objectCache[id] = c
	end
	return c or nil
end

function DB.ItemName(itemID)
	local name = C_Item.GetItemNameByID(itemID)
	if name then return name end
	local api = FDB()
	return api and api.Name("item", itemID) or ("item " .. itemID)
end

function DB.ItemQuality(itemID)
	local q = C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(itemID)
	if q then return q end
	local api = FDB()
	local r = api and api.Get("item", itemID)
	return r and r.q or 1
end

function DB.ItemColor(itemID)
	local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[DB.ItemQuality(itemID)]
	return color and color.color or HIGHLIGHT_FONT_COLOR
end

-- Every creature and object that drops an item (kill, skinning, pickpocketing, objects), best first
function DB.ItemSources(itemID)
	local list = {}
	local api = FDB()
	for _, s in ipairs(api and api.ItemSources(itemID) or {}) do
		if KIND[s.kind] and s.chance >= MIN_CHANCE then
			list[#list + 1] = { kind = KIND[s.kind], id = s.id, chance = s.chance, quest = s.quest }
		end
	end
	return list
end

-- What Everloot measured on Forever for one source: { [itemID] = { loots, drops, players } }
-- (ResourceSurvey's own Data\Drops.lua, which the planner also reads)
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

-- The NPC id of a unit, or nil (players, pets, and units whose identity the client hides)
function DB.UnitNpcID(unit)
	local api = rawget(_G, "WorldGazetteer")
	return api and api.UnitNpcID(unit)
end
