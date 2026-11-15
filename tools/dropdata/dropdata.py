"""Drop data pipeline for the farming addon.

  python tools/dropdata/dropdata.py update        pull what changed, rebuild the Lua file if needed
  python tools/dropdata/dropdata.py watch         keep doing that on a schedule (Ctrl+C to stop)
  python tools/dropdata/dropdata.py status        what's in the database and when it was pulled
  python tools/dropdata/dropdata.py classic|gamefiles|everloot|build   run one step on its own

See tools/dropdata/README.md.
"""

import argparse
import os
import sys
import time
from datetime import datetime

import classic
import db
import everloot
import export
import gamefiles

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
DEFAULT_DB = os.path.join(HERE, "drops.sqlite")
DEFAULT_CACHE = os.path.join(HERE, "cache")
DEFAULT_OUT = os.path.join(REPO, "addons", "FarmPlanner", "Data", "Drops.lua")


def Stamp():
	return datetime.now().strftime("%Y-%m-%d %H:%M:%S")


def Update(conn, args, doClassic=True, doEverloot=True):
	"""One refresh. Each source is isolated: a failing one doesn't stop the other."""
	changed = False
	if doClassic:
		try:
			changed |= classic.Update(conn, args.cache, force=args.force)
		except Exception as err:  # noqa: BLE001 - report and carry on with the other source
			print(f"classic: FAILED: {err}")
		try:
			changed |= gamefiles.Update(conn, args.cache, force=args.force)
		except Exception as err:  # noqa: BLE001
			print(f"gamefiles: FAILED: {err}")
	if doEverloot:
		try:
			changed |= everloot.Update(conn, force=args.force)
		except Exception as err:  # noqa: BLE001
			print(f"everloot: FAILED: {err}")
	if changed:
		unknown, linked = everloot.LinkNames(conn)
		print(f"link: {linked} of {unknown} Forever-only NPCs matched to Classic ids by name")
	if changed or args.force or not os.path.exists(args.out):
		export.Build(conn, args.out, scope=args.scope, minChance=args.min_chance / 100, maxSources=args.max_sources)
	else:
		print("build: skipped, nothing changed")
	return changed


WATCH_LOCK = os.path.join(HERE, "watch.pid")


def Watch(conn, args):
	# The newest watcher owns the lock; an older one (say, still running old code after an
	# update) sees that on its next cycle and exits instead of overwriting the data file.
	me = str(os.getpid())
	with open(WATCH_LOCK, "w") as f:
		f.write(me)
	print(f"watching: Everloot every {args.interval // 60} min, CMaNGOS and game files every {args.classic_interval // 3600} h. Ctrl+C to stop.")
	nextClassic = 0
	while True:
		try:
			with open(WATCH_LOCK) as f:
				owner = f.read().strip()
		except OSError:
			owner = me
		if owner != me:
			print(f"[{Stamp()}] another watcher (pid {owner}) took over; stopping")
			return
		print(f"[{Stamp()}]")
		doClassic = time.time() >= nextClassic
		Update(conn, args, doClassic=doClassic)
		if doClassic:
			nextClassic = time.time() + args.classic_interval
		args.force = False
		time.sleep(args.interval)


def Status(conn):
	q = lambda sql: conn.execute(sql).fetchall()  # noqa: E731
	meta = dict(q("SELECT key, value FROM meta"))
	print("CMaNGOS classic-db")
	print(f"  file      {meta.get('classic.file', '-')}  (sha {str(meta.get('classic.sha', '-'))[:10]})")
	print(f"  imported  {meta.get('classic.imported', 'never')}")
	for kind, count in q("SELECT kind, COUNT(*) FROM classic_drop GROUP BY kind ORDER BY 2 DESC"):
		print(f"  {kind:<10} {count:>9,} rows")
	print("Forever game files (wago.tools)")
	print(f"  build     {meta.get('gamefiles.build', 'never')}   imported {meta.get('gamefiles.imported', 'never')}")
	for kind, count in q("SELECT kind, COUNT(*) FROM recipe GROUP BY kind ORDER BY kind"):
		print(f"  {kind:<10} {count:>9,} recipes")
	print("Everloot")
	print(f"  dataAsOf  {meta.get('everloot.dataAsOf', 'never')}   pulled {meta.get('everloot.pulled', 'never')}")
	print(f"  site      {meta.get('everloot.uploads', '?')} uploads, {meta.get('everloot.lootWindows', '?')} loot windows")
	(rates, items, sources), = q("SELECT COUNT(*), COUNT(DISTINCT item_id), COUNT(DISTINCT kind || source_id) FROM everloot_drop")
	print(f"  rates     {rates:,} for {items:,} items from {sources:,} sources")
	(hist,), = q("SELECT COUNT(*) FROM everloot_history")
	print(f"  history   {hist:,} changes recorded")
	print(f"  aliases   {q('SELECT COUNT(DISTINCT forever_id) FROM npc_alias')[0][0]} Forever NPC ids linked by name")
	print("Last runs")
	for source, started, status, note in q("SELECT source, started, status, note FROM run_log ORDER BY id DESC LIMIT 8"):
		print(f"  {started}  {source:<9} {status or 'running':<9} {note or ''}")


def Main(argv=None):
	parser = argparse.ArgumentParser(description="Drop data pipeline (CMaNGOS + Everloot -> SQLite -> addon Lua).")
	parser.add_argument("command", choices=["update", "watch", "status", "classic", "gamefiles", "everloot", "build"])
	parser.add_argument("--db", default=DEFAULT_DB, help="SQLite file (default: tools/dropdata/drops.sqlite)")
	parser.add_argument("--cache", default=DEFAULT_CACHE, help="download cache folder")
	parser.add_argument("--out", default=DEFAULT_OUT, help="Lua file to write")
	parser.add_argument("--scope", choices=["reagents", "all"], default="reagents",
		help="items to export: reagents and trade goods (plus anything Everloot measured), or every item")
	parser.add_argument("--min-chance", type=float, default=0.2, help="lowest Classic chance to export, in percent")
	parser.add_argument("--max-sources", type=int, default=100, help="most Classic sources kept per item")
	parser.add_argument("--force", action="store_true", help="ignore change detection and re-import/rebuild")
	parser.add_argument("--interval", type=int, default=1800, help="watch: seconds between Everloot checks")
	parser.add_argument("--classic-interval", type=int, default=86400, help="watch: seconds between CMaNGOS and game file checks")
	args = parser.parse_args(argv)

	conn = db.Open(args.db)
	try:
		if args.command == "update":
			Update(conn, args)
		elif args.command == "watch":
			Watch(conn, args)
		elif args.command == "status":
			Status(conn)
		elif args.command == "classic":
			classic.Update(conn, args.cache, force=args.force)
		elif args.command == "gamefiles":
			gamefiles.Update(conn, args.cache, force=args.force)
		elif args.command == "everloot":
			everloot.Update(conn, force=args.force)
			everloot.LinkNames(conn)
		elif args.command == "build":
			export.Build(conn, args.out, scope=args.scope, minChance=args.min_chance / 100, maxSources=args.max_sources)
	except KeyboardInterrupt:
		print("stopped")
	finally:
		conn.close()


if __name__ == "__main__":
	sys.exit(Main())
