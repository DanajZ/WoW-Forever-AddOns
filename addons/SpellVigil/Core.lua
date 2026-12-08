local ADDON_NAME, ns = ...

-- SpellVigil
-- Puts a moving "ants" border (like pet autocast) on your action bar buttons
-- for buffs you should cast: the spell is ready and you (or your group) lack
-- the buff. Reminders are matched by name, so every rank of a spell counts.
--
-- How it works: events (auras, cooldowns, bags, action bar changes) mark the
-- state dirty; a throttled OnUpdate re-evaluates at most 5x per second, plus
-- once per second regardless so cooldowns that run out are noticed. Each pass
-- works out which reminders are needed, then walks Blizzard's action buttons
-- and shows the glow on buttons whose spell/item belongs to a needed reminder.

local PREFIX = "|cff9482c9Spell Vigil:|r "
local UPDATE_MIN = 0.2   -- seconds between passes while something changed
local UPDATE_MAX = 1     -- seconds between passes regardless
local GCD_MAX = 1.5      -- cooldowns this short are the global cooldown, not "on cooldown"
local TEST_SECONDS = 8
local MAX_AURAS = 40

local function Msg(text) print(PREFIX .. text) end
ns.Msg = Msg

function ns.SetError(where, err)
	ns.lastErr = where .. ": " .. tostring(err)
end

-- Values can come back "secret" (unreadable by addons) when the client restricts
-- auras or cooldowns. We can't decide anything from those, so callers treat them
-- as "unknown" and keep the previous state.
local IsSecret = issecretvalue or function() return false end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
local defaults = {
	enabled = false,      -- opt-in: nothing glows until the player turns reminders on
	hideInCombat = false,
	expiring = false,     -- also remind when a buff or weapon enchant is about to run out
	expiringSeconds = 60, -- ... with this many seconds or less left
	colorMode = "class",  -- "class" | "gold" | "custom"
	color = { r = 0.58, g = 0.51, b = 0.79 },
	presets = {},         -- [presetID] = true/false (nil = preset default)
	overrides = {},       -- [presetID] = the player's edited copy of a built-in rule
	custom = {},          -- rules the player made: { id, label, enabled, spells, items, itemFirst, conditions }
	collapsed = {},       -- [section key] = true for collapsed sections in the window
}

local function CopyDefaults(src, dst)
	for k, v in pairs(src) do
		if type(v) == "table" then
			if type(dst[k]) ~= "table" then dst[k] = {} end
			CopyDefaults(v, dst[k])
		elseif dst[k] == nil then
			dst[k] = v
		end
	end
end

local function StringList(t)
	local out = {}
	if type(t) == "table" then
		for _, v in ipairs(t) do
			if type(v) == "string" and v:match("%S") then out[#out + 1] = v end
		end
	end
	return out
end

-- Brings a saved rule into the current shape; returns nil if it can't be used.
local function NormalizeRule(rule)
	if type(rule) ~= "table" then return nil end
	-- Rules saved before conditions existed: { kind, spells, auras }.
	if type(rule.conditions) ~= "table" and ns.KIND_TEXT[rule.kind] then
		local auras = StringList(rule.auras)
		if #auras == 0 then auras = StringList(rule.spells) end
		rule.conditions = { { type = rule.kind, names = auras } }
	end
	rule.kind, rule.auras = nil, nil
	rule.spells = StringList(rule.spells)
	rule.items = StringList(rule.items)
	local conds = {}
	for _, c in ipairs(type(rule.conditions) == "table" and rule.conditions or {}) do
		if type(c) == "table" and ns.CONDITION_BY_KEY[c.type] then
			conds[#conds + 1] = { type = c.type, names = StringList(c.names) }
		end
	end
	rule.conditions = conds
	rule.itemFirst = rule.itemFirst and true or nil
	if #rule.spells == 0 and #rule.items == 0 then return nil end
	return rule
end

local function InitDB()
	SpellVigilDB = SpellVigilDB or {}
	local db = SpellVigilDB
	CopyDefaults(defaults, db)
	for i = #db.custom, 1, -1 do
		local c = NormalizeRule(db.custom[i])
		if not c then
			table.remove(db.custom, i)
		else
			if c.enabled == nil then c.enabled = true end
			c.label = (type(c.label) == "string" and c.label ~= "") and c.label or (c.spells[1] or c.items[1])
			c.id = c.id or ("custom:" .. c.label:lower())
		end
	end
	for id, ov in pairs(db.overrides) do
		-- Overrides from before full rules only held a few fields; drop them.
		if type(ov) ~= "table" or type(ov.conditions) ~= "table" or not NormalizeRule(ov) then
			db.overrides[id] = nil
		end
	end
	ns.db = db
end

---------------------------------------------------------------------------
-- Name patterns ("Create Soulstone*" style, case-insensitive)
---------------------------------------------------------------------------
local function Trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
ns.Trim = Trim

-- "a, b ,c" -> { "a", "b", "c" }
function ns.SplitNames(text)
	local list = {}
	for n in tostring(text or ""):gmatch("[^,]+") do
		n = Trim(n)
		if n ~= "" then list[#list + 1] = n end
	end
	return list
end

local function Compile(list)
	local out = {}
	for _, p in ipairs(list or {}) do
		p = Trim(tostring(p)):lower()
		if p ~= "" then
			local lua = p:gsub("[%^%$%(%)%%%.%[%]%+%-%?]", "%%%0"):gsub("%*", ".*")
			out[#out + 1] = "^" .. lua .. "$"
		end
	end
	return out
end

local function Matches(name, patterns)
	if not name or IsSecret(name) or not patterns then return false end
	name = name:lower()
	for _, p in ipairs(patterns) do
		if name:find(p) then return true end
	end
	return false
end

---------------------------------------------------------------------------
-- Reminder list (class presets + the player's own)
---------------------------------------------------------------------------
local reminders = {}  -- compiled, in display order
ns.reminders = reminders

local function CopyList(t)
	local out = {}
	for i, v in ipairs(t or {}) do out[i] = v end
	return out
end

local function CopyRule(rule)
	local out = {
		label = rule.label,
		spells = CopyList(rule.spells),
		items = CopyList(rule.items),
		itemFirst = rule.itemFirst and true or nil,
		conditions = {},
	}
	for _, c in ipairs(rule.conditions or {}) do
		out.conditions[#out.conditions + 1] = { type = c.type, names = CopyList(c.names) }
	end
	return out
end
ns.CopyRule = CopyRule

function ns.PresetEnabled(p)
	local v = ns.db.presets[p.id]
	if v == nil then return p.default ~= false end
	return v
end

local function Compiled(base, rule)
	base.rule = rule
	base.spells = Compile(rule.spells)
	base.items = (#(rule.items or {}) > 0) and Compile(rule.items) or nil
	base.itemFirst = rule.itemFirst
	base.conds = {}
	for _, c in ipairs(rule.conditions or {}) do
		base.conds[#base.conds + 1] = { type = c.type, names = c.names, pats = Compile(c.names) }
	end
	return base
end

function ns.BuildReminders()
	wipe(reminders)
	local _, class = UnitClass("player")
	for _, p in ipairs(ns.PRESETS[class or ""] or {}) do
		local ov = ns.db.overrides[p.id]
		reminders[#reminders + 1] = Compiled({
			id = p.id, label = (ov and ov.label) or p.label, preset = p, edited = ov ~= nil,
		}, ov or p)
	end
	for _, c in ipairs(ns.db.custom) do
		reminders[#reminders + 1] = Compiled({ id = c.id, label = c.label, custom = c }, c)
	end
	ns.MarkDirty(true)
	if ns.OnRemindersChanged then ns.OnRemindersChanged() end
end

function ns.IsReminderEnabled(r)
	if r.custom then return r.custom.enabled ~= false end
	return ns.PresetEnabled(r.preset)
end

function ns.FindReminder(id)
	for _, r in ipairs(reminders) do
		if r.id == id then return r end
	end
end

-- Which section of the window a rule belongs to: "self", "group", "items" or "other".
function ns.RuleGroup(rule)
	local itemGroup
	for _, c in ipairs(rule.conditions or {}) do
		local def = ns.CONDITION_BY_KEY[c.type]
		if def and (def.group == "self" or def.group == "group") then return def.group end
		if def and def.group == "items" then itemGroup = "items" end
	end
	return itemGroup or "other"
end

-- One readable line per condition (tooltips, /vigil list).
function ns.ConditionText(c)
	local def = ns.CONDITION_BY_KEY[c.type]
	if not def then return "?" end
	if def.names then
		return def.desc:format(#c.names > 0 and table.concat(c.names, ", ") or "|cffff2020(no names)|r")
	end
	return def.desc
end

-- Problem that stops a rule from being saved, or nil.
function ns.ValidateRule(rule)
	if not rule.label or Trim(rule.label) == "" then return "give the reminder a name." end
	if #rule.spells == 0 and #rule.items == 0 then return "add at least one spell or item to glow." end
	for _, c in ipairs(rule.conditions) do
		local def = ns.CONDITION_BY_KEY[c.type]
		if def and def.names and #c.names == 0 then
			return ("\"%s\" needs at least one %s name."):format(def.text, def.names)
		end
	end
end

-- Saves an edited rule. r = existing reminder, or nil for a new one.
function ns.SaveRule(r, rule)
	local err = ns.ValidateRule(rule)
	if err then return nil, err end
	rule = CopyRule(rule)
	rule.label = Trim(rule.label)
	local id
	if r and r.preset then
		ns.db.overrides[r.id] = rule
		id = r.id
	elseif r and r.custom then
		local c = r.custom
		c.label, c.spells, c.items, c.itemFirst, c.conditions =
			rule.label, rule.spells, rule.items, rule.itemFirst, rule.conditions
		id = c.id
	else
		id = "custom:" .. rule.label:lower()
		local n, base = 1, id
		while ns.FindReminder(id) do
			n = n + 1
			id = base .. "#" .. n
		end
		rule.id, rule.enabled = id, true
		ns.db.custom[#ns.db.custom + 1] = rule
	end
	ns.BuildReminders()
	ns.ForceUpdate()
	return ns.FindReminder(id)
end

-- A new rule for `spellName`, shaped for a section of the window.
function ns.NewRule(group, spellName)
	local name = spellName or ""
	local condType = (group == "group") and "party" or (group == "items") and "noItem" or "self"
	return {
		label = name,
		spells = (name ~= "") and { name } or {},
		items = {},
		conditions = { { type = condType, names = (condType ~= "noItem" and name ~= "") and { name } or {} } },
	}
end

function ns.SetReminderEnabled(r, on)
	if r.custom then
		r.custom.enabled = on
	else
		ns.db.presets[r.id] = on
	end
	ns.BuildReminders()
	ns.ForceUpdate()
end

function ns.ResetPreset(r)
	if r.preset then
		ns.db.overrides[r.id] = nil
		ns.db.presets[r.id] = nil
		ns.BuildReminders()
		ns.ForceUpdate()
	end
end

function ns.ResetAllPresets()
	wipe(ns.db.overrides)
	wipe(ns.db.presets)
	ns.BuildReminders()
	ns.ForceUpdate()
end

-- /vigil add: "Spell Name" or "Spell Name = Buff 1, Buff 2", kind = self | party | single.
function ns.AddCustom(kind, text)
	text = Trim(text or "")
	if text == "" then return nil, "type a spell name." end
	local spellPart, auraPart = text:match("^(.-)%s*=%s*(.+)$")
	spellPart = Trim(spellPart or text)
	if spellPart == "" then return nil, "type a spell name before the =." end
	local auras = ns.SplitNames(auraPart)
	if #auras == 0 then auras = { spellPart } end
	if ns.FindReminder("custom:" .. spellPart:lower()) then
		return nil, "there's already a reminder for " .. spellPart .. "."
	end
	return ns.SaveRule(nil, {
		label = spellPart, spells = { spellPart }, items = {},
		conditions = { { type = kind, names = auras } },
	})
end

function ns.RemoveCustom(id)
	for i, c in ipairs(ns.db.custom) do
		if c.id == id or c.label:lower() == tostring(id):lower() then
			table.remove(ns.db.custom, i)
			ns.BuildReminders()
			return c
		end
	end
end

---------------------------------------------------------------------------
-- Names of spells and items (cached; item names may need a server round trip)
---------------------------------------------------------------------------
local spellNames, itemNames = {}, {}

local function SpellName(id)
	if not id then return nil end
	local n = spellNames[id]
	if n then return n end
	if C_Spell and C_Spell.GetSpellName then
		local ok, name = pcall(C_Spell.GetSpellName, id)
		if ok and name and not IsSecret(name) then n = name end
	end
	if not n and GetSpellInfo then
		local ok, name = pcall(GetSpellInfo, id)
		if ok and type(name) == "string" then n = name end
	end
	spellNames[id] = n
	return n
end

local function ItemName(id)
	if not id then return nil end
	local n = itemNames[id]
	if n then return n end
	if C_Item and C_Item.GetItemNameByID then
		local ok, name = pcall(C_Item.GetItemNameByID, id)
		if ok and name and not IsSecret(name) then n = name end
	end
	if not n then
		-- Asks the server; GET_ITEM_INFO_RECEIVED triggers another pass.
		local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
		if getInfo then
			local ok, name = pcall(getInfo, id)
			if ok and type(name) == "string" then n = name end
		end
	end
	itemNames[id] = n
	return n
end
ns.SpellName, ns.ItemName = SpellName, ItemName

---------------------------------------------------------------------------
-- Readiness of a spell or item (true / false / nil = can't tell)
---------------------------------------------------------------------------
local function SpellReady(spellID)
	if C_Spell and C_Spell.IsSpellUsable then
		local ok, usable, noPower = pcall(C_Spell.IsSpellUsable, spellID)
		-- Not castable for a reason other than mana (missing reagent such as a
		-- Soul Shard, not learned, ...): no point reminding.
		if ok and not IsSecret(usable) and not usable and not noPower then return false end
	end
	if C_Spell and C_Spell.GetSpellCooldown then
		local ok, cd = pcall(C_Spell.GetSpellCooldown, spellID)
		if ok and cd then
			if cd.isActive == false then return true end
			local d = cd.duration
			if IsSecret(d) then return nil end
			if d and d > GCD_MAX then return false end
		end
	end
	return true
end

local function ItemCount(itemID)
	local f = (C_Item and C_Item.GetItemCount) or GetItemCount
	if not f then return 0 end
	local ok, n = pcall(f, itemID)
	if ok and type(n) == "number" and not IsSecret(n) then return n end
	return 0
end

local function ItemReady(itemID)
	if ItemCount(itemID) <= 0 then return false end
	local f = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
	if f then
		local ok, start, duration, enable = pcall(f, itemID)
		if ok then
			if IsSecret(duration) then return nil end
			if enable == 0 or enable == false then return false end
			if start and start > 0 and duration and duration > GCD_MAX then return false end
		end
	end
	return true
end
ns.SpellReady, ns.ItemReady = SpellReady, ItemReady

---------------------------------------------------------------------------
-- Auras
---------------------------------------------------------------------------
-- true when the "about to expire" option is on and `secondsLeft` is within it.
-- Unreadable or endless durations never count as expiring.
local function ExpiresSoon(secondsLeft)
	local db = ns.db
	if not (db.expiring and secondsLeft) or IsSecret(secondsLeft) then return false end
	return secondsLeft <= (tonumber(db.expiringSeconds) or 0)
end
ns.ExpiresSoon = ExpiresSoon

-- Iterates a unit's buffs: returns true if one matches (and, with mineOnly, was
-- cast by you), false if none does, nil if a buff couldn't be read. A matching
-- buff that's about to expire (see ExpiresSoon) counts as missing; the second
-- return value is then true.
local function UnitHasAura(unit, patterns, mineOnly)
	local unknown, soon = false, false
	local now = GetTime()
	for i = 1, MAX_AURAS do
		local name, source, fromPlayer, expires
		if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
			local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HELPFUL")
			if not ok then
				ns.SetError("aura " .. unit, aura)
				return nil
			end
			if not aura then break end
			name, source, fromPlayer = aura.name, aura.sourceUnit, aura.isFromPlayerOrPlayerPet
			expires = aura.expirationTime
		elseif UnitBuff then
			local n, _, _, _, _, exp, src = UnitBuff(unit, i)
			if not n then break end
			name, source, expires = n, src, exp
		else
			return nil
		end

		if IsSecret(name) then
			unknown = true
		elseif Matches(name, patterns) then
			local mine = true
			if mineOnly then
				if IsSecret(source) or IsSecret(fromPlayer) then
					unknown, mine = true, false
				else
					mine = source == "player" or source == "pet" or (source == nil and fromPlayer)
				end
			end
			if mine then
				local left = (type(expires) == "number" and not IsSecret(expires) and expires > 0) and (expires - now) or nil
				if not ExpiresSoon(left) then return true end
				soon = true  -- keep looking: another copy may last longer
			end
		end
	end
	if unknown then return nil end
	return false, soon
end
ns.UnitHasAura = UnitHasAura

local groupUnits = {}
local function GroupUnits()
	wipe(groupUnits)
	if IsInRaid and IsInRaid() then
		for i = 1, (GetNumGroupMembers and GetNumGroupMembers() or 0) do
			groupUnits[#groupUnits + 1] = "raid" .. i
		end
	else
		groupUnits[1] = "player"
		if IsInGroup and IsInGroup() then
			for i = 1, 4 do groupUnits[#groupUnits + 1] = "party" .. i end
		end
	end
	return groupUnits
end

---------------------------------------------------------------------------
-- Bags: do we carry an item of a reminder's `items` list?
---------------------------------------------------------------------------
local function CarriesItem(patterns)
	if not (C_Container and C_Container.GetContainerNumSlots) then return false end
	local lastBag = (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) + 1
	for bag = 0, lastBag do
		local okN, slots = pcall(C_Container.GetContainerNumSlots, bag)
		for slot = 1, (okN and slots or 0) do
			local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
			if ok and info and info.itemID and Matches(ItemName(info.itemID), patterns) then
				return true, info.itemID
			end
		end
	end
	return false
end

---------------------------------------------------------------------------
-- Temporary weapon enchants (Firestone, poisons, oils, ...)
---------------------------------------------------------------------------
-- These aren't auras: the buff bar shows them with the weapon's icon and
-- tooltip. The enchant APIs give no name, so the name comes from the weapon's
-- tooltip (a line like "Firestone (59 min)").
local WEAPON_SLOTS = { INVSLOT_MAINHAND or 16, INVSLOT_OFFHAND or 17 }

-- true / false / nil = can't tell, plus the seconds left when known.
local function TempEnchantActive(slot)
	if C_PaperDollInfo and C_PaperDollInfo.GetTemporaryEnchantmentInfo then
		local ok, info = pcall(C_PaperDollInfo.GetTemporaryEnchantmentInfo, slot)
		if ok then
			if IsSecret(info) then return nil end
			if info == nil then return false end
			local ms = info.remainingTimeMs
			if info.hasExpirationTime == false or IsSecret(ms) or type(ms) ~= "number" then return true end
			return true, ms / 1000
		end
	end
	if GetWeaponEnchantInfo then
		local ok, hasMain, mainMs, _, _, hasOff, offMs = pcall(GetWeaponEnchantInfo)
		if ok and not IsSecret(hasMain) and not IsSecret(hasOff) then
			local has, ms = hasMain, mainMs
			if slot ~= WEAPON_SLOTS[1] then has, ms = hasOff, offMs end
			if not has then return false end
			return true, (type(ms) == "number" and not IsSecret(ms)) and ms / 1000 or nil
		end
	end
	return nil
end

-- Tooltip lines of an equipped weapon, minus its name and with a trailing
-- "(59 min)" removed. nil if the tooltip can't be read.
local function WeaponTooltipLines(slot)
	if not (C_TooltipInfo and C_TooltipInfo.GetInventoryItem) then return nil end
	local ok, data = pcall(C_TooltipInfo.GetInventoryItem, "player", slot)
	if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
	local out = {}
	for i = 2, #data.lines do
		local text = data.lines[i].leftText
		if type(text) == "string" and not IsSecret(text) then
			text = Trim((text:gsub("%s*%b()%s*$", "")))
			if text ~= "" then out[#out + 1] = text end
		end
	end
	return out
end

-- true if a weapon carries a temporary enchant matching `patterns`, false if
-- not, nil if it couldn't be read. One about to expire counts as missing; the
-- second return value is then true.
local function WeaponHasEnchant(patterns)
	local unknown, soon = false, false
	for _, slot in ipairs(WEAPON_SLOTS) do
		local active, left = TempEnchantActive(slot)
		if active == nil then
			unknown = true
		elseif active then
			local lines = WeaponTooltipLines(slot)
			if not lines then
				unknown = true
			else
				for _, text in ipairs(lines) do
					if Matches(text, patterns) then
						if not ExpiresSoon(left) then return true end
						soon = true
						break
					end
				end
			end
		end
	end
	if unknown then return nil end
	return false, soon
end

---------------------------------------------------------------------------
-- Conditions
---------------------------------------------------------------------------
-- Each returns true / false / nil (can't tell right now), plus a reason for
-- tooltips and /vigil debug.
local function BuffCondition(kind, pats)
	if kind == "self" then
		local has, soon = UnitHasAura("player", pats, false)
		if has == nil then return nil, "your buffs are unreadable right now" end
		if soon then return true, "your buff is about to expire" end
		return not has, has and "you have the buff" or "you don't have the buff"
	end

	local unknown = false
	if kind == "single" then
		local expiring
		for _, u in ipairs(GroupUnits()) do
			if UnitExists(u) then
				local has, soon = UnitHasAura(u, pats, true)
				if has then return false, (UnitName(u) or u) .. " has yours" end
				if has == nil then unknown = true end
				if soon then expiring = expiring or (UnitName(u) or u) end
			end
		end
		if unknown then return nil, "some buffs are unreadable right now" end
		if expiring then return true, "yours on " .. expiring .. " is about to expire" end
		return true, "nobody in your group has yours"
	end

	-- party: anyone alive, online and in view who lacks it
	local checked = 0
	for _, u in ipairs(GroupUnits()) do
		if UnitExists(u) and UnitIsConnected(u) and not UnitIsDeadOrGhost(u)
			and (UnitIsUnit(u, "player") or UnitIsVisible(u)) then
			checked = checked + 1
			local has, soon = UnitHasAura(u, pats, false)
			if has == false then
				return true, (UnitName(u) or u) .. (soon and "'s is about to expire" or " lacks it")
			end
			if has == nil then unknown = true end
		end
	end
	if unknown then return nil, "some buffs are unreadable right now" end
	return false, ("all %d in view have it"):format(checked)
end

local function PetOut()
	return UnitExists("pet") and not UnitIsDead("pet")
end

local function CheckCondition(c)
	local t = c.type
	if t == "self" or t == "party" or t == "single" then return BuffCondition(t, c.pats) end
	if t == "noItem" or t == "hasItem" then
		local has = CarriesItem(c.pats)
		local reason = has and "you carry one" or "you carry none"
		if t == "noItem" then return not has, reason end
		return has, reason
	end
	if t == "noEnchant" then
		local has, soon = WeaponHasEnchant(c.pats)
		if has == nil then return nil, "your weapon enchant is unreadable right now" end
		if soon then return true, "your weapon enchant is about to expire" end
		return not has, has and "your weapon has it" or "your weapon lacks it"
	end
	local combat, grouped, pet = InCombatLockdown(), IsInGroup(), PetOut()
	if t == "combat" then return combat, combat and "in combat" or "out of combat" end
	if t == "noCombat" then return not combat, combat and "in combat" or "out of combat" end
	if t == "group" then return grouped, grouped and "in a group" or "solo" end
	if t == "solo" then return not grouped, grouped and "in a group" or "solo" end
	if t == "pet" then return pet, pet and "pet is out" or "no pet" end
	if t == "noPet" then return not pet, pet and "pet is out" or "no pet" end
	return nil, "unknown condition " .. tostring(t)
end

-- All conditions true -> needed. Returns true/false/nil plus a reason.
local function RuleNeed(r)
	if #r.conds == 0 then return true, "no conditions (always)" end
	local unknown, reasons = nil, {}
	for _, c in ipairs(r.conds) do
		local ok, res, reason = pcall(CheckCondition, c)
		if not ok then
			ns.SetError("condition " .. tostring(c.type), res)
			res, reason = nil, "error, see /vigil debug"
		end
		if res == false then return false, reason end
		if res == nil then unknown = reason end
		reasons[#reasons + 1] = reason
	end
	if unknown then return nil, unknown end
	return true, table.concat(reasons, "; ")
end

---------------------------------------------------------------------------
-- Action buttons
---------------------------------------------------------------------------
local BAR_BUTTON_PREFIXES = {
	"ActionButton", "MultiBarBottomLeftButton", "MultiBarBottomRightButton",
	"MultiBarRightButton", "MultiBarLeftButton", "MultiBar5Button", "MultiBar6Button", "MultiBar7Button",
}
local buttons = {}
ns.buttons = buttons

local function CollectButtons()
	wipe(buttons)
	local seen = {}
	local function Add(b)
		if b and not seen[b] and b.GetObjectType then
			seen[b] = true
			buttons[#buttons + 1] = b
		end
	end
	if ActionBarButtonEventsFrame and type(ActionBarButtonEventsFrame.frames) == "table" then
		for _, b in pairs(ActionBarButtonEventsFrame.frames) do Add(b) end
	end
	for _, prefix in ipairs(BAR_BUTTON_PREFIXES) do
		for i = 1, 12 do Add(_G[prefix .. i]) end
	end
end

local SlotHasAction = (C_ActionBar and C_ActionBar.HasAction) or HasAction

-- What an action slot holds: "spell"/"item", id. Macros count as the spell/item they show.
local function SlotContent(slot)
	if type(slot) ~= "number" or not SlotHasAction(slot) then return nil end
	local ok, actionType, id, subType = pcall(GetActionInfo, slot)
	if not ok or IsSecret(actionType) or IsSecret(id) then return nil end
	if actionType == "spell" then return "spell", id end
	if actionType == "item" then return "item", id end
	if actionType == "macro" then
		if subType == "spell" then return "spell", id end
		if subType == "item" then return "item", id end
	end
	return nil
end
ns.SlotContent = SlotContent

local QUESTION_MARK_ICON = 134400
local ActionTexture = (C_ActionBar and C_ActionBar.GetActionTexture) or GetActionTexture

-- Icon for a reminder: its spell/item on your bars, else the spell by name, else its item.
function ns.ReminderIcon(r)
	for _, b in ipairs(buttons) do
		local kind, id = SlotContent(b.action)
		if kind then
			local name = (kind == "spell") and SpellName(id) or ItemName(id)
			if Matches(name, kind == "item" and r.items or r.spells) then
				local ok, tex = pcall(ActionTexture, b.action)
				if ok and tex and not IsSecret(tex) then return tex, true end
			end
		end
	end
	if C_Spell and C_Spell.GetSpellTexture then
		for _, n in ipairs(r.rule.spells) do
			-- "Create Healthstone*" -> try "Create Healthstone"
			n = Trim((n:gsub("%*", "")))
			if n ~= "" then
				local ok, tex = pcall(C_Spell.GetSpellTexture, n)
				if ok and tex and not IsSecret(tex) then return tex, false end
			end
		end
	end
	if r.items and C_Item and C_Item.GetItemIconByID then
		local has, itemID = CarriesItem(r.items)
		if has then
			local ok, tex = pcall(C_Item.GetItemIconByID, itemID)
			if ok and tex and not IsSecret(tex) then return tex, false end
		end
	end
	return QUESTION_MARK_ICON, false
end

---------------------------------------------------------------------------
-- Evaluation
---------------------------------------------------------------------------
local state = {}  -- [reminderID] = { need, reason, carries, glowing }
ns.state = state
local dirty, sinceUpdate = true, 0
ns.testUntil = 0

function ns.MarkDirty(now)
	dirty = true
	if now then sinceUpdate = UPDATE_MIN end
end

local function Suppressed()
	local db = ns.db
	if not db.enabled then return "disabled" end
	if UnitIsDeadOrGhost("player") then return "you are dead" end
	if UnitOnTaxi and UnitOnTaxi("player") then return "on a flight path" end
	if UnitHasVehicleUI and UnitHasVehicleUI("player") then return "in a vehicle" end
	if db.hideInCombat and InCombatLockdown() then return "in combat (hidden by option)" end
end

local function Update()
	local testing = GetTime() < ns.testUntil
	local why = (not testing) and Suppressed() or nil
	ns.suppressed = why

	-- 1) Which reminders are needed?
	local active = {}
	if not why and not testing then
		for _, r in ipairs(reminders) do
			local s = state[r.id]
			if not s then
				s = {}
				state[r.id] = s
			end
			s.glowing = 0
			if ns.IsReminderEnabled(r) then
				local need, reason = RuleNeed(r)
				if need == nil then need = s.need end  -- unreadable: keep the last answer
				s.need, s.reason = need, reason
				s.carries = (need and r.itemFirst and r.items) and CarriesItem(r.items) or false
				if need then active[#active + 1] = r end
			else
				s.need, s.reason, s.carries = false, "turned off", false
			end
		end
	end

	-- 2) Which buttons glow?
	for _, b in ipairs(buttons) do
		local glow = false
		if b:IsVisible() then
			local kind, id = SlotContent(b.action)
			if kind and testing then
				glow = true
			elseif kind and #active > 0 then
				local name = (kind == "spell") and SpellName(id) or ItemName(id)
				for _, r in ipairs(active) do
					local s = state[r.id]
					local hit
					if kind == "item" then
						hit = r.items and Matches(name, r.items) and ItemReady(id)
					else
						hit = (not s.carries) and Matches(name, r.spells) and SpellReady(id)
						if hit == nil then hit = s.lastSpellReady and s.lastSpellReady[id] end
						s.lastSpellReady = s.lastSpellReady or {}
						s.lastSpellReady[id] = hit
					end
					if hit then
						glow = true
						s.glowing = s.glowing + 1
						break
					end
				end
			end
		end
		ns.SetGlow(b, glow)
	end

	if ns.OnStateUpdated then ns.OnStateUpdated() end
end

function ns.ForceUpdate()
	local ok, err = pcall(Update)
	if not ok then ns.SetError("update", err) end
	dirty, sinceUpdate = false, 0
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local function ReminderLine(r)
	local s = state[r.id] or {}
	local on = ns.IsReminderEnabled(r)
	local rule = r.rule
	local conds = {}
	for _, c in ipairs(rule.conditions) do conds[#conds + 1] = ns.ConditionText(c) end
	return ("%s%s|r %s | when: %s | glows: %s%s%s"):format(
		on and "|cff80ff80" or "|cff999999", r.label,
		on and (s.need and "|cffffff80NEEDED|r" or "not needed") or "off",
		#conds > 0 and table.concat(conds, " AND ") or "always",
		#rule.spells > 0 and table.concat(rule.spells, ", ") or "-",
		#(rule.items or {}) > 0 and (" | items: " .. table.concat(rule.items, ", ")) or "",
		(rule.itemFirst and s.carries) and " (item in bags, spells wait)" or "")
end

local function ExpiringText()
	local secs = tonumber(ns.db.expiringSeconds) or 0
	local t = (secs >= 60 and secs % 60 == 0) and ((secs / 60) .. " min") or (secs .. " s")
	return ns.db.expiring and ("on, " .. t .. " or less left") or "off"
end
ns.ExpiringText = ExpiringText

local function PrintDebug()
	local db = ns.db
	Msg(("enabled: %s | hide in combat: %s | about to expire: %s | color: %s | in combat: %s | suppressed: %s")
		:format(tostring(db.enabled), tostring(db.hideInCombat), ExpiringText(), db.colorMode,
			tostring(InCombatLockdown()), tostring(ns.suppressed or "no")))
	local glowing, made = 0, 0
	for _, o in pairs(ns.overlays) do
		made = made + 1
		if o:IsShown() then glowing = glowing + 1 end
	end
	Msg(("action buttons watched: %d | glowing: %d | overlays made: %d | secret-value API: %s")
		:format(#buttons, glowing, made, tostring(issecretvalue ~= nil)))
	if #reminders == 0 then Msg("no reminders for your class yet; add one with /vigil add <spell>.") end
	for _, r in ipairs(reminders) do
		local s = state[r.id] or {}
		Msg("  " .. ReminderLine(r))
		if ns.IsReminderEnabled(r) then
			Msg(("      why: %s | buttons glowing: %d"):format(tostring(s.reason or "?"), s.glowing or 0))
		end
	end
	Msg("last error: " .. tostring(ns.lastErr or "none"))
end

-- Everything on your bars with the name we see for it (to check spelling of names).
local function PrintBars()
	local n = 0
	for _, b in ipairs(buttons) do
		local kind, id = SlotContent(b.action)
		if kind then
			n = n + 1
			local name = (kind == "spell") and SpellName(id) or ItemName(id)
			local ready
			if kind == "spell" then ready = SpellReady(id) else ready = ItemReady(id) end
			local hits = {}
			for _, r in ipairs(reminders) do
				if Matches(name, kind == "item" and r.items or r.spells) then hits[#hits + 1] = r.label end
			end
			Msg(("  %s (slot %d): %s %s \"%s\" ready=%s%s"):format(b:GetName() or "?", b.action, kind, tostring(id),
				tostring(name), tostring(ready), #hits > 0 and (" -> |cffffff80" .. table.concat(hits, ", ") .. "|r") or ""))
		end
	end
	Msg(n .. " filled action slots on " .. #buttons .. " buttons.")
end

local function PrintAuras(unit)
	unit = (unit ~= "" and unit) or "player"
	if not UnitExists(unit) then
		Msg("no unit '" .. unit .. "'. Try player, target, party1.")
		return
	end
	if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then
		Msg("C_UnitAuras.GetAuraDataByIndex isn't available on this client.")
		return
	end
	Msg("buffs on " .. (UnitName(unit) or unit) .. ":")
	for i = 1, MAX_AURAS do
		local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HELPFUL")
		if not ok or not aura then break end
		local name, src = aura.name, aura.sourceUnit
		Msg(("  %d. %s (spell %s, from %s)"):format(i,
			IsSecret(name) and "<secret>" or tostring(name),
			IsSecret(aura.spellId) and "?" or tostring(aura.spellId),
			IsSecret(src) and "?" or tostring(src)))
	end
	if unit == "player" then
		Msg("weapon enchants (use these names with \"My weapon lacks the enchant\"):")
		for _, slot in ipairs(WEAPON_SLOTS) do
			local active = TempEnchantActive(slot)
			local lines = active and WeaponTooltipLines(slot)
			Msg(("  %s: %s%s"):format(slot == WEAPON_SLOTS[1] and "main hand" or "off hand",
				active == nil and "can't tell" or active and "temporary enchant" or "none",
				lines and (" | tooltip lines: " .. table.concat(lines, " / ")) or ""))
		end
	end
end

local function Help()
	Msg("/vigil  (open or close the Spell Vigil window)")
	Msg("/vigil on | off  (turn reminders on or off)")
	Msg("/vigil expiring on | off | <seconds>  (also glow when a buff or weapon enchant is about to run out)")
	Msg("/vigil list  (your reminders and whether they're needed)")
	Msg("/vigil add [self|party|single] <spell>[ = <buff>, <buff>]  (new reminder; * is a wildcard)")
	Msg("     e.g. /vigil add party Arcane Intellect   or   /vigil add Demon Skin = Demon Skin, Demon Armor")
	Msg("/vigil remove <spell>  (remove one you added)")
	Msg("/vigil test  (glow every filled button for " .. TEST_SECONDS .. " s to preview the look)")
	Msg("/vigil bars  (what's on your bars and which reminder it belongs to)")
	Msg("/vigil auras [unit]  (buff names on you or a unit, to get names right)")
	Msg("/vigil debug  (internal state)")
end

SLASH_SPELLVIGIL1 = "/vigil"
SlashCmdList["SPELLVIGIL"] = function(msg)
	if not ns.db then return end
	msg = Trim(msg or "")
	local cmd, rest = msg:match("^(%S*)%s*(.-)$")
	cmd = (cmd or ""):lower()
	if cmd == "debug" then
		PrintDebug()
	elseif cmd == "list" then
		if #reminders == 0 then Msg("no reminders yet.") end
		for _, r in ipairs(reminders) do Msg("  " .. ReminderLine(r)) end
	elseif cmd == "bars" then
		PrintBars()
	elseif cmd == "auras" then
		PrintAuras(rest:lower())
	elseif cmd == "test" then
		ns.testUntil = GetTime() + TEST_SECONDS
		ns.ForceUpdate()
		Msg("showing the reminder glow on every filled button for " .. TEST_SECONDS .. " seconds.")
	elseif cmd == "on" or cmd == "off" then
		ns.db.enabled = (cmd == "on")
		ns.ForceUpdate()
		Msg(ns.db.enabled and "enabled." or "disabled.")
		if ns.RefreshOptions then ns.RefreshOptions() end
	elseif cmd == "expiring" then
		local arg = rest:lower()
		local secs = tonumber(arg)
		if arg == "on" or arg == "off" then
			ns.db.expiring = (arg == "on")
		elseif secs and secs > 0 then
			ns.db.expiring, ns.db.expiringSeconds = true, math.floor(secs)
		elseif arg ~= "" then
			Msg("use /vigil expiring on, off, or a number of seconds (e.g. /vigil expiring 120).")
			return
		end
		ns.ForceUpdate()
		Msg("about to expire: " .. ExpiringText() .. ".")
		if ns.RefreshOptions then ns.RefreshOptions() end
	elseif cmd == "add" then
		local kind, text = rest:match("^(%S+)%s+(.+)$")
		if not (kind and ns.KIND_TEXT[kind:lower()]) then
			kind, text = "self", rest
		end
		local c, err = ns.AddCustom(kind:lower(), text)
		if c then
			Msg(("added %s: glows when %s."):format(c.label, ns.ConditionText(c.rule.conditions[1]):lower()))
			ns.ForceUpdate()
			if ns.RefreshOptions then ns.RefreshOptions() end
		else
			Msg(err)
		end
	elseif cmd == "remove" then
		local c = ns.RemoveCustom("custom:" .. rest:lower()) or ns.RemoveCustom(rest)
		if c then
			Msg("removed " .. c.label .. ".")
			ns.ForceUpdate()
			if ns.RefreshOptions then ns.RefreshOptions() end
		else
			Msg("no reminder you added is called '" .. rest .. "' (built-in ones can only be turned off).")
		end
	elseif cmd == "help" or cmd == "?" then
		Help()
	else
		if ns.OpenOptions then ns.OpenOptions() end
	end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local RUNTIME_EVENTS = {
	"PLAYER_ENTERING_WORLD", "UNIT_AURA", "GROUP_ROSTER_UPDATE",
	"SPELL_UPDATE_COOLDOWN", "SPELL_UPDATE_USABLE", "SPELLS_CHANGED",
	"BAG_UPDATE_DELAYED", "BAG_UPDATE_COOLDOWN", "GET_ITEM_INFO_RECEIVED",
	"ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_PAGE_CHANGED", "UPDATE_BONUS_ACTIONBAR",
	"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
	"PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST",
	"PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED",
	"UNIT_CONNECTION", "UNIT_FLAGS",
	"UNIT_INVENTORY_CHANGED", "WEAPON_ENCHANT_CHANGED", "PLAYER_EQUIPMENT_CHANGED",
}

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")

frame:SetScript("OnEvent", function(self, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then InitDB() end
		return
	elseif event == "PLAYER_LOGIN" then
		CollectButtons()
		ns.BuildReminders()
		if ns.BuildOptions then
			local ok, err = pcall(ns.BuildOptions)
			if not ok then ns.SetError("options", err) end
		end
		for _, ev in ipairs(RUNTIME_EVENTS) do
			-- Unknown event names error on some clients; skip those.
			pcall(self.RegisterEvent, self, ev)
		end
		self:SetScript("OnUpdate", function(_, dt)
			sinceUpdate = sinceUpdate + dt
			if sinceUpdate < UPDATE_MIN then return end
			if not dirty and sinceUpdate < UPDATE_MAX then return end
			ns.ForceUpdate()
		end)
		return
	elseif event == "GET_ITEM_INFO_RECEIVED" then
		wipe(itemNames)
	elseif event == "SPELLS_CHANGED" then
		wipe(spellNames)
	elseif event == "PLAYER_ENTERING_WORLD" then
		CollectButtons()
	end
	ns.MarkDirty()
end)
