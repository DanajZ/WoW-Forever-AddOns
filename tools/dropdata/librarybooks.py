"""Exporter for ForeverUI's library book tracker (addons/ForeverUI/Data/LibraryBooks.lua).

The library books ("A fine addition to any library's collection") are each picked up from one
world object and handed in to a librarian through a quest of their own (e.g. 79091 "Archmage
Antonidas: The Unabridged Autobiography"). QuestieDB's Forever data links them all: the item's
objectDrops and relatedQuests, the object's spawns, and the quest's finishedBy NPCs.

Format (Lua, loaded into ns.LibraryBookData):
  books = { { item, quest, name, level, turnIn = { npcID, ... }, maps = { [uiMapID] = { x, y, ... } } }, ... }
      x/y in tenths of a percent of that map; sorted by item level, then item ID
  npcs = { [npcID] = { name, subname, side, uiMapID, x, y } }   side as in mapnpcs.py (1 Alliance, 2 Horde, 3 both)
  milestones = { { quest, name, books, level, turnIn = { npcID, ... } }, ... }
      the "Friend of the Library" quests, unlocked by the total number of books turned in, in chain order
Books without a quest or an object in the data are left out (and listed in the build output). Some books'
item records lack the quest or object link; those are found from the quest's objectives and the object's
questStarts instead.
Output is sorted, so rebuilding unchanged data writes an identical file.
"""

import os

MARK = "addition to any library"  # every library book's item description says so

# Milestone quests and the total number of books each needs. The counts aren't in QuestieDB or the game
# files; they come from warcraft.wiki.gg ("Friend of the Library", "Greater Friend of the Library (2)/(3)")
# and match 82208's objective text ("You will need to hand in 25 books").
MILESTONES = ((78150, 10), (79536, 20), (82208, 25), (84394, 35))


def _Lua(s):
	return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _Description(conn, item):
	row = conn.execute("SELECT data FROM wow_table WHERE tbl = 'ItemSparse' AND id = ?", (item,)).fetchone()
	return row[0] if row else ""


def _Points(ctx, spawns):
	"""QuestieDB spawns {areaID: [[x, y], ...]} -> {uiMapID: [x, y, ...]} in tenths of a percent."""
	out = {}
	for area, pts in (spawns or {}).items():
		ui = ctx.areaUiMap.get(int(area))
		if not ui or not isinstance(pts, list):
			continue
		flat = out.setdefault(ui, [])
		for p in pts:
			if isinstance(p, list) and len(p) >= 2 and p[0] is not None and p[1] is not None and p[0] >= 0:
				flat.extend((round(p[0] * 10), round(p[1] * 10)))
	return {ui: pts for ui, pts in out.items() if pts}


def _ObjectiveItems(quest):
	"""Item IDs a QuestieDB quest asks for (objectives[3])."""
	obj = quest.get("objectives")
	items = obj.get("3") if isinstance(obj, dict) else (obj[2] if isinstance(obj, list) and len(obj) > 2 else None)
	return {i[0] for i in (items or []) if isinstance(i, list) and i and isinstance(i[0], int)}


def _TurnIn(ctx, quest, npcs):
	"""Sorted finishedBy NPC IDs of `quest` (startedBy NPCs when QuestieDB has none, e.g. 81951, whose
	starter is the librarian); each one is added to `npcs`."""
	q = ctx.qQuest[quest]
	turnIn = []
	for field in ("finishedBy", "startedBy"):
		value = q.get(field)
		# [0] = NPCs, [1] = objects, [2] = items; a sparse list arrives as {"3": [...]} (1-based keys)
		group = value.get("1") if isinstance(value, dict) else (value or [None])[0]
		turnIn = sorted({n for n in (group or []) if isinstance(n, int)})
		if turnIn:
			break
	for npc in turnIn:
		if npc in npcs:
			continue
		nq = ctx.qNpc.get(npc) or {}
		ally, horde = ctx.Reaction(npc, ctx.cExt.get(npc, {}))
		side = (1 if ally else 0) | (2 if horde else 0)
		where = _Points(ctx, nq.get("spawns"))
		ui = min(where) if where else None
		npcs[npc] = (nq.get("name") or "", nq.get("subName") or "", side, ui,
			where[ui][0] if ui else None, where[ui][1] if ui else None)
	return turnIn


def Build(ctx, conn, path):
	books, npcs, skipped = [], {}, []
	questsFor, objectsFor = {}, {}  # [item] = quests asking for it; [quest] = objects that start it
	for quest, qq in ctx.qQuest.items():
		for item in _ObjectiveItems(qq):
			questsFor.setdefault(item, []).append(quest)
	for obj, qo in ctx.qObject.items():
		for quest in qo.get("questStarts") or []:
			objectsFor.setdefault(quest, []).append(obj)
	for item, q in sorted(ctx.qItem.items()):
		if MARK not in _Description(conn, item):
			continue
		name = q.get("name") or ""
		quests = [quest for quest in (q.get("relatedQuests") or []) if quest in ctx.qQuest] 			or sorted(quest for quest in questsFor.get(item, ()) if quest in ctx.qQuest)
		objects = q.get("objectDrops") or (objectsFor.get(quests[0], []) if quests else [])
		maps = {}
		for obj in objects:
			for ui, pts in _Points(ctx, (ctx.qObject.get(obj) or {}).get("spawns")).items():
				maps.setdefault(ui, []).extend(pts)
		if not quests or not maps:
			skipped.append(f"{item} {name} ({'no quest' if not quests else 'no map position'})")
			continue
		quest = quests[0]
		turnIn = _TurnIn(ctx, quest, npcs)
		books.append((q.get("itemLevel") or 0, item, quest, name, turnIn, maps))

	lines = [
		"-- GENERATED by tools/dropdata/dropdata.py build (librarybooks.py). Do not edit by hand.",
		"-- Sources: QuestieDB (GPL-3.0); WoW Forever game files (Blizzard) via wago.tools.",
		"local _, ns = ...",
		"ns.LibraryBookData = {",
		"\tbooks = {",
	]
	for level, item, quest, name, turnIn, maps in sorted(books):
		where = ", ".join(f"[{ui}] = {{ " + ", ".join(str(v) for v in maps[ui]) + " }" for ui in sorted(maps))
		lines.append(f"\t\t{{ item = {item}, quest = {quest}, name = {_Lua(name)}, level = {level}, "
			f"turnIn = {{ {', '.join(str(n) for n in turnIn)} }}, maps = {{ {where} }} }},")
	lines.append("\t},")
	lines.append("\tmilestones = {")
	for quest, count in MILESTONES:
		mq = ctx.qQuest.get(quest)
		if not mq:
			skipped.append(f"milestone {quest} (not in QuestieDB)")
			continue
		turnIn = _TurnIn(ctx, quest, npcs)
		lines.append(f"\t\t{{ quest = {quest}, name = {_Lua(mq.get('name') or '')}, books = {count}, "
			f"level = {mq.get('requiredLevel') or 1}, turnIn = {{ {', '.join(str(n) for n in turnIn)} }} }},")
	lines.append("\t},")
	lines.append("\tnpcs = {")
	for npc in sorted(npcs):
		name, sub, side, ui, x, y = npcs[npc]
		pos = f", {ui}, {x}, {y}" if ui else ""
		lines.append(f"\t\t[{npc}] = {{ {_Lua(name)}, {_Lua(sub)}, {side}{pos} }},")
	lines.append("\t},")
	lines.append("}")
	text = "\n".join(lines) + "\n"
	os.makedirs(os.path.dirname(path), exist_ok=True)
	old = None
	if os.path.exists(path):
		with open(path, encoding="utf-8") as f:
			old = f.read()
	if old != text:
		with open(path, "w", encoding="utf-8", newline="\n") as f:
			f.write(text)
	print(f"librarybooks: {path}: {len(books)} books, {len(npcs)} turn-in NPCs"
		+ (f"; left out: {'; '.join(skipped)}" if skipped else ""))
	return len(books)
