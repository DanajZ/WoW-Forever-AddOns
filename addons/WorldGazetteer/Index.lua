local _, ns = ...

-- Search indexes: per kind, the ids (ascending), names and small integer fields packed into numbers
-- (see _Index in tools/dropdata/worldgazetteer.py). Each kind's index is decoded the first time it is used.
--   index.n               entries
--   index.ids[i]          id at position i;      index:Find(id) -> position (binary search)
--   index.names[i]        name;                  index:Lower(i) -> lowercase name (built on first search)
--   index:Value(i, field) a packed field's value
--   index.extra           anything else the exporter attached (bit names, skill names, ...)
local Index = {}
ns.Index = Index

local floor = math.floor
local loaded = {}
Index.decodeMs = {}

local IndexMethods = {}
local IndexMeta = { __index = IndexMethods }

function IndexMethods:Find(id)
	local ids = self.ids
	local lo, hi = 1, self.n
	while lo <= hi do
		local mid = floor((lo + hi) / 2)
		local v = ids[mid]
		if v == id then return mid end
		if v < id then lo = mid + 1 else hi = mid - 1 end
	end
end

function IndexMethods:Value(i, field)
	local f = self.fields[field]
	if not f then return 0 end
	return floor(f.words[i] / f.div) % f.mod
end

function IndexMethods:Has(field)
	return self.fields[field] ~= nil
end

function IndexMethods:Lower(i)
	local lower = self.lower
	if not lower then
		lower = {}
		for j, name in ipairs(self.names) do lower[j] = name:lower() end
		self.lower = lower
	end
	return lower[i]
end

-- Positions in name order (built once), so name-sorted lists need no sort. Case and leading
-- punctuation are ignored: '"Mage-Eye" Blunderbuss' sorts under M, "(OLD)Heavy Throwing Axe" under O.
function IndexMethods:NameOrder()
	local order = self.nameOrder
	if not order then
		order = {}
		local keys = {}
		for i = 1, self.n do
			order[i] = i
			keys[i] = self:Lower(i):gsub("^[^%w]+", "")
		end
		table.sort(order, function(a, b)
			if keys[a] ~= keys[b] then return keys[a] < keys[b] end
			return a < b
		end)
		self.nameOrder = order
	end
	return order
end

function IndexMethods:Name(id)
	local i = self:Find(id)
	return i and self.names[i]
end

local function Build(kind, decoded)
	local index = setmetatable({ kind = kind, ids = decoded.ids, names = decoded.names, n = #decoded.ids,
		fields = {}, extra = {} }, IndexMeta)
	for _, f in ipairs(decoded.fields or {}) do
		local name, group, shift, bits = f[1], f[2], f[3], f[4]
		index.fields[name] = { words = decoded.packed[group], div = 2 ^ shift, mod = 2 ^ bits, bits = bits }
	end
	for k, v in pairs(decoded) do
		if k ~= "ids" and k ~= "names" and k ~= "fields" and k ~= "packed" then index.extra[k] = v end
	end
	return index
end

-- The index of a kind ("Item", "Npc", ...), or nil when the data is missing
function Index.Get(indexName)
	local index = loaded[indexName]
	if index == nil then
		local decoded, err, ms = ns.Store.Decode("Index-" .. indexName)
		Index.decodeMs[indexName] = ms
		if type(decoded) == "table" and decoded.ids and decoded.names then
			index = Build(indexName, decoded)
		else
			if not err then ns.Error("index " .. indexName, "missing") end
			index = false
		end
		loaded[indexName] = index
	end
	return index or nil
end

function Index.IsLoaded(indexName)
	return loaded[indexName] and true or false
end
