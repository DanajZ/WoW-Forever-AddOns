local _, ns = ...

-- Where things are, from WorldGazetteer's spawns:
--   P.Fixed    one spot for an NPC or object you talk to (a quest giver): its spawn nearest a given place
--   P.Camp     the best place to kill or loot something that spawns all over: the densest group of
--              spawns, preferring groups near the quest (a camp next to the quest giver beats a
--              bigger one across the zone)
-- A place = { uiMap, x, y (percent), area, w = world position, name }.
local P = {}
ns.Places = P
local T = ns.Travel

local CAMP_YARDS = 120          -- spawns this close together count as one camp
local CAMP_DRAW_YARDS = 300     -- spawns this close to the camp's center are drawn as its area
local NEAR_QUEST_YARDS = 600    -- a camp this far from the quest counts half as much as one at the quest
local MAX_POINTS = 300          -- camps are searched among at most this many spawns
local OTHER_CONTINENT = 20000   -- yards, for comparing a spawn on another continent
local RARE_SHARE = 0.1          -- a rare creature's spawns count this much (it's rarely up)
local INSIDE_SHARE = 0.25       -- a dungeon's spawns count this much against a camp outside (spread out, a run)

local function API()
	local api = rawget(_G, "WorldGazetteer")
	return api and api.IsReady() and api or nil
end

function P.Name(kind, id)
	local api = API()
	return api and api.Name(kind, id) or (kind .. " " .. tostring(id))
end

-- Every spawn point of an NPC or object: { { uiMap, x, y, area, w } }, plus the zone names of
-- spawns without coordinates (inside a dungeon)
local spawnCache = {}
function P.Spawns(kind, id)
	local key = kind .. id
	local c = spawnCache[key]
	if not c then
		c = { points = {}, hidden = {} }
		local api = API()
		local ok, list = false, nil
		if api then ok, list = pcall(api.Spawns, kind, id) end
		for _, s in ipairs(ok and list or {}) do
			local any = false
			for _, p in ipairs(s.points or {}) do
				local w = T.World(s.uiMap, p[1], p[2])
				if w then
					any = true
					c.points[#c.points + 1] = { uiMap = s.uiMap, x = p[1], y = p[2], area = s.area, w = w }
				end
			end
			if not any and (s.count or 0) > 0 then c.hidden[#c.hidden + 1] = { name = s.name, area = s.area, count = s.count } end
		end
		spawnCache[key] = c
	end
	return c
end

function P.ClearCache()
	wipe(spawnCache)
end

local function Far(a, b)
	if not (a and b) then return 0 end
	return T.Distance(a, b) or OTHER_CONTINENT
end

-- Why a list of things has no usable spot: "inside Deadmines", or "no known spawns"
local function Missing(hidden)
	if #hidden > 0 then
		local names, seen = {}, {}
		for _, h in ipairs(hidden) do
			if not seen[h.name] then
				seen[h.name] = true
				names[#names + 1] = h.name
			end
		end
		return "inside " .. table.concat(names, ", ")
	end
	return "no known spawns"
end

---------------------------------------------------------------------------
-- Dungeon entrances
---------------------------------------------------------------------------
-- Entrances from the encounter journal, by instance map ID: { { uiMap, x, y } }, for instances
-- Data\Dungeons.lua doesn't list (Forever's journal may not have the old dungeons at all)
local journal
local function JournalEntrances()
	if journal then return journal end
	journal = {}
	if not (C_EncounterJournal and C_EncounterJournal.GetDungeonEntrancesForMap and EJ_GetInstanceInfo
		and C_Map.GetMapChildrenInfo and Enum and Enum.UIMapType) then
		return journal
	end
	for _, continent in ipairs({ 1414, 1415 }) do
		local ok, zones = pcall(C_Map.GetMapChildrenInfo, continent, Enum.UIMapType.Zone, true)
		for _, z in ipairs(ok and zones or {}) do
			local ok2, list = pcall(C_EncounterJournal.GetDungeonEntrancesForMap, z.mapID)
			for _, e in ipairs(ok2 and list or {}) do
				local ok3, mapID = pcall(function() return select(10, EJ_GetInstanceInfo(e.journalInstanceID)) end)
				if ok3 and mapID and e.position then
					journal[mapID] = journal[mapID] or { e.name }
					tinsert(journal[mapID], { z.mapID, e.position.x * 100, e.position.y * 100 })
				end
			end
		end
	end
	return journal
end

-- The entrance of the instance an area is (WorldGazetteer zone id), nearest `near`: a place named after
-- the instance, or nil
function P.DungeonEntrance(area, near)
	local api = API()
	local zone = api and api.Get("zone", area)
	local mapID = zone and zone.map
	if not mapID then return nil end
	local entry = (ns.DUNGEONS or {})[mapID] or JournalEntrances()[mapID]
	if not entry then return nil end
	local best, bestD
	for i = 2, #entry do
		local e = entry[i]
		local w = T.World(e[1], e[2], e[3])
		if w then
			local d = Far(near, w)
			if not bestD or d < bestD then
				bestD = d
				best = { uiMap = e[1], x = e[2], y = e[3], area = area, w = w, name = api.Name("zone", area) or entry[1],
					dungeon = true, raid = (zone.itype or 0) == 2 }
			end
		end
	end
	return best
end

-- The first instance among `hidden` spawns that has a known entrance: place, or nil. Failing that, a
-- target with no spawns at all whose own record names an instance as its zone (J'eevee, summoned in
-- Scholomance for Imp Delivery, is in no spawn table but WorldGazetteer knows its zone).
local function EntranceFor(hidden, near, targets)
	for _, h in ipairs(hidden) do
		local place = h.area and P.DungeonEntrance(h.area, near)
		if place then return place end
	end
	local api = API()
	if not (api and targets) then return nil end
	for _, t in ipairs(targets) do
		local r = api.Get(t.kind, t.id)
		local place = r and type(r.zone) == "number" and r.zone > 0 and P.DungeonEntrance(r.zone, near)
		if place then return place end
	end
end

-- Where a quest's event objective happens, from its record's te ({ [area] = { x, y, ... } } in tenths
-- of a percent): the point nearest `near` as a place, else the entrance of the instance it is in
function P.EventPlace(te, near)
	local api = API()
	if not (api and type(te) == "table") then return nil end
	local best, bestD, door
	for area, flat in pairs(te) do
		local name, uiMap = api.Zone(area)
		local any = false
		if uiMap and type(flat) == "table" then
			for i = 1, #flat - 1, 2 do
				local x, y = flat[i] / 10, flat[i + 1] / 10
				local w = T.World(uiMap, x, y)
				if w then
					any = true
					local d = Far(near, w)
					if not bestD or d < bestD then
						bestD = d
						best = { uiMap = uiMap, x = x, y = y, area = area, w = w, name = name }
					end
				end
			end
		end
		if not any then door = door or P.DungeonEntrance(area, near) end
	end
	if best then return best end
	return nil, door
end

-- Why nothing was found, and the entrance to use instead: the reason names the instance when one is
-- known only from the targets' records
local function NotFound(hidden, near, targets)
	local door = EntranceFor(hidden, near, targets)
	local why = Missing(hidden)
	if door and #hidden == 0 then why = "inside " .. door.name end
	return nil, why, door
end

-- The spawn of any of `targets` ({ { kind, id } }) nearest `near` (a world position, or nil: the
-- first spawn of the first target). Returns a place, or nil, why not, and the entrance of the
-- dungeon they're in (when they're only inside one).
function P.Fixed(targets, near)
	local best, bestD
	local hidden = {}
	for _, t in ipairs(targets) do
		local s = P.Spawns(t.kind, t.id)
		for _, h in ipairs(s.hidden) do hidden[#hidden + 1] = h end
		for _, p in ipairs(s.points) do
			local d = Far(near, p.w)
			if not bestD or d < bestD then
				bestD = d
				best = { uiMap = p.uiMap, x = p.x, y = p.y, area = p.area, w = p.w, name = P.Name(t.kind, t.id), kind = t.kind, id = t.id }
			end
		end
	end
	if best then return best end
	return NotFound(hidden, near, targets)
end

-- A rare creature (rank 2 rare elite, 4 rare) is up only now and then: its spawns count this much
local function RareFactor(kind, id)
	if kind ~= "npc" then return 1 end
	local api = API()
	local r = api and api.Get("npc", id)
	local rank = r and r.rank
	return (rank == 2 or rank == 4) and RARE_SHARE or 1
end

-- The best camp among the spawns of `sources` ({ { kind, id, weight } }; weight: the drop chance,
-- 1 for kills) for a quest around `near`. Returns a place (with .kind/.id/.name of the source
-- that spawns at its center), or nil, why not, and the entrance of the dungeon they're in.
-- `insideOk` (a dungeon or raid quest): a dungeon full of sources beats a poor camp outside (a
-- rare that roams near the entrance), so the objective becomes part of the dungeon run.
function P.Camp(sources, near, insideOk)
	local all, hidden = {}, {}
	local insideMass = {}   -- [area] = sum of weight x spawns inside that instance
	for _, s in ipairs(sources) do
		local sp = P.Spawns(s.kind, s.id)
		local weight = (s.weight or 1) * RareFactor(s.kind, s.id)
		for _, h in ipairs(sp.hidden) do
			hidden[#hidden + 1] = h
			if h.area then insideMass[h.area] = (insideMass[h.area] or 0) + weight * (h.count or 1) end
		end
		for _, p in ipairs(sp.points) do all[#all + 1] = { p = p, weight = weight, src = s } end
	end
	if #all == 0 then return NotFound(hidden, near, sources) end
	-- the best instance to farm in instead, scored like a camp at its entrance
	local door, doorScore
	if insideOk then
		for area, mass in pairs(insideMass) do
			local d = P.DungeonEntrance(area, near)
			if d then
				local score = mass * INSIDE_SHARE / (1 + Far(near, d.w) / NEAR_QUEST_YARDS)
				if not doorScore or score > doorScore then door, doorScore = d, score end
			end
		end
	end
	local pts = all
	if #all > MAX_POINTS then
		pts = {}
		local step = #all / MAX_POINTS
		for i = 1, MAX_POINTS do pts[i] = all[math.floor((i - 1) * step) + 1] end
	end
	local r2 = CAMP_YARDS * CAMP_YARDS
	local best, bestScore
	for _, a in ipairs(pts) do
		local aw, mass = a.p.w, 0
		for _, b in ipairs(pts) do
			local bw = b.p.w
			if bw.c == aw.c then
				local dx, dy = aw.x - bw.x, aw.y - bw.y
				if dx * dx + dy * dy <= r2 then mass = mass + b.weight end
			end
		end
		local score = mass / (1 + Far(near, aw) / NEAR_QUEST_YARDS)
		if not bestScore or score > bestScore then best, bestScore = a, score end
	end
	if door and doorScore > bestScore then return nil, "inside " .. door.name, door end
	local p = best.p
	return { uiMap = p.uiMap, x = p.x, y = p.y, area = p.area, w = p.w,
		name = P.Name(best.src.kind, best.src.id), kind = best.src.kind, id = best.src.id }
end

-- The spawns to draw for a camp: every spawn of its sources near its center, as { uiMap, x, y, w }
function P.CampPoints(sources, center)
	local out = {}
	if not center then return out end
	local r2 = CAMP_DRAW_YARDS * CAMP_DRAW_YARDS
	for _, s in ipairs(sources or {}) do
		for _, p in ipairs(P.Spawns(s.kind, s.id).points) do
			if p.w.c == center.c then
				local dx, dy = p.w.x - center.x, p.w.y - center.y
				if dx * dx + dy * dy <= r2 then out[#out + 1] = p end
			end
		end
	end
	return out
end
