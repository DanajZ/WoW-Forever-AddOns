"""SQLite storage for the drop data pipeline.

One file (drops.sqlite next to this script by default). Every source writes
its own tables, so a refresh of one never touches another:

  classic_*    CMaNGOS classic-db: loot tables resolved to per-source chances
  everloot_*   Everloot: observed Forever drop rates, plus a change history
  npc_alias    Forever NPC ids mapped to Classic ids by name
  recipe*      Forever game files: profession recipes and item conversions
  skill        profession names
  meta         per-source state used for change detection (ETags, dataAsOf, ...)
  run_log      one row per pull, for `status`
"""

import sqlite3
from datetime import datetime, timezone

SCHEMA = """
CREATE TABLE IF NOT EXISTS meta (
	key   TEXT PRIMARY KEY,
	value TEXT
);

CREATE TABLE IF NOT EXISTS item (
	id             INTEGER PRIMARY KEY,
	name           TEXT,
	quality        INTEGER,
	class          INTEGER,
	subclass       INTEGER,
	item_level     INTEGER,
	required_level INTEGER
);

CREATE TABLE IF NOT EXISTS creature (
	id        INTEGER PRIMARY KEY,
	name      TEXT,
	subname   TEXT,
	min_level INTEGER,
	max_level INTEGER,
	rank      INTEGER,
	spawns    INTEGER
);

CREATE TABLE IF NOT EXISTS object (
	id     INTEGER PRIMARY KEY,
	name   TEXT,
	type   INTEGER,
	spawns INTEGER
);

-- kind: kill | skin | pickpocket | object | item (container) | fishing (source_id = area id)
-- chance: probability (0..1) that the item is in one loot window from the source
CREATE TABLE IF NOT EXISTS classic_drop (
	kind      TEXT    NOT NULL,
	source_id INTEGER NOT NULL,
	item_id   INTEGER NOT NULL,
	chance    REAL    NOT NULL,
	avg_count REAL    NOT NULL,
	quest     INTEGER NOT NULL,
	PRIMARY KEY (kind, source_id, item_id)
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS classic_drop_item ON classic_drop (item_id);

-- kind: kill | object. loots = loot windows opened on the source, drops = windows with the item
CREATE TABLE IF NOT EXISTS everloot_drop (
	kind        TEXT    NOT NULL,
	source_id   INTEGER NOT NULL,
	item_id     INTEGER NOT NULL,
	loots       INTEGER NOT NULL,
	drops       INTEGER NOT NULL,
	players     INTEGER NOT NULL,
	source_name TEXT,
	first_seen  TEXT    NOT NULL,
	updated     TEXT    NOT NULL,
	PRIMARY KEY (kind, source_id, item_id)
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS everloot_drop_item ON everloot_drop (item_id);

-- one row per change of a rate (or its removal: loots = drops = players = -1)
CREATE TABLE IF NOT EXISTS everloot_history (
	kind      TEXT    NOT NULL,
	source_id INTEGER NOT NULL,
	item_id   INTEGER NOT NULL,
	as_of     TEXT    NOT NULL,
	loots     INTEGER NOT NULL,
	drops     INTEGER NOT NULL,
	players   INTEGER NOT NULL,
	PRIMARY KEY (kind, source_id, item_id, as_of)
) WITHOUT ROWID;

CREATE TABLE IF NOT EXISTS npc_alias (
	forever_id INTEGER NOT NULL,
	classic_id INTEGER NOT NULL,
	method     TEXT    NOT NULL,
	PRIMARY KEY (forever_id, classic_id)
) WITHOUT ROWID;

-- Forever game files (gamefiles.py). kind: craft (profession recipe) | use (item on-use conversion)
CREATE TABLE IF NOT EXISTS recipe (
	spell_id     INTEGER PRIMARY KEY,
	output_item  INTEGER NOT NULL,
	output_count INTEGER NOT NULL,
	skill_id     INTEGER NOT NULL,
	kind         TEXT    NOT NULL
);
CREATE INDEX IF NOT EXISTS recipe_output ON recipe (output_item);

CREATE TABLE IF NOT EXISTS recipe_reagent (
	spell_id INTEGER NOT NULL,
	item_id  INTEGER NOT NULL,
	count    INTEGER NOT NULL,
	PRIMARY KEY (spell_id, item_id)
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS recipe_reagent_item ON recipe_reagent (item_id);

-- What an item's use spell takes besides the item itself (Skeleton Key Mold: 2 Thorium Bar), and
-- what it creates (output 0: nothing)
CREATE TABLE IF NOT EXISTS item_use_reagent (
	item_id    INTEGER NOT NULL,
	reagent_id INTEGER NOT NULL,
	count      INTEGER NOT NULL,
	output     INTEGER NOT NULL,
	output_count INTEGER NOT NULL,
	PRIMARY KEY (item_id, reagent_id)
) WITHOUT ROWID;

CREATE TABLE IF NOT EXISTS skill (
	id   INTEGER PRIMARY KEY,
	name TEXT
);

-- ---------------------------------------------------------------------------
-- WorldGazetteer world data (classic.py, world.py, questie.py). Wide rows are kept as JSON:
-- the exporter reads them whole, and nothing queries inside them.
-- ---------------------------------------------------------------------------

-- CMaNGOS: extra creature_template columns, one row per creature
CREATE TABLE IF NOT EXISTS classic_creature_ext (
	id   INTEGER PRIMARY KEY,
	data TEXT NOT NULL   -- {type, family, faction, npcFlags, hmin, hmax, goldMin, goldMax, vendorTemplate, trainerTemplate}
);

-- CMaNGOS spawn points. kind: c creature | o object; map is the world map id, x/y world coordinates
CREATE TABLE IF NOT EXISTS classic_spawn (
	kind TEXT    NOT NULL,
	id   INTEGER NOT NULL,
	map  INTEGER NOT NULL,
	x    REAL    NOT NULL,
	y    REAL    NOT NULL
);
CREATE INDEX IF NOT EXISTS classic_spawn_id ON classic_spawn (kind, id);

-- CMaNGOS: gameobject lock ids (chests, herbs, ore: data0 of type 3), one row per object with one
CREATE TABLE IF NOT EXISTS classic_object_lock (
	id   INTEGER PRIMARY KEY,
	lock INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS classic_quest (
	id   INTEGER PRIMARY KEY,
	data TEXT NOT NULL   -- quest_template fields used by the exporter, see classic.QUEST_FIELDS
);

-- role: start | end. kind: c creature | o object | i item (item starts a quest)
CREATE TABLE IF NOT EXISTS classic_quest_relation (
	kind     TEXT    NOT NULL,
	source   INTEGER NOT NULL,
	quest    INTEGER NOT NULL,
	role     TEXT    NOT NULL,
	PRIMARY KEY (kind, source, quest, role)
) WITHOUT ROWID;

CREATE TABLE IF NOT EXISTS classic_vendor (
	npc       INTEGER NOT NULL,
	item      INTEGER NOT NULL,
	max_count INTEGER NOT NULL,
	PRIMARY KEY (npc, item)
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS classic_vendor_item ON classic_vendor (item);

-- spell: the spell learned (teaching spells resolved through spell_template)
CREATE TABLE IF NOT EXISTS classic_trainer (
	npc         INTEGER NOT NULL,
	spell       INTEGER NOT NULL,
	cost        INTEGER NOT NULL,
	req_skill   INTEGER NOT NULL,
	req_value   INTEGER NOT NULL,
	req_level   INTEGER NOT NULL,
	PRIMARY KEY (npc, spell)
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS classic_trainer_spell ON classic_trainer (spell);

CREATE TABLE IF NOT EXISTS classic_kill_rep (
	npc          INTEGER NOT NULL,
	faction      INTEGER NOT NULL,
	value        INTEGER NOT NULL,
	max_standing INTEGER NOT NULL,
	PRIMARY KEY (npc, faction)
) WITHOUT ROWID;

-- Forever game files (world.py): one JSON row per entry of each DB2 table it reads
CREATE TABLE IF NOT EXISTS wow_table (
	tbl  TEXT    NOT NULL,
	id   INTEGER NOT NULL,
	data TEXT    NOT NULL,
	PRIMARY KEY (tbl, id)
) WITHOUT ROWID;

-- QuestieDB (Forever build), decoded from its TOC: entity Npc | Object | Item | Quest, data = {fieldName: value}
CREATE TABLE IF NOT EXISTS questie (
	entity TEXT    NOT NULL,
	id     INTEGER NOT NULL,
	data   TEXT    NOT NULL,
	PRIMARY KEY (entity, id)
) WITHOUT ROWID;

CREATE TABLE IF NOT EXISTS run_log (
	id       INTEGER PRIMARY KEY,
	source   TEXT,
	started  TEXT,
	finished TEXT,
	status   TEXT,
	note     TEXT
);
"""


def Now():
	return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def Open(path):
	conn = sqlite3.connect(path)
	conn.execute("PRAGMA journal_mode=WAL")
	conn.execute("PRAGMA synchronous=NORMAL")
	conn.executescript(SCHEMA)
	return conn


def GetMeta(conn, key, default=None):
	row = conn.execute("SELECT value FROM meta WHERE key = ?", (key,)).fetchone()
	return row[0] if row else default


def SetMeta(conn, key, value):
	conn.execute(
		"INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
		(key, None if value is None else str(value)),
	)


class RunLog:
	"""Context manager that records one pull in run_log, with its outcome."""

	def __init__(self, conn, source):
		self.conn = conn
		self.source = source
		self.status = "ok"
		self.note = ""

	def __enter__(self):
		cur = self.conn.execute("INSERT INTO run_log (source, started) VALUES (?, ?)", (self.source, Now()))
		self.id = cur.lastrowid
		self.conn.commit()
		return self

	def __exit__(self, excType, exc, tb):
		if exc is not None:
			self.status, self.note = "error", f"{excType.__name__}: {exc}"
		self.conn.execute(
			"UPDATE run_log SET finished = ?, status = ?, note = ? WHERE id = ?",
			(Now(), self.status, self.note, self.id),
		)
		self.conn.commit()
		return False
