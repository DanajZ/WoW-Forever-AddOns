"""Classic drop chances from the CMaNGOS classic-db full dump.

Change detection: the GitHub contents listing of Full_DB/ is fetched with its
ETag (an unchanged listing is a free 304), and the dump is only downloaded and
re-imported when the file's git sha differs from the one imported last.

Loot rules (MaNGOS):
  * groupid 0: every row rolls on its own with ChanceOrQuestChance %.
    A negative chance is a quest drop (only for players on the quest).
  * groupid > 0: one roll per group, so at most one of its items drops. Rows
    with an explicit chance take that chance; rows with chance 0 share what
    is left of 100% equally.
  * mincountOrRef < 0: the row is a reference to reference_loot_template
    entry -mincountOrRef, processed maxcount times when its chance hits.
  * condition_id is ignored (it gates rows on things like quests or events).
The result is the chance that the item is in one loot window from the source,
the same measure Everloot reports, so the two can be compared.
"""

import gzip
import hashlib
import json
import os
import re
from collections import defaultdict

import db
import net

REPO = "cmangos/classic-db"
LISTING_URL = f"https://api.github.com/repos/{REPO}/contents/Full_DB"
MIN_CHANCE = 0.0001  # 0.01%: rarer rows are kept out of the database
MAX_DEPTH = 6        # reference nesting limit

LOOT_TABLES = (
	"creature_loot_template", "reference_loot_template", "gameobject_loot_template",
	"skinning_loot_template", "pickpocketing_loot_template", "item_loot_template",
	"fishing_loot_template", "disenchant_loot_template",
)
OTHER_TABLES = ("creature_template", "gameobject_template", "item_template", "creature", "gameobject", "db_version")
# WorldGazetteer: quests, vendors, trainers, spawn coordinates, kill reputation
WORLD_TABLES = (
	"quest_template", "creature_questrelation", "creature_involvedrelation", "gameobject_questrelation",
	"gameobject_involvedrelation", "npc_vendor", "npc_vendor_template", "npc_trainer", "npc_trainer_template",
	"creature_onkill_reputation", "spell_template", "creature_spawn_entry", "gameobject_spawn_entry",
)
WANTED = set(LOOT_TABLES) | set(OTHER_TABLES) | set(WORLD_TABLES)

QUEST_FIELDS = (
	"Method", "ZoneOrSort", "MinLevel", "MaxLevel", "QuestLevel", "Type", "RequiredClasses", "RequiredRaces",
	"RequiredSkill", "RequiredSkillValue", "RepObjectiveFaction", "RepObjectiveValue", "RequiredMinRepFaction",
	"RequiredMinRepValue", "RequiredMaxRepFaction", "RequiredMaxRepValue", "SuggestedPlayers", "LimitTime",
	"QuestFlags", "SpecialFlags", "PrevQuestId", "NextQuestId", "ExclusiveGroup", "BreadcrumbForQuestId",
	"NextQuestInChain", "SrcItemId", "SrcItemCount", "Title", "Details", "Objectives", "OfferRewardText",
	"RequestItemsText", "EndText", "RewOrReqMoney", "RewMoneyMaxLevel", "RewSpell", "RewSpellCast",
) + tuple(f"{name}{i}" for name, n in (
	("ObjectiveText", 4), ("ReqItemId", 4), ("ReqItemCount", 4), ("ReqSourceId", 4), ("ReqSourceCount", 4),
	("ReqCreatureOrGOId", 4), ("ReqCreatureOrGOCount", 4), ("ReqSpellCast", 4), ("RewChoiceItemId", 6),
	("RewChoiceItemCount", 6), ("RewItemId", 4), ("RewItemCount", 4), ("RewRepFaction", 5), ("RewRepValue", 5),
) for i in range(1, n + 1))

CREATURE_EXT = {
	"type": "CreatureType", "family": "Family", "faction": "Faction", "npcFlags": "NpcFlags",
	"hmin": "MinLevelHealth", "hmax": "MaxLevelHealth", "goldMin": "MinLootGold", "goldMax": "MaxLootGold",
	"vendorTemplate": "VendorTemplateId", "trainerTemplate": "TrainerTemplateId",
}
SPELL_EFFECT_LEARN = 36  # a trainer's "teaching" spell casts this with the spell it teaches

# gameobject types whose data1 is a loot id: 3 = chest (also herbs, ore), 25 = fishing hole
LOOTABLE_OBJECT_TYPES = (3, 25)

CREATE_RE = re.compile(r"CREATE TABLE `(\w+)`")
COLUMN_RE = re.compile(r"\s*`(\w+)`")
INSERT_RE = re.compile(r"INSERT INTO `(\w+)` VALUES ")
TUPLE_RE = re.compile(r"\(((?:'(?:[^'\\]|\\.)*'|[^'()])*)\)")
FIELD_RE = re.compile(r"'((?:[^'\\]|\\.)*)'|(NULL)|([^,]+)")
ESCAPE_RE = re.compile(r"\\(.)")
ESCAPES = {"n": "\n", "r": "\r", "t": "\t", "0": ""}


def _Unescape(text):
	return ESCAPE_RE.sub(lambda m: ESCAPES.get(m.group(1), m.group(1)), text)


def _Fields(inner):
	out = []
	for m in FIELD_RE.finditer(inner):
		quoted, null, bare = m.groups()
		if quoted is not None:
			out.append(_Unescape(quoted))
		elif null:
			out.append(None)
		else:
			bare = bare.strip()
			try:
				out.append(float(bare) if ("." in bare or "e" in bare or "E" in bare) else int(bare))
			except ValueError:
				out.append(bare)
	return out


def ParseDump(path):
	"""Read the wanted tables from a gzipped mysqldump. Returns {table: (columns, rows)}."""
	tables = {}
	columns = {}
	current = None
	with gzip.open(path, "rt", encoding="utf-8", errors="replace") as f:
		for line in f:
			if current is not None:
				if line.startswith(")"):
					current = None
				else:
					m = COLUMN_RE.match(line)
					if m:
						columns[current].append(m.group(1))
				continue
			m = CREATE_RE.match(line)
			if m:
				current = m.group(1)
				columns[current] = []
				continue
			m = INSERT_RE.match(line)
			if m and m.group(1) in WANTED:
				name = m.group(1)
				rows = tables.setdefault(name, (columns[name], []))[1]
				for t in TUPLE_RE.finditer(line, m.end()):
					rows.append(_Fields(t.group(1)))
	return tables


def _Index(columns, *names):
	return [columns.index(n) for n in names]


def _LootRows(tables, name):
	"""{entry: [(item, chance, groupid, mincountOrRef, maxcount)]}"""
	cols, rows = tables.get(name, ([], []))
	out = defaultdict(list)
	if not rows:
		return out
	iE, iI, iC, iG, iM, iX = _Index(cols, "entry", "item", "ChanceOrQuestChance", "groupid", "mincountOrRef", "maxcount")
	for r in rows:
		out[r[iE]].append((r[iI], r[iC], r[iG], r[iM], r[iX]))
	return out


class LootResolver:
	"""Turns loot template rows into {item: [chance, avgCount, quest]} per entry."""

	def __init__(self, references):
		self.references = references
		self.refCache = {}

	def _Reference(self, refId, depth):
		if refId in self.refCache:
			return self.refCache[refId]
		if depth > MAX_DEPTH:
			return {}
		self.refCache[refId] = {}  # guards against reference loops
		result = self.Resolve(self.references.get(refId, ()), depth + 1)
		self.refCache[refId] = result
		return result

	def Resolve(self, rows, depth=0):
		paths = defaultdict(list)  # item -> [(chance, count, quest)]

		def AddRow(item, chance, mincountOrRef, maxcount, quest):
			if chance <= 0:
				return
			if mincountOrRef < 0:
				times = max(1, maxcount)
				for refItem, (p, count, refQuest) in self._Reference(-mincountOrRef, depth).items():
					once = chance * p
					paths[refItem].append((1 - (1 - once) ** times, times * once * count, quest or refQuest))
			else:
				avg = (max(1, mincountOrRef) + max(mincountOrRef, maxcount)) / 2
				paths[item].append((chance, chance * avg, quest))

		groups = defaultdict(list)
		for item, chanceOrQuest, groupId, mincountOrRef, maxcount in rows:
			if groupId:
				groups[groupId].append((item, chanceOrQuest, mincountOrRef, maxcount))
			else:
				AddRow(item, abs(chanceOrQuest) / 100, mincountOrRef, maxcount, chanceOrQuest < 0)

		for members in groups.values():
			explicit = sum(abs(c) for _, c, _, _ in members if c != 0) / 100
			equal = [m for m in members if m[1] == 0]
			share = max(0.0, 1 - explicit) / len(equal) if equal else 0
			for item, chanceOrQuest, mincountOrRef, maxcount in members:
				chance = abs(chanceOrQuest) / 100 if chanceOrQuest != 0 else share
				AddRow(item, min(chance, 1.0), mincountOrRef, maxcount, chanceOrQuest < 0)

		out = {}
		for item, ps in paths.items():
			miss = 1.0
			count = 0.0
			for p, c, _ in ps:
				miss *= 1 - min(p, 1.0)
				count += c
			chance = 1 - miss
			out[item] = (chance, count / chance if chance > 0 else 0, all(q for _, _, q in ps))
		return out


def _Spawns(tables, kind, table, entryTable):
	"""[(kind, id, map, x, y)]. A spawn with id 0 picks one of several entries (spawn_entry): each gets the point."""
	cols, rows = tables.get(entryTable, ([], []))
	entries = defaultdict(list)
	if rows:
		iG, iE = _Index(cols, "guid", "entry")
		for r in rows:
			entries[r[iG]].append(r[iE])
	cols, rows = tables[table]
	iG, iId, iM, iX, iY = _Index(cols, "guid", "id", "map", "position_x", "position_y")
	out = []
	for r in rows:
		for entry in ([r[iId]] if r[iId] else entries.get(r[iG], ())):
			out.append((kind, entry, r[iM], round(r[iX], 1), round(r[iY], 1)))
	return out


def _Rows(tables, name, *columns):
	cols, rows = tables.get(name, ([], []))
	if not rows:
		return []
	idx = _Index(cols, *columns)
	return [tuple(r[i] for i in idx) for r in rows]


def _Text(value):
	return (value or "").replace("$B", "\n").replace("$b", "\n").strip()


def _World(tables, templateRows):
	"""WorldGazetteer rows: creature extras, quests, quest givers/enders, vendors, trainers, kill reputation."""
	cols, rows = templateRows
	idx = {key: cols.index(col) for key, col in CREATURE_EXT.items()}
	iE = cols.index("Entry")
	ext = [(r[iE], json.dumps({k: r[i] for k, i in idx.items() if r[i]}, separators=(",", ":"))) for r in rows]
	vendorTemplate = {r[iE]: r[idx["vendorTemplate"]] for r in rows if r[idx["vendorTemplate"]]}
	trainerTemplate = {r[iE]: r[idx["trainerTemplate"]] for r in rows if r[idx["trainerTemplate"]]}

	cols, rows = tables["quest_template"]
	iE = cols.index("entry")
	qIdx = [(f, cols.index(f)) for f in QUEST_FIELDS if f in cols]
	quests = []
	for r in rows:
		data = {}
		for f, i in qIdx:
			v = r[i]
			if v in (0, "", None):
				continue
			data[f] = _Text(v) if isinstance(v, str) else v
		quests.append((r[iE], json.dumps(data, separators=(",", ":"), ensure_ascii=False)))

	relations = []
	for table, kind, role in (("creature_questrelation", "c", "start"), ("creature_involvedrelation", "c", "end"),
			("gameobject_questrelation", "o", "start"), ("gameobject_involvedrelation", "o", "end")):
		relations += [(kind, src, quest, role) for src, quest in _Rows(tables, table, "id", "quest")]

	vendorItems = defaultdict(dict)
	for npc, item, maxCount in _Rows(tables, "npc_vendor", "entry", "item", "maxcount"):
		vendorItems[npc][item] = maxCount
	byTemplate = defaultdict(dict)
	for tpl, item, maxCount in _Rows(tables, "npc_vendor_template", "entry", "item", "maxcount"):
		byTemplate[tpl][item] = maxCount
	for npc, tpl in vendorTemplate.items():
		for item, maxCount in byTemplate.get(tpl, {}).items():
			vendorItems[npc].setdefault(item, maxCount)
	vendors = [(npc, item, n) for npc, items in vendorItems.items() for item, n in items.items() if item > 0]

	learns = {}
	cols, rows = tables.get("spell_template", ([], []))
	if rows:
		iId = cols.index("Id")
		effects = [(cols.index(f"Effect{i}"), cols.index(f"EffectTriggerSpell{i}")) for i in (1, 2, 3)]
		for r in rows:
			for iEff, iTrig in effects:
				if r[iEff] == SPELL_EFFECT_LEARN and r[iTrig]:
					learns[r[iId]] = r[iTrig]
					break
	trainerSpells = defaultdict(dict)
	columns = ("entry", "spell", "spellcost", "reqskill", "reqskillvalue", "reqlevel")
	templates = defaultdict(list)
	for row in _Rows(tables, "npc_trainer_template", *columns):
		templates[row[0]].append(row[1:])
	for row in _Rows(tables, "npc_trainer", *columns):
		trainerSpells[row[0]][row[1]] = row[1:]
	for npc, tpl in trainerTemplate.items():
		for row in templates.get(tpl, ()):
			trainerSpells[npc].setdefault(row[0], row)
	trainers = [(npc, learns.get(spell, spell), cost, skill, value, level)
		for npc, spells in trainerSpells.items() for spell, cost, skill, value, level in spells.values()]

	reps = []
	cols, rows = tables.get("creature_onkill_reputation", ([], []))
	if rows:
		iC = cols.index("creature_id")
		for r in rows:
			for n in (1, 2):
				faction = r[cols.index(f"RewOnKillRepFaction{n}")]
				value = r[cols.index(f"RewOnKillRepValue{n}")]
				if faction and value:
					reps.append((r[iC], faction, value, r[cols.index(f"MaxStanding{n}")]))
	return ext, quests, relations, vendors, trainers, reps


def Import(conn, dumpPath, sha):
	"""Replace the classic tables with the contents of one dump."""
	print(f"  parsing {os.path.basename(dumpPath)} ...")
	tables = ParseDump(dumpPath)

	spawns = _Spawns(tables, "c", "creature", "creature_spawn_entry") + _Spawns(tables, "o", "gameobject", "gameobject_spawn_entry")
	spawnCounts = defaultdict(int)
	objectSpawns = defaultdict(int)
	for kind, entry, _, _, _ in spawns:
		(spawnCounts if kind == "c" else objectSpawns)[entry] += 1

	resolver = LootResolver(_LootRows(tables, "reference_loot_template"))
	drops = []  # (kind, source_id, item_id, chance, avg_count, quest)

	def Emit(kind, sourceIds, lootRows):
		resolved = resolver.Resolve(lootRows)
		for sourceId in sourceIds:
			for item, (chance, count, quest) in resolved.items():
				if chance >= MIN_CHANCE:
					drops.append((kind, sourceId, item, round(chance, 6), round(count, 3), int(quest)))

	# creatures: kill, skinning and pickpocket loot ids point into their templates
	cols, rows = tables["creature_template"]
	iE, iN, iS, iMin, iMax, iR, iL, iP, iSk = _Index(
		cols, "Entry", "Name", "SubName", "MinLevel", "MaxLevel", "Rank", "LootId", "PickpocketLootId", "SkinningLootId")
	creatures = []
	byLoot = {"kill": defaultdict(list), "pickpocket": defaultdict(list), "skin": defaultdict(list)}
	for r in rows:
		creatures.append((r[iE], r[iN], r[iS], r[iMin], r[iMax], r[iR], spawnCounts.get(r[iE], 0)))
		for kind, idx in (("kill", iL), ("pickpocket", iP), ("skin", iSk)):
			if r[idx]:
				byLoot[kind][r[idx]].append(r[iE])
	for kind, table in (("kill", "creature_loot_template"), ("pickpocket", "pickpocketing_loot_template"), ("skin", "skinning_loot_template")):
		loot = _LootRows(tables, table)
		for lootId, sourceIds in byLoot[kind].items():
			if lootId in loot:
				Emit(kind, sourceIds, loot[lootId])

	# objects: chests, herbs, ore and fishing holes keep their loot id in data1
	cols, rows = tables["gameobject_template"]
	iE, iT, iN, iD0, iD1 = _Index(cols, "entry", "type", "name", "data0", "data1")
	objects = []
	objectLocks = [(r[iE], r[iD0]) for r in rows if r[iT] in LOOTABLE_OBJECT_TYPES and r[iD0]]
	objectByLoot = defaultdict(list)
	for r in rows:
		objects.append((r[iE], r[iN], r[iT], objectSpawns.get(r[iE], 0)))
		if r[iT] in LOOTABLE_OBJECT_TYPES and r[iD1]:
			objectByLoot[r[iD1]].append(r[iE])
	loot = _LootRows(tables, "gameobject_loot_template")
	for lootId, sourceIds in objectByLoot.items():
		if lootId in loot:
			Emit("object", sourceIds, loot[lootId])

	# containers (entry = the container's item id) and fishing (entry = area id)
	for kind, table in (("item", "item_loot_template"), ("fishing", "fishing_loot_template")):
		for entry, lootRows in _LootRows(tables, table).items():
			if entry:
				Emit(kind, (entry,), lootRows)

	cols, rows = tables["item_template"]
	iE, iN, iQ, iC, iSc, iIl, iRl = _Index(cols, "entry", "name", "Quality", "class", "subclass", "ItemLevel", "RequiredLevel")
	items = [(r[iE], r[iN], r[iQ], r[iC], r[iSc], r[iIl], r[iRl]) for r in rows]

	# disenchanting (source = the item disenchanted)
	if "DisenchantID" in cols:
		iD = cols.index("DisenchantID")
		byDisenchant = defaultdict(list)
		for r in rows:
			if r[iD]:
				byDisenchant[r[iD]].append(r[iE])
		loot = _LootRows(tables, "disenchant_loot_template")
		for lootId, sourceIds in byDisenchant.items():
			if lootId in loot:
				Emit("disenchant", sourceIds, loot[lootId])

	ext, quests, relations, vendors, trainers, reps = _World(tables, tables["creature_template"])
	cols, rows = tables["item_template"]
	iS = cols.index("startquest")
	relations += [("i", r[iE], r[iS], "start") for r in rows if r[iS]]

	version = None
	if tables.get("db_version", ([], []))[1]:
		cols, rows = tables["db_version"]
		version = rows[0][cols.index("version")]

	with conn:
		for t in ("classic_drop", "creature", "object", "item"):
			conn.execute(f"DELETE FROM {t}")
		conn.executemany("INSERT INTO creature VALUES (?,?,?,?,?,?,?)", creatures)
		conn.executemany("INSERT INTO object VALUES (?,?,?,?)", objects)
		conn.executemany("INSERT INTO item VALUES (?,?,?,?,?,?,?)", items)
		conn.executemany("INSERT OR REPLACE INTO classic_drop VALUES (?,?,?,?,?,?)", drops)
		for t in ("classic_creature_ext", "classic_object_lock", "classic_spawn", "classic_quest", "classic_quest_relation",
				"classic_vendor", "classic_trainer", "classic_kill_rep"):
			conn.execute(f"DELETE FROM {t}")
		conn.executemany("INSERT INTO classic_creature_ext VALUES (?,?)", ext)
		conn.executemany("INSERT INTO classic_spawn VALUES (?,?,?,?,?)", spawns)
		conn.executemany("INSERT INTO classic_object_lock VALUES (?,?)", objectLocks)
		conn.executemany("INSERT INTO classic_quest VALUES (?,?)", quests)
		conn.executemany("INSERT OR IGNORE INTO classic_quest_relation VALUES (?,?,?,?)", relations)
		conn.executemany("INSERT OR IGNORE INTO classic_vendor VALUES (?,?,?)", vendors)
		conn.executemany("INSERT OR IGNORE INTO classic_trainer VALUES (?,?,?,?,?,?)", trainers)
		conn.executemany("INSERT OR IGNORE INTO classic_kill_rep VALUES (?,?,?,?)", reps)
		db.SetMeta(conn, "classic.sha", sha)
		db.SetMeta(conn, "classic.file", os.path.basename(dumpPath))
		db.SetMeta(conn, "classic.version", version)
		db.SetMeta(conn, "classic.imported", db.Now())
	print(f"  imported {len(drops):,} drop rows, {len(creatures):,} creatures, {len(objects):,} objects, {len(items):,} items")
	return len(drops)


def _GitBlobSha(path):
	"""The git blob sha GitHub lists for a file, to tell whether a cached download is current."""
	with open(path, "rb") as f:
		data = f.read()
	return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def Update(conn, cacheDir, force=False):
	"""Check GitHub for a new dump; download and import it when it changed. Returns True if imported."""
	with db.RunLog(conn, "classic") as log:
		headers = {"Accept": "application/vnd.github+json"}
		etag = db.GetMeta(conn, "classic.etag")
		# the world tables (quests, vendors, ...) came later: an import without them is redone
		haveData = all(conn.execute(f"SELECT 1 FROM {t} LIMIT 1").fetchone() is not None
			for t in ("classic_drop", "classic_quest", "classic_object_lock"))
		if etag and haveData and not force:
			headers["If-None-Match"] = etag
		try:
			respHeaders, listing = net.GetJson(LISTING_URL, headers)
		except net.NotModified:
			log.status, log.note = "unchanged", "listing 304"
			print("classic: unchanged (GitHub 304)")
			return False

		dumps = [f for f in listing if f["name"].endswith(".sql.gz")]
		if not dumps:
			raise RuntimeError("no .sql.gz in Full_DB listing")
		dump = max(dumps, key=lambda f: f["name"])
		with conn:
			db.SetMeta(conn, "classic.etag", respHeaders.get("ETag"))
		if dump["sha"] == db.GetMeta(conn, "classic.sha") and haveData and not force:
			log.status, log.note = "unchanged", f"sha {dump['sha'][:10]}"
			print(f"classic: unchanged ({dump['name']})")
			return False

		os.makedirs(cacheDir, exist_ok=True)
		path = os.path.join(cacheDir, dump["name"])
		if os.path.exists(path) and _GitBlobSha(path) == dump["sha"]:
			print(f"classic: using cached {dump['name']}")
		else:
			print(f"classic: downloading {dump['name']} ({dump['size'] / 1e6:.1f} MB)")
			_, _, body = net.Get(dump["download_url"], timeout=300)
			tmp = path + ".part"
			with open(tmp, "wb") as f:
				f.write(body)
			os.replace(tmp, path)
		for old in os.listdir(cacheDir):
			if old.endswith(".sql.gz") and old != dump["name"]:
				os.remove(os.path.join(cacheDir, old))

		count = Import(conn, path, dump["sha"])
		log.note = f"{dump['name']} sha {dump['sha'][:10]}: {count} rows"
		return True
