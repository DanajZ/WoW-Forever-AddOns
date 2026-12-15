local _, ns = ...

-- Quests from WorldGazetteer (record fields: tools/dropdata/worldgazetteer.py, "Q-<id>"), what limits
-- them for this character, what they need first, and the tasks they turn into:
--   pickup    talk to the quest giver (or loot the item that starts it)
--   objective kill / use / collect, at the best camp near the quest
--   turnin    talk to whoever ends it
-- task = { key, quest, kind = "pickup" | "objective" | "turnin", label, place = { uiMap, x, y, area, name },
--          sources = { { kind, id, weight } } (for camps), obj = { type, id, count, name } (objectives),
--          questOnly (an objective that only counts while the quest is in your log) }
local Q = {}
ns.Quests = Q
local P = ns.Places

local function API()
	local api = rawget(_G, "WorldGazetteer")
	return api and api.IsReady() and api or nil
end

-- ids only: a stray non-number (bad data) would break every WorldGazetteer lookup it reaches
local function AsList(v)
	if type(v) == "table" then
		local out = {}
		for _, x in ipairs(v) do
			if type(x) == "number" then out[#out + 1] = x end
		end
		return out
	end
	if type(v) == "number" and v ~= 0 then return { v } end
	return {}
end
Q.AsList = AsList

-- flat { a, b, a, b } -> { { a, b } }
local function Pairs(flat)
	local out = {}
	for i = 1, #(flat or {}) - 1, 2 do out[#out + 1] = { flat[i], flat[i + 1] } end
	return out
end

---------------------------------------------------------------------------
-- Records and names
---------------------------------------------------------------------------
function Q.Get(id)
	local api = API()
	return api and id and api.Get("quest", id) or nil
end

-- Items you chose to buy (at the auction house) instead of gathering: their objectives stay out
-- of the route. Per character, by item, so every quest that needs the item follows.
function Q.Buying(itemID)
	return ns.cdb and ns.cdb.buying and ns.cdb.buying[itemID] and true or false
end

-- Whether an item can be traded, so bought at the auction house: not soulbound when picked up and
-- not a quest item (WorldGazetteer's bind: 1 on pickup, 2 on equip, 3 on use, 4 quest item; the
-- client's GetItemInfo bindType uses the same numbers)
function Q.Tradeable(itemID)
	local api = API()
	local item = api and api.Get("item", itemID)
	local bind = item and (item.bind or 0)
	if not bind and C_Item and C_Item.GetItemInfo then
		bind = select(14, C_Item.GetItemInfo(itemID))
	end
	if not bind then return false end   -- unknown: don't offer it
	return bind ~= 1 and bind ~= 4
end

-- How many of an item are in your bank (0 with the option off). The client may only know while
-- the bank is open, so what it held when it was last open (ns.cdb.bank, Plan.lua) counts too.
function Q.BankCount(itemID)
	if not (ns.db and ns.db.bankItems) then return 0 end
	local live = 0
	if C_Item and C_Item.GetItemCount then
		local ok, all = pcall(C_Item.GetItemCount, itemID, true)
		local ok2, bags = pcall(C_Item.GetItemCount, itemID)
		if ok and ok2 and all and bags then live = math.max(all - bags, 0) end
	end
	if ns.bankOpen then return live end
	return math.max(live, ns.cdb and ns.cdb.bank and ns.cdb.bank[itemID] or 0)
end

local function BagCount(itemID)
	return C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID) or 0
end

-- The items a quest asks for (not the ones it hands you): { { id, count, name, tradeable } }
function Q.ItemObjectives(id)
	local r = Q.Get(id)
	local out = {}
	if not r then return out end
	local provided = {}
	for _, row in ipairs(Pairs(r.srcitem)) do provided[row[1]] = true end
	for _, row in ipairs(Pairs(r.item)) do
		if not provided[row[1]] then
			out[#out + 1] = { id = row[1], count = row[2] or 1, name = P.Name("item", row[1]), tradeable = Q.Tradeable(row[1]) }
		end
	end
	return out
end

-- What the item a quest hands you takes to use (Skeleton Key Mold: 2 Thorium Bar), which the quest
-- log never lists (WorldGazetteer's mats, a count per use). mfor names the objective the use leads
-- to: once you have that, nothing more is needed, and when each use makes a known number of it
-- the count covers the uses still missing. Otherwise it's "per use".
-- { { name, have, need, perUse, items = { { id, need } } } }, from your bags. Items of one name
-- count together (the eight chapters of Draconic for Dummies).
function Q.Materials(id)
	local r = Q.Get(id)
	local out, byName = {}, {}
	if not (r and r.mats) then return out end
	local uses, perUse = 1, true
	if r.mfor then
		local objective, made = r.mfor[1], r.mfor[2] or 0
		for _, row in ipairs(Pairs(r.item)) do
			if row[1] == objective then
				local missing = (row[2] or 1) - BagCount(objective)
				if missing <= 0 then return out end
				if made > 0 then uses, perUse = math.ceil(missing / made), false end
			end
		end
	end
	for _, row in ipairs(Pairs(r.mats)) do
		local itemID, need = row[1], (row[2] or 1) * uses
		local name = P.Name("item", itemID)
		local m = byName[name]
		if not m then
			m = { name = name, have = 0, need = 0, perUse = perUse, items = {} }
			byName[name] = m
			out[#out + 1] = m
		end
		m.need = m.need + need
		m.have = m.have + math.min(BagCount(itemID), need)
		m.items[#m.items + 1] = { id = itemID, need = need }
	end
	return out
end

-- How many of one material are needed now (nil: none any more)
local function MaterialNeed(quest, itemID)
	for _, m in ipairs(Q.Materials(quest)) do
		for _, item in ipairs(m.items) do
			if item.id == itemID then return item.need end
		end
	end
end

-- A quest's materials that can be bought: { { id, name, tradeable } }
function Q.MaterialItems(id)
	local r = Q.Get(id)
	local out = {}
	for _, row in ipairs(Pairs(r and r.mats)) do
		out[#out + 1] = { id = row[1], name = P.Name("item", row[1]), tradeable = Q.Tradeable(row[1]) }
	end
	return out
end

-- The label of a quest's event objective (a scripted event, an escort or an area to explore:
-- SpecialFlags 2), or nil when it has none. The quest log shows it as its own line, the EndText
-- ("Milked"); without one, the first sentence of the objectives text stands in.
local EVENT_FLAG = 2
function Q.EventObjective(r)
	if not (r and r.sflags and bit.band(r.sflags, EVENT_FLAG) ~= 0) then return nil end
	if type(r.endt) == "string" and r.endt ~= "" then return r.endt end
	local text = type(r.obj) == "string" and r.obj:match("^%s*([^%.!\n]+)")
	if text and #text > 0 then
		if #text > 70 then text = text:sub(1, 67) .. "..." end
		return text
	end
	return "Complete the quest's event"
end

function Q.Name(id)
	local r = Q.Get(id)
	if r and r.n then return r.n end
	local title = C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)
	return title or ("Quest " .. tostring(id))
end

-- "[12] Name"
function Q.Label(id)
	local r = Q.Get(id)
	local lvl = r and r.lvl
	return ((lvl and lvl > 0) and ("[" .. lvl .. "] ") or "") .. Q.Name(id)
end

---------------------------------------------------------------------------
-- Status on this character
---------------------------------------------------------------------------
function Q.IsCompleted(id)
	return C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(id) or false
end

function Q.InLog(id)
	return C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(id) ~= nil or false
end

function Q.ReadyToTurnIn(id)
	if not Q.InLog(id) then return false end
	if C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(id) then return true end
	return C_QuestLog.IsComplete and C_QuestLog.IsComplete(id) or false
end

function Q.IsRepeatable(id)
	local r = Q.Get(id)
	return r and r.sflags and bit.band(r.sflags, 1) ~= 0 or false
end

-- "done" | "ready" (in your log, complete) | "log" | "new"
function Q.Status(id)
	if Q.InLog(id) then return Q.ReadyToTurnIn(id) and "ready" or "log" end
	if Q.IsCompleted(id) and not Q.IsRepeatable(id) then return "done" end
	return "new"
end

Q.STATUS_TEXT = { done = "completed", ready = "ready to turn in", log = "in your quest log", new = "not started" }

---------------------------------------------------------------------------
-- Alternatives (exclusive quests)
---------------------------------------------------------------------------
-- The quests only one of which can ever be done together with this one, such as the two
-- versions of A Taste of Flame (4022 with the molt, 4023 without). From WorldGazetteer's xto; data
-- without it falls back to the CMaNGOS exclusive group, when that group is named after a member.
function Q.Alternatives(id)
	local r = Q.Get(id)
	local out, seen = {}, { [id] = true }
	if not r then return out end
	local function Add(q)
		if q and q > 0 and not seen[q] then
			seen[q] = true
			out[#out + 1] = q
		end
	end
	for _, q in ipairs(AsList(r.xto)) do Add(q) end
	local group = type(r.excl) == "number" and r.excl or 0
	if group > 0 then
		local g = Q.Get(group)
		if g and g.excl == group then Add(group) end
	end
	return out
end

function Q.AreAlternatives(a, b)
	if a == b then return false end
	for _, q in ipairs(Q.Alternatives(a)) do
		if q == b then return true end
	end
	for _, q in ipairs(Q.Alternatives(b)) do
		if q == a then return true end
	end
	return false
end

-- "[54] A Taste of Flame (#4022)": tells same-named quests apart
function Q.LabelWithID(id)
	return Q.Label(id) .. " (#" .. id .. ")"
end

---------------------------------------------------------------------------
-- Limitations
---------------------------------------------------------------------------
local QUEST_TYPE = {
	[1] = "Group quest (elite)", [21] = "Life quest", [41] = "PvP quest", [62] = "Raid quest", [81] = "Dungeon quest",
	[82] = "World event quest", [83] = "Legendary quest", [84] = "Escort quest", [85] = "Heroic quest",
}
local SKILLS = {
	[129] = "First Aid", [164] = "Blacksmithing", [165] = "Leatherworking", [171] = "Alchemy", [182] = "Herbalism",
	[185] = "Cooking", [186] = "Mining", [197] = "Tailoring", [202] = "Engineering", [333] = "Enchanting",
	[356] = "Fishing", [393] = "Skinning", [633] = "Lockpicking", [40] = "Poisons", [762] = "Riding",
}

local function ClassName(classID)
	local info = C_CreatureInfo and C_CreatureInfo.GetClassInfo and C_CreatureInfo.GetClassInfo(classID)
	return info and info.className
end

local function RaceName(raceID)
	local info = C_CreatureInfo and C_CreatureInfo.GetRaceInfo and C_CreatureInfo.GetRaceInfo(raceID)
	return info and info.raceName
end

-- Names of the set bits of a class or race mask, as "Mage, Warlock"
local function MaskNames(mask, nameOf)
	local names = {}
	for i = 1, 32 do
		if bit.band(mask, 2 ^ (i - 1)) ~= 0 then
			local name = nameOf(i)
			if name then names[#names + 1] = name end
		end
	end
	return table.concat(names, ", ")
end

-- Your rank in a profession (by skill line), or nil when you don't have it or the client can't tell
local function ProfessionRank(skillLine)
	if not (GetProfessions and GetProfessionInfo) then return nil end
	local ok, a, b, c, d, e, f = pcall(GetProfessions)
	if not ok then return nil end
	for _, index in ipairs({ a, b, c, d, e, f }) do
		local ok2, _, _, rank, _, _, _, line = pcall(GetProfessionInfo, index)
		if ok2 and line == skillLine then return rank end
	end
	return nil
end

local function SkillName(skillLine)
	if C_TradeSkillUI and C_TradeSkillUI.GetTradeSkillDisplayName then
		local ok, name = pcall(C_TradeSkillUI.GetTradeSkillDisplayName, skillLine)
		if ok and name and name ~= "" then return name end
	end
	return SKILLS[skillLine] or ("skill " .. skillLine)
end

-- Everything that limits a quest for this character: { { text, blocking } }.
-- blocking: you can't do it at all (wrong class, race or faction, too high level, already done);
-- the route leaves it out. The rest are warnings.
function Q.Limits(id)
	local out = {}
	local function Add(text, blocking) out[#out + 1] = { text = text, blocking = blocking or false } end
	local r = Q.Get(id)
	if not r then
		Add("Not in World Gazetteer: where it starts and ends is unknown", true)
		return out
	end
	local level = UnitLevel("player")
	local _, _, classID = UnitClass("player")
	local _, _, raceID = UnitRace("player")
	local faction = UnitFactionGroup("player")

	local completed = Q.IsCompleted(id) and not Q.IsRepeatable(id) and not Q.InLog(id)
	if completed then Add("You have already completed it", true) end
	if not completed and not Q.InLog(id) then
		for _, alt in ipairs(Q.Alternatives(id)) do
			if Q.InLog(alt) then
				Add("You have " .. Q.LabelWithID(alt) .. " in your quest log instead: only one of them can be done", true)
				break
			elseif Q.IsCompleted(alt) and not Q.IsRepeatable(alt) then
				Add("You did " .. Q.LabelWithID(alt) .. " instead: only one of them can be done", true)
				break
			end
		end
		for _, q in ipairs(AsList(r.auc)) do
			if Q.IsCompleted(q) then
				Add("No longer offered once you have done " .. Q.Label(q), true)
				break
			end
		end
	end
	if r.classes and r.classes > 0 and classID and bit.band(r.classes, 2 ^ (classID - 1)) == 0 then
		local names = MaskNames(r.classes, ClassName)
		Add("Class quest: only for " .. (names ~= "" and names or "other classes"), true)
	end
	local side = r.side or 0
	if side == 1 and faction ~= "Alliance" then
		Add("Alliance only", true)
	elseif side == 2 and faction ~= "Horde" then
		Add("Horde only", true)
	elseif r.races and r.races > 0 and raceID and raceID <= 32 and bit.band(r.races, 2 ^ (raceID - 1)) == 0 then
		local names = MaskNames(r.races, RaceName)
		Add("Race quest: only for " .. (names ~= "" and names or "other races"), true)
	end
	if r.maxl and r.maxl > 0 and level > r.maxl then Add(("Only up to level %d (you are %d)"):format(r.maxl, level), true) end
	if r.rl and r.rl > level then Add(("Requires level %d (you are %d)"):format(r.rl, level)) end
	if r.lvl and r.lvl > 0 and r.lvl - level >= 5 then Add(("Quest level %d: hard at your level"):format(r.lvl)) end
	if r.type and QUEST_TYPE[r.type] then Add(QUEST_TYPE[r.type]) end
	if r.players and r.players > 1 then Add(("Suggested group: %d players"):format(r.players)) end
	if type(r.skill) == "table" and r.skill[1] then
		local rank = ProfessionRank(r.skill[1])
		local need = r.skill[2] or 0
		if not rank or rank < need then
			Add(("Requires %s%s"):format(SkillName(r.skill[1]), need > 0 and (" " .. need) or ""))
		end
	end
	if type(r.mrep) == "table" and r.mrep[1] then
		local api = API()
		Add("Requires reputation with " .. (api and api.Name("faction", r.mrep[1]) or ("faction " .. r.mrep[1])))
	end
	if r.time and r.time > 0 then Add(("Timed: %s"):format(ns.Travel.TimeText(r.time))) end
	if r.si and #AsList(r.si) > 0 and #AsList(r.sn) + #AsList(r.so) == 0 then
		Add("Starts from an item: " .. P.Name("item", AsList(r.si)[1]))
	end
	if Q.IsRepeatable(id) then Add("Repeatable") end
	return out
end

-- A dungeon or raid quest: marked so in the data, or with something to do inside an instance
function Q.IsInstanceQuest(id, tasks)
	local r = Q.Get(id)
	if r and (r.type == 81 or r.type == 62) then return true end
	for _, t in ipairs(tasks or {}) do
		if t.dungeon then return true end
	end
	return false
end

function Q.Blocked(id)
	for _, l in ipairs(Q.Limits(id)) do
		if l.blocking then return true end
	end
	return false
end

---------------------------------------------------------------------------
-- Prerequisites
---------------------------------------------------------------------------
-- The quests this one needs first that this character hasn't done:
-- { { id, need = "done" (turned in) | "active" (in your log at the same time) } }.
-- One-of lists (QuestieDB's preQuestSingle, CMaNGOS PrevQuestId) are met by any one; the first
-- one you can do (preferring one in `preferred`) is the one asked for. preQuestGroup needs all.
function Q.Prereqs(id, preferred)
	local r = Q.Get(id)
	local out = {}
	if not r then return out end
	local seen = {}
	local function Need(q, need)
		if q and q > 0 and q ~= id and not seen[q] then
			seen[q] = true
			out[#out + 1] = { id = q, need = need }
		end
	end
	local single = {}
	for _, q in ipairs(AsList(r.ps)) do single[#single + 1] = q end
	if r.prev and r.prev > 0 then single[#single + 1] = r.prev end
	if #single > 0 then
		local met = false
		for _, q in ipairs(single) do
			if Q.IsCompleted(q) then met = true end
		end
		if not met then
			local pick
			for _, q in ipairs(single) do
				if not pick and preferred and preferred[q] then pick = q end
			end
			for _, q in ipairs(single) do
				if not pick and Q.Get(q) and not Q.Blocked(q) then pick = q end
			end
			Need(pick or single[1], "done")
		end
	end
	for _, q in ipairs(AsList(r.pg)) do
		if not Q.IsCompleted(q) then Need(q, "done") end
	end
	if r.prev and r.prev < 0 then
		local q = -r.prev
		if not Q.IsCompleted(q) and not Q.InLog(q) then Need(q, "active") end
	end
	-- objective items that only another quest gives (The Green Hills of Stranglethorn: each
	-- chapter is the reward of its own quest): one of those quests, turned in first
	local provided = {}
	for _, row in ipairs(Pairs(r.srcitem)) do provided[row[1]] = true end
	for _, row in ipairs(Pairs(r.item)) do
		local itemID, count = row[1], row[2] or 1
		local from = not provided[itemID] and Q.OnlyFromQuests(itemID)
		local have = C_Item and C_Item.GetItemCount and (C_Item.GetItemCount(itemID) or 0) >= count
		if from and not have then
			local pick, done = nil, false
			for _, q in ipairs(from) do
				if q ~= id and Q.IsCompleted(q) then done = true end
			end
			if not done then
				for _, q in ipairs(from) do
					if not pick and q ~= id and preferred and preferred[q] then pick = q end
				end
				for _, q in ipairs(from) do
					if not pick and q ~= id and Q.Get(q) and not Q.Blocked(q) then pick = q end
				end
				Need(pick, "done")
			end
		end
	end
	return out
end

-- The quests that reward an item nothing drops, holds or sells (WorldGazetteer's rew), or nil
function Q.OnlyFromQuests(itemID)
	local api = API()
	local item = api and api.Get("item", itemID)
	if not (item and type(item.rew) == "table" and #item.rew > 0) then return nil end
	if (type(item.src) == "table" and #item.src > 0) or (type(item.qsrc) == "table" and #item.qsrc > 0)
		or (type(item.ven) == "table" and #item.ven > 0) then
		return nil
	end
	return AsList(item.rew)
end

---------------------------------------------------------------------------
-- Tasks
---------------------------------------------------------------------------
local SOURCE_KIND = { kill = "npc", skin = "npc", pickpocket = "npc", object = "object" }
local GOOD_SOURCE = 0.25   -- drop sources with at least this share of the best chance are camp candidates

-- Where to get an item: camp sources { { kind, id, weight } }, whether it only drops on the quest,
-- and vendors (NPC ids) when nothing drops it
local function ItemSources(itemID)
	local api = API()
	local sources, questOnly = {}, false
	local ok, list = false, nil
	if api then ok, list = pcall(api.ItemSources, itemID) end
	local best = 0
	for _, s in ipairs(ok and list or {}) do
		if SOURCE_KIND[s.kind] and s.chance > best then best = s.chance end
	end
	for _, s in ipairs(ok and list or {}) do
		if SOURCE_KIND[s.kind] and s.chance >= best * GOOD_SOURCE then
			sources[#sources + 1] = { kind = SOURCE_KIND[s.kind], id = s.id, weight = math.max(s.chance, 0.01) }
			if s.quest then questOnly = true end
		end
	end
	local vendors = {}
	local item = api and api.Get("item", itemID)
	if #sources == 0 and item and type(item.qsrc) == "table" then
		-- QuestieDB's droppers (no chance known; quest items that drop only on the quest). A
		-- container that holds it (kind 5) counts by what drops or holds the container.
		local function Add(code, id, depth)
			if code == 1 then
				sources[#sources + 1] = { kind = "npc", id = id, weight = 1 }
			elseif code == 4 then
				sources[#sources + 1] = { kind = "object", id = id, weight = 1 }
			elseif code == 5 and depth == 0 then
				local box = api.Get("item", id)
				local src = box and box.src or {}            -- triples: kind, id, chance
				for i = 1, #src - 2, 3 do Add(src[i], src[i + 1], 1) end
				for _, row in ipairs(Pairs(box and box.qsrc)) do Add(row[1], row[2], 1) end
			end
		end
		for _, row in ipairs(Pairs(item.qsrc)) do Add(row[1], row[2], 0) end
		if #sources > 0 then questOnly = true end
	end
	if item and item.ven then
		for _, row in ipairs(Pairs(item.ven)) do vendors[#vendors + 1] = row[1] end
	end
	return sources, questOnly, vendors
end

local function Midpoint(a, b)
	if a and b and a.w and b.w and a.w.c == b.w.c then
		return { c = a.w.c, x = (a.w.x + b.w.x) / 2, y = (a.w.y + b.w.y) / 2 }
	end
	return (a and a.w) or (b and b.w)
end

local function Targets(kind, ids)
	local out = {}
	for _, id in ipairs(ids) do out[#out + 1] = { kind = kind, id = id } end
	return out
end

-- The tasks of a quest, and notes on what couldn't be placed: tasks, notes.
-- `here`: your world position, to pick between several quest givers.
function Q.Tasks(id, here)
	local r = Q.Get(id)
	local tasks, notes = {}, {}
	if not r then return tasks, notes end
	local function Note(text) notes[#notes + 1] = text end
	local starters = Targets("npc", AsList(r.sn))
	for _, t in ipairs(Targets("object", AsList(r.so))) do starters[#starters + 1] = t end
	local enders = Targets("npc", AsList(r.en))
	for _, t in ipairs(Targets("object", AsList(r.eo))) do enders[#enders + 1] = t end

	-- a quest set inside a dungeon (WorldGazetteer's inside, from the pipeline's overrides): pickup and
	-- turn-in are part of that dungeon's run, even when the NPC also has spawns outside
	local setInside = type(r.inside) == "number" and P.DungeonEntrance(r.inside, here) or nil

	-- pickup: the quest giver nearest you, else the item that starts it
	local pickup, why, entrance
	if setInside and #starters > 0 then
		pickup = setInside
		tasks[#tasks + 1] = { kind = "pickup", label = "Pick up inside " .. setInside.name .. " from " .. P.Name(starters[1].kind, starters[1].id),
			place = setInside, dungeon = true }
	elseif #starters > 0 then
		pickup, why, entrance = P.Fixed(starters, here)
		if pickup then
			tasks[#tasks + 1] = { kind = "pickup", label = "Pick up from " .. pickup.name, place = pickup }
		elseif entrance then
			-- the quest giver is inside a dungeon: the step is its entrance
			pickup = entrance
			tasks[#tasks + 1] = { kind = "pickup", label = "Pick up inside " .. entrance.name, place = entrance, dungeon = true }
		else
			Note("Quest giver: " .. why)
		end
	elseif #AsList(r.si) > 0 then
		local itemID = AsList(r.si)[1]
		local sources = ItemSources(itemID)
		pickup, why = P.Camp(sources, here)
		if pickup then
			tasks[#tasks + 1] = { kind = "pickup", label = "Loot " .. P.Name("item", itemID) .. " (starts the quest)",
				place = pickup, sources = sources, startItem = itemID }
		else
			Note(P.Name("item", itemID) .. " (starts the quest): " .. (why or "no known source"))
		end
	else
		Note("No known quest giver")
	end

	-- turn-in: whoever ends it nearest the pickup
	local turnin, turninInside
	if setInside and #enders > 0 then
		turnin, turninInside = setInside, true
	elseif #enders > 0 then
		turnin, why, entrance = P.Fixed(enders, pickup and pickup.w or here)
		if not turnin and entrance then turnin, turninInside = entrance, true end
		if not turnin then Note("Turn-in: " .. why) end
	else
		Note("No known turn-in")
	end

	-- objectives: camps near the quest
	local near = Midpoint(pickup, turnin) or here
	-- a dungeon or raid quest farms inside when the instance beats the camps outside (Places.Camp)
	local insideOk = setInside ~= nil or r.type == 81 or r.type == 62
	local provided = {}
	for _, row in ipairs(Pairs(r.srcitem)) do provided[row[1]] = true end
	-- objectives only inside a dungeon: one "Run <dungeon>" task per dungeon, at its entrance
	local dungeons = {}
	local function Inside(door, label, obj)
		local d = dungeons[door.area]
		if not d then
			d = { kind = "objective", place = door, questOnly = true, dungeon = true, objs = {}, parts = {} }
			dungeons[door.area] = d
			tasks[#tasks + 1] = d
		end
		tinsert(d.objs, obj)
		tinsert(d.parts, label)
		d.label = (door.raid and "Raid " or "Run ") .. door.name .. ": " .. table.concat(d.parts, ", ")
	end
	-- An objective with no location of its own (an item a scripted event gives, a crafted item, a
	-- spell to cast) is never dropped: a turn-in straight after the pickup would skip it.
	--   * in a quest whose zone is a dungeon (The God Hakkar: Sunken Temple): part of that run
	--   * else a step at the quest giver (or the turn-in), saying where it comes from if known
	--   * only a quest with neither stays a note
	local questDoor
	local fallback = pickup or turnin
	local function Unplaced(label, obj, reason, hint)
		if questDoor == nil then
			questDoor = (type(r.zone) == "number" and r.zone > 0 and P.DungeonEntrance(r.zone, near)) or false
		end
		if questDoor then
			Inside(questDoor, label, obj)
		elseif fallback then
			tasks[#tasks + 1] = { kind = "objective", label = label .. " (" .. (hint or "location unknown: see the quest text") .. ")",
				place = fallback, questOnly = true, obj = obj, unknown = true }
			Note(label .. ": " .. reason .. "; a step at " .. fallback.name)
		else
			Note(label .. ": " .. reason)
		end
	end
	for _, row in ipairs(Pairs(r.kill)) do
		local target, count = row[1], row[2] or 1
		local kind = target < 0 and "object" or "npc"
		local tid = math.abs(target)
		local name = P.Name(kind, tid)
		local sources = { { kind = kind, id = tid, weight = 1 } }
		local place, whyNot, inside = P.Camp(sources, near, insideOk)
		local label = (kind == "object" and "Use " or "Kill ") .. name .. (count > 1 and (" x" .. count) or "")
		local obj = { type = kind == "object" and "object" or "monster", id = tid, count = count, name = name }
		if place then
			tasks[#tasks + 1] = { kind = "objective", label = label, place = place, sources = sources, questOnly = true, obj = obj }
		elseif inside then
			Inside(inside, label, obj)
		else
			Unplaced(label, obj, whyNot)
		end
	end
	for _, row in ipairs(Pairs(r.item)) do
		local itemID, count = row[1], row[2] or 1
		-- some in the bank: a stop at a banker (placed by the planner like a purchase); enough there
		-- and nothing else is needed
		local banked = not provided[itemID] and Q.BankCount(itemID) or 0
		local short = count - BagCount(itemID)
		if banked > 0 and short > 0 then
			local name = P.Name("item", itemID)
			local take = math.min(banked, short)
			tasks[#tasks + 1] = { kind = "objective", bank = true, label = "Take " .. name .. (take > 1 and (" x" .. take) or "") .. " from the bank",
				obj = { type = "item", id = itemID, count = count, name = name } }
		end
		-- nothing more when the bank covers it or the quest hands it to you
		local needed = not provided[itemID] and not (banked > 0 and banked >= short)
		if needed and Q.Buying(itemID) and Q.Tradeable(itemID) then
			-- placed by the planner at the auction house that costs the route the least (Plan.lua)
			local name = P.Name("item", itemID)
			tasks[#tasks + 1] = { kind = "objective", buy = true, label = "Buy " .. name .. (count > 1 and (" x" .. count) or "") .. " at the auction house",
				obj = { type = "item", id = itemID, count = count, name = name } }
		elseif needed then
			local name = P.Name("item", itemID)
			local sources, questOnly, vendors = ItemSources(itemID)
			local place, whyNot, inside = nil, "no known source", nil
			local label = "Collect " .. name .. (count > 1 and (" x" .. count) or "")
			if #sources > 0 then
				place, whyNot, inside = P.Camp(sources, near, insideOk)
				if place then label = label .. " from " .. place.name end
			elseif #vendors > 0 then
				place, whyNot = P.Fixed(Targets("npc", vendors), near)
				if place then
					label = "Buy " .. name .. (count > 1 and (" x" .. count) or "") .. " from " .. place.name
					sources = nil
				end
			end
			local obj = { type = "item", id = itemID, count = count, name = name }
			if place then
				tasks[#tasks + 1] = { kind = "objective", label = label, place = place, sources = sources, questOnly = questOnly, obj = obj }
			elseif inside then
				Inside(inside, label, obj)
			else
				local from = Q.OnlyFromQuests(itemID)
				Unplaced(label, obj, whyNot or "no known source", from and ("reward of " .. Q.Name(from[1])))
			end
		end
	end
	-- materials you chose to buy: an auction house stop before the quest's next step (Plan.lua)
	for _, m in ipairs(Q.Materials(id)) do
		for _, item in ipairs(m.items) do
			if Q.Buying(item.id) and Q.Tradeable(item.id) and BagCount(item.id) < item.need then
				tasks[#tasks + 1] = { kind = "objective", buy = true, mat = true,
					label = "Buy " .. m.name .. (item.need > 1 and (" x" .. item.need) or "") .. " at the auction house",
					obj = { type = "item", id = item.id, count = item.need, name = m.name } }
			end
		end
	end
	for _, spell in ipairs(AsList(r.cast)) do
		Unplaced("Cast " .. P.Name("spell", spell), nil, "no location", "where the quest text says")
	end
	if type(r.rrep) == "table" and r.rrep[1] then
		Note("Reputation objective with " .. P.Name("faction", r.rrep[1]) .. ": no location")
	end
	local event = Q.EventObjective(r)
	if event then
		-- a scripted event or an area to explore (Mother's Milk: get poisoned by Mother Smolderweb),
		-- on top of any kills and items: the quest log has it as its own line, so it's tracked there
		local obj = { type = "event", name = r.endt ~= "" and r.endt or nil, count = 1 }
		-- where it happens, when QuestieDB knows (its triggerEnd: Scarlet Diversions' command tent)
		local place, door = P.EventPlace(r.te, near)
		if place then
			tasks[#tasks + 1] = { kind = "objective", label = event, place = place, questOnly = true, obj = obj }
		elseif door then
			Inside(door, event, obj)
		else
			Unplaced(event, obj, "no location")
		end
	elseif #AsList(r.kill) + #AsList(r.item) == 0 and r.ot and #r.ot > 0 and #AsList(r.cast) == 0 then
		-- objectives the database has only as text
		Unplaced(tostring(r.ot[1]), nil, "no location")
	end

	if turnin then
		tasks[#tasks + 1] = { kind = "turnin", label = turninInside and ("Turn in inside " .. turnin.name) or ("Turn in to " .. turnin.name),
			place = turnin, dungeon = turninInside }
	end
	local n = 0
	for _, t in ipairs(tasks) do
		t.quest = id
		if t.bank then
			t.key = id .. ":bank" .. t.obj.id
		elseif t.mat then
			t.key = id .. ":mat" .. t.obj.id
		elseif t.kind == "objective" then
			n = n + 1
			t.key = id .. ":o" .. n
		else
			t.key = id .. ":" .. t.kind
		end
	end
	return tasks, notes
end

---------------------------------------------------------------------------
-- Progress
---------------------------------------------------------------------------
-- The quest log's objective for a task's objective: matched by name, else by type and order
local function LogObjective(task)
	if not (C_QuestLog.GetQuestObjectives and task.obj) then return nil end
	local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, task.quest)
	if not (ok and type(objectives) == "table") then return nil end
	local name = task.obj.name and task.obj.name:lower()
	if name then
		for _, o in ipairs(objectives) do
			if o.text and o.text:lower():find(name, 1, true) then return o end
		end
	end
	-- an event objective (Q.EventObjective) without a name match: the log's line that is none of
	-- the kinds the database lists (its type is "event" or "log", depending on the client)
	if task.obj.type == "event" then
		local listed = { monster = true, item = true, object = true, reputation = true, spell = true }
		for _, o in ipairs(objectives) do
			if not listed[o.type] then return o end
		end
		return nil
	end
	-- by order among the objectives of the same type
	local nth = 0
	local r = Q.Get(task.quest)
	local list = task.obj.type == "item" and Pairs(r and r.item) or Pairs(r and r.kill)
	for _, row in ipairs(list) do
		if task.obj.type ~= "item" then
			local isObject = row[1] < 0
			if isObject == (task.obj.type == "object") then nth = nth + 1 end
		else
			nth = nth + 1
		end
		if math.abs(row[1]) == task.obj.id then break end
	end
	local seen = 0
	for _, o in ipairs(objectives) do
		if o.type == task.obj.type then
			seen = seen + 1
			if seen == nth then return o end
		end
	end
	return nil
end

-- A dungeon task's objectives, all finished?
local function DungeonDone(task)
	if #task.objs == 0 then return false end  -- nothing to check: done when the quest is (Q.TaskDone)
	for _, obj in ipairs(task.objs) do
		local _, _, finished = Q.Progress({ quest = task.quest, obj = obj })
		if not finished then return false end
	end
	return true
end

-- have, need for an objective task (nil when unknown; a dungeon task: how many of its objectives are done)
function Q.Progress(task)
	-- a material to buy isn't a quest log objective: count it in your bags
	if task.mat then
		local have, need = BagCount(task.obj.id), MaterialNeed(task.quest, task.obj.id) or task.obj.count
		return have, need, have >= need
	end
	if task.objs then
		local done = 0
		for _, obj in ipairs(task.objs) do
			local _, _, finished = Q.Progress({ quest = task.quest, obj = obj })
			if finished then done = done + 1 end
		end
		return nil, nil, #task.objs > 0 and done == #task.objs
	end
	if not task.obj then return nil end
	if Q.InLog(task.quest) then
		local o = LogObjective(task)
		if o then return o.numFulfilled or 0, o.numRequired or task.obj.count, o.finished end
	end
	if task.obj.type == "item" and C_Item and C_Item.GetItemCount then
		local have = C_Item.GetItemCount(task.obj.id) or 0
		return have, task.obj.count, have >= task.obj.count
	end
	return nil
end

-- Whether a task is done for this character right now
function Q.TaskDone(task)
	local id = task.quest
	if Q.IsCompleted(id) and not Q.InLog(id) and not Q.IsRepeatable(id) then return true end
	if task.kind == "turnin" then return false end
	if task.mat then
		local need = MaterialNeed(id, task.obj.id)
		return (Q.InLog(id) and Q.ReadyToTurnIn(id)) or not need or BagCount(task.obj.id) >= need
	end
	-- a bank stop: done once there's nothing more to take out, or you have them all
	if task.bank then return BagCount(task.obj.id) >= task.obj.count or Q.BankCount(task.obj.id) == 0 end
	if Q.InLog(id) then
		if task.kind == "pickup" then return true end
		if Q.ReadyToTurnIn(id) then return true end
	elseif task.kind == "pickup" then
		return false
	end
	-- before pickup only items you can gather early count
	if not Q.InLog(id) and task.questOnly then return false end
	if task.objs then return DungeonDone(task) end
	local _, _, finished = Q.Progress(task)
	return finished == true
end
