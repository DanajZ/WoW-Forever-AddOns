local ADDON_NAME, ns = ...

-- ForeverUI
-- A collection of small UI tweaks. Each feature is a module in Modules/ that
-- registers itself with ns.RegisterModule; Core handles saved variables,
-- startup, the slash command and error capture for all of them.

local PREFIX = "|cff33ff99ForeverUI:|r "

local capture -- list of lines while /fui debug is collecting output for the log

local function Plain(text)
	return (tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function Msg(text)
	print(PREFIX .. text)
	if capture then capture[#capture + 1] = Plain(text) end
end
ns.Msg = Msg

-- Trace: a ring buffer of timestamped notes from the modules (what ran, what
-- it saw). Not printed; /fui debug saves it into the debug log.
local TRACE_MAX = 300
ns.trace = {}
function ns.Trace(text)
	local t = ns.trace
	t[#t + 1] = ("%.2f %s"):format(GetTime(), Plain(text))
	if #t > TRACE_MAX then table.remove(t, 1) end
end

-- Keeps the last error per area so /fui debug can show it.
ns.errors = {}
function ns.SetError(where, err)
	ns.errors[where] = tostring(err)
	ns.lastErr = where .. ": " .. tostring(err)
end

-- Runs fn in pcall and records any error under `where`.
function ns.Try(where, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then ns.SetError(where, err) end
	return ok, err
end

---------------------------------------------------------------------------
-- Modules
---------------------------------------------------------------------------
-- module = {
--   key = "reagentBag",        -- saved variable sub-table name
--   title = "Reagent bag",
--   defaults = { ... },        -- merged into ForeverUIDB[key]
--   OnLogin = function(db) end,
--   OnSettingChanged = function(db) end,  -- called after the options change
--   Debug = function(db) end,             -- prints state for /fui debug
-- }
ns.modules = {}

function ns.RegisterModule(module)
	ns.modules[#ns.modules + 1] = module
end

function ns.SettingChanged(module)
	if module.OnSettingChanged then
		ns.Try(module.key .. " settings", module.OnSettingChanged, ns.db[module.key])
	end
end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
local function CopyDefaults(src, dst)
	for k, v in pairs(src) do
		if type(v) == "table" then
			if type(dst[k]) ~= "table" then dst[k] = {} end
			CopyDefaults(v, dst[k])
		elseif dst[k] == nil or type(dst[k]) ~= type(v) then
			dst[k] = v
		end
	end
end
ns.CopyDefaults = CopyDefaults

local function InitDB()
	if type(ForeverUIDB) ~= "table" then ForeverUIDB = {} end
	local db = ForeverUIDB
	for _, module in ipairs(ns.modules) do
		if type(db[module.key]) ~= "table" then db[module.key] = {} end
		CopyDefaults(module.defaults or {}, db[module.key])
	end
	ns.db = db
end

-- Puts a module's settings back to defaults.
function ns.ResetModule(module)
	local t = ns.db[module.key]
	wipe(t)
	CopyDefaults(module.defaults or {}, t)
	ns.SettingChanged(module)
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
-- /fui debug output and the trace are kept in ForeverUIDB.debugLogs (the
-- last few runs). Addons can't write files directly; the game writes
-- SavedVariables\ForeverUI.lua on /reload or logout.
local MAX_LOGS = 5

local function SaveDebugLog(lines)
	local db = ForeverUIDB
	if type(db.debugLogs) ~= "table" then db.debugLogs = {} end
	local trace = {}
	for i, line in ipairs(ns.trace) do trace[i] = line end
	local _, build = GetBuildInfo()
	table.insert(db.debugLogs, 1, {
		time = date("%Y-%m-%d %H:%M:%S"),
		uptime = ("%.2f"):format(GetTime() - (ns.loginTime or 0)),
		build = build,
		lines = lines,
		trace = trace,
	})
	while #db.debugLogs > MAX_LOGS do table.remove(db.debugLogs) end
end

local function PrintDebugLines()
	for _, module in ipairs(ns.modules) do
		Msg("|cffffd200" .. module.title .. "|r")
		if module.Debug then
			ns.Try(module.key .. " debug", module.Debug, ns.db[module.key])
		end
	end
	local any = false
	for where, err in pairs(ns.errors) do
		any = true
		Msg("error [" .. where .. "]: " .. err)
	end
	if not any then Msg("no errors recorded.") end
end

local function PrintDebug()
	capture = {}
	ns.Try("debug", PrintDebugLines)
	local lines = capture
	capture = nil
	ns.Try("debug log", SaveDebugLog, lines)
	Msg("saved to the debug log; /reload or log out to write it to SavedVariables\\ForeverUI.lua.")
end

SLASH_FOREVERUI1 = "/fui"
SLASH_FOREVERUI2 = "/foreverui"
SlashCmdList["FOREVERUI"] = function(msg)
	msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
	if not ns.db then return end
	if msg == "debug" then
		PrintDebug()
	elseif msg == "help" or msg == "?" then
		Msg("/fui  (options)")
		for _, module in ipairs(ns.modules) do
			if module.HelpLines then
				for _, line in ipairs(module.HelpLines) do Msg(line) end
			end
		end
		Msg("/fui debug  (internal state and last errors; also saved to SavedVariables\\ForeverUI.lua on /reload)")
	else
		local handled = false
		for _, module in ipairs(ns.modules) do
			if module.Slash then
				handled = module.Slash(ns.db[module.key], msg) or handled
				if handled then break end
			end
		end
		if not handled and ns.OpenOptions then ns.OpenOptions() end
	end
end

---------------------------------------------------------------------------
-- Startup
---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(self, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then
			InitDB()
			self:UnregisterEvent("ADDON_LOADED")
		end
	elseif event == "PLAYER_LOGIN" then
		ns.loginTime = GetTime()
		ns.Trace("PLAYER_LOGIN")
		for _, module in ipairs(ns.modules) do
			if module.OnLogin then
				ns.Try(module.key .. " login", module.OnLogin, ns.db[module.key])
			end
		end
		if ns.BuildOptions then ns.Try("options", ns.BuildOptions) end
	end
end)
