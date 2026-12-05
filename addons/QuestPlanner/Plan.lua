local _, ns = ...

-- The character's quest list and the route built from it.
--   ns.cdb.quests = { { id, auto, forQuest } }  (auto: added because forQuest needs it first)
--   ns.cdb.route  = { at, tasks = { task (Quests.lua, place without its world position), travel }, cost, stats }
-- Building: each quest you can do becomes its tasks (Quests.Tasks); tasks already done are left out;
-- precedence rules tie them together; Route.Solve orders them from where you stand.
-- Steps: consecutive tasks at the same spot (turn in one quest, pick up the next) are one step.
local PL = {}
ns.Plan = PL
local Q, T, RT = ns.Quests, ns.Travel, ns.Route

local MAX_PREREQ_DEPTH = 25
local notes = {}       -- [questID] = { text } from the last build: what couldn't be placed
local state            -- PL.State() cache, dropped by PL.Invalidate()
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

-- Adds a quest and (with autoPrereqs) what it needs first, without building
local function AddOne(id, forQuest, added, depth)
	if PL.Has(id) or depth > MAX_PREREQ_DEPTH then return end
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
		ns.Print(("quest %s isn't in ForeverDB, so where it starts and ends is unknown."):format(tostring(id)))
		return
	end
	if PL.Has(id) then
		ns.Print(Q.Label(id) .. " is already in your route.")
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
		elseif PL.Has(id) then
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
		unknown > 0 and (", " .. unknown .. " not in ForeverDB (left out)") or ""))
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
	ns.cdb.route = nil
	wipe(notes)
	PL.Invalidate()
	ns.Print("quest route cleared.")
	ns.Changed()
end

-- For the window and /qp list: { id, auto, forQuest, status, statusText, limits = { { text, blocking } }, blocked }
function PL.Entries()
	local out = {}
	for _, e in ipairs(ns.cdb.quests) do
		local limits = Q.Limits(e.id)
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
		sources = t.sources, obj = t.obj, objs = t.objs, questOnly = t.questOnly, startItem = t.startItem, dungeon = t.dungeon }
end

function PL.PlaceWorld(place)
	return place and T.World(place.uiMap, place.x, place.y)
end

-- announce: print the summary (an explicit /qp route); adding quests prints a short line
function PL.Build(announce)
	if not ns.Enabled() then return end
	T.Reset()
	wipe(notes)
	wipe(legCache)
	local here = T.PlayerWorld()
	local inPlan = InPlan()
	local tasks, byQuest = {}, {}
	local quests, skippedQuests = 0, 0
	for _, e in ipairs(ns.cdb.quests) do
		local id = e.id
		if Q.Status(id) == "done" or Q.Blocked(id) then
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
				if not (Q.TaskDone(t) or ns.cdb.skipped[t.key]) then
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

	local index = {}
	for i, t in ipairs(tasks) do index[t] = i end
	local items = {}
	for i, t in ipairs(tasks) do
		local preds = {}
		for _, p in ipairs(before[t] or {}) do preds[#preds + 1] = index[p] end
		items[i] = { w = t.place.w, preds = preds }
	end
	local order, stats = RT.Solve(items, here, T.Cost)

	local route = { at = time(), tasks = {}, stats = stats, quests = quests, left = skippedQuests }
	local prevW = here
	for _, i in ipairs(order) do
		local t = tasks[i]
		local saved = SavedTask(t)
		saved.travel = T.Cost(prevW, t.place.w)
		prevW = t.place.w
		route.tasks[#route.tasks + 1] = saved
	end
	route.cost = stats.cost
	ns.cdb.route = route
	ns.Log(("route: %d tasks, %d quests, %s -> %s, 2-opt %d, Or-opt %d, %d passes, %.0f ms%s%s"):format(#order, quests,
		T.TimeText(stats.initial), T.TimeText(stats.cost), stats.twoOpt or 0, stats.orOpt or 0, stats.passes or 0, stats.ms or 0,
		stats.budgetHit and " (time budget hit)" or "", stats.cycle and " (prerequisite cycle)" or ""))
	PL.Invalidate()
	local s = PL.State()
	local steps = s and #s.steps or 0
	if announce then
		ns.Print(("route: %d steps for %d quests, about %s of travel%s."):format(steps, quests, T.TimeText(stats.cost),
			(stats.initial and stats.initial > stats.cost + 1) and (" (2-opt and Or-opt saved " .. T.TimeText(stats.initial - stats.cost) .. ")") or ""))
		if skippedQuests > 0 then ns.Print(skippedQuests .. " quests left out (completed or not available to you). /qp list") end
	elseif #order > 0 then
		ns.Print(("route: %d steps, about %s of travel."):format(steps, T.TimeText(stats.cost)))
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
		ns.Print(s and "every step is done." or "no route yet. /qp add <quest>")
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
	out[#out + 1] = ("route: built %s, %d tasks for %d quests (%d left out); travel %s, nearest neighbour gave %s"):format(
		date("%Y-%m-%d %H:%M", route.at or 0), #route.tasks, route.quests or 0, route.left or 0, T.TimeText(st.cost), T.TimeText(st.initial))
	out[#out + 1] = ("  solver: 2-opt swaps %d, Or-opt moves %d, %d passes, matrix %.0f ms, total %.0f ms%s%s%s"):format(
		st.twoOpt or 0, st.orOpt or 0, st.passes or 0, st.matrixMs or 0, st.ms or 0, st.budgetHit and ", time budget hit" or "",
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
	out[#out + 1] = "  unplaced objectives/givers: " .. n
	return out
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local REFRESH_DELAY = 0.5
local TICK = 5          -- seconds: the current leg and time left follow you as you move

function PL.Init()
	local f = CreateFrame("Frame")
	for _, event in ipairs({ "QUEST_LOG_UPDATE", "QUEST_TURNED_IN", "QUEST_ACCEPTED", "QUEST_REMOVED", "BAG_UPDATE_DELAYED",
		"PLAYER_LEVEL_UP", "TAXIMAP_OPENED", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD",
		"PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED" }) do  -- taking off and landing
		f:RegisterEvent(event)
	end
	local pending
	f:SetScript("OnEvent", function(_, event, arg1)
		if not ns.Enabled() then return end
		if event == "PLAYER_LEVEL_UP" or event == "TAXIMAP_OPENED" then T.Reset() end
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
end
