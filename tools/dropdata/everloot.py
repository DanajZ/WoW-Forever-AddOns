"""Observed Forever drop rates from the Everloot API (/api/rollups/drops).

Change detection: the snapshot behind the API is rebuilt about every ten
minutes and stamped with `dataAsOf`. A pull whose dataAsOf matches the last
import stops after the first page. Otherwise rows are diffed against the
database: new and changed rates are written, and each change goes into
everloot_history, so you can see how a rate moved over time.

Data: Everloot, CC BY-SA 4.0. The credit line must travel with the data.
"""

import os
import urllib.parse

import db
import net

BASE = "https://everloot.app"
DROPS = BASE + "/api/rollups/drops"
CREDIT = "Data from Everloot (https://everloot.app), CC BY-SA 4.0."


def _Fetch(key):
	"""All pages of one snapshot. Retries once if the snapshot changes mid-pull."""
	headers = {"Authorization": f"Bearer {key}"} if key else {}
	limit = 5000 if key else 500
	for _ in range(2):
		url = DROPS + "?" + urllib.parse.urlencode({"limit": limit, "offset": 0})
		rows, first = [], None
		while url:
			_, body = net.GetJson(url, headers)
			if body.get("unreachable"):
				raise RuntimeError("Everloot reports its storage unreachable; keeping the current data")
			if first is None:
				first = body
			elif body.get("dataAsOf") != first.get("dataAsOf"):
				break  # snapshot rebuilt between pages: start over
			rows.extend(body.get("rates", []))
			url = body.get("next")
		else:
			return first, rows
	raise RuntimeError("Everloot snapshot kept changing during the pull")


def _Key(rate):
	if "sourceNpcId" in rate:
		return ("kill", rate["sourceNpcId"], rate["itemId"])
	return ("object", rate["sourceObjectId"], rate["itemId"])


def Update(conn, force=False):
	"""Pull the drop rates. Returns True when anything changed."""
	key = os.environ.get("EVERLOOT_API_KEY") or None
	with db.RunLog(conn, "everloot") as log:
		first, rows = _Fetch(key)
		asOf = first.get("dataAsOf")
		if asOf and asOf == db.GetMeta(conn, "everloot.dataAsOf") and not force:
			log.status, log.note = "unchanged", f"dataAsOf {asOf}"
			print(f"everloot: unchanged (dataAsOf {asOf})")
			return False

		now = db.Now()
		stamp = asOf or now
		existing = {
			(k, s, i): (loots, drops, players)
			for k, s, i, loots, drops, players in conn.execute(
				"SELECT kind, source_id, item_id, loots, drops, players FROM everloot_drop")
		}
		seen = set()
		added = changed = 0
		with conn:
			for rate in rows:
				k = _Key(rate)
				seen.add(k)
				values = (rate["kills"], rate["drops"], rate["reporters"])
				old = existing.get(k)
				if old == values:
					continue
				if old is None:
					added += 1
				else:
					changed += 1
				conn.execute(
					"""INSERT INTO everloot_drop VALUES (?,?,?,?,?,?,?,?,?)
					ON CONFLICT(kind, source_id, item_id) DO UPDATE SET
						loots = excluded.loots, drops = excluded.drops, players = excluded.players,
						source_name = COALESCE(excluded.source_name, everloot_drop.source_name),
						updated = excluded.updated""",
					(*k, *values, rate.get("sourceName"), now, now),
				)
				conn.execute("INSERT OR REPLACE INTO everloot_history VALUES (?,?,?,?,?,?,?)", (*k, stamp, *values))
			removed = [k for k in existing if k not in seen]
			for k in removed:
				conn.execute("DELETE FROM everloot_drop WHERE kind = ? AND source_id = ? AND item_id = ?", k)
				conn.execute("INSERT OR REPLACE INTO everloot_history VALUES (?,?,?,?,?,?,?)", (*k, stamp, -1, -1, -1))
			stats = first.get("stats") or {}
			db.SetMeta(conn, "everloot.dataAsOf", asOf)
			db.SetMeta(conn, "everloot.pulled", now)
			db.SetMeta(conn, "everloot.uploads", stats.get("uploads"))
			db.SetMeta(conn, "everloot.lootWindows", stats.get("lootWindows"))
			db.SetMeta(conn, "everloot.queued", first.get("queued"))

		log.note = f"dataAsOf {asOf}: {len(rows)} rates, +{added} ~{changed} -{len(removed)}"
		print(f"everloot: {len(rows):,} rates (new {added}, changed {changed}, removed {len(removed)}), dataAsOf {asOf}")
		return bool(added or changed or removed)


def LinkNames(conn):
	"""Map Forever-only NPC ids to Classic ids with the same name (only spawned Classic NPCs)."""
	rows = conn.execute(
		"""SELECT DISTINCT e.source_id, e.source_name FROM everloot_drop e
		WHERE e.kind = 'kill' AND e.source_name IS NOT NULL
			AND NOT EXISTS (SELECT 1 FROM creature c WHERE c.id = e.source_id AND c.spawns > 0)"""
	).fetchall()
	links = []
	for foreverId, name in rows:
		for (classicId,) in conn.execute(
			"SELECT id FROM creature WHERE name = ? COLLATE NOCASE AND spawns > 0", (name,)
		):
			links.append((foreverId, classicId, "name"))
	with conn:
		conn.execute("DELETE FROM npc_alias WHERE method = 'name'")
		conn.executemany("INSERT OR IGNORE INTO npc_alias VALUES (?,?,?)", links)
	return len(rows), len({f for f, _, _ in links})
