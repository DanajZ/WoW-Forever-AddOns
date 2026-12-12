local _, ns = ...

-- Saved plans and their routes.
--   ns.db.plans[id] = { id, title, icon, items = { { itemID, need } }, count?, created, tracked,
--                       pins = { [itemID] = area }, route = { stop, ... }, unsourced = { itemID, ... }, routeAt }
--   items hold one craft's reagents (need = per craft), or a single item without need.
--   count: how many crafts, or how many of the single item to have (0 / nil: no target).
--   stop = { kind = "farm" | "buy", area, uiMap, x, y, label, npcID?, items = { itemID, ... } }
-- A route covers what the plan still needs: vendor items become one "buy" stop per
-- vendor, everything else is covered by as few farming zones as possible (greedy set
-- cover over each item's good zones), and the stops are ordered from where you stand
-- (nearest neighbour, then 2-opt) by world distance.
local PL = {}
ns.Plans = PL
local S, P = ns.Sources, ns.Planner

local GOOD_ZONE = 0.4             -- a zone is a candidate for an item when it scores this share of its best zone
local MAX_CANDIDATES = 5
local OTHER_CONTINENT = 50000     -- extra distance for a stop on another continent (a boat or flight away)
local UNKNOWN_DISTANCE = 100000   -- a stop without coordinates (dungeons) goes last
local FACTION_LETTER = { Alliance = "A", Horde = "H" }

---------------------------------------------------------------------------
-- Amount
---------------------------------------------------------------------------
-- A recipe plan's items carry a need per craft; a single item has none.
function PL.IsRecipe(plan)
	local first = plan.items and plan.items[1]
	return first ~= nil and first.need ~= nil
end

-- The plan's items with the amount applied: what Planner.Expand starts from
function PL.Roots(plan)
	local count = tonumber(plan.count)
	if not count or count < 1 then return plan.items end
	local roots = {}
	for i, it in ipairs(plan.items) do
		roots[i] = { itemID = it.itemID, need = (it.need or 1) * count }
	end
	return roots
end

---------------------------------------------------------------------------
-- Saved plans
---------------------------------------------------------------------------
function PL.List()
	local list = {}
	for _, plan in pairs(ns.db.plans) do list[#list + 1] = plan end
	table.sort(list, function(a, b) return (a.created or 0) > (b.created or 0) end)
	return list
end

function PL.Tracked()
	local list = {}
	for _, plan in ipairs(PL.List()) do
		if plan.tracked then list[#list + 1] = plan end
	end
	return list
end

-- Saves (or updates, when a plan with this title exists) and tracks it. Returns the saved plan.
function PL.Save(plan)
	local saved = plan.id and ns.db.plans[plan.id]
	if not saved then
		for _, p in pairs(ns.db.plans) do
			if p.title == plan.title then saved = p end
		end
	end
	if not saved then
		ns.db.nextPlanID = (ns.db.nextPlanID or 0) + 1
		saved = { id = ns.db.nextPlanID, created = time(), pins = {} }
		ns.db.plans[saved.id] = saved
	end
	saved.title, saved.icon, saved.outputItemID = plan.title, plan.icon, plan.outputItemID
	saved.items = CopyTable(plan.items)
	saved.count = plan.count
	saved.pins = plan.pins or saved.pins or {}
	saved.tracked = true
	plan.id = saved.id
	PL.BuildRoute(saved)
	return saved
end

function PL.SetTracked(id, tracked)
	local plan = ns.db.plans[id]
	if plan then
		plan.tracked = tracked or nil
		PL.Changed()
	end
end

function PL.Delete(id)
	ns.db.plans[id] = nil
	if ns.db.mapPlanID == id then ns.db.mapPlanID = nil end
	PL.Changed()
end

-- "Delete plan" in a menu: a submenu whose one entry confirms. (No StaticPopup: showing
-- Blizzard's popups from addon code taints their frames, and Blizzard's next protected action
-- through them is blocked and blamed on ResourceSurvey.)
function PL.AddDeleteEntry(root, plan)
	local sub = root:CreateButton("Delete plan")
	sub:CreateButton(("Yes, delete \"%s\""):format(plan.title), function() PL.Delete(plan.id) end)
end

-- Sets how many crafts (recipe) or items (single item) a saved plan is for; nil / 0: no target.
-- The route covers what is still short, so it is rebuilt once the typing stops.
local countTimer
function PL.SetCount(plan, value)
	value = (value and value > 0) and value or nil
	if plan.count == value then return end
	plan.count = value
	if ns.UI and ns.UI.SavedCountChanged then ns.UI.SavedCountChanged(plan.id, value) end
	if countTimer then countTimer:Cancel() end
	countTimer = C_Timer.NewTimer(0.6, function()
		countTimer = nil
		if ns.db.plans[plan.id] then ns.SafeCall("route", PL.BuildRoute, plan) end
	end)
end

function PL.Pin(plan, itemID, area)
	plan.pins = plan.pins or {}
	plan.pins[itemID] = area
	if plan.id and ns.db.plans[plan.id] then PL.BuildRoute(ns.db.plans[plan.id]) end
end

---------------------------------------------------------------------------
-- Positions and distances
---------------------------------------------------------------------------
-- { c = continent, x, y } in world yards, or nil when the map can't place it
function PL.World(uiMap, x, y)
	if not (uiMap and x and y and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
	local ok, continent, pos = pcall(C_Map.GetWorldPosFromMapPos, uiMap, CreateVector2D(x / 100, y / 100))
	if ok and continent and pos then return { c = continent, x = pos.x, y = pos.y } end
end

-- A stop's map, looked up now: the map id saved with an older route can be missing or stale
function PL.StopMap(stop)
	return S.UiMap(stop.area) or stop.uiMap
end

function PL.PlayerWorld()
	local map = C_Map.GetBestMapForUnit("player")
	local pos = map and C_Map.GetPlayerMapPosition(map, "player")
	if pos then return PL.World(map, pos.x * 100, pos.y * 100) end
end

local function Distance(a, b)
	if not (a and b) then return UNKNOWN_DISTANCE end
	local d = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
	if a.c ~= b.c then d = d + OTHER_CONTINENT end
	return d
end

-- Open path from `start` through every stop: nearest neighbour, then 2-opt until no swap helps.
function PL.OrderStops(stops, start)
	for _, stop in ipairs(stops) do stop.world = PL.World(PL.StopMap(stop), stop.x, stop.y) end
	local order, left, here = {}, {}, start
	for i, stop in ipairs(stops) do left[i] = stop end
	while #left > 0 do
		local bestI, bestD = 1, math.huge
		for i, stop in ipairs(left) do
			local d = Distance(here, stop.world)
			if d < bestD then bestI, bestD = i, d end
		end
		local stop = tremove(left, bestI)
		order[#order + 1] = stop
		here = stop.world
	end

	local function At(i) return i == 0 and start or (order[i] and order[i].world) end
	local improved, passes = true, 0
	while improved and passes < 50 do
		improved, passes = false, passes + 1
		for i = 1, #order - 1 do
			for k = i + 1, #order do
				local before = Distance(At(i - 1), At(i)) + (order[k + 1] and Distance(At(k), At(k + 1)) or 0)
				local after = Distance(At(i - 1), At(k)) + (order[k + 1] and Distance(At(i), At(k + 1)) or 0)
				if after + 1 < before then
					local a, b = i, k
					while a < b do
						order[a], order[b] = order[b], order[a]
						a, b = a + 1, b - 1
					end
					improved = true
				end
			end
		end
	end
	for _, stop in ipairs(order) do stop.world = nil end  -- not worth saving
	return order
end

---------------------------------------------------------------------------
-- Route building
---------------------------------------------------------------------------
local function IsFriendly(npc)
	local mine = FACTION_LETTER[UnitFactionGroup("player")]
	return type(npc.friendly) == "string" and mine ~= nil and npc.friendly:find(mine, 1, true) ~= nil
end

-- The friendly vendor of an item nearest to `from`: { npcID, name, area, x, y } or nil
local function NearestVendor(itemID, from)
	local best, bestD
	for _, npcID in ipairs(S.Vendors(itemID)) do
		local npc = S.Npc(npcID)
		if npc and IsFriendly(npc) then
			for area, points in pairs(npc.spawns or {}) do
				local uiMap = S.UiMap(area)
				for _, p in ipairs(points) do
					if p[1] and p[1] >= 0 then
						local d = Distance(from, PL.World(uiMap, p[1], p[2]))
						if not bestD or d < bestD then
							best, bestD = { npcID = npcID, name = npc.name, area = area, uiMap = uiMap, x = p[1], y = p[2] }, d
						end
					end
				end
			end
		end
	end
	return best
end

-- What the plan still has to gather: items short that aren't being crafted from their reagents
function PL.Needs(plan)
	local needs = {}
	for _, e in ipairs(P.Expand(PL.Roots(plan))) do
		if e.need and (e.short or 0) > 0 and not e.crafts then needs[#needs + 1] = e end
	end
	return needs
end

function PL.BuildRoute(plan)
	PL.ClearCache()
	local start = PL.PlayerWorld()
	local stops, unsourced, uncovered = {}, {}, {}
	local vendorStops = {}

	for _, e in ipairs(PL.Needs(plan)) do
		local vendor = not (plan.pins and plan.pins[e.itemID]) and NearestVendor(e.itemID, start)
		if vendor then
			local stop = vendorStops[vendor.npcID]
			if not stop then
				stop = { kind = "buy", area = vendor.area, uiMap = vendor.uiMap, x = vendor.x, y = vendor.y,
					label = vendor.name, npcID = vendor.npcID, items = {} }
				vendorStops[vendor.npcID] = stop
				stops[#stops + 1] = stop
			end
			stop.items[#stop.items + 1] = e.itemID
		else
			uncovered[e.itemID] = true
		end
	end

	-- candidate zones per item: [area] = { zone, items = { [itemID] = share of that item's best score } }
	local candidates = {}
	for itemID in pairs(uncovered) do
		local zones = PL.Rank(itemID).zones
		local pinned = plan.pins and plan.pins[itemID]
		local best = zones[1] and zones[1].score or 0
		local any = false
		for i, z in ipairs(zones) do
			local ok
			if pinned then
				ok = z.area == pinned
			else
				ok = i <= MAX_CANDIDATES and best > 0 and z.score >= best * GOOD_ZONE
			end
			if ok then
				local c = candidates[z.area] or { items = {}, zones = {} }
				candidates[z.area] = c
				c.items[itemID] = best > 0 and z.score / best or 1
				c.zones[itemID] = z
				any = true
			end
		end
		if not any then
			uncovered[itemID] = nil
			unsourced[#unsourced + 1] = itemID
		end
	end

	-- greedy set cover: the zone covering most remaining items, then the best scores
	while next(uncovered) do
		local bestArea, bestCount, bestShare = nil, 0, 0
		for area, c in pairs(candidates) do
			local count, share = 0, 0
			for itemID, s in pairs(c.items) do
				if uncovered[itemID] then count, share = count + 1, share + s end
			end
			if count > bestCount or (count == bestCount and share > bestShare) then
				bestArea, bestCount, bestShare = area, count, share
			end
		end
		if not bestArea then break end
		local c = candidates[bestArea]
		local stop = { kind = "farm", area = bestArea, uiMap = S.UiMap(bestArea), items = {} }
		local topShare = -1
		for itemID, s in pairs(c.items) do
			if uncovered[itemID] then
				uncovered[itemID] = nil
				stop.items[#stop.items + 1] = itemID
				local z = c.zones[itemID]
				if s > topShare and z.campX then
					topShare = s
					stop.x, stop.y = z.campX, z.campY
					stop.label = z.mobs[1] and z.mobs[1].name
				end
			end
		end
		stops[#stops + 1] = stop
		candidates[bestArea] = nil
	end
	for itemID in pairs(uncovered) do unsourced[#unsourced + 1] = itemID end

	plan.route = PL.OrderStops(stops, start)
	plan.unsourced = unsourced
	plan.routeAt = time()
	PL.Changed()
	return plan.route
end

---------------------------------------------------------------------------
-- Plan state, shared by the map panel, the map overlay and the tracker (Tracker.lua)
---------------------------------------------------------------------------
local rankCache = {}

function PL.Rank(itemID)
	local r = rankCache[itemID]
	if not r then
		r = P.Rank(itemID)
		rankCache[itemID] = r
	end
	return r
end

function PL.ClearCache()
	wipe(rankCache)
end

-- The zone of an item's ranking that a farm stop is in
local function StopZone(itemID, area)
	for _, z in ipairs(PL.Rank(itemID).zones) do
		if z.area == area then return z end
	end
end

-- {
--   plan, entries, byItem,
--   ready, total            reagents (plan.items) already covered by bags/conversions
--   steps = { { index, stop, done, items = { { itemID, have, need, short } }, mobs, perClear, distance } },
--   current                 index of the first step not done, or nil
-- }
function PL.State(plan)
	local entries = P.Expand(PL.Roots(plan))
	local byItem = {}
	for _, e in ipairs(entries) do byItem[e.itemID] = e end

	local ready, total = 0, 0
	for _, root in ipairs(plan.items) do
		local e = byItem[root.itemID]
		total = total + 1
		if e and e.need and (e.short or 0) == 0 then ready = ready + 1 end
	end

	local here = PL.PlayerWorld()
	local steps, current = {}, nil
	for i, stop in ipairs(plan.route or {}) do
		local step = { index = i, stop = stop, items = {}, mobs = {}, perClear = 0 }
		local done = true
		for _, itemID in ipairs(stop.items) do
			local e = byItem[itemID]
			local short = e and e.short or 0
			step.items[#step.items + 1] = { itemID = itemID, have = e and e.have or 0, need = e and e.need, short = short }
			if short > 0 then done = false end
			if stop.kind == "farm" then
				local z = StopZone(itemID, stop.area)
				if z then
					step.perClear = step.perClear + z.perClear
					for m = 1, math.min(2, #z.mobs) do
						local mob = z.mobs[m]
						step.mobs[#step.mobs + 1] = { name = mob.name, level = mob.level, spawns = mob.spawns, points = mob.points, itemID = itemID }
					end
				end
			end
		end
		step.done = done
		local w = PL.World(PL.StopMap(stop), stop.x, stop.y)
		step.distance = (here and w) and Distance(here, w) or nil
		step.otherContinent = here and w and here.c ~= w.c
		if not done and not current then current = i end
		steps[i] = step
	end
	return { plan = plan, entries = entries, byItem = byItem, ready = ready, total = total, steps = steps, current = current }
end

-- Rebuilds the route of any tracked plan that needs something its route doesn't cover
-- (it was built with older data, or the recipe breakdown changed since)
function PL.CheckRoutes()
	for _, plan in ipairs(PL.Tracked()) do
		local covered = {}
		for _, stop in ipairs(plan.route or {}) do
			for _, itemID in ipairs(stop.items) do covered[itemID] = true end
		end
		for _, itemID in ipairs(plan.unsourced or {}) do covered[itemID] = true end
		for _, e in ipairs(PL.Needs(plan)) do
			if not covered[e.itemID] then
				ns.Log("route of " .. plan.title .. " missed item " .. e.itemID .. "; rebuilt")
				PL.BuildRoute(plan)
				break
			end
		end
	end
end

-- The plan's icon: the crafted item's, else what was saved if it's a real texture, else its first reagent's
function PL.Icon(plan)
	if plan.outputItemID then
		local icon = C_Item.GetItemIconByID(plan.outputItemID)
		if icon then return icon end
	end
	-- a saved number may be the recipe schematic's icon, which doesn't draw on this client
	if type(plan.icon) == "string" then return plan.icon end
	local first = plan.items and plan.items[1]
	return first and C_Item.GetItemIconByID(first.itemID) or "Interface\\Icons\\INV_Misc_Map_01"
end

-- Everything that shows a plan redraws
function PL.Changed()
	if ns.MapPanel then ns.MapPanel.Refresh() end
	if ns.MapOverlay then ns.MapOverlay.Refresh() end
	if ns.Markers then ns.Markers.Rebuild() end
	if ns.Tracker then ns.Tracker.RefreshSoon() end
end

---------------------------------------------------------------------------
-- Going to a stop
---------------------------------------------------------------------------
-- (The map isn't opened on the waypoint from here: doing that from addon code taints it.)
function PL.GoTo(stop)
	ns.SetWaypoint(stop.area, stop.x, stop.y, stop.label)
end
