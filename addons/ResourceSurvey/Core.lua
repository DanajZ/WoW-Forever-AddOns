local ADDON_NAME, ns = ...

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
-- Account-wide, so every character's loot adds to the same rates.
local DEFAULTS = {
	version = 1,
	loot = {},              -- [sourceKey "k123" | "o456"] = { n = loot windows, items = { [itemID] = windows with it } }
	includeElites = false,  -- rank elite / rare / boss sources in the zone list
	levelsAbove = 2,        -- skip mobs more than this many levels above you
	expandCrafts = true,    -- list a crafted reagent's own reagents (Bolt of Silk Cloth -> Silk Cloth)
	plans = {},             -- saved plans, see Plans.lua
	vendors = {},           -- [npcID] = { at = time, items = { [itemID] = true } }: wares seen at each vendor (Recorder.lua)
	nextPlanID = 0,
	-- Everything below is opt-in: a fresh install changes nothing until the player ticks it.
	professionButton = false, -- the Farm Reagents button in the profession window
	showRouteOnMap = false, -- draw the selected plan's route on the world map
	mapTab = false,         -- the Resource Survey tab in the map's side panel
	showFarmAreas = false,  -- the route's farm areas on the world map
	minimapSpawns = false,  -- the route's farm spawns as dots on the minimap
	minimapStep = false,    -- the route's next step on the minimap (on its edge when farther away)
	markPlates = false,     -- nameplate marker on mobs that drop what tracked plans need
	planTooltips = false,   -- plan drops in mob tooltips
	showTracker = false,    -- the on-screen tracker: tracked plans' next steps and item counts
	trackerSteps = 3,       -- steps per plan the tracker lists
	trackerCollapsed = false,
	trackerLocked = false,  -- the tracker can't be dragged
	trackerAttach = true,   -- the tracker sits below Blizzard's quest tracker (and Quest Cartography's) and follows it
	-- trackerPoint = { point, x, y }: where the tracker was dragged to
	-- dropTooltips, targetMenu, minimapButton, minimapAngle: moved to WorldGazetteer (WorldGazetteer.lua)
	-- mapPlanID: the plan shown in the map's Resource Survey tab (nil: first tracked)
}

local function MergeDefaults(saved, defaults)
	for k, v in pairs(defaults) do
		if saved[k] == nil then
			saved[k] = type(v) == "table" and CopyTable(v) or v
		elseif type(v) == "table" and type(saved[k]) ~= "table" then
			saved[k] = CopyTable(v)
		end
	end
end

---------------------------------------------------------------------------
-- Output, debug log and error capture
---------------------------------------------------------------------------
ns.MAX_COUNT = 999  -- the amount box takes 3 digits

local PREFIX = NORMAL_FONT_COLOR:WrapTextInColorCode("Resource Survey:") .. " "
local LOG_SIZE = 30
ns.log = {}

function ns.Print(msg)
	DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(msg))
end

function ns.Log(msg)
	tinsert(ns.log, date("%H:%M:%S ") .. tostring(msg))
	if #ns.log > LOG_SIZE then tremove(ns.log, 1) end
end

-- Runs fn in xpcall; an error is kept for /survey debug instead of spamming the user.
function ns.SafeCall(label, fn, ...)
	local ok, a, b, c = xpcall(fn, function(err)
		ns.lastError = label .. ": " .. tostring(err)
		ns.Log("ERROR " .. ns.lastError)
		return err
	end, ...)
	if ok then return a, b, c end
end

---------------------------------------------------------------------------
-- Item lookup: link, id or exact name
---------------------------------------------------------------------------
function ns.ResolveItem(text)
	text = strtrim(text or "")
	if text == "" then return nil end
	local id = tonumber(text:match("item:(%d+)") or text:match("^(%d+)$"))
	if id then return id end
	if C_Item and C_Item.GetItemInfoInstant then
		id = C_Item.GetItemInfoInstant(text)
		if id then return id end
	end
	local q = ns.Sources.Q()
	if q and q.Item and q.Item.IdsByName then
		local ok, ids = pcall(q.Item.IdsByName, text)
		if ok and ids and ids[1] then return ids[1] end
	end
end

---------------------------------------------------------------------------
-- Slash command
---------------------------------------------------------------------------
local HELP = {
	"/survey  - open or close the planner",
	"/survey <item>  - plan an item (shift-click a link, or type its id or exact name). A recipe plans its reagents.",
	"/survey 20 <item>  or  /survey <item> x20  - plan an amount: 20 of the item, or 20 crafts of a recipe",
	"/survey recipe  - plan the recipe selected in your profession window",
	"/survey db [name]  - the mob & drop database, World Gazetteer (optionally searching for a name)",
	"/survey options  - the options panel",
	"/survey map  - open your plan on the world map (Resource Survey tab)",
	"/survey plans  - list saved plans;  /survey plan <number>  - open one in the planner",
	"/survey route  - recalculate the routes of tracked plans from where you stand",
	"/survey tracker  - show or hide the tracker (tracked plans' next steps and item counts)",
	"/survey debug  - data sources, recorded loot and the last error",
	"/survey forget yes  - delete the loot you have recorded",
}

local function Debug()
	local d = ns.DropData
	local q = ns.Sources.Q()
	ns.Print("debug")
	print("  data:", d and ("Classic " .. ns.Sources.CountKeys(d.classic) .. " items, Forever " .. ns.Sources.CountKeys(d.forever)
		.. " items, Everloot as of " .. (d.meta.everlootAsOf or "?") .. ", built " .. (d.meta.generated or "?")) or "MISSING (Data\\Drops.lua)")
	print("  QuestieDB:", q and ("found, contract " .. tostring(q.contractVersion)) or "not loaded (no spawns: zones can't be ranked)")
	print("  Auctionator:", (rawget(_G, "Auctionator") and rawget(_G, "Auctionator").API) and "found" or "not loaded")
	local sources, windows = 0, 0
	for _, s in pairs(ns.db.loot) do sources, windows = sources + 1, windows + (s.n or 0) end
	print("  recorded:", windows .. " loot windows from " .. sources .. " sources", ns.Recorder.Status())
	print("  vendors seen:", ns.Sources.CountKeys(ns.db.vendors) .. " (their wares correct QuestieDB's Classic vendor lists)")
	print("  settings:", "elites " .. tostring(ns.db.includeElites) .. ", levels above " .. ns.db.levelsAbove)
	print("  plan:", ns.UI.Describe())
	print("  saved plans:", #ns.Plans.List() .. ", tracked " .. #ns.Plans.Tracked())
	print("  markers:", ns.Markers.Status())
	print("  tracker:", ns.Tracker.Status())
	print("  Farm Reagents button:", (ns.db.professionButton and "on" or "off") .. ", " .. (ns.professionButtonSpot or "not placed yet"))
	print("  database:", ns.DB.Ready() and "WorldGazetteer ready" or "WorldGazetteer data MISSING (WorldGazetteer_Data)")
	for _, plan in ipairs(ns.Plans.Tracked()) do
		print("   ", plan.id, plan.title, #(plan.route or {}) .. " stops, " .. #(plan.unsourced or {}) .. " without source")
	end
	print("  last error:", ns.lastError or "none")
	for i = math.max(1, #ns.log - 9), #ns.log do print("   ", ns.log[i]) end
end


SLASH_RESOURCESURVEY1 = "/survey"
SlashCmdList.RESOURCESURVEY = function(msg)
	local cmd = strtrim(msg or ""):lower()
	if cmd == "" then
		ns.UI.Toggle()
	elseif cmd == "help" then
		for _, line in ipairs(HELP) do ns.Print(line) end
	elseif cmd == "debug" then
		Debug()
	elseif cmd == "debug map" then
		ns.Print("debug map")
		for _, line in ipairs(ns.MapOverlay.DebugReport()) do print("  " .. line) end
	elseif cmd == "forget" then
		-- (no StaticPopup: showing Blizzard's popups from addon code taints them)
		ns.Print("this deletes all loot Resource Survey has recorded on this account. To go ahead: /survey forget yes")
	elseif cmd == "forget yes" then
		wipe(ns.db.loot)
		ns.Print("recorded loot deleted.")
		ns.UI.Refresh()
	elseif cmd == "recipe" then
		ns.SafeCall("recipe", ns.PlanSelectedRecipe)
	elseif cmd == "options" or cmd == "config" then
		ns.Options.Open()
	elseif cmd == "db" or cmd == "database" then
		WorldGazetteer.Toggle()
	elseif cmd:match("^db ") or cmd:match("^database ") then
		WorldGazetteer.Search(strtrim(msg):match("^%S+%s+(.+)$"))
	elseif cmd == "map" then
		ns.SafeCall("open map", ns.MapPanel.Open)
	elseif cmd == "plans" then
		local list = ns.Plans.List()
		if #list == 0 then ns.Print("no saved plans. Open one with /survey <item> and press Save & Track.") end
		for i, plan in ipairs(list) do
			local amount = (plan.count or 0) > 0 and (" x" .. plan.count) or ""
			ns.Print(("%d. %s%s%s, %d stops"):format(i, plan.title, amount, plan.tracked and " (tracked)" or "", #(plan.route or {})))
		end
	elseif cmd:match("^plan %d+$") then
		local plan = ns.Plans.List()[tonumber(cmd:match("%d+"))]
		if plan then ns.UI.ShowSaved(plan) else ns.Print("no such plan. /survey plans") end
	elseif cmd == "tracker" then
		ns.db.showTracker = not ns.db.showTracker
		ns.Tracker.Refresh()
		ns.Print("tracker " .. (ns.db.showTracker and "shown." or "hidden.")
			.. ((ns.db.showTracker and #ns.Plans.Tracked() == 0) and " It appears once you track a plan (Save Plan in the planner)." or ""))
	elseif cmd == "route" then
		for _, plan in ipairs(ns.Plans.Tracked()) do ns.SafeCall("route", ns.Plans.BuildRoute, plan) end
		ns.Print("routes recalculated for " .. #ns.Plans.Tracked() .. " tracked plans.")
	else
		-- an amount: "20 <item>" or "<item> x20" (a lone number is an item id)
		local text, count = strtrim(msg), nil
		local n, rest = text:match("^(%d+)%s+(.+)$")
		if not n then rest, n = text:match("^(.-)%s*[xX]%s*(%d+)$") end
		if n and rest and rest ~= "" then text, count = rest, math.min(tonumber(n), ns.MAX_COUNT) end
		local itemID = ns.ResolveItem(text)
		if itemID then
			ns.SafeCall("plan", ns.PlanItemOrRecipe, itemID, count)
		else
			ns.Print("unknown item '" .. text .. "'. Shift-click its link, or use the item id. /survey help")
		end
	end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then
			ResourceSurveyDB = type(ResourceSurveyDB) == "table" and ResourceSurveyDB or {}
			MergeDefaults(ResourceSurveyDB, DEFAULTS)
			ns.db = ResourceSurveyDB
			ns.SafeCall("move settings", ns.MigrateToWorldGazetteer)
		elseif arg1 == "Blizzard_Professions" then
			ns.SafeCall("professions", ns.HookProfessions)
		elseif arg1 == "Blizzard_WorldMap" and ns.db then
			ns.SafeCall("map panel", ns.MapPanel.Init)
			ns.SafeCall("map overlay", ns.MapOverlay.Init)
		end
	elseif event == "PLAYER_LOGIN" then
		ns.SafeCall("recorder", ns.Recorder.Start)
		ns.SafeCall("map panel", ns.MapPanel.Init)
		ns.SafeCall("map overlay", ns.MapOverlay.Init)
		ns.SafeCall("options", ns.Options.Init)
		ns.SafeCall("worldgazetteer", ns.RegisterWithWorldGazetteer)
		ns.SafeCall("markers", ns.Markers.Init)
		ns.SafeCall("tracker", ns.Tracker.Init)
		-- after the item and map data settle, fix routes built with older data
		C_Timer.After(5, function() ns.SafeCall("check routes", ns.Plans.CheckRoutes) end)
		if C_AddOns.IsAddOnLoaded("Blizzard_Professions") then
			ns.SafeCall("professions", ns.HookProfessions)
		end
		if not ns.DropData then
			ns.Print("Data\\Drops.lua is missing; run tools/dropdata. Only your own loot will be used.")
		end
	end
end)
