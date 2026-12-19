local ADDON_NAME, ns = ...

-- QuestCartography: a route through a list of quests (any quest WorldGazetteer knows, in your log or not):
-- where to pick each one up, where its objectives are, where to turn it in, in the order that
-- takes the least time, using your flight paths, boats and zeppelins.
--   Quests.lua   quest data and limitations (class, race, level, ...), from WorldGazetteer
--   Places.lua   where things are: NPC/object spawns, the best camp for kills and drops
--   Travel.lua   travel time between two places (walking, flights, boats, zeppelins, tram)
--   Route.lua    the order: nearest feasible neighbour, then 2-opt and Or-opt under precedence rules
--   Plan.lua     the character's quest list, the route built from it, its live state
--   Tracker.lua, MapOverlay.lua, Window.lua, WorldGazetteer.lua, Options.lua: what you see

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
-- Account-wide settings. Everything is off until the player enables QuestCartography.
local DEFAULTS = {
	version = 1,
	enabled = false,        -- master switch: nothing shows or runs until /qcart enable (or the options panel)
	useFlights = true,      -- route through flight paths you know
	useTransports = true,   -- route through boats, zeppelins and the tram
	learnedSpeeds = false,  -- plan with this character's own average speeds on foot, mounted and on flights (Recorder.lua)
	recordPaths = false,    -- learn the roads you walk (Recorder.lua), to check and extend Data\Roads.lua
	useLearnedRoads = false, -- plan along the roads you walked at least twice (Recorder.lua data, used in Travel.lua)
	allFlightPaths = false, -- plan as if every flight path of your faction were known
	autoPrereqs = true,     -- adding a quest also adds the quests it needs first
	skipDungeons = false,   -- leave dungeon and raid quests out of the route
	bankItems = false,      -- objective items in your bank: a stop at a banker instead of gathering them
	auctionHouse = "any",   -- where to buy items: "any" (least travel), "faction" (your faction's), "goblin" (neutral)
	dungeonsLast = false,   -- dungeon runs (and what waits on them) at the end of the route
	travelSpeed = 0,        -- ground speed in yards/second; 0: by level (on foot, or a mount from 40)
	showTracker = true,     -- the on-screen route tracker
	trackerSteps = 5,       -- steps the tracker lists
	trackerCollapsed = false,
	trackerLocked = false,   -- the tracker can't be dragged
	trackerAttach = false,   -- the tracker sits right below Blizzard's quest tracker and follows it
	showMapRoute = true,    -- the route line and numbered steps on the world map
	mapSteps = 0,           -- steps the world map shows from the current one; 0: all of them
	showMapAreas = true,    -- the current step's area on the world map
	minimapStep = true,     -- the next step on the minimap
	minimapDots = true,     -- the current step's spawns on the minimap
	minimapRoute = false,   -- the line to the current step on the minimap
	dbButtons = true,       -- Add to Quest Route buttons on WorldGazetteer pages
	questMenus = false,     -- Add to / Remove from Quest Route in the quest log's and quest tracker's right-click menus
	-- trackerPoint = { point, x, y }: where the tracker was dragged to
}

-- Per character: the quest list and its route (quest progress is per character)
local CHAR_DEFAULTS = {
	version = 1,
	quests = {},    -- { { id, auto = added as a prerequisite, forQuest = the quest that needed it } }, in the order added
	skipped = {},   -- [taskKey] = true: steps marked done by hand
	buying = {},    -- [itemID] = true: bought at the auction house, so its objectives stay out of the route
	bank = {},      -- [itemID] = count: objective items in your bank, as seen the last time it was open
	taxi = {},      -- [uiMap] = { [nodeID] = true }: the flight points you know, read at flight masters (Travel.lua)
	flightMasterOpened = false, -- a flight master's map was opened at least once: until then no flight data
	-- route = { at, tasks = { task... }, unrouted = { task... }, cost, stats }: see Plan.lua
	-- debug = { at, lines }: /qcart debug and the whole log, saved at logout and /reload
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
local PREFIX = NORMAL_FONT_COLOR:WrapTextInColorCode("Quest Cartography:") .. " "
local LOG_SIZE = 40
ns.log = {}

function ns.Print(msg)
	DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(msg))
end

function ns.Log(msg)
	tinsert(ns.log, date("%H:%M:%S ") .. tostring(msg))
	if #ns.log > LOG_SIZE then tremove(ns.log, 1) end
end

-- Runs fn in xpcall; an error is kept for /qcart debug instead of spamming the user.
function ns.SafeCall(label, fn, ...)
	local ok, a, b, c = xpcall(fn, function(err)
		ns.lastError = label .. ": " .. tostring(err)
		-- where it came from: the error alone names only the innermost line (often in another addon)
		ns.lastStack = debugstack and debugstack(2, 8, 0) or nil
		ns.Log("ERROR " .. ns.lastError)
		return err
	end, ...)
	if ok then return a, b, c end
end

function ns.Enabled()
	return ns.db ~= nil and ns.db.enabled == true
end

-- Everything that shows the plan redraws
function ns.Changed()
	if ns.Tracker then ns.SafeCall("tracker", ns.Tracker.Refresh) end
	if ns.MapOverlay then ns.SafeCall("map", ns.MapOverlay.Refresh) end
	if ns.Window then ns.SafeCall("window", ns.Window.Refresh) end
end

function ns.SetEnabled(on)
	ns.db.enabled = on and true or false
	if on then
		ns.Print("enabled. Add quests with /qcart add <quest>, /qcart import (your quest log), or the Add to Quest Route button on World Gazetteer quest pages. /qcart help")
		if ns.Plan.HasQuests() then ns.SafeCall("route", ns.Plan.Build) end
	else
		ns.Print("disabled. Your quest list is kept; /qcart enable turns it back on.")
	end
	ns.Changed()
end

---------------------------------------------------------------------------
-- Quest lookup: a link, an id or a name
---------------------------------------------------------------------------
-- Returns a quest id, or nil plus a list of { id, name } when the name matches several quests
function ns.ResolveQuest(text)
	text = strtrim(text or "")
	if text == "" then return nil end
	local id = tonumber(text:match("quest:(%d+)") or text:match("^(%d+)$"))
	if id then return id end
	local api = rawget(_G, "WorldGazetteer")
	if not (api and api.IsReady()) then return nil end
	local ok, ids = pcall(api.Query, text, "quest")
	if not (ok and type(ids) == "table") then return nil end
	local lower, matches = text:lower(), {}
	for _, qid in ipairs(ids) do
		local name = api.Name("quest", qid)
		if name and name:lower() == lower then matches[#matches + 1] = qid end
	end
	if #matches == 0 then matches = ids end
	if #matches == 1 then return matches[1] end
	local list = {}
	for i = 1, math.min(#matches, 10) do list[i] = { id = matches[i], name = api.Name("quest", matches[i]) } end
	return nil, list
end

---------------------------------------------------------------------------
-- Slash command
---------------------------------------------------------------------------
local HELP = {
	"/qcart  - open or close the quest route window",
	"/qcart enable | disable  - turn Quest Cartography on or off (it starts off)",
	"/qcart add <quest>  - add a quest: shift-click its link, or type its id or name. Quests it needs first are added too.",
	"/qcart remove <quest>  - remove a quest (and the prerequisites added for it)",
	"/qcart import  - add every quest in your quest log",
	"/qcart list  - the quests in your route, with what limits them",
	"/qcart route  - recalculate the route from where you stand",
	"/qcart next  - set a waypoint to the next step",
	"/qcart clear  - remove every quest",
	"/qcart tracker  - show or hide the tracker",
	"/qcart options  - the options panel",
	"/qcart debug  - data, flight points, the last route calculation and the last error",
	"/qcart debug travel  - every flight point, dock and link the route can use",
	"/qcart paths [air]  - what was learned from how you move: your average speeds, and the most used roads (or flight routes) in this zone",
	"/qcart paths on | off  - record the roads you walk; /qcart paths reset clears them; /qcart paths speeds reset forgets your average speeds",
}

-- What /qcart debug shows, as lines; logLines: how many of the newest log entries (all: #ns.log)
local function DebugLines(logLines)
	local out = {}
	local api = rawget(_G, "WorldGazetteer")
	out[#out + 1] = "  enabled: " .. tostring(ns.db.enabled) .. "  WorldGazetteer: " ..
		(api and (api.IsReady() and "ready" or "data MISSING (WorldGazetteer_Data)") or "not loaded")
	out[#out + 1] = "  quests: " .. #ns.cdb.quests .. "  skipped steps: " .. ns.Plan.CountSkipped()
	local buying = {}
	for itemID in pairs(ns.cdb.buying) do buying[#buying + 1] = ns.Places.Name("item", itemID) .. " (" .. itemID .. ")" end
	out[#out + 1] = "  buying instead of gathering: " .. (#buying > 0 and table.concat(buying, ", ") or "none")
		.. "  (auction house: " .. tostring(ns.db.auctionHouse) .. ")"
	local banked = {}
	for itemID, n in pairs(ns.cdb.bank) do banked[#banked + 1] = ns.Places.Name("item", itemID) .. " x" .. n end
	out[#out + 1] = ("  bank items: %s, bank %s; seen in the bank: %s"):format(ns.db.bankItems and "on" or "off",
		ns.bankOpen and "open" or "closed", #banked > 0 and table.concat(banked, ", ") or "none")
	local ok, travel = pcall(ns.Travel.Describe)
	for _, line in ipairs(ok and travel or { "travel: " .. tostring(travel) }) do out[#out + 1] = "  " .. line end
	local ok2, plan = pcall(ns.Plan.Describe)
	for _, line in ipairs(ok2 and plan or { "plan: " .. tostring(plan) }) do out[#out + 1] = "  " .. line end
	out[#out + 1] = "  last error: " .. (ns.lastError or "none")
	if ns.lastStack then
		for line in string.gmatch(ns.lastStack, "[^\n]+") do out[#out + 1] = "      " .. line end
	end
	for i = math.max(1, #ns.log - logLines + 1), #ns.log do out[#out + 1] = "    " .. ns.log[i] end
	return out
end

local function Debug()
	ns.Print("debug")
	for _, line in ipairs(DebugLines(10)) do print(line) end
end

-- At logout and /reload: /qcart debug with the whole log, into this character's saved variables
-- (QuestCartographyCharDB.debug), so it can be read outside the game.
local function SaveDebug()
	if not (ns.db and ns.cdb) then return end
	ns.cdb.debug = { at = date("%Y-%m-%d %H:%M:%S"), lines = DebugLines(#ns.log) }
end

local function NeedsEnabled()
	if ns.Enabled() then return false end
	ns.Print("Quest Cartography is off. /qcart enable turns it on.")
	return true
end

local function ListQuests()
	local entries = ns.Plan.Entries()
	if #entries == 0 then
		ns.Print("no quests yet. /qcart add <quest> or /qcart import")
		return
	end
	for i, e in ipairs(entries) do
		local line = ("%d. %s  %s"):format(i, ns.Quests.Label(e.id), GRAY_FONT_COLOR:WrapTextInColorCode(e.statusText))
		if e.auto then line = line .. GRAY_FONT_COLOR:WrapTextInColorCode("  (needed for " .. ns.Quests.Name(e.forQuest) .. ")") end
		ns.Print(line)
		for _, limit in ipairs(e.limits) do
			print("     " .. (limit.blocking and RED_FONT_COLOR or ORANGE_FONT_COLOR or NORMAL_FONT_COLOR):WrapTextInColorCode(limit.text))
		end
	end
end

local function AddFromText(text)
	local id, choices = ns.ResolveQuest(text)
	if id then
		ns.SafeCall("add", ns.Plan.Add, id)
	elseif choices and #choices > 0 then
		ns.Print("several quests match; add one by id:")
		for _, c in ipairs(choices) do print(("    %d  %s"):format(c.id, ns.Quests.Label(c.id))) end
	else
		ns.Print("no quest '" .. text .. "' in World Gazetteer. Shift-click its link, or use the quest id.")
	end
end

SLASH_QUESTCARTOGRAPHY1 = "/qcart"
SlashCmdList.QUESTCARTOGRAPHY = function(msg)
	msg = strtrim(msg or "")
	local cmd, rest = msg:match("^(%S+)%s*(.-)$")
	cmd = (cmd or ""):lower()
	if cmd == "help" then
		for _, line in ipairs(HELP) do ns.Print(line) end
	elseif cmd == "enable" or cmd == "on" then
		ns.SetEnabled(true)
	elseif cmd == "disable" or cmd == "off" then
		ns.SetEnabled(false)
	elseif cmd == "debug" then
		if rest:lower() == "travel" then
			ns.Print("debug travel")
			for _, line in ipairs(ns.Travel.Describe(true)) do print("  " .. line) end
		else
			Debug()
		end
	elseif cmd == "paths" then
		local arg = rest:lower()
		if arg == "on" or arg == "off" then
			ns.db.recordPaths = arg == "on"
			ns.Recorder.Refresh()
			ns.Print("recording the roads you walk: " .. arg .. ".")
		elseif arg == "reset" then
			ns.Recorder.ResetPaths()
			ns.Print("learned roads cleared.")
		elseif arg == "speeds reset" then
			ns.Recorder.ResetSpeeds()
			ns.Travel.Reset()
			ns.Print("average speeds forgotten.")
		else
			ns.Print("paths")
			for _, line in ipairs(ns.Recorder.Describe(arg)) do print("  " .. line) end
		end
	elseif cmd == "options" or cmd == "config" then
		ns.Options.Open()
	elseif NeedsEnabled() then
		return
	elseif cmd == "" then
		ns.Window.Toggle()
	elseif cmd == "add" then
		AddFromText(rest)
	elseif cmd == "remove" or cmd == "del" then
		local id = ns.ResolveQuest(rest)
		if id and ns.Plan.Has(id) then ns.SafeCall("remove", ns.Plan.Remove, id) else ns.Print("that quest isn't in your route. /qcart list") end
	elseif cmd == "import" then
		ns.SafeCall("import", ns.Plan.ImportLog)
	elseif cmd == "list" then
		ListQuests()
	elseif cmd == "route" then
		ns.SafeCall("route", ns.Plan.Build, true)
	elseif cmd == "next" then
		ns.SafeCall("waypoint", ns.Plan.GoToCurrent)
	elseif cmd == "clear" then
		StaticPopup_Show("QUESTCARTOGRAPHY_CLEAR")
	elseif cmd == "tracker" then
		ns.db.showTracker = not ns.db.showTracker
		ns.Changed()
		ns.Print("tracker " .. (ns.db.showTracker and "shown." or "hidden."))
	else
		-- a bare link, id or name adds that quest
		AddFromText(msg)
	end
end

StaticPopupDialogs.QUESTCARTOGRAPHY_CLEAR = {
	text = "Remove every quest from your quest route?",
	button1 = YES,
	button2 = NO,
	OnAccept = function() ns.SafeCall("clear", ns.Plan.Clear) end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
}

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_LOGOUT")
events:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then
			QuestCartographyDB = type(QuestCartographyDB) == "table" and QuestCartographyDB or {}
			MergeDefaults(QuestCartographyDB, DEFAULTS)
			ns.db = QuestCartographyDB
			QuestCartographyCharDB = type(QuestCartographyCharDB) == "table" and QuestCartographyCharDB or {}
			MergeDefaults(QuestCartographyCharDB, CHAR_DEFAULTS)
			ns.cdb = QuestCartographyCharDB
		elseif arg1 == "Blizzard_WorldMap" and ns.db then
			ns.SafeCall("map overlay", ns.MapOverlay.Init)
		end
	elseif event == "PLAYER_LOGIN" then
		ns.SafeCall("options", ns.Options.Init)
		ns.SafeCall("worldgazetteer", ns.RegisterWithWorldGazetteer)
		ns.SafeCall("quest menus", ns.QuestMenus.Init)
		ns.SafeCall("tracker", ns.Tracker.Init)
		ns.SafeCall("map overlay", ns.MapOverlay.Init)
		ns.SafeCall("plan", ns.Plan.Init)
		ns.SafeCall("recorder", ns.Recorder.Init)
	elseif event == "PLAYER_LOGOUT" then
		pcall(SaveDebug)
	end
end)
