local ADDON_NAME, ns = ...

-- /gaz: search and look things up from chat, debug output and a data self-test.
local C = {}
ns.Commands = C

local R, Kinds = ns.Records, ns.Kinds
local FIND_LIMIT = 8   -- results printed per kind

local function Gray(text) return GRAY_FONT_COLOR:WrapTextInColorCode(tostring(text)) end

local function Pct(chance)
	local pct = chance * 100
	if pct >= 10 then return ("%.0f%%"):format(pct) end
	if pct >= 1 then return ("%.1f%%"):format(pct) end
	return ("%.2f%%"):format(pct)
end

local function Levels(minL, maxL)
	if not minL or minL == 0 then return "" end
	return (maxL and maxL ~= minL) and (minL .. "-" .. maxL) or tostring(minL)
end

local function ItemText(itemID)
	local r = R.Get("item", itemID)
	local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[r and r.q or 1]
	local name = R.Name("item", itemID)
	return color and color.color and color.color:WrapTextInColorCode(name) or name
end

-- Names of the first few ids of a list, "a, b, c (+4)"
local function NameList(kind, ids, limit)
	local parts = {}
	for i, id in ipairs(ids or {}) do
		if i > (limit or 4) then
			parts[#parts + 1] = Gray("+" .. (#ids - (limit or 4)))
			break
		end
		parts[#parts + 1] = kind == "item" and ItemText(id) or R.Name(kind, id)
	end
	return table.concat(parts, ", ")
end

local SOURCE_LABEL = { kill = "", skin = " (skinning)", pickpocket = " (pickpocket)", object = "", item = " (container)",
	fishing = " (fishing)", disenchant = " (disenchant)" }

local function SourceName(kind, id)
	if kind == "kill" or kind == "skin" or kind == "pickpocket" then return R.Name("npc", id) end
	if kind == "object" then return R.Name("object", id) end
	if kind == "fishing" then return R.Name("zone", id) end
	return ItemText(id)
end

---------------------------------------------------------------------------
-- Describe: one thing, in a few chat lines
---------------------------------------------------------------------------
local Describe = {}

-- How many entries of a kind match filters (zone page counts)
local function Count(kind, filters)
	local result = ns.Query.Run({ kind = kind, filters = filters })
	return result and result.total or 0
end

function Describe.item(id, r)
	ns.Print(("%s  %s"):format(ItemText(id), Gray(("ilvl %d, req %d, id %d"):format(r.il or 0, r.rl or 0, id))))
	local sources = R.ItemSources(id)
	if #sources > 0 then
		local parts = {}
		for i = 1, math.min(5, #sources) do
			local s = sources[i]
			parts[i] = SourceName(s.kind, s.id) .. SOURCE_LABEL[s.kind] .. " " .. Pct(s.chance) .. (s.quest and Gray(" (quest)") or "")
		end
		print(("  %d sources: %s"):format(#sources, table.concat(parts, ", ")))
	end
	local vendors = R.Rows(r.ven, "npc", "max")
	if #vendors > 0 then
		local ids = {}
		for i, v in ipairs(vendors) do ids[i] = v.npc end
		print("  sold by: " .. NameList("npc", ids))
	end
	if r.rew then print("  reward from: " .. NameList("quest", r.rew)) end
	if r.need then print("  needed for: " .. NameList("quest", r.need)) end
	if r.qgive then print("  given by quest: " .. NameList("quest", r.qgive)) end
	if r.cr then
		local spells = R.Rows(r.cr, "spell", "count")
		print("  made by: " .. NameList("spell", { spells[1].spell }) .. (#spells > 1 and Gray(" +" .. (#spells - 1)) or ""))
	end
	local forever = ns.Rates.Item(id)
	if #forever > 0 then print(("  seen dropping on Forever from %d sources (Everloot)"):format(#forever)) end
end

local RANK = { [1] = "Elite", [2] = "Rare Elite", [3] = "Boss", [4] = "Rare" }
local REACT = { [0] = "hostile", "neutral", "friendly" }

function Describe.npc(id, r)
	ns.Print(("%s%s  %s"):format(r.n, r.sub and (" <" .. r.sub .. ">") or "", Gray(("level %s%s, id %d"):format(
		Levels(r.lmin, r.lmax), RANK[r.rank or 0] and (" " .. RANK[r.rank]) or "", id))))
	print(("  Alliance: %s, Horde: %s"):format(REACT[r.ally or 0], REACT[r.horde or 0]))
	local spawns = R.Spawns(r.sp)
	if #spawns > 0 then
		local parts = {}
		for i = 1, math.min(3, #spawns) do parts[i] = spawns[i].name .. " (" .. spawns[i].count .. ")" end
		print("  spawns: " .. table.concat(parts, ", ") .. (#spawns > 3 and Gray(" +" .. (#spawns - 3) .. " zones") or ""))
	end
	local drops = R.NpcDrops(id)
	if #drops > 0 then
		local parts = {}
		for i = 1, math.min(5, #drops) do
			parts[i] = ItemText(drops[i].itemID) .. SOURCE_LABEL[drops[i].kind] .. " " .. Pct(drops[i].chance)
		end
		print(("  %d drops: %s"):format(#drops, table.concat(parts, ", ")))
	end
	if r.ven then print(("  sells %d items"):format(#r.ven / 2)) end
	if r.tr then print(("  trains %d spells"):format(#r.tr / 5)) end
	if r.qs then print("  starts: " .. NameList("quest", r.qs)) end
	if r.qe then print("  ends: " .. NameList("quest", r.qe)) end
end

local GATHER = { "herb", "ore", "chest", "fishing pool", "locked chest" }

function Describe.object(id, r)
	ns.Print(("%s  %s"):format(r.n, Gray(("%s%s, id %d"):format(GATHER[r.gather or 0] or "object",
		r.skill and (" (skill " .. r.skill .. ")") or "", id))))
	local spawns = R.Spawns(r.sp)
	if #spawns > 0 then print(("  in %s (%d)%s"):format(spawns[1].name, spawns[1].count, #spawns > 1 and Gray(" +" .. (#spawns - 1) .. " zones") or "")) end
	local drops = R.ObjectDrops(id)
	if #drops > 0 then
		local parts = {}
		for i = 1, math.min(5, #drops) do parts[i] = ItemText(drops[i].itemID) .. " " .. Pct(drops[i].chance) end
		print(("  %d items: %s"):format(#drops, table.concat(parts, ", ")))
	end
	if r.qs then print("  starts: " .. NameList("quest", r.qs)) end
end

local SIDE = { [0] = "both factions", "Alliance", "Horde" }

function Describe.quest(id, r)
	ns.Print(("[%s] %s  %s"):format(r.lvl and r.lvl > 0 and r.lvl or "?", r.n, Gray(("req %d, %s, id %d"):format(r.rl or 0, SIDE[r.side or 0], id))))
	if r.zone and r.zone > 0 then print("  zone: " .. R.Name("zone", r.zone)) end
	local starters = r.sn and NameList("npc", r.sn) or r.so and NameList("object", r.so) or r.si and NameList("item", r.si)
	if starters then print("  from: " .. starters) end
	if r.en or r.eo then print("  to: " .. (r.en and NameList("npc", r.en) or NameList("object", r.eo))) end
	if r.obj and r.obj ~= "" then print("  " .. r.obj) end
	local need = {}
	for _, k in ipairs(R.Rows(r.kill, "id", "count")) do
		need[#need + 1] = (k.id < 0 and R.Name("object", -k.id) or R.Name("npc", k.id)) .. " x" .. k.count
	end
	for _, it in ipairs(R.Rows(r.item, "id", "count")) do need[#need + 1] = ItemText(it.id) .. " x" .. it.count end
	if #need > 0 then print("  needs: " .. table.concat(need, ", ")) end
	local rewards = {}
	for _, it in ipairs(R.Rows(r.rew, "id", "count")) do rewards[#rewards + 1] = ItemText(it.id) end
	for _, it in ipairs(R.Rows(r.ch, "id", "count")) do rewards[#rewards + 1] = ItemText(it.id) .. Gray(" (choice)") end
	if #rewards > 0 then print("  rewards: " .. table.concat(rewards, ", ")) end
end

function Describe.spell(id, r)
	local index = ns.Index.Get("Spell")
	local skill = r.skill and index and index.extra.skills and index.extra.skills[r.skill]
	ns.Print(("%s%s  %s"):format(r.n, r.sub and (" (" .. r.sub .. ")") or "", Gray((skill and (skill .. ", ") or "") .. "id " .. id)))
	if r.cr then print("  creates: " .. ItemText(r.cr[1]) .. (r.cr[2] > 1 and (" x" .. r.cr[2]) or "")) end
	local reagents = {}
	for _, re in ipairs(R.Rows(r.re, "id", "count")) do reagents[#reagents + 1] = re.count .. " " .. ItemText(re.id) end
	if #reagents > 0 then print("  reagents: " .. table.concat(reagents, ", ")) end
	local trainers = R.Rows(r.tb, "npc", "cost", "level", "skill")
	if #trainers > 0 then
		local ids = {}
		for i, t in ipairs(trainers) do ids[i] = t.npc end
		print("  trainers: " .. NameList("npc", ids))
	end
	if r.ti then print("  taught by: " .. NameList("item", r.ti)) end
end

function Describe.zone(id, r)
	local itype = ({ [0] = "zone", "dungeon", "raid", "battleground" })[r.itype or 0]
	ns.Print(("%s  %s"):format(r.n, Gray(("%s%s, id %d"):format(itype, (r.lmin and r.lmin > 0) and (", level " .. Levels(r.lmin, r.lmax)) or "", id))))
	print(("  %d creatures, %d objects, %d quests"):format(Count("npc", { zone = { [id] = true } }),
		Count("object", { zone = { [id] = true } }), Count("quest", { zone = { [id] = true } })))
	if r.fish then print(("  fishing: %d items"):format(#r.fish / 2)) end
end

function Describe.faction(id, r)
	ns.Print(("%s  %s"):format(r.n, Gray("id " .. id)))
	if r.desc then print("  " .. r.desc) end
	if r.kills then print(("  %d creatures give reputation"):format(#r.kills / 3)) end
	if r.quests then print(("  %d quests give reputation"):format(#r.quests / 2)) end
end

function C.Describe(kind, id)
	local def = Kinds.Get(kind)
	if not def then
		ns.Print("unknown kind '" .. tostring(kind) .. "'. Kinds: " .. table.concat(Kinds.order, ", "))
		return
	end
	local r = R.Get(def.key, id)
	if not r then
		ns.Print("no " .. def.one:lower() .. " with id " .. tostring(id) .. ".")
		return
	end
	Describe[def.key](id, r)
end

---------------------------------------------------------------------------
-- Find: search text -> results per kind
---------------------------------------------------------------------------
local function ResultLine(kind, index, pos)
	local id, name = index.ids[pos], index.names[pos]
	if kind == "item" then
		return ("%s %s"):format(ItemText(id), Gray(("ilvl %d, id %d"):format(index:Value(pos, "itemLevel"), id)))
	elseif kind == "npc" then
		return ("%s %s"):format(name, Gray(("level %s, id %d"):format(Levels(index:Value(pos, "minLevel"), index:Value(pos, "maxLevel")), id)))
	elseif kind == "quest" then
		return ("[%d] %s %s"):format(index:Value(pos, "level"), name, Gray("id " .. id))
	end
	return ("%s %s"):format(name, Gray("id " .. id))
end

function C.Find(text, kind)
	local results, problems = ns.Query.Search(text, kind)
	for _, p in ipairs(problems) do ns.Print(RED_FONT_COLOR:WrapTextInColorCode(p)) end
	if #results == 0 then
		ns.Print("nothing found for '" .. text .. "'.")
		return
	end
	for _, result in ipairs(results) do
		local def = Kinds.Get(result.kind)
		ns.Print(("%s: %d"):format(def.label, result.total))
		for n, pos in ipairs(result.positions) do
			if n > FIND_LIMIT then
				print("  " .. Gray(("... %d more; narrow it down, e.g. /gaz find %s %s"):format(result.total - FIND_LIMIT, def.nameWords[1], text)))
				break
			end
			print("  " .. ResultLine(result.kind, result.index, pos))
		end
	end
end

---------------------------------------------------------------------------
-- Self-test: the packed index against the records (checks large numbers survive the client's CBOR decoder)
---------------------------------------------------------------------------
local TESTS = {
	{ "Item", "item", { quality = "q", itemLevel = "il", requiredLevel = "rl", class = "c", subclass = "sc" } },
	{ "Npc", "npc", { minLevel = "lmin", maxLevel = "lmax", rank = "rank", zone = "zone" } },
	{ "Quest", "quest", { requiredLevel = "rl" } },
	{ "Object", "object", { gather = "gather", zone = "zone" } },
}

function C.Test(samples)
	samples = samples or 40
	local failures, checked = 0, 0
	for _, t in ipairs(TESTS) do
		local index = ns.Index.Get(t[1])
		if not index then
			ns.Print("test: no " .. t[1] .. " index")
			failures = failures + 1
		else
			for s = 1, samples do
				local pos = math.floor((s - 0.5) * index.n / samples) + 1
				local r = R.Get(t[2], index.ids[pos])
				for field, key in pairs(t[3]) do
					checked = checked + 1
					local want = r and r[key] or 0
					if type(want) == "number" and want < 0 then want = 0 end
					local got = index:Value(pos, field)
					if got ~= want and not (field == "zone" and t[1] == "Quest") then
						failures = failures + 1
						if failures <= 5 then
							ns.Print(("test: %s %d %s: index %s, record %s"):format(t[1], index.ids[pos], field, tostring(got), tostring(want)))
						end
					end
				end
			end
		end
	end
	ns.Print(("test: %d checks, %s"):format(checked, failures == 0 and GREEN_FONT_COLOR:WrapTextInColorCode("all passed")
		or RED_FONT_COLOR:WrapTextInColorCode(failures .. " failed")))
end

---------------------------------------------------------------------------
-- Debug
---------------------------------------------------------------------------
local function Debug()
	local S = ns.Store
	ns.Print("debug")
	print("  data:", S.Available() and "found" or "MISSING or unreadable (WorldGazetteer_Data, C_EncodingUtil)",
		" schema", S.Meta("Schema") or "?", " game build", S.Meta("GameBuild") or "?")
	print("  sources: CMaNGOS", S.Meta("ClassicSha") or "?", " QuestieDB", S.Meta("QuestieCommit") or "?",
		" Everloot", ns.Rates.AsOf() or "missing", "(" .. ns.Rates.SourceCount() .. " sources)")
	print("  counts:", S.Meta("Counts") or "?")
	local loaded = {}
	for _, key in ipairs(Kinds.order) do
		local def = Kinds[key]
		if ns.Index.IsLoaded(def.index) then
			local index = ns.Index.Get(def.index)
			loaded[#loaded + 1] = ("%s %d (%.0f ms)"):format(def.index, index and index.n or 0, ns.Index.decodeMs[def.index] or 0)
		end
	end
	print("  indexes loaded:", #loaded > 0 and table.concat(loaded, ", ") or "none yet")
	local st = S.stats
	print(("  records: %d read, %d decoded, %d errors, %.1f ms decoding, %d cached"):format(st.reads, st.decodes, st.errors, st.decodeMs, S.CacheSize()))
	UpdateAddOnMemoryUsage()
	print(("  memory: %.0f KB"):format(GetAddOnMemoryUsage(ADDON_NAME)))
	local ext = {}
	for owner in pairs(ns.extensions.menus) do ext[#ext + 1] = owner .. " (menu)" end
	for owner in pairs(ns.extensions.unitMenus) do ext[#ext + 1] = owner .. " (unit menu)" end
	for kind, owners in pairs(ns.extensions.pages) do
		for owner in pairs(owners) do ext[#ext + 1] = owner .. " (" .. kind .. " page)" end
	end
	print("  extensions:", #ext > 0 and table.concat(ext, ", ") or "none")
	if ns.UI and ns.UI.Debug then print("  ui:", ns.UI.Debug()) end
	local qapi = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted
	print("  completed quests:", ns.db.questStatus and "marked" or "off", qapi and "" or "(IsQuestFlaggedCompleted missing)")
	print("  last error:", ns.lastError or "none")
	for i = math.max(1, #ns.log - 9), #ns.log do print("   ", ns.log[i]) end
end

---------------------------------------------------------------------------
-- Slash command
---------------------------------------------------------------------------
local HELP = {
	"/gaz  - open or close the database window",
	"/gaz <text>  - search in the window: names, plus filters like  mobs lvl:20-30 zone:duskwood  or  items q:epic slot:2h",
	"/gaz <item|npc|object|quest|spell|zone|faction> <id, name or link>  - open its page",
	"/gaz target  - your target's page;  alt-click an item (bags, loot, chat links, ...)  - its page",
	"/gaz find <text>  - search everything, results in chat;  /gaz info <kind> <id>  - one entry in chat",
	"/gaz clearmap  - remove World Gazetteer's map pins;  /gaz options  - the options panel",
	"/gaz syntax  - the search filters",
	"/gaz debug  - data status, timings, memory and the last error",
	"/gaz test  - check the data index against the records",
}

local function Syntax()
	ns.Print("filters (key:value; lists with commas; ranges 20-30, 20+, <30):")
	for _, key in ipairs(Kinds.order) do
		local def = Kinds[key]
		local parts = {}
		for _, f in ipairs(def.filters) do parts[#parts + 1] = f.tokens[1] end
		if #parts > 0 then print(("  %s (%s): %s"):format(def.label, def.nameWords[1], table.concat(parts, ", "))) end
	end
	print("  any kind: id:<number>, kind:<kind>. Quotes keep spaces: zone:\"burning steppes\"")
end

-- "<id>", an item link or a name -> id of that kind
local function Resolve(kind, text)
	local id = tonumber(text) or tonumber(text:match("item:(%d+)") or "")
	if id then return id end
	local ids = WorldGazetteer.Query(text, kind)
	return ids[1]
end

SLASH_WORLDGAZETTEER1 = "/gaz"
SlashCmdList.WORLDGAZETTEER = function(msg)
	msg = strtrim(msg or "")
	local cmd, rest = msg:match("^(%S*)%s*(.-)$")
	cmd = cmd:lower()
	if cmd == "" then
		WorldGazetteer.Toggle()
	elseif cmd == "help" then
		for _, line in ipairs(HELP) do ns.Print(line) end
	elseif cmd == "debug" then
		ns.SafeCall("debug", Debug)
	elseif cmd == "test" then
		ns.SafeCall("test", C.Test, tonumber(rest))
	elseif cmd == "syntax" then
		Syntax()
	elseif cmd == "find" then
		ns.SafeCall("find", C.Find, rest)
	elseif cmd == "info" then
		local word, what = rest:match("^(%S+)%s+(.+)$")
		local kind = word and Kinds.FromWord(word)
		local id = kind and ns.SafeCall("resolve", Resolve, kind, what)
		if id then ns.SafeCall("describe", C.Describe, kind, id) else ns.Print("usage: /gaz info <kind> <id or name>") end
	elseif cmd == "options" or cmd == "config" then
		ns.Integrations.OpenOptions()
	elseif cmd == "clearmap" then
		ns.Map.Clear()
	elseif cmd == "target" then
		local id = WorldGazetteer.UnitNpcID("target")
		if id then WorldGazetteer.Open("npc", id) else ns.Print("target an NPC first.") end
	elseif cmd == "search" or cmd == "s" then
		WorldGazetteer.Search(rest)
	elseif Kinds.FromWord(cmd) and rest ~= "" then
		-- "/gaz npc 448", "/gaz item <link>", "/gaz npc hogger": its page when there's one match, else the search
		local kind = Kinds.FromWord(cmd)
		local id = tonumber(rest) or tonumber(rest:match("item:(%d+)") or "")
		if not id then
			local ids, total = WorldGazetteer.Query(rest, kind)
			if total == 1 then id = ids[1] end
		end
		if id then WorldGazetteer.Open(kind, id) else WorldGazetteer.Search(rest, kind) end
	else
		WorldGazetteer.Search(msg)
	end
end
