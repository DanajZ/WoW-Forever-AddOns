local _, ns = ...

---------------------------------------------------------------------------
-- Protection
--
-- Addons can't veto Blizzard's protected actions, and replacing Blizzard's
-- bag-button click handler would taint item use in combat. So favorites are
-- protected by stopping the player's action before Blizzard's code runs:
--   * Selling / auctioning by right-click: Bags.lua lays a click-catching
--     overlay over favorite bag slots while a merchant or the AH is open.
--   * Dragging onto the merchant or AH: a favorite picked up while either is
--     open goes straight back (ClearCursor).
--   * Deleting / dropping: when the client asks to confirm a delete of a
--     favorite, the cursor is cleared; Blizzard's popup then closes itself.
--   * Disenchant / Prospecting / Milling: while one waits for an item target,
--     the same overlay covers favorites.
--   * Sell All Junk: its confirmation is closed if a favorite is junk.
--   * Safety net: a favorite showing up in the buyback list gets a warning.
-- The bank is untouched, so favorites can be deposited as usual.
---------------------------------------------------------------------------
local state = {
	merchantOpen = false,
	auctionOpen = false,
	blockedCursor = 0,
	blockedDelete = 0,
	blockedJunk = 0,
	buybackWarned = {},
}
ns.protectState = state

-- Spells that destroy the item you target with them. Unknown IDs are harmless.
local DESTROY_SPELLS = {
	{ id = 13262, verb = "disenchanted" },  -- Disenchant
	{ id = 31252, verb = "prospected" },    -- Prospecting
	{ id = 51005, verb = "milled" },        -- Milling
}

-- True while selling or auctioning is possible (merchant or AH window open).
function ns.InSellContext()
	return ns.IsEnabled() and (state.merchantOpen or state.auctionOpen)
end

-- True while bag clicks on a favorite must be caught: selling/auctioning is
-- possible, or a destroy spell (Disenchant, ...) is waiting for an item target.
function ns.InBlockContext()
	return ns.IsEnabled() and (state.merchantOpen or state.auctionOpen or state.destroyVerb ~= nil)
end

-- "disenchanted", "auctioned" or "sold": what a caught click would have done.
function ns.BlockedVerb()
	if state.destroyVerb then return state.destroyVerb end
	if state.auctionOpen then return "auctioned" end
	return "sold"
end

local function CursorItemID()
	local kind, itemID, link = GetCursorInfo()
	if kind == "item" then return itemID, link end
end

local function ContextName()
	if state.auctionOpen then return "auctioned" end
	return "sold"
end

---------------------------------------------------------------------------
-- Cursor guard (drag to merchant / AH)
---------------------------------------------------------------------------
local function CheckCursor()
	if not ns.InSellContext() then return end
	local itemID, link = CursorItemID()
	if itemID and ns.IsFavorite(itemID) then
		ClearCursor()
		state.blockedCursor = state.blockedCursor + 1
		ns.Warn(("%s is a favorite and can't be %s. (Can't move favorites while this window is open.)")
			:format(ns.ItemText(itemID, link), ContextName()))
	end
end

---------------------------------------------------------------------------
-- Delete guard
---------------------------------------------------------------------------
local DELETE_POPUPS = {
	"DELETE_ITEM", "DELETE_GOOD_ITEM", "DELETE_QUEST_ITEM", "DELETE_GOOD_QUEST_ITEM",
	"DELETE_GOOD_ITEM_GAMEPAD", "DELETE_GOOD_QUEST_ITEM_GAMEPAD",
}

local function HideDeletePopups()
	if not StaticPopup_Visible or not StaticPopup_Hide then return end
	for _, which in ipairs(DELETE_POPUPS) do
		if StaticPopup_Visible(which) then StaticPopup_Hide(which) end
	end
end

local function OnDeleteConfirm(itemName, quality, bonding, questWarn, itemGUID)
	if not ns.IsEnabled() then return end
	local itemID
	if itemGUID and C_Item and C_Item.GetItemIDByGUID then
		local ok, id = pcall(C_Item.GetItemIDByGUID, itemGUID)
		if ok then itemID = id end
	end
	itemID = itemID or CursorItemID()
	if not itemID or not ns.IsFavorite(itemID) then return end

	-- Puts the item back where it came from. With a mouse, Blizzard's delete
	-- popup hides itself on its next OnUpdate once the cursor is empty, so
	-- Blizzard's own code closes it. Gamepad popups delete by GUID and don't
	-- watch the cursor, so close those ourselves.
	ClearCursor()
	if InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled() then
		C_Timer.After(0, HideDeletePopups)
	end
	state.blockedDelete = state.blockedDelete + 1
	ns.Warn(("%s is a favorite and can't be deleted. Unfavorite it first (%s).")
		:format(ns.ItemText(itemID) or itemName, ns.ClickHint()))
end

---------------------------------------------------------------------------
-- Sell All Junk guard
---------------------------------------------------------------------------
local function NumBags()
	if Constants and Constants.InventoryConstants and Constants.InventoryConstants.NumBagSlots then
		return Constants.InventoryConstants.NumBagSlots
	end
	return NUM_BAG_SLOTS or 4
end

-- First favorite in the bags that the merchant counts as junk, if any.
local function FavoriteJunk()
	for bag = 0, NumBags() do
		for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.quality == Enum.ItemQuality.Poor and not info.hasNoValue
				and ns.IsFavorite(info.itemID) then
				return info.itemID, info.hyperlink
			end
		end
	end
end

local function OnSellJunkClicked()
	if not ns.InSellContext() then return end
	local itemID, link = FavoriteJunk()
	if not itemID then return end
	if StaticPopup_Hide then StaticPopup_Hide("GENERIC_CONFIRMATION") end
	state.blockedJunk = state.blockedJunk + 1
	ns.Warn(("Sell All Junk stopped: %s is a favorite. Bank it or unfavorite it first.")
		:format(ns.ItemText(itemID, link)))
end

---------------------------------------------------------------------------
-- Buyback safety net
---------------------------------------------------------------------------
local function CheckBuyback()
	if not ns.IsEnabled() or not GetNumBuybackItems then return end
	for i = 1, GetNumBuybackItems() or 0 do
		local link = GetBuybackItemLink(i)
		local itemID = link and ns.ItemIDFrom(link)
		if itemID and ns.IsFavorite(itemID) and not state.buybackWarned[link] then
			state.buybackWarned[link] = true
			ns.Warn(("%s is a favorite and was sold! Buy it back from the merchant's Buyback tab.")
				:format(link))
		end
	end
end

---------------------------------------------------------------------------
-- Destroy-spell guard (Disenchant, ...)
--
-- With a destroy spell waiting for its target, a left-click on a bag item
-- casts it on that item (ContainerFrameItemButton_OnClick ->
-- UseContainerItem). Bags.lua shows the blocker over favorites meanwhile.
---------------------------------------------------------------------------
local function PendingDestroyVerb()
	if not (C_Spell and C_Spell.IsCurrentSpell) then return nil end
	if SpellIsTargeting and not SpellIsTargeting() then return nil end
	for _, s in ipairs(DESTROY_SPELLS) do
		local ok, current = pcall(C_Spell.IsCurrentSpell, s.id)
		if ok and current then return s.verb end
	end
end

local function CheckSpellTargeting()
	local verb = PendingDestroyVerb()
	if verb ~= state.destroyVerb then
		state.destroyVerb = verb
		if ns.RefreshBags then ns.Try("refresh bags", ns.RefreshBags) end
	end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function SetContext(key, value)
	state[key] = value
	if key == "merchantOpen" and not value then wipe(state.buybackWarned) end
	if ns.RefreshBags then ns.Try("refresh bags", ns.RefreshBags) end
	if value then CheckCursor() end
end

local handlers = {
	MERCHANT_SHOW = function() SetContext("merchantOpen", true) end,
	MERCHANT_CLOSED = function() SetContext("merchantOpen", false) end,
	AUCTION_HOUSE_SHOW = function() SetContext("auctionOpen", true) end,
	AUCTION_HOUSE_CLOSED = function() SetContext("auctionOpen", false) end,
	CURSOR_CHANGED = CheckCursor,
	DELETE_ITEM_CONFIRM = OnDeleteConfirm,
	MERCHANT_UPDATE = CheckBuyback,
	CURRENT_SPELL_CAST_CHANGED = CheckSpellTargeting,
}

function ns.InitProtect()
	local f = CreateFrame("Frame")
	for event in pairs(handlers) do
		-- Some events may not exist on every client; registering an unknown one errors.
		local ok = pcall(f.RegisterEvent, f, event)
		if not ok then ns.SetError("event " .. event, "not available") end
	end
	f:SetScript("OnEvent", function(_, event, ...)
		ns.Try(event, handlers[event], ...)
	end)

	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("MerchantFrame.SellAllJunkButtonClicked", function()
			ns.Try("sell junk", OnSellJunkClicked)
		end, ns)
	end
end

function ns.DebugProtect()
	ns.Msg(("  merchantOpen=%s  auctionOpen=%s  inSellContext=%s"):format(
		tostring(state.merchantOpen), tostring(state.auctionOpen), tostring(ns.InSellContext())))
	ns.Msg(("  destroySpellPending=%s  spellIsTargeting=%s"):format(
		tostring(state.destroyVerb), tostring(SpellIsTargeting and SpellIsTargeting())))
	for _, s in ipairs(DESTROY_SPELLS) do
		local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(s.id)
		ns.Msg(("    spell %d = %s  isCurrent=%s"):format(s.id, info and info.name or "?",
			tostring(C_Spell and C_Spell.IsCurrentSpell and C_Spell.IsCurrentSpell(s.id))))
	end
	ns.Msg(("  blocked: cursor=%d  delete=%d  sellJunk=%d"):format(
		state.blockedCursor, state.blockedDelete, state.blockedJunk))
	local itemID = CursorItemID()
	ns.Msg(("  cursor item=%s"):format(tostring(itemID)))
end
