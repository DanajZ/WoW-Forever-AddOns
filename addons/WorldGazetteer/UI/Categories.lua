local _, ns = ...

-- The category tree on the left of the window, one per kind (like the Auction House's).
-- A node: { id, name, filters, children, parent }. The selected node's filters are the base of the
-- search; the filter dropdown and filters typed in the search box are added on top.
local C = {}
ns.Categories = C

local Kinds = ns.Kinds
local trees, byId = {}, {}

local function Node(id, name, filters, children)
	return { id = id, name = name, filters = filters or {}, children = children }
end

local function Set(...)
	local s = {}
	for i = 1, select("#", ...) do s[select(i, ...)] = true end
	return s
end

local function ByName(a, b) return a.name < b.name end

-- A node per value of an index bit list ("roleBits" ...), for the names given
local function BitNodes(prefix, indexName, extraKey, filterKey, list)
	local index = ns.Index.Get(indexName)
	local bits = index and index.extra[extraKey] or {}
	local out = {}
	for _, def in ipairs(list) do
		if bits[def[1]] then
			out[#out + 1] = Node(prefix .. "/" .. def[1], def[2], { [filterKey] = Set(bits[def[1]]) })
		end
	end
	return out
end

---------------------------------------------------------------------------
-- Zones, grouped like the map
---------------------------------------------------------------------------
local ZONE_GROUPS = {
	{ "ek", "Eastern Kingdoms", function(itype, map) return itype == 0 and map == 0 end },
	{ "kal", "Kalimdor", function(itype, map) return itype == 0 and map == 1 end },
	{ "dungeon", DUNGEONS or "Dungeons", function(itype) return itype == 1 end },
	{ "raid", RAIDS or "Raids", function(itype) return itype == 2 end },
	{ "bg", BATTLEGROUNDS or "Battlegrounds", function(itype) return itype == 3 end },
	{ "other", OTHER or "Other", function(itype, map) return itype == 0 and map ~= 0 and map ~= 1 end },
}

-- Roots per zone group with a child per zone; each filters `key` (a zone filter) on its zones
local function ZoneRoots(prefix, key)
	local zones = ns.Index.Get("Zone")
	if not zones then return {} end
	local out = {}
	for _, g in ipairs(ZONE_GROUPS) do
		local children, all = {}, {}
		for i = 1, zones.n do
			if g[3](zones:Value(i, "itype"), zones:Value(i, "map")) then
				local id = zones.ids[i]
				all[id] = true
				children[#children + 1] = Node(prefix .. "/z" .. id, zones.names[i], { [key] = Set(id) })
			end
		end
		table.sort(children, ByName)
		if #children > 0 then out[#out + 1] = Node(prefix .. "/" .. g[1], g[2], { [key] = all }, children) end
	end
	return out
end

local function Append(list, more)
	for _, v in ipairs(more) do list[#list + 1] = v end
	return list
end

---------------------------------------------------------------------------
-- Trees
---------------------------------------------------------------------------
local Build = {}

function Build.item()
	local roots = BitNodes("item", "Item", "sourceBits", "sources", {
		{ "forever", "Seen on Forever" },
	})
	local subclassFilter = Kinds.Filter("item", "subclass")
	local subs = {}
	for _, v in ipairs(subclassFilter.values()) do
		local class = math.floor(v.value / 100)
		subs[class] = subs[class] or {}
		subs[class][#subs[class] + 1] = Node("item/c" .. class .. "/" .. v.value, v.label, { subclass = Set(v.value) })
	end
	for _, v in ipairs(Kinds.Filter("item", "class").values()) do
		local children = subs[v.value]
		if children and #children < 2 then children = nil end
		roots[#roots + 1] = Node("item/c" .. v.value, v.label, { class = Set(v.value) }, children)
	end
	return roots
end

function Build.npc()
	local roots = BitNodes("npc", "Npc", "roleBits", "roles", {
		{ "vendor", "Vendors" }, { "trainer", "Trainers" }, { "questgiver", "Quest givers" },
		{ "flightmaster", "Flight masters" }, { "innkeeper", "Innkeepers" }, { "repair", "Repairers" },
	})
	roots[#roots + 1] = Node("npc/rare", "Rares", { rank = Set(2, 4) })
	roots[#roots + 1] = Node("npc/elite", ELITE or "Elites", { rank = Set(1) })
	roots[#roots + 1] = Node("npc/boss", BOSS or "Bosses", { rank = Set(3) })
	Append(roots, BitNodes("npc", "Npc", "roleBits", "roles", { { "foreverOnly", "Forever only" } }))
	local types = {}
	for _, v in ipairs(Kinds.Filter("npc", "type").values()) do
		types[#types + 1] = Node("npc/t" .. v.value, v.label, { type = Set(v.value) })
	end
	table.sort(types, ByName)
	roots[#roots + 1] = Node("npc/types", "Creature types", {}, types)
	return Append(roots, ZoneRoots("npc", "zone"))
end

function Build.quest()
	local roots = {}
	for _, def in ipairs({ { 1, ELITE or "Elite" }, { 81, DUNGEONS or "Dungeon" }, { 62, RAID or "Raid" }, { 41, PVP or "PvP" },
		{ 84, "Escort" } }) do
		roots[#roots + 1] = Node("quest/t" .. def[1], def[2], { type = Set(def[1]) })
	end
	Append(roots, BitNodes("quest", "Quest", "flagBits", "qflags", {
		{ "classQuest", CLASS or "Class" }, { "repeatable", "Repeatable" }, { "foreverOnly", "Forever only" },
	}))
	return Append(roots, ZoneRoots("quest", "zone"))
end

function Build.object()
	local roots = {}
	for _, def in ipairs({ { 1, "Herbs" }, { 2, "Ore" }, { 3, "Chests" }, { 4, "Fishing pools" }, { 5, "Locked chests" } }) do
		roots[#roots + 1] = Node("object/g" .. def[1], def[2], { gather = Set(def[1]) })
	end
	Append(roots, BitNodes("object", "Object", "flagBits", "flags", {
		{ "quest", "Quest objects" }, { "foreverOnly", "Forever only" },
	}))
	return Append(roots, ZoneRoots("object", "zone"))
end

function Build.spell()
	local roots = {}
	for _, v in ipairs(Kinds.Filter("spell", "skill").values()) do
		roots[#roots + 1] = Node("spell/s" .. v.value, v.label, { skill = Set(v.value) })
	end
	return Append(roots, BitNodes("spell", "Spell", "flagBits", "flags", {
		{ "trainer", "Taught by trainers" }, { "item", "Learned from items" }, { "quest", "Quest rewards" },
	}))
end

function Build.zone()
	return {
		Node("zone/ek", "Eastern Kingdoms", { itype = Set(0), map = Set(0) }),
		Node("zone/kal", "Kalimdor", { itype = Set(0), map = Set(1) }),
		Node("zone/dungeon", DUNGEONS or "Dungeons", { itype = Set(1) }),
		Node("zone/raid", RAIDS or "Raids", { itype = Set(2) }),
		Node("zone/bg", BATTLEGROUNDS or "Battlegrounds", { itype = Set(3) }),
	}
end

function Build.faction()
	return {}
end

---------------------------------------------------------------------------
-- Access
---------------------------------------------------------------------------
local function Register(nodes, parent)
	for _, node in ipairs(nodes) do
		node.parent = parent
		byId[node.id] = node
		if node.children then Register(node.children, node) end
	end
end

function C.Tree(kind)
	local tree = trees[kind]
	if not tree then
		tree = (Build[kind] and ns.SafeCall("categories " .. kind, Build[kind])) or {}
		Register(tree, nil)
		trees[kind] = tree
	end
	return tree
end

function C.Get(kind, id)
	if not id then return nil end
	C.Tree(kind)
	return byId[id]
end

function C.Filters(kind, id)
	local node = C.Get(kind, id)
	return node and node.filters or {}
end

-- The visible rows: roots, and the children of the selected node and of its ancestors.
-- { { node, depth } }
function C.Visible(kind, selectedId)
	local open = {}
	local node = C.Get(kind, selectedId)
	while node do
		open[node] = true
		node = node.parent
	end
	local out = {}
	local function Add(nodes, depth)
		for _, n in ipairs(nodes) do
			out[#out + 1] = { node = n, depth = depth }
			if n.children and open[n] then Add(n.children, depth + 1) end
		end
	end
	Add(C.Tree(kind), 1)
	return out
end

-- "Parent > Child" for the footer
function C.Path(kind, id)
	local parts = {}
	local node = C.Get(kind, id)
	while node do
		table.insert(parts, 1, node.name)
		node = node.parent
	end
	return table.concat(parts, " > ")
end
