local _, ns = ...

-- Reagent bag in the combined bag window
--
-- With "Combine bags" on, Blizzard's ContainerFrameCombinedBags shows bags
-- 0-4 but keeps the reagent bag (bag 5) in its own window. (It only merges it
-- in gamepad mode, by changing the global ENDING_BAG_INDEX.)
--
-- We don't touch that global: every bag button Blizzard builds after reading
-- an addon-written value would be tainted. Instead:
--   * We create our own ContainerFrameItemButtonTemplate buttons for the
--     reagent bag slots. They sit on a proxy frame whose ID is the reagent
--     bag; the template's GetBagID() falls back to GetParent():GetID(), which
--     is a C-side value, so clicks keep working like Blizzard's own slots.
--   * Post-hooks on the combined frame make it taller, move Blizzard's slots
--     up, and put ours in the space at the bottom (the end of the bag).
--   * Blizzard still opens its separate reagent window. While the combined
--     window is open we move that window off screen and make it invisible
--     instead of closing it, so toggling bags with B still works normally.

local REAGENT_BAG = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or 5
local TEMPLATE = "ContainerFrameItemButtonTemplate"
local ITEM_SPACING = 5       -- Blizzard's ITEM_SPACING_X / _Y (local in ContainerFrame.lua)
local DEFAULT_BUTTON_SIZE = 37
local OFFSCREEN_X = -10000

local M = {
	key = "reagentBag",
	title = "Reagent bag in combined bags",
	defaults = {
		enabled = false,
		border = true,
		color = { r = 0.12, g = 0.90, b = 0.25, a = 1 },
		thickness = 2,
		gap = 6,
	},
	HelpLines = {
		"/gilt reagent on | off  (reagent bag inside the combined bag window)",
	},
}
ns.ReagentBag = M

local db
local combined        -- ContainerFrameCombinedBags
local proxy           -- parent of our buttons; its ID is the reagent bag
local buttons = {}    -- every button we've created
local active = {}     -- buttons in use, highest slot first (Blizzard's order)
local suppressed = {} -- [Blizzard reagent window] = original clamped-to-screen state
local hooked = false
local refreshPending = false
local stats = { builds = 0, refreshes = 0, layouts = 0, suppressions = 0 }

---------------------------------------------------------------------------
-- State checks
---------------------------------------------------------------------------
local function NumReagentSlots()
	if not (C_Container and C_Container.GetContainerNumSlots) then return 0 end
	local ok, n = pcall(C_Container.GetContainerNumSlots, REAGENT_BAG)
	return ok and n or 0
end

local function GamepadUI()
	return InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled() or false
end

local function UsingCombinedBags()
	return ContainerFrameSettingsManager and ContainerFrameSettingsManager.IsUsingCombinedBags
		and ContainerFrameSettingsManager:IsUsingCombinedBags() or false
end

-- Returns true when we should show reagent slots, or false and a reason.
local function ShouldMerge()
	if not hooked then return false, "hooks not installed" end
	if not db.enabled then return false, "turned off in options" end
	if GamepadUI() then return false, "gamepad UI (Blizzard already merges the reagent bag)" end
	if type(ENDING_BAG_INDEX) == "number" and ENDING_BAG_INDEX >= REAGENT_BAG then
		return false, "Blizzard already includes the reagent bag"
	end
	if not UsingCombinedBags() then return false, "\"Combine bags\" is off" end
	if NumReagentSlots() <= 0 then return false, "no reagent bag equipped" end
	return true
end

---------------------------------------------------------------------------
-- Border
---------------------------------------------------------------------------
local function ApplyBorder(button)
	local b = button.FUIBorder
	if not b then
		b = CreateFrame("Frame", nil, button)
		b:SetAllPoints(button)
		b.top = b:CreateTexture(nil, "OVERLAY")
		b.bottom = b:CreateTexture(nil, "OVERLAY")
		b.left = b:CreateTexture(nil, "OVERLAY")
		b.right = b:CreateTexture(nil, "OVERLAY")
		button.FUIBorder = b
	end
	b:SetFrameLevel(button:GetFrameLevel() + 5)

	if not db.border then
		b:Hide()
		return
	end

	local t = math.max(1, math.min(6, tonumber(db.thickness) or 2))
	local c = db.color
	b.top:ClearAllPoints()
	b.top:SetPoint("TOPLEFT")
	b.top:SetPoint("TOPRIGHT")
	b.top:SetHeight(t)
	b.bottom:ClearAllPoints()
	b.bottom:SetPoint("BOTTOMLEFT")
	b.bottom:SetPoint("BOTTOMRIGHT")
	b.bottom:SetHeight(t)
	b.left:ClearAllPoints()
	b.left:SetPoint("TOPLEFT", 0, -t)
	b.left:SetPoint("BOTTOMLEFT", 0, t)
	b.left:SetWidth(t)
	b.right:ClearAllPoints()
	b.right:SetPoint("TOPRIGHT", 0, -t)
	b.right:SetPoint("BOTTOMRIGHT", 0, t)
	b.right:SetWidth(t)
	for _, tex in ipairs({ b.top, b.bottom, b.left, b.right }) do
		tex:SetColorTexture(c.r, c.g, c.b, c.a or 1)
	end
	b:Show()
end

---------------------------------------------------------------------------
-- Our buttons
---------------------------------------------------------------------------
local function ButtonHeight()
	if C_XMLUtil and C_XMLUtil.GetTemplateInfo then
		local ok, info = pcall(C_XMLUtil.GetTemplateInfo, TEMPLATE)
		if ok and info and info.height and info.height > 0 then return info.height end
	end
	return DEFAULT_BUTTON_SIZE
end

local function Columns()
	return combined.GetColumns and combined:GetColumns() or 10
end

-- How far Blizzard's slots move up (and how much taller the window gets).
local function BlockShift()
	local n = #active
	if n == 0 then return 0 end
	local rows = math.ceil(n / Columns())
	local h = ButtonHeight()
	local gap = math.max(0, tonumber(db.gap) or 0)
	return rows * h + (rows - 1) * ITEM_SPACING + ITEM_SPACING + gap
end

local function GetButton(i)
	local button = buttons[i]
	if not button then
		button = CreateFrame("ItemButton", nil, proxy, TEMPLATE)
		buttons[i] = button
	end
	return button
end

-- (Re)creates the set of reagent slots to match the bag's current size.
local function BuildButtons()
	stats.builds = stats.builds + 1
	wipe(active)
	if ShouldMerge() then
		local size = NumReagentSlots()
		for i = 1, size do
			local button = GetButton(i)
			-- Same order as Blizzard: the highest slot first, which the
			-- bottom-right-first grid puts in the bottom-right corner.
			button:SetID(size - i + 1)
			button.containerFrame = combined
			if button.UpdateExtended then pcall(button.UpdateExtended, button) end
			ApplyBorder(button)
			button:Show()
			active[i] = button
		end
	end
	for i = #active + 1, #buttons do
		buttons[i]:Hide()
	end
end

local function Refresh()
	refreshPending = false
	if #active == 0 or not combined:IsShown() then return end
	stats.refreshes = stats.refreshes + 1
	-- Blizzard's UpdateItems only uses self:EnumerateValidItems(), so running
	-- it on the proxy draws our slots exactly like the native ones.
	ContainerFrameMixin.UpdateItems(proxy)
end

local function UpdateSearch()
	for _, button in ipairs(active) do
		local info = C_Container.GetContainerItemInfo(REAGENT_BAG, button:GetID())
		button:SetMatchesSearch(not (info and info.isFiltered))
	end
end

local function UpdateCooldowns()
	for _, button in ipairs(active) do
		button:UpdateCooldown(C_Container.HasContainerItem(REAGENT_BAG, button:GetID()))
	end
end

local function UpdateLocked(slot)
	for _, button in ipairs(active) do
		if button:GetID() == slot then
			local info = C_Container.GetContainerItemInfo(REAGENT_BAG, slot)
			SetItemButtonDesaturated(button, info and info.isLocked)
			return
		end
	end
end

---------------------------------------------------------------------------
-- Layout hooks on the combined window
---------------------------------------------------------------------------
local function AfterFrameSize(self)
	local shift = BlockShift()
	if shift <= 0 then return end
	local h = self:GetHeight() + shift
	self:SetHeight(h)
	if NineSliceUtil and NineSliceUtil.UpdateCornerCropping then
		NineSliceUtil.UpdateCornerCropping(self, h)
	end
end

local function AfterItemLayout(self)
	local shift = BlockShift()
	if shift <= 0 then return end
	stats.layouts = stats.layouts + 1
	-- Blizzard just anchored each of its slots independently to the bottom of
	-- the window; lift them all by the height of our block.
	for _, button in self:EnumerateValidItems() do
		local point, rel, relPoint, x, y = button:GetPoint(1)
		if point then
			button:SetPoint(point, rel, relPoint, x, y + shift)
		end
	end
	AnchorUtil.GridLayout(active, self:GetInitialItemAnchor(), self:GetAnchorLayout())
end

---------------------------------------------------------------------------
-- Blizzard's separate reagent window
---------------------------------------------------------------------------
local function FindReagentWindow()
	for i = 1, (NUM_CONTAINER_FRAMES or 13) do
		local f = _G["ContainerFrame" .. i]
		if f and f:IsShown() and f.GetBagID and f:GetBagID() == REAGENT_BAG then
			return f
		end
	end
end

local function Unsuppress(f)
	if suppressed[f] == nil then return end
	f:SetAlpha(1)
	f:SetClampedToScreen(suppressed[f])
	suppressed[f] = nil
end

local function HideOffScreen(f)
	f:SetClampedToScreen(false)
	f:ClearAllPoints()
	f:SetPoint("TOPRIGHT", UIParent, "TOPLEFT", OFFSCREEN_X, 0)
	f:SetAlpha(0)
end

-- After the combined window closed: close the hidden reagent window, or the
-- game thinks a bag is still open (and e.g. a vendor won't open bags).
-- This waits a frame. When B closes the bags, ToggleAllBags hides the
-- combined window first and then counts the reagent window as open and
-- closes it itself; closing it earlier makes that count come up short, and
-- Blizzard reopens every bag. When a click on a bag slot closed the combined
-- window, nothing else closes the reagent window, so we do.
local closePending = false
local function CloseLeftovers()
	closePending = false
	if combined:IsShown() then return end
	for f in pairs(suppressed) do
		Unsuppress(f)
		if f:IsShown() then f:Hide() end
	end
end

local function QueueCloseLeftovers()
	if closePending or next(suppressed) == nil then return end
	closePending = true
	C_Timer.After(0, function() ns.Try("reagent close", CloseLeftovers) end)
end

-- Runs after Blizzard positions the bag windows.
local function AfterContainerAnchors()
	local f = FindReagentWindow()
	if not f then return end
	if #active > 0 and combined:IsShown() and ShouldMerge() then
		if suppressed[f] == nil then
			suppressed[f] = f:IsClampedToScreen() and true or false
			stats.suppressions = stats.suppressions + 1
		end
		HideOffScreen(f)
	elseif suppressed[f] ~= nil and not combined:IsShown() then
		-- The combined window is closing and the bags were re-anchored before
		-- our OnHide hook ran. Keep the reagent window hidden until
		-- CloseLeftovers decides what to do with it.
		HideOffScreen(f)
		QueueCloseLeftovers()
	else
		Unsuppress(f)
	end
end

local function OnCombinedHide()
	QueueCloseLeftovers()
end

---------------------------------------------------------------------------
-- Rebuild everything (after an option change)
---------------------------------------------------------------------------
local function Relayout()
	BuildButtons()
	if combined:IsShown() then
		combined:UpdateFrameSize()
		combined:UpdateItemLayout()
		UpdateContainerFrameAnchors()
		Refresh()
	else
		AfterContainerAnchors()
	end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, arg1, arg2)
	if #active == 0 or not combined:IsShown() then return end
	if event == "BAG_UPDATE" then
		if arg1 == REAGENT_BAG then refreshPending = true end
	elseif event == "BAG_UPDATE_DELAYED" then
		if refreshPending then
			if NumReagentSlots() ~= #active then
				ns.Try("reagent relayout", Relayout)
			else
				ns.Try("reagent refresh", Refresh)
			end
		end
	elseif event == "ITEM_LOCK_CHANGED" then
		if arg1 == REAGENT_BAG and arg2 then ns.Try("reagent lock", UpdateLocked, arg2) end
	end
end)

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------
local function Hook(method, fn, where)
	hooksecurefunc(combined, method, function(self)
		ns.Try(where, fn, self)
	end)
end

function M.OnLogin(savedDB)
	db = savedDB
	combined = ContainerFrameCombinedBags
	if not (combined and ContainerFrameMixin and ContainerFrameMixin.UpdateItems and AnchorUtil
		and combined.UpdateItemSlots and combined.UpdateFrameSize and combined.UpdateItemLayout) then
		ns.SetError("reagent setup", "combined bag frame or its methods not found on this client")
		return
	end

	proxy = CreateFrame("Frame", "GiltEdgeReagentSlots", combined)
	proxy:SetAllPoints(combined)
	proxy:SetID(REAGENT_BAG)
	proxy.EnumerateValidItems = function() return ipairs(active) end

	Hook("UpdateItemSlots", BuildButtons, "reagent build")
	Hook("UpdateFrameSize", AfterFrameSize, "reagent size")
	Hook("UpdateItemLayout", AfterItemLayout, "reagent layout")
	Hook("UpdateItems", Refresh, "reagent refresh")
	if combined.UpdateSearchResults then Hook("UpdateSearchResults", UpdateSearch, "reagent search") end
	if combined.UpdateCooldowns then Hook("UpdateCooldowns", UpdateCooldowns, "reagent cooldowns") end
	if UpdateContainerFrameAnchors then
		hooksecurefunc("UpdateContainerFrameAnchors", function()
			ns.Try("reagent window", AfterContainerAnchors)
		end)
	end
	combined:HookScript("OnHide", function()
		ns.Try("reagent close", OnCombinedHide)
	end)

	events:RegisterEvent("BAG_UPDATE")
	events:RegisterEvent("BAG_UPDATE_DELAYED")
	events:RegisterEvent("ITEM_LOCK_CHANGED")
	hooked = true
end

function M.OnSettingChanged(savedDB)
	db = savedDB
	if not hooked then return end
	Relayout()
end

function M.Slash(savedDB, msg)
	if msg == "reagent on" or msg == "reagent off" then
		savedDB.enabled = (msg == "reagent on")
		ns.SettingChanged(M)
		ns.Msg("reagent bag in combined bags: " .. (savedDB.enabled and "on" or "off"))
		if ns.RefreshOptions then ns.RefreshOptions() end
		return true
	end
end

function M.Debug(savedDB)
	local merge, why = false, "not logged in yet"
	if db then merge, why = ShouldMerge() end
	ns.Msg(("enabled: %s | merging now: %s%s"):format(
		tostring(savedDB.enabled), tostring(merge), merge and "" or (" (" .. tostring(why) .. ")")))
	ns.Msg(("combine bags: %s | gamepad UI: %s | ENDING_BAG_INDEX: %s | reagent bag id: %d, slots: %d"):format(
		tostring(UsingCombinedBags()), tostring(GamepadUI()), tostring(ENDING_BAG_INDEX), REAGENT_BAG, NumReagentSlots()))
	if combined then
		ns.Msg(("combined window shown: %s | our slots: %d (created %d) | block height: %d | columns: %d"):format(
			tostring(combined:IsShown()), #active, #buttons, db and BlockShift() or 0, Columns()))
	end
	local f = FindReagentWindow()
	ns.Msg(("Blizzard reagent window: %s%s"):format(
		f and f:GetName() or "closed", f and (suppressed[f] ~= nil and " (hidden off screen)" or " (visible)") or ""))
	ns.Msg(("builds: %d | refreshes: %d | layouts: %d | times hidden Blizzard window: %d"):format(
		stats.builds, stats.refreshes, stats.layouts, stats.suppressions))
	local c = savedDB.color
	ns.Msg(("border: %s, color %.2f %.2f %.2f %.2f, thickness %d | gap: %d"):format(
		tostring(savedDB.border), c.r, c.g, c.b, c.a or 1, savedDB.thickness, savedDB.gap))
end

ns.RegisterModule(M)
