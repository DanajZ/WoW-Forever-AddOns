local ADDON_NAME, ns = ...

-- ChatSweeper
-- Chat lines of selected message types are shown normally, then deleted from
-- the chat window once they are older than a per-type delay (by default: as
-- soon as the line has faded out).
--
-- How it works: every chat window's AddMessage is post-hooked. Messages from
-- chat events carry ChatTypeInfo[type].id as their first extra argument, so we
-- know their type. Lines we want gone are queued with an expiry time; a 1 s
-- ticker removes expired lines with the window's public
-- RemoveMessagesByPredicate API. Lines from chat events also carry a unique
-- eventArgs table, which lets us delete exactly the right line; other lines
-- are matched by text + type, oldest first.

local PREFIX = "|cff33ccffChatSweeper:|r "
local SWEEP_INTERVAL = 1
local MAX_QUEUE = 1000

ns.stats = { hooked = 0, queued = 0, removed = 0, missed = 0, paused = 0 }

local function Msg(text) print(PREFIX .. text) end
ns.Msg = Msg

local function SetError(where, err)
	ns.lastErr = where .. ": " .. tostring(err)
end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
local defaults = {
	enabled = true,
	pauseWhenScrolled = true,
	windows = {},   -- [frameName] = false to leave that window alone
	types = {},     -- [key] = { on = bool, delay = seconds (0 = when faded) }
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
	ChatSweeperDB = ChatSweeperDB or {}
	local db = ChatSweeperDB
	CopyDefaults(defaults, db)
	for _, section in ipairs(ns.SECTIONS) do
		for _, e in ipairs(section.entries) do
			local t = db.types[e.key]
			if type(t) ~= "table" then
				t = {}
				db.types[e.key] = t
			end
			if t.on == nil then t.on = ns.DEFAULT_ON[e.key] or false end
			if type(t.delay) ~= "number" or t.delay < 0 then t.delay = ns.DELAY_WHEN_FADED end
		end
	end
	ns.db = db
end

---------------------------------------------------------------------------
-- Chat type id -> our category key
---------------------------------------------------------------------------
local idToKey = {}   -- [chatTypeID] = entry key
local idToType = {}  -- [chatTypeID] = ChatTypeInfo name (debug output only)
ns.idToKey, ns.idToType = idToKey, idToType

local function TypeID(typeName)
	local info = ChatTypeInfo and ChatTypeInfo[typeName]
	if info and info.id then return info.id end
	if GetChatTypeIndex then
		local ok, id = pcall(GetChatTypeIndex, typeName)
		if ok and id and id ~= 0 then return id end
	end
end

local function TypesForEntry(e)
	local out = {}
	local group = ChatTypeGroup and ChatTypeGroup[e.key]
	if type(group) == "table" then
		for _, ev in ipairs(group) do
			if type(ev) == "string" and ev:sub(1, 9) == "CHAT_MSG_" then
				out[#out + 1] = ev:sub(10)
			end
		end
	end
	if #out == 0 then
		for _, t in ipairs(e.types or { e.key }) do out[#out + 1] = t end
	end
	return out
end

local function BuildTypeMap()
	wipe(idToKey)
	wipe(idToType)
	if ChatTypeInfo then
		for name, info in pairs(ChatTypeInfo) do
			if type(info) == "table" and info.id then idToType[info.id] = name end
		end
	end
	for _, section in ipairs(ns.SECTIONS) do
		for _, e in ipairs(section.entries) do
			for _, typeName in ipairs(TypesForEntry(e)) do
				local id = TypeID(typeName)
				if id and not idToKey[id] then idToKey[id] = e.key end
			end
		end
	end
end

---------------------------------------------------------------------------
-- Tracking new lines
---------------------------------------------------------------------------
local queues = {}     -- [chatFrame] = { {expire=, typeID=, text=, token=}, ... }
local hooked = {}     -- [chatFrame] = true
local recent = {}     -- last few lines seen (debug)
ns.queues = queues

local function IsSecret(v)
	return issecretvalue and issecretvalue(v) or false
end

local function WindowEnabled(frame)
	local name = frame:GetName()
	return not (name and ns.db.windows[name] == false)
end

local function DelayFor(frame, setting)
	local d = setting.delay or 0
	if d <= 0 then
		local visible = frame.GetTimeVisible and frame:GetTimeVisible() or 120
		local fade = frame.GetFadeDuration and frame:GetFadeDuration() or 3
		d = (visible or 120) + (fade or 3)
	end
	return d
end

local function OnAddMessage(frame, text, r, g, b, typeID, accessID, lineTypeID, event, eventArgs)
	local db = ns.db
	if not (db and db.enabled) then return end
	if IsSecret(text) or IsSecret(typeID) then return end
	if type(typeID) ~= "number" then return end

	local key = idToKey[typeID]
	recent[#recent + 1] = (idToType[typeID] or tostring(typeID)) .. " -> " .. tostring(key or "not tracked")
	if #recent > 8 then table.remove(recent, 1) end

	if not key then return end
	local setting = db.types[key]
	if not (setting and setting.on) or not WindowEnabled(frame) then return end

	local q = queues[frame]
	if not q then
		q = {}
		queues[frame] = q
	end
	q[#q + 1] = {
		expire = GetTime() + DelayFor(frame, setting),
		typeID = typeID,
		text = text,
		token = type(eventArgs) == "table" and eventArgs or nil,
	}
	if #q > MAX_QUEUE then table.remove(q, 1) end
	ns.stats.queued = ns.stats.queued + 1
end

local function HookFrame(frame)
	if not frame or hooked[frame] or not frame.AddMessage or not frame.RemoveMessagesByPredicate then return end
	hooked[frame] = true
	ns.stats.hooked = ns.stats.hooked + 1
	hooksecurefunc(frame, "AddMessage", function(...)
		local ok, err = pcall(OnAddMessage, ...)
		if not ok then SetError("track", err) end
	end)
end

local function HookAllFrames()
	for i = 1, (NUM_CHAT_WINDOWS or 10) do HookFrame(_G["ChatFrame" .. i]) end
	-- Temporary windows (whisper pop-outs) are listed in CHAT_FRAMES.
	if type(CHAT_FRAMES) == "table" then
		for _, name in ipairs(CHAT_FRAMES) do HookFrame(_G[name]) end
	end
end
ns.HookAllFrames = HookAllFrames

---------------------------------------------------------------------------
-- Removing expired lines
---------------------------------------------------------------------------
-- Removes the given queue entries from the frame. Returns how many were found.
local function RemoveEntries(frame, due)
	local tokens, byText, want = {}, {}, 0
	for _, e in ipairs(due) do
		want = want + 1
		if e.token then
			tokens[e.token] = true
		else
			local t = byText[e.typeID]
			if not t then
				t = {}
				byText[e.typeID] = t
			end
			t[e.text] = (t[e.text] or 0) + 1
		end
	end

	local found = 0
	local function Match(text, r, g, b, typeID, accessID, lineTypeID, event, eventArgs)
		if type(eventArgs) == "table" then
			if tokens[eventArgs] then
				tokens[eventArgs] = nil
				return true
			end
			return false
		end
		if IsSecret(text) or IsSecret(typeID) then return false end
		local t = byText[typeID]
		local c = t and t[text]
		if c and c > 0 then
			t[text] = c - 1
			return true
		end
		return false
	end

	-- Blizzard walks the history oldest -> newest, so identical text
	-- matches remove the oldest copies first.
	frame:RemoveMessagesByPredicate(function(...)
		local ok, res = pcall(Match, ...)
		if not ok then
			SetError("match", res)
			return false
		end
		if res then found = found + 1 end
		return res
	end)

	ns.stats.removed = ns.stats.removed + found
	ns.stats.missed = ns.stats.missed + (want - found)
	return found
end

-- force = true removes every queued line now, ignoring expiry and scroll state.
local function Sweep(force)
	local now = GetTime()
	for frame, q in pairs(queues) do
		if #q > 0 then
			local paused = not force and ns.db.pauseWhenScrolled
				and frame.AtBottom and not frame:AtBottom()
			if paused then
				ns.stats.paused = ns.stats.paused + 1
			else
				local due, keep = {}, {}
				for _, e in ipairs(q) do
					if force or e.expire <= now then
						due[#due + 1] = e
					else
						keep[#keep + 1] = e
					end
				end
				if #due > 0 then
					queues[frame] = keep
					local ok, err = pcall(RemoveEntries, frame, due)
					if not ok then SetError("remove", err) end
				end
			end
		end
	end
end
ns.Sweep = Sweep

-- Called when a type is switched off: forget its queued lines so they stay.
function ns.ForgetKey(key)
	for frame, q in pairs(queues) do
		local keep = {}
		for _, e in ipairs(q) do
			if idToKey[e.typeID] ~= key then keep[#keep + 1] = e end
		end
		queues[frame] = keep
	end
end

-- Called when a window is excluded: forget its queued lines.
function ns.ForgetFrame(frame)
	queues[frame] = nil
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local function FrameLabel(frame)
	local tab = frame:GetName() and _G[frame:GetName() .. "Tab"]
	local label = tab and tab.GetText and tab:GetText()
	return (frame:GetName() or "?") .. (label and (" (" .. label .. ")") or "")
end

local function PrintDebug()
	local db, s = ns.db, ns.stats
	local mapped = 0
	for _ in pairs(idToKey) do mapped = mapped + 1 end
	Msg("enabled: " .. tostring(db.enabled) .. " | pause when scrolled up: " .. tostring(db.pauseWhenScrolled)
		.. " | chat type ids mapped: " .. mapped)
	Msg(("windows hooked: %d | lines queued: %d | removed: %d | not found: %d | sweeps paused (scrolled up): %d")
		:format(s.hooked, s.queued, s.removed, s.missed, s.paused))
	local now = GetTime()
	for frame, q in pairs(queues) do
		if #q > 0 then
			local nextIn = math.huge
			for _, e in ipairs(q) do nextIn = math.min(nextIn, e.expire - now) end
			Msg(("  %s: %d waiting, next in %.0fs, at bottom: %s"):format(
				FrameLabel(frame), #q, math.max(0, nextIn), tostring(frame.AtBottom and frame:AtBottom())))
		end
	end
	local loot = TypeID("LOOT")
	Msg("LOOT type id: " .. tostring(loot) .. " -> " .. tostring(loot and idToKey[loot]))
	Msg("last lines seen (chat type -> category):")
	for _, line in ipairs(recent) do Msg("  " .. line) end
	Msg("last error: " .. tostring(ns.lastErr or "none"))
end

local function AddTestLine()
	local frame = DEFAULT_CHAT_FRAME or ChatFrame1
	local info = ChatTypeInfo and ChatTypeInfo.LOOT
	if not (frame and info and info.id) then
		Msg("can't add a test line (no LOOT chat type).")
		return
	end
	local setting = ns.db.types.LOOT
	frame:AddMessage("ChatSweeper test line (Item Loot) added at " .. date("%H:%M:%S"), info.r, info.g, info.b, info.id)
	if setting.on and ns.db.enabled and WindowEnabled(frame) then
		Msg(("added a fake Item Loot line to %s; it should disappear in about %.0f s."):format(
			FrameLabel(frame), DelayFor(frame, setting)))
	else
		Msg("added a fake Item Loot line, but Item Loot removal is off (or this window is excluded), so it will stay.")
	end
end

SLASH_CHATSWEEPER1 = "/csweep"
SLASH_CHATSWEEPER2 = "/chatsweeper"
SlashCmdList["CHATSWEEPER"] = function(msg)
	msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
	if not ns.db then return end
	if msg == "debug" then
		PrintDebug()
	elseif msg == "test" then
		AddTestLine()
	elseif msg == "now" then
		Sweep(true)
		Msg("removed all waiting lines now.")
	elseif msg == "on" or msg == "off" then
		ns.db.enabled = (msg == "on")
		if not ns.db.enabled then wipe(queues) end
		Msg(ns.db.enabled and "enabled." or "disabled. Lines already in chat stay.")
		if ns.RefreshOptions then ns.RefreshOptions() end
	elseif msg == "help" or msg == "?" then
		Msg("/csweep  (options)")
		Msg("/csweep on | off  (turn removal on or off)")
		Msg("/csweep test  (add a fake Item Loot line to watch it get removed)")
		Msg("/csweep now  (remove every waiting line immediately)")
		Msg("/csweep debug  (internal state)")
	else
		if ns.OpenOptions then ns.OpenOptions() end
	end
end

---------------------------------------------------------------------------
-- Events / ticker
---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")

frame:SetScript("OnEvent", function(self, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then InitDB() end
	elseif event == "PLAYER_LOGIN" then
		BuildTypeMap()
		HookAllFrames()
		if FCF_OpenTemporaryWindow then
			hooksecurefunc("FCF_OpenTemporaryWindow", function()
				local ok, err = pcall(HookAllFrames)
				if not ok then SetError("hook temp window", err) end
			end)
		end
		if ns.BuildOptions then
			local ok, err = pcall(ns.BuildOptions)
			if not ok then SetError("options", err) end
		end

		local acc = 0
		self:SetScript("OnUpdate", function(_, dt)
			acc = acc + dt
			if acc < SWEEP_INTERVAL then return end
			acc = 0
			if not ns.db.enabled then return end
			local ok, err = pcall(Sweep, false)
			if not ok then SetError("sweep", err) end
		end)
	end
end)
