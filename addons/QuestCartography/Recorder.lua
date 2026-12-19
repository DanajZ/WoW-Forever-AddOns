local _, ns = ...

-- Learns from how this character really moves, per character (QuestCartographyCharDB):
--   speeds   your average speed on foot, mounted and on flight paths, kept up to date as you play, so a
--            mount upgrade or a flight speed talent shows up on its own (option "Use your own average
--            speeds": Travel.lua plans with them)
--   paths    where you walk and ride (layer "ground") and where flights go (layer "air"), to check and
--            extend Data\Roads.lua (option "Record the roads you walk")
-- Both are off until the player turns them on; /qcart paths shows what was learned.
--
-- Every SAMPLE_INTERVAL seconds a sample is taken. On the ground, while you run or ride in a fairly
-- straight line, it goes into a grid of cells (CELL yards): how many samples landed in a cell and their
-- average position, so noise averages out to one point per cell; moving from one cell to the next counts
-- a visit of the edge between them. A road is a chain of well-used edges; a one-off detour has a count
-- of 1 and is ignored (/qcart paths lists edges used MIN_EDGE times or more).
-- Not recorded, and the trail is cut: falling (jumps, slow fall), free flight, swimming, being dead, a
-- jump in position (portals, teleports), standing still, and wandering in circles (farming a camp). The
-- client gives no height, so a cliff can only be told apart by the fall.
-- On a flight path the positions go to the "air" layer (coarser cells), and when it ends the straight
-- distance from take-off to landing over the time it took is one observation of your flight speed, the
-- same "effective speed" the route planner uses between flight points.
--
-- Size: cells and edges are capped, and every DECAY_DAYS the counts are halved and what falls to zero
-- is dropped, so the roads you use keep their weight and one-off wandering fades away.
local R = {}
ns.Recorder = R

local SAMPLE_INTERVAL = 2     -- seconds between samples
local WINDOW = 4              -- ground samples kept to judge "walking in a line"
local MIN_STRAIGHT = 0.7      -- net distance / distance walked over the window
local MAX_STEP_SPEED = 30     -- yards/second: further than this between two ground samples is a teleport
local MIN_MOVING = 0.6        -- share of run speed that counts as moving
local MIN_EDGE = 3            -- visits for an edge to show in /qcart paths
local DECAY_DAYS = 14

local LAYERS = {
	ground = { cell = 30, maxCells = 20000, maxEdges = 40000 },
	air = { cell = 100, maxCells = 8000, maxEdges = 16000 },
}

-- Average speeds: the first MIN_SAMPLES observations make a plain average, then each new one moves it
-- by `rate`. Observations far from the average (a speed potion, a snare) are ignored once it is known.
local SPEEDS = {
	foot = { rate = 0.05, min = 15 },    -- observations are ground samples
	mount = { rate = 0.05, min = 15 },
	taxi = { rate = 0.25, min = 3 },     -- observations are whole flights
}
local MAX_SPEED_RATIO = 2

local ticker
local trail = {}              -- recent ground positions { x, y }, oldest first
local lastKey = {}            -- [layer] = the cell of the previous accepted sample
local flight                  -- the flight in progress: { t0, x0, y0, c, t, x, y }
local counts = { samples = 0, kept = 0, flights = 0, skipped = {} }   -- this session, for /qcart paths

local function Count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

local function Store()
	local d = ns.cdb.pathData
	if type(d) ~= "table" then d = {} ns.cdb.pathData = d end
	return d
end

local function Layer(name)
	local d = Store()
	local l = d[name]
	if type(l) ~= "table" then l = {} d[name] = l end
	if type(l.cells) ~= "table" then l.cells = {} end
	if type(l.edges) ~= "table" then l.edges = {} end
	return l
end

local function Cut(reason)
	counts.skipped[reason] = (counts.skipped[reason] or 0) + 1
	wipe(trail)
	lastKey.ground = nil
end

---------------------------------------------------------------------------
-- Speeds
---------------------------------------------------------------------------
-- The learned average for "foot", "mount" or "taxi", and how many observations back it; nil until
-- there are enough
function R.Speed(mode)
	local sp = type(ns.cdb.speeds) == "table" and ns.cdb.speeds[mode]
	local cfg = SPEEDS[mode]
	if sp and cfg and sp.n >= cfg.min and sp.avg > 0 then return sp.avg, sp.n end
end

local function LearnSpeed(mode, obs)
	local cfg = SPEEDS[mode]
	if not (cfg and obs and obs > 0) then return end
	if type(ns.cdb.speeds) ~= "table" then ns.cdb.speeds = {} end
	local sp = ns.cdb.speeds[mode]
	if type(sp) ~= "table" then sp = { avg = obs, n = 0 } ns.cdb.speeds[mode] = sp end
	if sp.n >= cfg.min and (obs > sp.avg * MAX_SPEED_RATIO or obs < sp.avg / MAX_SPEED_RATIO) then return end
	sp.n = math.min(sp.n + 1, 1e6)
	sp.avg = math.floor((sp.avg + (obs - sp.avg) * math.max(1 / sp.n, cfg.rate)) * 100 + 0.5) / 100
end

---------------------------------------------------------------------------
-- Cells and edges
---------------------------------------------------------------------------
local function AddPoint(name, x, y, continent)
	local cfg, l = LAYERS[name], Layer(name)
	local key = ("%d:%d:%d"):format(continent, math.floor(x / cfg.cell), math.floor(y / cfg.cell))
	local cell = l.cells[key]
	if not cell then
		if (l.cellCount or Count(l.cells)) >= cfg.maxCells then
			counts.skipped.full = (counts.skipped.full or 0) + 1
			lastKey[name] = nil
			return
		end
		local zone = 0
		if name == "ground" then
			local map = C_Map.GetBestMapForUnit("player")
			zone = ns.Travel.ZoneOf(map) or 0
		end
		cell = { 0, 0, 0, zone }
		l.cells[key] = cell
		l.cellCount = (l.cellCount or Count(l.cells) - 1) + 1
	end
	cell[1], cell[2], cell[3] = cell[1] + 1, cell[2] + x, cell[3] + y
	counts.kept = counts.kept + 1

	local prev = lastKey[name]
	if prev and prev ~= key then
		local edge = prev < key and (prev .. "|" .. key) or (key .. "|" .. prev)
		local n = l.edges[edge]
		if n then
			l.edges[edge] = n + 1
		elseif (l.edgeCount or Count(l.edges)) < cfg.maxEdges then
			l.edges[edge] = 1
			l.edgeCount = (l.edgeCount or Count(l.edges) - 1) + 1
		end
	end
	lastKey[name] = key
end

-- Halves every count and drops what reaches zero; run when the data is older than DECAY_DAYS
local function Decay(l)
	local cells, edges = 0, 0
	for key, cell in pairs(l.cells) do
		local n = math.floor(cell[1] / 2)
		if n < 1 then
			l.cells[key] = nil
		else
			local f = n / cell[1]
			cell[1], cell[2], cell[3] = n, cell[2] * f, cell[3] * f
			cells = cells + 1
		end
	end
	for key, n in pairs(l.edges) do
		local a, b = key:match("^(.-)|(.+)$")
		n = math.floor(n / 2)
		if n < 1 or not (l.cells[a] and l.cells[b]) then
			l.edges[key] = nil
		else
			l.edges[key] = n
			edges = edges + 1
		end
	end
	l.cellCount, l.edgeCount = cells, edges
end

local function DecayIfDue()
	local d = Store()
	local now = time()
	if not d.decayed then
		d.decayed = now
	elseif now - d.decayed > DECAY_DAYS * 86400 then
		for name in pairs(LAYERS) do Decay(Layer(name)) end
		d.decayed = now
		ns.Log("learned roads: counts halved")
	end
end

---------------------------------------------------------------------------
-- Sampling
---------------------------------------------------------------------------
local function FinishFlight()
	local f = flight
	flight = nil
	lastKey.air = nil
	if not f then return end
	counts.flights = counts.flights + 1
	local dur = f.t - f.t0
	local dist = math.sqrt((f.x - f.x0) ^ 2 + (f.y - f.y0) ^ 2)
	-- a real flight: some time in the air and a real distance; the effective speed is straight line over time
	if dur >= 20 and dist >= 200 then
		local v = dist / dur
		if v >= 8 and v <= 80 then LearnSpeed("taxi", v) end
	end
end

local function Sample()
	counts.samples = counts.samples + 1
	local paths = ns.db.recordPaths
	local now = GetTime()
	if UnitIsDeadOrGhost("player") then
		FinishFlight()
		return Cut("dead")
	end
	if UnitOnTaxi("player") then
		wipe(trail)
		lastKey.ground = nil
		local x, y, _, continent = UnitPosition("player")
		if not (x and y and continent) then
			counts.skipped["flight without position"] = (counts.skipped["flight without position"] or 0) + 1
			return
		end
		if not flight then flight = { t0 = now, x0 = x, y0 = y, c = continent } end
		flight.t, flight.x, flight.y = now, x, y
		if paths then AddPoint("air", x, y, continent) end
		return
	end
	if flight then FinishFlight() end
	if IsFalling() then return Cut("falling") end
	if IsFlying() then return Cut("flying") end
	if IsSwimming() or IsSubmerged() then return Cut("water") end
	local current, run = GetUnitSpeed("player")
	if not current or current <= 0 or not run or run <= 0 or current < run * MIN_MOVING then return Cut("still") end
	local x, y, _, continent = UnitPosition("player")
	if not (x and y and continent) then return Cut("no position") end
	local last = trail[#trail]
	-- a portal, hearthstone or other teleport: a jump in position, or another continent (whose coordinates mean something else)
	if last and (last[3] ~= continent or math.sqrt((x - last[1]) ^ 2 + (y - last[2]) ^ 2) > MAX_STEP_SPEED * SAMPLE_INTERVAL) then
		Cut("teleport")
	end
	trail[#trail + 1] = { x, y, continent }
	if #trail > WINDOW then tremove(trail, 1) end
	if #trail < WINDOW then return end
	-- in a line? net distance across the window against the distance walked
	local walked = 0
	for i = 2, #trail do
		walked = walked + math.sqrt((trail[i][1] - trail[i - 1][1]) ^ 2 + (trail[i][2] - trail[i - 1][2]) ^ 2)
	end
	local net = math.sqrt((trail[#trail][1] - trail[1][1]) ^ 2 + (trail[#trail][2] - trail[1][2]) ^ 2)
	if walked <= 0 or net / walked < MIN_STRAIGHT then
		counts.skipped.circling = (counts.skipped.circling or 0) + 1
		lastKey.ground = nil
		return
	end
	LearnSpeed(IsMounted() and "mount" or "foot", current)
	if paths then AddPoint("ground", x, y, continent) end
end

local function Tick() ns.SafeCall("recorder", Sample) end

-- Starts or stops the sampling: it runs while either option is on
function R.Refresh()
	local want = ns.db and (ns.db.recordPaths or ns.db.learnedSpeeds)
	if want and not ticker then
		ticker = C_Timer.NewTicker(SAMPLE_INTERVAL, Tick)
	elseif not want and ticker then
		ticker:Cancel()
		ticker = nil
		wipe(trail)
		wipe(lastKey)
		flight = nil
	end
end

function R.Init()
	ns.db.pathData = nil   -- the first version kept it account-wide
	DecayIfDue()
	R.Refresh()
end

function R.ResetPaths()
	local d = Store()
	d.ground, d.air = nil, nil
	wipe(trail)
	wipe(lastKey)
end

function R.ResetSpeeds()
	ns.cdb.speeds = nil
end

---------------------------------------------------------------------------
-- /qcart paths
---------------------------------------------------------------------------
-- Lines for /qcart paths [air]: speeds, totals, this session, and the most used edges of the layer in
-- your current zone as map percentages (what you read off the world map with the cursor)
function R.Describe(name, limit)
	name = LAYERS[name] and name or "ground"
	local l = Layer(name)
	local out = {}
	local function Speed(mode, label)
		local sp = type(ns.cdb.speeds) == "table" and ns.cdb.speeds[mode]
		if not sp then return label .. " not learned yet" end
		return ("%s %.1f yd/s over %d %s%s"):format(label, sp.avg, sp.n, mode == "taxi" and "flights" or "samples",
			R.Speed(mode) and "" or " (too few to use yet)")
	end
	out[#out + 1] = ("speeds (%s): %s; %s; %s"):format(ns.db.learnedSpeeds and "in use" or "not in use: option off",
		Speed("foot", "on foot"), Speed("mount", "mounted"), Speed("taxi", "flying"))
	local skipped = {}
	for reason, n in pairs(counts.skipped) do skipped[#skipped + 1] = reason .. " " .. n end
	table.sort(skipped)
	out[#out + 1] = ("recording roads %s; layer %s: %d cells, %d edges (limits %d / %d)"):format(
		ns.db.recordPaths and "on" or "off", name, Count(l.cells), Count(l.edges), LAYERS[name].maxCells, LAYERS[name].maxEdges)
	out[#out + 1] = ("this session: %d samples, %d kept, %d flights; left out: %s"):format(counts.samples, counts.kept,
		counts.flights, #skipped > 0 and table.concat(skipped, ", ") or "none")
	local map = C_Map.GetBestMapForUnit("player")
	local zone = map and ns.Travel.ZoneOf(map)
	if name == "ground" and not zone then
		out[#out + 1] = "no zone here: stand in a zone to list its roads"
		return out
	end
	local list = {}
	for edge, n in pairs(l.edges) do
		local a, b = edge:match("^(.-)|(.+)$")
		local ca, cb = l.cells[a], l.cells[b]
		if n >= MIN_EDGE and ca and cb and (name == "air" or ca[4] == zone) then
			list[#list + 1] = { a = ca, b = cb, n = n, c = tonumber(a:match("^(%-?%d+):")) }
		end
	end
	table.sort(list, function(p, q) return p.n > q.n end)
	local info = zone and C_Map.GetMapInfo(zone)
	out[#out + 1] = ("%s: %d edges used %d times or more; most used:"):format(
		name == "air" and "flights" or (info and info.name or tostring(zone)), #list, MIN_EDGE)
	for i = 1, math.min(#list, limit or 15) do
		local e = list[i]
		local function Pct(cell)
			local ok, id, pos = pcall(C_Map.GetMapPosFromWorldPos, e.c, CreateVector2D(cell[2] / cell[1], cell[3] / cell[1]),
				name == "ground" and zone or nil)
			if not (ok and pos) then return "?" end
			local mi = name == "air" and C_Map.GetMapInfo(id)
			return ("%s%.1f, %.1f"):format(mi and mi.name and (mi.name .. " ") or "", pos.x * 100, pos.y * 100)
		end
		out[#out + 1] = ("  x%d  %s  ->  %s"):format(e.n, Pct(e.a), Pct(e.b))
	end
	return out
end
