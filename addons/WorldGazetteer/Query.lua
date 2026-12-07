local _, ns = ...

-- Queries over a kind's index.
--
-- A query (spec):
--   { kind = "item", terms = { "silk" }, filters = { quality = { [2] = true }, requiredLevel = { 20, 30 } },
--     sort = "name" | <field>, desc = true|false, sortKey = function(index, position) end, id = <exact id> }
-- Filter values, by filter type (see Kinds.lua):
--   enum / bits / subclass / usable / side / react   a set: { [value] = true }
--   range / overlap                                  { min, max } (either may be nil)
--   zone                                             a set of zone ids
--
-- Search text (Query.Parse) becomes the same spec, so typed and clicked filters stay in sync:
--   silk cloth                     names containing every word
--   mobs lvl:20-30 zone:duskwood   a leading kind word, then filters ("key:value")
--   q:rare,epic slot:2h ilvl:50+   lists with commas; ranges 20-30, 20+, <30, >20, 30
--   zone:"burning steppes"         quotes keep spaces;  id:4306  an exact id;  kind:quest  the kind
local Q = {}
ns.Query = Q

local band = bit.band
local Kinds = ns.Kinds

---------------------------------------------------------------------------
-- Matching
---------------------------------------------------------------------------
-- Zone ids whose name contains text (lowercase); used for "zone:" and the zone picker
function Q.ZonesMatching(text)
	local set = {}
	local zones = ns.Index.Get("Zone")
	if not (zones and text and text ~= "") then return set end
	text = text:lower()
	for i = 1, zones.n do
		if zones:Lower(i):find(text, 1, true) then set[zones.ids[i]] = true end
	end
	return set
end

-- A test (index, position) -> bool for one filter, or nil when it doesn't restrict anything
local function Compile(index, filter, value)
	if value == nil then return nil end
	local t = filter.type
	if t == "range" or t == "overlap" then
		local lo, hi = value[1], value[2]
		if not lo and not hi then return nil end
		lo, hi = lo or -math.huge, hi or math.huge
		if t == "range" then
			local field = filter.field
			return function(i)
				local v = index:Value(i, field)
				return v >= lo and v <= hi
			end
		end
		local fMin, fMax = filter.min, filter.max
		return function(i)
			return index:Value(i, fMin) <= hi and index:Value(i, fMax) >= lo
		end
	end
	if next(value) == nil then return nil end
	if t == "enum" or t == "zone" then
		local field = filter.field
		return function(i) return value[index:Value(i, field)] == true end
	elseif t == "subclass" then
		return function(i) return value[index:Value(i, "class") * 100 + index:Value(i, "subclass")] == true end
	elseif t == "bits" then
		local mask = 0
		for v in pairs(value) do mask = mask + v end
		local field = filter.field
		-- "seen on Forever" lives in Rates.lua, not in the index
		local foreverBit = filter.key == "sources" and index.extra.sourceBits and index.extra.sourceBits.forever
		if foreverBit and value[foreverBit] then
			mask = mask - foreverBit
			return function(i)
				return (mask ~= 0 and band(index:Value(i, field), mask) ~= 0) or ns.Rates.HasItem(index.ids[i])
			end
		end
		return function(i) return band(index:Value(i, field), mask) ~= 0 end
	elseif t == "usable" then
		local mask = 0
		for classID in pairs(value) do mask = mask + 2 ^ (classID - 1) end
		local field = filter.field
		return function(i)
			local classes = index:Value(i, field)
			return classes == 0 or band(classes, mask) ~= 0
		end
	elseif t == "side" then
		local field = filter.field
		return function(i)
			local side = index:Value(i, field)
			return side == 0 or value[side] == true
		end
	elseif t == "react" then
		return function(i)
			local ally, horde = index:Value(i, "ally"), index:Value(i, "horde")
			return (value.hostile and ally == 0 and horde == 0) or (value.alliance and ally == 2) or (value.horde and horde == 2)
				or (value.neutral and (ally == 1 or horde == 1)) or false
		end
	end
end

---------------------------------------------------------------------------
-- Running a query
---------------------------------------------------------------------------
-- { kind, index, positions = { ... }, total } (positions into index.ids / index.names), or nil, error
function Q.Run(spec)
	local def = Kinds.Get(spec.kind)
	if not def then return nil, "unknown kind " .. tostring(spec.kind) end
	local index = ns.Index.Get(def.index)
	if not index then return nil, "no data for " .. def.label end

	if spec.id then
		local pos = index:Find(spec.id)
		return { kind = def.key, index = index, positions = pos and { pos } or {}, total = pos and 1 or 0 }
	end

	local tests = {}
	for key, value in pairs(spec.filters or {}) do
		local filter = Kinds.Filter(def.key, key)
		local test = filter and Compile(index, filter, value)
		if test then tests[#tests + 1] = test end
	end
	local terms = {}
	for _, term in ipairs(spec.terms or {}) do
		if term ~= "" then terms[#terms + 1] = term:lower() end
	end
	local first = terms[1]
	local nTests, nTerms = #tests, #terms

	-- matches are collected in name order, so a name sort is already done
	local positions, prefix = {}, {}
	local order = index:NameOrder()
	for n = 1, index.n do
		local i = order[n]
		local ok = true
		if nTerms > 0 then
			local name = index:Lower(i)
			for t = 1, nTerms do
				if not name:find(terms[t], 1, true) then ok = false; break end
			end
			if ok then prefix[i] = name:sub(1, #first) == first end
		end
		if ok then
			for t = 1, nTests do
				if not tests[t](i) then ok = false; break end
			end
			if ok then positions[#positions + 1] = i end
		end
	end

	-- sort: by name, names that start with the first word come first (when searching by name);
	-- else by the sort field, or spec.sortKey(index, position) (a number or string), then name
	local sort, desc = spec.sort or "name", spec.desc
	local keys
	if spec.sortKey then
		keys = {}
		for _, i in ipairs(positions) do keys[i] = spec.sortKey(index, i) end
	elseif sort ~= "name" and index:Has(sort) then
		keys = {}
		for _, i in ipairs(positions) do keys[i] = index:Value(i, sort) end
	end
	if keys then
		local rank = {}
		for n, i in ipairs(positions) do rank[i] = n end
		table.sort(positions, function(a, b)
			if keys[a] ~= keys[b] then
				if desc then return keys[a] > keys[b] end
				return keys[a] < keys[b]
			end
			return rank[a] < rank[b]
		end)
	else
		if nTerms > 0 then
			-- names starting with the first word first, each group still in name order
			local starts, rest = {}, {}
			for _, i in ipairs(positions) do
				if prefix[i] then starts[#starts + 1] = i else rest[#rest + 1] = i end
			end
			for _, i in ipairs(rest) do starts[#starts + 1] = i end
			positions = starts
		end
		if desc then
			local n = #positions
			for j = 1, math.floor(n / 2) do positions[j], positions[n - j + 1] = positions[n - j + 1], positions[j] end
		end
	end
	return { kind = def.key, index = index, positions = positions, total = #positions }
end

-- The ids of a query's results (optionally only the first `limit`)
function Q.Ids(result, limit)
	local ids = {}
	if not result then return ids end
	for n, pos in ipairs(result.positions) do
		if limit and n > limit then break end
		ids[n] = result.index.ids[pos]
	end
	return ids
end

---------------------------------------------------------------------------
-- Parsing search text
---------------------------------------------------------------------------
-- Words, keeping "quoted text" and key:"quoted text" together
local function Tokens(text)
	local out = {}
	text = (text or ""):gsub("^%s+", "")
	while text ~= "" do
		local token, rest = text:match('^(%S-:"[^"]*")(.*)$')
		if not token then token, rest = text:match('^("[^"]*")(.*)$') end
		if not token then token, rest = text:match("^(%S+)(.*)$") end
		out[#out + 1] = token:gsub('"', "")
		text = (rest or ""):gsub("^%s+", "")
	end
	return out
end

local function ParseRange(text)
	local a, b = text:match("^(%d+)%s*%-%s*(%d+)$")
	if a then return { tonumber(a), tonumber(b) } end
	a = text:match("^(%d+)%+$") or text:match("^>=?(%d+)$")
	if a then return { tonumber(a) + (text:find("^>%d") and 1 or 0), nil } end
	a = text:match("^%-(%d+)$") or text:match("^<=?(%d+)$")
	if a then return { nil, tonumber(a) - (text:find("^<%d") and 1 or 0) } end
	a = tonumber(text)
	if a then return { a, a } end
end

-- Values of an enum/bits filter matching the words in text ("rare,epic"): a set, or nil when nothing matched
local function ParseValues(filter, text)
	local values = filter.values and filter.values() or {}
	local set, any = {}, false
	for word in text:lower():gmatch("[^,]+") do
		word = strtrim(word)
		local found
		for _, v in ipairs(values) do -- every exact match ("leather": armor and trade goods)
			for _, w in ipairs(v.words) do
				if w == word then
					set[v.value], any, found = true, true, v.value
					break
				end
			end
		end
		if found == nil then -- else the first prefix match ("leg" -> legendary)
			for _, v in ipairs(values) do
				for _, w in ipairs(v.words) do
					if w:sub(1, #word) == word then found = v.value; break end
				end
				if found ~= nil then break end
			end
		end
		if found == nil and tonumber(word) and filter.type ~= "bits" then found = tonumber(word) end
		if found ~= nil then set[found] = true; any = true end
	end
	return any and set or nil
end

local function FindFilter(def, key)
	for _, f in ipairs(def.filters) do
		for _, t in ipairs(f.tokens) do
			if t == key then return f end
		end
	end
end

-- Search text -> spec for one kind (or the kind the text names). Returns spec, problems (list of strings).
-- Without a kind and without a kind word, kind is nil: Q.Search runs the text against every kind.
function Q.Parse(text, kind)
	local spec = { kind = kind, terms = {}, filters = {} }
	local pending = {}
	local problems = {}
	for n, token in ipairs(Tokens(text)) do
		local key, value = token:match("^(%a+):(.*)$")
		if key then
			key = key:lower()
			if key == "kind" or key == "k" then
				spec.kind = Kinds.FromWord(value) or spec.kind
			elseif key == "id" then
				spec.id = tonumber(value)
			else
				pending[#pending + 1] = { key, value }
			end
		elseif n == 1 and not spec.kind and Kinds.FromWord(token) then
			spec.kind = Kinds.FromWord(token) -- "mobs ..." names the kind
		else
			spec.terms[#spec.terms + 1] = token:lower()
		end
	end
	local def = Kinds.Get(spec.kind)
	for _, kv in ipairs(pending) do
		local key, value = kv[1], kv[2]
		local filter = def and FindFilter(def, key)
		if not filter then
			problems[#problems + 1] = def and ("'" .. key .. "' isn't a " .. def.one:lower() .. " filter") or ("'" .. key .. "' needs a kind")
		else
			local parsed
			if filter.type == "range" or filter.type == "overlap" then
				parsed = ParseRange(value)
			elseif filter.type == "zone" then
				parsed = Q.ZonesMatching(value:gsub("_", " "))
				if not next(parsed) then parsed = nil end
			else
				parsed = ParseValues(filter, value)
			end
			if parsed then
				spec.filters[filter.key] = parsed
			else
				problems[#problems + 1] = "no " .. filter.label:lower() .. " '" .. value .. "'"
			end
		end
	end
	spec.pending = pending
	return spec, problems
end

-- Runs search text: against its kind, or (no kind) every kind that understands all its filters.
-- Returns { result, result, ... } in Kinds.order, and the problems of the parse.
function Q.Search(text, kind)
	local spec, problems = Q.Parse(text, kind)
	if spec.kind then
		local result = Q.Run(spec)
		return { result }, problems
	end
	local results = {}
	if #spec.terms == 0 and #spec.pending == 0 and not spec.id then return results, problems end
	problems = {}
	for _, key in ipairs(Kinds.order) do
		local s, p = Q.Parse(text, key)
		if #p == 0 then
			local result = Q.Run(s)
			if result and result.total > 0 then results[#results + 1] = result end
		end
	end
	if #results == 0 and #spec.pending > 0 then problems[1] = "no kind has all of those filters" end
	return results, problems
end
