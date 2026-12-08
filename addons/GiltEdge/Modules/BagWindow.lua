local _, ns = ...

-- Bag window: size, position, and a Disenchant button
--
-- Size and position: Blizzard's UpdateContainerFrameAnchors scales and places
-- every open bag window (shrinking them to fit the screen) each time bags open
-- or change. We post-hook it, multiply that scale by the user's size, and if
-- the user dragged the window somewhere, put the first window (the combined
-- bags, or the backpack) back on that spot. Other bag windows are anchored to
-- the first one by Blizzard, so they follow it. The same hook lifts the
-- windows when the bag slots bar is attached below.
--
-- Disenchant: a SecureActionButtonTemplate button that casts Disenchant; you
-- click it, then click the item. Secure buttons can't be shown, hidden or
-- moved in combat, so it's parented to UIParent (never to the bag window,
-- which would make the bag window protected too), placed in the bag window's
-- title bar out of combat, and hidden and unanchored for the duration of
-- combat (anchored, it would make the bag window protected; see
-- DetachDisenchant). During combat a greyed-out, unclickable copy that isn't
-- secure takes its place.

local DISENCHANT = 13262

local M = {
	key = "bagWindow",
	title = "Bag window",
	defaults = {
		scale = 100,       -- percent
		disenchant = false, -- show the Disenchant button (only if you know it)
		disenchantSize = 20,
		movable = false,   -- drag the bag window by its title bar or border
		pos = { set = false, right = 0, bottom = 0 }, -- BOTTOMRIGHT offset from the parent's, in parent units
	},
	HelpLines = {
		"/gilt bagsize <50-150>  (bag window size in percent)",
		"/gilt bagpos reset  (put the bag window back in its default spot)",
	},
}
ns.BagWindow = M

local db
local hooked = false
local deButton
local deGhost -- unclickable stand-in shown during combat
local dePending = false
local stats = { anchors = 0 }
local moving -- the bag window being dragged right now

---------------------------------------------------------------------------
-- Size
---------------------------------------------------------------------------
local function Scale()
	local k = (tonumber(db.scale) or 100) / 100
	return math.max(0.5, math.min(1.5, k))
end

local function BagsShown()
	if ContainerFrameSettingsManager and ContainerFrameSettingsManager.GetBagsShown then
		return ContainerFrameSettingsManager:GetBagsShown()
	end
	return {}
end

local UpdateDisenchant

local function AfterContainerAnchors()
	stats.anchors = stats.anchors + 1
	local k = Scale()
	local first
	for _, f in ipairs(BagsShown()) do
		if k ~= 1 then f:SetScale(f:GetScale() * k) end
		local point, rel, relPoint, x, y = f:GetPoint(1)
		if not first and rel and rel == f:GetParent() then
			-- The window anchored to the screen. Its offsets are in its own
			-- scale, so divide to keep the same spot on screen.
			first = f
			if k ~= 1 then f:SetPoint(point, rel, relPoint, x / k, y / k) end
		end
	end
	-- Mid-drag (moving set): leave the window under the mouse.
	if first and not moving and db.movable and db.pos.set then
		local parent = first:GetParent()
		local f = parent:GetEffectiveScale() / first:GetEffectiveScale()
		first:ClearAllPoints()
		first:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", db.pos.right * f, db.pos.bottom * f)
	elseif first and not moving and ns.BagBar and ns.BagBar.GetLift then
		local lift = ns.BagBar.GetLift(first)
		if lift > 0 then
			local point, rel, relPoint, x, y = first:GetPoint(1)
			first:SetPoint(point, rel, relPoint, x, y + lift)
		end
	end
	if ns.BagBar and ns.BagBar.Apply then ns.Try("bagbar apply", ns.BagBar.Apply) end
	UpdateDisenchant()
end

local function Reanchor()
	if UpdateContainerFrameAnchors and #BagsShown() > 0 then
		UpdateContainerFrameAnchors()
	end
end

---------------------------------------------------------------------------
-- Dragging
---------------------------------------------------------------------------
local function OnDragStart(frame)
	if not db.movable or moving then return end
	-- Only the window the others hang off; dragging a side bag would just
	-- snap back.
	if BagsShown()[1] ~= frame then return end
	moving = frame
	moving.fuiClamped = frame:IsClampedToScreen()
	frame:SetClampedToScreen(true)
	frame:StartMoving()
end

local function OnDragStop(frame)
	if moving ~= frame then return end
	frame:StopMovingOrSizing()
	-- StartMoving marks the frame user-placed; we save the spot ourselves.
	if frame.SetUserPlaced then pcall(frame.SetUserPlaced, frame, false) end
	frame:SetClampedToScreen(frame.fuiClamped and true or false)
	moving = nil
	local parent = frame:GetParent()
	local right, bottom = frame:GetRight(), frame:GetBottom()
	if parent and right and bottom then
		local f = frame:GetEffectiveScale() / parent:GetEffectiveScale()
		db.pos.set = true
		db.pos.right = right * f - parent:GetRight()
		db.pos.bottom = bottom * f - parent:GetBottom()
	end
	Reanchor()
end

function M.ResetPosition()
	db.pos.set = false
	ns.SettingChanged(M)
end

---------------------------------------------------------------------------
-- Disenchant button
---------------------------------------------------------------------------
local function KnowsDisenchant()
	if C_SpellBook and C_SpellBook.IsSpellKnown then
		local ok, known = pcall(C_SpellBook.IsSpellKnown, DISENCHANT)
		if ok then return known and true or false end
	end
	if IsPlayerSpell then return IsPlayerSpell(DISENCHANT) and true or false end
	if IsSpellKnown then return IsSpellKnown(DISENCHANT) and true or false end
	return false
end

local function DisenchantTarget()
	if ContainerFrameCombinedBags and ContainerFrameCombinedBags:IsShown() then
		return ContainerFrameCombinedBags
	end
	if ContainerFrame1 and ContainerFrame1:IsShown() then return ContainerFrame1 end
end

local function DisenchantSize()
	return math.max(14, math.min(36, tonumber(db.disenchantSize) or 20))
end

local function WantDisenchant()
	return db.disenchant and KnowsDisenchant()
end

---------------------------------------------------------------------------
-- Making room left of the search box
---------------------------------------------------------------------------
-- Blizzard places BagItemSearchBox (one box, shared by the combined bags and
-- the backpack) in UpdateSearchBox. We remember that placement and then slide
-- the box right by the button's width, keeping its right edge where it was.
local SEARCH_BORDER = 6 -- the search box's left border art sticks out this far
local BUTTON_GAP = 8    -- visible space between the button and that border
local SEARCH_GAP = SEARCH_BORDER + BUTTON_GAP
local searchBase      -- { frame, point, rel, relPoint, x, y, width, twoPoints }

local function ApplySearchShift()
	local box = BagItemSearchBox
	if not (box and searchBase) or box.anchorBag ~= searchBase.frame then return end
	local shift = WantDisenchant() and (DisenchantSize() + SEARCH_GAP) or 0
	local b = searchBase
	box:SetPoint(b.point, b.rel, b.relPoint, b.x + shift, b.y)
	if not b.twoPoints then box:SetWidth(math.max(40, b.width - shift)) end
end

local function AfterUpdateSearchBox(frame)
	local box = BagItemSearchBox
	if not box or box.anchorBag ~= frame then return end
	local point, rel, relPoint, x, y = box:GetPoint(1)
	if not point then return end
	searchBase = {
		frame = frame, point = point, rel = rel, relPoint = relPoint, x = x, y = y,
		width = box:GetWidth(), twoPoints = box:GetNumPoints() > 1,
	}
	ApplySearchShift()
end

-- Same art as the client's action buttons (ActionButtonTemplate): background
-- slot, masked icon, IconFrame border, and (if clickable) Down / Mouseover.
local function AddButtonArt(b, clickable)
	b:SetSize(22, 22)
	b:SetFrameStrata("HIGH")

	local bg = b:CreateTexture(nil, "BACKGROUND", nil, -1)
	bg:SetAtlas("UI-HUD-ActionBar-IconFrame-Background")
	bg:SetAllPoints()

	local icon = b:CreateTexture(nil, "BACKGROUND")
	icon:SetAllPoints()
	local tex = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(DISENCHANT)
	icon:SetTexture(tex or "Interface\\Icons\\INV_Enchant_Disenchant")
	b.icon = icon
	if b.CreateMaskTexture then
		local mask = b:CreateMaskTexture()
		mask:SetAtlas("UI-HUD-ActionBar-IconFrame-Mask", false)
		mask:SetAllPoints(icon)
		icon:AddMaskTexture(mask)
	else
		icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	end

	b:SetNormalAtlas("UI-HUD-ActionBar-IconFrame")
	if clickable then
		b:SetPushedAtlas("UI-HUD-ActionBar-IconFrame-Down")
		b:SetHighlightAtlas("UI-HUD-ActionBar-IconFrame-Mouseover")
	else
		-- Like an action button whose spell can't be used right now.
		icon:SetDesaturated(true)
		icon:SetVertexColor(0.6, 0.6, 0.6)
	end
	b:Hide()
end

local function CreateDisenchantButton()
	local b = CreateFrame("Button", "GiltEdgeDisenchantButton", UIParent, "SecureActionButtonTemplate")
	b:RegisterForClicks("AnyUp", "AnyDown")
	b:SetAttribute("type", "spell")
	b:SetAttribute("spell", DISENCHANT)
	b:SetAttribute("useOnKeyDown", false)
	AddButtonArt(b, true)

	-- Lit while the cursor is waiting for you to pick an item, like an
	-- action button whose spell is being cast.
	local targeting = b:CreateTexture(nil, "OVERLAY")
	targeting:SetAtlas("UI-HUD-ActionBar-IconFrame-Mouseover")
	targeting:SetBlendMode("ADD")
	targeting:Hide()
	b.Targeting = targeting

	b:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
		GameTooltip:SetSpellByID(DISENCHANT)
		GameTooltip:AddLine("Click, then click the item to disenchant.", 0.6, 1, 0.6, true)
		GameTooltip:Show()
	end)
	b:HookScript("OnLeave", GameTooltip_Hide)
	return b
end

-- Stand-in shown in the same spot during combat, when the secure button
-- can't be shown or anchored. It isn't secure, so anchoring it to the search
-- box doesn't protect the bag window, and it does nothing when clicked.
local function CreateDisenchantGhost()
	local b = CreateFrame("Button", "GiltEdgeDisenchantGhost", UIParent)
	AddButtonArt(b, false)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
		GameTooltip:SetSpellByID(DISENCHANT)
		local text = "Usable again when combat ends."
		if GameTooltip_AddErrorLine then
			GameTooltip_AddErrorLine(GameTooltip, text, true)
		else
			GameTooltip:AddLine(text, 1, 0.13, 0.13, true)
		end
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", GameTooltip_Hide)
	return b
end

-- The action button art is drawn for a 45x45 button with a 46x45 frame
-- anchored TOPLEFT; keep those proportions at any size.
local function SizeDisenchantButton(b, size)
	b:SetSize(size, size)
	local frameW = size * 46 / 45
	for _, t in ipairs({ b:GetNormalTexture(), b:GetPushedTexture(), b:GetHighlightTexture(), b.Targeting }) do
		if t then
			t:ClearAllPoints()
			t:SetPoint("TOPLEFT")
			t:SetSize(frameW, size)
		end
	end
end

local function UpdateTargeting()
	if deButton then
		deButton.Targeting:SetShown(SpellIsTargeting and SpellIsTargeting() and deButton:IsShown() or false)
	end
end

-- Distance (in the bag window's units) from the search box's left edge to
-- the button's right edge that puts the button midway between the portrait's
-- right edge and the search box's border art.
local lastCenter = {}
local function CenterOffset(target, box, size)
	local scale = target:GetEffectiveScale()
	local portrait = target.GetPortrait and target:GetPortrait()
	local boxLeft = box:GetLeft()
	local pRight = portrait and portrait:GetRight()
	if not (boxLeft and pRight) then
		lastCenter.measured = false
		return SEARCH_GAP
	end
	-- Convert both edges to the bag window's coordinate units.
	local portraitEdge = pRight * portrait:GetEffectiveScale() / scale
	local borderEdge = boxLeft * box:GetEffectiveScale() / scale - SEARCH_BORDER
	local space = borderEdge - portraitEdge -- room between the two
	local offset = SEARCH_BORDER + math.max(2, (space - size) / 2)
	lastCenter.measured, lastCenter.space, lastCenter.offset = true, space, offset
	return offset
end

-- Hides the button and lets go of its anchor. A secure frame anchored to the
-- search box makes the box, and the bag window it hangs off, protected in
-- combat (even while the button is hidden). Our size/position hooks on the
-- bag window then get blocked mid-way ("Interface action failed because of
-- an AddOn") and the window is left half laid out. Only call out of combat.
local function DetachDisenchant()
	deButton:Hide()
	deButton:ClearAllPoints()
end

-- Match the bag window's scale, and sit centered between the portrait (bag
-- icon, top left) and the search box's left border.
local function PlaceButton(b, target, box)
	local size = DisenchantSize()
	b:SetScale(target:GetEffectiveScale() / UIParent:GetEffectiveScale())
	SizeDisenchantButton(b, size)
	b:ClearAllPoints()
	b:SetPoint("RIGHT", box, "LEFT", -CenterOffset(target, box, size), 0)
	b:Show()
end

-- inCombat: set from PLAYER_REGEN_DISABLED, where InCombatLockdown() is
-- still false but we already want the combat look.
local inCombat = false

function UpdateDisenchant()
	if not deButton then return end
	local target = DisenchantTarget()
	local box = BagItemSearchBox
	local want = target and WantDisenchant() and box and box:IsShown() and box.anchorBag == target

	if inCombat or InCombatLockdown() then
		-- The secure button was detached when combat started; show the
		-- stand-in instead.
		dePending = true
		if want then PlaceButton(deGhost, target, box) else deGhost:Hide() end
		return
	end
	dePending = false
	deGhost:Hide()
	if want then PlaceButton(deButton, target, box) else DetachDisenchant() end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_REGEN_DISABLED" then
		-- Last moment we're allowed to hide (and unanchor) a secure button.
		inCombat = true
		if deButton then
			DetachDisenchant()
			ns.Try("disenchant", UpdateDisenchant)
		end
	elseif event == "PLAYER_REGEN_ENABLED" then
		inCombat = false
		if dePending then ns.Try("disenchant", UpdateDisenchant) end
	elseif event == "CURRENT_SPELL_CAST_CHANGED" then
		UpdateTargeting()
	else -- SPELLS_CHANGED
		ns.Try("disenchant", UpdateDisenchant)
	end
end)

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------
function M.OnLogin(savedDB)
	db = savedDB
	if not UpdateContainerFrameAnchors then
		ns.SetError("bagwindow setup", "UpdateContainerFrameAnchors not found on this client")
		return
	end
	hooksecurefunc("UpdateContainerFrameAnchors", function()
		ns.Try("bag window anchors", AfterContainerAnchors)
	end)

	for _, f in ipairs({ ContainerFrameCombinedBags, ContainerFrame1 }) do
		if f then
			f:SetMovable(true)
			f:RegisterForDrag("LeftButton")
			f:HookScript("OnDragStart", function(self) ns.Try("bag drag", OnDragStart, self) end)
			f:HookScript("OnDragStop", function(self) ns.Try("bag drag", OnDragStop, self) end)
			f:HookScript("OnHide", function(self) if moving == self then ns.Try("bag drag", OnDragStop, self) end end)
		end
	end

	deButton = CreateDisenchantButton()
	deGhost = CreateDisenchantGhost()
	for _, f in ipairs({ ContainerFrameCombinedBags, ContainerFrame1 }) do
		if f and f.UpdateSearchBox then
			hooksecurefunc(f, "UpdateSearchBox", function(self)
				ns.Try("search box", AfterUpdateSearchBox, self)
				ns.Try("disenchant", UpdateDisenchant)
			end)
		end
		if f then
			f:HookScript("OnShow", function() ns.Try("disenchant", UpdateDisenchant) end)
			f:HookScript("OnHide", function() ns.Try("disenchant", UpdateDisenchant) end)
		end
	end
	events:RegisterEvent("PLAYER_REGEN_DISABLED")
	events:RegisterEvent("PLAYER_REGEN_ENABLED")
	events:RegisterEvent("SPELLS_CHANGED")
	events:RegisterEvent("CURRENT_SPELL_CAST_CHANGED")
	hooked = true
end

function M.OnSettingChanged(savedDB)
	db = savedDB
	if not hooked then return end
	Reanchor()
	ApplySearchShift()
	UpdateDisenchant()
end

function M.Slash(savedDB, msg)
	if msg == "bagpos reset" then
		M.ResetPosition()
		ns.Msg("bag window back in its default spot.")
		return true
	end
	local n = msg:match("^bagsize%s+(%d+)$")
	if not n then return end
	savedDB.scale = math.max(50, math.min(150, tonumber(n)))
	ns.SettingChanged(M)
	ns.Msg(("bag window size: %d%%"):format(savedDB.scale))
	if ns.RefreshOptions then ns.RefreshOptions() end
	return true
end

function M.Debug(savedDB)
	ns.Msg(("size: %d%% | anchor updates: %d | open windows: %d"):format(savedDB.scale, stats.anchors, #BagsShown()))
	ns.Msg(("movable: %s | saved spot: %s (right %.0f, bottom %.0f) | dragging: %s"):format(
		tostring(savedDB.movable), tostring(savedDB.pos.set), savedDB.pos.right, savedDB.pos.bottom,
		moving and (moving:GetName() or "?") or "no"))
	for i, f in ipairs(BagsShown()) do
		ns.Msg(("  %d. %s scale %.2f"):format(i, f:GetName() or "?", f:GetScale()))
	end
	ns.Msg(("disenchant: option %s | size %d | known: %s | button shown: %s | anchored: %s | combat stand-in shown: %s | waiting for combat to end: %s"):format(
		tostring(savedDB.disenchant), savedDB.disenchantSize, tostring(KnowsDisenchant()),
		tostring(deButton and deButton:IsShown()), tostring(deButton and deButton:GetNumPoints() > 0),
		tostring(deGhost and deGhost:IsShown()), tostring(dePending)))
	if ContainerFrameCombinedBags and ContainerFrameCombinedBags.IsProtected then
		local p, explicit = ContainerFrameCombinedBags:IsProtected()
		ns.Msg(("combined bag window protected: %s (explicit %s)"):format(tostring(p), tostring(explicit)))
	end
	local box = BagItemSearchBox
	ns.Msg(("search box: on %s | base x %s, width %s | now width %.0f"):format(
		box and box.anchorBag and box.anchorBag:GetName() or "nothing",
		searchBase and ("%.0f"):format(searchBase.x) or "?", searchBase and ("%.0f"):format(searchBase.width) or "?",
		box and box:GetWidth() or 0))
	ns.Msg(("disenchant centering: measured %s | room between portrait and search box %s | offset %s"):format(
		tostring(lastCenter.measured), lastCenter.space and ("%.1f"):format(lastCenter.space) or "?",
		lastCenter.offset and ("%.1f"):format(lastCenter.offset) or "?"))
end

ns.RegisterModule(M)
