local _, ns = ...

---------------------------------------------------------------------------
-- Bag buttons: favorite star, modifier+click toggle, sell/auction blocker
--
-- Nothing is written into Blizzard's button tables (decorations live in a
-- local weak table) and Blizzard's click handler is only post-hooked
-- (HookScript), so using items from bags stays untainted, including in combat.
---------------------------------------------------------------------------
local STAR_SIZE = 14

local deco = setmetatable({}, { __mode = "k" })  -- [itemButton] = { star, blocker }
local hookedFrames = {}
local numDecorated = 0

local function ButtonItem(btn)
	local bag, slot = btn:GetBagID(), btn:GetID()
	local info = bag and slot and C_Container.GetContainerItemInfo(bag, slot)
	if info then return info.itemID, info.hyperlink end
end

---------------------------------------------------------------------------
-- Blocker: catches clicks on a favorite while a merchant or the AH is open
---------------------------------------------------------------------------
local function Blocker_OnClick(self, button)
	local btn = self:GetParent()
	local itemID, link = ButtonItem(btn)
	if not itemID then return end
	if ns.ClickMatches(button) then
		ns.ToggleFavorite(itemID, link)
		return
	end
	ns.Warn(("%s is a favorite and can't be %s. %s to unfavorite it.")
		:format(ns.ItemText(itemID, link), ns.BlockedVerb(), ns.ClickHint()))
end

local function Blocker_OnEnter(self)
	local btn = self:GetParent()
	GameTooltip:SetOwner(btn, "ANCHOR_NONE")
	if ContainerFrameItemButton_CalculateItemTooltipAnchors then
		ContainerFrameItemButton_CalculateItemTooltipAnchors(btn, GameTooltip)
	else
		GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
	end
	GameTooltip:SetBagItem(btn:GetBagID(), btn:GetID())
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
	-- Same hover glow as the bag button underneath.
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
-- Decorating one bag button
---------------------------------------------------------------------------
local function ItemButton_PostClick(btn, button)
	if not ns.IsEnabled() then return end
	if not ns.ClickMatches(button) then return end
	if CursorHasItem() then return end
	local itemID, link = ButtonItem(btn)
	if itemID then ns.ToggleFavorite(itemID, link) end
end

local function Ensure(btn)
	local d = deco[btn]
	if d then return d end
	d = {}
	d.star = btn:CreateTexture(nil, "OVERLAY", nil, 6)
	d.star:SetAtlas(ns.STAR_ATLAS)
	d.star:SetSize(STAR_SIZE, STAR_SIZE)
	d.star:SetPoint("TOPRIGHT", btn, "TOPRIGHT", -1, -1)
	d.star:Hide()
	d.blocker = CreateBlocker(btn)
	btn:HookScript("OnClick", ItemButton_PostClick)
	deco[btn] = d
	numDecorated = numDecorated + 1
	return d
end

local function Decorate(btn)
	local d = Ensure(btn)
	local itemID = ns.IsEnabled() and ButtonItem(btn)
	local fav = itemID and ns.IsFavorite(itemID) or false
	d.star:SetShown(fav)
	d.blocker:SetShown(fav and ns.InBlockContext() or false)
end

local function RefreshContainer(frame)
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

function ns.RefreshBags()
	for _, frame in ipairs(AllContainerFrames()) do
		if frame:IsShown() then RefreshContainer(frame) end
	end
end

---------------------------------------------------------------------------
-- Init
---------------------------------------------------------------------------
local function HookFrames()
	for _, frame in ipairs(AllContainerFrames()) do
		if not hookedFrames[frame] and frame.UpdateItems then
			hookedFrames[frame] = true
			hooksecurefunc(frame, "UpdateItems", function(self)
				ns.Try("decorate", RefreshContainer, self)
			end)
		end
	end
end

function ns.InitBags()
	HookFrames()
	-- Catch-up refresh: covers bag frames opened before the hooks, and any
	-- update path that skips UpdateItems.
	local f = CreateFrame("Frame")
	f:RegisterEvent("BAG_UPDATE_DELAYED")
	f:SetScript("OnEvent", function()
		ns.Try("hook frames", HookFrames)
		ns.Try("refresh bags", ns.RefreshBags)
	end)
	ns.RefreshBags()
end

function ns.DebugBags()
	local frames, shown = 0, 0
	for frame in pairs(hookedFrames) do
		frames = frames + 1
		if frame:IsShown() then shown = shown + 1 end
	end
	local stars, blockers = 0, 0
	for _, d in pairs(deco) do
		if d.star:IsShown() then stars = stars + 1 end
		if d.blocker:IsShown() then blockers = blockers + 1 end
	end
	ns.Msg(("  bag frames hooked=%d (shown %d)  buttons decorated=%d  stars shown=%d  blockers shown=%d")
		:format(frames, shown, numDecorated, stars, blockers))
end
