local _, ns = ...

-- What can be searched: each kind (items, creatures, ...) with its index, record prefix and filters.
-- The filters drive both the search syntax ("q:rare lvl:20-30") and the filter dropdown, so a filter
-- is defined once here:
--   key      saved/filter key           tokens   words accepted before ":" in the search box
--   type     enum   field equals one of the chosen values
--            bits   field has any of the chosen bits
--            range  field within { min, max }
--            overlap  [minField, maxField] overlaps { min, max } (creature and zone levels)
--            zone   field is one of the zones whose name matches
--            side / react / usable   special cases, see Query.lua
--   values() { { value, label, words = { ... } } } for enum and bits, built on first use
-- Labels come from the client's own strings where it has them, so they are localized.
local Kinds = {}
ns.Kinds = Kinds

local function G(name, fallback)
	local v = rawget(_G, name)
	return type(v) == "string" and v ~= "" and v or fallback
end

-- Builds a values() function from { { value, label, word, word... } } once
local function List(build)
	local cached
	return function()
		if not cached then
			cached = {}
			for _, def in ipairs(build()) do
				local words = {}
				for i = 3, #def do words[#words + 1] = def[i] end
				words[#words + 1] = tostring(def[2]):lower()
				cached[#cached + 1] = { value = def[1], label = def[2], words = words }
			end
		end
		return cached
	end
end

---------------------------------------------------------------------------
-- Shared value lists
---------------------------------------------------------------------------
local QUALITY_WORDS = { [0] = "poor", "common", "uncommon", "rare", "epic", "legendary", "artifact", "heirloom" }

local qualities = List(function()
	local out = {}
	for q = 0, 7 do
		out[#out + 1] = { q, G("ITEM_QUALITY" .. q .. "_DESC", QUALITY_WORDS[q]), QUALITY_WORDS[q], tostring(q) }
	end
	return out
end)

-- How many items of each class and class*100+subclass the index has: types with none (and the
-- client's "(OBSOLETE)" classes) are left out of the lists
local typeCounts
local function TypeCounts()
	if not typeCounts then
		typeCounts = {}
		local index = ns.Index.Get("Item")
		for i = 1, index and index.n or 0 do
			local c, s = index:Value(i, "class"), index:Value(i, "subclass")
			typeCounts[c] = (typeCounts[c] or 0) + 1
			typeCounts[c * 100 + s] = (typeCounts[c * 100 + s] or 0) + 1
		end
	end
	return typeCounts
end

local function Usable(name, key)
	return name and name ~= "" and not name:find("OBSOLETE", 1, true) and (TypeCounts()[key] or 0) > 0
end

local itemClasses = List(function()
	local out = {}
	for c = 0, 19 do
		local ok, name = pcall(C_Item.GetItemClassInfo, c)
		if ok and Usable(name, c) then out[#out + 1] = { c, name } end
	end
	return out
end)

-- Subclasses of every class (the dropdown and the category tree group them by class)
local itemSubclasses = List(function()
	local out = {}
	for _, class in ipairs(itemClasses()) do
		for s = 0, 20 do
			local ok, name = pcall(C_Item.GetItemSubClassInfo, class.value, s)
			if ok and Usable(name, class.value * 100 + s) then
				out[#out + 1] = { class.value * 100 + s, name, (name:lower():gsub("%s+", "")) }
			end
		end
	end
	return out
end)

-- Inventory types (Enum.InventoryType order) and the global strings that name them
local SLOTS = {
	{ 1, "INVTYPE_HEAD", "head" }, { 2, "INVTYPE_NECK", "neck" }, { 3, "INVTYPE_SHOULDER", "shoulder" },
	{ 4, "INVTYPE_BODY", "shirt" }, { 5, "INVTYPE_CHEST", "chest" }, { 6, "INVTYPE_WAIST", "waist", "belt" },
	{ 7, "INVTYPE_LEGS", "legs" }, { 8, "INVTYPE_FEET", "feet", "boots" }, { 9, "INVTYPE_WRIST", "wrist" },
	{ 10, "INVTYPE_HAND", "hands", "gloves" }, { 11, "INVTYPE_FINGER", "finger", "ring" }, { 12, "INVTYPE_TRINKET", "trinket" },
	{ 13, "INVTYPE_WEAPON", "onehand", "1h" }, { 14, "INVTYPE_SHIELD", "shield" }, { 15, "INVTYPE_RANGED", "ranged", "bow" },
	{ 16, "INVTYPE_CLOAK", "back", "cloak" }, { 17, "INVTYPE_2HWEAPON", "twohand", "2h" }, { 18, "INVTYPE_BAG", "bag" },
	{ 19, "INVTYPE_TABARD", "tabard" }, { 20, "INVTYPE_ROBE", "robe" }, { 21, "INVTYPE_WEAPONMAINHAND", "mainhand", "mh" },
	{ 22, "INVTYPE_WEAPONOFFHAND", "offhand", "oh" }, { 23, "INVTYPE_HOLDABLE", "holdable" }, { 24, "INVTYPE_AMMO", "ammo" },
	{ 25, "INVTYPE_THROWN", "thrown" }, { 26, "INVTYPE_RANGEDRIGHT", "wand", "gun" }, { 27, "INVTYPE_QUIVER", "quiver" },
	{ 28, "INVTYPE_RELIC", "relic", "libram", "idol", "totem" },
}
local slots = List(function()
	local out = {}
	for _, s in ipairs(SLOTS) do
		local def = { s[1], G(s[2], s[3]) }
		for i = 3, #s do def[#def + 1] = s[i] end
		out[#out + 1] = def
	end
	return out
end)

local binds = List(function()
	return {
		{ 1, G("ITEM_BIND_ON_PICKUP", "Binds when picked up"), "bop", "pickup" },
		{ 2, G("ITEM_BIND_ON_EQUIP", "Binds when equipped"), "boe", "equip" },
		{ 3, G("ITEM_BIND_ON_USE", "Binds when used"), "bou", "use" },
		{ 4, G("ITEM_BIND_QUEST", "Quest Item"), "quest" },
	}
end)

-- Item stat types (ITEM_MOD_*) the index can filter on; the index lists which ones it has (statIds)
local STAT_NAMES = {
	[1] = "HEALTH", [3] = "AGILITY", [4] = "STRENGTH", [5] = "INTELLECT", [6] = "SPIRIT", [7] = "STAMINA",
	[12] = "DEFENSE_SKILL_RATING", [13] = "DODGE_RATING", [14] = "PARRY_RATING", [15] = "BLOCK_RATING",
	[31] = "HIT_RATING", [32] = "CRIT_RATING", [36] = "HASTE_RATING", [37] = "EXPERTISE_RATING", [38] = "ATTACK_POWER",
	[39] = "RANGED_ATTACK_POWER", [41] = "SPELL_HEALING_DONE", [42] = "SPELL_DAMAGE_DONE", [43] = "MANA_REGENERATION",
	[45] = "SPELL_POWER", [46] = "HEALTH_REGEN", [47] = "SPELL_PENETRATION", [48] = "BLOCK_VALUE", [50] = "EXTRA_ARMOR",
	[51] = "FIRE_RESISTANCE", [52] = "FROST_RESISTANCE", [53] = "HOLY_RESISTANCE", [54] = "SHADOW_RESISTANCE",
	[55] = "NATURE_RESISTANCE", [56] = "ARCANE_RESISTANCE",
}
local STAT_WORDS = { [3] = "agi", [4] = "str", [5] = "int", [6] = "spi", [7] = "sta", [31] = "hit", [32] = "crit",
	[38] = "ap", [45] = "sp", [43] = "mp5", [36] = "haste", [12] = "def" }

function Kinds.StatLabel(statID)
	local name = STAT_NAMES[statID]
	return name and G("ITEM_MOD_" .. name .. "_SHORT", G("ITEM_MOD_" .. name, name:lower():gsub("_", " "))) or ("Stat " .. statID)
end

local function StatValues(index)
	local out = {}
	for bit, statID in ipairs(index and index.extra.statIds or {}) do
		local def = { 2 ^ (bit - 1), Kinds.StatLabel(statID), tostring(statID) }
		if STAT_WORDS[statID] then def[#def + 1] = STAT_WORDS[statID] end
		out[#out + 1] = def
	end
	return out
end

-- Index bit names -> labels (the exporter sends the bit values: sourceBits, roleBits, flagBits)
local function Bits(labels, extraKey, indexName)
	return List(function()
		local index = ns.Index.Get(indexName)
		local bits = index and index.extra[extraKey] or {}
		local out = {}
		for _, def in ipairs(labels) do
			local value = bits[def[1]]
			if value then
				local entry = { value, def[2] }
				for i = 3, #def do entry[#entry + 1] = def[i] end
				entry[#entry + 1] = def[1]:lower()
				out[#out + 1] = entry
			end
		end
		return out
	end)
end

local classes = List(function()
	local out = {}
	for id = 1, 13 do
		local info = C_CreatureInfo and C_CreatureInfo.GetClassInfo and C_CreatureInfo.GetClassInfo(id)
		if info and info.className then
			out[#out + 1] = { id, info.className, (info.classFile or ""):lower() }
		end
	end
	return out
end)

---------------------------------------------------------------------------
-- Kinds
---------------------------------------------------------------------------
Kinds.order = { "item", "npc", "quest", "object", "spell", "zone", "faction" }

Kinds.item = {
	key = "item", letter = "I", index = "Item", label = G("ITEMS", "Items"), one = G("ITEM_NAME", "Item"),
	icon = "Interface\\Icons\\INV_Misc_Bag_10", nameWords = { "item", "items", "i" },
	sortFields = { "quality", "itemLevel", "requiredLevel" },
	filters = {
		{ key = "quality", tokens = { "q", "quality" }, type = "enum", field = "quality", label = G("QUALITY", "Quality"), values = qualities },
		{ key = "class", tokens = { "type", "class", "t" }, type = "enum", field = "class", label = G("TYPE", "Type"), values = itemClasses },
		{ key = "subclass", tokens = { "sub", "subtype", "kind" }, type = "subclass", label = "Subtype", values = itemSubclasses },
		{ key = "slot", tokens = { "slot", "s" }, type = "enum", field = "slot", label = G("INVENTORY_TOOLTIP", "Slot"), values = slots },
		{ key = "itemLevel", tokens = { "ilvl", "il", "itemlevel" }, type = "range", field = "itemLevel", label = G("STAT_AVERAGE_ITEM_LEVEL", "Item Level") },
		{ key = "requiredLevel", tokens = { "req", "rl", "lvl", "level" }, type = "range", field = "requiredLevel", label = G("LEVEL", "Level") },
		{ key = "bind", tokens = { "bind", "b" }, type = "enum", field = "bind", label = "Binding", values = binds },
		{ key = "sources", tokens = { "src", "source", "from" }, type = "bits", field = "sources", label = G("SOURCE", "Source"),
			values = Bits({
				{ "kill", "Dropped by mobs", "drop", "mob" }, { "object", "Found in objects", "chest", "gather" },
				{ "skin", "Skinning" }, { "pickpocket", "Pickpocketing", "pp" }, { "item", "Contained in items", "container" },
				{ "fishing", "Fishing", "fish" }, { "vendor", "Sold by vendors", "buy" }, { "quest", "Quest reward", "reward" },
				{ "craft", "Crafted", "made", "recipe" }, { "disenchant", "Disenchanting", "de" },
				{ "forever", "Seen dropping on Forever", "everloot", "observed" }, { "startsQuest", "Starts a quest", "starts" },
			}, "sourceBits", "Item") },
		{ key = "stats", tokens = { "stat", "stats" }, type = "bits", field = "stats", label = G("STATS_LABEL", "Stats"),
			values = List(function() return StatValues(ns.Index.Get("Item")) end) },
		{ key = "usable", tokens = { "usable", "for", "cls" }, type = "usable", field = "classes", label = G("CLASS", "Class"), values = classes },
	},
}

Kinds.npc = {
	key = "npc", letter = "N", index = "Npc", label = "Creatures", one = "Creature",
	icon = "Interface\\Icons\\INV_Misc_Head_Dragon_01", nameWords = { "npc", "npcs", "mob", "mobs", "creature", "creatures", "n" },
	sortFields = { "minLevel", "rank", "zone" },
	filters = {
		{ key = "level", tokens = { "lvl", "level", "l" }, type = "overlap", min = "minLevel", max = "maxLevel", label = G("LEVEL", "Level") },
		{ key = "rank", tokens = { "rank", "r" }, type = "enum", field = "rank", label = G("RANK", "Rank"), values = List(function()
			return { { 0, "Normal", "normal" }, { 1, G("ELITE", "Elite"), "elite" }, { 2, "Rare Elite", "rareelite" },
				{ 3, G("BOSS", "Boss"), "boss" }, { 4, G("ITEM_QUALITY3_DESC", "Rare"), "rare" } }
		end) },
		{ key = "type", tokens = { "type", "t" }, type = "enum", field = "type", label = G("TYPE", "Type"), values = List(function()
			local out = {}
			for id = 1, 15 do
				local info = C_CreatureInfo.GetCreatureTypeInfo and C_CreatureInfo.GetCreatureTypeInfo(id)
				if info and info.name then out[#out + 1] = { id, info.name } end
			end
			return out
		end) },
		{ key = "family", tokens = { "family", "fam", "pet" }, type = "enum", field = "family", label = "Family", values = List(function()
			local out = {}
			for id = 1, 130 do
				local info = C_CreatureInfo.GetCreatureFamilyInfo and C_CreatureInfo.GetCreatureFamilyInfo(id)
				if info and info.name then out[#out + 1] = { id, info.name } end
			end
			return out
		end) },
		{ key = "react", tokens = { "react", "faction", "side" }, type = "react", label = G("FACTION", "Faction"), values = List(function()
			return { { "hostile", G("HOSTILE", "Hostile"), "enemy" }, { "alliance", G("FACTION_ALLIANCE", "Alliance"), "a" },
				{ "horde", G("FACTION_HORDE", "Horde"), "h" }, { "neutral", "Neutral" } }
		end) },
		{ key = "roles", tokens = { "role", "is", "has" }, type = "bits", field = "roles", label = "Role", values = Bits({
			{ "questgiver", "Quest giver", "quest", "qg" }, { "vendor", "Vendor", "merchant", "sells" }, { "trainer", "Trainer", "teaches" },
			{ "flightmaster", "Flight master", "flight", "fp" }, { "innkeeper", "Innkeeper", "inn" }, { "banker", "Banker", "bank" },
			{ "auctioneer", "Auctioneer", "ah" }, { "stablemaster", "Stable master", "stable" }, { "repair", "Repairs", "repairs" },
			{ "battlemaster", "Battlemaster", "bg" }, { "loot", "Drops loot", "drops" }, { "skinnable", "Skinnable", "skin" },
			{ "pickpocket", "Pickpocketable", "pp" }, { "spawned", "Has spawn points", "spawns" },
			{ "foreverOnly", "Forever only", "forever", "new" }, { "reputation", "Gives reputation", "rep" },
		}, "roleBits", "Npc") },
		{ key = "zone", tokens = { "zone", "in", "z" }, type = "zone", field = "zone", label = G("ZONE", "Zone") },
	},
}

Kinds.object = {
	key = "object", letter = "O", index = "Object", label = "Objects", one = "Object",
	icon = "Interface\\Icons\\INV_Box_01", nameWords = { "object", "objects", "obj", "node", "nodes", "o" },
	sortFields = { "gather", "skill", "zone" },
	filters = {
		{ key = "gather", tokens = { "gather", "type", "t" }, type = "enum", field = "gather", label = G("TYPE", "Type"), values = List(function()
			return { { 1, "Herb", "herbs", "herbalism" }, { 2, "Ore", "mining", "vein", "deposit" }, { 3, "Chest", "chests", "container" },
				{ 4, "Fishing pool", "fishing", "pool", "school" }, { 5, "Locked chest", "locked", "lockpicking", "lockbox" } }
		end) },
		{ key = "skill", tokens = { "skill" }, type = "range", field = "skill", label = G("SKILL", "Skill") },
		{ key = "flags", tokens = { "has", "is" }, type = "bits", field = "flags", label = "Has", values = Bits({
			{ "loot", "Contains loot", "contains" }, { "quest", "Quest object", "quests" }, { "spawned", "Has spawn points", "spawns" },
			{ "foreverOnly", "Forever only", "forever", "new" },
		}, "flagBits", "Object") },
		{ key = "zone", tokens = { "zone", "in", "z" }, type = "zone", field = "zone", label = G("ZONE", "Zone") },
	},
}

local QUEST_TYPES = { { 1, G("ELITE", "Elite"), "elite", "group" }, { 41, G("PVP", "PvP"), "pvp" }, { 62, G("RAID", "Raid"), "raid" },
	{ 81, G("DUNGEONS", "Dungeon"), "dungeon" }, { 82, "World Event", "event", "holiday" }, { 83, "Legendary", "legendary" },
	{ 84, "Escort", "escort" } }

Kinds.quest = {
	key = "quest", letter = "Q", index = "Quest", label = G("QUESTS_LABEL", "Quests"), one = "Quest",
	icon = "Interface\\GossipFrame\\AvailableQuestIcon", nameWords = { "quest", "quests", "q" },
	sortFields = { "level", "requiredLevel", "zone" },
	filters = {
		{ key = "level", tokens = { "lvl", "level", "l" }, type = "range", field = "level", label = G("LEVEL", "Level") },
		{ key = "requiredLevel", tokens = { "req", "rl", "min" }, type = "range", field = "requiredLevel", label = "Required level" },
		{ key = "side", tokens = { "side", "faction", "for" }, type = "side", field = "side", label = G("FACTION", "Faction"), values = List(function()
			return { { 1, G("FACTION_ALLIANCE", "Alliance"), "a" }, { 2, G("FACTION_HORDE", "Horde"), "h" } }
		end) },
		{ key = "type", tokens = { "type", "t" }, type = "enum", field = "type", label = G("TYPE", "Type"), values = List(function() return QUEST_TYPES end) },
		{ key = "qflags", tokens = { "is", "has" }, type = "bits", field = "qflags", label = "Has", values = Bits({
			{ "repeatable", "Repeatable", "daily", "repeat" }, { "choice", "Reward choice", "choose" }, { "items", "Item reward", "loot", "reward" },
			{ "spell", "Spell reward" }, { "foreverOnly", "Forever only", "forever", "new" }, { "breadcrumb", "Breadcrumb" },
			{ "chain", "Part of a chain", "chained" }, { "classQuest", G("CLASS", "Class") .. " quest", "class" },
		}, "flagBits", "Quest") },
		{ key = "zone", tokens = { "zone", "in", "z" }, type = "zone", field = "zone", label = G("ZONE", "Zone") },
	},
}

Kinds.spell = {
	key = "spell", letter = "S", index = "Spell", label = G("SPELLS", "Spells"), one = "Spell",
	icon = "Interface\\Icons\\INV_Misc_Book_11", nameWords = { "spell", "spells", "recipe", "recipes", "s" },
	sortFields = { "skill" },
	filters = {
		{ key = "skill", tokens = { "skill", "prof", "profession" }, type = "enum", field = "skill", label = G("SKILL", "Profession"), values = List(function()
			local index = ns.Index.Get("Spell")
			local out = {}
			for id, name in pairs(index and index.extra.skills or {}) do out[#out + 1] = { tonumber(id), name } end
			table.sort(out, function(a, b) return a[2] < b[2] end)
			return out
		end) },
		{ key = "flags", tokens = { "from", "is" }, type = "bits", field = "flags", label = G("SOURCE", "Source"), values = Bits({
			{ "trainer", "Taught by trainers", "trained" }, { "profession", "Profession recipe", "craft" },
			{ "item", "Learned from an item", "book", "pattern" }, { "quest", "Quest reward", "reward" },
		}, "flagBits", "Spell") },
	},
}

Kinds.zone = {
	key = "zone", letter = "Z", index = "Zone", label = "Zones", one = G("ZONE", "Zone"),
	icon = "Interface\\Icons\\INV_Misc_Map_01", nameWords = { "zone", "zones", "map", "dungeon", "dungeons", "z" },
	sortFields = { "minLevel", "itype" },
	filters = {
		{ key = "level", tokens = { "lvl", "level", "l" }, type = "overlap", min = "minLevel", max = "maxLevel", label = G("LEVEL", "Level") },
		{ key = "itype", tokens = { "type", "t" }, type = "enum", field = "itype", label = G("TYPE", "Type"), values = List(function()
			return { { 0, "World", "world", "outdoor" }, { 1, G("DUNGEONS", "Dungeon"), "dungeon", "instance" },
				{ 2, G("RAID", "Raid"), "raid" }, { 3, "Battleground", "bg", "pvp" } }
		end) },
		{ key = "map", tokens = { "continent", "map" }, type = "enum", field = "map", label = "Continent", values = List(function()
			return { { 0, "Eastern Kingdoms", "ek", "eastern" }, { 1, "Kalimdor", "kalimdor", "kal" } }
		end) },
	},
}

Kinds.faction = {
	key = "faction", letter = "F", index = "Faction", label = G("REPUTATION", "Factions"), one = G("FACTION", "Faction"),
	icon = "Interface\\Icons\\INV_Misc_TabardSummer01", nameWords = { "faction", "factions", "rep", "reputation", "f" },
	sortFields = {},
	filters = {},
}

-- "creature" is accepted wherever a kind is named
Kinds.creature = Kinds.npc

function Kinds.Get(kind)
	return kind and Kinds[kind] and type(Kinds[kind]) == "table" and Kinds[kind].key and Kinds[kind] or nil
end

function Kinds.Filter(kind, key)
	local def = Kinds.Get(kind)
	for _, f in ipairs(def and def.filters or {}) do
		if f.key == key then return f end
	end
end

-- The kind a word names ("mobs", "quest"), for "kind:" and leading words in the search box
function Kinds.FromWord(word)
	word = word and word:lower()
	for _, key in ipairs(Kinds.order) do
		for _, w in ipairs(Kinds[key].nameWords) do
			if w == word then return key end
		end
	end
end

-- Label for one value of an enum/bits filter
function Kinds.ValueLabel(filter, value)
	for _, v in ipairs(filter.values and filter.values() or {}) do
		if v.value == value then return v.label end
	end
	return tostring(value)
end
