local _, ns = ...

-- Draws the selected plan on the world map, on whatever map is open (zone or continent):
--   the route as a flight-path line from you through the steps still to do,
--   each step as a numbered POI button like Blizzard's quest POIs (click: select + waypoint),
--   and farm areas: the selected step's (or a previewed mob's) spawns as a filled area with
--   an edge, like Blizzard's quest areas but red, so a farm spot never reads as a quest.
-- Everything is placed in world coordinates and projected onto the open map, so a route
-- across zones reads the same on the continent map.
local MO = {}
ns.MapOverlay = MO
local S, PL = ns.Sources, ns.Plans

local LINE_PX = 18          -- route line thickness on screen
local POI = 20              -- POI button size (Blizzard's quest POIs are 20, art 32)
local POI_ART = 32
local DONE_ALPHA = 0.5
local AREA_RADIUS = 0.016   -- farm area around each spawn, as a share of the map's width
local AREA_CELL = AREA_RADIUS / 4
local AREA_COLOR = { r = 0.9, g = 0.22, b = 0.12 }
local AREA_FILL_ALPHA = 0.32
local AREA_EDGE_ALPHA = 0.85

local POI_SHEET = "Interface\\WorldMap\\UI-QuestPoi-NumberIcons"
local POI_NORMAL = { 0.875, 1, 0.375, 0.5 }      -- dark disc (QuestUtils ApplyStandardTexturesToPOI)
local POI_SELECTED = { 0.500, 0.625, 0.375, 0.5 } -- yellow disc
local POI_HIGHLIGHT = { 0.625, 0.750, 0.875, 1 }

-- Not a map data provider (one added from addon code makes Blizzard's map code run ours on every
-- refresh, and its waypoint pin then can't be shift-clicked to copy /way): "provider" only hands out
-- the world map, and the map is watched with hooksecurefunc / HookScript, which never taint it.
local provider
local layer                 -- a frame above the map tiles for lines and areas
local lines, markers, cells = {}, {}, {}
local usedLines, usedMarkers, usedCells = 0, 0, 0
local areasHidden           -- the route's farm areas hidden for now (Clear map marks), until shown again
local preview               -- { area, uiMap, points, label }: one mob's or zone's spawns, from the planner or database

---------------------------------------------------------------------------
-- Projection onto the open map
---------------------------------------------------------------------------
local function Project(mapID, uiMap, x, y)
	if not (x and y) then return nil end
	if uiMap == mapID then return x / 100, y / 100 end
	local world = PL.World(uiMap, x, y)
	if not (world and C_Map.GetMapPosFromWorldPos) then return nil end
	local ok, _, pos = pcall(C_Map.GetMapPosFromWorldPos, world.c, CreateVector2D(world.x, world.y), mapID)
	if not (ok and pos) then return nil end
	local px, py = pos:GetXY()
	if px < -0.02 or px > 1.02 or py < -0.02 or py > 1.02 then return nil end
	return px, py
end

---------------------------------------------------------------------------
-- Canvas helpers
---------------------------------------------------------------------------
local function Canvas()
	return provider:GetMap():GetCanvas()
end

local function Scale()
	return 1 / provider:GetMap():GetCanvasScale()
end

-- A frame level from the map's own pin layering (absolute levels from 2000 up: exploration
-- overlays, fog of war, dig sites, POIs, quests...), so our art sits among Blizzard's
local function PinLevel(kind, fallback)
	local map = provider:GetMap()
	local ok, level = pcall(function()
		local manager = map.GetPinFrameLevelsManager and map:GetPinFrameLevelsManager()
		return manager and manager:GetValidFrameLevel(kind)
	end)
	return (ok and type(level) == "number") and level or fallback
end

local function Layer()
	if not layer then
		layer = CreateFrame("Frame", nil, Canvas())
		layer:SetAllPoints()
	end
	-- farm areas sit where dig sites do: above the explored-area overlays and fog of war
	layer:SetFrameLevel(PinLevel("PIN_FRAME_LEVEL_DIG_SITE", PinLevel("PIN_FRAME_LEVEL_FOG_OF_WAR", 2100) + 1))
	return layer
end

local function Place(frame, nx, ny)
	local canvas = Canvas()
	local s = frame:GetScale()
	frame:ClearAllPoints()
	frame:SetPoint("CENTER", canvas, "TOPLEFT", canvas:GetWidth() * nx / s, -canvas:GetHeight() * ny / s)
end

---------------------------------------------------------------------------
-- Route lines
---------------------------------------------------------------------------
local function AddLine(x1, y1, x2, y2)
	usedLines = usedLines + 1
	local line = lines[usedLines]
	if not line then
		line = Layer():CreateLine(nil, "OVERLAY")
		if C_Texture.GetAtlasInfo("_UI-Taxi-Line-horizontal") then
			line:SetAtlas("_UI-Taxi-Line-horizontal")
		else
			line:SetTexture("Interface\\TaxiFrame\\UI-Taxi-Line")
		end
		lines[usedLines] = line
	end
	local canvas = Canvas()
	local w, h = canvas:GetWidth(), canvas:GetHeight()
	line:SetStartPoint("TOPLEFT", canvas, w * x1, -h * y1)
	line:SetEndPoint("TOPLEFT", canvas, w * x2, -h * y2)
	line:SetThickness(LINE_PX * Scale())
	line:Show()
end

---------------------------------------------------------------------------
-- Farm areas: the union of a circle around every spawn, rasterized on a fine grid of
-- squares that touch without overlapping (an even fill), the outer squares drawn
-- stronger as the edge
---------------------------------------------------------------------------
local function AddCell(x, y, width, height, alpha)
	usedCells = usedCells + 1
	local c = cells[usedCells]
	if not c then
		c = Layer():CreateTexture(nil, "ARTWORK")
		c:SetColorTexture(AREA_COLOR.r, AREA_COLOR.g, AREA_COLOR.b, 1)
		-- exact sizes, no snapping: neighbouring cells meet without seams or overlap
		if c.SetSnapToPixelGrid then
			c:SetSnapToPixelGrid(false)
			c:SetTexelSnappingBias(0)
		end
		cells[usedCells] = c
	end
	c:SetAlpha(alpha)
	c:SetSize(width, height)
	c:ClearAllPoints()
	c:SetPoint("TOPLEFT", Canvas(), "TOPLEFT", x, -y)
	c:Show()
end

-- grid cell -> one number (offset so cells left of or above the map still work)
local function Key(ix, iy)
	return (ix + 1000) * 10000 + (iy + 1000)
end

-- strength: 1 for the area you're looking at, less for the plan's other farm steps
local function DrawArea(points, strength)
	if #points == 0 then return end
	strength = strength or 1
	local canvas = Canvas()
	local w, h = canvas:GetWidth(), canvas:GetHeight()
	local cell = w * AREA_CELL              -- canvas units
	local r = w * AREA_RADIUS
	local reach = math.ceil(r / cell)
	local filled = {}
	for _, p in ipairs(points) do
		local px, py = p[1] * w, p[2] * h
		local cx, cy = math.floor(px / cell), math.floor(py / cell)
		for ix = cx - reach, cx + reach do
			for iy = cy - reach, cy + reach do
				local dx, dy = (ix + 0.5) * cell - px, (iy + 0.5) * cell - py
				if dx * dx + dy * dy <= r * r then
					filled[Key(ix, iy)] = true
				end
			end
		end
	end
	-- Drawn as bars, not one texture per cell (thousands of textures made the map lag): each row's
	-- run of cells is one fill bar, and each run of edge cells one overlay bar on top of it. The
	-- overlay's alpha makes fill + overlay come out at the edge alpha.
	local rows = {}
	for key in pairs(filled) do
		local ix, iy = math.floor(key / 10000) - 1000, key % 10000 - 1000
		rows[iy] = rows[iy] or {}
		tinsert(rows[iy], ix)
	end
	local fill = AREA_FILL_ALPHA * strength
	local edgeAlpha = AREA_EDGE_ALPHA * strength
	local overlay = 1 - (1 - edgeAlpha) / (1 - fill)
	local function Runs(list, iy, alpha)
		local start, prev
		for _, ix in ipairs(list) do
			if start and ix ~= prev + 1 then
				AddCell(start * cell, iy * cell, (prev - start + 1) * cell, cell, alpha)
				start = nil
			end
			start = start or ix
			prev = ix
		end
		if start then AddCell(start * cell, iy * cell, (prev - start + 1) * cell, cell, alpha) end
	end
	for iy, list in pairs(rows) do
		table.sort(list)
		Runs(list, iy, fill)
		local edges = {}
		for _, ix in ipairs(list) do
			if not (filled[Key(ix - 1, iy)] and filled[Key(ix + 1, iy)] and filled[Key(ix, iy - 1)] and filled[Key(ix, iy + 1)]) then
				edges[#edges + 1] = ix
			end
		end
		Runs(edges, iy, overlay)
	end
end

---------------------------------------------------------------------------
-- Step POIs
---------------------------------------------------------------------------
local function ShowMarkerTooltip(self)
	local step = self.step
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local stop = step.stop
	GameTooltip_SetTitle(GameTooltip, ("%d. %s"):format(step.index,
		stop.kind == "buy" and ("Buy from " .. (stop.label or "vendor")) or ("Farm in " .. S.ZoneName(stop.area))))
	for _, it in ipairs(step.items) do
		local name = C_Item.GetItemNameByID(it.itemID) or ("item " .. it.itemID)
		if it.short > 0 then
			GameTooltip_AddHighlightLine(GameTooltip, ("%d more %s"):format(it.short, name))
		else
			GameTooltip_AddDisabledLine(GameTooltip, name .. ": done")
		end
	end
	if stop.kind == "farm" and stop.label then GameTooltip_AddNormalLine(GameTooltip, "Best camp: " .. stop.label) end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	GameTooltip_AddInstructionLine(GameTooltip, "Click: select this step and set a waypoint")
	GameTooltip:Show()
end

local function SheetTexture(parent, layerName, coords)
	local t = parent:CreateTexture(nil, layerName)
	t:SetTexture(POI_SHEET)
	t:SetTexCoord(unpack(coords))
	t:SetSize(POI_ART, POI_ART)
	t:SetPoint("CENTER")
	return t
end

local function AddMarker(step, nx, ny, isCurrent)
	usedMarkers = usedMarkers + 1
	local m = markers[usedMarkers]
	if not m then
		-- Blizzard's numbered quest POI: a 20x20 button, 32x32 art from the POI sheet centered on it
		m = CreateFrame("Button", nil, Canvas())
		m:SetSize(POI, POI)
		m.Disc = SheetTexture(m, "BACKGROUND", POI_NORMAL)
		m.Number = m:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		m.Number:SetPoint("CENTER", 0, 0)
		m.Done = m:CreateTexture(nil, "ARTWORK")
		m.Done:SetAtlas("ui-questtracker-tracker-check", true)
		m.Done:SetPoint("CENTER")
		local hl = SheetTexture(m, "HIGHLIGHT", POI_HIGHLIGHT)
		hl:SetBlendMode("ADD")
		m:SetScript("OnEnter", ShowMarkerTooltip)
		m:SetScript("OnLeave", GameTooltip_Hide)
		m:SetScript("OnClick", function(self) ns.MapPanel.SelectStep(self.step.index, true) end)
		markers[usedMarkers] = m
	end
	m.step = step
	-- steps sit just above area POIs (towns, flight points) and below quest POIs and the waypoint
	m:SetFrameLevel(PinLevel("PIN_FRAME_LEVEL_AREA_POI", 2500) + 1)
	m:SetScale(Scale())
	-- the step you're on uses the selected (yellow) disc with a dark number, like a tracked quest
	m.Disc:SetTexCoord(unpack(isCurrent and POI_SELECTED or POI_NORMAL))
	m.Disc:SetDesaturated(step.done)
	m.Number:SetText(tostring(step.index))
	if isCurrent then
		m.Number:SetTextColor(0, 0, 0)
	else
		m.Number:SetTextColor(1, 1, 1)
	end
	m.Number:SetShown(not step.done)
	m.Done:SetShown(step.done)
	m:SetAlpha(step.done and DONE_ALPHA or 1)
	Place(m, nx, ny)
	m:Show()
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local areaKey -- what the drawn farm areas show; they're redrawn only when this changes

local function ClearAreas()
	for i = 1, #cells do cells[i]:Hide() end
	usedCells = 0
	areaKey = nil
end

local function ClearRoute()
	for i = 1, #lines do lines[i]:Hide() end
	for i = 1, #markers do markers[i]:Hide() end
	usedLines, usedMarkers = 0, 0
end

function MO.Clear()
	ClearRoute()
	ClearAreas()
end

local function ProjectPoints(mapID, uiMap, points, out)
	for _, p in ipairs(points or {}) do
		local nx, ny = Project(mapID, uiMap, p[1], p[2])
		if nx then out[#out + 1] = { nx, ny } end
	end
	return out
end

function MO.Draw()
	if not provider then return end
	ClearRoute()
	-- each option hides only its own part: farm areas, and the route (line + numbered steps)
	local mapID = provider:GetMap():GetMapID()
	if not mapID then
		ClearAreas()
		return
	end

	local plan = ns.MapPanel.Selected()
	local state = plan and plan.route and #plan.route > 0 and PL.State(plan)
	local selected = ns.MapPanel.SelectedStep()
	if state and not (selected and state.steps[selected]) then selected = state.current end
	local showAreas = state and ns.db.showFarmAreas and not areasHidden

	-- the farm areas are costly to build (every spawn projected, then rasterized), and zooming
	-- doesn't change them (they're canvas children): rebuild only when what they show changes
	local keyParts = { mapID, math.floor(Canvas():GetWidth()), tostring(preview), tostring(showAreas) }
	if showAreas then
		keyParts[#keyParts + 1] = plan.id
		keyParts[#keyParts + 1] = selected
		for _, step in ipairs(state.steps) do keyParts[#keyParts + 1] = step.done and 1 or 0 end
	end
	local key = table.concat(keyParts, ":")
	if key ~= areaKey then
		ClearAreas()
		areaKey = key
		-- a farm area asked for from the planner
		if preview then DrawArea(ProjectPoints(mapID, preview.uiMap, preview.points, {})) end
		-- every farm step's area; the selected one strongest
		if showAreas then
			for _, step in ipairs(state.steps) do
				if step.stop.kind == "farm" and (not step.done or step.index == selected) then
					local pts = {}
					for _, mob in ipairs(step.mobs) do ProjectPoints(mapID, PL.StopMap(step.stop), mob.points, pts) end
					DrawArea(pts, step.index == selected and 1 or 0.6)
				end
			end
		end
	end
	if not state then return end

	-- the route: from you through every step not done yet
	if not ns.db.showRouteOnMap then return end
	local px, py
	local pos = C_Map.GetPlayerMapPosition(mapID, "player")
	if pos then px, py = pos:GetXY() end
	local prevX, prevY = px, py
	for _, step in ipairs(state.steps) do
		local stop = step.stop
		local nx, ny = Project(mapID, PL.StopMap(stop), stop.x, stop.y)
		step.nx, step.ny = nx, ny
		if not step.done then
			if nx and prevX then AddLine(prevX, prevY, nx, ny) end
			if nx then prevX, prevY = nx, ny end
		end
	end
	for _, step in ipairs(state.steps) do
		if step.nx then AddMarker(step, step.nx, step.ny, step.index == state.current) end
	end
end

---------------------------------------------------------------------------
-- Minimap: the same farm spawns as small red dots around you. Placed like
-- HereBeDragons-Pins does it: world distance from you, scaled by the minimap's
-- diameter in yards at its zoom level, turned with the minimap if it rotates.
---------------------------------------------------------------------------
local MINIMAP_YARDS = {
	outdoor = { [0] = 466 + 2 / 3, [1] = 400, [2] = 333 + 1 / 3, [3] = 266 + 2 / 3, [4] = 200, [5] = 133 + 1 / 3 },
	indoor = { [0] = 300, [1] = 240, [2] = 180, [3] = 120, [4] = 80, [5] = 50 },
}
local MINIMAP_DOT = 7
local MINIMAP_MAX_DOTS = 150
local MINIMAP_INTERVAL = 0.1   -- seconds between repositioning, as LibraryBooks does
local MINIMAP_POI_SCALE = 0.8   -- the step POI on the minimap, a bit smaller than on the world map
local MINIMAP_EDGE_ALPHA = 0.8  -- the step POI while it waits on the edge
local mmLayer, mmDots, mmPoints = nil, {}, {}
local mmStep                    -- { step = <route step>, world = { c, x, y } }: the next step, or nil
local mmMarker

local function MinimapLayer()
	if not mmLayer then
		mmLayer = CreateFrame("Frame", nil, Minimap)
		mmLayer:SetAllPoints()
		mmLayer:SetFrameLevel(Minimap:GetFrameLevel() + 5)
		local elapsed = 0
		mmLayer:SetScript("OnUpdate", function(_, dt)
			elapsed = elapsed + dt
			if elapsed < MINIMAP_INTERVAL then return end
			elapsed = 0
			ns.SafeCall("minimap dots", MO.UpdateMinimap)
		end)
	end
	return mmLayer
end

-- The step POI: the same numbered quest blob as on the world map (click: select + waypoint)
local function MinimapMarker()
	if not mmMarker then
		local m = CreateFrame("Button", nil, MinimapLayer())
		m:SetSize(POI, POI)
		m:SetScale(MINIMAP_POI_SCALE)
		m:SetFrameLevel(MinimapLayer():GetFrameLevel() + 2)
		m.Disc = SheetTexture(m, "BACKGROUND", POI_SELECTED)
		m.Number = m:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		m.Number:SetPoint("CENTER", 0, 0)
		m.Number:SetTextColor(0, 0, 0)
		local hl = SheetTexture(m, "HIGHLIGHT", POI_HIGHLIGHT)
		hl:SetBlendMode("ADD")
		m:SetScript("OnEnter", ShowMarkerTooltip)
		m:SetScript("OnLeave", GameTooltip_Hide)
		m:SetScript("OnClick", function(self) ns.MapPanel.SelectStep(self.step.index, true) end)
		mmMarker = m
	end
	return mmMarker
end

-- The minimap's diameter in yards. The client reports its view radius (HereBeDragons uses it too);
-- the classic zoom table is only a fallback: on Forever it was far too wide, so pins lagged behind.
local function MinimapYards()
	if C_Minimap and C_Minimap.GetViewRadius then
		local ok, r = pcall(C_Minimap.GetViewRadius)
		if ok and type(r) == "number" and r > 0 then return r * 2 end
	end
	local zoom = Minimap:GetZoom() or 0
	return (IsIndoors() and MINIMAP_YARDS.indoor or MINIMAP_YARDS.outdoor)[zoom] or 300
end

-- A minimap shape set by a minimap addon (Blizzard's own is round)
local function IsSquareMinimap()
	local shape = rawget(_G, "GetMinimapShape")
	return type(shape) == "function" and shape() == "SQUARE"
end

function MO.UpdateMinimap()
	local used = 0
	local stepShown = false
	-- Your position straight from UnitPosition, in world yards (nil inside instances), the way
	-- GiltEdge's LibraryBooks pins do it. Going through the map position (PL.PlayerWorld) rounds
	-- it to a coarse grid, which made the pins jump as you walked.
	local me
	if (#mmPoints > 0 or mmStep) and Minimap:IsVisible() then
		local wx, wy, _, cont = UnitPosition("player")
		if wx and cont then me = { c = cont, x = wx, y = wy } end
	end
	local rotate = GetCVar("rotateMinimap") == "1"
	local facing = rotate and GetPlayerFacing() or nil
	if rotate and not facing then me = nil end
	if me then
		local radius = Minimap:GetWidth() / 2
		local viewRadius = MinimapYards() / 2
		local halfW, halfH = Minimap:GetWidth() / 2, Minimap:GetHeight() / 2
		local sin, cos = facing and math.sin(facing) or 0, facing and math.cos(facing) or 1
		-- world x grows north, y grows west; the minimap's x grows east, y north.
		-- A rotating minimap turns by -facing so where you look is up.
		local function Offset(p)
			local dx, dy = (me.y - p.y) / viewRadius, (p.x - me.x) / viewRadius
			if facing then dx, dy = dx * cos + dy * sin, -dx * sin + dy * cos end
			return dx * halfW, dy * halfH
		end
		local limit = (radius - MINIMAP_DOT / 2) ^ 2
		for _, p in ipairs(mmPoints) do
			if p.c == me.c then
				local dx, dy = Offset(p)
				if dx * dx + dy * dy <= limit and used < MINIMAP_MAX_DOTS then
					used = used + 1
					local dot = mmDots[used]
					if not dot then
						dot = MinimapLayer():CreateTexture(nil, "OVERLAY")
						dot:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
						dot:SetVertexColor(AREA_COLOR.r, AREA_COLOR.g, AREA_COLOR.b)
						dot:SetSize(MINIMAP_DOT, MINIMAP_DOT)
						mmDots[used] = dot
					end
					dot:ClearAllPoints()
					dot:SetPoint("CENTER", Minimap, "CENTER", dx, dy)
					dot:Show()
				end
			end
		end
		if mmStep and mmStep.world.c == me.c then
			local dx, dy = Offset(mmStep.world)
			-- past the edge: held on it, in the step's direction
			local edge = radius - POI * MINIMAP_POI_SCALE / 2
			local far = IsSquareMinimap() and math.max(math.abs(dx), math.abs(dy)) or math.sqrt(dx * dx + dy * dy)
			local onEdge = far > edge
			if onEdge then dx, dy = dx * edge / far, dy * edge / far end
			local m = MinimapMarker()
			m.step = mmStep.step
			m.Number:SetText(tostring(mmStep.step.index))
			m:SetAlpha(onEdge and MINIMAP_EDGE_ALPHA or 1)
			m:ClearAllPoints()
			-- offsets are in the marker's own (scaled) units
			m:SetPoint("CENTER", Minimap, "CENTER", dx / MINIMAP_POI_SCALE, dy / MINIMAP_POI_SCALE)
			m:Show()
			stepShown = true
		end
	end
	for i = used + 1, #mmDots do mmDots[i]:Hide() end
	if mmMarker and not stepShown then mmMarker:Hide() end
end

-- What the minimap shows: the plan's farm spawns still to do, a preview, and the next step
local function RebuildMinimapPoints()
	wipe(mmPoints)
	mmStep = nil
	local plan = ns.MapPanel.Selected()
	local state = plan and plan.route and #plan.route > 0 and PL.State(plan)
	if ns.db.minimapSpawns then
		local function Add(uiMap, points)
			for _, p in ipairs(points or {}) do
				local w = PL.World(uiMap, p[1], p[2])
				if w then mmPoints[#mmPoints + 1] = w end
			end
		end
		if state then
			for _, step in ipairs(state.steps) do
				if step.stop.kind == "farm" and not step.done then
					for _, mob in ipairs(step.mobs) do Add(PL.StopMap(step.stop), mob.points) end
				end
			end
		end
		if preview then Add(preview.uiMap, preview.points) end
	end
	if ns.db.minimapStep and state then
		-- the step picked in the Resource Survey tab, else the one you're on
		local step = state.steps[ns.MapPanel.SelectedStep() or 0]
		if not step or step.done then step = state.steps[state.current or 0] end
		local world = step and PL.World(PL.StopMap(step.stop), step.stop.x, step.stop.y)
		if world then mmStep = { step = step, world = world } end
	end
	MinimapLayer():SetShown(#mmPoints > 0 or mmStep ~= nil)
	MO.UpdateMinimap()
end

-- ResourceSurvey's toggles in the minimap's tracking menu (the magnifying glass on the minimap's
-- top edge). Menu.ModifyMenu adds to the menu each time Blizzard builds it, without touching
-- Blizzard's own code.
local function SetupTrackingMenu()
	if not (Menu and Menu.ModifyMenu) then
		ns.Log("Menu.ModifyMenu missing: no minimap tracking menu entries")
		return
	end
	Menu.ModifyMenu("MENU_MINIMAP_TRACKING", function(_, root)
		root:CreateDivider()
		root:CreateTitle("Resource Survey")
		local function Toggle(text, key)
			root:CreateCheckbox(text,
				function() return ns.db[key] end,
				function()
					ns.db[key] = not ns.db[key]
					MO.Refresh()
				end)
		end
		Toggle("Next Farm Step", "minimapStep")
		Toggle("Farm Spawns", "minimapSpawns")
	end)
end

-- Opening, switching or zooming the map fires several hooks in one frame: draw once, next frame
local redrawPending
local function RedrawMap()
	if redrawPending then return end
	redrawPending = true
	C_Timer.After(0, function()
		redrawPending = false
		if provider and provider:GetMap() and provider:GetMap():IsShown() then
			ns.SafeCall("map overlay", MO.Draw)
		end
	end)
end

-- The plan or what you carry changed: the minimap's spawns and the world map
function MO.Refresh()
	ns.SafeCall("minimap spawns", RebuildMinimapPoints)
	RedrawMap()
end

-- /survey debug map: where each step lands, to find a step that doesn't draw
function MO.DebugReport()
	local out = {}
	local function Line(...) out[#out + 1] = table.concat({ ... }, "  ") end
	local worldMap = WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame:GetMapID()
	local playerMap = C_Map.GetBestMapForUnit("player")
	Line("world map open:", tostring(worldMap), " player map:", tostring(playerMap),
		" minimap points:", #mmPoints, " farm areas:", tostring(ns.db.showFarmAreas), " route:", tostring(ns.db.showRouteOnMap),
		" minimap:", tostring(ns.db.minimapSpawns), " minimap step:", tostring(ns.db.minimapStep),
		mmStep and (" #" .. mmStep.step.index) or " none", mmMarker and mmMarker:IsShown() and " (shown)" or " (hidden)", " drawn: areas " .. usedCells .. " cells, " .. usedMarkers .. " steps, " .. usedLines .. " lines")
	Line("last error:", tostring(ns.lastError))
	-- the minimap step marker's inputs, to check against where it's drawn
	local wx, wy, _, cont = UnitPosition("player")
	local me = wx and cont and { c = cont, x = wx, y = wy }
	local pos = playerMap and C_Map.GetPlayerMapPosition(playerMap, "player")
	Line(("minimap: %.0f yards across, zoom %s indoors %s width %.0f rotate %s facing %s shape %s"):format(MinimapYards(), tostring(Minimap:GetZoom()),
		tostring(IsIndoors()), Minimap:GetWidth() or 0, tostring(GetCVar("rotateMinimap")), tostring(GetPlayerFacing()),
		IsSquareMinimap() and "square" or "round"))
	Line(("me: map %s at %s -> world %s"):format(tostring(playerMap),
		pos and ("%.2f,%.2f"):format(pos.x * 100, pos.y * 100) or "none",
		me and ("c%s %.1f,%.1f"):format(tostring(me.c), me.x, me.y) or "NONE"))
	if mmStep then
		local w = mmStep.world
		local stop = mmStep.step.stop
		local yards = me and me.c == w.c and math.sqrt((me.x - w.x) ^ 2 + (me.y - w.y) ^ 2)
		local point, ox, oy
		if mmMarker and mmMarker:GetNumPoints() > 0 then point, _, _, ox, oy = mmMarker:GetPoint(1) end
		Line(("step %d: map %s at %s,%s -> world c%s %.1f,%.1f, %s yards; marker at %s %.0f,%.0f"):format(mmStep.step.index,
			tostring(PL.StopMap(stop)), tostring(stop.x), tostring(stop.y), tostring(w.c), w.x, w.y,
			yards and ("%.0f"):format(yards) or "?", tostring(point), (ox or 0) * MINIMAP_POI_SCALE, (oy or 0) * MINIMAP_POI_SCALE))
	end
	local plan = ns.MapPanel.Selected()
	if not plan then
		Line("no plan")
		return out
	end
	for _, step in ipairs(PL.State(plan).steps) do
		local stop = step.stop
		local map = PL.StopMap(stop)
		local points, onWorld, onPlayer = 0, 0, 0
		for _, mob in ipairs(step.mobs) do
			for _, p in ipairs(mob.points or {}) do
				points = points + 1
				if worldMap and Project(worldMap, map, p[1], p[2]) then onWorld = onWorld + 1 end
				if playerMap and Project(playerMap, map, p[1], p[2]) then onPlayer = onPlayer + 1 end
			end
		end
		Line(("%d. %s area %s saved map %s now %s at %s,%s world %s"):format(step.index, stop.kind, tostring(stop.area),
			tostring(stop.uiMap), tostring(map), tostring(stop.x), tostring(stop.y), PL.World(map, stop.x, stop.y) and "ok" or "NONE"),
			("mobs %d points %d -> world map %d, player map %d%s"):format(#step.mobs, points, onWorld, onPlayer, step.done and " (done)" or ""))
	end
	return out
end

-- Shows one mob's or zone's farm area on the map (the next time it shows that zone; the map is
-- never opened or switched from here: that makes its zoom state addon-tainted)
function MO.Preview(area, points, label)
	preview = { area = area, uiMap = S.UiMap(area), points = points, label = label }
	MO.Refresh()
	if ns.MapPanel then ns.MapPanel.Refresh() end
end

function MO.ClearPreview()
	preview = nil
	MO.Refresh()
	if ns.MapPanel then ns.MapPanel.Refresh() end
end

-- The selected plan's farm areas: hidden for now by Clear map marks (the option stays as it is)
function MO.SetAreasHidden(hidden)
	areasHidden = hidden and true or nil
	MO.Refresh()
end

-- "Plan title" when the route's farm areas are drawn, false when hidden for now, nil when none
function MO.AreasInfo()
	local plan = ns.MapPanel and ns.MapPanel.Selected()
	if not (ns.db.showFarmAreas and plan and plan.route and #plan.route > 0) then return nil end
	if areasHidden then return false end
	return plan.title
end

-- "Silk Cloth camp, Hillsbrad Foothills" for the farm area shown from the planner, or nil
function MO.PreviewInfo()
	if not preview then return nil end
	local zone = preview.area and S.ZoneName(preview.area)
	if preview.label and zone and preview.label ~= zone then return preview.label .. ", " .. zone end
	return preview.label or zone
end

function MO.Init()
	if provider then return end
	local map = rawget(_G, "WorldMapFrame")
	if not (map and map.GetCanvas and map.OnMapChanged) then
		ns.Log("world map canvas not found; no route overlay")
		return
	end
	provider = { GetMap = function() return map end }
	-- the map opening, moving or zooming only redraws it
	hooksecurefunc(map, "OnMapChanged", RedrawMap)
	if map.OnCanvasScaleChanged then hooksecurefunc(map, "OnCanvasScaleChanged", RedrawMap) end
	if map.OnCanvasSizeChanged then hooksecurefunc(map, "OnCanvasSizeChanged", RedrawMap) end
	map:HookScript("OnShow", RedrawMap)

	-- steps finish as you loot: the minimap drops their spawns even with the map closed
	local events = CreateFrame("Frame")
	events:RegisterEvent("BAG_UPDATE_DELAYED")
	events:RegisterEvent("PLAYER_ENTERING_WORLD")
	local pending
	events:SetScript("OnEvent", function()
		if pending then return end
		pending = true
		C_Timer.After(1, function()
			pending = false
			MO.Refresh()
		end)
	end)
	ns.SafeCall("tracking menu", SetupTrackingMenu)
	ns.Log("map overlay added")
end
