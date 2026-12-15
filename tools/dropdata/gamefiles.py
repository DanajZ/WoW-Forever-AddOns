"""Recipes and item conversions from WoW Forever's own game tables (DB2 exports on wago.tools).

  craft  a profession recipe (in a SkillLine): 4 Silk Cloth -> 1 Bolt of Silk Cloth
  use    an item's on-use spell that turns it into another item: right-click
         1 Greater Magic Essence -> 3 Lesser, or 2 Lesser -> 1 Greater. When the
         spell has no reagent row, the item itself (x1) is what gets consumed.

Change detection: wago.tools lists every Forever build; the six tables are only
downloaded when the newest build differs from the one imported last.
Game data is Blizzard's (read from the public client), not under any open licence.
"""

import csv
import os

import db
import net
import world

BUILDS_URL = "https://wago.tools/api/builds"
CSV_URL = "https://wago.tools/db2/{table}/csv?build={build}"
PRODUCT = "wowf"
RECIPE_TABLES = ("SpellReagents", "SpellEffect", "SkillLineAbility", "SkillLine", "ItemEffect", "ItemXItemEffect")
# plus world.TABLES, read by world.py for WorldGazetteer: items, spells, maps, zones, factions, creature types
TABLES = RECIPE_TABLES + tuple(t for t in world.TABLES if t not in RECIPE_TABLES)
EFFECT_CREATE_ITEM = 24
TRIGGER_ON_USE = 0
CHARGES_CONSUMED = -1  # the item is used up


def _Rows(path):
	with open(path, encoding="utf-8", newline="") as f:
		return list(csv.DictReader(f))


def _Int(value):
	try:
		return int(float(value))
	except (TypeError, ValueError):
		return 0


def Import(conn, folder, build):
	t = {name: _Rows(os.path.join(folder, name + ".csv")) for name in RECIPE_TABLES}

	creates = {}  # spell -> (item, count), lowest effect index wins
	for r in t["SpellEffect"]:
		if _Int(r["Effect"]) == EFFECT_CREATE_ITEM and _Int(r["EffectItemType"]) > 0 and _Int(r.get("DifficultyID")) == 0:
			spell = _Int(r["SpellID"])
			index = _Int(r["EffectIndex"])
			if spell not in creates or index < creates[spell][2]:
				creates[spell] = (_Int(r["EffectItemType"]), max(1, _Int(r["EffectBasePointsF"])), index)

	reagents = {}
	for r in t["SpellReagents"]:
		pairs = [(_Int(r[f"Reagent_{i}"]), _Int(r[f"ReagentCount_{i}"])) for i in range(8)]
		reagents[_Int(r["SpellID"])] = [(item, max(1, count)) for item, count in pairs if item > 0]

	skillOf = {}
	for r in t["SkillLineAbility"]:
		skillOf.setdefault(_Int(r["Spell"]), _Int(r["SkillLine"]))
	skills = [(_Int(r["ID"]), r["DisplayName_lang"]) for r in t["SkillLine"] if r["DisplayName_lang"]]

	effectItems = {}
	for r in t["ItemXItemEffect"]:
		effectItems.setdefault(_Int(r["ItemEffectID"]), []).append(_Int(r["ItemID"]))
	usedBy = {}  # spell -> items whose on-use (consuming) effect casts it
	for r in t["ItemEffect"]:
		if _Int(r["TriggerType"]) == TRIGGER_ON_USE and _Int(r["Charges"]) == CHARGES_CONSUMED:
			for item in effectItems.get(_Int(r["ID"]), ()):
				usedBy.setdefault(_Int(r["SpellID"]), []).append(item)

	useReagents = {}  # (item, reagent) -> (count, created item, created count) of its on-use spell
	for r in t["ItemEffect"]:
		if _Int(r["TriggerType"]) != TRIGGER_ON_USE:
			continue
		for item in effectItems.get(_Int(r["ID"]), ()):
			for reagent, n in reagents.get(_Int(r["SpellID"]), ()):
				if reagent != item:
					output = creates.get(_Int(r["SpellID"]), (0, 0, 0))
					useReagents[(item, reagent)] = (n, output[0], output[1])

	recipes, recipeReagents = [], []
	for spell, (output, count, _) in creates.items():
		inputs = reagents.get(spell, [])
		skill = skillOf.get(spell, 0)
		users = usedBy.get(spell, [])
		if skill:
			kind = "craft"
		elif users:
			kind = "use"
			if not inputs:
				inputs = [(users[0], 1)]
		else:
			continue  # class conjures, quest scripts: nothing to convert
		if not inputs or any(item == output for item, _ in inputs):
			continue
		recipes.append((spell, output, count, skill, kind))
		recipeReagents += [(spell, item, n) for item, n in inputs]

	with conn:
		conn.execute("DELETE FROM recipe")
		conn.execute("DELETE FROM recipe_reagent")
		conn.execute("DELETE FROM skill")
		conn.execute("DELETE FROM item_use_reagent")
		conn.executemany("INSERT INTO item_use_reagent VALUES (?,?,?,?,?)",
			[key + value for key, value in sorted(useReagents.items())])
		conn.executemany("INSERT INTO recipe VALUES (?,?,?,?,?)", recipes)
		conn.executemany("INSERT OR REPLACE INTO recipe_reagent VALUES (?,?,?)", recipeReagents)
		conn.executemany("INSERT OR REPLACE INTO skill VALUES (?,?)", skills)
		db.SetMeta(conn, "gamefiles.build", build)
		db.SetMeta(conn, "gamefiles.imported", db.Now())
	world.Import(conn, folder)
	crafts = sum(1 for r in recipes if r[4] == "craft")
	print(f"  imported {crafts:,} profession recipes and {len(recipes) - crafts:,} item conversions (build {build})")
	return len(recipes)


def Update(conn, cacheDir, force=False):
	"""Import the newest Forever build's tables when the build changed. Returns True if imported."""
	with db.RunLog(conn, "gamefiles") as log:
		_, builds = net.GetJson(BUILDS_URL)
		forever = builds.get(PRODUCT) or []
		if not forever:
			raise RuntimeError(f"wago.tools lists no '{PRODUCT}' builds")
		build = max(forever, key=lambda b: b["created_at"])["version"]
		haveData = (conn.execute("SELECT 1 FROM recipe LIMIT 1").fetchone() is not None
			and conn.execute("SELECT 1 FROM item_use_reagent LIMIT 1").fetchone() is not None
			and conn.execute("SELECT 1 FROM wow_table LIMIT 1").fetchone() is not None)
		folder = os.path.join(cacheDir, "gamefiles", build)
		missing = [t for t in TABLES if not os.path.exists(os.path.join(folder, t + ".csv"))]
		if build == db.GetMeta(conn, "gamefiles.build") and haveData and not missing and not force:
			log.status, log.note = "unchanged", f"build {build}"
			print(f"gamefiles: unchanged (build {build})")
			return False

		os.makedirs(folder, exist_ok=True)
		for table in TABLES:
			path = os.path.join(folder, table + ".csv")
			if os.path.exists(path) and not force:
				continue
			print(f"gamefiles: downloading {table} ({build})")
			_, _, body = net.Get(CSV_URL.format(table=table, build=build), timeout=300)
			with open(path + ".part", "wb") as f:
				f.write(body)
			os.replace(path + ".part", path)
		parent = os.path.join(cacheDir, "gamefiles")
		for old in os.listdir(parent):
			if old != build:
				for name in os.listdir(os.path.join(parent, old)):
					os.remove(os.path.join(parent, old, name))
				os.rmdir(os.path.join(parent, old))

		count = Import(conn, folder, build)
		log.note = f"build {build}: {count} recipes"
		return True
