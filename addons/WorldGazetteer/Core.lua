local ADDON_NAME, ns = ...

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
-- Account-wide. The window and entry-point settings are used by the UI (later versions);
-- they are declared now so existing users get them as defaults.
local DEFAULTS = {
	version = 1,
	minimapButton = false,  -- the round minimap button (opt-in, like every entry point below)
	minimapAngle = 200,     -- its position around the minimap, degrees
	unitMenu = false,       -- "Show in WorldGazetteer" in target / focus portrait menus
	dropTooltip = false,    -- a creature's best drops in its tooltip
	deTooltip = false,      -- what an item disenchants into, in its tooltip
	altClickItem = false,   -- alt-click an item (bags, chat links, loot, ...) opens its page
	questStatus = false,    -- a check on quests this character has completed
	window = {},            -- point, x, y
	lastKind = "item",      -- tab the window opens on
	sorts = {},             -- [kind] = { field, desc }
	filters = {},           -- [kind] = saved filter set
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
local PREFIX = NORMAL_FONT_COLOR:WrapTextInColorCode("World Gazetteer:") .. " "
local LOG_SIZE = 30
ns.log = {}

function ns.Print(msg)
	DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(msg))
end

function ns.Log(msg)
	tinsert(ns.log, date("%H:%M:%S ") .. tostring(msg))
	if #ns.log > LOG_SIZE then tremove(ns.log, 1) end
end

-- Keeps an error for /gaz debug instead of spamming the user
function ns.Error(label, err)
	ns.lastError = label .. ": " .. tostring(err)
	ns.Log("ERROR " .. ns.lastError)
end

-- Runs fn in xpcall; an error is kept for /gaz debug
function ns.SafeCall(label, fn, ...)
	local ok, a, b, c = xpcall(fn, function(err)
		ns.Error(label, err)
		return err
	end, ...)
	if ok then return a, b, c end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
		WorldGazetteerDB = type(WorldGazetteerDB) == "table" and WorldGazetteerDB or {}
		MergeDefaults(WorldGazetteerDB, DEFAULTS)
		ns.db = WorldGazetteerDB
	elseif event == "PLAYER_LOGIN" then
		if not ns.Store.Available() then
			ns.Print("WorldGazetteer_Data is missing or unreadable; run tools/dropdata build and deploy it. /gaz debug")
		elseif ns.Store.Meta("Schema") ~= "2" then
			ns.Print("WorldGazetteer_Data has data schema " .. tostring(ns.Store.Meta("Schema")) .. ", this version reads 2. Deploy both addons together.")
		end
		if ns.OnLogin then ns.SafeCall("login", ns.OnLogin) end
	end
end)
