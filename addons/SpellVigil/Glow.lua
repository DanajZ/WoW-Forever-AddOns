local _, ns = ...

---------------------------------------------------------------------------
-- Reminder glow on an action button
---------------------------------------------------------------------------
-- Built from Blizzard's AutoCastOverlayTemplate (the marching "ants" pet
-- buttons show while autocast is on), so it has the same art, mask and
-- proportions as the stock UI. To tell it apart from pet autocast it is:
--   * tinted (class color by default) instead of gold,
--   * spinning clockwise and a little faster (pet ants spin counter-clockwise, 4 s),
--   * with corner brackets that pulse slowly.
-- The overlay is a plain child frame: showing/hiding it is allowed in combat
-- even though the action button itself is secure.

local ANTS_ATLAS = "UI-HUD-ActionBar-PetAutoCast-Ants"
local MASK_ATLAS = "UI-HUD-ActionBar-PetAutoCast-Mask"
local CORNERS_ATLAS = "UI-HUD-ActionBar-PetAutoCast-Corners"
local SPIN_SECONDS = 3
local PULSE_SECONDS = 0.9
local PULSE_MIN_ALPHA = 0.35

local overlays = {} -- [button] = overlay frame
ns.overlays = overlays

local GOLD = { r = 1, g = 1, b = 1 } -- untinted atlas (its own gold)

-- Color the reminder art should use right now.
local function CurrentColor()
	local db = ns.db
	local mode = db and db.colorMode or "class"
	if mode == "gold" then return GOLD, false end
	if mode == "custom" and db.color then return db.color, true end
	local _, class = UnitClass("player")
	local c = class and (C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(class)
		or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]))
	if c then return c, true end
	return GOLD, false
end

local function ApplyColor(o)
	local c, tint = CurrentColor()
	for _, tex in ipairs({ o.Shine, o.Corners }) do
		if tex then
			-- The ants are gold; desaturate first so the tint comes out as the real color.
			tex:SetDesaturated(tint)
			tex:SetVertexColor(c.r, c.g, c.b)
		end
	end
end

-- Fallback if the template is missing on some client: same atlases, no mask wrap modes.
local function BuildManually(button)
	local o = CreateFrame("Frame", nil, button)
	local shine = o:CreateTexture(nil, "OVERLAY", nil, 0)
	shine:SetAtlas(ANTS_ATLAS, false)
	shine:SetPoint("TOPLEFT", -5, 5)
	shine:SetPoint("BOTTOMRIGHT", 5, -5)
	local mask = o:CreateMaskTexture(nil, "OVERLAY")
	mask:SetAtlas(MASK_ATLAS, false)
	mask:SetPoint("TOPLEFT", 4, -4)
	mask:SetPoint("BOTTOMRIGHT", -4, 4)
	shine:AddMaskTexture(mask)
	local corners = o:CreateTexture(nil, "OVERLAY", nil, 1)
	corners:SetAtlas(CORNERS_ATLAS, false)
	corners:SetAllPoints()
	o.Shine, o.Mask, o.Corners = shine, mask, corners
	return o
end

local function CreateOverlay(button)
	local ok, o = pcall(CreateFrame, "Frame", nil, button, "AutoCastOverlayTemplate")
	if not ok or not o or not o.Shine then
		if not ok then ns.SetError("overlay template", o) end
		o = BuildManually(button)
	end
	o:ClearAllPoints()
	o:SetAllPoints(button)
	o:SetFrameLevel(button:GetFrameLevel() + 3)
	-- The template's OnShow/OnHide would toggle its own animation; we drive ours.
	o:SetScript("OnShow", nil)
	o:SetScript("OnHide", nil)

	-- Spin: replace the template's counter-clockwise rotation with our own clockwise one.
	if o.Shine.Anim then o.Shine.Anim:Stop() end
	local spin = o.Shine:CreateAnimationGroup()
	spin:SetLooping("REPEAT")
	local rot = spin:CreateAnimation("Rotation")
	rot:SetDegrees(360)
	rot:SetDuration(SPIN_SECONDS)
	rot:SetOrigin("CENTER", 0, 0)
	o.spin = spin

	local pulse = o.Corners:CreateAnimationGroup()
	pulse:SetLooping("BOUNCE")
	local fade = pulse:CreateAnimation("Alpha")
	fade:SetFromAlpha(1)
	fade:SetToAlpha(PULSE_MIN_ALPHA)
	fade:SetDuration(PULSE_SECONDS)
	fade:SetSmoothing("IN_OUT")
	o.pulse = pulse

	o.Shine:Show()
	o.Corners:Show()
	o:Hide()
	o:HookScript("OnShow", function(self)
		self.spin:Play()
		self.pulse:Play()
	end)
	o:HookScript("OnHide", function(self)
		self.spin:Stop()
		self.pulse:Stop()
	end)
	ApplyColor(o)
	return o
end

function ns.SetGlow(button, on)
	local o = overlays[button]
	if not on then
		if o and o:IsShown() then o:Hide() end
		return
	end
	if not o then
		o = CreateOverlay(button)
		overlays[button] = o
	end
	if not o:IsShown() then o:Show() end
end

function ns.RecolorGlows()
	for _, o in pairs(overlays) do ApplyColor(o) end
end

function ns.CurrentGlowColor()
	return (CurrentColor())
end
