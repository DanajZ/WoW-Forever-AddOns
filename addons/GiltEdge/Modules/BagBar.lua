local _, ns = ...

-- Bag slots bar (BagsBar: backpack, bag slots and the reagent bag slot)
--
-- Options: hide it from its normal spot, show it under the bag window while
-- bags are open (scaled to the window's width, so you can swap bags).
--
-- BagsBar is an Edit Mode frame, not a protected one. We only use C-side calls
-- on it (SetParent, SetPoint, SetScale), never Edit Mode's Lua methods, so
-- Edit Mode isn't tainted. Edit Mode re-applies its own position and size now
-- and then; post-hooks on those methods record them as "the default" and then
-- put our placement back. While Edit Mode is open we step aside entirely.

local BORDER_LEFT, BORDER_RIGHT, BORDER_TOP, BORDER_BOTTOM = 6, 5, 6, 5 -- BagsBar.BorderArt overhang
local ATTACH_GAP = 2

local M = {
	key = "bagBar",
	title = "Bag slots bar",
	defaults = {
		hide = false,       -- hide it from its normal spot
		attach = false,     -- show it under the open bag window
		matchWidth = true,  -- when attached, scale it to the window's width
	},
	HelpLines = {
		"/gilt bagbar hide | show  (hide the bag slots bar from its normal spot)",
		"/gilt bagbar attach | detach  (show it under the open bag window)",
	},
}
ns.BagBar = M

local db
local bar
local hiddenParent = CreateFrame("Frame")
hiddenParent:Hide()
local default = { points = {}, scale = 1 } -- Edit Mode's placement
local state = "default"
local hooked = false

---------------------------------------------------------------------------
-- Default placement snapshot
---------------------------------------------------------------------------
local function SnapshotPoints()
	wipe(default.points)
	for i = 1, bar:GetNumPoints() do
		default.points[i] = { bar:GetPoint(i) }
	end
end

local function SnapshotScale()
	default.scale = bar:GetScale()
end

local function SnapshotParent()
	local p = bar:GetParent()
	if p and p ~= hiddenParent and p ~= default.attachedTo then
		default.parent = p
	end
end

-- Set when we've changed the bar's anchor or scale; until then we leave Edit
-- Mode's (or its managed container's) placement completely alone.
local touched = false

local function RestoreDefault()
	if bar:GetParent() ~= (default.parent or UIParent) then
		bar:SetParent(default.parent or UIParent)
	end
	if touched then
		bar:SetScale(default.scale or 1)
		if #default.points > 0 then
			bar:ClearAllPoints()
			for _, p in ipairs(default.points) do
				bar:SetPoint(unpack(p))
			end
		end
		touched = false
	end
	default.attachedTo = nil
end

---------------------------------------------------------------------------
-- Where should it be?
---------------------------------------------------------------------------
local function EditModeOpen()
	return EditModeManagerFrame and EditModeManagerFrame:IsShown() or false
end

-- The bag window with the money frame: the combined bags or the backpack.
function M.AttachTarget()
	if not (db and db.attach) or EditModeOpen() then return nil end
	if ContainerFrameCombinedBags and ContainerFrameCombinedBags:IsShown() then
		return ContainerFrameCombinedBags
	end
	if ContainerFrame1 and ContainerFrame1:IsShown() and ContainerFrame1.IsBackpack and ContainerFrame1:IsBackpack() then
		return ContainerFrame1
	end
end

local function AttachScale(target)
	if not db.matchWidth then return default.scale or 1 end
	if bar.IsHorizontal and not bar:IsHorizontal() then return default.scale or 1 end
	local w = bar:GetWidth()
	if not w or w <= 1 then return 1 end
	return target:GetWidth() / (w + BORDER_LEFT + BORDER_RIGHT)
end

-- How much taller (in the target's units) the bag window stack has to sit so
-- the attached bar stays on screen. Used by the BagWindow module.
function M.GetLift(frame)
	if not frame or M.AttachTarget() ~= frame then return 0 end
	return (bar:GetHeight() + BORDER_TOP + BORDER_BOTTOM) * AttachScale(frame) + ATTACH_GAP * 2
end

local function AttachTo(target)
	if bar:GetParent() ~= target then bar:SetParent(target) end
	default.attachedTo = target
	touched = true
	bar:SetFrameStrata(target:GetFrameStrata())
	bar:SetFrameLevel(target:GetFrameLevel() + 10)
	local s = AttachScale(target)
	bar:SetScale(s)
	bar:ClearAllPoints()
	-- Offsets are in the bar's own (scaled) units.
	bar:SetPoint("TOPLEFT", target, "BOTTOMLEFT", BORDER_LEFT, -(BORDER_TOP + ATTACH_GAP / s))
end

function M.Apply()
	if not (hooked and db) then return end
	local target = M.AttachTarget()
	if EditModeOpen() then
		state = "edit mode"
		RestoreDefault()
	elseif target then
		state = "attached"
		AttachTo(target)
	elseif db.hide then
		state = "hidden"
		if bar:GetParent() ~= hiddenParent then bar:SetParent(hiddenParent) end
		default.attachedTo = nil
	else
		state = "default"
		RestoreDefault()
	end
end

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------
local function SafeApply() ns.Try("bagbar apply", M.Apply) end

function M.OnLogin(savedDB)
	db = savedDB
	-- Removed options from an earlier version.
	savedDB.unlocked, savedDB.pos = nil, nil
	bar = BagsBar
	if not bar then
		ns.SetError("bagbar setup", "BagsBar not found on this client")
		return
	end
	SnapshotParent()
	SnapshotPoints()
	SnapshotScale()

	-- Edit Mode re-placing the bar: remember its new spot/size, then redo ours.
	if bar.ApplySystemAnchor then
		hooksecurefunc(bar, "ApplySystemAnchor", function()
			ns.Try("bagbar snapshot", SnapshotPoints)
			SafeApply()
		end)
	end
	if bar.UpdateSystemSettingSize then
		hooksecurefunc(bar, "UpdateSystemSettingSize", function()
			ns.Try("bagbar snapshot", SnapshotScale)
			SafeApply()
		end)
	end
	if bar.Layout then
		-- The bar's width changes when bags are added or removed.
		hooksecurefunc(bar, "Layout", SafeApply)
	end
	-- Blizzard reparents the bar when a full-screen panel takes over.
	for _, fn in ipairs({ "ContainerFrame_SetFullScreenFrame", "ContainerFrame_ClearFullScreenFrame" }) do
		if _G[fn] then
			hooksecurefunc(fn, function()
				ns.Try("bagbar parent", SnapshotParent)
				SafeApply()
			end)
		end
	end
	if EditModeManagerFrame then
		EditModeManagerFrame:HookScript("OnShow", SafeApply)
		EditModeManagerFrame:HookScript("OnHide", SafeApply)
	end
	for _, f in ipairs({ ContainerFrameCombinedBags, ContainerFrame1 }) do
		if f then
			f:HookScript("OnShow", SafeApply)
			f:HookScript("OnHide", SafeApply)
		end
	end
	hooked = true
	M.Apply()
end

function M.OnSettingChanged(savedDB)
	db = savedDB
	-- Attaching lifts the bag windows, so let them re-anchor.
	if UpdateContainerFrameAnchors and ContainerFrameSettingsManager
		and #ContainerFrameSettingsManager:GetBagsShown() > 0 then
		UpdateContainerFrameAnchors()
	end
	M.Apply()
end

function M.Slash(savedDB, msg)
	local cmd = msg:match("^bagbar%s+(%a+)$")
	if not cmd then return end
	if cmd == "hide" or cmd == "show" then
		savedDB.hide = (cmd == "hide")
	elseif cmd == "attach" or cmd == "detach" then
		savedDB.attach = (cmd == "attach")
	else
		return
	end
	ns.SettingChanged(M)
	ns.Msg("bag slots bar: " .. state)
	if ns.RefreshOptions then ns.RefreshOptions() end
	return true
end

function M.Debug(savedDB)
	ns.Msg(("state: %s | hide: %s | attach: %s | match width: %s"):format(
		state, tostring(savedDB.hide), tostring(savedDB.attach), tostring(savedDB.matchWidth)))
	if bar then
		local p = bar:GetParent()
		ns.Msg(("parent: %s | scale: %.2f (default %.2f) | size: %.0f x %.0f | horizontal: %s | edit mode open: %s"):format(
			p == hiddenParent and "(hidden)" or (p and p:GetName() or "?"), bar:GetScale(), default.scale or 0,
			bar:GetWidth(), bar:GetHeight(), tostring(bar.IsHorizontal and bar:IsHorizontal()), tostring(EditModeOpen())))
		local d = default.points[1]
		if d then
			ns.Msg(("default anchor: %s %s %s %.0f %.0f"):format(tostring(d[1]),
				d[2] and d[2].GetName and d[2]:GetName() or tostring(d[2]), tostring(d[3]), d[4] or 0, d[5] or 0))
		end
	else
		ns.Msg("BagsBar not found")
	end
end

ns.RegisterModule(M)
