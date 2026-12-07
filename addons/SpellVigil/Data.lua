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
-- Built-in rules, per class
---------------------------------------------------------------------------
-- id: stable key the player's changes are saved under. default = false: off
-- until the player turns it on.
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
		{
			id = "healthstone",
			label = "Healthstone",
			spells = { "Create Healthstone*" },
			conditions = { { type = "noItem", names = { "*Healthstone" } } },
		},
		{
			id = "firestone",
			label = "Firestone",
			spells = { "Create Firestone*" },
			items = { "*Firestone" },
			itemFirst = true,
			conditions = { { type = "noEnchant", names = { "*Firestone*" } } },
		},
		{
			id = "armor",
			label = "Demon Armor / Demon Skin",
			spells = { "Demon Armor", "Demon Skin", "Fel Armor" },
			conditions = { { type = "self", names = { "Demon Armor", "Demon Skin", "Fel Armor" } } },
		},
		{
			id = "detectInvis",
			label = "Detect Invisibility",
			spells = { "Detect*Invisibility" },
			conditions = { { type = "self", names = { "Detect*Invisibility" } } },
			default = false,
		},
		{
			id = "unendingBreath",
			label = "Unending Breath (yourself)",
			spells = { "Unending Breath" },
			conditions = { { type = "self", names = { "Unending Breath" } } },
			default = false,
		},
	},
}
