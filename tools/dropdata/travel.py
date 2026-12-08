"""Exporter for QuestCartography's travel data: dungeon entrances and transports.

  addons/QuestCartography/Data/Dungeons.lua    ns.DUNGEONS
      [instanceMapID] = { name, { uiMapID, x, y }, ... more entrances }   x/y in percent of that map
      Entrances from QuestieDB's Forever dungeon table (support/Forever/Zones/dungeons.lua, read from the
      installed addon; Forever uses its Classic rules, so the base table without later-expansion fixes),
      matched to the client's instance maps by the instance's zone (Context.instanceArea, Map.AreaTableID)
      or else by name. Entries with the same name (Dire Maul's wings, Stratholme's two gates) add their
      entrances to the instance. Battlegrounds are left out.
  addons/QuestCartography/Data/Transports.lua  ns.TRANSPORTS
      { kind, faction, time, a = { uiMapID, x, y, name }, b = { ... } }
      Boats and zeppelins are the client's transport paths (TaxiPathNode): the paths that stop and wait at
      two or more docks. Each dock is placed on its zone map with the same conversion as every spawn.
      name: the nearest town (AreaPOI), else the nearest named place, else the zone.
      kind: a boat touches the sea somewhere on its route (SEA_LEVEL); anything that never does flies.
      faction: a boat between two neutral ports is for everyone; else the side that owns a dock's zone
      (AreaTable.FactionGroupMask); else boats are Alliance and airships Horde (PATH_FACTION overrides).
      time: one ride plus the average wait for the next departure (half a loop), from the path's length at
      the speed measured on the classic transports (TRANSPORT_SPEED). A jump of more than TELEPORT yards
      between two path points is where the transport is moved across the map, so it takes no time.
      The Deeprun Tram's two ends come from QuestieDB's dungeon table too.

Output is sorted and rounded, so rebuilding unchanged data writes an identical file.
"""

import math
import os
import re
from collections import defaultdict

import questie
import world

# Yards per second. Measured once: path length (TaxiPathNode) over the round-trip time CMaNGOS gives
# the eight classic transports (`transports.period`, less the waits): 22.0-25.3, median 23.
TRANSPORT_SPEED = 23.0
# Boats sail at z ~ 0; zeppelins never come below ~50 on Kalimdor and the Eastern Kingdoms.
SEA_LEVEL = 15.0
TELEPORT = 2000.0
# Dock names: a town or city (AreaPOI flags) within TOWN_RADIUS, a city counting as CITY_BONUS times
# nearer (the Undercity tower stands between Brill and the city); else any named place within PLACE_RADIUS.
TOWN_FLAGS, CITY_FLAGS = {5}, {29}
PLACE_FLAGS = {4, 0}
TOWN_RADIUS, PLACE_RADIUS, CITY_BONUS = 700.0, 400.0, 0.8
# A POI with another one this close is a shop sign in a city (Dalaran's "First to Your Aid"), not a place.
SHOP_RADIUS = 40.0
ALLIANCE_MASK, HORDE_MASK = 2, 4
# Our own names for docks no AreaPOI names well: (TaxiPath ID, node index) -> name.
DOCK_NAMES = {
	(293, 5): "Rut'theran Village",  # Teldrassil's dock; the village has no map label
	(11398, 13): "Dalaran",  # the airship's tower among Dalaran's shops
}
# Our own calls where the zones don't settle the side: TaxiPath ID -> faction (None: everyone).
# Unverified; check in-game and correct here.
PATH_FACTION = {
	11398: "Alliance",  # Dalaran - Zephras Isle; the Horde's airship leaves from Thunder Bluff
}
# Ports both factions can use: a boat between two of them is open to everyone. Our own call: goblin
# towns and Forever's neutral routes.
NEUTRAL_PORTS = {"Booty Bay", "Ratchet", "Tanaris", "Riverglades"}
# The tram between Stormwind and Ironforge: a short ride with a car every minute or so (our estimate).
TRAM_TIME = 90
TRAM_NAME = "Deeprun Tram"


def _Lua(s):
	return '"' + str(s).replace("\\", "\\\\").replace('"', '\\"') + '"'


def _Write(path, lines, label, summary):
	text = "\n".join(lines) + "\n"
	os.makedirs(os.path.dirname(path), exist_ok=True)
	old = None
	if os.path.exists(path):
		with open(path, encoding="utf-8") as f:
			old = f.read()
	if old != text:
		with open(path, "w", encoding="utf-8", newline="\n") as f:
			f.write(text)
	print(f"travel: {path} ({label}): {summary}")


# ------------------------------------------------------------------ QuestieDB dungeons

ENTRY_RE = re.compile(r'^\s*\[(\d+)\]\s*=\s*\{"((?:[^"\\]|\\.)*)"(.*)$')
POINT_RE = re.compile(r"\{\s*(\d+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)\s*\}")


def _QuestieDungeons():
	"""{areaID: (name, [(zoneAreaID, x, y), ...])} from QuestieDB's base dungeon table, or None."""
	folder = questie._Folder()
	path = folder and os.path.join(folder, "support", "Forever", "Zones", "dungeons.lua")
	if not path or not os.path.exists(path):
		return None
	out = {}
	inTable = False
	with open(path, encoding="utf-8") as f:
		for line in f:
			if line.startswith("local dungeons = {"):
				inTable = True
				continue
			if inTable and line.startswith("}"):
				break  # the base table ends; the fixes below it are for later expansions
			if not inTable:
				continue
			line = line.split("--", 1)[0]
			m = ENTRY_RE.match(line)
			if not m or "isHorde" in line:  # battlegrounds have a side-dependent entrance
				continue
			area, name, rest = int(m.group(1)), m.group(2), m.group(3)
			# the entrances are the last field: {{zone, x, y}, ...}
			last = rest.rfind("{{")
			points = [(int(z), float(x), float(y)) for z, x, y in POINT_RE.findall(rest[last:])] if last >= 0 else []
			if points:
				out[area] = (name, points)
	return out


def _Key(name):
	name = (name or "").lower().replace("'", "").replace(":", "")
	return name[4:] if name.startswith("the ") else name


def _Dungeons(ctx, qd):
	byName = defaultdict(list)
	for area, (name, points) in sorted(qd.items()):
		byName[_Key(name)].extend(points)
	out = {}
	for mapID, row in ctx.maps.items():
		if row.get("InstanceType") not in (1, 2):  # 1 dungeon, 2 raid
			continue
		name = row.get("MapName_lang")
		entry = qd.get(ctx.instanceArea.get(mapID)) or qd.get(row.get("AreaTableID"))
		key = _Key(entry[0]) if entry else _Key(name)
		if key not in byName:
			continue
		name = name or entry[0]
		points = []
		for zone, x, y in byName[key]:
			ui = ctx.areaUiMap.get(zone)
			p = (ui, round(x, 1), round(y, 1)) if ui else None
			if p and p not in points:
				points.append(p)
		if points:
			out[mapID] = (name, points)
	return out


# ------------------------------------------------------------------ transports

def _Pois(ctx):
	pois = defaultdict(list)  # continent -> [(x, y, name, flags)]
	for row in world.Load(ctx.conn, "AreaPOI").values():
		if row.get("Description_lang") or not row.get("Name_lang"):
			continue  # a described POI is a map state (a battleground tower, "Under Attack"), not a place
		pois[row.get("ContinentID", 0)].append((row.get("Pos_0", 0), row.get("Pos_1", 0), row["Name_lang"], row.get("Flags", 0)))
	for cont, rows in pois.items():
		pois[cont] = [p for p in rows if not any(q is not p and math.hypot(q[0] - p[0], q[1] - p[1]) < SHOP_RADIUS for q in rows)]
	return pois


def _DockName(pois, cont, x, y):
	best, bestD = None, TOWN_RADIUS
	for qx, qy, n, flags in pois.get(cont, ()):
		if flags in TOWN_FLAGS or flags in CITY_FLAGS:
			d = math.hypot(qx - x, qy - y) * (CITY_BONUS if flags in CITY_FLAGS else 1)
			if d < bestD:
				best, bestD = n, d
	if best:
		return best
	bestD = PLACE_RADIUS
	for qx, qy, n, flags in pois.get(cont, ()):
		d = math.hypot(qx - x, qy - y)
		if flags in PLACE_FLAGS and d < bestD:
			best, bestD = n, d
	return best


def _Dock(ctx, pois, node, pid):
	cont, x, y = node.get("ContinentID", 0), node.get("Loc_0", 0), node.get("Loc_1", 0)
	r = ctx.Convert(cont, x, y)
	if not r or r[1] is None:
		return None
	area, px, py = r
	ui = ctx.areaUiMap.get(area)
	if not ui:
		return None
	name = DOCK_NAMES.get((pid, node.get("NodeIndex", 0))) or _DockName(pois, cont, x, y) or (ctx.uiMaps.get(ui) or {}).get("Name_lang") or "dock"
	mask = (ctx.areas.get(area) or {}).get("FactionGroupMask") or 0
	return {"ui": ui, "x": round(px, 1), "y": round(py, 1), "name": name, "mask": mask}


def _Transports(ctx):
	paths = defaultdict(list)
	for row in world.Load(ctx.conn, "TaxiPathNode").values():
		paths[row.get("PathID")].append(row)
	pois = _Pois(ctx)
	links = []
	for pid in sorted(paths):
		nodes = sorted(paths[pid], key=lambda r: r.get("NodeIndex", 0))
		stopIdx = []
		for i, n in enumerate(nodes):
			if n.get("Delay", 0) > 0:
				same = [j for j in stopIdx if math.dist(_Pos(nodes[j]), _Pos(n)) < 50 and nodes[j].get("ContinentID", 0) == n.get("ContinentID", 0)]
				if not same:
					stopIdx.append(i)
		if len(stopIdx) < 2:
			continue  # a flight path, or a transport that never waits
		# lengths along the loop: from each stop to the next
		seg = [0.0] * len(nodes)
		for i, n in enumerate(nodes):
			m = nodes[(i + 1) % len(nodes)]
			if n.get("ContinentID", 0) == m.get("ContinentID", 0):
				seg[i] = math.dist(_Pos(n), _Pos(m))
				if seg[i] > TELEPORT:
					seg[i] = 0.0
		loop = sum(seg) / TRANSPORT_SPEED + sum(n.get("Delay", 0) for n in nodes)
		docks = [_Dock(ctx, pois, nodes[i], pid) for i in stopIdx]
		if any(d is None for d in docks):
			print(f"travel: transport path {pid}: a dock isn't on any zone map, left out")
			continue
		sails = any(abs(n.get("Loc_2", 0)) < SEA_LEVEL for n in nodes if n.get("ContinentID", 0) in (0, 1))
		kind = "boat" if sails else "zeppelin"
		for k in range(len(stopIdx)):
			i, j = stopIdx[k], stopIdx[(k + 1) % len(stopIdx)]
			if len(stopIdx) == 2 and k == 1:
				break  # a two-dock route is one link
			ride = 0.0
			p = i
			while p != j:
				ride += seg[p]
				p = (p + 1) % len(nodes)
			a, b = docks[k], docks[(k + 1) % len(docks)]
			masks = a["mask"] | b["mask"]
			if pid in PATH_FACTION:
				faction = PATH_FACTION[pid]
			elif kind == "boat" and a["name"] in NEUTRAL_PORTS and b["name"] in NEUTRAL_PORTS:
				faction = None
			elif masks & HORDE_MASK and not masks & ALLIANCE_MASK:
				faction = "Horde"
			elif masks & ALLIANCE_MASK and not masks & HORDE_MASK:
				faction = "Alliance"
			else:
				faction = "Horde" if kind == "zeppelin" else "Alliance"
			time = int(round((ride / TRANSPORT_SPEED + loop / 2) / 10.0)) * 10
			links.append((kind, faction, time, a, b, pid))
	return links


def _Pos(n):
	return (n.get("Loc_0", 0), n.get("Loc_1", 0), n.get("Loc_2", 0))


def _Tram(ctx, qd):
	for name, points in qd.values():
		if name == TRAM_NAME and len(points) >= 2:
			ends = []
			for zone, x, y in points[:2]:
				ui = ctx.areaUiMap.get(zone)
				if not ui:
					return None
				city = (ctx.uiMaps.get(ui) or {}).get("Name_lang") or "city"
				ends.append({"ui": ui, "x": round(x, 1), "y": round(y, 1), "name": f"{city} ({TRAM_NAME})"})
			return ("tram", "Alliance", TRAM_TIME, ends[0], ends[1], 0)
	return None


# ------------------------------------------------------------------ build

def Build(ctx, dungeonsPath, transportsPath):
	qd = _QuestieDungeons()
	if qd is None:
		print("travel: QuestieDB not found in $WOW_ADDONS: Dungeons.lua and Transports.lua left as they are")
		return
	header = [
		"-- GENERATED by tools/dropdata/dropdata.py build (travel.py). Do not edit by hand.",
	]

	dungeons = _Dungeons(ctx, qd)
	lines = header + [
		"-- Sources: QuestieDB (GPL-3.0, Questie contributors) for the entrances; WoW Forever game files (Blizzard) via",
		"-- wago.tools for the instance maps and zone maps.",
		"-- Dungeon and raid entrances by instance map ID (Map.db2; WorldGazetteer's zone records carry it as `map`):",
		"--   [mapID] = { name, { uiMapID, x, y (percent) }, ... more entrances }",
		"-- A quest objective inside one becomes a step at its entrance. Instances missing here are looked up in",
		"-- the encounter journal (Places.lua) when it has them.",
		"local _, ns = ...",
		"ns.DUNGEONS = {",
	]
	for mapID in sorted(dungeons):
		name, points = dungeons[mapID]
		lines.append(f"\t[{mapID}] = {{ {_Lua(name)}, " + ", ".join(f"{{ {u}, {x}, {y} }}" for u, x, y in points) + " },")
	lines.append("}")
	_Write(dungeonsPath, lines, "dungeon entrances", f"{len(dungeons)} instances")

	links = _Transports(ctx)
	tram = _Tram(ctx, qd)
	order = {"zeppelin": 0, "boat": 1, "tram": 2}
	links.sort(key=lambda t: (order[t[0]], t[3]["name"], t[4]["name"]))
	if tram:
		links.append(tram)
	lines = header + [
		"-- Sources: WoW Forever game files (Blizzard) via wago.tools: the transports' paths (TaxiPathNode); QuestieDB",
		"-- (GPL-3.0) for the Deeprun Tram's ends.",
		"-- Boats, zeppelins and the Deeprun Tram, as links between two docks.",
		"--   kind      \"boat\" | \"zeppelin\" | \"tram\"",
		"--   faction   who can use it: \"Alliance\", \"Horde\", or nil for everyone",
		"--   time      seconds for one trip, the average wait at the dock included",
		"--   a, b      { uiMapID, x, y (percent), name }",
		"-- A transport that stops at three docks is three links, one per leg of its loop.",
		"local _, ns = ...",
		"ns.TRANSPORTS = {",
	]
	for kind, faction, time, a, b, _ in links:
		fac = f"faction = {_Lua(faction)}, " if faction else ""
		lines.append(f"\t{{ kind = {_Lua(kind)}, {fac}time = {time}, "
			f"a = {{ {a['ui']}, {a['x']}, {a['y']}, {_Lua(a['name'])} }}, b = {{ {b['ui']}, {b['x']}, {b['y']}, {_Lua(b['name'])} }} }},")
	lines.append("}")
	_Write(transportsPath, lines, "transports", f"{len(links)} links")
