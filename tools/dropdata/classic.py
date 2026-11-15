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
	"fishing_loot_template",
)
OTHER_TABLES = ("creature_template", "gameobject_template", "item_template", "creature", "gameobject", "db_version")
WANTED = set(LOOT_TABLES) | set(OTHER_TABLES)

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


def Import(conn, dumpPath, sha):
	"""Replace the classic tables with the contents of one dump."""
	print(f"  parsing {os.path.basename(dumpPath)} ...")
	tables = ParseDump(dumpPath)

	spawnCounts = defaultdict(int)
	cols, rows = tables["creature"]
	(iId,) = _Index(cols, "id")
	for r in rows:
		spawnCounts[r[iId]] += 1
	objectSpawns = defaultdict(int)
	cols, rows = tables["gameobject"]
	(iId,) = _Index(cols, "id")
	for r in rows:
		objectSpawns[r[iId]] += 1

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
	iE, iT, iN, iD1 = _Index(cols, "entry", "type", "name", "data1")
	objects = []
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
		db.SetMeta(conn, "classic.sha", sha)
		db.SetMeta(conn, "classic.file", os.path.basename(dumpPath))
		db.SetMeta(conn, "classic.version", version)
		db.SetMeta(conn, "classic.imported", db.Now())
	print(f"  imported {len(drops):,} drop rows, {len(creatures):,} creatures, {len(objects):,} objects, {len(items):,} items")
	return len(drops)


def Update(conn, cacheDir, force=False):
	"""Check GitHub for a new dump; download and import it when it changed. Returns True if imported."""
	with db.RunLog(conn, "classic") as log:
		headers = {"Accept": "application/vnd.github+json"}
		etag = db.GetMeta(conn, "classic.etag")
		haveData = conn.execute("SELECT 1 FROM classic_drop LIMIT 1").fetchone() is not None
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
