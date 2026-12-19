local _, ns = ...

-- Travel time, in seconds, between two places in the world.
--
-- Places are world positions { c = continent, x, y, z = zone } in yards (C_Map.GetWorldPosFromMapPos),
-- z being the zone's UiMap id. On the ground you walk (or ride) in a straight line, a bit longer
-- for paths and hills, but only inside one zone: zone borders are often mountains with no way
-- through (the Hinterlands and Arathi Highlands only meet by air), so going to another zone on
-- foot goes through its crossings (Data\Crossings.lua).
-- "Hubs" are the places the route can go through:
--   taxi       the flight points you know (C_TaxiMap)
--   dock       boats, zeppelins and the tram (Data\Transports.lua)
--   cross      the zone crossings; each one is in both zones it joins
-- Between hubs:
--   walk       two hubs that share a zone
--   fly        two flight points on the same continent (the client flies multi-hop routes on its own)
--   boat ...   the two docks of a transport link
-- Floyd-Warshall turns those edges into the fastest time between every pair of hubs, with the
-- next hop kept so a leg can be read back as "walk through Hillsbrad, fly Tarren Mill -> ...".
-- A trip from A to B is then the best of: walking straight there (same zone), or walking to one
-- of A's hubs, the hub network, and walking from one of B's hubs. When nothing connects two zones
-- on a continent (a crossing missing from the data), a straight line counted slower is the fallback.
-- Every edge is the same both ways, so the cost is symmetric, which 2-opt relies on (Route.lua).
local T = {}
ns.Travel = T

local WALK_SPEED = 7            -- run speed, yards/second
local MOUNT_LEVEL = 40          -- "by level": a 60% mount from this level
local MOUNT_SPEED = 7 * 1.6
local WALK_DETOUR = 1.3         -- roads, hills and mobs: the way on foot is longer than the straight line
local CROSS_PENALTY = 2.5       -- a straight line between zones with no known crossing counts this much longer
local FLIGHT_SPEED = 29         -- yards/second along the straight line between flight points, until your own flights have taught a better figure (Recorder.lua)
local speedSource = "default"   -- where the flight speed in use came from, for /qcart debug
local FLIGHT_OVERHEAD = 25      -- talking to the flight master, take-off and landing, seconds
local NEAR_HUBS = 8             -- hubs tried at each end of a trip (those you can walk to, nearest first)
T.UNREACHABLE = 1e6             -- no known way there (another continent without transport)

---------------------------------------------------------------------------
-- Zones and positions
---------------------------------------------------------------------------
local ZONE_TYPE = 3             -- Enum.UIMapType.Zone (cities are zones on this client)
local zoneCache = {}

-- The zone a map is in: itself for a zone, its parent zone for a dungeon, micro or orphan map,
-- nil for a continent or the world
local function ZoneOf(uiMap)
	if not uiMap then return nil end
	local z = zoneCache[uiMap]
	if z == nil then
		z = false
		local m, guard = uiMap, 0
		while m and guard < 10 do
			local info = C_Map.GetMapInfo(m)
			if not info then break end
			local kind = info.mapType or 0
			if kind == ZONE_TYPE then
				z = m
				break
			elseif kind < ZONE_TYPE then
				break
			end
			m, guard = info.parentMapID, guard + 1
		end
		zoneCache[uiMap] = z
	end
	return z or nil
end
T.ZoneOf = ZoneOf

local worldCache = {}

-- { c, x, y, z } world yards for a map position in percent, or nil when the map can't place it (instances).
-- Shared tables (cached): don't change them.
function T.World(uiMap, x, y)
	if not (uiMap and x and y) then return nil end
	local key = uiMap .. ":" .. x .. ":" .. y
	local w = worldCache[key]
	if w == nil then
		w = false
		if C_Map.GetWorldPosFromMapPos and CreateVector2D then
			local ok, continent, pos = pcall(C_Map.GetWorldPosFromMapPos, uiMap, CreateVector2D(x / 100, y / 100))
			if ok and continent and pos then w = { c = continent, x = pos.x, y = pos.y, z = ZoneOf(uiMap) } end
		end
		worldCache[key] = w
	end
	return w or nil
end

-- The zone at a point of a continent map (0..1), for flight points
local function ZoneAt(continentMap, x, y)
	if not C_Map.GetMapInfoAtPosition then return nil end
	local ok, info = pcall(C_Map.GetMapInfoAtPosition, continentMap, x, y)
	return ok and info and ZoneOf(info.mapID) or nil
end

-- Your position: UnitPosition is exact (the map position is rounded to a coarse grid); nil in instances
function T.PlayerWorld()
	local map = C_Map.GetBestMapForUnit("player")
	local wx, wy, _, cont = UnitPosition("player")
	if wx and cont then return { c = cont, x = wx, y = wy, z = ZoneOf(map) } end
	local pos = map and C_Map.GetPlayerMapPosition(map, "player")
	if pos then return T.World(map, pos.x * 100, pos.y * 100) end
end

function T.Distance(a, b)
	if not (a and b) or a.c ~= b.c then return nil end
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- Flight speed in yards/second: the default, or (option "Use your own average speeds") the average
-- of this character's own flights (Recorder.lua)
function T.FlightSpeed()
	speedSource = "default"
	if ns.db.learnedSpeeds then
		local learned = ns.Recorder.Speed("taxi")
		if learned then
			speedSource = "your flights"
			return learned
		end
	end
	return FLIGHT_SPEED
end

function T.GroundSpeed()
	local speed = ns.db.travelSpeed
	if type(speed) == "number" and speed > 0 then return speed end
	local mounted = UnitLevel("player") >= MOUNT_LEVEL
	if ns.db.learnedSpeeds then
		local learned = ns.Recorder.Speed(mounted and "mount" or "foot")
		if learned then return learned end
	end
	return mounted and MOUNT_SPEED or WALK_SPEED
end

-- Whether you can walk straight from a to b: same continent, and a zone in common (a crossing is
-- in two zones; an unknown zone is taken as shared)
local function CanWalk(a, b)
	if a.c ~= b.c then return false end
	if not (a.z and b.z) then return true end
	return a.z == b.z or a.z == b.z2 or (a.z2 ~= nil and (a.z2 == b.z or a.z2 == b.z2))
end

local function Walk(a, b, speed)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) * WALK_DETOUR / speed
end

---------------------------------------------------------------------------
-- Hubs: flight points, docks and zone crossings
---------------------------------------------------------------------------
-- hub = { kind = "taxi" | "dock" | "cross", name, w = { c, x, y, z [, z2] } }
local hubs, cost, nextHop, mode   -- built on first use, dropped by T.Reset()
local speed, flightSpeed
local nearCache = setmetatable({}, { __mode = "k" })
local roadNodes, roadLinks            -- roads: [zone] = hub indices, ["i:j"] = joined; built with the hubs
local roadNear = setmetatable({}, { __mode = "k" })   -- [position] = { [zone] = nearest road hub }
local taxiCounts = { known = 0, total = 0, maps = 0 }
local crossCount = 0

local FACTION_OF = { [1] = "Horde", [2] = "Alliance" }  -- Enum.FlightPathFaction; 0 is neutral

-- Retired and test flight points the client still lists ("zzOLDPowderfuse Port", "[DNT] ..."):
-- Blizzard marks them in the name, and nobody can fly there
local function IsDeadNode(name)
	if type(name) ~= "string" or name == "" then return true end
	local lower = name:lower()
	return lower:find("^zz") or lower:find("dnt", 1, true) or lower:find("unused", 1, true)
		or lower:find("deprecated", 1, true) or lower:find("^test") or lower:find("^old ") or lower:find("^qa ")
end

-- The maps to ask for flight points: every continent, and islands hanging straight off Azeroth
-- (Forever's Zephras Isle)
local function TaxiMaps()
	local maps, seen = {}, {}
	local function Add(m)
		if m and not seen[m] then
			seen[m] = true
			maps[#maps + 1] = m
		end
	end
	if C_Map.GetMapChildrenInfo and Enum and Enum.UIMapType then
		local ok, kids = pcall(C_Map.GetMapChildrenInfo, 947, Enum.UIMapType.Continent, true)
		if ok and type(kids) == "table" then for _, k in ipairs(kids) do Add(k.mapID) end end
		ok, kids = pcall(C_Map.GetMapChildrenInfo, 947, Enum.UIMapType.Zone, false)
		if ok and type(kids) == "table" then for _, k in ipairs(kids) do Add(k.mapID) end end
	end
	Add(1414)
	Add(1415)
	return maps
end

-- Which flight points you know. GetTaxiNodesForMap's isUndiscovered is false for every node on
-- Forever, even the other faction's, so it can't tell. A flight master's map can: each node there
-- is Current (you're at it), Reachable (you know it) or Unreachable. T.LearnTaxi reads that while
-- the map is open and keeps it per character, per map; maps without a record have no flights
-- (/qcart debug counts them as not read yet; T.FlightHint tells the player to open one).
local STATE_CURRENT, STATE_REACHABLE = 0, 1
if Enum and Enum.FlightPathState then
	STATE_CURRENT = Enum.FlightPathState.Current or STATE_CURRENT
	STATE_REACHABLE = Enum.FlightPathState.Reachable or STATE_REACHABLE
end

-- At an open flight master: records the flight points you know on the maps it shows.
-- Returns true when that changed what's known.
function T.LearnTaxi()
	if not (C_TaxiMap and C_TaxiMap.GetAllTaxiNodes) then
		ns.Log("C_TaxiMap.GetAllTaxiNodes missing: can't learn flight points")
		return false
	end
	ns.cdb.taxi = type(ns.cdb.taxi) == "table" and ns.cdb.taxi or {}
	ns.cdb.flightMasterOpened = true
	local changed = false
	for _, map in ipairs(TaxiMaps()) do
		local ok, nodes = pcall(C_TaxiMap.GetAllTaxiNodes, map)
		-- only the map the flight master stands on: it lists you at one of its nodes
		local here = false
		for _, n in ipairs(ok and type(nodes) == "table" and nodes or {}) do
			if n.state == STATE_CURRENT then here = true break end
		end
		if here then
			local known, count = {}, 0
			for _, n in ipairs(nodes) do
				if n.nodeID and (n.state == STATE_CURRENT or n.state == STATE_REACHABLE) then
					known[n.nodeID] = true
					count = count + 1
				end
			end
			local old = ns.cdb.taxi[map]
			local same = type(old) == "table"
			if same then
				local oldCount = 0
				for id in pairs(old) do
					oldCount = oldCount + 1
					if not known[id] then same = false end
				end
				same = same and oldCount == count
			end
			if not same then
				ns.cdb.taxi[map] = known
				changed = true
				ns.Log(("flight points: %d known on map %d"):format(count, map))
			end
		end
	end
	return changed
end

-- Whether flight data exists for this character: a flight master's map was opened at least once
-- (older saves have only the flight points it recorded)
function T.FlightMasterOpened()
	if ns.cdb.flightMasterOpened then return true end
	if type(ns.cdb.taxi) == "table" and next(ns.cdb.taxi) then
		ns.cdb.flightMasterOpened = true
		return true
	end
	return false
end

-- Why a walk on continent `c` (a world position's c) can't use flight paths, or nil: no flight
-- master's map was ever opened, or none on that continent (each continent's flight points are
-- read from a flight master's map there)
local mapContinent = {}   -- [uiMap] = c, or false
function T.FlightHint(c)
	if not ns.db.useFlights or ns.db.allFlightPaths or not (C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap) then return nil end
	if not T.FlightMasterOpened() then
		return "Open any flight master's map once so the route can use your flight paths"
	end
	if not c then return nil end
	for _, map in ipairs(TaxiMaps()) do
		if mapContinent[map] == nil then
			-- only maps that have flight points (an island zone without any needs no flight master)
			local ok, nodes = pcall(C_TaxiMap.GetTaxiNodesForMap, map)
			local w = ok and type(nodes) == "table" and #nodes > 0 and T.World(map, 50, 50)
			mapContinent[map] = w and w.c or false
		end
		if mapContinent[map] == c and not (type(ns.cdb.taxi) == "table" and ns.cdb.taxi[map]) then
			local info = C_Map.GetMapInfo(map)
			return ("Open a flight master's map on %s once so the route can use your flight paths there"):format(info and info.name or "this continent")
		end
	end
	return nil
end

local function KnownTaxi(map, nodeID)
	local rec = type(ns.cdb.taxi) == "table" and ns.cdb.taxi[map]
	return rec and rec[nodeID] or false
end

local function AddTaxiHubs(list)
	taxiCounts = { known = 0, total = 0, maps = 0, dead = 0, unlearned = 0 }
	if not (C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap) then
		ns.Log("C_TaxiMap.GetTaxiNodesForMap missing: no flight paths")
		return
	end
	local mine = UnitFactionGroup("player")
	local seen = {}
	for _, map in ipairs(TaxiMaps()) do
		local ok, nodes = pcall(C_TaxiMap.GetTaxiNodesForMap, map)
		if ok and type(nodes) == "table" and #nodes > 0 then
			taxiCounts.maps = taxiCounts.maps + 1
			if not (ns.db.allFlightPaths or (type(ns.cdb.taxi) == "table" and ns.cdb.taxi[map])) then
				taxiCounts.unlearned = taxiCounts.unlearned + 1
			end
			for _, n in ipairs(nodes) do
				local faction = FACTION_OF[n.faction]
				if IsDeadNode(n.name) then
					taxiCounts.dead = taxiCounts.dead + 1
				elseif n.nodeID and not seen[n.nodeID] and n.position and (not faction or faction == mine) then
					seen[n.nodeID] = true
					taxiCounts.total = taxiCounts.total + 1
					if ns.db.allFlightPaths or KnownTaxi(map, n.nodeID) then
						local px, py = n.position.x, n.position.y
						local base = px and T.World(map, px * 100, py * 100)
						if base then
							taxiCounts.known = taxiCounts.known + 1
							-- the continent map has no zone: the one under the flight point
							local w = { c = base.c, x = base.x, y = base.y, z = base.z or ZoneAt(map, px, py) }
							list[#list + 1] = { kind = "taxi", name = n.name or ("flight point " .. n.nodeID), w = w }
						end
					end
				end
			end
		end
	end
end

-- Transport links usable by you: { i, j, kind, time } between hub indices
local function AddDocks(list)
	local links = {}
	local mine = UnitFactionGroup("player")
	for _, t in ipairs(ns.TRANSPORTS or {}) do
		if not t.faction or t.faction == mine then
			local wa, wb = T.World(t.a[1], t.a[2], t.a[3]), T.World(t.b[1], t.b[2], t.b[3])
			if wa and wb then
				list[#list + 1] = { kind = "dock", name = t.a[4], w = wa, link = t.kind }
				list[#list + 1] = { kind = "dock", name = t.b[4], w = wb, link = t.kind }
				links[#links + 1] = { i = #list - 1, j = #list, kind = t.kind, time = t.time }
			end
		end
	end
	return links
end

-- Zone crossings: each is in the zone it's drawn in and the zone it leads to
-- A crossing with a 5th and 6th value (the spot in the zone it leads to) is two hubs, one in each
-- zone, joined by a short hop ("gate"): the zone maps don't always line up at a tunnel or pass, so
-- one world position can't stand for both ends. Returns those hops as transport-like links.
local GATE_TIME = 10   -- seconds through a tunnel or pass
local function AddCrossings(list)
	crossCount = 0
	local links = {}
	for _, c in ipairs(ns.CROSSINGS or {}) do
		local base = T.World(c[1], c[2], c[3])
		local to = ZoneOf(c[4])
		if base and base.z and to then
			local info = C_Map.GetMapInfo(c[4])
			local name = info and info.name or "next zone"
			local far = c[5] and c[6] and T.World(c[4], c[5], c[6])
			if far then
				local from = C_Map.GetMapInfo(c[1])
				list[#list + 1] = { kind = "gate", name = name,
					w = { c = base.c, x = base.x, y = base.y, z = base.z } }
				list[#list + 1] = { kind = "gate", name = from and from.name or "previous zone",
					w = { c = far.c, x = far.x, y = far.y, z = to } }
				links[#links + 1] = { i = #list - 1, j = #list, kind = "gate", time = GATE_TIME }
			else
				list[#list + 1] = { kind = "cross", name = name,
					w = { c = base.c, x = base.x, y = base.y, z = base.z, z2 = to } }
			end
			crossCount = crossCount + 1
		end
	end
	return links
end

-- Roads (Data\Roads.lua): each point of a road is a hub of kind "road" in its zone, linked to the
-- next point along the road
local function AddRoads(list)
	roadNodes, roadLinks = {}, {}
	local at = {}   -- one hub per distinct point, so roads can join
	for map, roads in pairs(ns.ROADS or {}) do
		local zone = ZoneOf(map)
		for _, road in ipairs(zone and roads or {}) do
			local prev
			for _, p in ipairs(road) do
				local key = map .. ":" .. p[1] .. ":" .. p[2]
				local idx = at[key]
				local base = not idx and T.World(map, p[1], p[2])
				if base then
					list[#list + 1] = { kind = "road", name = "road", idx = #list + 1,
						w = { c = base.c, x = base.x, y = base.y, z = zone } }
					idx = #list
					at[key] = idx
					roadNodes[zone] = roadNodes[zone] or {}
					tinsert(roadNodes[zone], idx)
				end
				if idx and prev and prev ~= idx then
					roadLinks[math.min(prev, idx) .. ":" .. math.max(prev, idx)] = true
				end
				prev = idx
			end
		end
	end
end

-- Learned roads (option "Plan along the roads you walked"): the roads Recorder.lua saw you walk at
-- least LEARNED_MIN_VISITS times, as hubs of kind "lroad". Unlike Data\Roads.lua they only add
-- shortcuts: a zone is never restricted to them, so places without a recorded road are still
-- walked straight. Chains of cells are thinned to a hub every LEARNED_SPACING yards (plus every
-- junction and dead end), since each hub costs time and memory in the Floyd-Warshall table. When
-- that still gives more than MAX_LEARNED_HUBS, the spacing grows and then the visits needed rise,
-- so a lot of recorded road can't freeze the client (the busiest roads are kept).
-- A recorded cell is { visits, sum of x, sum of y, zone } with x, y in world yards (UnitPosition),
-- the same space as hub.w, and zone the UiMap id from Travel.ZoneOf, the same as w.z.
local LEARNED_MIN_VISITS = 2
local LEARNED_SPACING = 150
local MAX_LEARNED_HUBS = 200
local LEARNED_DETOUR = 1.05   -- the recorded line is the real way, so close to what you walk
local learnedNodes, learnedLinks, learnedComp   -- [zone] = hub indices, ["i:j"] = joined, [hub] = connected piece
local learnedNear = setmetatable({}, { __mode = "k" })
local learnedCount = { nodes = 0, links = 0, pieces = 0, minVisits = LEARNED_MIN_VISITS, spacing = LEARNED_SPACING, tooMany = false }

local function AddLearnedRoads(list)
	learnedNodes, learnedLinks, learnedComp = nil, nil, nil
	learnedCount.nodes, learnedCount.links, learnedCount.pieces, learnedCount.tooMany = 0, 0, 0, false
	local links = {}
	local data = ns.db.useLearnedRoads and ns.cdb and ns.cdb.pathData
	local l = type(data) == "table" and data.ground
	if type(l) ~= "table" or type(l.edges) ~= "table" or type(l.cells) ~= "table" then return links end

	local pos = {}
	local function Pos(key)
		local p = pos[key]
		if p == nil then
			p = false
			local cell = l.cells[key]
			local c = tonumber(key:match("^(%-?%d+):"))
			if cell and c and (cell[1] or 0) > 0 and (cell[4] or 0) ~= 0 and C_Map.GetMapInfo(cell[4]) then
				p = { c = c, x = cell[2] / cell[1], y = cell[3] / cell[1], z = cell[4] }
			end
			pos[key] = p
		end
		return p or nil
	end
	local function EdgeKey(a, b) return a < b and (a .. "|" .. b) or (b .. "|" .. a) end
	local function Dist(a, b) return math.sqrt((pos[a].x - pos[b].x) ^ 2 + (pos[a].y - pos[b].y) ^ 2) end

	-- chains { from cell, to cell, yards } between the kept cells, and how many cells are kept
	local function Chains(minVisits, spacing)
		local adj = {}
		for edge, n in pairs(l.edges) do
			if n >= minVisits then
				local k1, k2 = edge:match("^(.-)|(.+)$")
				local p1, p2 = k1 and Pos(k1), k2 and Pos(k2)
				if p1 and p2 and p1.c == p2.c and p1.z == p2.z then
					adj[k1] = adj[k1] or {}
					adj[k2] = adj[k2] or {}
					tinsert(adj[k1], k2)
					tinsert(adj[k2], k1)
				end
			end
		end
		local keep, seen, chains = {}, {}, {}
		for k, nb in pairs(adj) do
			if #nb ~= 2 then keep[k] = true end
		end
		local function Trace(start, first)
			if seen[EdgeKey(start, first)] then return end
			local anchor, acc, prev, cur = start, 0, start, first
			while true do
				seen[EdgeKey(prev, cur)] = true
				acc = acc + Dist(prev, cur)
				if keep[cur] then
					chains[#chains + 1] = { anchor, cur, acc }
					return
				end
				if acc >= spacing then
					keep[cur] = true
					chains[#chains + 1] = { anchor, cur, acc }
					anchor, acc = cur, 0
				end
				local nb = adj[cur]
				prev, cur = cur, (nb[1] == prev) and nb[2] or nb[1]
			end
		end
		for k, nb in pairs(adj) do
			if keep[k] then
				for _, other in ipairs(nb) do Trace(k, other) end
			end
		end
		for k, nb in pairs(adj) do   -- loops with no junction or end
			for _, other in ipairs(nb) do
				if not seen[EdgeKey(k, other)] then
					keep[k] = true
					Trace(k, other)
				end
			end
		end
		local n = 0
		for _ in pairs(keep) do n = n + 1 end
		return chains, n
	end

	local minVisits, spacing = LEARNED_MIN_VISITS, LEARNED_SPACING
	local chains, count = Chains(minVisits, spacing)
	local tries = 0
	while count > MAX_LEARNED_HUBS and tries < 8 do
		tries = tries + 1
		if tries <= 4 then spacing = spacing * 1.6 else minVisits = minVisits + 1 end
		chains, count = Chains(minVisits, spacing)
	end
	learnedCount.minVisits, learnedCount.spacing = minVisits, math.floor(spacing)
	if count > MAX_LEARNED_HUBS then
		learnedCount.tooMany = true
		return links
	end

	learnedNodes, learnedLinks, learnedComp = {}, {}, {}
	local at = {}
	local function Hub(key)
		local idx = at[key]
		if not idx then
			local p = pos[key]
			list[#list + 1] = { kind = "lroad", name = "road", idx = #list + 1, w = { c = p.c, x = p.x, y = p.y, z = p.z } }
			idx = #list
			at[key] = idx
			learnedNodes[p.z] = learnedNodes[p.z] or {}
			tinsert(learnedNodes[p.z], idx)
			learnedCount.nodes = learnedCount.nodes + 1
		end
		return idx
	end
	-- two chains between the same two hubs: the shorter one counts
	local byId = {}
	for _, ch in ipairs(chains) do
		local i, j = Hub(ch[1]), Hub(ch[2])
		if i ~= j then
			local id = math.min(i, j) .. ":" .. math.max(i, j)
			local old = byId[id]
			if not old then
				byId[id] = { i = i, j = j, time = ch[3] * LEARNED_DETOUR / speed, kind = "walk", force = true }
			else
				old.time = math.min(old.time, ch[3] * LEARNED_DETOUR / speed)
			end
		end
	end
	local parent = {}
	local function Find(x)
		while parent[x] and parent[x] ~= x do
			parent[x] = parent[parent[x]] or parent[x]
			x = parent[x]
		end
		return x
	end
	for _, idxs in pairs(learnedNodes) do
		for _, i in ipairs(idxs) do parent[i] = i end
	end
	for id, link in pairs(byId) do
		learnedLinks[id] = true
		learnedCount.links = learnedCount.links + 1
		links[#links + 1] = link
		parent[Find(link.i)] = Find(link.j)
	end
	local pieces = {}
	for i in pairs(parent) do
		local root = Find(i)
		if not pieces[root] then
			pieces[root] = true
			learnedCount.pieces = learnedCount.pieces + 1
		end
		learnedComp[i] = root
	end
	return links
end

-- The hubs of learned roads a place joins in a zone: the nearest hub of each connected piece of road,
-- so a short stub next to it doesn't cut it off from the main road
local function NearestLearned(w, zone)
	local per = learnedNear[w]
	if not per then
		per = {}
		learnedNear[w] = per
	end
	local best = per[zone]
	if best == nil then
		best = {}
		local dist, byComp = {}, {}
		for _, i in ipairs(learnedNodes and learnedNodes[zone] or {}) do
			local r = hubs[i].w
			local dd = (r.x - w.x) ^ 2 + (r.y - w.y) ^ 2
			local comp = learnedComp[i]
			if not dist[comp] or dd < dist[comp] then
				if byComp[comp] then best[byComp[comp]] = nil end
				dist[comp] = dd
				byComp[comp] = i
				best[i] = true
			end
		end
		per[zone] = best
	end
	return best
end

-- Learned roads are walked along their links, and joined from a place at the nearest hub of each
-- piece of road; hubs and places that aren't learned roads are not held back by them
local function LearnedAllows(zone, a, b, ha, hb)
	if not (learnedNodes and learnedNodes[zone]) then return true end
	local ra, rb = ha and ha.kind == "lroad", hb and hb.kind == "lroad"
	if ra and rb then
		return learnedLinks[math.min(ha.idx, hb.idx) .. ":" .. math.max(ha.idx, hb.idx)] == true
	elseif ra then
		return NearestLearned(b, zone)[ha.idx] == true
	elseif rb then
		return NearestLearned(a, zone)[hb.idx] == true
	end
	return true
end

-- The road point nearest to a position, for a zone that has roads
local function NearestRoad(w, zone)
	local per = roadNear[w]
	if not per then
		per = {}
		roadNear[w] = per
	end
	local best = per[zone]
	if best == nil then
		best = false
		local d = math.huge
		for _, i in ipairs(roadNodes[zone] or {}) do
			local r = hubs[i].w
			local dd = (r.x - w.x) ^ 2 + (r.y - w.y) ^ 2
			if dd < d then d, best = dd, i end
		end
		per[zone] = best
	end
	return best or nil
end

-- Whether you can walk straight from a to b (CanWalk), except in a zone with roads: there you
-- walk from a place or crossing to its nearest road point, along the road, and off it at the other end
local function ZoneAllows(zone, a, b, ha, hb)
	if not (roadNodes and roadNodes[zone]) then return true end
	if (ha and ha.kind == "lroad") or (hb and hb.kind == "lroad") then return true end   -- LearnedAllows decides
	local ra, rb = ha and ha.kind == "road", hb and hb.kind == "road"
	if ra and rb then
		return roadLinks[math.min(ha.idx, hb.idx) .. ":" .. math.max(ha.idx, hb.idx)] == true
	elseif ra then
		return NearestRoad(b, zone) == ha.idx
	elseif rb then
		return NearestRoad(a, zone) == hb.idx
	end
	return false
end

local function Walkable(a, b, ha, hb)
	if a.c ~= b.c then return false end
	if not (a.z and b.z) then return true end
	if a.z and (a.z == b.z or a.z == b.z2) and ZoneAllows(a.z, a, b, ha, hb) and LearnedAllows(a.z, a, b, ha, hb) then return true end
	if a.z2 and (a.z2 == b.z or a.z2 == b.z2) and ZoneAllows(a.z2, a, b, ha, hb) and LearnedAllows(a.z2, a, b, ha, hb) then return true end
	return false
end

local function Build()
	speed, flightSpeed = T.GroundSpeed(), T.FlightSpeed()
	hubs = {}
	wipe(roadNear)
	wipe(learnedNear)
	local links = {}
	if ns.db.useFlights then AddTaxiHubs(hubs) end
	if ns.db.useTransports then links = AddDocks(hubs) end
	for _, l in ipairs(AddCrossings(hubs)) do links[#links + 1] = l end
	AddRoads(hubs)
	for _, l in ipairs(AddLearnedRoads(hubs)) do links[#links + 1] = l end
	local n = #hubs
	cost, nextHop, mode = {}, {}, {}
	local INF = T.UNREACHABLE
	for i = 1, n do
		cost[i], nextHop[i], mode[i] = {}, {}, {}
		local hi = hubs[i]
		for j = 1, n do
			local c, m = INF, nil
			if i == j then
				c = 0
			else
				local hj = hubs[j]
				local a, b = hi.w, hj.w
				if Walkable(a, b, hi, hj) then c, m = Walk(a, b, speed), "walk" end
				if hi.kind == "taxi" and hj.kind == "taxi" and a.c == b.c then
					local fly = FLIGHT_OVERHEAD + math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) / flightSpeed
					if fly < c then c, m = fly, "fly" end
				end
			end
			cost[i][j], mode[i][j] = c, m
			nextHop[i][j] = (c < INF) and j or nil
		end
	end
	for _, l in ipairs(links) do
		if l.force or l.time < cost[l.i][l.j] then
			cost[l.i][l.j], cost[l.j][l.i] = l.time, l.time
			mode[l.i][l.j], mode[l.j][l.i] = l.kind, l.kind
			nextHop[l.i][l.j], nextHop[l.j][l.i] = l.j, l.i
		end
	end
	-- Floyd-Warshall: allow each hub k in turn as a stop between every pair
	local t0 = debugprofilestop()
	for k = 1, n do
		local ck = cost[k]
		for i = 1, n do
			local ci, cik = cost[i], cost[i][k]
			if cik < INF then
				local ni = nextHop[i]
				for j = 1, n do
					local via = cik + ck[j]
					if via < ci[j] then
						ci[j] = via
						ni[j] = ni[k]
					end
				end
			end
		end
	end
	wipe(nearCache)
	ns.Log(("travel: %d hubs (%d of %d flight points, %d transport links, %d crossings), ground %.1f yd/s, %.0f ms"):format(n,
		taxiCounts.known, taxiCounts.total, #links, crossCount, speed, debugprofilestop() - t0))
end

-- Settings, known flight points or your level changed: hubs are built again on next use
function T.Reset()
	hubs = nil
	wipe(nearCache)
	wipe(roadNear)
	wipe(learnedNear)
end

local function Ready()
	if not hubs then Build() end
end

-- The hubs you can walk to from a place, nearest first: { { i, cost } }, cached per position table
local function Near(w)
	local list = nearCache[w]
	if list then return list end
	list = {}
	for i, h in ipairs(hubs) do
		if Walkable(w, h.w, nil, h) then
			list[#list + 1] = { i = i, cost = Walk(w, h.w, speed) }
		end
	end
	table.sort(list, function(a, b) return a.cost < b.cost end)
	for i = NEAR_HUBS + 1, #list do list[i] = nil end
	nearCache[w] = list
	return list
end

-- Seconds from a to b (world positions), and the two hubs used (nil, nil when going straight;
-- straight = true when that's only the fallback across zones without a known crossing)
local function Best(a, b)
	Ready()
	local best, ha, hb = T.UNREACHABLE, nil, nil
	if CanWalk(a, b) then best = Walk(a, b, speed) end
	for _, x in ipairs(Near(a)) do
		local row = cost[x.i]
		for _, y in ipairs(Near(b)) do
			local c = x.cost + row[y.i] + y.cost
			if c < best then best, ha, hb = c, x.i, y.i end
		end
	end
	if best >= T.UNREACHABLE and a.c == b.c then
		return Walk(a, b, speed) * CROSS_PENALTY, nil, nil, true
	end
	return best, ha, hb
end

function T.Cost(a, b)
	if not (a and b) then return T.UNREACHABLE end
	return (Best(a, b))
end

---------------------------------------------------------------------------
-- Legs: how to get from a to b, for the tracker and the map line
---------------------------------------------------------------------------
-- { cost, parts = { { mode = "walk" | "fly" | "boat" | "zeppelin" | "tram", from, to, points, fromName, toName } },
--   via = { zone crossings walked through, by name }, guess = true when no known crossing joins the zones }
-- Consecutive walks are one part; its points are where it bends (from, crossings..., to).
function T.Leg(a, b)
	if not (a and b) then return nil end
	local total, ha, hb, guess = Best(a, b)
	local parts, via = {}, {}
	local function Add(m, from, to, fromName, toName)
		local last = parts[#parts]
		if m == "walk" and last and last.mode == "walk" then
			last.to = to
			tinsert(last.points, to)
		else
			parts[#parts + 1] = { mode = m, from = from, to = to, points = { from, to }, fromName = fromName, toName = toName }
		end
	end
	-- the zones walked through: crossing a border puts you in the crossing's other zone
	local zone = a.z
	local function Through(h)
		local w = h.w
		if h.kind == "cross" then
			local nextZone = (w.z == zone) and w.z2 or w.z
			if nextZone and nextZone ~= zone and nextZone ~= b.z then
				local info = C_Map.GetMapInfo(nextZone)
				if info and info.name then via[#via + 1] = info.name end
			end
			zone = nextZone
		elseif h.kind == "gate" then
			if w.z and w.z ~= zone and w.z ~= b.z then
				local info = C_Map.GetMapInfo(w.z)
				if info and info.name then via[#via + 1] = info.name end
			end
			zone = w.z or zone
		else
			zone = w.z or zone
		end
	end
	if not ha then
		if total < T.UNREACHABLE then Add("walk", a, b) end
	else
		Add("walk", a, hubs[ha].w)
		Through(hubs[ha])
		local i = ha
		local guard = 0
		while i ~= hb and guard < 300 do
			local j = nextHop[i][hb]
			if not j then break end
			Add(mode[i][j] or "walk", hubs[i].w, hubs[j].w, hubs[i].name, hubs[j].name)
			Through(hubs[j])
			i, guard = j, guard + 1
		end
		Add("walk", hubs[hb].w, b)
	end
	return { cost = total, parts = parts, via = via, guess = guess, unreachable = total >= T.UNREACHABLE }
end

-- The leg while you're already on a flight: where it lands isn't known here, so it's a straight
-- line at flight speed (planning it as usual would send you back to the flight point you left)
function T.FlyingLeg(a, b)
	if not (a and b) then return nil end
	local d = T.Distance(a, b)
	if not d then return T.Leg(a, b) end
	return { cost = d / T.FlightSpeed(), parts = { { mode = "walk", from = a, to = b, points = { a, b } } }, flying = true }
end

local VERB = { fly = "Fly", boat = "Take the boat", zeppelin = "Take the zeppelin", tram = "Take the tram" }

-- "Fly: Crossroads to Ratchet, then take the boat: Ratchet to Booty Bay", "Walk through Hillsbrad
-- Foothills", or nil when it's a plain walk
function T.LegText(leg)
	if not leg then return nil end
	if leg.flying then return "In flight" end
	if leg.unreachable then return "no known way there" end
	local out = {}
	for _, p in ipairs(leg.parts) do
		if p.mode ~= "walk" and p.mode ~= "gate" then
			out[#out + 1] = ("%s: %s to %s"):format(VERB[p.mode] or p.mode, p.fromName or "?", p.toName or "?")
		end
	end
	if #out == 0 and #(leg.via or {}) > 0 then
		local seen, names = {}, {}
		for _, name in ipairs(leg.via) do
			if not seen[name] then
				seen[name] = true
				names[#names + 1] = name
			end
		end
		out[1] = "On foot through " .. table.concat(names, ", ")
	end
	if #out == 0 then return nil end
	local text = table.concat(out, ", then ")
	-- walking only: say how to get flight paths when there's no flight data for this continent
	local onlyWalk = true
	for _, p in ipairs(leg.parts) do
		if p.mode ~= "walk" and p.mode ~= "gate" then onlyWalk = false end
	end
	local first = leg.parts[1]
	local hint = onlyWalk and first and first.from and T.FlightHint(first.from.c)
	if hint then text = text .. ". " .. hint end
	return text
end

-- "4 min", "45 s", "1 h 05 min"
function T.TimeText(seconds)
	if not seconds or seconds >= T.UNREACHABLE then return "?" end
	if seconds < 60 then return ("%d s"):format(seconds) end
	local minutes = math.floor(seconds / 60 + 0.5)
	if minutes < 60 then return ("%d min"):format(minutes) end
	return ("%d h %02d min"):format(math.floor(minutes / 60), minutes % 60)
end

---------------------------------------------------------------------------
-- Debug
---------------------------------------------------------------------------
local function ZoneName(z)
	local info = z and C_Map.GetMapInfo(z)
	return info and info.name or tostring(z)
end

function T.Describe(full)
	Ready()
	local out = {}
	local docks = 0
	for _, h in ipairs(hubs) do if h.kind == "dock" then docks = docks + 1 end end
	out[#out + 1] = ("travel: ground %.1f yd/s, flight master opened %s, flights %s (%d of %d flight points known, %d retired skipped, from %d maps, %d without flight data%s), transports %s (%d docks), %d zone crossings"):format(
		speed, tostring(T.FlightMasterOpened()), tostring(ns.db.useFlights), taxiCounts.known, taxiCounts.total, taxiCounts.dead or 0, taxiCounts.maps,
		taxiCounts.unlearned or 0, ns.db.allFlightPaths and ", all assumed known" or "", tostring(ns.db.useTransports), docks, crossCount)
	out[#out + 1] = ("flight speed: %.1f yd/s (%s)"):format(flightSpeed, speedSource)
	out[#out + 1] = ("learned roads: %s, %d hubs in %d pieces, %d links (edges walked %d times or more, a hub every %d yd)%s"):format(
		ns.db.useLearnedRoads and "on" or "off", learnedCount.nodes, learnedCount.pieces, learnedCount.links,
		learnedCount.minVisits, learnedCount.spacing,
		learnedCount.tooMany and (" - TOO MANY: over %d hubs even when thinned, not used"):format(MAX_LEARNED_HUBS) or "")
	if full then
		for i, h in ipairs(hubs) do
			out[#out + 1] = ("%d. %s %s  c%s %.0f,%.0f  in %s%s"):format(i, h.kind, h.name, tostring(h.w.c), h.w.x, h.w.y,
				ZoneName(h.w.z), h.w.z2 and (" / " .. ZoneName(h.w.z2)) or "")
		end
		local here = T.PlayerWorld()
		out[#out + 1] = "you: " .. (here and ("c%s %.0f,%.0f in %s"):format(tostring(here.c), here.x, here.y, ZoneName(here.z))
			or "no position (instance?)")
	end
	return out
end
