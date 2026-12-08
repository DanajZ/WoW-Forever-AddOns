"""Forever's own game tables for WorldGazetteer (DB2 exports on wago.tools, downloaded by gamefiles.py).

Stores the columns WorldGazetteer needs, one JSON row per entry, in wow_table(tbl, id, data).
Only non-empty values are kept; numbers are ints or floats, text stays text.
Game data is Blizzard's (read from the public client), not under any open licence.
"""

import csv
import json
import os

import db

# table -> columns kept (the ID column is the key)
COLUMNS = {
	"ItemSparse": (
		"Display_lang", "Description_lang", "OverallQualityID", "ItemLevel", "RequiredLevel", "InventoryType", "Bonding",
		"ItemSet", "BuyPrice", "SellPrice", "Stackable", "MaxCount", "AllowableClass", "AllowableRace_0", "RequiredSkill",
		"RequiredSkillRank", "StartQuestID", "ContainerSlots", "RequiredPVPRank", "Flags_0", "LockID", "PageID",
	) + tuple(f"StatModifier_bonusStat_{i}" for i in range(10)),
	"Item": ("ClassID", "SubclassID", "InventoryType", "IconFileDataID"),
	"ItemSet": ("Name_lang",) + tuple(f"ItemID_{i}" for i in range(17)),
	"SpellName": ("Name_lang",),
	"Spell": ("NameSubtext_lang", "Description_lang"),
	"UiMap": ("Name_lang", "ParentUiMapID", "Type", "Flags"),
	"UiMapAssignment": ("UiMapID", "MapID", "AreaID", "OrderIndex", "UiMin_0", "UiMin_1", "UiMax_0", "UiMax_1",
		"Region_0", "Region_1", "Region_3", "Region_4"),
	"AreaTable": ("ZoneName", "AreaName_lang", "ContinentID", "ParentAreaID", "ExplorationLevel", "FactionGroupMask"),
	"Map": ("MapName_lang", "Directory", "InstanceType", "MapType", "AreaTableID", "MaxPlayers", "ExpansionID"),
	"Faction": ("Name_lang", "Description_lang", "ParentFactionID", "ReputationIndex", "ReputationRaceMasks0_0",
		"ReputationRaceMasks0_1"),
	"FactionTemplate": ("Faction", "Flags", "FactionGroup", "FriendGroup", "EnemyGroup")
		+ tuple(f"Enemies_{i}" for i in range(8)) + tuple(f"Friend_{i}" for i in range(8)),
	"Lock": tuple(f"{c}_{i}" for c in ("Type", "_Index", "Skill") for i in range(8)),
	"CreatureType": ("Name_lang",),
	"CreatureFamily": ("Name_lang",),
	"ChrRaces": ("Name_lang", "PlayableRaceBit", "Alliance", "FactionID"),
	"ChrClasses": ("Name_lang", "Filename"),
	"TaxiPathNode": ("PathID", "NodeIndex", "ContinentID", "Loc_0", "Loc_1", "Loc_2", "Delay"),
	"AreaPOI": ("Name_lang", "Description_lang", "ContinentID", "Pos_0", "Pos_1", "Flags"),
}
TABLES = tuple(COLUMNS)


def _Value(text):
	if text is None or text == "":
		return None
	try:
		number = float(text)
	except ValueError:
		return text
	return int(number) if number.is_integer() else number


def Import(conn, folder):
	rows = []
	for table, columns in COLUMNS.items():
		path = os.path.join(folder, table + ".csv")
		if not os.path.exists(path):
			print(f"  world: {table}.csv missing, skipped")
			continue
		with open(path, encoding="utf-8", newline="") as f:
			for r in csv.DictReader(f):
				key = _Value(r.get("ID"))
				if not isinstance(key, int):
					continue
				data = {}
				for col in columns:
					value = _Value(r.get(col))
					if value not in (None, 0):
						data[col] = value
				rows.append((table, key, json.dumps(data, separators=(",", ":"), ensure_ascii=False)))
	with conn:
		conn.execute("DELETE FROM wow_table")
		conn.executemany("INSERT OR REPLACE INTO wow_table VALUES (?,?,?)", rows)
		db.SetMeta(conn, "world.imported", db.Now())
	print(f"  world: {len(rows):,} rows from {len(COLUMNS)} tables")
	return len(rows)


def Load(conn, table):
	"""{id: data dict} for one table."""
	return {i: json.loads(d) for i, d in conn.execute("SELECT id, data FROM wow_table WHERE tbl = ?", (table,))}
