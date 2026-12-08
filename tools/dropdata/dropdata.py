"""Drop data pipeline for the farming addon.

  python tools/dropdata/dropdata.py update        pull what changed, rebuild the Lua file if needed
  python tools/dropdata/dropdata.py watch         keep doing that on a schedule (Ctrl+C to stop)
  python tools/dropdata/dropdata.py watch --deploy   ...and deploy each addon whose data changed to the game
  python tools/dropdata/dropdata.py status        what's in the database and when it was pulled
  python tools/dropdata/dropdata.py classic|gamefiles|questie|everloot|build   run one step on its own
  python tools/dropdata/dropdata.py verify        decode WorldGazetteer records back and compare them to the database
  python tools/dropdata/dropdata.py missing       quests no source gives a starter, to triage into overrides.py

See tools/dropdata/README.md.
"""

import argparse
import hashlib
import os
import subprocess
import sys
import time
from datetime import datetime

import classic
import db
import everloot
import export
import worldgazetteer
import gamefiles
import questie

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
DEFAULT_DB = os.path.join(HERE, "drops.sqlite")
DEFAULT_CACHE = os.path.join(HERE, "cache")
DEFAULT_OUT = os.path.join(REPO, "addons", "ResourceSurvey", "Data", "Drops.lua")
WORLDGAZETTEER_DATA = os.path.join(REPO, "addons", "WorldGazetteer_Data")
WORLDGAZETTEER_RATES = os.path.join(REPO, "addons", "WorldGazetteer", "Data", "Rates.lua")
GILTEDGE_MAPNPCS = os.path.join(REPO, "addons", "GiltEdge", "Data", "MapNPCs.lua")
GILTEDGE_BOOKS = os.path.join(REPO, "addons", "GiltEdge", "Data", "LibraryBooks.lua")
QCART_DUNGEONS = os.path.join(REPO, "addons", "QuestCartography", "Data", "Dungeons.lua")
QCART_TRANSPORTS = os.path.join(REPO, "addons", "QuestCartography", "Data", "Transports.lua")


def Stamp():
	return datetime.now().strftime("%Y-%m-%d %H:%M:%S")


def _FileHash(path):
	try:
		with open(path, "rb") as f:
			return hashlib.sha1(f.read()).hexdigest()
	except OSError:
		return None


def Build(conn, args, worldChanged=True):
	"""worldChanged False: only Everloot changed, so WorldGazetteer's big TOC stays as it is.
	Returns the names of the addons whose data files changed on disk."""
	outputs = {}  # path -> addon folder name
	if args.target in ("resourcesurvey", "all"):
		outputs[args.out] = "ResourceSurvey"
	if args.target in ("worldgazetteer", "all"):
		outputs[WORLDGAZETTEER_RATES] = "WorldGazetteer"
		outputs[os.path.join(WORLDGAZETTEER_DATA, "WorldGazetteer_Data.toc")] = "WorldGazetteer_Data"
		outputs[GILTEDGE_MAPNPCS] = "GiltEdge"
		outputs[GILTEDGE_BOOKS] = "GiltEdge"
		outputs[QCART_DUNGEONS] = "QuestCartography"
		outputs[QCART_TRANSPORTS] = "QuestCartography"
	before = {path: _FileHash(path) for path in outputs}
	if args.target in ("resourcesurvey", "all"):
		export.Build(conn, args.out, scope=args.scope, minChance=args.min_chance / 100, maxSources=args.max_sources)
	if args.target in ("worldgazetteer", "all"):
		worldgazetteer.Build(conn, WORLDGAZETTEER_DATA, WORLDGAZETTEER_RATES, ratesOnly=not worldChanged, mapNpcsPath=GILTEDGE_MAPNPCS,
			libraryBooksPath=GILTEDGE_BOOKS, travelPaths=(QCART_DUNGEONS, QCART_TRANSPORTS))
	changed = []
	for path, name in outputs.items():
		if _FileHash(path) != before[path] and name not in changed:
			changed.append(name)
	return changed


DEPLOY_SCRIPT = os.path.join(REPO, "scripts", "Deploy-Addon.ps1")


def Deploy(names):
	"""Run Deploy-Addon.ps1 for each addon. A failure is reported, never raised, so watch keeps going."""
	if not names:
		print("deploy: nothing changed, skipped")
		return
	for name in names:
		try:
			result = subprocess.run(
				["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", DEPLOY_SCRIPT, "-Name", name],
				cwd=REPO, capture_output=True, text=True, timeout=600)
		except (OSError, subprocess.SubprocessError) as err:
			print(f"deploy: {name} FAILED: {err}")
			continue
		output = (result.stdout + result.stderr).strip()
		if result.returncode == 0:
			print(f"deploy: {output.splitlines()[-1] if output else name}")
		else:
			print(f"deploy: {name} FAILED (exit {result.returncode}): {output}")
	if "WorldGazetteer_Data" in names:
		print("deploy: WorldGazetteer_Data's TOC changed - restart the game client (a /reload won't load it)")
	else:
		print("deploy: /reload in game to load the new data")


def Update(conn, args, doClassic=True, doEverloot=True):
	"""One refresh. Each source is isolated: a failing one doesn't stop the other."""
	changed = worldChanged = False
	if doClassic:
		try:
			worldChanged |= classic.Update(conn, args.cache, force=args.force)
		except Exception as err:  # noqa: BLE001 - report and carry on with the other source
			print(f"classic: FAILED: {err}")
		try:
			worldChanged |= gamefiles.Update(conn, args.cache, force=args.force)
		except Exception as err:  # noqa: BLE001
			print(f"gamefiles: FAILED: {err}")
		try:
			worldChanged |= questie.Update(conn, force=args.force)
		except Exception as err:  # noqa: BLE001
			print(f"questie: FAILED: {err}")
	changed = worldChanged
	if doEverloot:
		try:
			changed |= everloot.Update(conn, force=args.force)
		except Exception as err:  # noqa: BLE001
			print(f"everloot: FAILED: {err}")
	if changed:
		unknown, linked = everloot.LinkNames(conn)
		print(f"link: {linked} of {unknown} Forever-only NPCs matched to Classic ids by name")
	if changed or args.force or not os.path.exists(args.out):
		built = Build(conn, args, worldChanged=worldChanged or args.force or not os.path.exists(os.path.join(WORLDGAZETTEER_DATA, "WorldGazetteer_Data.toc")))
		if args.deploy:
			Deploy(built)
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
	print(f"watching: Everloot every {args.interval // 60} min, CMaNGOS and game files every {args.classic_interval // 3600} h"
		+ (", deploying changed addons to the game" if args.deploy else "") + ". Ctrl+C to stop.")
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
	print("QuestieDB (Forever build, from $WOW_ADDONS)")
	print(f"  commit    {str(meta.get('questie.commit', '-'))[:10]}   imported {meta.get('questie.imported', 'never')}")
	for entity, count in q("SELECT entity, COUNT(*) FROM questie GROUP BY entity ORDER BY entity"):
		print(f"  {entity:<10} {count:>9,}")
	print("WorldGazetteer world tables")
	for table in ("classic_quest", "classic_quest_relation", "classic_spawn", "classic_vendor", "classic_trainer", "classic_kill_rep"):
		print(f"  {table:<24} {q(f'SELECT COUNT(*) FROM {table}')[0][0]:>9,}")
	print(f"  {'wow_table':<24} {q('SELECT COUNT(*) FROM wow_table')[0][0]:>9,}  ({meta.get('world.imported', 'never')})")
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
	parser.add_argument("command", choices=["update", "watch", "status", "classic", "gamefiles", "questie", "everloot", "build", "verify", "missing"])
	parser.add_argument("--db", default=DEFAULT_DB, help="SQLite file (default: tools/dropdata/drops.sqlite)")
	parser.add_argument("--cache", default=DEFAULT_CACHE, help="download cache folder")
	parser.add_argument("--out", default=DEFAULT_OUT, help="Lua file to write")
	parser.add_argument("--target", choices=["resourcesurvey", "worldgazetteer", "all"], default="all",
		help="which addon's data files to write (default: all)")
	parser.add_argument("--scope", choices=["reagents", "all"], default="reagents",
		help="items to export: reagents and trade goods (plus anything Everloot measured), or every item")
	parser.add_argument("--min-chance", type=float, default=0.2, help="lowest Classic chance to export, in percent")
	parser.add_argument("--max-sources", type=int, default=100, help="most Classic sources kept per item")
	parser.add_argument("--force", action="store_true", help="ignore change detection and re-import/rebuild")
	parser.add_argument("--interval", type=int, default=1800, help="watch: seconds between Everloot checks")
	parser.add_argument("--classic-interval", type=int, default=86400, help="watch: seconds between CMaNGOS and game file checks")
	parser.add_argument("--deploy", action="store_true",
		help="update/watch/build: after a rebuild, run scripts/Deploy-Addon.ps1 for each addon whose data changed")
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
		elif args.command == "questie":
			questie.Update(conn, force=args.force)
		elif args.command == "everloot":
			everloot.Update(conn, force=args.force)
			everloot.LinkNames(conn)
		elif args.command == "build":
			built = Build(conn, args)
			if args.deploy:
				Deploy(built)
		elif args.command == "missing":
			worldgazetteer.Missing(conn)
		elif args.command == "verify":
			return 0 if worldgazetteer.Verify(conn, WORLDGAZETTEER_DATA) else 1
	except KeyboardInterrupt:
		print("stopped")
	finally:
		conn.close()


if __name__ == "__main__":
	sys.exit(Main())
