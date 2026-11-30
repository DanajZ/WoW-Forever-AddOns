local _, ns = ...

---------------------------------------------------------------------------
-- Auctionator support
--
-- Auctionator's Selling tab has its own bag list and posts with
-- C_AuctionHouse.PostItem/PostCommodity, so it never goes through the bag
-- slots that Bags.lua covers. Here:
--   * Its bag list buttons get the favorite star.
--   * Selecting a favorite there prints a warning.
--   * Its Post button (and Enter / the post keybinding) refuses a favorite:
--     the sale frame's GetPostButtonState is wrapped to return false, which
--     both disables the button and makes PostItem() return early.
-- Only Auctionator's own (insecure) frames are touched, never Blizzard's.
---------------------------------------------------------------------------
local STAR_SIZE = 12

local state = {
	present = false,
	starHooked = false,
	saleFramePatched = false,
	listening = false,
	blockedPost = 0,
}

local stars = setmetatable({}, { __mode = "k" })  -- [Auctionator item button] = star texture

local function InfoItemID(info)
	if type(info) ~= "table" then return nil end
	return info.itemID or (info.itemLink and ns.ItemIDFrom(info.itemLink))
end

local function IsFavoriteInfo(info)
	local itemID = InfoItemID(info)
	return itemID and ns.IsFavorite(itemID) or false, itemID
end

---------------------------------------------------------------------------
-- Star on Auctionator's bag list buttons
---------------------------------------------------------------------------
local function UpdateStar(button)
	local fav = IsFavoriteInfo(button.itemInfo)
	local star = stars[button]
	if not star then
		if not fav then return end
		star = button:CreateTexture(nil, "OVERLAY", nil, 6)
		star:SetAtlas(ns.STAR_ATLAS)
		star:SetSize(STAR_SIZE, STAR_SIZE)
		star:SetPoint("TOPRIGHT", button, "TOPRIGHT", -1, -1)
		stars[button] = star
	end
	star:SetShown(fav)
end

local function HookStars()
	if state.starHooked or type(AuctionatorGroupsViewItemMixin) ~= "table"
		or type(AuctionatorGroupsViewItemMixin.SetItemInfo) ~= "function" then
		return
	end
	-- Buttons are created from the mixin later (when the AH UI loads), so
	-- they pick up the hooked SetItemInfo. AuctionatorBagItemSelectedMixin
	-- calls it through the mixin table, so the selected item is covered too.
	hooksecurefunc(AuctionatorGroupsViewItemMixin, "SetItemInfo", function(button)
		ns.Try("auctionator star", UpdateStar, button)
	end)
	state.starHooked = true
end

-- Buttons from Auctionator's pools in the Selling tab's bag list (the view
-- is an unnamed child of BagListing that owns a buttonPool).
local function ForEachListButton(fn)
	local listing = AuctionatorSellingFrame and AuctionatorSellingFrame.BagListing
	if not listing then return end
	for _, child in ipairs({ listing:GetChildren() }) do
		local pool = child.buttonPool
		if pool and pool.EnumerateActive then
			for button in pool:EnumerateActive() do fn(button) end
		end
	end
end

function ns.RefreshAuctionator()
	for button in pairs(stars) do
		UpdateStar(button)
	end
	-- Buttons that never showed a favorite have no star texture yet.
	ForEachListButton(UpdateStar)
	local selling = AuctionatorSellingFrame
	if selling and selling:IsShown() then
		local sale = selling.SaleItemFrame
		if sale and sale.UpdatePostButtonState then sale:UpdatePostButtonState() end
	end
end

---------------------------------------------------------------------------
-- Post guard
---------------------------------------------------------------------------
local function WarnFavorite(itemID, link)
	ns.Warn(("%s is a favorite and can't be auctioned. Unfavorite it in your bags first (%s).")
		:format(ns.ItemText(itemID, link), ns.ClickHint()))
end

local function PatchSaleFrame()
	if state.saleFramePatched then return end
	local selling = AuctionatorSellingFrame
	local sale = selling and selling.SaleItemFrame
	if not sale or type(sale.GetPostButtonState) ~= "function" then return end

	local original = sale.GetPostButtonState
	sale.GetPostButtonState = function(self, ...)
		if ns.IsEnabled() then
			local fav = IsFavoriteInfo(self.itemInfo)
			if fav then return false end
		end
		return original(self, ...)
	end

	-- Post button, Enter and the keybinding all go through PostItem(), which
	-- returns early when GetPostButtonState() is false. Say why.
	if type(sale.PostItem) == "function" then
		hooksecurefunc(sale, "PostItem", function(self)
			local fav, itemID = IsFavoriteInfo(self.itemInfo)
			if fav then
				state.blockedPost = state.blockedPost + 1
				WarnFavorite(itemID, self.itemInfo.itemLink)
			end
		end)
	end
	state.saleFramePatched = true
end

-- Listener on Auctionator's event bus: warns when a favorite is selected.
local listener = {}
function listener:ReceiveEvent(eventName, info)
	if not ns.IsEnabled() then return end
	ns.Try("auctionator select", function()
		local fav, itemID = IsFavoriteInfo(info)
		if fav then WarnFavorite(itemID, info.itemLink) end
	end)
end

local function Listen()
	if state.listening then return end
	local bus = Auctionator and Auctionator.EventBus
	local events = Auctionator and Auctionator.Selling and Auctionator.Selling.Events
	if not (bus and bus.Register and events and events.BagItemClicked) then return end
	bus:Register(listener, { events.BagItemClicked })
	state.listening = true
end

---------------------------------------------------------------------------
-- Init
---------------------------------------------------------------------------
local function Setup()
	if not Auctionator then return end
	state.present = true
	HookStars()
	Listen()
	PatchSaleFrame()
end

function ns.InitAuctionator()
	Setup()
	-- Auctionator builds its AH tabs when Blizzard's AH UI loads (on demand),
	-- which may be after our login; patch the sale frame once it exists.
	local f = CreateFrame("Frame")
	f:RegisterEvent("AUCTION_HOUSE_SHOW")
	f:RegisterEvent("ADDON_LOADED")
	f:SetScript("OnEvent", function()
		if state.saleFramePatched and state.listening and state.starHooked then return end
		C_Timer.After(0, function() ns.Try("auctionator setup", Setup) end)
	end)
end

function ns.DebugAuctionator()
	local shown = 0
	for _, star in pairs(stars) do
		if star:IsShown() then shown = shown + 1 end
	end
	ns.Msg(("  auctionator=%s  starHook=%s  saleFramePatched=%s  listening=%s  stars shown=%d  blockedPost=%d")
		:format(tostring(state.present), tostring(state.starHooked), tostring(state.saleFramePatched),
			tostring(state.listening), shown, state.blockedPost))
end
