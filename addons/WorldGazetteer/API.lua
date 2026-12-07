local _, ns = ...

---------------------------------------------------------------------------
-- WorldGazetteer: the public API (the addon's only global table)
---------------------------------------------------------------------------
-- Other addons (ResourceSurvey) read data and hook into the database window through this table.
-- Kinds: "item", "npc" (or "creature"), "object", "quest", "spell", "zone", "faction".
--
--   WorldGazetteer.Get(kind, id)               the raw record (shared, read-only; fields listed in
--                                         tools/dropdata/worldgazetteer.py), or nil
--   WorldGazetteer.Name(kind, id)
--   WorldGazetteer.Query(text | spec, kind)    ids, total, problems. Text uses the search syntax
--                                         ("mobs lvl:20-30 zone:duskwood"); spec: see Query.lua
--   WorldGazetteer.ItemSources(itemID)         { { kind, id, chance, quest } } every drop source, best first
--   WorldGazetteer.NpcDrops(npcID)             { { kind, itemID, chance, quest } }
--   WorldGazetteer.ObjectDrops(objectID)       { { kind = "object", itemID, chance, quest } }
--   WorldGazetteer.ForeverRates(kind, id)      { [itemID] = { loots, drops, players } } observed on Forever (Everloot)
--   WorldGazetteer.ItemForeverSources(itemID)  { { kind, id, loots, drops, players } }
--   WorldGazetteer.Spawns(kind, id)            { { area, name, uiMap, points = { { x, y } }, count } }
--   WorldGazetteer.Zone(areaID)                name, uiMapID
--   WorldGazetteer.UnitNpcID(unit)
--   WorldGazetteer.Open(kind, id)              the database window on an entry's page
--   WorldGazetteer.Search(text [, kind] [, filters])   the window on a search; filters are query filters shown
--                                         until the tab is clicked: WorldGazetteer.Search("", "npc", { zone = { [1519] = true } })
--   WorldGazetteer.Toggle()
--   WorldGazetteer.MapMarks()                  what "Mark on Map" shows ("Hogger, 1 spawn in Elwynn Forest"), or nil
--   WorldGazetteer.ClearMapMarks()             removes those pins
--   WorldGazetteer.RegisterMenu(owner, { icon, entries = { { text, func }, ... } })     minimap / compartment menu section
--   WorldGazetteer.RegisterUnitMenu(owner, function(root, npcID, unit) end)             target / focus portrait menu entries
--   WorldGazetteer.RegisterPageExtension(owner, kind, function(page, id, record) end)   extra content on detail pages
local API = {}
WorldGazetteer = API
ns.API = API

API.apiVersion = 1

ns.extensions = { menus = {}, unitMenus = {}, pages = {} }

local function Kind(kind)
	local def = ns.Kinds.Get(kind)
	return def and def.key
end

function API.Kinds()
	local out = {}
	for i, key in ipairs(ns.Kinds.order) do out[i] = key end
	return out
end

function API.IsReady()
	return ns.Store.Available()
end

function API.Get(kind, id)
	return ns.Records.Get(kind, id)
end

function API.Name(kind, id)
	return ns.Records.Name(kind, id)
end

function API.Query(textOrSpec, kind)
	local spec, problems
	if type(textOrSpec) == "table" then
		spec, problems = textOrSpec, {}
	else
		spec, problems = ns.Query.Parse(textOrSpec, kind)
		spec.kind = spec.kind or kind
	end
	if not Kind(spec.kind) then return {}, 0, { "a kind is needed" } end
	local result, err = ns.Query.Run(spec)
	if not result then return {}, 0, { err } end
	return ns.Query.Ids(result), result.total, problems
end

API.ItemSources = function(itemID) return ns.Records.ItemSources(itemID) end
API.NpcDrops = function(npcID) return ns.Records.NpcDrops(npcID) end
API.ObjectDrops = function(objectID) return ns.Records.ObjectDrops(objectID) end
API.ForeverRates = function(kind, id) return ns.Rates.Source(kind, id) end
API.ItemForeverSources = function(itemID) return ns.Rates.Item(itemID) end
API.Zone = function(area) return ns.Records.Zone(area) end

function API.Spawns(kind, id)
	local r = ns.Records.Get(kind, id)
	return ns.Records.Spawns(r and r.sp)
end

-- The NPC id in a unit's GUID ("Creature-0-...-npcID-spawnUID"), or nil for players and pets.
-- The client hides ("secret") the GUID of some units (UnitGUID: SecretWhenUnitIdentityRestricted);
-- splitting or comparing a secret value is blocked, so those give nil too.
local canaccessvalue = rawget(_G, "canaccessvalue")

function API.UnitNpcID(unit)
	if not unit then return nil end
	local guid = UnitGUID(unit)
	if canaccessvalue and not canaccessvalue(guid) then return nil end
	if not guid then return nil end
	local unitType, _, _, _, _, id = strsplit("-", guid)
	if unitType == "Creature" or unitType == "Vehicle" then return tonumber(id) end
end

---------------------------------------------------------------------------
-- The window (UI\Frame.lua; without it these print to chat)
---------------------------------------------------------------------------
function API.Open(kind, id)
	if ns.UI and ns.UI.Open then return ns.UI.Open(Kind(kind), id) end
	ns.Commands.Describe(Kind(kind), id)
end

function API.Search(text, kind, filters)
	if type(kind) == "table" then kind, filters = kind.kind, kind end
	if filters and filters.kind then
		local copy = {}
		for k, v in pairs(filters) do
			if k ~= "kind" then copy[k] = v end
		end
		filters = copy
	end
	if ns.UI and ns.UI.Search then return ns.UI.Search(text, Kind(kind), filters) end
	ns.Commands.Find(text or "", Kind(kind))
end

function API.MapMarks()
	return ns.Map and ns.Map.Describe()
end

function API.ClearMapMarks()
	if ns.Map then ns.Map.Clear() end
end

function API.Toggle()
	if ns.UI and ns.UI.Toggle then return ns.UI.Toggle() end
	ns.Print("the database window isn't available; use /gaz find <text>.")
end

---------------------------------------------------------------------------
-- Extensions
---------------------------------------------------------------------------
local function Changed()
	if ns.OnExtensionsChanged then ns.SafeCall("extensions", ns.OnExtensionsChanged) end
end

function API.RegisterMenu(owner, def)
	assert(type(owner) == "string" and type(def) == "table", "WorldGazetteer.RegisterMenu(owner, { icon, entries })")
	ns.extensions.menus[owner] = def
	Changed()
end

function API.RegisterUnitMenu(owner, fn)
	assert(type(owner) == "string" and type(fn) == "function", "WorldGazetteer.RegisterUnitMenu(owner, fn)")
	ns.extensions.unitMenus[owner] = fn
	Changed()
end

function API.RegisterPageExtension(owner, kind, fn)
	kind = Kind(kind)
	assert(type(owner) == "string" and kind and type(fn) == "function", "WorldGazetteer.RegisterPageExtension(owner, kind, fn)")
	ns.extensions.pages[kind] = ns.extensions.pages[kind] or {}
	ns.extensions.pages[kind][owner] = fn
	Changed()
end
