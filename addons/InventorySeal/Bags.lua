local _, ns = ...

---------------------------------------------------------------------------
-- Bag and bank buttons: favorite star, toggle click, blocker
--
-- Nothing is written into Blizzard's button tables (decorations live in a
-- local weak table) and Blizzard's click handler is only post-hooked
-- (HookScript), so using items from bags stays untainted, including in combat.
--
-- The blocker is an overlay button of ours laid over an item slot. It is shown
--   * over favorites while a merchant/AH is open or Disenchant is pending, and
--   * over every item slot while the "only mark" option is on and exactly the
--     toggle keys are held, so the toggle click doesn't also reach Blizzard's
--     handler (Shift+click would otherwise also open Split Stack).
-- Middle-click and mouse buttons 4/5 don't do anything on Blizzard's item
-- slots, so those are read from OnMouseUp without any overlay.
---------------------------------------------------------------------------
local STAR_SIZE = 16

local deco = setmetatable({}, { __mode = "k" })  -- [itemButton] = { star, blocker }
local hooked = {}  -- [container frame or BankPanel] = true
local numDecorated = 0
local lastModifierCheck

-- Bag (or bank tab) and slot of a Blizzard item button.
local function ButtonBagSlot(btn)
	if btn.GetBankTabID and btn.GetContainerSlotID then
		return btn:GetBankTabID(), btn:GetContainerSlotID()
	end
	if btn.GetBagID then return btn:GetBagID(), btn:GetID() end
end

local function ButtonItem(btn)
	local bag, slot = ButtonBagSlot(btn)
	local info = bag and slot and C_Container.GetContainerItemInfo(bag, slot)
	if info then return info.itemID, info.hyperlink end
end

---------------------------------------------------------------------------
-- Blocker
---------------------------------------------------------------------------
local function Blocker_OnClick(self, button)
	local btn = self:GetParent()
	local itemID, link = ButtonItem(btn)
	if not itemID then return end
	if ns.ClickMatches(button) then
		ns.ToggleFavorite(itemID, link)
		return
	end
	if ns.IsFavorite(itemID) and ns.InBlockContext() then
		ns.Warn(("%s is a favorite and can't be %s. %s to unfavorite it.")
			:format(ns.ItemText(itemID, link), ns.BlockedVerb(), ns.ClickHint()))
	end
	-- Otherwise this is the "only mark" overlay and another button was
	-- clicked with the toggle keys held: swallowed on purpose.
end

local function Blocker_OnEnter(self)
	local btn = self:GetParent()
	local bag, slot = ButtonBagSlot(btn)
	if not bag then return end
	if not btn.GetBankTabID and ContainerFrameItemButton_CalculateItemTooltipAnchors then
		GameTooltip:SetOwner(btn, "ANCHOR_NONE")
		ContainerFrameItemButton_CalculateItemTooltipAnchors(btn, GameTooltip)
	else
		GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
	end
	GameTooltip:SetBagItem(bag, slot)
	GameTooltip:Show()
end

local function CreateBlocker(btn)
	local b = CreateFrame("Button", nil, btn)
	b:SetAllPoints(btn)
	b:SetFrameLevel(btn:GetFrameLevel() + 5)
	b:RegisterForClicks("AnyUp")
	b:RegisterForDrag("LeftButton")
	b:SetScript("OnClick", Blocker_OnClick)
	b:SetScript("OnDragStart", function(self) Blocker_OnClick(self, "Drag") end)
	b:SetScript("OnEnter", Blocker_OnEnter)
	b:SetScript("OnLeave", GameTooltip_Hide)
	-- Same hover glow as the item button underneath.
	pcall(function()
		local ht = btn:GetHighlightTexture()
		local atlas = ht and ht:GetAtlas()
		if atlas then
			b:SetHighlightAtlas(atlas, "ADD")
		elseif ht and ht:GetTexture() then
			b:SetHighlightTexture(ht:GetTexture(), "ADD")
		end
	end)
	b:Hide()
	return b
end

---------------------------------------------------------------------------
-- Decorating one item button
---------------------------------------------------------------------------
-- Left/right clicks: Blizzard's OnClick ran first (only mark is off).
local function ItemButton_PostClick(btn, button)
	if not ns.IsEnabled() then return end
	if not ns.ClickMatches(button) then return end
	if CursorHasItem() then return end
	local itemID, link = ButtonItem(btn)
	if itemID then ns.ToggleFavorite(itemID, link) end
end

-- Middle / mouse 4 / mouse 5: item buttons only register left/right clicks,
-- so these never reach OnClick.
local function ItemButton_MouseUp(btn, button)
	if button == "LeftButton" or button == "RightButton" then return end
	if not ns.IsEnabled() or not ns.ClickMatches(button) then return end
	if not btn:IsMouseOver() then return end
	local itemID, link = ButtonItem(btn)
	if itemID then ns.ToggleFavorite(itemID, link) end
end

local function Ensure(btn)
	local d = deco[btn]
	if d then return d end
	d = {}
	d.star = btn:CreateTexture(nil, "OVERLAY", nil, 6)
	d.star:SetTexture(ns.SEAL_TEXTURE)
	d.star:SetSize(STAR_SIZE, STAR_SIZE)
	d.star:Hide()
	d.blocker = CreateBlocker(btn)
	btn:HookScript("OnClick", ItemButton_PostClick)
	btn:HookScript("OnMouseUp", ItemButton_MouseUp)
	deco[btn] = d
	numDecorated = numDecorated + 1
	return d
end

local function Decorate(btn)
	local d = Ensure(btn)
	local itemID = ns.IsEnabled() and ButtonItem(btn)
	local fav = itemID and ns.IsFavorite(itemID) or false
	if fav then ns.PlaceMarker(d.star, btn) end
	d.star:SetShown(fav)
	local block = (fav and ns.InBlockContext()) or (itemID and ns.SuppressActive())
	d.blocker:SetShown(block and true or false)
end

local function RefreshContainer(frame)
	if not frame.EnumerateValidItems then return end
	for btn in frame:EnumerateValidItems() do
		Decorate(btn)
	end
end

-- Bag frames' EnumerateValidItems yields (index, button); BankPanel's yields button.
local function RefreshBagFrame(frame)
	if not frame.EnumerateValidItems then return end
	for _, btn in frame:EnumerateValidItems() do
		Decorate(btn)
	end
end

local function AllContainerFrames()
	local list = {}
	if ContainerFrameContainer and ContainerFrameContainer.ContainerFrames then
		for _, f in ipairs(ContainerFrameContainer.ContainerFrames) do list[#list + 1] = f end
	end
	if ContainerFrameCombinedBags then list[#list + 1] = ContainerFrameCombinedBags end
	return list
end

local function GetBankPanel()
	return BankPanel or (BankFrame and BankFrame.BankPanel)
end

---------------------------------------------------------------------------
-- Character sheet: seal on equipped favorites (opt-in: markerCharacter)
---------------------------------------------------------------------------
local gearSeals = setmetatable({}, { __mode = "k" })  -- [paper doll slot button] = seal texture
local GEAR_SLOTS = {
	"Head", "Neck", "Shoulder", "Back", "Chest", "Shirt", "Tabard", "Wrist",
	"Hands", "Waist", "Legs", "Feet", "Finger0", "Finger1", "Trinket0", "Trinket1",
	"MainHand", "SecondaryHand", "Ranged",
}
local isGearSlot = {}  -- [button] = true for the character sheet's equipment slots

local function DecorateGearSlot(btn)
	if not isGearSlot[btn] then return end
	local itemID = ns.IsEnabled() and ns.db.markerCharacter and GetInventoryItemID("player", btn:GetID())
	local fav = itemID and ns.IsFavorite(itemID) or false
	local seal = gearSeals[btn]
	if not seal then
		if not fav then return end
		seal = btn:CreateTexture(nil, "OVERLAY", nil, 6)
		seal:SetTexture(ns.SEAL_TEXTURE)
		seal:SetSize(STAR_SIZE, STAR_SIZE)
		gearSeals[btn] = seal
	end
	if fav then ns.PlaceMarker(seal, btn) end
	seal:SetShown(fav)
end

local function RefreshGear()
	for btn in pairs(isGearSlot) do DecorateGearSlot(btn) end
end

local function HookGear()
	for _, name in ipairs(GEAR_SLOTS) do
		local btn = _G["Character" .. name .. "Slot"]
		if btn then isGearSlot[btn] = true end
	end
	if type(PaperDollItemSlotButton_Update) == "function" then
		hooksecurefunc("PaperDollItemSlotButton_Update", function(btn)
			ns.Try("decorate gear", DecorateGearSlot, btn)
		end)
	end
end

function ns.RefreshBags()
	for _, frame in ipairs(AllContainerFrames()) do
		if frame:IsShown() then RefreshBagFrame(frame) end
	end
	local bank = GetBankPanel()
	if bank and bank:IsShown() then RefreshContainer(bank) end
	RefreshGear()
end

---------------------------------------------------------------------------
-- Item under the mouse (for the key binding)
---------------------------------------------------------------------------
local function MouseFoci()
	if GetMouseFoci then return GetMouseFoci() or {} end
	if GetMouseFocus then return { GetMouseFocus() } end
	return {}
end

function ns.ItemUnderMouse()
	for _, f in ipairs(MouseFoci()) do
		if f.IsForbidden and f:IsForbidden() then return end
		local btn = (deco[f] and f) or (f.GetParent and deco[f:GetParent()] and f:GetParent())
		if btn then
			local itemID, link = ButtonItem(btn)
			if itemID then return itemID, link end
		end
		-- Other addons' item buttons (Auctionator's bag list) keep an itemInfo table.
		local info = type(f.itemInfo) == "table" and f.itemInfo
		if info and type(info.itemID) == "number" then return info.itemID, info.itemLink end
	end
	-- Anything else that shows an item tooltip (character pane, loot, links, ...).
	if GameTooltip and GameTooltip:IsShown() and GameTooltip.GetItem then
		local ok, _, link = pcall(GameTooltip.GetItem, GameTooltip)
		if ok and link then
			local itemID = ns.ItemIDFrom(link)
			if itemID then return itemID, link end
		end
	end
end

---------------------------------------------------------------------------
-- Init
---------------------------------------------------------------------------
local function HookFrames()
	for _, frame in ipairs(AllContainerFrames()) do
		if not hooked[frame] and frame.UpdateItems then
			hooked[frame] = true
			hooksecurefunc(frame, "UpdateItems", function(self)
				ns.Try("decorate", RefreshBagFrame, self)
			end)
		end
	end
	local bank = GetBankPanel()
	if bank and not hooked[bank] then
		hooked[bank] = true
		for _, method in ipairs({ "GenerateItemSlotsForSelectedTab", "RefreshAllItemsForSelectedTab" }) do
			if type(bank[method]) == "function" then
				hooksecurefunc(bank, method, function(self)
					ns.Try("decorate bank", RefreshContainer, self)
				end)
			end
		end
	end
end

-- The "only mark" overlay follows the modifier keys.
local function OnModifierChanged()
	if not ns.IsEnabled() or not ns.db.suppressOther then
		if lastModifierCheck then
			lastModifierCheck = nil
			ns.RefreshBags()
		end
		return
	end
	local active = ns.SuppressActive()
	if active == lastModifierCheck then return end
	lastModifierCheck = active
	ns.RefreshBags()
end

function ns.InitBags()
	HookFrames()
	ns.Try("hook gear", HookGear)
	-- Catch-up refresh: covers bag frames opened before the hooks, and any
	-- update path that skips UpdateItems (bank slots included).
	local f = CreateFrame("Frame")
	f:RegisterEvent("BAG_UPDATE_DELAYED")
	f:RegisterEvent("BANKFRAME_OPENED")
	f:RegisterEvent("MODIFIER_STATE_CHANGED")
	f:SetScript("OnEvent", function(_, event)
		if event == "MODIFIER_STATE_CHANGED" then
			ns.Try("modifier", OnModifierChanged)
			return
		end
		ns.Try("hook frames", HookFrames)
		if event == "BANKFRAME_OPENED" then
			-- The bank fills its slots after this event.
			C_Timer.After(0, function() ns.Try("refresh bags", ns.RefreshBags) end)
		else
			ns.Try("refresh bags", ns.RefreshBags)
		end
	end)
	ns.RefreshBags()
end

function ns.DebugBags()
	local frames, shown = 0, 0
	for frame in pairs(hooked) do
		frames = frames + 1
		if frame:IsShown() then shown = shown + 1 end
	end
	local stars, blockers = 0, 0
	for _, d in pairs(deco) do
		if d.star:IsShown() then stars = stars + 1 end
		if d.blocker:IsShown() then blockers = blockers + 1 end
	end
	local gearShown, gearSlots = 0, 0
	for _ in pairs(isGearSlot) do gearSlots = gearSlots + 1 end
	for _, seal in pairs(gearSeals) do
		if seal:IsShown() then gearShown = gearShown + 1 end
	end
	ns.Msg(("  character sheet: seals %s  slots found=%d  seals shown=%d")
		:format(ns.db.markerCharacter and "on" or "off", gearSlots, gearShown))
	local bank = GetBankPanel()
	ns.Msg(("  frames hooked=%d (shown %d)  bankPanel=%s  buttons decorated=%d  stars shown=%d  blockers shown=%d")
		:format(frames, shown, tostring(bank ~= nil), numDecorated, stars, blockers))
end
