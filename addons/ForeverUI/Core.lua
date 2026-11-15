local ADDON_NAME, ns = ...

-- ForeverUI
-- A collection of small UI tweaks. Each feature is a module in Modules/ that
-- registers itself with ns.RegisterModule; Core handles saved variables,
-- startup, the slash command and error capture for all of them.

local PREFIX = "|cff33ff99ForeverUI:|r "

local function Msg(text) print(PREFIX .. text) end
ns.Msg = Msg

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
local function PrintDebug()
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
		Msg("/fui debug  (internal state and last errors)")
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
		for _, module in ipairs(ns.modules) do
			if module.OnLogin then
				ns.Try(module.key .. " login", module.OnLogin, ns.db[module.key])
			end
		end
		if ns.BuildOptions then ns.Try("options", ns.BuildOptions) end
	end
end)
