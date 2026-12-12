local _, ns = ...

-- Shared helpers for the window: Blizzard art with fallbacks, text formatting, item links and
-- a tooltip for every kind of entry.
local U = {}
ns.UIUtil = U

local R, Kinds = ns.Records, ns.Kinds

U.RANK = { [1] = ELITE or "Elite", [2] = "Rare Elite", [3] = BOSS or "Boss", [4] = ITEM_QUALITY3_DESC or "Rare" }
U.REACT = { [0] = HOSTILE or "Hostile", "Neutral", FRIENDLY or "Friendly" }
U.REACT_COLOR = { [0] = RED_FONT_COLOR, YELLOW_FONT_COLOR, GREEN_FONT_COLOR }
U.SIDE = { [0] = "Both factions", FACTION_ALLIANCE or "Alliance", FACTION_HORDE or "Horde" }
U.GATHER = { "Herb", "Ore", "Chest", "Fishing pool", "Locked chest" }
U.ITYPE = { [0] = ZONE or "Zone", DUNGEONS or "Dungeon", RAID or "Raid", "Battleground" }
U.SOURCE_LABEL = { kill = "", skin = "Skinning", pickpocket = "Pickpocket", object = "", item = "Container",
	fishing = "Fishing", disenchant = "Disenchant" }

---------------------------------------------------------------------------
-- Art
---------------------------------------------------------------------------
function U.HasAtlas(atlas)
	return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) ~= nil
end

-- Sets an atlas when the client has it, else a file texture (or hides the texture)
function U.SetAtlas(texture, atlas, fallbackFile, useAtlasSize)
	if U.HasAtlas(atlas) then
		texture:SetAtlas(atlas, useAtlasSize)
	elseif fallbackFile then
		texture:SetTexture(fallbackFile)
	else
		texture:SetTexture(nil)
	end
end

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------
function U.Gray(text)
	return GRAY_FONT_COLOR:WrapTextInColorCode(tostring(text))
end

function U.Pct(chance)
	local pct = chance * 100
	if pct >= 10 then return ("%.0f%%"):format(pct) end
	if pct >= 1 then return ("%.1f%%"):format(pct) end
	if pct >= 0.01 then return ("%.2f%%"):format(pct) end
	return "<0.01%"
end

function U.Levels(minL, maxL)
	if not minL or minL == 0 then return "" end
	return (maxL and maxL > minL) and (minL .. "-" .. maxL) or tostring(minL)
end

function U.Money(copper)
	if not copper or copper <= 0 then return nil end
	if GetMoneyString then return GetMoneyString(copper, true) end
	return C_CurrencyInfo.GetCoinTextureString(copper)
end

-- Quest text placeholders: $N name, $C class, $R race, $Gmale:female;
function U.QuestText(text)
	if not text or text == "" then return nil end
	local name = UnitName("player") or ""
	local class = UnitClass("player") or ""
	local race = UnitRace("player") or ""
	local female = UnitSex("player") == 3
	text = text:gsub("%$[Gg]%s*([^:;]*):([^;]*);", function(m, f) return female and f or m end)
	text = text:gsub("%$[Nn]", name):gsub("%$[Cc]", class:lower()):gsub("%$[Rr]", race)
	return text
end

---------------------------------------------------------------------------
-- Items
---------------------------------------------------------------------------
function U.ItemQuality(itemID)
	local index = ns.Index.Get("Item")
	local pos = index and index:Find(itemID)
	if pos then return index:Value(pos, "quality") end
	local r = R.Get("item", itemID)
	return r and r.q or 1
end

function U.ItemColor(itemID)
	local q = U.ItemQuality(itemID)
	local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
	return c and c.color or HIGHLIGHT_FONT_COLOR
end

function U.ItemText(itemID)
	return U.ItemColor(itemID):WrapTextInColorCode(R.Name("item", itemID))
end

-- A chat link; built by hand while the client hasn't cached the item yet
function U.ItemLink(itemID)
	local _, link = C_Item.GetItemInfo(itemID)
	if link then return link end
	return U.ItemColor(itemID):WrapTextInColorCode(("|Hitem:%d::::::::::::|h[%s]|h"):format(itemID, R.Name("item", itemID)))
end

-- Shift-click links, ctrl-click previews (Blizzard's handler). True when the click was handled.
function U.ItemModifiedClick(itemID)
	if not IsModifiedClick() then return false end
	if HandleModifiedItemClick then
		return HandleModifiedItemClick(U.ItemLink(itemID)) and true or false
	end
	if IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then return ChatEdit_InsertLink(U.ItemLink(itemID)) end
	return false
end

local typeCache = {}
function U.ItemType(class, subclass)
	local key = class * 100 + subclass
	local label = typeCache[key]
	if label == nil then
		local ok, name = pcall(C_Item.GetItemSubClassInfo, class, subclass)
		if not (ok and name and name ~= "") then
			ok, name = pcall(C_Item.GetItemClassInfo, class)
		end
		label = ok and name or ""
		typeCache[key] = label
	end
	return label
end

---------------------------------------------------------------------------
-- Icons
---------------------------------------------------------------------------
function U.SpellIcon(spellID)
	if C_Spell and C_Spell.GetSpellTexture then
		local icon = C_Spell.GetSpellTexture(spellID)
		if icon then return icon end
	end
	local legacy = rawget(_G, "GetSpellTexture")
	return legacy and legacy(spellID) or Kinds.spell.icon
end

function U.Icon(kind, id)
	if kind == "item" then return C_Item.GetItemIconByID(id) or "Interface\\Icons\\INV_Misc_QuestionMark" end
	if kind == "spell" then return U.SpellIcon(id) end
	local def = Kinds.Get(kind)
	return def and def.icon or "Interface\\Icons\\INV_Misc_QuestionMark"
end

---------------------------------------------------------------------------
-- Completed quests (the "Mark completed quests" option)
---------------------------------------------------------------------------
U.COMPLETED = COMPLETE or "Completed"

-- Whether this character has turned the quest in; always false while the option is off
function U.QuestDone(questID)
	if not (ns.db and ns.db.questStatus and questID) then return false end
	local api = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted
	if not api then return false end
	local ok, done = pcall(api, questID)
	if not ok then
		ns.Error("IsQuestFlaggedCompleted", done)
		return false
	end
	return done == true
end

-- The objective tracker's completed check, over the bottom-right corner of an icon (hidden)
function U.QuestCheck(parent, icon, size)
	local check = parent:CreateTexture(nil, "OVERLAY", nil, 2)
	U.SetAtlas(check, "ui-questtracker-tracker-check", "Interface\\RaidFrame\\ReadyCheck-Ready")
	check:SetSize(size, size)
	check:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", size / 3, -size / 4)
	check:Hide()
	return check
end

-- A zone index value -> name ("" for none; quests use 32768+ for quest categories)
function U.ZoneName(value)
	if not value or value == 0 or value >= 32768 then return "" end
	return R.Name("zone", value)
end

---------------------------------------------------------------------------
-- Tooltips
---------------------------------------------------------------------------
local Tip = {}

function Tip.item(tip, id)
	tip:SetItemByID(id)
end

function Tip.spell(tip, id)
	tip:SetSpellByID(id)
end

function Tip.npc(tip, id, r)
	GameTooltip_SetTitle(tip, r.n)
	if r.sub then GameTooltip_AddNormalLine(tip, "<" .. r.sub .. ">") end
	local typeName = r.type and Kinds.ValueLabel(Kinds.Filter("npc", "type"), r.type)
	local line = ("%s %s"):format(LEVEL or "Level", U.Levels(r.lmin, r.lmax))
	if U.RANK[r.rank or 0] then line = line .. " " .. U.RANK[r.rank] end
	if typeName and typeName ~= tostring(r.type) then line = line .. " " .. typeName end
	GameTooltip_AddHighlightLine(tip, line)
	if r.zone and r.zone > 0 then GameTooltip_AddHighlightLine(tip, U.ZoneName(r.zone)) end
	tip:AddDoubleLine(FACTION_ALLIANCE or "Alliance", U.REACT[r.ally or 0], 1, 1, 1, U.REACT_COLOR[r.ally or 0]:GetRGB())
	tip:AddDoubleLine(FACTION_HORDE or "Horde", U.REACT[r.horde or 0], 1, 1, 1, U.REACT_COLOR[r.horde or 0]:GetRGB())
end

function Tip.quest(tip, id, r)
	GameTooltip_SetTitle(tip, r.n)
	GameTooltip_AddHighlightLine(tip, ("%s %s  ·  %s %d"):format(LEVEL or "Level", (r.lvl and r.lvl > 0) and r.lvl or "?",
		"Requires", r.rl or 0))
	if U.QuestDone(id) then GameTooltip_AddColoredLine(tip, U.COMPLETED, GREEN_FONT_COLOR) end
	if r.zone and r.zone > 0 then GameTooltip_AddNormalLine(tip, U.ZoneName(r.zone)) end
	local text = U.QuestText(r.obj)
	if text then
		GameTooltip_AddBlankLineToTooltip(tip)
		GameTooltip_AddHighlightLine(tip, text, true)
	end
end

function Tip.object(tip, id, r)
	GameTooltip_SetTitle(tip, r.n)
	if U.GATHER[r.gather or 0] then
		GameTooltip_AddHighlightLine(tip, U.GATHER[r.gather] .. ((r.skill and r.skill > 0) and (" (" .. r.skill .. ")") or ""))
	end
	if r.zone and r.zone > 0 then GameTooltip_AddNormalLine(tip, U.ZoneName(r.zone)) end
end

function Tip.zone(tip, id, r)
	GameTooltip_SetTitle(tip, r.n)
	GameTooltip_AddHighlightLine(tip, U.ITYPE[r.itype or 0] .. ((r.lmin and r.lmin > 0) and ("  ·  " .. (LEVEL or "Level") .. " " .. U.Levels(r.lmin, r.lmax)) or ""))
end

function Tip.faction(tip, id, r)
	GameTooltip_SetTitle(tip, r.n)
	if r.desc then GameTooltip_AddNormalLine(tip, r.desc, true) end
end

-- Shows the tooltip for any entry; extra(tip) can add lines
function U.ShowTooltip(owner, kind, id, extra, anchor)
	local def = Kinds.Get(kind)
	if not (def and id) then return end
	GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
	if def.key == "item" or def.key == "spell" then
		Tip[def.key](GameTooltip, id)
	else
		local r = R.Get(def.key, id)
		if not r then
			GameTooltip_SetTitle(GameTooltip, R.Name(def.key, id))
		else
			Tip[def.key](GameTooltip, id, r)
		end
	end
	if extra then extra(GameTooltip) end
	GameTooltip:Show()
end
