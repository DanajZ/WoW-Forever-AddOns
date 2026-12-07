"""Minimal CBOR (RFC 8949) encoder and decoder, standard library only.

The client decodes WorldGazetteer records with C_EncodingUtil.DeserializeCBOR, so the encoder only
emits what that needs: unsigned/negative ints, floats (float64), text strings, byte strings,
arrays, maps, true/false/null. The decoder also accepts half/single floats, tags (ignored) and
indefinite-length items, so it can read other producers' data (QuestieDB's records).

Records avoid null inside arrays: a Lua table built from a CBOR array would get a hole there.
"""

import struct


def _Head(major, n):
	if n < 24:
		return bytes([(major << 5) | n])
	if n < 0x100:
		return bytes([(major << 5) | 24, n])
	if n < 0x10000:
		return bytes([(major << 5) | 25]) + n.to_bytes(2, "big")
	if n < 0x100000000:
		return bytes([(major << 5) | 26]) + n.to_bytes(4, "big")
	return bytes([(major << 5) | 27]) + n.to_bytes(8, "big")


def _Encode(value, out):
	if value is True:
		out.append(b"\xf5")
	elif value is False:
		out.append(b"\xf4")
	elif value is None:
		out.append(b"\xf6")
	elif isinstance(value, int):
		out.append(_Head(0, value) if value >= 0 else _Head(1, -1 - value))
	elif isinstance(value, float):
		if value.is_integer() and abs(value) < 2 ** 53:
			_Encode(int(value), out)
		else:
			out.append(b"\xfb" + struct.pack(">d", value))
	elif isinstance(value, str):
		data = value.encode("utf-8")
		out.append(_Head(3, len(data)))
		out.append(data)
	elif isinstance(value, (bytes, bytearray)):
		out.append(_Head(2, len(value)))
		out.append(bytes(value))
	elif isinstance(value, (list, tuple)):
		out.append(_Head(4, len(value)))
		for item in value:
			_Encode(item, out)
	elif isinstance(value, dict):
		out.append(_Head(5, len(value)))
		for k, v in value.items():
			_Encode(k, out)
			_Encode(v, out)
	else:
		raise TypeError(f"cbor: can't encode {type(value).__name__}")


def Dumps(value):
	out = []
	_Encode(value, out)
	return b"".join(out)


class _Reader:
	def __init__(self, data):
		self.data = data
		self.pos = 0

	def Take(self, n):
		chunk = self.data[self.pos:self.pos + n]
		if len(chunk) < n:
			raise ValueError("cbor: truncated input")
		self.pos += n
		return chunk

	def Arg(self, info):
		if info < 24:
			return info
		if info == 31:
			return None  # indefinite length
		size = {24: 1, 25: 2, 26: 4, 27: 8}.get(info)
		if size is None:
			raise ValueError(f"cbor: bad additional info {info}")
		return int.from_bytes(self.Take(size), "big")

	def Item(self):
		first = self.Take(1)[0]
		major, info = first >> 5, first & 0x1F
		if major == 7:
			if info == 20:
				return False
			if info == 21:
				return True
			if info in (22, 23):
				return None
			if info == 25:
				return _Half(self.Take(2))
			if info == 26:
				return struct.unpack(">f", self.Take(4))[0]
			if info == 27:
				return struct.unpack(">d", self.Take(8))[0]
			if info == 31:
				return _BREAK
			return info  # simple value
		n = self.Arg(info)
		if major == 0:
			return n
		if major == 1:
			return -1 - n
		if major in (2, 3):
			if n is None:
				parts = []
				while True:
					part = self.Item()
					if part is _BREAK:
						break
					parts.append(part)
				return ("" if major == 3 else b"").join(parts)
			data = self.Take(n)
			return data.decode("utf-8", errors="replace") if major == 3 else data
		if major == 4:
			items = []
			while n is None or len(items) < n:
				item = self.Item()
				if item is _BREAK:
					break
				items.append(item)
			return items
		if major == 5:
			result = {}
			count = 0
			while n is None or count < n:
				key = self.Item()
				if key is _BREAK:
					break
				result[key if not isinstance(key, list) else tuple(key)] = self.Item()
				count += 1
			return result
		if major == 6:
			return self.Item()  # tag: keep the tagged value
		raise ValueError(f"cbor: bad major type {major}")


_BREAK = object()


def _Half(raw):
	h = int.from_bytes(raw, "big")
	sign = -1.0 if h & 0x8000 else 1.0
	exp = (h >> 10) & 0x1F
	frac = h & 0x3FF
	if exp == 0:
		return sign * frac * 2 ** -24
	if exp == 31:
		return sign * float("inf") if frac == 0 else float("nan")
	return sign * (1 + frac / 1024) * 2 ** (exp - 15)


def Loads(data):
	reader = _Reader(bytes(data))
	value = reader.Item()
	if reader.pos != len(reader.data):
		raise ValueError("cbor: trailing bytes")
	return value
