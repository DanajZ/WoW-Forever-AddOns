local _, ns = ...

-- Record store: WorldGazetteer_Data keeps every record in its TOC as "## X-<key>: <value>" metadata,
-- written by tools/dropdata/worldgazetteer.py. A value is base64(zlib(CBOR)), and long values are
-- split into a "~N~" header plus <key>-1 .. <key>-N parts (the scheme QuestieDB uses on this client).
-- Reading one record costs one decode; nothing is held in memory until something asks for it.
local Store = {}
ns.Store = Store

local DATA_ADDON = "WorldGazetteer_Data"
local CACHE_SIZE = 300 -- records per cache generation (two generations: recently used records survive a flush)

local GetMetadata = C_AddOns.GetAddOnMetadata
local Encoding = C_EncodingUtil
local ZLIB = Enum.CompressionMethod and Enum.CompressionMethod.Zlib or 1
local MISSING = false

local young, old, youngCount = {}, {}, 0
local stats = { reads = 0, decodes = 0, decodeMs = 0, errors = 0 }
Store.stats = stats

---------------------------------------------------------------------------
-- Raw access
---------------------------------------------------------------------------
-- One stored value with its chunks put back together, or nil
local function GetRaw(key)
	local value = GetMetadata(DATA_ADDON, "X-" .. key)
	if not value or value:byte(1) ~= 126 then return value end -- 126 = "~": base64 never starts with it
	local parts = tonumber(value:match("^~(%d+)~$"))
	if not parts then return value end
	local buffer = {}
	for i = 1, parts do
		local part = GetMetadata(DATA_ADDON, "X-" .. key .. "-" .. i)
		if not part then error(("World Gazetteer: %s declares %d parts but part %d is missing"):format(key, parts, i), 0) end
		buffer[i] = part
	end
	return table.concat(buffer)
end

local function Decode(raw)
	return Encoding.DeserializeCBOR(Encoding.DecompressString(Encoding.DecodeBase64(raw), ZLIB))
end

-- A plain metadata value (versions, counts, credits)
function Store.Meta(key)
	return GetMetadata(DATA_ADDON, "X-FDB-" .. key)
end

function Store.Available()
	return Encoding ~= nil and Encoding.DeserializeCBOR ~= nil and Store.Meta("Schema") ~= nil
end

-- Decode one stored value without caching it (indexes: decoded once by their owner). nil, err on failure.
function Store.Decode(key)
	local started = debugprofilestop()
	local ok, value = pcall(function()
		local raw = GetRaw(key)
		if not raw then return nil end
		return Decode(raw)
	end)
	local ms = debugprofilestop() - started
	if not ok then
		stats.errors = stats.errors + 1
		ns.Error("store " .. key, value)
		return nil, value, ms
	end
	return value, nil, ms
end

---------------------------------------------------------------------------
-- Records, cached
---------------------------------------------------------------------------
-- A decoded record (a table, shared: treat it as read-only) or nil
function Store.Get(key)
	local hit = young[key]
	if hit == nil then
		hit = old[key]
		if hit == nil then
			stats.reads = stats.reads + 1
			local value, err, ms = Store.Decode(key)
			stats.decodeMs = stats.decodeMs + ms
			if value and not err then stats.decodes = stats.decodes + 1 end
			hit = value or MISSING
		end
		if youngCount >= CACHE_SIZE then
			old, young, youngCount = young, {}, 0
		end
		young[key] = hit
		youngCount = youngCount + 1
	end
	return hit or nil
end

function Store.CacheSize()
	local n = youngCount
	for _ in pairs(old) do n = n + 1 end
	return n
end

function Store.FlushCache()
	young, old, youngCount = {}, {}, 0
end
