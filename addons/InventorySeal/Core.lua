local ADDON_NAME, ns = ...

---------------------------------------------------------------------------
-- Constants
---------------------------------------------------------------------------
-- The favorite marker: a small wax seal (Media\Seal.tga, drawn by tools/curseforge/build_logos.py).
local SEAL_TEXTURE = "Interface\\AddOns\\InventorySeal\\Media\\Seal"
ns.SEAL_TEXTURE = SEAL_TEXTURE
local SEAL_MARKUP = "|T" .. SEAL_TEXTURE .. ":14:14|t"

---------------------------------------------------------------------------
-- Messages / errors
---------------------------------------------------------------------------
local PREFIX = "|cffffd200Inventory Seal|r: "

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
	enabled = false,  -- master switch; off until the player turns it on (/seal on)
	clickButton = "LeftButton",  -- mouse button that toggles a favorite; see ns.BUTTONS ("OFF" = binding/slash only)
	clickModifier = "ALT",  -- key(s) held with that button; see ns.MODIFIERS
	suppressOther = false,  -- block the click's normal Blizzard action on bag/bank items while marking
	markerCharacter = false,  -- also show the wax seal on equipped favorites in the character sheet
	markerCorner = "TOPRIGHT",  -- corner of the item slot the wax seal sits in; see ns.MARKER_CORNERS
	favorites = {},   -- [itemID] = true (account-wide)
}

---------------------------------------------------------------------------
-- Wax seal position: which corner of the item slot it sits in
---------------------------------------------------------------------------
-- x/y nudge the seal 1px inward from the slot's edge.
ns.MARKER_CORNERS = {
	{ key = "TOPLEFT",     text = "Top left",     short = "tl", x = 1,  y = -1 },
	{ key = "TOPRIGHT",    text = "Top right",    short = "tr", x = -1, y = -1 },
	{ key = "BOTTOMLEFT",  text = "Bottom left",  short = "bl", x = 1,  y = 1 },
	{ key = "BOTTOMRIGHT", text = "Bottom right", short = "br", x = -1, y = 1 },
}
local cornerByKey = {}
for _, c in ipairs(ns.MARKER_CORNERS) do cornerByKey[c.key] = c end

---------------------------------------------------------------------------
-- Toggle click: mouse button + modifier keys
---------------------------------------------------------------------------
ns.BUTTONS = {
	{ key = "LeftButton",   text = "Left-click",   short = "click", blizzard = true },
	{ key = "RightButton",  text = "Right-click",  short = "right-click", blizzard = true },
	{ key = "MiddleButton", text = "Middle-click", short = "middle-click" },
	{ key = "Button4",      text = "Mouse button 4", short = "mouse button 4" },
	{ key = "Button5",      text = "Mouse button 5", short = "mouse button 5" },
	{ key = "OFF",          text = "Off (key binding or slash command only)", off = true },
}
local buttonByKey = {}
for _, b in ipairs(ns.BUTTONS) do buttonByKey[b.key] = b end

ns.MODIFIERS = {
	{ key = "NONE",           text = "None",             none = true },
	{ key = "ALT",            text = "Alt",              alt = true },
	{ key = "CTRL",           text = "Ctrl",             ctrl = true },
	{ key = "SHIFT",          text = "Shift",            shift = true },
	{ key = "ALT-CTRL",       text = "Ctrl+Alt",         alt = true, ctrl = true },
	{ key = "ALT-SHIFT",      text = "Alt+Shift",        alt = true, shift = true },
	{ key = "CTRL-SHIFT",     text = "Ctrl+Shift",       ctrl = true, shift = true },
	{ key = "ALT-CTRL-SHIFT", text = "Ctrl+Alt+Shift",   alt = true, ctrl = true, shift = true },
}
local modifierByKey = {}
for _, m in ipairs(ns.MODIFIERS) do modifierByKey[m.key] = m end

local function CurrentModifier()
	return modifierByKey[ns.db and ns.db.clickModifier] or modifierByKey.ALT
end
ns.CurrentModifier = CurrentModifier

local function CurrentButton()
	return buttonByKey[ns.db and ns.db.clickButton] or buttonByKey.LeftButton
end
ns.CurrentButton = CurrentButton

-- A plain left/right click with no modifier would take over normal item clicks.
function ns.IsValidCombo(buttonKey, modifierKey)
	local b, m = buttonByKey[buttonKey], modifierByKey[modifierKey]
	if not b or not m then return false end
	return not (b.blizzard and m.none)
end

-- Accepts "alt", "ctrl+alt", "shift-ctrl", "control alt", "none", ... in any order.
-- Returns nil when no modifier word is in the text (and it isn't "none").
function ns.ParseModifier(text)
	text = (text or ""):lower()
	local alt = text:find("alt") ~= nil
	local ctrl = text:find("ctrl") ~= nil or text:find("control") ~= nil
	local shift = text:find("shift") ~= nil
	if not (alt or ctrl or shift) then
		if text:find("none") then return "NONE" end
		return nil
	end
	for _, m in ipairs(ns.MODIFIERS) do
		if not m.none and (m.alt or false) == alt and (m.ctrl or false) == ctrl and (m.shift or false) == shift then
			return m.key
		end
	end
end

-- "left", "right", "middle", "button4", "4", "mouse5", "off" -> button key.
function ns.ParseButton(text)
	text = (text or ""):lower()
	if text:find("off") then return "OFF" end
	if text:find("left") then return "LeftButton" end
	if text:find("right") then return "RightButton" end
	if text:find("middle") or text:find("button3") or text:find("mouse3") then return "MiddleButton" end
	if text:find("4") then return "Button4" end
	if text:find("5") then return "Button5" end
end

-- True when exactly the chosen modifier keys are held right now.
function ns.ModifiersMatch()
	local m = CurrentModifier()
	return (IsAltKeyDown() and true or false) == (m.alt or false)
		and (IsControlKeyDown() and true or false) == (m.ctrl or false)
		and (IsShiftKeyDown() and true or false) == (m.shift or false)
end

-- True when `button` with the keys held right now is the toggle click.
-- The held keys must match exactly, so Ctrl+Alt+click doesn't also count as Alt+click.
function ns.ClickMatches(button)
	local b = CurrentButton()
	if b.off or button ~= b.key then return false end
	return ns.ModifiersMatch()
end

-- True while a click on a bag/bank item should only toggle the favorite: the
-- option is on, the toggle uses a button Blizzard handles, and the keys are held.
function ns.SuppressActive()
	if not ns.IsEnabled() or not ns.db.suppressOther then return false end
	local b = CurrentButton()
	return b.blizzard and ns.ModifiersMatch() or false
end

local BINDING = "INVENTORYSEAL_TOGGLE"
ns.BINDING = BINDING

-- The key bound to "toggle favorite under mouse", if any.
function ns.BindingKey()
	local key = GetBindingKey and GetBindingKey(BINDING)
	if key and GetBindingText then return GetBindingText(key) end
	return key
end

-- "Ctrl+Alt+click", "Middle-click", "press F over it" or "/seal remove", for messages.
function ns.ClickText()
	local b, m = CurrentButton(), CurrentModifier()
	if b.off then return nil end
	if m.none then return b.text end
	return m.text .. "+" .. b.short
end

function ns.ClickHint()
	local text = ns.ClickText()
	if text then return text end
	local key = ns.BindingKey()
	if key then return "Press " .. key .. " over it" end
	return "/seal remove <item>"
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
	if type(InventorySealDB) ~= "table" then InventorySealDB = {} end
	-- Before clickButton existed, clickModifier "NONE" meant "no click, slash only".
	if InventorySealDB.clickButton == nil and InventorySealDB.clickModifier == "NONE" then
		InventorySealDB.clickButton = "OFF"
		InventorySealDB.clickModifier = defaults.clickModifier
	end
	CopyDefaults(defaults, InventorySealDB)
	-- Drop anything that isn't [number] = true (hand edits, older shapes).
	for k, v in pairs(InventorySealDB.favorites) do
		if type(k) ~= "number" or v ~= true then InventorySealDB.favorites[k] = nil end
	end
	if not modifierByKey[InventorySealDB.clickModifier] then InventorySealDB.clickModifier = defaults.clickModifier end
	if not cornerByKey[InventorySealDB.markerCorner] then InventorySealDB.markerCorner = defaults.markerCorner end
	if not buttonByKey[InventorySealDB.clickButton] then InventorySealDB.clickButton = defaults.clickButton end
	if not ns.IsValidCombo(InventorySealDB.clickButton, InventorySealDB.clickModifier) then
		InventorySealDB.clickModifier = defaults.clickModifier
	end
	ns.db = InventorySealDB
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

local function MarkerCorner()
	return cornerByKey[ns.db and ns.db.markerCorner] or cornerByKey.TOPRIGHT
end
ns.MarkerCorner = MarkerCorner

-- Anchors a seal texture to its item button; re-anchors only when the corner changed.
function ns.PlaceMarker(tex, button)
	local c = MarkerCorner()
	if tex.isCorner == c.key then return end
	tex:ClearAllPoints()
	tex:SetPoint(c.key, button, c.key, c.x, c.y)
	tex.isCorner = c.key
end

local function Changed()
	if ns.RefreshBags then ns.Try("refresh bags", ns.RefreshBags) end
	if ns.RefreshAuctionator then ns.Try("refresh auctionator", ns.RefreshAuctionator) end
	if ns.RefreshOptions then ns.Try("refresh options", ns.RefreshOptions) end
end
ns.Changed = Changed

function ns.SetFavorite(itemID, isFavorite, link)
	if not itemID or not ns.db then return end
	ns.db.favorites[itemID] = isFavorite and true or nil
	if isFavorite then
		ns.Msg(SEAL_MARKUP .. " added " .. ItemText(itemID, link) .. " to favorites.")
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
	tooltip:AddLine(SEAL_MARKUP .. " Favorite (can't be sold, auctioned, disenchanted or deleted)",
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
		ns.Msg("no favorites yet: " .. ns.DescribeToggle() .. " Or /seal add <shift-click an item>.")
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
	ns.Msg(("  enabled=%s  favorites=%d  tooltipHooked=%s"):format(
		tostring(db.enabled), NumFavorites(), tostring(ns.tooltipHooked)))
	ns.Msg(("  clickButton=%s  clickModifier=%s  suppressOther=%s  suppressActive=%s  binding=%s"):format(
		tostring(db.clickButton), tostring(db.clickModifier), tostring(db.suppressOther) .. "  corner=" .. tostring(db.markerCorner),
		tostring(ns.SuppressActive()), tostring(ns.BindingKey())))
	if ns.DebugProtect then ns.DebugProtect() end
	if ns.DebugBags then ns.DebugBags() end
	if ns.DebugAuctionator then ns.DebugAuctionator() end
	local any = false
	for where, err in pairs(ns.errors) do
		any = true
		ns.Msg(("  |cffff4040error|r [%s] %s"):format(where, err))
	end
	if not any then ns.Msg("  no errors") end
end

local function DescribeToggle()
	local text = ns.ClickText()
	local key = ns.BindingKey()
	if text and key then
		return ("%s an item in your bags or bank (or press %s over it) to mark or unmark it."):format(text, key)
	elseif text then
		return ("%s an item in your bags or bank to mark or unmark it."):format(text)
	elseif key then
		return ("press %s over an item to mark or unmark it."):format(key)
	end
	return "click marking is off: use /seal add and /seal remove, or set a key binding."
end
ns.DescribeToggle = DescribeToggle

local function Help()
	ns.Msg("/seal  (options)")
	ns.Msg("/seal on | off  (turn protection on or off)")
	ns.Msg("/seal add <item link or id>  (mark a favorite; shift-click the item into chat)")
	ns.Msg("/seal remove <item link or id>  (unmark it)")
	ns.Msg("/seal list  (show all favorites)")
	ns.Msg("/seal key <keys + button>  (toggle click, e.g. alt+shift+left, middle, ctrl+button4, off)")
	ns.Msg("/seal only on | off  (the toggle click only marks; it doesn't also split, link, ... the item)")
	ns.Msg("/seal gear on | off  (also show the wax seal on equipped favorites in the character sheet)")
	ns.Msg("/seal corner tl | tr | bl | br  (which corner of the item slot the wax seal sits in)")
	ns.Msg("/seal debug  (internal state)")
	ns.Msg("Any keyboard key: Options > Keybindings > AddOns > Inventory Seal.")
	ns.Msg(DescribeToggle())
end

-- Sets the toggle click; nil keeps that part. Refuses plain left/right click.
local function SetClick(buttonKey, modifierKey)
	buttonKey = buttonKey or ns.db.clickButton
	modifierKey = modifierKey or ns.db.clickModifier
	if not ns.IsValidCombo(buttonKey, modifierKey) then
		ns.Msg("a plain left- or right-click would replace normal item clicks. Pick a modifier key, or another mouse button.")
		Changed()
		return false
	end
	ns.db.clickButton = buttonKey
	ns.db.clickModifier = modifierKey
	ns.Msg(DescribeToggle())
	Changed()
	return true
end
ns.SetClick = SetClick

function ns.SetSuppress(on)
	ns.db.suppressOther = on and true or false
	ns.Msg(ns.db.suppressOther
		and "the toggle click now only marks favorites on bag and bank items (no split stack, link, ...)."
		or "the toggle click also does its normal action again.")
	Changed()
end

function ns.SetMarkerCorner(key)
	local c = cornerByKey[key]
	if not c then return end
	ns.db.markerCorner = c.key
	ns.Msg(("the wax seal now sits in the %s corner of the item slot."):format(c.text:lower()))
	Changed()
end

function ns.SetMarkCharacter(on)
	ns.db.markerCharacter = on and true or false
	ns.Msg(ns.db.markerCharacter
		and "equipped favorites now show the wax seal in the character sheet."
		or "the character sheet no longer shows wax seals.")
	Changed()
end

SLASH_INVENTORYSEAL1 = "/seal"
SlashCmdList["INVENTORYSEAL"] = function(msg)
	if not ns.db then return end
	msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
	local cmd, rest = msg:match("^(%S*)%s*(.-)$")
	cmd = (cmd or ""):lower()

	if cmd == "on" or cmd == "off" then
		ns.db.enabled = (cmd == "on")
		ns.Msg(ns.db.enabled
			and ("protection on. " .. DescribeToggle())
			or "protection off. Your favorites are kept, but nothing is blocked.")
		Changed()
	elseif cmd == "add" or cmd == "remove" or cmd == "del" then
		local id = ns.ItemIDFrom(rest)
		if not id then
			ns.Msg("usage: /seal " .. cmd .. " <item link or item ID>")
			return
		end
		local link = rest:match("|H.-|h.-|h")
		ns.SetFavorite(id, cmd == "add", link)
		if cmd == "add" and not ns.db.enabled then
			ns.Msg("note: protection is off. Type /seal on to enable it.")
		end
	elseif cmd == "key" or cmd == "button" then
		local buttonKey, modifierKey = ns.ParseButton(rest), ns.ParseModifier(rest)
		if rest == "" or not (buttonKey or modifierKey) then
			ns.Msg(DescribeToggle())
			ns.Msg("usage: /seal key <keys + button>, e.g. alt, ctrl+shift+left, middle, alt+button4, none+middle, off")
			return
		end
		-- A button without modifier words ("middle") means no modifier keys.
		if buttonKey and not modifierKey and buttonKey ~= "OFF" then modifierKey = "NONE" end
		SetClick(buttonKey, modifierKey)
	elseif cmd == "only" then
		rest = rest:lower()
		if rest == "on" or rest == "off" then
			ns.SetSuppress(rest == "on")
		else
			ns.Msg(("only-mark is %s. usage: /seal only on | off"):format(ns.db.suppressOther and "on" or "off"))
		end
	elseif cmd == "gear" then
		rest = rest:lower()
		if rest == "on" or rest == "off" then
			ns.SetMarkCharacter(rest == "on")
		else
			ns.Msg(("character sheet seals are %s. usage: /seal gear on | off"):format(ns.db.markerCharacter and "on" or "off"))
		end
	elseif cmd == "corner" then
		rest = rest:lower():gsub("[%s%-_]", "")
		local found
		for _, c in ipairs(ns.MARKER_CORNERS) do
			if rest == c.short or rest == c.key:lower() then found = c.key end
		end
		if found then
			ns.SetMarkerCorner(found)
		else
			ns.Msg(("the wax seal sits in the %s corner. usage: /seal corner tl | tr | bl | br"):format(MarkerCorner().text:lower()))
		end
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
-- Key binding (Bindings.xml): toggle the item under the mouse
---------------------------------------------------------------------------
BINDING_HEADER_INVENTORYSEAL = "Inventory Seal"
BINDING_NAME_INVENTORYSEAL_TOGGLE = "Mark / unmark the item under the mouse as a favorite"

-- The only global table: Bindings.xml calls InventorySeal.ToggleUnderMouse().
InventorySeal = {}
function InventorySeal.ToggleUnderMouse()
	if not ns.db then return end
	ns.Try("binding", function()
		if not ns.IsEnabled() then
			ns.Msg("protection is off. Type /seal on first.")
			return
		end
		local itemID, link
		if ns.ItemUnderMouse then itemID, link = ns.ItemUnderMouse() end
		if itemID then
			ns.ToggleFavorite(itemID, link)
		else
			ns.Msg("point at an item (in your bags, bank or a tooltip) and press the key again.")
		end
	end)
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
		if ns.InitAuctionator then ns.Try("init auctionator", ns.InitAuctionator) end
		if ns.BuildOptions then ns.Try("options", ns.BuildOptions) end
	end
end)
