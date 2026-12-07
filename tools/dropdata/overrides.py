"""Hand-made fixes for quests no data source covers. Keep this short: the pipeline is the normal way
data arrives, and each entry here is an exception that a source should eventually make unnecessary.

QUESTS[questID] = {
	"start":  [(kind, id)],  who starts it: kind "c" NPC, "o" object, "i" item. Used only while no source
	                         (QuestieDB, CMaNGOS) has a starter; once one does, the build says the entry
	                         can go.
	"end":    [(kind, id)],  who ends it, the same way.
	"inside": areaID,        it starts and ends inside this instance (its zone id, e.g. 1584 Blackrock
	                         Depths), even when the NPC also has spawns outside. QuestCartography then makes the
	                         pickup and turn-in part of that dungeon's run.
	"why":    text,          where the fix comes from (in-game check, a site, an addon), required.
}

Find quests worth an entry with `python tools/dropdata/dropdata.py missing`.
"""

QUESTS = {
	82062: {  # Ever After (56)
		"start": [("c", 222530)],  # Rugged Traveler
		"inside": 1584,            # Blackrock Depths
		"why": "Rugged Traveler on a hidden ledge above the lava east of the Ring of Law starts and ends it (Forever "
			"Dungeon Journal; Wowhead lists no starter). QuestieDB has the ender only, with spawns in Burning Steppes.",
	},
}


def Apply(ctx):
	"""Adds override starters and enders to ctx's quest relations where the sources have none.
	Returns (applied, superseded): lists of 'quest field' strings, superseded meaning a source now has it."""
	applied, superseded = [], []
	for quest, o in sorted(QUESTS.items()):
		if not o.get("why"):
			raise ValueError(f"overrides: quest {quest} has no 'why'")
		for field, role in (("start", "start"), ("end", "end")):
			if not o.get(field):
				continue
			if ctx.questRel.get(quest, {}).get(role):
				superseded.append(f"{quest} {field}")
				continue
			for kind, id_ in o[field]:
				ctx._Relate(kind, id_, quest, role)
			applied.append(f"{quest} {field}")
		if o.get("inside"):
			applied.append(f"{quest} inside")
	return applied, superseded


def Inside(quest):
	"""The instance a quest is set in by override, or None."""
	return QUESTS.get(quest, {}).get("inside")
