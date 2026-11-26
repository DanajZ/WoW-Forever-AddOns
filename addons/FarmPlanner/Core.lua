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
	nextPlanID = 0,
	useTracker = true,      -- show tracked plans in the objective tracker
	showRouteOnMap = true,  -- draw the selected plan's route on the world map
	mapTab = true,          -- the Farm Plan tab in the map's side panel
	showFarmAreas = true,   -- the route's farm areas on the world map
	minimapSpawns = true,   -- the route's farm spawns as dots on the minimap
	minimapStep = true,     -- the route's next step on the minimap (on its edge when farther away)
	markPlates = true,      -- nameplate marker on mobs that drop what tracked plans need
	planTooltips = true,    -- plan drops in mob tooltips
	-- dropTooltips, targetMenu, minimapButton, minimapAngle: moved to ForeverDB (ForeverDB.lua)
	-- mapPlanID: the plan shown in the map's Farm Plan tab (nil: first tracked)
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

local PREFIX = NORMAL_FONT_COLOR:WrapTextInColorCode("FarmPlanner:") .. " "
local LOG_SIZE = 30
ns.log = {}

function ns.Print(msg)
	DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(msg))
end

function ns.Log(msg)
	tinsert(ns.log, date("%H:%M:%S ") .. tostring(msg))
	if #ns.log > LOG_SIZE then tremove(ns.log, 1) end
end

-- Runs fn in xpcall; an error is kept for /farm debug instead of spamming the user.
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
	"/farm  - open or close the planner",
	"/farm <item>  - plan an item (shift-click a link, or type its id or exact name). A recipe plans its reagents.",
	"/farm 20 <item>  or  /farm <item> x20  - plan an amount: 20 of the item, or 20 crafts of a recipe",
	"/farm recipe  - plan the recipe selected in your profession window",
	"/farm db [name]  - the mob & drop database, ForeverDB (optionally searching for a name)",
	"/farm options  - the options panel",
	"/farm map  - open your plan on the world map (Farm Plan tab)",
	"/farm plans  - list saved plans;  /farm plan <number>  - open one in the planner",
	"/farm route  - recalculate the routes of tracked plans from where you stand",
	"/farm tracker on|off  - show tracked plans in the objective tracker",
	"/farm debug  - data sources, recorded loot and the last error",
	"/farm forget  - delete the loot you have recorded",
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
	print("  settings:", "elites " .. tostring(ns.db.includeElites) .. ", levels above " .. ns.db.levelsAbove)
	print("  plan:", ns.UI.Describe())
	print("  saved plans:", #ns.Plans.List() .. ", tracker " .. ns.Tracker.Status())
	print("  markers:", ns.Markers.Status())
	print("  database:", ns.DB.Ready() and "ForeverDB ready" or "ForeverDB data MISSING (ForeverDB_Data)")
	for _, plan in ipairs(ns.Plans.Tracked()) do
		print("   ", plan.id, plan.title, #(plan.route or {}) .. " stops, " .. #(plan.unsourced or {}) .. " without source")
	end
	print("  last error:", ns.lastError or "none")
	for i = math.max(1, #ns.log - 9), #ns.log do print("   ", ns.log[i]) end
end

StaticPopupDialogs.FARMPLANNER_FORGET = {
	text = "Delete all loot FarmPlanner has recorded on this account?",
	button1 = YES,
	button2 = NO,
	OnAccept = function()
		wipe(ns.db.loot)
		ns.Print("recorded loot deleted.")
		ns.UI.Refresh()
	end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
}

SLASH_FARMPLANNER1 = "/farm"
SLASH_FARMPLANNER2 = "/farmplanner"
SlashCmdList.FARMPLANNER = function(msg)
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
		StaticPopup_Show("FARMPLANNER_FORGET")
	elseif cmd == "recipe" then
		ns.SafeCall("recipe", ns.PlanSelectedRecipe)
	elseif cmd == "options" or cmd == "config" then
		ns.Options.Open()
	elseif cmd == "db" or cmd == "database" then
		ForeverDB.Toggle()
	elseif cmd:match("^db ") or cmd:match("^database ") then
		ForeverDB.Search(strtrim(msg):match("^%S+%s+(.+)$"))
	elseif cmd == "map" then
		ns.SafeCall("open map", ns.MapPanel.Open)
	elseif cmd == "plans" then
		local list = ns.Plans.List()
		if #list == 0 then ns.Print("no saved plans. Open one with /farm <item> and press Save & Track.") end
		for i, plan in ipairs(list) do
			local amount = (plan.count or 0) > 0 and (" x" .. plan.count) or ""
			ns.Print(("%d. %s%s%s, %d stops"):format(i, plan.title, amount, plan.tracked and " (tracked)" or "", #(plan.route or {})))
		end
	elseif cmd:match("^plan %d+$") then
		local plan = ns.Plans.List()[tonumber(cmd:match("%d+"))]
		if plan then ns.UI.ShowSaved(plan) else ns.Print("no such plan. /farm plans") end
	elseif cmd == "route" then
		for _, plan in ipairs(ns.Plans.Tracked()) do ns.SafeCall("route", ns.Plans.BuildRoute, plan) end
		ns.Print("routes recalculated for " .. #ns.Plans.Tracked() .. " tracked plans.")
	elseif cmd == "tracker on" or cmd == "tracker off" then
		ns.db.useTracker = cmd == "tracker on"
		ns.Print("objective tracker section " .. (ns.db.useTracker and "on" or "off; /reload to remove it"))
		if ns.db.useTracker then ns.SafeCall("tracker", ns.Tracker.Init) end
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
			ns.Print("unknown item '" .. text .. "'. Shift-click its link, or use the item id. /farm help")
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
			FarmPlannerDB = type(FarmPlannerDB) == "table" and FarmPlannerDB or {}
			MergeDefaults(FarmPlannerDB, DEFAULTS)
			ns.db = FarmPlannerDB
			ns.SafeCall("move settings", ns.MigrateToForeverDB)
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
		ns.SafeCall("foreverdb", ns.RegisterWithForeverDB)
		ns.SafeCall("markers", ns.Markers.Init)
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
