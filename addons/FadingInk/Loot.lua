local _, ns = ...

---------------------------------------------------------------------------
-- Loot message kinds
---------------------------------------------------------------------------
-- Item Loot (CHAT_MSG_LOOT) mixes many kinds of lines: roll choices (need,
-- greed, pass, ...), roll results, who won, and who looted what. We tell them
-- apart by matching the line against the client's own format strings
-- (LOOT_ROLL_PASSED = "%s passed on: %s", ...), so it works in any locale.
-- Strings missing on this client are skipped.
--
-- Kinds the player ticks under "Hide loot messages" are dropped before they
-- reach the chat window, with a chat message event filter.

ns.LOOT_KINDS = {
	{ key = "pass", label = "Pass", tip = "\"X passed on\", automatic passes and \"Everyone passed on\".",
		strings = { "LOOT_ROLL_PASSED", "LOOT_ROLL_PASSED_SELF", "LOOT_ROLL_PASSED_AUTO", "LOOT_ROLL_PASSED_AUTO_FEMALE",
			"LOOT_ROLL_PASSED_SELF_AUTO", "LOOT_ROLL_ALL_PASSED" } },
	{ key = "greed", label = "Greed", tip = "\"X has selected Greed\" and \"Greed Roll - N for item by X\".",
		strings = { "LOOT_ROLL_GREED", "LOOT_ROLL_GREED_SELF", "LOOT_ROLL_ROLLED_GREED" } },
	{ key = "disenchant", label = "Disenchant", tip = "\"X has selected Disenchant\" and Disenchant roll results.",
		strings = { "LOOT_ROLL_DISENCHANT", "LOOT_ROLL_DISENCHANT_SELF", "LOOT_ROLL_ROLLED_DE" } },
	{ key = "transmog", label = "Transmog", tip = "Transmog roll choices and results.",
		strings = { "LOOT_ROLL_TRANSMOG", "LOOT_ROLL_TRANSMOG_SELF", "LOOT_ROLL_ROLLED_TRANSMOG" } },
	{ key = "need", label = "Need", tip = "\"X has selected Need\" and \"Need Roll - N for item by X\".",
		strings = { "LOOT_ROLL_NEED", "LOOT_ROLL_NEED_SELF", "LOOT_ROLL_ROLLED_NEED", "LOOT_ROLL_ROLLED_NEED_ROLE_BONUS" } },
	{ key = "won", label = "Roll won", tip = "\"X won: item\" and \"You won: item\".",
		strings = { "LOOT_ROLL_WON", "LOOT_ROLL_YOU_WON", "LOOT_ROLL_WON_NO_SPAM_NEED", "LOOT_ROLL_WON_NO_SPAM_GREED",
			"LOOT_ROLL_WON_NO_SPAM_DE", "LOOT_ROLL_WON_NO_SPAM_TRANSMOG", "LOOT_ROLL_YOU_WON_NO_SPAM_NEED",
			"LOOT_ROLL_YOU_WON_NO_SPAM_GREED", "LOOT_ROLL_YOU_WON_NO_SPAM_DE", "LOOT_ROLL_YOU_WON_NO_SPAM_TRANSMOG" } },
	{ key = "others", label = "Others' loot", tip = "\"X receives loot: item\" (other players, not you).",
		strings = { "LOOT_ITEM", "LOOT_ITEM_MULTIPLE", "LOOT_ITEM_BONUS_ROLL", "LOOT_ITEM_BONUS_ROLL_MULTIPLE" } },
}

local kindByKey = {}
for _, k in ipairs(ns.LOOT_KINDS) do kindByKey[k.key] = k end
ns.lootKindByKey = kindByKey

local patterns = {}   -- { {pattern=, kind=, name=}, ... } in LOOT_KINDS order
ns.lootStats = { hidden = 0, byKind = {} }

-- "%s passed on: %s" -> "^(.+) passed on: (.+)$". Handles %s, %d and positional %1$s.
local function FormatToPattern(fmt)
	local p = fmt:gsub("%%%%", "\002"):gsub("%%%d?%$?[sd]", "\001")
	p = p:gsub("[%^%$%(%)%.%[%]%*%+%-%?%%]", "%%%0")
	p = p:gsub("\001", "(.+)"):gsub("\002", "%%%%")
	return "^" .. p .. "$"
end

local function BuildPatterns()
	wipe(patterns)
	for _, k in ipairs(ns.LOOT_KINDS) do
		k.count = 0
		for _, name in ipairs(k.strings) do
			local fmt = _G[name]
			if type(fmt) == "string" and fmt ~= "" then
				patterns[#patterns + 1] = { pattern = FormatToPattern(fmt), kind = k.key, name = name }
				k.count = k.count + 1
			end
		end
	end
end

-- Kind key of a loot line ("pass", "greed", ...) or nil for anything else
-- (your own loot, crafted items, ...).
function ns.LootKind(text)
	if type(text) ~= "string" then return nil end
	if issecretvalue and issecretvalue(text) then return nil end
	for _, p in ipairs(patterns) do
		if text:find(p.pattern) then return p.kind end
	end
end

---------------------------------------------------------------------------
-- Hiding
---------------------------------------------------------------------------
local function Filter(chatFrame, _, msg)
	local db = ns.db
	if not (db and db.enabled) then return false end
	local kind = ns.LootKind(msg)
	if not (kind and db.lootHide[kind]) then return false end
	if chatFrame and ns.WindowEnabled and not ns.WindowEnabled(chatFrame) then return false end
	local s = ns.lootStats
	s.hidden = s.hidden + 1
	s.byKind[kind] = (s.byKind[kind] or 0) + 1
	if ns.Remember and chatFrame then
		local info = ChatTypeInfo and ChatTypeInfo.LOOT
		ns.Remember(chatFrame, info and info.id, "LOOT", "hidden (" .. kindByKey[kind].label .. ")", msg)
	end
	return true
end

local function SafeFilter(...)
	local ok, res = pcall(Filter, ...)
	if not ok then
		ns.lastErr = "loot filter: " .. tostring(res)
		return false
	end
	return res
end

function ns.InitLoot()
	BuildPatterns()
	local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
	if add then
		add("CHAT_MSG_LOOT", SafeFilter)
		ns.lootFilterAdded = true
	end
end

function ns.PrintLootDebug()
	local parts = {}
	for _, k in ipairs(ns.LOOT_KINDS) do
		parts[#parts + 1] = ("%s%s %d/%d (%d hidden)"):format(
			ns.db.lootHide[k.key] and "|cffff8080" or "", k.label, k.count or 0, #k.strings,
			ns.lootStats.byKind[k.key] or 0) .. (ns.db.lootHide[k.key] and "|r" or "")
	end
	ns.Msg("loot filter " .. (ns.lootFilterAdded and "active" or "|cffff8080NOT added|r")
		.. " | kinds (red = hidden, strings found/known): " .. table.concat(parts, ", "))
end
