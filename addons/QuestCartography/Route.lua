local _, ns = ...

-- The order of the route: an open path from where you stand through every task, as short (in
-- travel time) as the heuristics below can make it, while keeping every precedence rule
-- ("pick up before the objectives", "turn in the first part before picking up the second").
--
-- 1. Nearest feasible neighbour: from where you are, go to the closest task whose predecessors
--    are all done; repeat. This always gives a valid order.
-- 2. 2-opt (Croes 1958; https://en.wikipedia.org/wiki/2-opt): take two edges (a[i-1], a[i]) and
--    (a[k], a[k+1]) and reconnect them as (a[i-1], a[k]) and (a[i], a[k+1]), which reverses the
--    segment a[i..k]. Because travel time is symmetric (Travel.lua), the reversed segment costs
--    the same inside, so the change in length needs only those four tasks:
--        delta = d(a[i-1], a[k]) + d(a[i], a[k+1]) - d(a[i-1], a[i]) - d(a[k], a[k+1])
--    and a swap is taken when delta < 0. The path is open: position 0 is you (the "depot", which
--    is never moved), and the last task has no successor, so its term is left out. Like the
--    article's code, an improving swap is applied at once and the scan goes on.
--    Precedence: reversing a[i..k] puts every pair inside it in the opposite order, so a reversal
--    is allowed only when no task in the segment has a predecessor in the same segment.
-- 3. Or-opt: move a run of 1 to 3 consecutive tasks to another place in the path (without
--    reversing it). Precedence rules out most 2-opt reversals (a quest's pickup, objectives and
--    turn-in must stay in order), and moving one task, say a turn-in, to later in the route is
--    exactly what 2-opt can't do without reversing what lies between.
-- 2 and 3 repeat until neither finds an improvement, or the time budget runs out.
-- 4. Pull forward (tiebreak): travel alone doesn't care when a task is done, so of two orders that
--    cost the same it may save a task for a later visit to the same town (turn in part 1 now,
--    pick up part 2 on the next trip through). Each stop (the consecutive tasks at one spot, moved
--    together so it stays one stop), front to back, moves to the earliest place in the path where
--    it adds at most PULL_SECONDS of travel and the rules allow it.
local RT = {}
ns.Route = RT

local EPS = 0.5                  -- seconds: smaller gains don't count (no endless tiny swaps)
local MAX_PASSES = 50
local BUDGET_MS = 300            -- a big route stops improving after this long (the game would stutter)
local OR_OPT_MAX = 3
local PULL_SECONDS = 10          -- a task moves earlier when that costs at most this much travel

-- items: { { w = world position, preds = { index, ... } } }; start: your world position (or nil).
-- Returns order (item indices), stats.
function RT.Solve(items, start, costFn)
	local n = #items
	local t0 = debugprofilestop()
	local stats = { n = n, twoOpt = 0, orOpt = 0, passes = 0 }
	if n == 0 then return {}, stats end

	-- cost matrix, 0 = start
	local D = {}
	for i = 0, n do D[i] = {} end
	for i = 0, n do
		D[i][i] = 0
		local wi = (i == 0) and start or items[i].w
		for j = i + 1, n do
			local c = costFn(wi, items[j].w)
			D[i][j], D[j][i] = c, c
		end
	end
	stats.matrixMs = debugprofilestop() - t0

	local preds, succs = {}, {}
	for i = 1, n do preds[i], succs[i] = items[i].preds or {}, {} end
	for i = 1, n do
		for _, p in ipairs(preds[i]) do tinsert(succs[p], i) end
	end

	-- 1. nearest feasible neighbour
	local a, pos = { [0] = 0 }, { [0] = 0 }
	local waiting, placed = {}, {}
	for i = 1, n do waiting[i] = #preds[i] end
	local cur = 0
	for step = 1, n do
		local best, bestC
		for i = 1, n do
			if not placed[i] and waiting[i] <= 0 then
				local c = D[cur][i]
				if not bestC or c < bestC then best, bestC = i, c end
			end
		end
		if not best then
			-- a cycle in the rules (bad data): the rest in list order, rules ignored
			stats.cycle = true
			for i = 1, n do
				if not placed[i] then best = i break end
			end
		end
		placed[best] = true
		a[step], pos[best] = best, step
		for _, s in ipairs(succs[best]) do waiting[s] = waiting[s] - 1 end
		cur = best
	end

	local function Length()
		local total = 0
		for x = 1, n do total = total + D[a[x - 1]][a[x]] end
		return total
	end
	stats.initial = Length()

	-- 2. 2-opt
	local function ReversalKeepsRules(i, k)
		for x = i, k do
			for _, p in ipairs(preds[a[x]]) do
				local pp = pos[p]
				if pp and pp >= i and pp <= k then return false end
			end
		end
		return true
	end

	local function TwoOpt()
		local improved = false
		for i = 1, n - 1 do
			for k = i + 1, n do
				local prev, first, last, after = a[i - 1], a[i], a[k], a[k + 1]
				local delta = D[prev][last] - D[prev][first]
				if after then delta = delta + D[first][after] - D[last][after] end
				if delta < -EPS and ReversalKeepsRules(i, k) then
					local x, y = i, k
					while x < y do
						a[x], a[y] = a[y], a[x]
						pos[a[x]], pos[a[y]] = x, y
						x, y = x + 1, y - 1
					end
					improved = true
					stats.twoOpt = stats.twoOpt + 1
				end
			end
		end
		return improved
	end

	-- 3. Or-opt
	-- Moving a[i..j] to after position t: forward (t > j) the tasks in (j, t] end up before the run,
	-- so none of them may be a successor of a task in the run; backward (t < i - 1) the tasks in
	-- [t + 1, i - 1] end up after it, so none may be a predecessor.
	local function MoveKeepsRules(i, j, t)
		for x = i, j do
			local id = a[x]
			if t > j then
				for _, s in ipairs(succs[id]) do
					local ps = pos[s]
					if ps > j and ps <= t then return false end
				end
			else
				for _, p in ipairs(preds[id]) do
					local pp = pos[p]
					if pp >= t + 1 and pp <= i - 1 then return false end
				end
			end
		end
		return true
	end

	local function Move(i, j, t)
		local run, b = {}, {}
		for x = i, j do run[#run + 1] = a[x] end
		for x = 0, n do
			if x < i or x > j then b[#b + 1] = a[x] end
			if x == t then
				for _, id in ipairs(run) do b[#b + 1] = id end
			end
		end
		for x = 0, n do
			a[x] = b[x + 1]
			pos[a[x]] = x
		end
	end

	local function OrOpt()
		local improved = false
		for len = 1, OR_OPT_MAX do
			local i = 1
			while i + len - 1 <= n do
				local j = i + len - 1
				local prev, first, last, after = a[i - 1], a[i], a[j], a[j + 1]
				-- what taking the run out saves
				local gain = D[prev][first]
				if after then gain = gain + D[last][after] - D[prev][after] end
				local bestT, bestDelta = nil, -EPS
				for t = 0, n do
					if t < i - 1 or t > j then
						local x, y = a[t], a[t + 1]
						local add = D[x][first]
						if y then add = add + D[last][y] - D[x][y] end
						local delta = add - gain
						if delta < bestDelta and MoveKeepsRules(i, j, t) then bestT, bestDelta = t, delta end
					end
				end
				if bestT then
					Move(i, j, bestT)
					improved = true
					stats.orOpt = stats.orOpt + 1
				else
					i = i + 1
				end
				if debugprofilestop() - t0 > BUDGET_MS then return improved end
			end
		end
		return improved
	end

	if not stats.cycle then
		repeat
			stats.passes = stats.passes + 1
			local a1 = TwoOpt()
			local a2 = OrOpt()
			local outOfTime = debugprofilestop() - t0 > BUDGET_MS
			if outOfTime then stats.budgetHit = true end
		until not (a1 or a2) or stats.passes >= MAX_PASSES or outOfTime
	end

	-- 4. pull forward
	local function Pull()
		local x = 2
		while x <= n do
			-- the stop starting at x: every following task at the same spot
			local j = x
			while j < n and items[a[j + 1]].w == items[a[x]].w do j = j + 1 end
			-- (a stop that continues one before it is left alone: splitting it adds a stop)
			if items[a[x - 1]].w ~= items[a[x]].w then
				local first, last, prev, after = a[x], a[j], a[x - 1], a[j + 1]
				local gain = D[prev][first]
				if after then gain = gain + D[last][after] - D[prev][after] end
				for t = 0, x - 2 do
					local y = a[t + 1]
					local delta = D[a[t]][first] + D[last][y] - D[a[t]][y] - gain
					if delta <= PULL_SECONDS and MoveKeepsRules(x, j, t) then
						Move(x, j, t)
						stats.pulled = stats.pulled + 1
						stats.pullCost = stats.pullCost + math.max(delta, 0)
						break
					end
				end
			end
			x = j + 1
			if debugprofilestop() - t0 > BUDGET_MS then
				stats.budgetHit = true
				return
			end
		end
	end
	stats.pulled, stats.pullCost = 0, 0
	if not stats.cycle then Pull() end

	-- every rule still holds (every move was checked; this only reports a bug in /qcart debug)
	local order = {}
	for x = 1, n do order[x] = a[x] end
	for x = 1, n do
		for _, p in ipairs(preds[a[x]]) do
			if pos[p] > x and not stats.cycle then stats.broken = true end
		end
	end
	stats.cost = Length()
	stats.ms = debugprofilestop() - t0
	return order, stats
end
