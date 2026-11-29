local _, ns = ...

---------------------------------------------------------------------------
-- Loot roll choices
---------------------------------------------------------------------------
-- While recording history, counts each group member's Need, Greed and Pass
-- choices from the Item Loot chat lines ("Bob has selected Need for: [Item]")
-- and keeps the last items they rolled Need on. The lines are matched with
-- the client's own format strings, so this works in any locale. Loot lines
-- carry a name, not a GUID; the name is looked up among current group members.

local MAX_NEED_ITEMS = 10

local CHOICES = {
	{ key = "need", strings = { "LOOT_ROLL_NEED" } },
	{ key = "greed", strings = { "LOOT_ROLL_GREED", "LOOT_ROLL_DISENCHANT", "LOOT_ROLL_TRANSMOG" } },
	{ key = "pass", strings = { "LOOT_ROLL_PASSED", "LOOT_ROLL_PASSED_AUTO", "LOOT_ROLL_PASSED_AUTO_FEMALE" } },
}

local patterns = {}  -- { {pattern=, key=, name=}, ... }
local unmatched = 0  -- choice lines whose roller wasn't a known group member

-- "%s has selected Need for: %s" -> "^(.+) has selected Need for: (.+)$"
local function FormatToPattern(fmt)
	local p = fmt:gsub("%%%%", "\002"):gsub("%%%d?%$?[sd]", "\001")
	p = p:gsub("[%^%$%(%)%.%[%]%*%+%-%?%%]", "%%%0")
	p = p:gsub("\001", "(.+)"):gsub("\002", "%%%%")
	return "^" .. p .. "$"
end

local function OnLoot(text)
	local db = ns.db
	if not db.history or not IsInGroup() then return end
	if not ns.Readable(text) or type(text) ~= "string" then return end
	for _, pat in ipairs(patterns) do
		local who, item = text:match(pat.pattern)
		if who then
			-- Names in loot lines may carry a player link: |Hplayer:Name-Realm|h[Name]|h
			who = who:match("|Hplayer:([^:|]+)") or who:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
			local guid = ns.rosterByName[who]
			local p = guid and db.players[guid]
			if not p then
				unmatched = unmatched + 1
				return
			end
			p.rolls[pat.key] = (p.rolls[pat.key] or 0) + 1
			ns.stats.rolls = ns.stats.rolls + 1
			if pat.key == "need" and item then
				p.needItems = p.needItems or {}
				tinsert(p.needItems, 1, { link = item, at = time() })
				while #p.needItems > MAX_NEED_ITEMS do table.remove(p.needItems) end
			end
			if ns.RefreshUI then ns.RefreshUI() end
			return
		end
	end
end

function ns.InitLoot()
	wipe(patterns)
	for _, c in ipairs(CHOICES) do
		for _, name in ipairs(c.strings) do
			local fmt = _G[name]
			if type(fmt) == "string" and fmt ~= "" then
				patterns[#patterns + 1] = { pattern = FormatToPattern(fmt), key = c.key, name = name }
			end
		end
	end
	local f = CreateFrame("Frame")
	f:RegisterEvent("CHAT_MSG_LOOT")
	f:SetScript("OnEvent", function(_, _, text)
		ns.SafeCall("loot", OnLoot, text)
	end)
end

function ns.PrintLootDebug()
	local names = {}
	for _, p in ipairs(patterns) do names[#names + 1] = p.name end
	ns.Msg(("loot roll strings found: %d (%s) | lines from unknown rollers: %d"):format(
		#patterns, table.concat(names, ", "), unmatched))
end
