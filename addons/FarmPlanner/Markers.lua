local _, ns = ...

-- Mobs in the world:
--   * a marker on the nameplate of mobs that drop something a tracked plan still needs
--     (the item's icon, left of the health bar; ForeverUI's quest mob icons use the space above)
--   * tooltip lines: what it drops for your plans, and optionally its best drops
--   * "Show Drops" in the target and focus portrait menus, opening the database
-- Nameplates are restricted on Forever: anchoring to them works, measuring them doesn't,
-- so nothing here measures a plate, and plate access is wrapped in pcall.
local M = {}
ns.Markers = M
local S, PL, DB = ns.Sources, ns.Plans, ns.DB

local BADGE_GAP = 8    -- room between the health bar and the marker (Blizzard's level badge uses 5)
local BADGE_INSET = 4  -- bevel left showing on each side of the (square) item icon
local TOP_DROPS = 3          -- best drops listed in a mob's tooltip
local TOP_DROP_MIN = 0.05    -- ... when at least this likely

local needed = {}            -- [npcID] = { { itemID, rate, short } } for tracked plans
local markers = {}           -- [plate] = marker frame

---------------------------------------------------------------------------
-- What tracked plans still need, by NPC
---------------------------------------------------------------------------
function M.Rebuild()
	wipe(needed)
	if ns.db.markPlates or ns.db.planTooltips then
		for _, plan in ipairs(PL.Tracked()) do
			for _, e in ipairs(PL.Needs(plan)) do
				local sources = S.ItemSources(e.itemID)
				local prior = S.ItemPrior(sources)
				for _, src in ipairs(sources) do
					if src.kind == "k" or src.kind == "s" then
						local rate = S.Rate(src, prior)
						needed[src.id] = needed[src.id] or {}
						tinsert(needed[src.id], { itemID = e.itemID, rate = rate, short = e.short, skin = src.kind == "s" })
					end
				end
			end
		end
		for _, list in pairs(needed) do
			table.sort(list, function(a, b) return a.rate > b.rate end)
		end
	end
	M.RefreshPlates()
end

---------------------------------------------------------------------------
-- Nameplates
---------------------------------------------------------------------------
local function Marker(plate)
	local m = markers[plate]
	if not m then
		-- the nameplate's own level badge (NameplateLevelFrame, Camelot), mirrored on the left:
		-- the solid badge art with the item's icon inset in it
		m = CreateFrame("Frame", nil, plate)
		m:SetFrameStrata("HIGH")
		m.Badge = m:CreateTexture(nil, "BACKGROUND")
		m.Badge:SetAtlas("ui-hud-nameplates-levelindicator")
		m.Badge:SetAllPoints()
		-- square and centered: the badge is taller than it is wide, so insetting every side
		-- would squash the icon; its size comes from the badge's width (UpdatePlate)
		m.Icon = m:CreateTexture(nil, "ARTWORK")
		m.Icon:SetPoint("CENTER")
		m.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		markers[plate] = m
	end
	return m
end

-- The health bar, which Blizzard's level badge is anchored to
local function PlateAnchor(plate)
	local uf = plate.UnitFrame
	if uf then
		local container = uf.HealthBarsContainer
		if type(container) == "table" and type(container.healthBar) == "table" then return container.healthBar end
		for _, key in ipairs({ "HealthBarsContainer", "healthBar", "healthbar", "name" }) do
			if type(uf[key]) == "table" then return uf[key] end
		end
	end
	return plate
end

-- The level badge's width at the current nameplate size (Blizzard_NamePlates sets it)
local function BadgeWidth()
	local options = rawget(_G, "NamePlateSetupOptions")
	return (options and options.levelIconWidth or 15) + 4
end

local function UpdatePlate(unit)
	local plate = C_NamePlate.GetNamePlateForUnit(unit)
	if not plate then return end
	local list = ns.db.markPlates and needed[DB.UnitNpcID(unit)]
	local m = markers[plate]
	if not list then
		if m then m:Hide() end
		return
	end
	m = Marker(plate)
	m.Icon:SetTexture(C_Item.GetItemIconByID(list[1].itemID))
	-- the level badge's spot mirrored: same vertical extent (+3 / -2 around the bar),
	-- on the left with some room
	local bar = PlateAnchor(plate)
	m:ClearAllPoints()
	local width = BadgeWidth()
	m:SetWidth(width)
	local icon = width - 2 * BADGE_INSET
	m.Icon:SetSize(icon, icon)
	m:SetPoint("TOPRIGHT", bar, "TOPLEFT", -BADGE_GAP, 3)
	m:SetPoint("BOTTOMRIGHT", bar, "BOTTOMLEFT", -BADGE_GAP, -2)
	m:Show()
end

function M.RefreshPlates()
	if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
	for _, m in pairs(markers) do m:Hide() end
	for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
		local unit = plate.namePlateUnitToken
		if unit then pcall(UpdatePlate, unit) end
	end
end

---------------------------------------------------------------------------
-- Tooltips
---------------------------------------------------------------------------
local function Pct(rate)
	local pct = rate * 100
	return pct >= 10 and ("%.0f%%"):format(pct) or ("%.1f%%"):format(pct)
end

local function OnUnitTooltip(tooltip)
	if tooltip ~= GameTooltip then return end
	local _, unit = tooltip:GetUnit()
	local id = unit and DB.UnitNpcID(unit)
	if not id then return end
	local list = ns.db.planTooltips and needed[id]
	if list then
		for i = 1, math.min(3, #list) do
			local n = list[i]
			GameTooltip_AddColoredLine(tooltip, ("|T%s:0|t %s %s  ·  need %d%s"):format(C_Item.GetItemIconByID(n.itemID),
				DB.ItemName(n.itemID), Pct(n.rate), n.short, n.skin and "  (skinning)" or ""), NORMAL_FONT_COLOR)
		end
	end
	if ns.db.dropTooltips then
		local npc = DB.Npc(id)
		local parts = {}
		for _, d in ipairs(npc and npc.drops or {}) do
			if #parts >= TOP_DROPS or d.chance < TOP_DROP_MIN then break end
			if d.kind == "k" and not d.quest then
				parts[#parts + 1] = DB.ItemName(d.itemID) .. " " .. Pct(d.chance)
			end
		end
		if #parts > 0 then GameTooltip_AddColoredLine(tooltip, "Drops: " .. table.concat(parts, ", "), GRAY_FONT_COLOR, true) end
	end
end

---------------------------------------------------------------------------
-- Target and focus portrait menus
---------------------------------------------------------------------------
local function AddShowDrops(_, root, contextData)
	if not ns.db.targetMenu then return end
	local unit = contextData and contextData.unit or "target"
	local id = DB.UnitNpcID(unit)
	if not id then return end
	root:CreateDivider()
	root:CreateTitle("FarmPlanner")
	root:CreateButton("Show Drops", function() ns.Browser.OpenNpc(id) end)
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------
function M.Init()
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip)
			ns.SafeCall("tooltip", OnUnitTooltip, tooltip)
		end)
	else
		GameTooltip:HookScript("OnTooltipSetUnit", function(tooltip) ns.SafeCall("tooltip", OnUnitTooltip, tooltip) end)
	end
	if Menu and Menu.ModifyMenu then
		Menu.ModifyMenu("MENU_UNIT_TARGET", AddShowDrops)
		Menu.ModifyMenu("MENU_UNIT_FOCUS", AddShowDrops)
	else
		ns.Log("Menu.ModifyMenu missing: no Show Drops in the target menu")
	end

	local f = CreateFrame("Frame")
	f:RegisterEvent("NAME_PLATE_UNIT_ADDED")
	f:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
	f:RegisterEvent("BAG_UPDATE_DELAYED")
	local pending
	f:SetScript("OnEvent", function(_, event, unit)
		if event == "NAME_PLATE_UNIT_ADDED" then
			ns.SafeCall("nameplate", UpdatePlate, unit)
		elseif event == "NAME_PLATE_UNIT_REMOVED" then
			local plate = C_NamePlate.GetNamePlateForUnit(unit)
			if plate and markers[plate] then markers[plate]:Hide() end
		elseif not pending then
			-- what's still needed changes as you loot
			pending = true
			C_Timer.After(1, function()
				pending = false
				ns.SafeCall("markers", M.Rebuild)
			end)
		end
	end)
	M.Rebuild()
end

function M.Status()
	local n = 0
	for _ in pairs(needed) do n = n + 1 end
	return n .. " mobs drop something your tracked plans need"
end
