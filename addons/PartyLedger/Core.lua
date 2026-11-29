local ADDON_NAME, ns = ...

-- PartyLedger
-- Remembers the players you group with and lets you flag the ones you never
-- want to group with again. When a flagged player is in your group (they join
-- yours, or you join theirs) or invites you, PartyLedger warns you with a chat
-- line only you see, or posts the warning to party/raid chat.
--
-- Players are keyed by their character GUID ("Player-<server>-<id>"). The GUID
-- stays the same when a character is renamed, so a renamed player is still
-- recognised; the old name is kept in the record. The GUID changes on a realm
-- or faction transfer, and alts are separate characters, so neither can be
-- matched. Group members' GUIDs are readable (UnitGUID is only secret for
-- units outside your party/raid), and a group invite carries the inviter's GUID.

local PREFIX = "|cff33ccffPartyLedger:|r "
local ALERT_PREFIX = "|cffff4040PartyLedger:|r "
local SCAN_DELAY = 1.5      -- seconds to let the roster settle before scanning
local RESCAN_DELAY = 3      -- retry while some names are still "Unknown"
local MAX_RESCANS = 5
local MAX_CHAT_BYTES = 255  -- longest chat message the server accepts

ns.ALERT_PREFIX = ALERT_PREFIX
ns.ICON = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01" -- also ## IconTexture in the TOC
ns.stats = { scans = 0, private = 0, party = 0, rolls = 0, renames = 0 }

local function Msg(text) print(PREFIX .. text) end
ns.Msg = Msg

function ns.SetError(where, err)
	ns.lastErr = date("%H:%M:%S") .. " " .. where .. ": " .. tostring(err)
end

-- Runs fn in pcall; on error, records it for /pledger debug and returns nil.
function ns.SafeCall(where, fn, ...)
	local ok, a, b, c = pcall(fn, ...)
	if not ok then
		ns.SetError(where, a)
		return nil
	end
	return a, b, c
end

-- False for nil and for secret values the client won't let addons read.
local function Readable(v)
	if v == nil then return false end
	if issecretvalue and issecretvalue(v) then return false end
	if canaccessvalue and not canaccessvalue(v) then return false end
	return true
end
ns.Readable = Readable

local function IsPlayerGUID(guid)
	return Readable(guid) and type(guid) == "string" and guid:find("^Player%-") ~= nil
end
ns.IsPlayerGUID = IsPlayerGUID

-- Players added by name have no GUID yet; their record is stored under
-- "Name:<name key>" until PartyLedger meets them (see LinkPending).
local PENDING_PREFIX = "Name:"
local function IsPending(key)
	return type(key) == "string" and key:sub(1, #PENDING_PREFIX) == PENDING_PREFIX
end
ns.IsPending = IsPending

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
-- {name} full name ("Ana Bell"), {reason} the reason you typed, {needs} how many
-- Need rolls PartyLedger saw from them, {class}, {level}.
ns.DEFAULT_TEMPLATES = {
	"Heads up: {name} rolled Need on everything the last time I grouped with them. I won't group with them again.",
	"Warning: {name} has stolen loot before ({reason}). Do not party with them.",
	"{name} ninja-looted in one of my groups. Watch your loot rolls.",
	"FYI: {name} is on my do-not-group list: {reason}.",
}

local defaults = {
	history = false,        -- record everyone you group with
	alerts = false,         -- warn when a flagged player is in your group or invites you
	tooltip = false,        -- flag/note lines on player tooltips
	menu = false,           -- PartyLedger entries in player right-click menus
	minimapButton = false,  -- round button on the minimap
	minimapAngle = 160,     -- its position around the minimap, in degrees
	partySend = "auto",     -- "auto": post to group chat; "chatbox": put it in the chat box for you to send
	partyCooldown = 600,    -- seconds before one player's warning is posted to group chat again
	defaultMode = "private", -- warning mode for newly flagged players: "private" or "party"
	defaultTemplate = 1,
	players = {},           -- [guid] = record (see UpdateRecord)
	lastRoster = {},        -- [guid] = true: group members at the last scan (survives /reload)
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

local function InitDB()
	PartyLedgerDB = PartyLedgerDB or {}
	local db = PartyLedgerDB
	CopyDefaults(defaults, db)
	if type(db.templates) ~= "table" or #db.templates == 0 then
		db.templates = {}
		for i, t in ipairs(ns.DEFAULT_TEMPLATES) do db.templates[i] = t end
	end
	for guid, p in pairs(db.players) do
		if type(p) ~= "table" or not (IsPlayerGUID(guid) or IsPending(guid)) then
			db.players[guid] = nil
		else
			if type(p.rolls) ~= "table" then p.rolls = {} end
			for _, k in ipairs({ "need", "greed", "pass" }) do p.rolls[k] = tonumber(p.rolls[k]) or 0 end
			if type(p.flag) == "table" then
				local f = p.flag
				if f.mode ~= "party" then f.mode = "private" end
				f.template = tonumber(f.template) or 1
				f.reason = type(f.reason) == "string" and f.reason or ""
				f.custom = type(f.custom) == "string" and f.custom or ""
			elseif p.flag ~= nil then
				p.flag = nil
			end
		end
	end
	ns.db = db
end

---------------------------------------------------------------------------
-- Names
---------------------------------------------------------------------------
local myRealm
local function MyRealm()
	if not myRealm then
		myRealm = (GetNormalizedRealmName and GetNormalizedRealmName()) or (GetRealmName and GetRealmName():gsub("%s", "")) or "?"
		if myRealm == "" then myRealm = nil end
	end
	return myRealm or "?"
end
ns.MyRealm = MyRealm

-- Forever characters have a surname, and UnitName returns it where retail
-- returns the realm ("Ana", "Bell"). It's stored in p.realm and shown the
-- way the game shows it: "Ana Bell". A missing surname falls back to your
-- realm name in ReadUnit; that one isn't shown.
local function Surname(p)
	local s = p.realm
	if s and s ~= "" and s ~= MyRealm() then return s end
end

function ns.DisplayName(p)
	if not p.name then return "?" end
	local s = Surname(p)
	return s and (p.name .. " " .. s) or p.name
end

-- The ways a name can be written: "Ana", "Ana Bell", "Ana-Bell".
function ns.NameForms(p)
	if not p.name then return {} end
	local s = Surname(p)
	if not s then return { p.name } end
	return { p.name, p.name .. " " .. s, p.name .. "-" .. s }
end

function ns.ClassColored(p, text)
	text = text or ns.DisplayName(p)
	local c = p.class and (C_ClassColor and C_ClassColor.GetClassColor(p.class) or RAID_CLASS_COLORS and RAID_CLASS_COLORS[p.class])
	if c and c.WrapTextInColorCode then return c:WrapTextInColorCode(text) end
	return text
end

-- Localized race ("Undead"); older records only have the token ("Scourge").
function ns.RaceName(p)
	if p.raceName then return p.raceName end
	if p.race == "Scourge" then return "Undead" end
	return p.race or ""
end

function ns.ClassName(p)
	if not p.class then return "" end
	return (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[p.class]) or p.class:sub(1, 1) .. p.class:sub(2):lower()
end

-- "Ana Bell" / "Ana-Bell" / "ana bell" -> "anabell".
local function NameKey(name)
	if type(name) ~= "string" or name == "" then return nil end
	return (name:gsub("[%s%-]", ""):lower())
end

-- GUID of the recorded player currently called `name`, if any. Only used
-- where the client gives no GUID (e.g. chat names, old invite events).
function ns.FindByName(name)
	local key = NameKey(name)
	if not key then return nil end
	for guid, p in pairs(ns.db.players) do
		if p.name and NameKey(ns.DisplayName(p)) == key then return guid end
	end
end

---------------------------------------------------------------------------
-- Records
---------------------------------------------------------------------------
-- guid, info for a player unit. info is nil while the name is still unknown.
local function ReadUnit(unit)
	if not UnitExists(unit) or not UnitIsPlayer(unit) then return nil end
	local guid = UnitGUID(unit)
	if not IsPlayerGUID(guid) then return nil end
	local name, realm = UnitName(unit)
	if not Readable(name) or name == "" or name == UNKNOWNOBJECT or name == UNKNOWN then return guid, nil end
	if not Readable(realm) or realm == "" then realm = MyRealm() end
	local _, class = UnitClass(unit)
	local raceName, race = UnitRace(unit)
	local level = UnitLevel(unit)
	return guid, {
		name = name,
		realm = realm,
		class = Readable(class) and class or nil,
		race = Readable(race) and race or nil,
		raceName = Readable(raceName) and raceName or nil,
		level = Readable(level) and level > 0 and level or nil,
	}
end
ns.ReadUnit = ReadUnit

-- Info for a GUID the client has cached (seen recently), without a unit.
function ns.InfoFromGUID(guid)
	if not (IsPlayerGUID(guid) and GetPlayerInfoByGUID) then return nil end
	local _, class, _, race, _, name, realm = GetPlayerInfoByGUID(guid)
	if not Readable(name) or not name or name == "" then return nil end
	if not Readable(realm) or not realm or realm == "" then realm = MyRealm() end
	return { name = name, realm = realm, class = Readable(class) and class or nil, race = Readable(race) and race or nil }
end

-- Creates or updates the record for guid. A new name for a known GUID is a
-- rename: the old name goes into p.oldNames.
function ns.UpdateRecord(guid, info, now)
	now = now or time()
	local players = ns.db.players
	local p = players[guid]
	-- Someone you added by name: their record moves to this GUID.
	if not p and ns.LinkPending(guid, info) then return players[guid] end
	if not p then
		p = { first = now, groups = 0, rolls = { need = 0, greed = 0, pass = 0 } }
		players[guid] = p
	end
	if info and info.name then
		if p.name and (p.name ~= info.name or p.realm ~= info.realm) then
			p.oldNames = p.oldNames or {}
			tinsert(p.oldNames, { name = ns.DisplayName(p), changed = now })
			ns.stats.renames = ns.stats.renames + 1
			if p.flag and ns.db.alerts then
				print(ALERT_PREFIX .. ("flagged player %s is now called %s."):format(ns.DisplayName(p),
					ns.DisplayName(info)))
			end
		end
		p.name, p.realm = info.name, info.realm
		p.class = info.class or p.class
		p.race = info.race or p.race
		p.raceName = info.raceName or p.raceName
		p.level = info.level or p.level
	end
	p.last = now
	return p
end

function ns.Forget(guid)
	ns.db.players[guid] = nil
	if ns.RefreshUI then ns.RefreshUI() end
end

---------------------------------------------------------------------------
-- Adding players by name
---------------------------------------------------------------------------
-- "Ana Bell" / "Ana-Bell" / "Ana" -> { name = "Ana", realm = "Bell" }
-- (the surname lives in .realm, as UnitName returns it).
function ns.ParseName(text)
	if not Readable(text) or type(text) ~= "string" then return nil end
	text = text:gsub("^%s+", ""):gsub("%s+$", "")
	if text == "" then return nil end
	local first, surname = text:match("^([^%s%-]+)[%s%-]+(.+)$")
	return { name = first or text, realm = surname }
end

-- Adds a name-only record. Returns its key, and true if that player was
-- already in the list (by ID or by name).
function ns.AddByName(text)
	local info = ns.ParseName(text)
	if not info then return nil end
	local existing = ns.FindByName(ns.DisplayName(info))
	if existing then return existing, true end
	local now = time()
	local key = PENDING_PREFIX .. NameKey(ns.DisplayName(info))
	ns.db.players[key] = {
		name = info.name,
		realm = info.realm,
		first = now,
		last = now,
		groups = 0,
		rolls = { need = 0, greed = 0, pass = 0 },
	}
	if ns.RefreshUI then ns.RefreshUI() end
	return key, false
end

-- Moves a name-only record to the player's GUID once PartyLedger meets them.
-- info: { name, realm } as from ReadUnit/InfoFromGUID. Matches "first surname",
-- or just the first name if that's all you typed.
function ns.LinkPending(guid, info)
	local players = ns.db.players
	if not (IsPlayerGUID(guid) and info and info.name) or players[guid] then return false end
	local key = PENDING_PREFIX .. NameKey(ns.DisplayName(info))
	if not players[key] then key = PENDING_PREFIX .. NameKey(info.name) end
	local p = players[key]
	if not p then return false end
	players[key] = nil
	-- take the game's spelling, so it isn't mistaken for a rename
	p.name, p.realm = info.name, info.realm
	players[guid] = p
	ns.UpdateRecord(guid, info)
	Msg(("found %s, whom you added by name. They're now tracked by their character ID."):format(ns.DisplayName(p)))
	if ns.OnRelinked then ns.OnRelinked(key, guid) end
	return true
end

function ns.HasPending()
	for key in pairs(ns.db.players) do
		if IsPending(key) then return true end
	end
	return false
end

function ns.SetFlag(guid, on)
	local db = ns.db
	local p = db.players[guid]
	if not p then return end
	if on then
		if not p.flag then
			p.flag = {
				since = time(),
				reason = "",
				mode = db.defaultMode == "party" and "party" or "private",
				template = db.defaultTemplate or 1,
				custom = "",
			}
		end
		-- Flagging someone who's in the group right now doesn't post a warning;
		-- the window's "Send to group" button does that on purpose.
		if ns.present[guid] then ns.alerted[guid] = true end
	else
		p.flag = nil
	end
	if ns.RefreshUI then ns.RefreshUI() end
end

---------------------------------------------------------------------------
-- Messages
---------------------------------------------------------------------------
local function Truncate(s, n)
	if #s <= n then return s end
	-- cut without leaving half a UTF-8 character
	return (s:sub(1, n):gsub("[\192-\255][\128-\191]*$", ""))
end

-- Fills in {name}, {reason}, {needs}, {class}, {level}. Unknown {words} stay as typed.
function ns.Expand(text, p)
	local f = p.flag or {}
	local vars = {
		name = ns.DisplayName(p),
		reason = (f.reason and f.reason ~= "") and f.reason or "no reason given",
		needs = tostring(p.rolls and p.rolls.need or 0),
		class = ns.ClassName(p),
		level = p.level and tostring(p.level) or "?",
	}
	return (text:gsub("{(%a+)}", function(k) return vars[k:lower()] end))
end

-- The template text (not yet expanded) a flagged player's warning uses.
function ns.TemplateText(p)
	local db, f = ns.db, p.flag
	if f and f.template == 0 and f.custom and f.custom:find("%S") then return f.custom end
	local i = f and f.template or db.defaultTemplate
	return db.templates[i] or db.templates[1] or ns.DEFAULT_TEMPLATES[1]
end

function ns.MessageFor(p)
	return ns.Expand(ns.TemplateText(p), p)
end

-- "PARTY", "RAID", "INSTANCE_CHAT" or nil when not in a group.
function ns.GroupChannel()
	if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
	if IsInRaid() then return "RAID" end
	if IsInGroup() then return "PARTY" end
end

local SLASH_FOR = { PARTY = "/p", RAID = "/raid", INSTANCE_CHAT = "/i" }

local function OpenChatWith(text)
	if ChatFrameUtil and ChatFrameUtil.OpenChat then
		ChatFrameUtil.OpenChat(text)
	elseif ChatFrame_OpenChat then
		ChatFrame_OpenChat(text)
	else
		return false
	end
	return true
end

-- Posts a flagged player's warning to group chat. force skips the cooldown.
-- Returns true when it was posted (or put in the chat box).
function ns.SendToGroup(p, force)
	local db = ns.db
	local channel = ns.GroupChannel()
	if not channel then
		Msg("you're not in a group.")
		return false
	end
	local now = time()
	local f = p.flag
	if not force and f and f.lastParty and now - f.lastParty < db.partyCooldown then
		Msg(("not posting the warning about %s to group chat again yet (posted %d min ago)."):format(
			ns.DisplayName(p), math.floor((now - f.lastParty) / 60)))
		return false
	end
	-- Chat rejects stray | escape codes; templates are plain text anyway.
	local text = Truncate(ns.MessageFor(p):gsub("|", ""), MAX_CHAT_BYTES)
	if db.partySend == "chatbox" then
		if not OpenChatWith(SLASH_FOR[channel] .. " " .. text) then
			ns.SetError("chat box", "no ChatFrameUtil.OpenChat")
			return false
		end
	else
		local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
		local ok, err = pcall(send, text, channel)
		if not ok then
			ns.SetError("send", err)
			return false
		end
	end
	if f then f.lastParty = now end
	ns.stats.party = ns.stats.party + 1
	return true
end

-- A chat line only you see.
function ns.PrivateAlert(p, lead)
	print(ALERT_PREFIX .. (lead and (lead .. " ") or "") .. ns.MessageFor(p))
	ns.stats.private = ns.stats.private + 1
end

-- why: "group" (they're in your group) or "invite" (they invited you)
function ns.Alert(guid, why)
	local p = ns.db.players[guid]
	if not (p and p.flag) then return end
	if why == "invite" then
		ns.PrivateAlert(p, ("|cffffd100%s|r (flagged) is inviting you to a group."):format(ns.DisplayName(p)))
		if PlaySound and SOUNDKIT and SOUNDKIT.RAID_WARNING then PlaySound(SOUNDKIT.RAID_WARNING) end
		return
	end
	if p.flag.mode == "party" and ns.SendToGroup(p, false) then return end
	ns.PrivateAlert(p, ("|cffffd100%s|r (flagged) is in your group."):format(ns.DisplayName(p)))
	if PlaySound and SOUNDKIT and SOUNDKIT.RAID_WARNING then PlaySound(SOUNDKIT.RAID_WARNING) end
end

---------------------------------------------------------------------------
-- Group roster
---------------------------------------------------------------------------
local present = {}       -- [guid] = unit token at the last scan
local alerted = {}       -- [guid] = true once warned while in this group
local rosterByName = {}  -- every NameForms() spelling = guid of group members (loot lines)
ns.present, ns.alerted, ns.rosterByName = present, alerted, rosterByName

local function GroupUnits()
	local units = {}
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
	elseif IsInGroup() then
		for i = 1, GetNumSubgroupMembers() do units[#units + 1] = "party" .. i end
	end
	return units
end

local scanTimer, rescans, firstScan = nil, 0, true
local QueueScan

local function Scan()
	local db = ns.db
	ns.stats.scans = ns.stats.scans + 1
	local now = time()
	local seen, toAlert, unknown = {}, {}, false
	-- After a /reload, last session's members count as already present.
	local before = present
	if firstScan then
		before = db.lastRoster
		firstScan = false
	end
	wipe(rosterByName)
	for _, unit in ipairs(GroupUnits()) do
		if not UnitIsUnit(unit, "player") then
			local guid, info = ReadUnit(unit)
			if guid then
				seen[guid] = unit
				if not info then unknown = true end
				local p = db.players[guid]
				if not p and info and ns.LinkPending(guid, info) then p = db.players[guid] end
				if info and (db.history or p) then
					p = ns.UpdateRecord(guid, info, now)
					if not before[guid] then
						p.groups = (p.groups or 0) + 1
						local zone = GetRealZoneText and GetRealZoneText()
						if Readable(zone) and zone ~= "" then p.zone = zone end
					end
				end
				if p and p.name then
					for _, form in ipairs(ns.NameForms(p)) do rosterByName[form] = guid end
				end
				if p and p.flag and info and not alerted[guid] then toAlert[#toAlert + 1] = guid end
			end
		end
	end
	-- Someone who left and comes back gets warned about again.
	for guid in pairs(alerted) do
		if not seen[guid] then alerted[guid] = nil end
	end
	wipe(present)
	wipe(db.lastRoster)
	for guid, unit in pairs(seen) do
		present[guid] = unit
		db.lastRoster[guid] = true
	end
	if db.alerts then
		for _, guid in ipairs(toAlert) do
			alerted[guid] = true
			ns.SafeCall("alert", ns.Alert, guid, "group")
		end
	end
	if unknown and rescans < MAX_RESCANS then
		rescans = rescans + 1
		QueueScan(RESCAN_DELAY)
	elseif not unknown then
		rescans = 0
	end
	if ns.RefreshUI then ns.RefreshUI() end
end

QueueScan = function(delay)
	if scanTimer then scanTimer:Cancel() end
	scanTimer = C_Timer.NewTimer(delay or SCAN_DELAY, function()
		scanTimer = nil
		ns.SafeCall("scan", Scan)
	end)
end
ns.QueueScan = QueueScan

local function OnInvite(name, guid)
	local db = ns.db
	if not db.alerts then return end
	if IsPlayerGUID(guid) then
		if not db.players[guid] then ns.LinkPending(guid, ns.InfoFromGUID(guid) or ns.ParseName(name)) end
	else
		guid = Readable(name) and ns.FindByName(name) or nil
	end
	if not guid then return end
	local p = db.players[guid]
	if not (p and p.flag) then return end
	local info = ns.InfoFromGUID(guid)
	if info then ns.UpdateRecord(guid, info) end
	ns.Alert(guid, "invite")
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local function OnOff(v) return v and "|cff40ff40on|r" or "|cffff4040off|r" end

local function PrintDebug()
	local db, s = ns.db, ns.stats
	local total, flagged, pending = 0, 0, 0
	for key, p in pairs(db.players) do
		total = total + 1
		if p.flag then flagged = flagged + 1 end
		if IsPending(key) then pending = pending + 1 end
	end
	Msg(("record history: %s | warnings: %s | tooltips: %s | right-click menus: %s | minimap button: %s (%d°)"):format(
		OnOff(db.history), OnOff(db.alerts), OnOff(db.tooltip), OnOff(db.menu), OnOff(db.minimapButton),
		math.floor(db.minimapAngle or 0)))
	Msg(("group chat: %s, cooldown %d min | new flags: %s, template %d of %d"):format(
		db.partySend == "chatbox" and "put in chat box" or "send automatically", math.floor(db.partyCooldown / 60),
		db.defaultMode, db.defaultTemplate, #db.templates))
	Msg(("added by name, not seen yet: %d"):format(pending))
	Msg(("players recorded: %d, flagged: %d | scans: %d | warnings: %d private, %d group | Need/Greed/Pass lines counted: %d | renames seen: %d")
		:format(total, flagged, s.scans, s.private, s.party, s.rolls, s.renames))
	Msg(("group channel: %s | realm: %s | SendChatMessage: %s | OpenChat: %s"):format(
		tostring(ns.GroupChannel()), MyRealm(),
		tostring((C_ChatInfo and C_ChatInfo.SendChatMessage and "C_ChatInfo") or (SendChatMessage and "global") or "missing"),
		tostring(ChatFrameUtil and ChatFrameUtil.OpenChat ~= nil)))
	local any = false
	for guid, unit in pairs(present) do
		any = true
		local p = db.players[guid]
		Msg(("  %s %s: %s%s"):format(unit, guid, p and ns.DisplayName(p) or "(not recorded)",
			p and p.flag and (" |cffff4040flagged (" .. p.flag.mode .. ")|r" .. (alerted[guid] and ", warned" or "")) or ""))
	end
	if not any then Msg("  (no other group members)") end
	if ns.PrintLootDebug then ns.PrintLootDebug() end
	Msg("last error: " .. tostring(ns.lastErr or "none"))
end

-- Flags your current target (a player), recording them if needed.
local function FlagTarget()
	local guid, info = ReadUnit("target")
	if not guid then
		Msg("target a player first.")
		return
	end
	ns.UpdateRecord(guid, info)
	ns.SetFlag(guid, true)
	Msg(("flagged %s. Set the reason and warning in the window."):format(ns.DisplayName(ns.db.players[guid])))
	if ns.ShowPlayer then ns.ShowPlayer(guid) end
end

local function Toggle(key, label, value)
	if value == "on" then
		ns.db[key] = true
	elseif value == "off" then
		ns.db[key] = false
	else
		ns.db[key] = not ns.db[key]
	end
	Msg(label .. ": " .. OnOff(ns.db[key]))
	if key == "history" or key == "alerts" then QueueScan(0.2) end
	if ns.RefreshUI then ns.RefreshUI() end
	if ns.RefreshOptions then ns.RefreshOptions() end
end

SLASH_PARTYLEDGER1 = "/pledger"
SLASH_PARTYLEDGER2 = "/partyledger"
SlashCmdList["PARTYLEDGER"] = function(msg)
	if not ns.db then return end
	local rawMsg = msg or ""
	msg = rawMsg:lower():gsub("^%s+", ""):gsub("%s+$", "")
	local cmd, arg = msg:match("^(%S*)%s*(.-)$")
	if cmd == "debug" then
		PrintDebug()
	elseif cmd == "add" then
		-- keep the name's capitals: re-read it from the raw input
		local name = (rawMsg or ""):match("^%s*%S+%s+(.-)%s*$")
		if not name or name == "" then
			if ns.ShowAddDialog then ns.ShowAddDialog() end
			return
		end
		local key, existed = ns.AddByName(name)
		if key then
			Msg(existed and (name .. " is already in your list.") or ("added " .. name .. "."))
			if ns.ShowPlayer then ns.ShowPlayer(key) end
		end
	elseif cmd == "flag" then
		FlagTarget()
	elseif cmd == "history" then
		Toggle("history", "record history", arg)
	elseif cmd == "alerts" or cmd == "warnings" then
		Toggle("alerts", "warnings", arg)
	elseif cmd == "minimap" then
		Toggle("minimapButton", "minimap button", arg)
		if ns.UpdateMinimapButton then ns.UpdateMinimapButton() end
	elseif cmd == "options" or cmd == "config" then
		if ns.OpenOptions then ns.OpenOptions() end
	elseif cmd == "help" or cmd == "?" then
		Msg("/pledger  (open the window)")
		Msg("/pledger add [first name surname]  (add a player by name)")
		Msg("/pledger flag  (flag your current target)")
		Msg("/pledger history on | off  (record everyone you group with)")
		Msg("/pledger alerts on | off  (warn about flagged players)")
		Msg("/pledger minimap on | off  (show the minimap button)")
		Msg("/pledger options  (settings and message templates)")
		Msg("/pledger debug  (internal state)")
	else
		if ns.ToggleWindow then ns.ToggleWindow() end
	end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")

frame:SetScript("OnEvent", function(self, event, ...)
	if event == "ADDON_LOADED" then
		if ... == ADDON_NAME then InitDB() end
	elseif event == "PLAYER_LOGIN" then
		for _, step in ipairs({ "InitLoot", "InitIntegrations", "BuildOptions" }) do
			if ns[step] then ns.SafeCall(step, ns[step]) end
		end
		self:RegisterEvent("GROUP_ROSTER_UPDATE")
		self:RegisterEvent("PLAYER_ENTERING_WORLD")
		self:RegisterEvent("PARTY_INVITE_REQUEST")
		self:RegisterEvent("ADDON_ACTION_BLOCKED")
		self:RegisterEvent("ADDON_ACTION_FORBIDDEN")
		QueueScan()
	elseif event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ENTERING_WORLD" then
		QueueScan()
	elseif event == "PARTY_INVITE_REQUEST" then
		local name, _, _, _, _, _, _, guid = ...
		ns.SafeCall("invite", OnInvite, name, guid)
	elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
		local addon, func = ...
		if addon == ADDON_NAME then
			ns.SetError("blocked", tostring(func))
			Msg("the game blocked " .. tostring(func) .. ". If group warnings don't appear, set Group chat to "
				.. "\"Put in chat box\" in /pledger options.")
		end
	end
end)
