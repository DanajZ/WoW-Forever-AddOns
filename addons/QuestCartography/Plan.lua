local _, ns = ...

-- The character's quest list and the route built from it.
--   ns.cdb.quests = { { id, auto, forQuest } }  (auto: added because forQuest needs it first)
--   ns.cdb.route  = { at, tasks = { task (Quests.lua, place without its world position), travel }, cost, stats }
-- Building: each quest you can do becomes its tasks (Quests.Tasks); tasks already done are left out;
-- precedence rules tie them together; Route.Solve orders them from where you stand, everything inside
-- one dungeon in as few runs as the rules allow, usually one (Visits).
-- Steps: consecutive tasks at the same spot (turn in one quest, pick up the next) are one step.
local PL = {}
ns.Plan = PL
local Q, T, RT = ns.Quests, ns.Travel, ns.Route

local MAX_PREREQ_DEPTH = 25
-- Raise this when the planner turns quests into different tasks: a saved route built by an older
-- version (no `version`, or a lower one) is planned again at login, so it gains the new steps.
-- 2: dungeon objectives, givers and turn-ins get a step at the entrance.
-- 3: everything inside one dungeon is one run.
-- 4: no objective is dropped: QuestieDB drop sources, quest-reward items as prerequisites, else a
--    step in the quest's dungeon run or at the quest giver.
-- 5: of quests only one of which can be done (A Taste of Flame 4022 / 4023), the route keeps one.
-- 6: a dungeon that can't be one run is split into the fewest runs; fewer stops break ties.
-- 7: a run uses one entrance (Blackrock Depths switched between its two halfway).
-- 8: of orders with (nearly) the same travel, tasks are done at the first visit near them.
-- 9: items you buy instead of gathering are a stop at the auction house that adds the least travel.
-- 10: a target with no spawns whose zone is a dungeon (J'eevee in Scholomance) is part of that dungeon's run;
--     an event objective with a known spot (Scarlet Diversions' command tent) is a step there.
local ROUTE_VERSION = 10
local notes = {}       -- [questID] = { text } from the last build: what couldn't be placed
local state            -- PL.State() cache, dropped by PL.Invalidate()
local flightHintShown  -- the "open a flight master's map" message was printed this session
local legCache = {}

---------------------------------------------------------------------------
-- The quest list
---------------------------------------------------------------------------
function PL.HasQuests()
	return #ns.cdb.quests > 0
end

local function IndexOf(id)
	for i, e in ipairs(ns.cdb.quests) do
		if e.id == id then return i end
	end
end

function PL.Has(id)
	return IndexOf(id) ~= nil
end

function PL.CountSkipped()
	local n = 0
	for _ in pairs(ns.cdb.skipped) do n = n + 1 end
	return n
end

local function InPlan()
	local set = {}
	for _, e in ipairs(ns.cdb.quests) do set[e.id] = true end
	return set
end

-- A quest in the list that only one of can be done together with this one (Q.Alternatives), or nil
function PL.AlternativeInPlan(id)
	for _, e in ipairs(ns.cdb.quests) do
		if Q.AreAlternatives(id, e.id) then return e.id end
	end
end

-- Alternatives that are both in the list (from before this check, or added as you picked one up):
-- the route keeps one, the one in your quest log, else the first in the list.
-- Returns [left-out id] = the id kept instead.
local function Superseded()
	local out, kept = {}, {}
	local function Pass(inLog)
		for _, e in ipairs(ns.cdb.quests) do
			local id = e.id
			if not out[id] and not tContains(kept, id) and Q.InLog(id) == inLog and Q.Status(id) ~= "done" and not Q.Blocked(id) then
				for _, k in ipairs(kept) do
					if Q.AreAlternatives(id, k) then
						out[id] = k
						break
					end
				end
				if not out[id] then kept[#kept + 1] = id end
			end
		end
	end
	Pass(true)
	Pass(false)
	return out
end

-- Adds a quest and (with autoPrereqs) what it needs first, without building
local function AddOne(id, forQuest, added, depth)
	if PL.Has(id) or depth > MAX_PREREQ_DEPTH or PL.AlternativeInPlan(id) then return end
	tinsert(ns.cdb.quests, { id = id, auto = forQuest and true or nil, forQuest = forQuest })
	added[#added + 1] = id
	if ns.db.autoPrereqs then
		for _, pre in ipairs(Q.Prereqs(id, InPlan())) do
			if Q.Get(pre.id) then AddOne(pre.id, id, added, depth + 1) end
		end
	end
end

local function PrintLimits(id)
	for _, l in ipairs(Q.Limits(id)) do
		local color = l.blocking and RED_FONT_COLOR or NORMAL_FONT_COLOR
		print("     " .. color:WrapTextInColorCode(l.text .. (l.blocking and "  (left out of the route)" or "")))
	end
end

function PL.Add(id)
	if not Q.Get(id) then
		ns.Print(("quest %s isn't in World Gazetteer, so where it starts and ends is unknown."):format(tostring(id)))
		return
	end
	if PL.Has(id) then
		ns.Print(Q.Label(id) .. " is already in your route.")
		return
	end
	local alt = PL.AlternativeInPlan(id)
	if alt then
		ns.Print(("%s wasn't added: your route has %s, and only one of them can be done."):format(
			Q.LabelWithID(id), Q.LabelWithID(alt)))
		return
	end
	local added = {}
	AddOne(id, nil, added, 0)
	for i, qid in ipairs(added) do
		if i == 1 then
			ns.Print("added " .. Q.Label(qid) .. GRAY_FONT_COLOR:WrapTextInColorCode("  (" .. Q.STATUS_TEXT[Q.Status(qid)] .. ")"))
		else
			ns.Print("  + " .. Q.Label(qid) .. GRAY_FONT_COLOR:WrapTextInColorCode("  (needed first)"))
		end
		PrintLimits(qid)
	end
	PL.Build()
end

-- Adds several quests (the quest log), one route build at the end
function PL.AddMany(ids)
	local added, unknown, already = {}, 0, 0
	for _, id in ipairs(ids) do
		if not Q.Get(id) then
			unknown = unknown + 1
		elseif PL.Has(id) or PL.AlternativeInPlan(id) then
			already = already + 1
		else
			AddOne(id, nil, added, 0)
		end
	end
	return added, unknown, already
end

function PL.ImportLog()
	local ids = {}
	local n = C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries() or 0
	for i = 1, n do
		local info = C_QuestLog.GetInfo(i)
		if info and not info.isHeader and not info.isHidden and (info.questID or 0) > 0 then ids[#ids + 1] = info.questID end
	end
	local added, unknown, already = PL.AddMany(ids)
	ns.Print(("imported %d quests from your quest log%s%s."):format(#added,
		already > 0 and (", " .. already .. " already in the route") or "",
		unknown > 0 and (", " .. unknown .. " not in World Gazetteer (left out)") or ""))
	for _, qid in ipairs(added) do
		local blocked = Q.Blocked(qid)
		if blocked then
			ns.Print("  " .. Q.Label(qid))
			PrintLimits(qid)
		end
	end
	PL.Build()
end

-- Removes a quest, and the prerequisites that were added only for it
function PL.Remove(id)
	local function Drop(qid)
		local i = IndexOf(qid)
		if not i then return end
		tremove(ns.cdb.quests, i)
		for key in pairs(ns.cdb.skipped) do
			if key:match("^(%d+):") == tostring(qid) then ns.cdb.skipped[key] = nil end
		end
		for j = #ns.cdb.quests, 1, -1 do
			local e = ns.cdb.quests[j]
			if e and e.auto and e.forQuest == qid then Drop(e.id) end
		end
	end
	Drop(id)
	ns.Print("removed " .. Q.Label(id) .. ".")
	PL.Build()
end

function PL.Clear()
	wipe(ns.cdb.quests)
	wipe(ns.cdb.skipped)
	wipe(ns.cdb.buying)
	ns.cdb.route = nil
	wipe(notes)
	PL.Invalidate()
	ns.Print("quest route cleared.")
	ns.Changed()
end

-- For the window and /qcart list: { id, auto, forQuest, status, statusText, limits = { { text, blocking } }, blocked }
function PL.Entries()
	local out = {}
	local superseded = Superseded()
	for _, e in ipairs(ns.cdb.quests) do
		local limits = Q.Limits(e.id)
		if superseded[e.id] then
			limits[#limits + 1] = { text = "Left out: you're doing " .. Q.LabelWithID(superseded[e.id])
				.. " instead, and only one of them can be done", blocking = true }
		end
		local blocked = false
		for _, l in ipairs(limits) do if l.blocking then blocked = true end end
		for _, text in ipairs(notes[e.id] or {}) do limits[#limits + 1] = { text = text, blocking = false, note = true } end
		local status = Q.Status(e.id)
		out[#out + 1] = { id = e.id, auto = e.auto, forQuest = e.forQuest, status = status, statusText = Q.STATUS_TEXT[status],
			limits = limits, blocked = blocked }
	end
	return out
end

---------------------------------------------------------------------------
-- Building the route
---------------------------------------------------------------------------
local function SavedTask(t)
	local p = t.place
	return { key = t.key, quest = t.quest, kind = t.kind, label = t.label,
		place = { uiMap = p.uiMap, x = p.x, y = p.y, area = p.area, name = p.name },
		sources = t.sources, obj = t.obj, objs = t.objs, questOnly = t.questOnly, startItem = t.startItem, dungeon = t.dungeon, buy = t.buy, mat = t.mat, bank = t.bank }
end

-- Whether the visits' rules ({ preds = { visit index } }) have no cycle (Kahn's algorithm)
local function Acyclic(visits)
	local waiting, succs, ready = {}, {}, {}
	for i, v in ipairs(visits) do
		waiting[i] = #v.preds
		succs[i] = succs[i] or {}
		for _, p in ipairs(v.preds) do
			succs[p] = succs[p] or {}
			tinsert(succs[p], i)
		end
		if waiting[i] == 0 then ready[#ready + 1] = i end
	end
	local seen = 0
	while #ready > 0 do
		local i = tremove(ready)
		seen = seen + 1
		for _, s in ipairs(succs[i]) do
			waiting[s] = waiting[s] - 1
			if waiting[s] == 0 then ready[#ready + 1] = s end
		end
	end
	return seen == #visits
end

-- The tasks in an order that keeps every rule (Kahn's algorithm); shorter than `tasks` when the
-- rules have a cycle (bad data).
local function TaskOrder(tasks, before)
	local inSet, waiting, succs = {}, {}, {}
	for _, t in ipairs(tasks) do
		inSet[t], succs[t] = true, {}
	end
	local ready = {}
	for _, t in ipairs(tasks) do
		local n = 0
		for _, p in ipairs(before[t] or {}) do
			if inSet[p] then
				n = n + 1
				tinsert(succs[p], t)
			end
		end
		waiting[t] = n
		if n == 0 then ready[#ready + 1] = t end
	end
	local out, i = {}, 1
	while ready[i] do
		local t = ready[i]
		i = i + 1
		out[#out + 1] = t
		for _, s in ipairs(succs[t]) do
			waiting[s] = waiting[s] - 1
			if waiting[s] == 0 then ready[#ready + 1] = s end
		end
	end
	return out
end

-- The fewest runs one dungeon's tasks (group) can be done in: [task] = run (0, 1, ...), or nil when
-- the rules have a cycle. A task needs a later run than another of the group only when a chain of
-- rules leads from that one out of the dungeon and back in (a quest turned in outside unlocks one
-- inside); a chain that stays inside fits in the same run. run = the most such exits on any chain
-- leading to the task (longest path), which is the fewest runs possible.
local function RunsOf(topo, nTasks, before, group)
	if #topo < nTasks then return nil end
	local inGroup, run, reach = {}, {}, {}
	for _, t in ipairs(group) do inGroup[t] = true end
	for _, x in ipairs(topo) do
		if inGroup[x] then
			local r = 0
			for _, p in ipairs(before[x] or {}) do
				if inGroup[p] then
					if run[p] and run[p] > r then r = run[p] end
				elseif reach[p] and reach[p] + 1 > r then
					r = reach[p] + 1
				end
			end
			run[x] = r
		else
			-- reach: the latest run this outside task waits on (nil: none)
			local r
			for _, p in ipairs(before[x] or {}) do
				local v
				if inGroup[p] then v = run[p] else v = reach[p] end
				if v and (not r or v > r) then r = v end
			end
			reach[x] = r
		end
	end
	return run
end

-- The visits the solver orders: each task on its own, except that everything inside one dungeon
-- (objectives, givers and turn-ins there, of any quest) is done in as few runs as the rules allow.
-- The solver only counts travel, so to it two runs cost no more than one; in play a second run is
-- a whole extra dungeon. So the number of runs comes first and is settled here, before the solver
-- weighs any travel. Usually that's one run; when a quest turned in outside unlocks another inside,
-- it's the fewest that work (RunsOf), each run holding everything that can be done by then.
-- tasks: the route's tasks; before: [task] = { predecessor tasks }.
-- Returns { { tasks = { in order }, w, preds = { visit index } } }, how many dungeons are grouped
-- into runs, how many runs that is.
local function Visits(tasks, before)
	local groupOf, groups, order = {}, {}, {}
	for _, t in ipairs(tasks) do
		local area = t.dungeon and t.place.area
		if area then
			if not groups[area] then
				groups[area] = {}
				order[#order + 1] = area
			end
			tinsert(groups[area], t)
		end
	end

	-- visits from the current grouping (groupOf[task] = area, or nil: on its own)
	local function Build()
		local visits, visitOf, byArea = {}, {}, {}
		for _, t in ipairs(tasks) do
			local area = groupOf[t]
			local i = area and byArea[area]
			if not i then
				visits[#visits + 1] = { tasks = {}, w = t.place.w, preds = {}, run = area and true or nil }
				i = #visits
				if area then byArea[area] = i end
			end
			tinsert(visits[i].tasks, t)
			visitOf[t] = i
		end
		for i, v in ipairs(visits) do
			local has = {}
			for _, t in ipairs(v.tasks) do
				for _, p in ipairs(before[t] or {}) do
					local pv = visitOf[p]
					if pv and pv ~= i and not has[pv] then
						has[pv] = true
						tinsert(v.preds, pv)
					end
				end
			end
		end
		return visits
	end

	local merged, runs = 0, 0
	local topo = TaskOrder(tasks, before)
	for _, area in ipairs(order) do
		local group = groups[area]
		local runOf = #group > 1 and RunsOf(topo, #tasks, before, group)
		if runOf then
			local most = 0
			for _, t in ipairs(group) do
				groupOf[t] = area .. "#" .. runOf[t]
				if runOf[t] > most then most = runOf[t] end
			end
			-- (runs of dungeons grouped earlier can still make a cycle: then this one stays split)
			if Acyclic(Build()) then
				merged = merged + 1
				runs = runs + most + 1
			else
				for _, t in ipairs(group) do groupOf[t] = nil end
			end
		end
	end
	local visits = Build()

	-- inside a run, tasks in an order that keeps the rules (a pickup inside before the objectives)
	for _, v in ipairs(visits) do
		if #v.tasks > 1 then
			local inRun, done, sorted = {}, {}, {}
			for _, t in ipairs(v.tasks) do inRun[t] = true end
			while #sorted < #v.tasks do
				local progress = false
				for _, t in ipairs(v.tasks) do
					if not done[t] then
						local ready = true
						for _, p in ipairs(before[t] or {}) do
							if inRun[p] and not done[p] then ready = false break end
						end
						if ready then
							done[t] = true
							sorted[#sorted + 1] = t
							progress = true
						end
					end
				end
				if not progress then break end  -- can't happen: the merge was checked for cycles
			end
			if #sorted == #v.tasks then v.tasks = sorted end
		end
	end
	return visits, merged, runs
end

-- Orders the visits from `here`. With "Dungeon runs at the end" on, in two parts: first every
-- visit that needs no dungeon run, then the dungeon runs and everything that waits on one (their
-- turn-ins, follow-up quests), solved from where the first part ends. Pickups of dungeon quests
-- stay in the first part, so you collect them while questing.
-- Returns order (visit indices), stats.
-- What the solver minimizes between two visits: the travel time, plus STOP_COST when they're at
-- different spots. Two tasks at one spot (turn in one quest, pick up the next) are then one stop
-- whenever that's free, so of two orders with the same travel the one with fewer stops wins. It
-- stays a tiebreak: a second is nothing next to real travel, but more than Route.lua's EPS, so
-- its improvement passes still act on it. (World positions are cached per spot: one spot, one table.)
local STOP_COST = 1
local function StopCost(a, b)
	local c = T.Cost(a, b)
	if a ~= b then c = c + STOP_COST end
	return c
end

local function SolveVisits(visits, here)
	local function Items(list)
		local items, at = {}, {}
		for i, vi in ipairs(list) do at[vi] = i end
		for i, vi in ipairs(list) do
			local preds = {}
			for _, p in ipairs(visits[vi].preds) do
				if at[p] then preds[#preds + 1] = at[p] end
			end
			items[i] = { w = visits[vi].w, preds = preds }
		end
		return items
	end
	local all = {}
	for i = 1, #visits do all[i] = i end
	if not ns.db.dungeonsLast then
		return RT.Solve(Items(all), here, StopCost)
	end

	-- late: dungeon visits and, transitively, every visit with a late predecessor
	local late = {}
	for i, v in ipairs(visits) do
		for _, t in ipairs(v.tasks) do
			if t.dungeon then late[i] = true break end
		end
	end
	local changed = true
	while changed do
		changed = false
		for i, v in ipairs(visits) do
			if not late[i] then
				for _, p in ipairs(v.preds) do
					if late[p] then
						late[i], changed = true, true
						break
					end
				end
			end
		end
	end
	local early, rest = {}, {}
	for i = 1, #visits do
		if late[i] then rest[#rest + 1] = i else early[#early + 1] = i end
	end
	if #rest == 0 or #early == 0 then
		local order, stats = RT.Solve(Items(all), here, StopCost)
		stats.lateVisits = #rest
		return order, stats
	end

	local o1, s1 = RT.Solve(Items(early), here, StopCost)
	local order = {}
	for x, li in ipairs(o1) do order[x] = early[li] end
	local from = visits[order[#order]]
	from = from.tasks[#from.tasks].place.w
	-- (the second part's cost includes the leg from there to its first visit)
	local o2, s2 = RT.Solve(Items(rest), from, StopCost)
	for _, li in ipairs(o2) do order[#order + 1] = rest[li] end

	local stats = { n = #visits, lateVisits = #rest }
	for _, k in ipairs({ "twoOpt", "orOpt", "pulled", "pullCost", "passes", "matrixMs", "ms", "cost", "initial" }) do
		if s1[k] or s2[k] then stats[k] = (s1[k] or 0) + (s2[k] or 0) end
	end
	stats.budgetHit = s1.budgetHit or s2.budgetHit
	stats.cycle = s1.cycle or s2.cycle
	stats.broken = s1.broken or s2.broken
	return order, stats
end

---------------------------------------------------------------------------
-- Items to buy at the auction house (Quests.Buying)
---------------------------------------------------------------------------
local CITY_YARDS = 200      -- NPCs of one service this close together are one stop (one auction house, one bank)
local BUY_SLACK = 30        -- seconds: a stop this close to the cheapest one goes as early as it can
local services = {}         -- cache: [role] = { place }

-- Service NPCs the data calls friendly to both factions while each spawn serves only one: the
-- faction each zone's spawn belongs to. [npcID] = { [zone areaID] = "Alliance" | "Horde" }
local SPAWN_FACTION = {
	-- Auctioneer Quickcoin (Forever-only): QuestieDB says friendly to both; the Redridge one, at
	-- Three Corners, is out of reach for the Horde (reported in-game, Dec 2026)
	[258878] = { [17] = "Horde", [44] = "Alliance" },
}

-- Whether an NPC serves both factions (a goblin town's auctioneer): friendly or neutral to each
local function ServesBoth(api, id)
	local ok, r = pcall(api.Get, "npc", id)
	return ok and type(r) == "table" and (r.ally or 0) >= 1 and (r.horde or 0) >= 1
end

-- Every NPC of a service you can use, as places: WorldGazetteer's auctioneers or bankers friendly
-- (or neutral) to your faction, their spawns grouped by town. goblin: the place serves both factions.
function PL.ServicePlaces(role)
	if services[role] then return services[role] end
	local api = rawget(_G, "WorldGazetteer")
	if not (api and api.IsReady() and api.Query) then return {} end
	local mine = UnitFactionGroup("player")
	local faction = mine == "Alliance" and "alliance" or "horde"
	local ok, ids = pcall(api.Query, "role:" .. role .. " faction:" .. faction .. ",neutral", "npc")
	local list = {}
	for _, id in ipairs(ok and ids or {}) do
		local sides = SPAWN_FACTION[id]
		local both = ServesBoth(api, id)
		for _, p in ipairs(ns.Places.Spawns("npc", id).points) do
			local side = sides and sides[p.area]
			local near = false
			for _, h in ipairs(list) do
				local d = T.Distance(h.w, p.w)
				if d and d <= CITY_YARDS then near = true break end
			end
			if not near and not (side and side ~= mine) then
				list[#list + 1] = { uiMap = p.uiMap, x = p.x, y = p.y, area = p.area, w = p.w,
					name = ns.Places.Name("npc", id), kind = "npc", id = id, goblin = both and not side }
			end
		end
	end
	services[role] = list
	ns.Log(("%s: %d places (%d NPCs)"):format(role, #list, ok and ids and #ids or 0))
	return list
end

-- The auction houses the player's choice allows (ns.db.auctionHouse): all of them, only their
-- faction's, or only the goblins'. When the choice leaves none, all of them.
local function AuctionHouses()
	local all = PL.ServicePlaces("auctioneer")
	local want = ns.db.auctionHouse
	if want ~= "faction" and want ~= "goblin" then return all end
	local list = {}
	for _, h in ipairs(all) do
		if h.goblin == (want == "goblin") then list[#list + 1] = h end
	end
	if #list == 0 then
		ns.Log(("auction house: no %s ones known, using all of them"):format(want))
		return all
	end
	return list
end

-- Cheapest insertion (https://en.wikipedia.org/wiki/Travelling_salesman_problem#Heuristic_and_approximation_algorithms):
-- each item to buy (or take from the bank) goes to the auction house (bank) and the place in the
-- route (before its quest's turn-in) that add the least travel. A second item for the same stop
-- costs nothing next to the first, so they end up one stop.
local function InsertBuys(flat, buys, here, stats)
	if #buys == 0 then return end
	stats.buys = #buys
	local function W(i) return i == 0 and here or flat[i].place.w end
	for _, b in ipairs(buys) do
		local houses = b.bank and PL.ServicePlaces("banker") or AuctionHouses()
		local last = #flat + 1   -- the latest place it can go: right before the turn-in
		for i, t in ipairs(flat) do
			-- a material goes before whatever step uses it, not just before the turn-in
			if t.quest == b.quest and (t.kind == "turnin" or b.mat and t.kind ~= "pickup") then last = i break end
		end
		-- every auction house at every place it may go; of those within BUY_SLACK of the cheapest,
		-- the earliest (buy it now, when you stand at one, rather than on a trip that's seconds cheaper)
		local options, minDelta = {}, nil
		for _, h in ipairs(houses) do
			for pos = 1, last do
				local prev, nxt = W(pos - 1), flat[pos] and W(pos)
				local delta = T.Cost(prev, h.w)
				if nxt then delta = delta + T.Cost(h.w, nxt) - T.Cost(prev, nxt) end
				options[#options + 1] = { pos = pos, house = h, delta = delta }
				if not minDelta or delta < minDelta then minDelta = delta end
			end
		end
		local bestDelta, bestPos, bestHouse
		if #options == 0 then
			notes[b.quest] = notes[b.quest] or {}
			tinsert(notes[b.quest], b.label .. ": no " .. (b.bank and "banker" or "auction house") .. " known (WorldGazetteer data)")
		end
		for _, o in ipairs(options) do
			if o.delta <= minDelta + BUY_SLACK and (not bestPos or o.pos < bestPos or (o.pos == bestPos and o.delta < bestDelta)) then
				bestDelta, bestPos, bestHouse = o.delta, o.pos, o.house
			end
		end
		if bestPos then
			b.place = bestHouse
			tinsert(flat, bestPos, b)
			ns.Log(("%s %s: %s, before task %d (+%s; cheapest +%s)"):format(b.bank and "bank" or "buy", b.obj.name, bestHouse.name, bestPos, T.TimeText(bestDelta), T.TimeText(minDelta)))
		end
	end
end

function PL.PlaceWorld(place)
	return place and T.World(place.uiMap, place.x, place.y)
end

-- announce: print the summary (an explicit /qcart route); adding quests prints a short line
function PL.Build(announce)
	if not ns.Enabled() then return end
	T.Reset()
	wipe(notes)
	wipe(legCache)
	local here = T.PlayerWorld()
	local inPlan = InPlan()
	local superseded = Superseded()
	-- prerequisites then point at the alternative the route keeps
	for id in pairs(superseded) do inPlan[id] = nil end
	local tasks, byQuest, buys = {}, {}, {}
	local quests, skippedQuests = 0, 0
	for _, e in ipairs(ns.cdb.quests) do
		local id = e.id
		if Q.Status(id) == "done" or Q.Blocked(id) or superseded[id] then
			skippedQuests = skippedQuests + 1
		else
			local list, qnotes = Q.Tasks(id, here)
			notes[id] = qnotes
			if ns.db.skipDungeons and Q.IsInstanceQuest(id, list) then
				skippedQuests = skippedQuests + 1
				tinsert(qnotes, 1, "Left out of the route: dungeon and raid quests are off (options)")
				list = {}
			else
				quests = quests + 1
			end
			local qt = { objectives = {} }
			byQuest[id] = qt
			for _, t in ipairs(list) do
				if t.buy or t.bank then
					-- placed after the solver, at the cheapest auction house (InsertBuys)
					if not (Q.TaskDone(t) or ns.cdb.skipped[t.key]) then buys[#buys + 1] = t end
				elseif not (Q.TaskDone(t) or ns.cdb.skipped[t.key]) then
					tasks[#tasks + 1] = t
					if t.kind == "pickup" then
						qt.pickup = t
					elseif t.kind == "turnin" then
						qt.turnin = t
					else
						tinsert(qt.objectives, t)
					end
				end
			end
		end
	end

	-- precedence rules, as task -> its predecessor tasks
	local before = {}
	local function Rule(task, pred)
		if task and pred and task ~= pred then
			before[task] = before[task] or {}
			tinsert(before[task], pred)
		end
	end
	for id, qt in pairs(byQuest) do
		for _, o in ipairs(qt.objectives) do
			if o.questOnly then Rule(o, qt.pickup) end
			Rule(qt.turnin, o)
		end
		Rule(qt.turnin, qt.pickup)
		for _, pre in ipairs(Q.Prereqs(id, inPlan)) do
			local pq = byQuest[pre.id]
			if pq then
				local need = (pre.need == "done") and (pq.turnin or pq.pickup) or pq.pickup
				Rule(qt.pickup or qt.turnin, need)
			end
		end
	end

	-- the solver orders visits: one per task, except one run per dungeon (Visits)
	local visits, merged, runs = Visits(tasks, before)
	local order, stats = SolveVisits(visits, here)
	stats.dungeonRuns, stats.runCount = merged, runs

	local route = { at = time(), version = ROUTE_VERSION, tasks = {}, stats = stats, quests = quests, left = skippedQuests }
	local flat = {}
	for _, vi in ipairs(order) do
		local v = visits[vi]
		if v.run then
			-- one entrance for the whole run (a dungeon with two, like Blackrock Depths): of the
			-- entrances its tasks were placed at, the nearest to where you come from. Inside, the
			-- run reaches everything; switching entrances halfway counted a trip out and back.
			local best, bestC
			for _, t in ipairs(v.tasks) do
				local c = T.Cost(prevW, t.place.w)
				if not bestC or c < bestC then best, bestC = t.place, c end
			end
			for _, t in ipairs(v.tasks) do t.place = best end
		end
		for _, t in ipairs(v.tasks) do flat[#flat + 1] = t end
	end
	InsertBuys(flat, buys, here, stats)
	local prevW = here
	for _, t in ipairs(flat) do
		local saved = SavedTask(t)
		saved.travel = T.Cost(prevW, t.place.w)
		prevW = t.place.w
		route.tasks[#route.tasks + 1] = saved
	end
	-- the legs as saved (a run's entrance can differ from the one the solver saw: its first task's)
	route.cost = 0
	for _, saved in ipairs(route.tasks) do route.cost = route.cost + (saved.travel or 0) end
	ns.cdb.route = route
	ns.Log(("route: %d tasks, %d quests, %d dungeons in %d runs%s, %s -> %s, 2-opt %d, Or-opt %d, pulled forward %d, %d passes, %.0f ms%s%s"):format(#route.tasks, quests,
		merged, runs, ns.db.dungeonsLast and (", dungeon runs at the end (" .. (stats.lateVisits or 0) .. " visits)") or "",
		T.TimeText(stats.initial), T.TimeText(stats.cost), stats.twoOpt or 0, stats.orOpt or 0, stats.pulled or 0, stats.passes or 0, stats.ms or 0,
		stats.budgetHit and " (time budget hit)" or "", stats.cycle and " (prerequisite cycle)" or ""))
	PL.Invalidate()
	local s = PL.State()
	local steps = s and #s.steps or 0
	if announce then
		ns.Print(("route: %d steps for %d quests, about %s of travel%s."):format(steps, quests, T.TimeText(route.cost),
			(stats.initial and stats.initial > stats.cost + 1) and (" (2-opt and Or-opt saved " .. T.TimeText(stats.initial - stats.cost) .. ")") or ""))
		if skippedQuests > 0 then ns.Print(skippedQuests .. " quests left out (completed or not available to you). /qcart list") end
	elseif #order > 0 then
		ns.Print(("route: %d steps, about %s of travel."):format(steps, T.TimeText(route.cost)))
	end
	-- no flight data at all: say so once per session (each walking leg in the tracker says it too)
	if #order > 0 and not flightHintShown and ns.db.useFlights and not ns.db.allFlightPaths and not T.FlightMasterOpened() then
		flightHintShown = true
		ns.Print(T.FlightHint() .. ".")
	end
	ns.Changed()
end

---------------------------------------------------------------------------
-- Live state, shared by the tracker, the map and the window
---------------------------------------------------------------------------
local function SamePlace(a, b)
	return a.uiMap == b.uiMap and a.x == b.x and a.y == b.y
end

function PL.Invalidate()
	state = nil
end

-- {
--   steps = { { index, tasks = { { task, done, have, need } }, done, place, w, travel } },
--   current                  index of the first step not done (nil: all done)
--   leg                      how to get from you to the current step (Travel.Leg)
--   timeLeft, questsLeft
-- }
function PL.State()
	if state then return state end
	local route = ns.cdb.route
	if not (route and route.tasks) then return nil end
	local steps = {}
	for _, task in ipairs(route.tasks) do
		local done = ns.cdb.skipped[task.key] or Q.TaskDone(task)
		local have, need = Q.Progress(task)
		local entry = { task = task, done = done and true or false, have = have, need = need }
		local last = steps[#steps]
		if last and SamePlace(last.place, task.place) then
			tinsert(last.tasks, entry)
			last.done = last.done and entry.done
		else
			steps[#steps + 1] = { index = #steps + 1, tasks = { entry }, done = entry.done, place = task.place,
				w = PL.PlaceWorld(task.place), travel = task.travel }
		end
	end
	local current
	for _, step in ipairs(steps) do
		if not step.done then
			current = step.index
			break
		end
	end
	local s = { steps = steps, current = current, timeLeft = 0, questsLeft = 0 }
	if current then
		local here = T.PlayerWorld()
		if UnitOnTaxi("player") then
			s.leg = T.FlyingLeg(here, steps[current].w)
		else
			s.leg = T.Leg(here, steps[current].w)
		end
		s.timeLeft = s.leg and s.leg.cost or 0
		for i = current + 1, #steps do s.timeLeft = s.timeLeft + (steps[i].travel or 0) end
	end
	local open = {}
	for _, step in ipairs(steps) do
		for _, e in ipairs(step.tasks) do
			if not e.done then open[e.task.quest] = true end
		end
	end
	for _ in pairs(open) do s.questsLeft = s.questsLeft + 1 end
	state = s
	return s
end

-- How to get to step i from the step before it (the current step: from you)
function PL.StepLeg(i)
	local s = PL.State()
	if not s then return nil end
	if i == s.current then return s.leg end
	local step, prev = s.steps[i], s.steps[i - 1]
	if not (step and prev) then return nil end
	local key = i
	if legCache[key] == nil then legCache[key] = T.Leg(prev.w, step.w) or false end
	return legCache[key] or nil
end

---------------------------------------------------------------------------
-- Actions
---------------------------------------------------------------------------
-- A waypoint on the step's spot. (The map isn't opened from here: doing that from addon code
-- taints it, and waypoints on it then can't be shift-clicked to copy.)
function PL.GoTo(step)
	local place = step and step.place
	local map = place and place.uiMap
	if not (map and UiMapPoint and C_Map.CanSetUserWaypointOnMap and C_Map.CanSetUserWaypointOnMap(map)) then
		ns.Print("can't place a waypoint there (dungeon, or map unknown).")
		return false
	end
	C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(map, place.x / 100, place.y / 100))
	if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
	local zone = C_Map.GetMapInfo(map)
	ns.Print(("waypoint: step %d, %s, %s %.1f, %.1f"):format(step.index, place.name or "", zone and zone.name or "?", place.x, place.y))
	local leg = PL.StepLeg(step.index)
	local how = T.LegText(leg)
	if how then ns.Print("  " .. how) end
	return true
end

function PL.GoToCurrent()
	local s = PL.State()
	if not (s and s.current) then
		ns.Print(s and "every step is done." or "no route yet. /qcart add <quest>")
		return
	end
	PL.GoTo(s.steps[s.current])
end

-- Marks every task of a step done by hand (or not done again)
function PL.SetSkipped(step, skipped)
	for _, e in ipairs(step.tasks) do ns.cdb.skipped[e.task.key] = skipped and true or nil end
	PL.Invalidate()
	ns.Changed()
end

-- Buy an item at the auction house, or stop buying it: an objective item isn't gathered then, and a
-- material a quest item takes gets an auction house stop. Applies to every quest that needs the item;
-- the route is planned again.
function PL.SetBuying(itemID, on)
	ns.cdb.buying[itemID] = on and true or nil
	local name = ns.Places.Name("item", itemID)
	ns.Print((on and "buying %s at the auction house." or "no longer buying %s."):format(name))
	PL.Build()
end

-- Which auction houses items are bought at: "any" (least travel), "faction" or "goblin"
PL.AUCTION_HOUSES = {
	{ "any", "Least travel (any)" },
	{ "faction", "My faction's" },
	{ "goblin", "Goblin (neutral)" },
}
function PL.SetAuctionHouse(which)
	if ns.db.auctionHouse == which then return end
	ns.db.auctionHouse = which
	for _, a in ipairs(PL.AUCTION_HOUSES) do
		if a[1] == which then ns.Print("auction house for items you buy: " .. a[2] .. ".") end
	end
	PL.Build()
end

---------------------------------------------------------------------------
-- Debug
---------------------------------------------------------------------------
function PL.Describe()
	local out = {}
	local route = ns.cdb.route
	if not route then
		out[1] = "route: none"
		return out
	end
	local st = route.stats or {}
	out[#out + 1] = ("route: built %s (planner v%d, current v%d), %d tasks for %d quests (%d left out); travel %s, nearest neighbour gave %s"):format(
		date("%Y-%m-%d %H:%M", route.at or 0), route.version or 1, ROUTE_VERSION, #route.tasks, route.quests or 0, route.left or 0, T.TimeText(st.cost), T.TimeText(st.initial))
	out[#out + 1] = ("  solver: %d visits (%d dungeons in %d runs%s), 2-opt swaps %d, Or-opt moves %d, pulled forward %d (+%.0f s), %d passes, matrix %.0f ms, total %.0f ms%s%s%s"):format(
		st.n or 0, st.dungeonRuns or 0, st.runCount or st.dungeonRuns or 0, st.lateVisits and (", " .. st.lateVisits .. " at the end") or "", st.twoOpt or 0, st.orOpt or 0, st.pulled or 0, st.pullCost or 0, st.passes or 0, st.matrixMs or 0, st.ms or 0, st.budgetHit and ", time budget hit" or "",
		st.cycle and ", prerequisite CYCLE" or "", st.broken and ", order BROKEN" or "")
	local s = PL.State()
	if s then
		out[#out + 1] = ("  state: %d steps, current %s, %d quests open, %s left"):format(#s.steps, tostring(s.current), s.questsLeft,
			T.TimeText(s.timeLeft))
		local cur = s.current and s.steps[s.current]
		if cur then
			for _, e in ipairs(cur.tasks) do
				out[#out + 1] = ("  current: %s [%s] %s at map %s %.1f,%.1f%s"):format(e.task.key, e.task.kind, e.task.label,
					tostring(cur.place.uiMap), cur.place.x or 0, cur.place.y or 0, cur.w and "" or " (NO world position)")
			end
		end
	end
	local n = 0
	for _, list in pairs(notes) do n = n + #list end
	out[#out + 1] = "  unplaced objectives/givers: " .. n .. (next(notes) and "" or " (filled in when the route is planned: /qcart route)")
	local ids = {}
	for id, list in pairs(notes) do
		if #list > 0 then ids[#ids + 1] = id end
	end
	table.sort(ids)
	for _, id in ipairs(ids) do
		for _, text in ipairs(notes[id]) do
			out[#out + 1] = ("    %s: %s"):format(Q.LabelWithID(id), text)
		end
	end
	return out
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local REFRESH_DELAY = 0.5
local TICK = 5          -- seconds: the current leg and time left follow you as you move

-- What the bank holds of every item the quests in your list ask for (while it's open)
local function ScanBank()
	if not (ns.db.bankItems and C_Item and C_Item.GetItemCount) then return end
	for _, e in ipairs(ns.cdb.quests) do
		for _, item in ipairs(Q.ItemObjectives(e.id)) do
			local ok, all = pcall(C_Item.GetItemCount, item.id, true)
			local bags = C_Item.GetItemCount(item.id) or 0
			if ok and all then
				local n = all - bags
				ns.cdb.bank[item.id] = n > 0 and n or nil
			end
		end
	end
end

function PL.Init()
	local f = CreateFrame("Frame")
	for _, event in ipairs({ "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED", "QUEST_LOG_UPDATE", "QUEST_TURNED_IN", "QUEST_ACCEPTED", "QUEST_REMOVED", "BAG_UPDATE_DELAYED",
		"PLAYER_LEVEL_UP", "TAXIMAP_OPENED", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD",
		"PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED" }) do  -- taking off and landing
		f:RegisterEvent(event)
	end
	local pending
	f:SetScript("OnEvent", function(_, event, arg1)
		if not ns.Enabled() then return end
		if event == "PLAYER_LEVEL_UP" then T.Reset() end
		if event == "BANKFRAME_OPENED" then ns.bankOpen = true end
		if event == "BANKFRAME_CLOSED" then ns.bankOpen = false end
		if ns.bankOpen and (event == "BANKFRAME_OPENED" or event == "PLAYERBANKSLOTS_CHANGED" or event == "BAG_UPDATE_DELAYED") then
			ns.SafeCall("bank", ScanBank)
		end
		if event == "TAXIMAP_OPENED" then
			T.Reset()
			local ok, changed = pcall(T.LearnTaxi)
			-- the route was planned with other flight paths: plan it again
			if ok and changed and ns.db.useFlights and not ns.db.allFlightPaths and PL.HasQuests() then
				ns.SafeCall("route", PL.Build)
			end
		end
		if event == "QUEST_TURNED_IN" and PL.Has(arg1) then
			ns.Print(Q.Label(arg1) .. " done.")
		end
		if pending then return end
		pending = true
		C_Timer.After(REFRESH_DELAY, function()
			pending = false
			PL.Invalidate()
			ns.Changed()
		end)
	end)
	C_Timer.NewTicker(TICK, function()
		if ns.Enabled() and ns.cdb.route then
			PL.Invalidate()
			ns.Changed()
		end
	end)
	PL.RebuildIfStale()
end

-- A route saved by an older planner lacks steps the current one makes (a dungeon run between a
-- quest's pickup and turn-in): plan it again once WorldGazetteer has loaded and you have a position
local STALE_TRIES, STALE_WAIT = 10, 2
function PL.RebuildIfStale(try)
	try = try or 1
	local route = ns.cdb.route
	if not (ns.Enabled() and route and PL.HasQuests()) or (route.version or 0) >= ROUTE_VERSION then return end
	local api = rawget(_G, "WorldGazetteer")
	if not (api and api.IsReady() and T.PlayerWorld()) then
		-- not ready yet (or in an instance, where you have no position): later
		if try < STALE_TRIES then C_Timer.After(STALE_WAIT, function() PL.RebuildIfStale(try + 1) end) end
		return
	end
	ns.Log(("route from an older version (%s), planning it again"):format(tostring(route.version or 1)))
	ns.Print("the route was planned by an older version; planning it again.")
	ns.SafeCall("route", PL.Build)
end
