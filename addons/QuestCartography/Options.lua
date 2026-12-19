local _, ns = ...

-- The options panel (Esc > Options > AddOns > QuestCartography, or /qcart options)
local O = {}
ns.Options = O

local category

function O.Open()
	if category and Settings and Settings.OpenToCategory then
		Settings.OpenToCategory(category:GetID())
	end
end

local SPEEDS = {
	{ 0, "By level (on foot, a mount from 40)" },
	{ 7, "On foot (7 yards/s)" },
	{ 11.2, "60% mount (11.2 yards/s)" },
	{ 14, "100% mount (14 yards/s)" },
}

local MAP_STEPS = { 0, 3, 5, 10, 20 }
local CONTENT_W = 620 -- width of the scrolling part of the panel

local function Rebuild()
	ns.Travel.Reset()
	if ns.Enabled() and ns.Plan.HasQuests() then ns.SafeCall("route", ns.Plan.Build) end
end

local function BuildPanel()
	local panel = CreateFrame("Frame")
	panel.name = "Quest Cartography"

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("Quest Cartography")
	local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
	sub:SetText("The fastest route through any quests: pickups, objectives and turn-ins, with flight paths, boats and zeppelins.")

	-- Checkboxes read their saved value here: when created, and each time the panel shows. A
	-- checkbox's own OnShow doesn't fire reliably inside the Settings window on this client.
	local refreshers = {}
	local function RefreshAll()
		for _, f in ipairs(refreshers) do f() end
	end
	panel:SetScript("OnShow", RefreshAll)

	-- Everything below the title scrolls: the list is taller than the Settings window.
	-- ScrollFrameTemplate has the thin MinimalScrollBar that Settings uses.
	local ok, scroll = pcall(CreateFrame, "ScrollFrame", nil, panel, "ScrollFrameTemplate")
	local barShift = 0
	if not (ok and scroll) then
		scroll, barShift = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate"), -8
	end
	scroll:SetPoint("TOPLEFT", 0, -56)
	scroll:SetPoint("BOTTOMRIGHT", -24 + barShift, 8)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(CONTENT_W, 100)
	scroll:SetScrollChild(content)

	local y = -4
	local function Section(text)
		local t = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
		t:SetPoint("TOPLEFT", 16, y)
		t:SetText(text)
		y = y - 22
	end
	local function Check(key, text, tip, onChange, indent)
		local cb = CreateFrame("CheckButton", nil, content, "UICheckButtonTemplate")
		cb:SetPoint("TOPLEFT", indent or 20, y)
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
	local function Redraw() ns.Changed() end

	local enable = CreateFrame("CheckButton", nil, content, "UICheckButtonTemplate")
	enable:SetPoint("TOPLEFT", 16, y)
	local enableLabel = enable.Text or enable:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	if not enable.Text then enableLabel:SetPoint("LEFT", enable, "RIGHT", 2, 0) end
	enableLabel:SetText("Enable Quest Cartography")
	local function RefreshEnable() enable:SetChecked(ns.db.enabled and true or false) end
	refreshers[#refreshers + 1] = RefreshEnable
	enable:SetScript("OnShow", RefreshEnable)
	enable:SetScript("OnClick", function(self) ns.SetEnabled(self:GetChecked()) end)
	y = y - 36

	Section("Route")
	Check("useFlights", "Use flight paths", "Fly between the flight points you know when that's faster than riding.", Rebuild)
	Check("allFlightPaths", "Plan as if every flight path were known", "For planning ahead: use every flight point of your faction, even ones you haven't discovered.", Rebuild, 40)
	Check("recordPaths", "Record the roads you walk", "Learn where you run and ride on the ground (not flying, swimming, falling or on a flight path), to check and extend the built-in roads. Only counts per 30-yard square are kept, in your saved variables. /qcart paths lists what it learned.", ns.Recorder.Refresh)
	Check("useLearnedRoads", "Plan along the roads you walked", "Route along the roads you have walked or ridden at least twice (see \"Record the roads you walk\") instead of straight lines, in places the built-in roads don't cover. The route is planned again when you change this.", Rebuild)
	Check("learnedSpeeds", "Use your own average speeds", "Plan with how fast this character really goes: on foot, mounted and on flight paths, as a running average that follows a mount upgrade or a flight speed talent. Until enough has been seen the built-in speeds are used. /qcart paths shows them.", function() ns.Recorder.Refresh() Rebuild() end)
	Check("useTransports", "Use boats, zeppelins and the tram", "Cross to other continents and islands by boat, zeppelin or the Deeprun Tram.", Rebuild)
	Check("autoPrereqs", "Add the quests a quest needs first", "Adding a quest also adds earlier quests of its chain you haven't done.")
	Check("skipDungeons", "Leave out dungeon and raid quests", "Keep them in your list (marked as left out) but don't route them, for when you're questing solo. Otherwise what has to be done inside a dungeon is one step at its entrance.", Rebuild)
	Check("bankItems", "Take quest items from your bank", "When your bank holds items a quest asks for, the route stops at a banker to take them out, instead of gathering them again. The bank is read each time you open it.", Rebuild)
	Check("dungeonsLast", "Dungeon runs at the end", "Do all the questing outside first and save the dungeon runs, with their turn-ins and follow-up quests, for the end of the route, so you can find a group for them in one go. Quests are still picked up along the way. This can add a lot of travel when a dungeon quest sends you far away before the next run (a turn-in in Orgrimmar that unlocks another quest in the same dungeon).", Rebuild)
	local speed = CreateFrame("DropdownButton", nil, content, "WowStyle1DropdownTemplate")
	speed:SetPoint("TOPLEFT", 26, y - 2)
	speed:SetWidth(260)
	speed:SetupMenu(function(_, root)
		root:CreateTitle("Travel speed on the ground")
		for _, s in ipairs(SPEEDS) do
			root:CreateRadio(s[2], function() return (ns.db.travelSpeed or 0) == s[1] end,
				function()
					ns.db.travelSpeed = s[1]
					Rebuild()
				end)
		end
	end)
	y = y - 38

	Section("Showing the route")
	Check("showTracker", "Route tracker", "The next steps on screen, styled like the quest tracker. Drag its header to move it.", Redraw)
	Check("trackerAttach", "Attach it below the quest tracker", "The route tracker sits right under Blizzard's quest tracker and moves down as that grows, so they never overlap. Also in the route tracker's right-click menu.",
		function() ns.Tracker.SetAttached(ns.db.trackerAttach) end, 40)
	Check("showMapRoute", "Route on the world map", "The line from you to your current step, bending through flight points and docks, with numbered steps.", Redraw)
	local mapSteps = CreateFrame("DropdownButton", nil, content, "WowStyle1DropdownTemplate")
	mapSteps:SetPoint("TOPLEFT", 46, y - 2)
	mapSteps:SetWidth(240)
	mapSteps:SetupMenu(function(_, root)
		root:CreateTitle("Steps on the world map")
		for _, n in ipairs(MAP_STEPS) do
			root:CreateRadio(n == 0 and "All steps" or ("Next " .. n .. " steps"), function() return (ns.db.mapSteps or 0) == n end,
				function()
					ns.db.mapSteps = n
					Redraw()
				end)
		end
	end)
	y = y - 38
	Check("showMapAreas", "Current step's area on the world map", "Where the mobs or items of the current step spawn, in gold.", Redraw)
	Check("minimapStep", "Next step on the minimap", "Its numbered marker, held on the minimap's edge while it's farther away.", Redraw)
	Check("minimapDots", "Current step's spawns on the minimap", "Gold dots where its mobs or items are.", Redraw)
	Check("minimapRoute", "Route line on the minimap", "The line from you to your current step, as on the world map, bending through flight points, docks and zone crossings.", Redraw)
	Check("dbButtons", "Buttons on World Gazetteer pages", "Add to Quest Route on quest pages, Add Its Quests on quest givers.")
	Check("questMenus", "Right-click a quest to add or remove it", "Add to Quest Route (or Remove from Quest Route, when it's already in) in the menu you get by right-clicking a quest in the quest log or the quest tracker.")

	local x = 20
	y = y - 6
	for _, def in ipairs({
		{ "Quest Route", function() ns.Window.Show() end },
		{ "Import Quest Log", function() SlashCmdList.QUESTCARTOGRAPHY("import") end },
		{ "Recalculate Route", function() SlashCmdList.QUESTCARTOGRAPHY("route") end },
	}) do
		local b = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
		b:SetText(def[1])
		b:SetSize(b:GetTextWidth() + 30, 22)
		b:SetPoint("TOPLEFT", x, y)
		b:SetScript("OnClick", def[2])
		x = x + b:GetWidth() + 8
	end
	content:SetHeight(-y + 22 + 16)

	RefreshAll()
	if Settings and Settings.RegisterCanvasLayoutCategory then
		category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
		Settings.RegisterAddOnCategory(category)
	end
end

function O.Init()
	ns.SafeCall("options panel", BuildPanel)
end
