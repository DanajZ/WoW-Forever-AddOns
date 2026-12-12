local _, ns = ...

---------------------------------------------------------------------------
-- Rules
---------------------------------------------------------------------------
-- A reminder is a rule: what glows, and when.
--
--   spells      action bar spells that glow (while off cooldown and castable)
--   items       action bar items that glow (while in your bags and off cooldown)
--   itemFirst   true = while you carry one of `items`, the spells don't glow
--               (the spells are the "make a new one" fallback, like Create Soulstone)
--   conditions  list of { type = <key below>, names = { ... } }; ALL must be true
--               for anything to glow. No conditions = always (when ready).
--
-- Names are matched case-insensitively against the names the client shows, so
-- every rank counts. "*" is a wildcard: "Create Soulstone*" matches
-- "Create Soulstone (Minor)".

-- Condition types, in the order the editor's dropdown lists them.
--   names   the condition needs a list of names: "buff", "item" or "enchant"
--           (a temporary weapon enchant such as Firestone, read from the weapon's tooltip)
--   text    dropdown label
--   desc    tooltip line; %s = the names
--   group   which section of the window a rule with this condition goes to
ns.CONDITIONS = {
	{ key = "self", names = "buff", text = "I don't have the buff", desc = "You don't have: %s", group = "self" },
	{ key = "party", names = "buff", text = "Someone in my group lacks the buff", desc = "Someone in your group lacks: %s", group = "group" },
	{ key = "single", names = "buff", text = "Nobody in my group has my buff", desc = "Nobody in your group has your: %s", group = "group" },
	{ key = "noItem", names = "item", text = "I don't carry the item", desc = "You don't carry: %s", group = "items" },
	{ key = "noEnchant", names = "enchant", text = "My weapon lacks the enchant", desc = "Your weapon lacks: %s", group = "self" },
	{ key = "hasItem", names = "item", text = "I carry the item", desc = "You carry: %s", group = "items" },
	{ key = "combat", text = "I'm in combat", desc = "You're in combat" },
	{ key = "noCombat", text = "I'm out of combat", desc = "You're out of combat" },
	{ key = "group", text = "I'm in a group", desc = "You're in a group" },
	{ key = "solo", text = "I'm not in a group", desc = "You're not in a group" },
	{ key = "pet", text = "My pet is out", desc = "Your pet is out" },
	{ key = "noPet", text = "I have no pet out", desc = "You have no pet out" },
}
ns.CONDITION_BY_KEY = {}
for _, c in ipairs(ns.CONDITIONS) do ns.CONDITION_BY_KEY[c.key] = c end

-- The three reminder kinds of /vigil add map straight to condition types.
ns.KIND_TEXT = {
	self = "You lack the buff",
	party = "Anyone in group lacks it",
	single = "Nobody has yours",
}

---------------------------------------------------------------------------
-- Example reminders, per class
---------------------------------------------------------------------------
-- Copied into the player's own reminders the first time each class logs in
-- (ns.AddExamples), all turned off (in "Not reminded"): the player turns on the
-- ones they want. From then on they're ordinary reminders the player can edit
-- or delete, and they don't come back. id: the reminder's id once copied; keep
-- it stable, and unique across classes ("<class>:<name>"; the warlock ones
-- predate that).
--
-- Picked from what classic players keep up (self buffs, group buffs, weapon
-- imbues and poisons, conjured supplies, pets) and Blizzard's own Cooldown
-- Manager group buff list for this client (CooldownSetSpell, category GroupBuff).
-- Every spell and item name was checked against the client's tables
-- (SpellName, ItemSparse, build 1.60.1.71346).

-- Shorthands. Group buffs use "party": it checks you too, so it covers solo play.
local function SelfBuff(id, label, spells, buffs)
	return { id = id, label = label, spells = spells, conditions = { { type = "self", names = buffs or spells } } }
end

local function GroupBuff(id, label, spells, buffs)
	return { id = id, label = label, spells = spells, conditions = { { type = "party", names = buffs or spells } } }
end

local function Conjure(id, label, spells, items)
	return { id = id, label = label, spells = spells, conditions = { { type = "noItem", names = items } } }
end

local function NoPet(id, label, spells)
	return { id = id, label = label, spells = spells, conditions = { { type = "noPet" } } }
end

-- Spells that buff your whole group with one cast (lowercase). When the game
-- hides other players' buffs in combat, casting one of these counts for
-- everyone; other casts count only for their target.
ns.GROUP_WIDE_SPELLS = {
	["arcane brilliance"] = true,
	["prayer of fortitude"] = true,
	["prayer of spirit"] = true,
	["prayer of shadow protection"] = true,
	["gift of the wild"] = true,
	["battle shout"] = true,
	["commanding shout"] = true,
}

ns.PRESETS = {
	WARLOCK = {
		{
			id = "soulstone",
			label = "Soulstone",
			spells = { "Create Soulstone*" },
			items = { "*Soulstone" },
			itemFirst = true,
			conditions = { { type = "single", names = { "Soulstone*" } } },
		},
		Conjure("healthstone", "Healthstone", { "Create Healthstone*" }, { "*Healthstone" }),
		{
			id = "firestone",
			label = "Firestone",
			spells = { "Create Firestone*" },
			items = { "*Firestone" },
			itemFirst = true,
			conditions = { { type = "noEnchant", names = { "*Firestone*" } } },
		},
		SelfBuff("armor", "Demon Armor / Demon Skin / Fel Armor", { "Demon Armor", "Demon Skin", "Fel Armor" }),
		NoPet("warlock:pet", "Summon a demon",
			{ "Summon Imp", "Summon Voidwalker", "Summon Succubus", "Summon Incubus", "Summon Felhunter", "Summon Felguard" }),
		SelfBuff("detectInvis", "Detect Invisibility", { "Detect*Invisibility" }),
		SelfBuff("unendingBreath", "Unending Breath (yourself)", { "Unending Breath" }),
	},

	MAGE = {
		GroupBuff("mage:intellect", "Arcane Intellect", { "Arcane Intellect", "Arcane Brilliance" }),
		SelfBuff("mage:armor", "Frost / Ice / Mage / Molten Armor",
			{ "Frost Armor", "Ice Armor", "Mage Armor", "Molten Armor" }),
		Conjure("mage:water", "Conjure Water", { "Conjure Water" }, { "Conjured*Water" }),
		Conjure("mage:food", "Conjure Food", { "Conjure Food" }, {
			"Conjured Muffin", "Conjured Bread", "Conjured Rye", "Conjured Pumpernickel",
			"Conjured Sourdough", "Conjured Sweet Roll", "Conjured Cinnamon Roll",
		}),
		Conjure("mage:manaGem", "Mana gem", { "Conjure Mana*" }, { "Mana Agate", "Mana Jade", "Mana Citrine", "Mana Ruby" }),
		SelfBuff("mage:iceBarrier", "Ice Barrier", { "Ice Barrier" }),
	},

	PRIEST = {
		GroupBuff("priest:fortitude", "Power Word: Fortitude", { "Power Word: Fortitude", "Prayer of Fortitude" }),
		SelfBuff("priest:innerFire", "Inner Fire", { "Inner Fire" }),
		GroupBuff("priest:divineSpirit", "Divine Spirit", { "Divine Spirit", "Prayer of Spirit" }),
		GroupBuff("priest:shadowProtection", "Shadow Protection", { "Shadow Protection", "Prayer of Shadow Protection" }),
		SelfBuff("priest:shadowform", "Shadowform", { "Shadowform" }),
		SelfBuff("priest:fearWard", "Fear Ward (yourself)", { "Fear Ward" }),
	},

	DRUID = {
		GroupBuff("druid:mark", "Mark of the Wild", { "Mark of the Wild", "Gift of the Wild" }),
		SelfBuff("druid:thorns", "Thorns (yourself)", { "Thorns" }),
		SelfBuff("druid:omen", "Omen of Clarity", { "Omen of Clarity" }),
	},

	PALADIN = {
		SelfBuff("paladin:blessing", "Blessing (yourself)",
			{ "Blessing of Might", "Blessing of Wisdom", "Blessing of Kings", "Blessing of Light" },
			{ "*Blessing of Might", "*Blessing of Wisdom", "*Blessing of Kings", "*Blessing of Light" }),
		SelfBuff("paladin:aura", "Aura",
			{ "Devotion Aura", "Retribution Aura", "Concentration Aura", "Sanctity Aura" },
			{ "Devotion Aura", "Retribution Aura", "Concentration Aura", "Sanctity Aura",
				"Shadow Resistance Aura", "Frost Resistance Aura", "Fire Resistance Aura" }),
		SelfBuff("paladin:righteousFury", "Righteous Fury (tanking)", { "Righteous Fury" }),
		{
			id = "paladin:seal",
			label = "Seal (in combat)",
			spells = { "Seal of *" },
			conditions = { { type = "self", names = { "Seal of *" } }, { type = "combat" } },
		},
	},

	SHAMAN = {
		SelfBuff("shaman:shield", "Lightning Shield / Water Shield",
			{ "Lightning Shield", "Water Shield" }, { "Lightning Shield", "Water Shield", "Earth Shield" }),
		{
			id = "shaman:imbue",
			label = "Weapon imbue",
			spells = { "Rockbiter Weapon", "Flametongue Weapon", "Frostbrand Weapon", "Windfury Weapon" },
			conditions = { { type = "noEnchant", names = { "Rockbiter*", "Flametongue*", "Frostbrand*", "Windfury*" } } },
		},
	},

	WARRIOR = {
		SelfBuff("warrior:battleShout", "Battle Shout", { "Battle Shout" }),
		SelfBuff("warrior:commandingShout", "Commanding Shout", { "Commanding Shout" }),
	},

	ROGUE = {
		{
			id = "rogue:poison",
			label = "Weapon poison",
			items = {
				"Instant Poison*", "Deadly Poison*", "Crippling Poison*", "Mind-numbing Poison*", "Wound Poison*",
				"Occult Poison*", "Sebacious Poison", "Numbing Poison", "Atrophic Poison",
			},
			spells = {},
			conditions = { { type = "noEnchant", names = {
				"Instant Poison*", "Deadly Poison*", "Crippling Poison*", "Mind-numbing Poison*", "Wound Poison*",
				"Occult Poison*", "Sebacious Poison*", "Numbing Poison*", "Atrophic Poison*",
			} } },
		},
		{
			id = "rogue:sliceAndDice",
			label = "Slice and Dice (in combat)",
			spells = { "Slice and Dice" },
			conditions = { { type = "self", names = { "Slice and Dice" } }, { type = "combat" } },
		},
	},

	HUNTER = {
		SelfBuff("hunter:aspect", "Aspect",
			{ "Aspect of the Hawk", "Aspect of the Falcon", "Aspect of the Monkey", "Aspect of the Viper" },
			{ "Aspect of the *" }),
		SelfBuff("hunter:trueshot", "Trueshot Aura", { "Trueshot Aura" }),
		NoPet("hunter:pet", "Call or revive your pet", { "Call Pet", "Revive Pet" }),
	},
}
