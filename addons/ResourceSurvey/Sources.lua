local _, ns = ...

-- Where an item comes from, merged from three places:
--   Data\Drops.lua  Classic chances (CMaNGOS) and observed Forever rates (Everloot)
--   ns.db.loot      what this account looted, recorded by Recorder.lua
--   QuestieDB       which NPCs/objects drop it (when the other two don't know them),
--                   and every source's name, level, rank and spawn points
local S = {}
ns.Sources = S

S.KIND_LABEL = {
	k = "kill", s = "skinning", p = "pickpocket", o = "gather / open", i = "container", f = "fishing",
}

local PRIOR_WEIGHT = 15     -- Classic chance counts as this many loot windows next to observed ones
local MEASURED_LOOTS = 30   -- observed windows needed before a rate is called "measured"
local DEFAULT_PRIOR = 0.05  -- for a source nothing is known about

function S.CountKeys(t)
	local n = 0
	for _ in pairs(t or {}) do n = n + 1 end
	return n
end

---------------------------------------------------------------------------
-- QuestieDB
---------------------------------------------------------------------------
local qdb
function S.Q()
	if qdb == nil then
		qdb = false
		local lib = _G.LibQuestieDB
		if lib and lib.RequireContract and lib.Npc then
			local ok, pass = pcall(lib.RequireContract, 4)
			if ok and pass then qdb = lib end
		end
	end
	return qdb or nil
end

local function Fields(entity, id, keys)
	if not entity then return nil end
	local ok, values = pcall(entity.GetAll, id, keys)
	return ok and values or nil
end

local NPC_KEYS = { "name", "minLevel", "maxLevel", "rank", "spawns", "friendlyToFaction" }
local npcCache = {}
function S.Npc(id)
	local c = npcCache[id]
	if c == nil then
		local q = S.Q()
		local v = q and Fields(q.Npc, id, NPC_KEYS)
		if v and v[1] then
			c = { id = id, name = v[1], minLevel = v[2], maxLevel = v[3], rank = v[4] or 0, spawns = v[5], friendly = v[6] }
		else
			local name = ns.DropData and ns.DropData.names[id]
			c = name and { id = id, name = name, rank = 0 } or false
		end
		npcCache[id] = c
	end
	return c or nil
end

local objectCache = {}
function S.Object(id)
	local c = objectCache[id]
	if c == nil then
		local q = S.Q()
		local v = q and Fields(q.Object, id, { "name", "spawns" })
		c = (v and v[1]) and { id = id, name = v[1], spawns = v[2] } or false
		objectCache[id] = c
	end
	return c or nil
end

function S.ItemField(itemID, key)
	local q = S.Q()
	if not (q and q.Item) then return nil end
	local ok, v = pcall(q.Item.Get, itemID, key)
	return ok and v or nil
end

-- Vendors of an item: QuestieDB's (Classic data), corrected by what this account has seen at
-- vendors on Forever (ns.db.vendors, recorded by Recorder.lua): a vendor whose wares were seen
-- without the item is left out, and one seen selling it is added.
function S.Vendors(itemID)
	local list, seen = {}, {}
	local known = ns.db.vendors or {}
	for _, npcID in ipairs(S.ItemField(itemID, "vendors") or {}) do
		local rec = known[npcID]
		if not seen[npcID] and not (rec and rec.items and not rec.items[itemID]) then
			seen[npcID] = true
			list[#list + 1] = npcID
		end
	end
	for npcID, rec in pairs(known) do
		if not seen[npcID] and rec.items and rec.items[itemID] then
			seen[npcID] = true
			list[#list + 1] = npcID
		end
	end
	return list
end

---------------------------------------------------------------------------
-- Zones: QuestieDB keys spawns by AreaTable id; waypoints need a UiMap id
---------------------------------------------------------------------------
local areaToUi

local function LoadZoneTable(zoneDB, name)
	local src = zoneDB and zoneDB.private and zoneDB.private[name]
	local ok, t = pcall(function()
		if type(src) == "string" then return assert(loadstring(src))() end
		return src
	end)
	return ok and type(t) == "table" and t or {}
end

function S.UiMap(area)
	if not areaToUi then
		areaToUi = {}
		local q = S.Q()
		local ok, zoneDB = pcall(function() return q and q.Support.Get("ZoneDB") end)
		if ok and zoneDB then
			for _, name in ipairs({ "areaIdToUiMapId", "areaIdToUiMapIdOverride" }) do
				for a, ui in pairs(LoadZoneTable(zoneDB, name)) do areaToUi[a] = ui end
			end
		end
	end
	local ui = areaToUi[area]
	return ui and ui ~= 0 and ui or nil
end

function S.ZoneName(area)
	local name = area and C_Map.GetAreaInfo and C_Map.GetAreaInfo(area)
	return name or ("zone " .. tostring(area))
end

---------------------------------------------------------------------------
-- Drop data
---------------------------------------------------------------------------
local classicCache, foreverCache = {}, {}

local function Classic(itemID)
	local c = classicCache[itemID]
	if c == nil then
		c = {}
		local packed = ns.DropData and ns.DropData.classic[itemID]
		if packed then
			for kind, id, pct, quest in packed:gmatch("(%a)(%d+):([%d%.]+)(q?)") do
				c[#c + 1] = { kind = kind, id = tonumber(id), chance = tonumber(pct) / 100, quest = quest == "q" }
			end
		elseif ns.DB then
			-- not a reagent: the database (every item a spawned mob or object drops at 0.5%+)
			for _, s in ipairs(ns.DB.ItemSources(itemID)) do
				c[#c + 1] = { kind = s.kind, id = s.id, chance = s.chance, quest = s.quest }
			end
		end
		classicCache[itemID] = c
	end
	return c
end

local function Forever(itemID)
	local c = foreverCache[itemID]
	if c == nil then
		c = {}
		local packed = ns.DropData and ns.DropData.forever[itemID]
		if packed then
			for kind, id, loots, drops, players in packed:gmatch("(%a)(%d+):(%d+):(%d+):(%d+)") do
				c[#c + 1] = { kind = kind, id = tonumber(id), loots = tonumber(loots), drops = tonumber(drops), players = tonumber(players) }
			end
		end
		foreverCache[itemID] = c
	end
	return c
end

-- Every source of an item: { key, kind, id, classic?, quest?, fLoots?, fDrops?, fPlayers?, oLoots?, oDrops? }
function S.ItemSources(itemID)
	local byKey, list = {}, {}
	local function Get(kind, id)
		local key = kind .. id
		local src = byKey[key]
		if not src then
			src = { key = key, kind = kind, id = id }
			byKey[key] = src
			list[#list + 1] = src
		end
		return src
	end

	for _, c in ipairs(Classic(itemID)) do
		local src = Get(c.kind, c.id)
		src.classic, src.quest = c.chance, c.quest
	end
	for _, f in ipairs(Forever(itemID)) do
		local src = Get(f.kind, f.id)
		src.fLoots, src.fDrops, src.fPlayers = f.loots, f.drops, f.players
	end
	for key, rec in pairs(ns.db.loot) do
		local drops = rec.items and rec.items[itemID]
		if drops then
			local kind, id = key:match("^(%a)(%d+)$")
			if kind then
				local src = Get(kind, tonumber(id))
				src.oLoots, src.oDrops = rec.n, drops
			end
		end
	end
	-- sources we have rates for but where this account never saw the item: own windows count as misses
	for _, src in ipairs(list) do
		if not src.oLoots then
			local rec = ns.db.loot[src.key]
			if rec and rec.n and rec.n > 0 then src.oLoots, src.oDrops = rec.n, 0 end
		end
	end
	-- QuestieDB knows droppers the rate data doesn't: listed with a guessed rate
	for _, field in ipairs({ { "npcDrops", "k" }, { "objectDrops", "o" } }) do
		for _, id in ipairs(S.ItemField(itemID, field[1]) or {}) do
			if not byKey[field[2] .. id] then Get(field[2], id).questieOnly = true end
		end
	end
	return list
end

-- The middle Classic chance among the item's kill sources: the guess for sources without one
function S.ItemPrior(sources)
	local chances = {}
	for _, src in ipairs(sources) do
		if src.classic and src.kind == "k" then chances[#chances + 1] = src.classic end
	end
	if #chances == 0 then return DEFAULT_PRIOR end
	table.sort(chances)
	return chances[math.ceil(#chances / 2)]
end

-- Estimated chance per loot window. Observed windows (Everloot + yours) pull the
-- Classic chance (or the item's typical chance) toward what Forever really drops.
-- basis: "measured" (30+ windows), "classic", "few" (some windows, no Classic chance), "guess"
function S.Rate(src, prior)
	local loots = (src.fLoots or 0) + (src.oLoots or 0)
	local drops = (src.fDrops or 0) + (src.oDrops or 0)
	local base = src.classic or prior
	local rate = (drops + PRIOR_WEIGHT * base) / (loots + PRIOR_WEIGHT)
	local basis
	if loots >= MEASURED_LOOTS then
		basis = "measured"
	elseif src.classic then
		basis = "classic"
	elseif loots > 0 then
		basis = "few"
	else
		basis = "guess"
	end
	return rate, loots, basis
end
