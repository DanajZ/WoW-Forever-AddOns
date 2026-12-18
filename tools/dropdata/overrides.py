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
	"gone":   True,          Forever doesn't have this quest, though the sources do: leave it out.
	"why":    text,          where the fix comes from (in-game check, a site, an addon), required.
}

Find quests worth an entry with `python tools/dropdata/dropdata.py missing`.
"""

QUESTS = {
	7761: {  # Blackhand's Command (60), the Classic Blackwing Lair attunement
		"gone": True,
		"why": "In-game check, 2026-12-15: the quest doesn't seem to exist on Forever. Classic data has it start from "
			"item 18987, dropped by the Scarshield Quartermaster (9046).",
	},
	82062: {  # Ever After (56)
		"inside": 1584,            # Blackrock Depths
		"why": "Rugged Traveler (222530) on a hidden ledge above the lava east of the Ring of Law starts and ends it "
			"(Forever Dungeon Journal). QuestieDB now has both, but no position inside the dungeon.",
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
		if o.get("gone"):
			applied.append(f"{quest} gone")
	return applied, superseded


def Gone(quest):
	"""Whether an override says Forever doesn't have this quest."""
	return bool(QUESTS.get(quest, {}).get("gone"))


def Inside(quest):
	"""The instance a quest is set in by override, or None."""
	return QUESTS.get(quest, {}).get("inside")
