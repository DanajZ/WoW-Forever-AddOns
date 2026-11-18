"""Writer (and reader, for checks) of a TOC metadata record store.

The client reads one value at a time with C_AddOns.GetAddOnMetadata(addon, key), so data kept
in "## X-..." TOC lines costs no Lua memory until it is read. The same technique QuestieDB uses
on this client (see its src/read/baked.lua).

  ## X-<key>: <value>
      value = base64(zlib(CBOR(record)))   decoded in game with C_EncodingUtil:
              DecodeBase64 -> DecompressString(..., Zlib) -> DeserializeCBOR
  A value longer than CHUNK is stored as a header "~N~" under <key>, and the parts under
  <key>-1 .. <key>-N. Base64 never starts with "~", so the header is unambiguous.

TOC lines stay under ~1,000 characters (QuestieDB's longest is 1,023).
"""

import base64
import os
import zlib

import cbor

CHUNK = 940  # characters of value per TOC line


def Encode(record):
	return base64.b64encode(zlib.compress(cbor.Dumps(record), 9)).decode("ascii")


def Decode(value):
	return cbor.Loads(zlib.decompress(base64.b64decode(value)))


class Writer:
	"""Collects plain and encoded values, then writes the TOC in one go."""

	def __init__(self):
		self.lines = []
		self.keys = set()
		self.encodedBytes = 0
		self.records = 0

	def _Line(self, key, value):
		if key in self.keys:
			raise ValueError(f"metastore: duplicate key {key}")
		if ":" in key or "\n" in value:
			raise ValueError(f"metastore: bad key or value for {key}")
		self.keys.add(key)
		self.lines.append(f"## X-{key}: {value}")

	def Plain(self, key, value):
		"""A readable value (versions, credits), not encoded."""
		self._Line(key, str(value).replace("\n", " "))

	def Record(self, key, record):
		value = Encode(record)
		self.encodedBytes += len(value)
		self.records += 1
		if len(value) <= CHUNK:
			self._Line(key, value)
			return
		parts = [value[i:i + CHUNK] for i in range(0, len(value), CHUNK)]
		self._Line(key, f"~{len(parts)}~")
		for i, part in enumerate(parts, 1):
			self._Line(f"{key}-{i}", part)

	def Write(self, path, header):
		os.makedirs(os.path.dirname(path), exist_ok=True)
		tmp = path + ".part"
		with open(tmp, "w", encoding="utf-8", newline="\n") as f:
			f.write("\n".join(header) + "\n")
			f.write("\n".join(self.lines) + "\n")
		os.replace(tmp, path)
		return os.path.getsize(path)


def Read(path):
	"""{key without 'X-': value} with chunks reassembled. For round-trip checks."""
	raw = {}
	with open(path, encoding="utf-8") as f:
		for line in f:
			if line.startswith("## X-"):
				key, _, value = line[5:].rstrip("\n").partition(": ")
				raw[key] = value
	out = {}
	for key, value in raw.items():
		if value.startswith("~") and value.endswith("~") and value[1:-1].isdigit():
			out[key] = "".join(raw[f"{key}-{i}"] for i in range(1, int(value[1:-1]) + 1))
		elif not (key.rsplit("-", 1)[-1].isdigit() and key.rsplit("-", 1)[0] in raw
				and raw[key.rsplit("-", 1)[0]].startswith("~")):
			out[key] = value
	return out
