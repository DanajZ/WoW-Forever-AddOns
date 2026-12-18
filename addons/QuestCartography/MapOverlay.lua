local _, ns = ...

-- The route on the world map, on whatever map is open (zone or continent):
--   a flight-path line from you to the current step, bending through the flight points and
--   docks its leg uses, each step still to do as a numbered POI button like Blizzard's quest
--   POIs (click: waypoint), and the current step's area (where its mobs or items spawn).
-- On the minimap: the next step's POI (held on the edge while it's farther away), the
-- current step's spawns as dots, and (opt-in) the line to the current step.
--
-- Taint (see CLAUDE.md): no data provider, and the map is never opened or switched from here.
-- Everything is drawn on a frame parented to the map's canvas and redrawn from hooksecurefunc /
-- HookScript, which never taint Blizzard's map code.
local MO = {}
ns.MapOverlay = MO
local PL, P = ns.Plan, ns.Places

local LINE_PX = 18
local POI = 20
local POI_ART = 32
local SAME_SPOT = 0.012         -- markers closer than this (share of the map) would overlap: one marker
local AREA_RADIUS = 0.014       -- area around each spawn, as a share of the map's width
local AREA_CELL = AREA_RADIUS / 4
local AREA_COLOR = { r = 1, g = 0.82, b = 0 }   -- quest gold, so it doesn't read as ResourceSurvey's red farm areas
local AREA_FILL_ALPHA = 0.25
local AREA_EDGE_ALPHA = 0.75

local POI_SHEET = "Interface\\WorldMap\\UI-QuestPoi-NumberIcons"
local POI_NORMAL = { 0.875, 1, 0.375, 0.5 }
local POI_SELECTED = { 0.500, 0.625, 0.375, 0.5 }
local POI_HIGHLIGHT = { 0.625, 0.750, 0.875, 1 }

local map                       -- WorldMapFrame, once hooked
local layer
local lines, markers, cells = {}, {}, {}
local usedLines, usedMarkers, usedCells = 0, 0, 0
local areaKey

---------------------------------------------------------------------------
-- Projection
---------------------------------------------------------------------------
local function ProjectWorld(mapID, w)
	if not (w and C_Map.GetMapPosFromWorldPos) then return nil end
	local ok, _, pos = pcall(C_Map.GetMapPosFromWorldPos, w.c, CreateVector2D(w.x, w.y), mapID)
	if not (ok and pos) then return nil end
	local px, py = pos:GetXY()
	if px < -0.02 or px > 1.02 or py < -0.02 or py > 1.02 then return nil end
	return px, py
end

local function ProjectPlace(mapID, place, w)
	if place and place.uiMap == mapID and place.x then return place.x / 100, place.y / 100 end
	return ProjectWorld(mapID, w or PL.PlaceWorld(place))
end

---------------------------------------------------------------------------
-- Canvas helpers
---------------------------------------------------------------------------
local function Canvas() return map:GetCanvas() end
local function Scale() return 1 / map:GetCanvasScale() end

local function PinLevel(kind, fallback)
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
	layer:SetFrameLevel(PinLevel("PIN_FRAME_LEVEL_DIG_SITE", PinLevel("PIN_FRAME_LEVEL_FOG_OF_WAR", 2100) + 1))
	return layer
end

local function Place(frame, nx, ny)
	local canvas = Canvas()
	local s = frame:GetScale()
	frame:ClearAllPoints()
	frame:SetPoint("CENTER", canvas, "TOPLEFT", canvas:GetWidth() * nx / s, -canvas:GetHeight() * ny / s)
end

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
-- The current step's area: the union of a circle around every spawn, on a fine grid, drawn as
-- one bar per row run (ResourceSurvey's farm areas, in quest gold)
---------------------------------------------------------------------------
local function AddCell(x, y, width, height, alpha)
	usedCells = usedCells + 1
	local c = cells[usedCells]
	if not c then
		c = Layer():CreateTexture(nil, "ARTWORK")
		c:SetColorTexture(AREA_COLOR.r, AREA_COLOR.g, AREA_COLOR.b, 1)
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

local function Key(ix, iy)
	return (ix + 1000) * 10000 + (iy + 1000)
end

local function DrawArea(points)
	if #points == 0 then return end
	local canvas = Canvas()
	local w, h = canvas:GetWidth(), canvas:GetHeight()
	local cell = w * AREA_CELL
	local r = w * AREA_RADIUS
	local reach = math.ceil(r / cell)
	local filled = {}
	for _, p in ipairs(points) do
		local px, py = p[1] * w, p[2] * h
		local cx, cy = math.floor(px / cell), math.floor(py / cell)
		for ix = cx - reach, cx + reach do
			for iy = cy - reach, cy + reach do
				local dx, dy = (ix + 0.5) * cell - px, (iy + 0.5) * cell - py
				if dx * dx + dy * dy <= r * r then filled[Key(ix, iy)] = true end
			end
		end
	end
	local rows = {}
	for key in pairs(filled) do
		local ix, iy = math.floor(key / 10000) - 1000, key % 10000 - 1000
		rows[iy] = rows[iy] or {}
		tinsert(rows[iy], ix)
	end
	local overlay = 1 - (1 - AREA_EDGE_ALPHA) / (1 - AREA_FILL_ALPHA)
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
		Runs(list, iy, AREA_FILL_ALPHA)
		local edges = {}
		for _, ix in ipairs(list) do
			if not (filled[Key(ix - 1, iy)] and filled[Key(ix + 1, iy)] and filled[Key(ix, iy - 1)] and filled[Key(ix, iy + 1)]) then
				edges[#edges + 1] = ix
			end
		end
		Runs(edges, iy, overlay)
	end
end

-- The spawns of a step's camps: { { uiMap, x, y, w } }
local pointsCache = {}
function MO.StepPoints(step)
	local key = step.tasks[1].task.key
	local pts = pointsCache[key]
	if not pts then
		pts = {}
		for _, e in ipairs(step.tasks) do
			if e.task.sources and not e.done then
				for _, p in ipairs(P.CampPoints(e.task.sources, step.w)) do pts[#pts + 1] = p end
			end
		end
		pointsCache[key] = pts
	end
	return pts
end

---------------------------------------------------------------------------
-- Step POIs
---------------------------------------------------------------------------
local function SheetTexture(parent, layerName, coords)
	local t = parent:CreateTexture(nil, layerName)
	t:SetTexture(POI_SHEET)
	t:SetTexCoord(unpack(coords))
	t:SetSize(POI_ART, POI_ART)
	t:SetPoint("CENTER")
	return t
end

local function MarkerButton(parent)
	local m = CreateFrame("Button", nil, parent)
	m:SetSize(POI, POI)
	m:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	m.Disc = SheetTexture(m, "BACKGROUND", POI_NORMAL)
	m.Number = m:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	m.Number:SetPoint("CENTER", 0, 0)
	local hl = SheetTexture(m, "HIGHLIGHT", POI_HIGHLIGHT)
	hl:SetBlendMode("ADD")
	m:SetScript("OnEnter", function(self) ns.Tracker.ShowStepTooltip(self, self.step, self.more) end)
	m:SetScript("OnLeave", GameTooltip_Hide)
	m:SetScript("OnClick", function(self, button)
		if button == "RightButton" then ns.Tracker.StepMenu(self, self.step) else PL.GoTo(self.step) end
	end)
	return m
end

local function StyleMarker(m, step, isCurrent)
	m.step = step
	m.Disc:SetTexCoord(unpack(isCurrent and POI_SELECTED or POI_NORMAL))
	m.Number:SetText(tostring(step.index))
	if isCurrent then m.Number:SetTextColor(0, 0, 0) else m.Number:SetTextColor(1, 1, 1) end
end

local function AddMarker(step, nx, ny, isCurrent)
	usedMarkers = usedMarkers + 1
	local m = markers[usedMarkers]
	if not m then
		m = MarkerButton(Canvas())
		markers[usedMarkers] = m
	end
	m:SetFrameLevel(PinLevel("PIN_FRAME_LEVEL_AREA_POI", 2500) + 1)
	m:SetScale(Scale())
	StyleMarker(m, step, isCurrent)
	Place(m, nx, ny)
	m:Show()
	return m
end

---------------------------------------------------------------------------
-- Drawing the world map
---------------------------------------------------------------------------
local function ClearRoute()
	for i = 1, #lines do lines[i]:Hide() end
	for i = 1, #markers do markers[i]:Hide() end
	usedLines, usedMarkers = 0, 0
end

local function ClearAreas()
	for i = 1, #cells do cells[i]:Hide() end
	usedCells = 0
	areaKey = nil
end

function MO.Draw()
	if not map then return end
	ClearRoute()
	local mapID = map:GetMapID()
	local s = ns.Enabled() and mapID and PL.State()
	if not (s and s.current) then
		ClearAreas()
		return
	end
	local cur = s.steps[s.current]

	-- the current step's area, rebuilt only when what it shows changes
	local key = table.concat({ mapID, math.floor(Canvas():GetWidth()), cur.tasks[1].task.key, tostring(ns.db.showMapAreas) }, ":")
	if key ~= areaKey then
		ClearAreas()
		areaKey = key
		if ns.db.showMapAreas then
			local pts = {}
			for _, p in ipairs(MO.StepPoints(cur)) do
				local nx, ny = ProjectPlace(mapID, p, p.w)
				if nx then pts[#pts + 1] = { nx, ny } end
			end
			DrawArea(pts)
		end
	end
	if not ns.db.showMapRoute then return end

	-- the line: you -> the current step, through the flight points and docks of its leg; a marker on
	-- each step still to do
	local px, py
	local pos = C_Map.GetPlayerMapPosition(mapID, "player")
	if pos then px, py = pos:GetXY() end
	local prevX, prevY = px, py
	local placed = {}
	local limit, shown = ns.db.mapSteps or 0, 0
	for i = s.current, #s.steps do
		local step = s.steps[i]
		if limit > 0 and shown >= limit then break end
		if not step.done then
			shown = shown + 1
			-- the line only to the current step: later legs often walk back over the same ground
			-- and read as a second way to go (or as where you've been)
			local leg = (i == s.current) and PL.StepLeg(i)
			-- each part through its bends (the zone crossings a walk goes through)
			for _, part in ipairs(leg and leg.parts or {}) do
				local pts = part.mode ~= "gate" and (part.points or { part.from, part.to }) or {}   -- a gate (tunnel, pass) has no line
				for k = 1, #pts - 1 do
					local ax, ay = ProjectWorld(mapID, pts[k])
					local bx, by = ProjectWorld(mapID, pts[k + 1])
					if ax and bx then AddLine(ax, ay, bx, by) end
				end
			end
			local nx, ny = ProjectPlace(mapID, step.place, step.w)
			if i == s.current and not (leg and #leg.parts > 0) and nx and prevX then AddLine(prevX, prevY, nx, ny) end
			if nx then
				prevX, prevY = nx, ny
				-- steps at (nearly) the same spot share the earliest one's marker: a later step's
				-- marker would cover it (step 13 back at the same quest giver hid step 2)
				local shared
				for _, m in ipairs(placed) do
					if math.abs(m.nx - nx) < SAME_SPOT and math.abs(m.ny - ny) < SAME_SPOT then shared = m break end
				end
				if shared then
					tinsert(shared.more, step)
				else
					local m = AddMarker(step, nx, ny, i == s.current)
					m.nx, m.ny, m.more = nx, ny, {}
					placed[#placed + 1] = m
				end
			end
		end
	end
end

local redrawPending
local function RedrawMap()
	if redrawPending then return end
	redrawPending = true
	C_Timer.After(0, function()
		redrawPending = false
		if map and map:IsShown() then ns.SafeCall("map overlay", MO.Draw) end
	end)
end

---------------------------------------------------------------------------
-- Minimap (placed like ResourceSurvey's: world distance from you over the minimap's view radius)
---------------------------------------------------------------------------
local MINIMAP_DOT = 6
local MINIMAP_MAX_DOTS = 100
local MINIMAP_INTERVAL = 0.1
local MINIMAP_POI_SCALE = 0.8
local MINIMAP_EDGE_ALPHA = 0.8
local MINIMAP_LINE_PX = 10
local mmLayer, mmMarker
local mmDots, mmPoints = {}, {}
local mmLines, mmPath = {}, {}  -- the current leg's segments: { { a, b } } in world positions
local mmStep                    -- { step, w }

-- The part of segment (x1, y1)-(x2, y2) inside the minimap, centered on 0, 0 (nil: none of it)
local function ClipSegment(x1, y1, x2, y2, r, square)
	local dx, dy = x2 - x1, y2 - y1
	local t0, t1 = 0, 1
	if square then
		-- Liang-Barsky against the box -r..r
		for _, e in ipairs({ { -dx, x1 + r }, { dx, r - x1 }, { -dy, y1 + r }, { dy, r - y1 } }) do
			local p, q = e[1], e[2]
			if p == 0 then
				if q < 0 then return nil end
			else
				local t = q / p
				if p < 0 then t0 = math.max(t0, t) else t1 = math.min(t1, t) end
			end
		end
	else
		local a = dx * dx + dy * dy
		local b = 2 * (x1 * dx + y1 * dy)
		local c = x1 * x1 + y1 * y1 - r * r
		if a == 0 then
			if c > 0 then return nil end
		else
			local disc = b * b - 4 * a * c
			if disc < 0 then return nil end
			local root = math.sqrt(disc)
			t0 = math.max(t0, (-b - root) / (2 * a))
			t1 = math.min(t1, (-b + root) / (2 * a))
		end
	end
	if t0 >= t1 then return nil end
	return x1 + dx * t0, y1 + dy * t0, x1 + dx * t1, y1 + dy * t1
end

local function MinimapYards()
	if C_Minimap and C_Minimap.GetViewRadius then
		local ok, r = pcall(C_Minimap.GetViewRadius)
		if ok and type(r) == "number" and r > 0 then return r * 2 end
	end
	return IsIndoors() and 180 or 333
end

local function IsSquareMinimap()
	local shape = rawget(_G, "GetMinimapShape")
	return type(shape) == "function" and shape() == "SQUARE"
end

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
			ns.SafeCall("minimap", MO.UpdateMinimap)
		end)
	end
	return mmLayer
end

function MO.UpdateMinimap()
	local used, usedLine, stepShown = 0, 0, false
	local me
	if Minimap:IsVisible() then
		local wx, wy, _, cont = UnitPosition("player")
		if wx and cont then me = { c = cont, x = wx, y = wy } end
	end
	local rotate = GetCVar("rotateMinimap") == "1"
	local facing = rotate and GetPlayerFacing() or nil
	if rotate and not facing then me = nil end
	if me then
		local radius = Minimap:GetWidth() / 2
		local view = MinimapYards() / 2
		local halfW, halfH = Minimap:GetWidth() / 2, Minimap:GetHeight() / 2
		local sin, cos = facing and math.sin(facing) or 0, facing and math.cos(facing) or 1
		local function Offset(p)
			local dx, dy = (me.y - p.y) / view, (p.x - me.x) / view
			if facing then dx, dy = dx * cos + dy * sin, -dx * sin + dy * cos end
			return dx * halfW, dy * halfH
		end
		-- the line to the current step; its first segment starts at your arrow, not where you were
		-- when the leg was last planned
		local square = IsSquareMinimap()
		for k, seg in ipairs(mmPath) do
			local a, b = seg[1], seg[2]
			if a.c == me.c and b.c == me.c then
				local ax, ay = 0, 0
				if k > 1 then ax, ay = Offset(a) end
				local bx, by = Offset(b)
				local x1, y1, x2, y2 = ClipSegment(ax, ay, bx, by, radius, square)
				if x1 then
					usedLine = usedLine + 1
					local line = mmLines[usedLine]
					if not line then
						line = MinimapLayer():CreateLine(nil, "ARTWORK")
						if C_Texture.GetAtlasInfo("_UI-Taxi-Line-horizontal") then
							line:SetAtlas("_UI-Taxi-Line-horizontal")
						else
							line:SetTexture("Interface\\TaxiFrame\\UI-Taxi-Line")
						end
						line:SetThickness(MINIMAP_LINE_PX)
						mmLines[usedLine] = line
					end
					line:SetStartPoint("CENTER", Minimap, x1, y1)
					line:SetEndPoint("CENTER", Minimap, x2, y2)
					line:Show()
				end
			end
		end
		local limit = (radius - MINIMAP_DOT / 2) ^ 2
		for _, p in ipairs(mmPoints) do
			if p.c == me.c and used < MINIMAP_MAX_DOTS then
				local dx, dy = Offset(p)
				if dx * dx + dy * dy <= limit then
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
		if mmStep and mmStep.w.c == me.c then
			local dx, dy = Offset(mmStep.w)
			local edge = radius - POI * MINIMAP_POI_SCALE / 2
			local far = IsSquareMinimap() and math.max(math.abs(dx), math.abs(dy)) or math.sqrt(dx * dx + dy * dy)
			local onEdge = far > edge
			if onEdge then dx, dy = dx * edge / far, dy * edge / far end
			if not mmMarker then
				mmMarker = MarkerButton(MinimapLayer())
				mmMarker:SetScale(MINIMAP_POI_SCALE)
				mmMarker:SetFrameLevel(MinimapLayer():GetFrameLevel() + 2)
			end
			StyleMarker(mmMarker, mmStep.step, true)
			mmMarker:SetAlpha(onEdge and MINIMAP_EDGE_ALPHA or 1)
			mmMarker:ClearAllPoints()
			mmMarker:SetPoint("CENTER", Minimap, "CENTER", dx / MINIMAP_POI_SCALE, dy / MINIMAP_POI_SCALE)
			mmMarker:Show()
			stepShown = true
		end
	end
	for i = used + 1, #mmDots do mmDots[i]:Hide() end
	for i = usedLine + 1, #mmLines do mmLines[i]:Hide() end
	if mmMarker and not stepShown then mmMarker:Hide() end
end

local function RebuildMinimap()
	wipe(mmPoints)
	wipe(mmPath)
	mmStep = nil
	local s = ns.Enabled() and PL.State()
	local cur = s and s.current and s.steps[s.current]
	if cur then
		if ns.db.minimapDots then
			for _, p in ipairs(MO.StepPoints(cur)) do mmPoints[#mmPoints + 1] = p.w end
		end
		if ns.db.minimapStep and cur.w then mmStep = { step = cur, w = cur.w } end
		if ns.db.minimapRoute and s.leg then
			for _, part in ipairs(s.leg.parts) do
				local pts = part.mode ~= "gate" and (part.points or { part.from, part.to }) or {}   -- a gate (tunnel, pass) has no line
				for k = 1, #pts - 1 do
					if pts[k] and pts[k + 1] then mmPath[#mmPath + 1] = { pts[k], pts[k + 1] } end
				end
			end
		end
	end
	MinimapLayer():SetShown(#mmPoints > 0 or #mmPath > 0 or mmStep ~= nil)
	MO.UpdateMinimap()
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------
function MO.Refresh()
	wipe(pointsCache)
	ns.SafeCall("minimap", RebuildMinimap)
	RedrawMap()
end

function MO.Init()
	if map then return end
	local wm = rawget(_G, "WorldMapFrame")
	if not (wm and wm.GetCanvas and wm.OnMapChanged) then
		ns.Log("world map canvas not found; no route on the map yet")
		return
	end
	map = wm
	hooksecurefunc(map, "OnMapChanged", RedrawMap)
	if map.OnCanvasScaleChanged then hooksecurefunc(map, "OnCanvasScaleChanged", RedrawMap) end
	if map.OnCanvasSizeChanged then hooksecurefunc(map, "OnCanvasSizeChanged", RedrawMap) end
	map:HookScript("OnShow", RedrawMap)
	ns.Log("map overlay added")
end
