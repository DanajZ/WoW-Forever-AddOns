"""QuestieDB's Forever data, decoded from the installed addon (read-only) for WorldGazetteer.

QuestieDB (GPL-3.0, Questie contributors) ships its database as TOC metadata in
$WOW_ADDONS/QuestieDB/QuestieDB_Forever.toc ("baked mode", see its src/read/baked.lua):

  X-<Entity>-IDS            base64(zlib(CBOR id list))
  X-<Entity>-<id>-S         base64(CBOR scalar row): {fieldIndex: value, "p": presence bits of table fields}
  X-<Entity>-<id>-<field>   base64(CBOR value) of a table field present in "p"
  values over one line are a "~N~" header plus <key>-1 .. <key>-N parts

Field names and types come from its src/meta/<entity>Meta.lua, so a QuestieDB update that adds
fields keeps working. Static corrections are already folded into the baked data.
Change detection: the TOC's X-BUILD-COMMIT plus the file's size and modification time.
"""

import base64
import json
import os
import re
import zlib

import cbor
import db

ENTITIES = ("Npc", "Object", "Item", "Quest")
TOC_NAMES = ("QuestieDB_Forever.toc", "QuestieDB_Camelot.toc", "QuestieDB.toc")


def _Folder():
	# QUESTIEDB_DIR points straight at an unpacked QuestieDB Forever build (CI downloads one).
	override = os.environ.get("QUESTIEDB_DIR")
	if override:
		return override
	root = os.environ.get("WOW_ADDONS")
	return os.path.join(root, "QuestieDB") if root else None


def _Toc(folder):
	for name in TOC_NAMES:
		path = os.path.join(folder, name)
		if os.path.exists(path):
			return path
	return None


def _Meta(folder, entity):
	"""(names, types): {fieldIndex: name}, {fieldIndex: 'string' | 'number' | 'table'}"""
	path = os.path.join(folder, "src", "meta", entity[0].lower() + entity[1:] + "Meta.lua")
	with open(path, encoding="utf-8") as f:
		text = f.read()

	def Block(label):
		m = re.search(label + r"\s*=\s*\{(.*?)\n\s*\}", text, re.S)
		return {int(i): v for i, v in re.findall(r"\[(\d+)\]\s*=\s*'([^']*)'", m.group(1))} if m else {}

	return Block("names"), Block("types")


def _Plain(value):
	"""CBOR bytes -> text, map keys -> JSON-friendly."""
	if isinstance(value, bytes):
		return value.decode("utf-8", errors="replace")
	if isinstance(value, list):
		return [_Plain(v) for v in value]
	if isinstance(value, dict):
		return {(k.decode() if isinstance(k, bytes) else k): _Plain(v) for k, v in value.items()}
	return value


def _ReadToc(path):
	raw = {}
	header = {}
	with open(path, encoding="utf-8") as f:
		for line in f:
			if line.startswith("## X-"):
				key, _, value = line[5:].rstrip("\n").partition(": ")
				raw[key] = value
			elif line.startswith("## "):
				key, _, value = line[3:].rstrip("\n").partition(": ")
				header[key] = value
	return raw, header


def _Get(raw, key):
	value = raw.get(key)
	if value and value.startswith("~") and value.endswith("~") and value[1:-1].isdigit():
		value = "".join(raw[f"{key}-{i}"] for i in range(1, int(value[1:-1]) + 1))
	return value


def Import(conn, folder, tocPath):
	raw, _ = _ReadToc(tocPath)
	rows = []
	counts = {}
	for entity in ENTITIES:
		names, types = _Meta(folder, entity)
		tableBits = {i: 2 ** (i - 1) for i, t in types.items() if t == "table"}
		ids = cbor.Loads(zlib.decompress(base64.b64decode(_Get(raw, f"{entity}-IDS"))))
		for id_ in ids:
			stored = _Get(raw, f"{entity}-{id_}-S")
			row = cbor.Loads(base64.b64decode(stored)) if stored else {}
			if isinstance(row, list):  # a row with only field 1 decodes as an array
				row = {i + 1: v for i, v in enumerate(row) if v is not None}
			row = _Plain(row)
			present = row.pop("p", 0) or 0
			data = {}
			for index, value in row.items():
				if isinstance(index, int) and index in names and value is not None:
					data[names[index]] = value
			for index, bit in tableBits.items():
				if (present // bit) % 2 == 1:
					stored = _Get(raw, f"{entity}-{id_}-{index}")
					if stored:
						data[names[index]] = _Plain(cbor.Loads(base64.b64decode(stored)))
			rows.append((entity, id_, json.dumps(data, separators=(",", ":"), ensure_ascii=False)))
		counts[entity] = len(ids)
	with conn:
		conn.execute("DELETE FROM questie")
		conn.executemany("INSERT OR REPLACE INTO questie VALUES (?,?,?)", rows)
	return counts


def Update(conn, force=False):
	"""Import QuestieDB when its TOC changed. Returns True if imported; skips when it isn't installed."""
	with db.RunLog(conn, "questie") as log:
		folder = _Folder()
		toc = folder and _Toc(folder)
		if not toc:
			log.status, log.note = "skipped", "QuestieDB not found (WOW_ADDONS unset or not installed)"
			print("questie: skipped, QuestieDB not found in $WOW_ADDONS")
			return False
		stat = os.stat(toc)
		with open(toc, encoding="utf-8") as f:
			commit = next((line.split(": ", 1)[1].strip() for line in f if line.startswith("## X-BUILD-COMMIT")), "?")
		stamp = f"{commit}:{stat.st_size}:{int(stat.st_mtime)}"
		haveData = conn.execute("SELECT 1 FROM questie LIMIT 1").fetchone() is not None
		if stamp == db.GetMeta(conn, "questie.stamp") and haveData and not force:
			log.status, log.note = "unchanged", f"commit {commit[:10]}"
			print(f"questie: unchanged (commit {commit[:10]})")
			return False
		print(f"questie: decoding {os.path.basename(toc)} ...")
		counts = Import(conn, folder, toc)
		with conn:
			db.SetMeta(conn, "questie.stamp", stamp)
			db.SetMeta(conn, "questie.commit", commit)
			db.SetMeta(conn, "questie.imported", db.Now())
		note = ", ".join(f"{n:,} {e}" for e, n in counts.items())
		print(f"  imported {note}")
		log.note = f"commit {commit[:10]}: {note}"
		return True
