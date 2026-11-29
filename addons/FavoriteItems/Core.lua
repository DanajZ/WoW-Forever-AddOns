local ADDON_NAME, ns = ...

---------------------------------------------------------------------------
-- Constants
---------------------------------------------------------------------------
local STAR_ATLAS = "auctionhouse-icon-favorite"
ns.STAR_ATLAS = STAR_ATLAS

---------------------------------------------------------------------------
-- Messages / errors
---------------------------------------------------------------------------
local PREFIX = "|cffffd200FavoriteItems|r: "

function ns.Msg(text)
	DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. text)
end

-- Red error-frame line plus chat line, used when an action on a favorite was stopped.
local lastWarnText, lastWarnTime = nil, 0
function ns.Warn(text)
	local now = GetTime()
	-- One click can trigger several guards at once; don't print the same line twice.
	if text == lastWarnText and now - lastWarnTime < 0.5 then return end
	lastWarnText, lastWarnTime = text, now
	if UIErrorsFrame then
		UIErrorsFrame:AddMessage(text, RED_FONT_COLOR:GetRGBA())
	end
	ns.Msg(text)
end

ns.errors = {}
function ns.SetError(where, err)
	ns.errors[where] = tostring(err)
	ns.lastErr = where .. ": " .. tostring(err)
end

-- pcall wrapper that records the error under `where`.
function ns.Try(where, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then ns.SetError(where, err) end
	return ok, err
end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
local defaults = {
	enabled = false,  -- master switch; off until the player turns it on (/fav on)
	clickModifier = "ALT",  -- key(s) held while left-clicking a bag item to toggle it; see ns.MODIFIERS
	favorites = {},   -- [itemID] = true (account-wide)
}

---------------------------------------------------------------------------
-- Toggle click modifier
---------------------------------------------------------------------------
-- Left-click only: modified right-clicks also use/sell the item in Blizzard's handler.
ns.MODIFIERS = {
	{ key = "ALT",            text = "Alt",              alt = true },
	{ key = "CTRL",           text = "Ctrl",             ctrl = true },
	{ key = "SHIFT",          text = "Shift",            shift = true },
	{ key = "ALT-CTRL",       text = "Ctrl+Alt",         alt = true, ctrl = true },
	{ key = "ALT-SHIFT",      text = "Alt+Shift",        alt = true, shift = true },
	{ key = "CTRL-SHIFT",     text = "Ctrl+Shift",       ctrl = true, shift = true },
	{ key = "ALT-CTRL-SHIFT", text = "Ctrl+Alt+Shift",   alt = true, ctrl = true, shift = true },
	{ key = "NONE",           text = "None (slash command only)", none = true },
}
local modifierByKey = {}
for _, m in ipairs(ns.MODIFIERS) do modifierByKey[m.key] = m end

local function CurrentModifier()
	return modifierByKey[ns.db and ns.db.clickModifier] or modifierByKey.ALT
end
ns.CurrentModifier = CurrentModifier

-- Accepts "alt", "ctrl+alt", "shift-ctrl", "control alt", "none", ... in any order.
function ns.ParseModifier(text)
	text = (text or ""):lower()
	if text == "none" or text == "off" then return "NONE" end
	local alt = text:find("alt") ~= nil
	local ctrl = text:find("ctrl") ~= nil or text:find("control") ~= nil
	local shift = text:find("shift") ~= nil
	for _, m in ipairs(ns.MODIFIERS) do
		if not m.none and (m.alt or false) == alt and (m.ctrl or false) == ctrl and (m.shift or false) == shift then
			return m.key
		end
	end
end

-- True when `button` with the keys held right now is the toggle click.
-- The held keys must match exactly, so Ctrl+Alt+click doesn't also count as Alt+click.
function ns.ClickMatches(button)
	local m = CurrentModifier()
	if m.none or button ~= "LeftButton" then return false end
	return (IsAltKeyDown() and true or false) == (m.alt or false)
		and (IsControlKeyDown() and true or false) == (m.ctrl or false)
		and (IsShiftKeyDown() and true or false) == (m.shift or false)
end

-- "Ctrl+Alt+click" or "/fav remove", for messages.
function ns.ClickHint()
	local m = CurrentModifier()
	if m.none then return "/fav remove <item>" end
	return m.text .. "+click"
end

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
	if type(FavoriteItemsDB) ~= "table" then FavoriteItemsDB = {} end
	CopyDefaults(defaults, FavoriteItemsDB)
	-- Drop anything that isn't [number] = true (hand edits, older shapes).
	for k, v in pairs(FavoriteItemsDB.favorites) do
		if type(k) ~= "number" or v ~= true then FavoriteItemsDB.favorites[k] = nil end
	end
	if not modifierByKey[FavoriteItemsDB.clickModifier] then FavoriteItemsDB.clickModifier = defaults.clickModifier end
	ns.db = FavoriteItemsDB
end

---------------------------------------------------------------------------
-- Favorites API
---------------------------------------------------------------------------
function ns.IsEnabled()
	return ns.db and ns.db.enabled
end

-- True when protection is on and itemID is a favorite.
function ns.IsFavorite(itemID)
	if not ns.db or not ns.db.enabled or not itemID then return false end
	if canaccessvalue and not canaccessvalue(itemID) then return false end
	return ns.db.favorites[itemID] == true
end

-- Accepts an itemID, an item link or "item:123" string.
function ns.ItemIDFrom(value)
	if type(value) == "number" then return value end
	if type(value) ~= "string" then return nil end
	local id = tonumber(value) or tonumber(value:match("item:(%d+)"))
	if id then return id end
	if C_Item and C_Item.GetItemInfoInstant then
		local ok, itemID = pcall(C_Item.GetItemInfoInstant, value)
		if ok then return itemID end
	end
end

local function ItemText(itemID, link)
	if link then return link end
	if C_Item and C_Item.GetItemInfo then
		local _, l = C_Item.GetItemInfo(itemID)
		if l then return l end
	end
	return "item " .. itemID
end
ns.ItemText = ItemText

local function Changed()
	if ns.RefreshBags then ns.Try("refresh bags", ns.RefreshBags) end
	if ns.RefreshOptions then ns.Try("refresh options", ns.RefreshOptions) end
end
ns.Changed = Changed

function ns.SetFavorite(itemID, isFavorite, link)
	if not itemID or not ns.db then return end
	ns.db.favorites[itemID] = isFavorite and true or nil
	if isFavorite then
		ns.Msg(CreateAtlasMarkup(STAR_ATLAS, 14, 14) .. " added " .. ItemText(itemID, link) .. " to favorites.")
	else
		ns.Msg("removed " .. ItemText(itemID, link) .. " from favorites.")
	end
	Changed()
end

function ns.ToggleFavorite(itemID, link)
	if not itemID or not ns.db then return end
	ns.SetFavorite(itemID, not ns.db.favorites[itemID], link)
end

local function NumFavorites()
	local n = 0
	for _ in pairs(ns.db.favorites) do n = n + 1 end
	return n
end
ns.NumFavorites = NumFavorites

---------------------------------------------------------------------------
-- Tooltip line
---------------------------------------------------------------------------
local function AddTooltipLine(tooltip, data)
	if not data or not ns.IsEnabled() then return end
	local id = data.id
	if canaccessvalue and not canaccessvalue(id) then return end
	if type(id) ~= "number" or not ns.IsFavorite(id) then return end
	tooltip:AddLine(CreateAtlasMarkup(STAR_ATLAS, 14, 14) .. " Favorite (can't be sold, auctioned, disenchanted or deleted)",
		NORMAL_FONT_COLOR:GetRGB())
end

local function HookTooltips()
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
			ns.Try("tooltip", AddTooltipLine, tooltip, data)
		end)
		ns.tooltipHooked = true
	end
end

---------------------------------------------------------------------------
-- Slash command
---------------------------------------------------------------------------
local function PrintList()
	local ids = {}
	for id in pairs(ns.db.favorites) do ids[#ids + 1] = id end
	table.sort(ids)
	if #ids == 0 then
		ns.Msg(("no favorites yet. %s an item in your bags, or /fav add <shift-click an item>.")
			:format(ns.CurrentModifier().none and "Use" or ns.ClickHint()))
		return
	end
	ns.Msg(("%d favorite(s):"):format(#ids))
	for _, id in ipairs(ids) do
		ns.Msg(("  %d  %s"):format(id, ItemText(id)))
	end
end

local function PrintDebug()
	local db = ns.db
	ns.Msg("debug:")
	ns.Msg(("  enabled=%s  favorites=%d  clickModifier=%s  tooltipHooked=%s"):format(
		tostring(db.enabled), NumFavorites(), tostring(db.clickModifier), tostring(ns.tooltipHooked)))
	if ns.DebugProtect then ns.DebugProtect() end
	if ns.DebugBags then ns.DebugBags() end
	local any = false
	for where, err in pairs(ns.errors) do
		any = true
		ns.Msg(("  |cffff4040error|r [%s] %s"):format(where, err))
	end
	if not any then ns.Msg("  no errors") end
end

local function Help()
	ns.Msg("/fav  (options)")
	ns.Msg("/fav on | off  (turn protection on or off)")
	ns.Msg("/fav add <item link or id>  (mark a favorite; shift-click the item into chat)")
	ns.Msg("/fav remove <item link or id>  (unmark it)")
	ns.Msg("/fav list  (show all favorites)")
	ns.Msg("/fav key <alt | ctrl | shift | ctrl+alt | alt+shift | ctrl+shift | ctrl+alt+shift | none>  (toggle click)")
	ns.Msg("/fav debug  (internal state)")
	if ns.CurrentModifier().none then
		ns.Msg("Bag click marking is off (key = none); use /fav add and /fav remove.")
	else
		ns.Msg(("In your bags: %s an item to mark or unmark it."):format(ns.ClickHint()))
	end
end

local function SetModifier(key)
	ns.db.clickModifier = key
	if ns.CurrentModifier().none then
		ns.Msg("bag click marking off. Use /fav add and /fav remove.")
	else
		ns.Msg(("toggle click is now %s on an item in your bags."):format(ns.ClickHint()))
	end
	Changed()
end
ns.SetModifier = SetModifier

SLASH_FAVORITEITEMS1 = "/fav"
SLASH_FAVORITEITEMS2 = "/favoriteitems"
SlashCmdList["FAVORITEITEMS"] = function(msg)
	if not ns.db then return end
	msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
	local cmd, rest = msg:match("^(%S*)%s*(.-)$")
	cmd = (cmd or ""):lower()

	if cmd == "on" or cmd == "off" then
		ns.db.enabled = (cmd == "on")
		ns.Msg(ns.db.enabled
			and ("protection on. %s items in your bags to mark them as favorites."):format(
				ns.CurrentModifier().none and "Use /fav add on" or ns.ClickHint())
			or "protection off. Your favorites are kept, but nothing is blocked.")
		Changed()
	elseif cmd == "add" or cmd == "remove" or cmd == "del" then
		local id = ns.ItemIDFrom(rest)
		if not id then
			ns.Msg("usage: /fav " .. cmd .. " <item link or item ID>")
			return
		end
		local link = rest:match("|H.-|h.-|h")
		ns.SetFavorite(id, cmd == "add", link)
		if cmd == "add" and not ns.db.enabled then
			ns.Msg("note: protection is off. Type /fav on to enable it.")
		end
	elseif cmd == "key" then
		local key = ns.ParseModifier(rest)
		if rest == "" or not key then
			ns.Msg(("toggle click is %s."):format(ns.CurrentModifier().none and "off" or ns.ClickHint()))
			ns.Msg("usage: /fav key <alt | ctrl | shift | ctrl+alt | alt+shift | ctrl+shift | ctrl+alt+shift | none>")
			return
		end
		SetModifier(key)
	elseif cmd == "list" then
		PrintList()
	elseif cmd == "debug" then
		PrintDebug()
	elseif cmd == "help" or cmd == "?" then
		Help()
	else
		if ns.OpenOptions then ns.OpenOptions() else Help() end
	end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(self, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then InitDB() end
	elseif event == "PLAYER_LOGIN" then
		ns.Try("tooltip hook", HookTooltips)
		if ns.InitProtect then ns.Try("init protect", ns.InitProtect) end
		if ns.InitBags then ns.Try("init bags", ns.InitBags) end
		if ns.BuildOptions then ns.Try("options", ns.BuildOptions) end
	end
end)
