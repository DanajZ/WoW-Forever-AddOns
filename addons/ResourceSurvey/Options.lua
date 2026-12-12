local _, ns = ...

-- The options panel (Esc > Options > AddOns > ResourceSurvey, or /survey options).
local O = {}
ns.Options = O

local category

---------------------------------------------------------------------------
-- Actions
---------------------------------------------------------------------------
function O.Open()
	if category and Settings and Settings.OpenToCategory then
		Settings.OpenToCategory(category:GetID())
	end
end

---------------------------------------------------------------------------
-- Options panel
---------------------------------------------------------------------------
local LEVEL_CHOICES = { 0, 2, 4, 6, 10 }

local function BuildPanel()
	local panel = CreateFrame("Frame")
	panel.name = "Resource Survey"

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("Resource Survey")
	local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
	sub:SetText("Where to farm a recipe's materials, and plans with a route. Mobs, items and drops: World Gazetteer.")

	-- Checkboxes read their saved value here: when created, and each time the panel shows. A
	-- checkbox's own OnShow doesn't fire reliably inside the Settings window on this client.
	local refreshers = {}
	local function RefreshAll()
		for _, f in ipairs(refreshers) do f() end
	end
	panel:SetScript("OnShow", RefreshAll)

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
		local function Refresh() cb:SetChecked(ns.db[key] and true or false) end
		refreshers[#refreshers + 1] = Refresh
		cb:SetScript("OnShow", Refresh)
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
	Check("professionButton", "Farm Reagents button in the profession window", "Plans the recipe you have open. /survey recipe does the same without the button.",
		function() ns.UpdateProfessionButton() end)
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
	Check("mapTab", "Resource Survey tab next to the quest log", "Needs a /reload to add or remove the tab.")
	Check("showRouteOnMap", "Draw the route on the map", "The path from you through the steps, and the numbered steps.",
		function() ns.MapOverlay.Refresh() end)
	Check("showFarmAreas", "Show farm areas on the map", "Every farm step's spawns as a red area, the selected step strongest.",
		function() ns.MapOverlay.Refresh() end)
	Check("minimapSpawns", "Show farm spawns on the minimap", "Red dots for the route's farm spawns near you. Also in the minimap's tracking menu.",
		function() ns.MapOverlay.Refresh() end)
	Check("minimapStep", "Show the next step on the minimap", "The route's next step as its numbered marker, held on the minimap's edge while it's farther away. Also in the minimap's tracking menu.",
		function() ns.MapOverlay.Refresh() end)

	Section("Tracker")
	Check("showTracker", "Show the tracker", "Your tracked plans' next steps and how many of each item you still need, on screen and styled like the quest tracker. Click a step for a waypoint. Also /survey tracker.",
		function() ns.Tracker.Refresh() end)
	Check("trackerAttach", "Attach it below the quest tracker", "Sits right under Blizzard's quest tracker (and Quest Cartography's route tracker) and moves down as they grow. Off: drag its header to move it.",
		function() ns.Tracker.SetAttached(ns.db.trackerAttach) end)

	Section("Mobs in the world")
	Check("markPlates", "Mark mobs that drop what your plans need", "A small icon of the item next to their nameplate.",
		function() ns.Markers.Rebuild() end)
	Check("planTooltips", "Plan drops in mob tooltips", "\"Silk Cloth 18%  ·  need 20\" on mobs that drop it.",
		function() ns.Markers.Rebuild() end)

	local note = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	note:SetPoint("TOPLEFT", 24, y)
	note:SetText("A mob's best drops in tooltips, Show in World Gazetteer and the minimap button: World Gazetteer's options.")
	y = y - 24

	local x = 20
	y = y - 6
	for _, def in ipairs({
		{ "Open World Gazetteer", function() WorldGazetteer.Toggle() end },
		{ "Show Plan on Map", function() ns.SafeCall("open map", ns.MapPanel.Open) end },
		{ "Recalculate Routes", function() SlashCmdList.RESOURCESURVEY("route") end },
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

	RefreshAll()
	if Settings and Settings.RegisterCanvasLayoutCategory then
		category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
		Settings.RegisterAddOnCategory(category)
	end
end

function O.Init()
	ns.SafeCall("options panel", BuildPanel)
end
