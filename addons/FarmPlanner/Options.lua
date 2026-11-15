local ADDON_NAME, ns = ...

-- The options panel (Esc > Options > AddOns > FarmPlanner, or /farm options), the
-- minimap button and the addon compartment entry.
local O = {}
ns.Options = O

local ICON = "Interface\\Icons\\INV_Misc_Map_01"
local category

---------------------------------------------------------------------------
-- Actions shared by the panel, the minimap button and the compartment
---------------------------------------------------------------------------
local function OpenMenu(owner)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("FarmPlanner")
		root:CreateButton("Mob & Drop Database", function() ns.Browser.Toggle() end)
		root:CreateButton("Farm Plan on the Map", function() ns.SafeCall("open map", ns.MapPanel.Open) end)
		root:CreateButton("Planner", function() ns.UI.Toggle() end)
		root:CreateDivider()
		root:CreateButton("Options", function() O.Open() end)
	end)
end

function O.Open()
	if category and Settings and Settings.OpenToCategory then
		Settings.OpenToCategory(category:GetID())
	end
end

---------------------------------------------------------------------------
-- Minimap button (the round addon button look: tracking border, dark background)
---------------------------------------------------------------------------
local button

local function PlaceButton()
	local angle = math.rad(ns.db.minimapAngle or 200)
	local radius = (Minimap:GetWidth() / 2) + 5
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function BuildButton()
	button = CreateFrame("Button", "FarmPlannerMinimapButton", Minimap)
	button:SetSize(31, 31)
	button:SetFrameStrata("MEDIUM")
	button:SetFrameLevel(8)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:RegisterForDrag("LeftButton")
	button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local bg = button:CreateTexture(nil, "BACKGROUND")
	bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	bg:SetSize(24, 24)
	bg:SetPoint("CENTER", button, "TOPLEFT", 15.5, -14.5)  -- the ring's circle center
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetTexture(ICON)
	icon:SetSize(18, 18)
	icon:SetPoint("CENTER", button, "TOPLEFT", 15.5, -14.5)
	local mask = button:CreateMaskTexture()
	mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(icon)
	icon:AddMaskTexture(mask)
	local border = button:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetSize(53, 53)
	border:SetPoint("TOPLEFT")

	button:SetScript("OnClick", function(self, mouse)
		if mouse == "RightButton" then OpenMenu(self) else ns.Browser.Toggle() end
	end)
	button:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local cx, cy = GetCursorPosition()
			local scale = Minimap:GetEffectiveScale()
			ns.db.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
			PlaceButton()
		end)
	end)
	button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip_SetTitle(GameTooltip, "FarmPlanner")
		GameTooltip_AddInstructionLine(GameTooltip, "Click: Mob & Drop Database")
		GameTooltip_AddInstructionLine(GameTooltip, "Right-click: menu.  Drag: move")
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	PlaceButton()
end

function O.UpdateMinimapButton()
	if ns.db.minimapButton then
		if not button then BuildButton() end
		button:Show()
	elseif button then
		button:Hide()
	end
end

---------------------------------------------------------------------------
-- Options panel
---------------------------------------------------------------------------
local LEVEL_CHOICES = { 0, 2, 4, 6, 10 }

local function BuildPanel()
	local panel = CreateFrame("Frame")
	panel.name = "FarmPlanner"

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("FarmPlanner")
	local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
	sub:SetText("Where to farm a recipe's materials, plans with a route, and a database of mobs and their drops.")

	local y = -64
	local function Section(text)
		local t = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
		t:SetPoint("TOPLEFT", 16, y)
		t:SetText(text)
		y = y - 22
	end
	local function Check(key, text, tip, onChange)
		local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
		cb:SetPoint("TOPLEFT", 20, y)
		local label = cb.Text or cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		if not cb.Text then label:SetPoint("LEFT", cb, "RIGHT", 2, 0) end
		label:SetText(text)
		cb:SetScript("OnShow", function(self) self:SetChecked(ns.db[key]) end)
		cb:SetScript("OnClick", function(self)
			ns.db[key] = self:GetChecked() and true or false
			if onChange then ns.SafeCall("option " .. key, onChange) end
		end)
		if tip then
			cb:SetScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip_SetTitle(GameTooltip, text)
				GameTooltip_AddNormalLine(GameTooltip, tip, true)
				GameTooltip:Show()
			end)
			cb:SetScript("OnLeave", GameTooltip_Hide)
		end
		y = y - 28
		return cb
	end
	local function Replan()
		ns.Plans.ClearCache()
		ns.Plans.Changed()
		ns.UI.Refresh()
	end

	Section("Planning")
	Check("includeElites", "Include elite and rare mobs", "Rank zones with elite, rare and boss mobs too. They get a skull in the lists.", Replan)
	Check("expandCrafts", "Break crafted reagents into base reagents", "Bolt of Silk Cloth becomes 4 Silk Cloth, bars become ore.", Replan)
	local levels = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
	levels:SetPoint("TOPLEFT", 26, y - 2)
	levels:SetWidth(200)
	levels:SetupMenu(function(_, root)
		for _, n in ipairs(LEVEL_CHOICES) do
			root:CreateRadio(n == 0 and "Mobs up to my level" or ("Mobs up to my level +" .. n),
				function() return ns.db.levelsAbove == n end,
				function()
					ns.db.levelsAbove = n
					Replan()
				end)
		end
	end)
	y = y - 36

	Section("World map")
	Check("mapTab", "Farm Plan tab next to the quest log", "Needs a /reload to add or remove the tab.")
	Check("showRouteOnMap", "Draw the route on the map", "The path from you through the steps, and the numbered steps.",
		function() ns.MapOverlay.Refresh() end)
	Check("showFarmAreas", "Show farm areas on the map", "Every farm step's spawns as a red area, the selected step strongest.",
		function() ns.MapOverlay.Refresh() end)
	Check("minimapSpawns", "Show farm spawns on the minimap", "Red dots for the route's farm spawns near you.",
		function() ns.MapOverlay.Refresh() end)

	Section("Objective tracker")
	Check("useTracker", "Show tracked plans under Farm Plans", "Turning this off needs a /reload to remove the section.",
		function() if ns.db.useTracker then ns.Tracker.Init() end end)

	Section("Mobs in the world")
	Check("markPlates", "Mark mobs that drop what your plans need", "A small icon of the item next to their nameplate.",
		function() ns.Markers.Rebuild() end)
	Check("planTooltips", "Plan drops in mob tooltips", "\"Silk Cloth 18%  ·  need 20\" on mobs that drop it.",
		function() ns.Markers.Rebuild() end)
	Check("dropTooltips", "A mob's best drops in its tooltip", "Its three most likely drops, for any mob.")
	Check("targetMenu", "Show Drops in the target's portrait menu", "Right-click your target's portrait: Show Drops opens the database.")

	Section("Buttons")
	Check("minimapButton", "Minimap button", "Click: database.  Right-click: menu.  Drag to move it.", O.UpdateMinimapButton)

	local x = 20
	y = y - 6
	for _, def in ipairs({
		{ "Mob & Drop Database", function() ns.Browser.Toggle() end },
		{ "Farm Plan on Map", function() ns.SafeCall("open map", ns.MapPanel.Open) end },
		{ "Recalculate Routes", function() SlashCmdList.FARMPLANNER("route") end },
	}) do
		local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
		b:SetText(def[1])
		b:SetSize(b:GetTextWidth() + 30, 22)
		b:SetPoint("TOPLEFT", x, y)
		b:SetScript("OnClick", def[2])
		x = x + b:GetWidth() + 8
	end

	local data = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	data:SetPoint("BOTTOMLEFT", 16, 16)
	data:SetPoint("RIGHT", -16, 0)
	data:SetJustifyH("LEFT")
	local meta = ns.DropData and ns.DropData.meta or {}
	data:SetText(("Data built %s  ·  Everloot as of %s  ·  game build %s.  %s"):format(meta.generated or "?",
		meta.everlootAsOf or "?", meta.gameBuild or "?", meta.credit or ""))

	if Settings and Settings.RegisterCanvasLayoutCategory then
		category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
		Settings.RegisterAddOnCategory(category)
	end
end

function O.Init()
	ns.SafeCall("options panel", BuildPanel)
	O.UpdateMinimapButton()
	local compartment = rawget(_G, "AddonCompartmentFrame")
	if compartment and compartment.RegisterAddon then
		compartment:RegisterAddon({
			text = ADDON_NAME,
			icon = ICON,
			notCheckable = true,
			func = function(_, _, _, _, mouse)
				if mouse == "RightButton" then O.Open() else ns.Browser.Toggle() end
			end,
		})
	end
end
