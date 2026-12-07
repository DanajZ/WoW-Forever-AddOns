local _, ns = ...

-- "Mark on map": pins on the world map for one creature's or object's spawn points in a zone,
-- drawn with the map's own vignette art (rare creature skull, loot chest), and waypoints.
-- Pins stay until another entry is shown or they are cleared (minimap button menu, /gaz clearmap).
--
-- Not a map data provider: a provider added from addon code sits in WorldMapFrame.dataProviders for
-- good, and Blizzard's map code then runs ours on every refresh; after that Blizzard's own waypoint
-- pin was tainted (shift-click to copy /way blocked). The map is only watched from outside, with
-- hooksecurefunc / HookScript, which never taint Blizzard's code.
--
-- WorldGazetteer never opens or switches the world map either: doing that from addon code makes the
-- map's zoom/scroll state WorldGazetteer's (taint.log), and every waypoint placed on that map afterwards
-- is computed from it, so shift-click copying /way stays blocked. The pins appear when you open
-- the map on their zone yourself.
local M = {}
ns.Map = M

local U = ns.UIUtil

local PIN_SIZE = 28            -- on screen, at any zoom (the vignette art has a margin)
local ATLAS = { npc = "VignetteKill", elite = "VignetteKillElite", object = "VignetteLoot" }
local FALLBACK = "Interface\\Minimap\\ObjectIcons"

local hooked, layer
local pins, used = {}, 0
local shown                    -- { uiMap, points, label, zone, atlas }

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local function PinEnter(pin)
	GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, shown.label)
	GameTooltip_AddNormalLine(GameTooltip, ("%s  %.1f, %.1f"):format(shown.zone or "", pin.mapX, pin.mapY))
	GameTooltip_AddInstructionLine(GameTooltip, "Click: waypoint here")
	GameTooltip:Show()
end

local function PinClick(pin)
	M.Waypoint(shown.uiMap, pin.mapX, pin.mapY, shown.label, shown.zone)
end

local function AcquirePin(i)
	local pin = pins[i]
	if not pin then
		pin = CreateFrame("Button", nil, layer)
		pin.Texture = pin:CreateTexture(nil, "ARTWORK")
		pin.Texture:SetAllPoints()
		pin:SetScript("OnEnter", PinEnter)
		pin:SetScript("OnLeave", GameTooltip_Hide)
		pin:SetScript("OnClick", PinClick)
		pins[i] = pin
	end
	return pin
end

local function PinLevel(map)
	local ok, level = pcall(function()
		local manager = map.GetPinFrameLevelsManager and map:GetPinFrameLevelsManager()
		return manager and manager:GetValidFrameLevel("PIN_FRAME_LEVEL_VIGNETTE")
	end)
	return (ok and type(level) == "number") and level or 2500
end

local function Draw()
	for i = 1, used do pins[i]:Hide() end
	used = 0
	local map = rawget(_G, "WorldMapFrame")
	if not (hooked and shown and map and map:IsShown()) then return end
	if map:GetMapID() ~= shown.uiMap then return end
	local canvas = map:GetCanvas()
	if not layer then
		layer = CreateFrame("Frame", nil, canvas)
		layer:SetAllPoints()
	end
	layer:SetFrameLevel(PinLevel(map))
	local w, h = canvas:GetWidth(), canvas:GetHeight()
	local size = PIN_SIZE / map:GetCanvasScale()
	for _, p in ipairs(shown.points) do
		used = used + 1
		local pin = AcquirePin(used)
		pin.mapX, pin.mapY = p[1], p[2]
		pin:SetSize(size, size)
		if U.HasAtlas(shown.atlas) then
			pin.Texture:SetAtlas(shown.atlas)
		else
			pin.Texture:SetTexture(FALLBACK)
		end
		pin:ClearAllPoints()
		pin:SetPoint("CENTER", canvas, "TOPLEFT", w * p[1] / 100, -h * p[2] / 100)
		pin:Show()
	end
end

local function Redraw()
	ns.SafeCall("map pins", Draw)
end

local function Init()
	if hooked then return true end
	local map = rawget(_G, "WorldMapFrame")
	if not (map and map.GetCanvas and map.OnMapChanged) then
		ns.Log("world map canvas not found; no map pins")
		return false
	end
	hooksecurefunc(map, "OnMapChanged", Redraw)
	if map.OnCanvasScaleChanged then hooksecurefunc(map, "OnCanvasScaleChanged", Redraw) end
	if map.OnCanvasSizeChanged then hooksecurefunc(map, "OnCanvasSizeChanged", Redraw) end
	map:HookScript("OnShow", Redraw)
	hooked = true
	return true
end

---------------------------------------------------------------------------
-- API
---------------------------------------------------------------------------
-- The spawn point nearest the middle of the points: a good single waypoint for a camp
function M.BestPoint(points)
	if not points or #points == 0 then return nil end
	local sx, sy = 0, 0
	for _, p in ipairs(points) do sx, sy = sx + p[1], sy + p[2] end
	sx, sy = sx / #points, sy / #points
	local best, bestD
	for _, p in ipairs(points) do
		local d = (p[1] - sx) ^ 2 + (p[2] - sy) ^ 2
		if not bestD or d < bestD then best, bestD = p, d end
	end
	return best[1], best[2]
end

-- Marks the spawn points on a zone's world map (shown when you open the map on that zone).
-- spawn: one entry of ns.Records.Spawns ({ area, name, uiMap, points, count }); kind: "npc" / "object"
function M.Show(spawn, label, kind, elite)
	if not (spawn and spawn.uiMap and #spawn.points > 0) then
		ns.Print(("no map points for %s in %s (dungeon, or not mapped)."):format(label or "?", spawn and spawn.name or "?"))
		return
	end
	if not Init() then return end
	shown = { uiMap = spawn.uiMap, points = spawn.points, label = label, zone = spawn.name,
		atlas = kind == "object" and ATLAS.object or (elite and ATLAS.elite or ATLAS.npc) }
	Redraw()
	local map = WorldMapFrame
	local count = #spawn.points
	local what = ("%s: %d %s marked in %s."):format(label or "?", count, count == 1 and "spawn" or "spawns", spawn.name)
	if map:IsShown() and map:GetMapID() == spawn.uiMap then
		ns.Print(what)
	elseif map:IsShown() then
		ns.Print(what .. " Switch the map to " .. spawn.name .. " to see them.")
	else
		ns.Print(what .. " Open your map (" .. (GetBindingKey("TOGGLEWORLDMAP") or "M") .. ") on " .. spawn.name .. " to see them.")
	end
end

function M.Clear()
	shown = nil
	Draw()
end

function M.IsShowing()
	return shown ~= nil
end

-- "Hogger, 1 spawn in Elwynn Forest", or nil when nothing is marked
function M.Describe()
	if not shown then return nil end
	local n = #shown.points
	return ("%s, %d %s in %s"):format(shown.label or "?", n, n == 1 and "spawn" or "spawns", shown.zone or "?")
end

-- Known limit (taint.log): when WorldGazetteer opens or switches the world map, or sets a waypoint while
-- it is open, Blizzard acquires its waypoint pin inside our call, so that pin carries WorldGazetteer's
-- taint for the rest of the map session: shift-clicking it to copy /way (CopyToClipboard,
-- protected) is blocked. Closing and reopening the map (M) re-acquires the pin cleanly.
local function Apply(w)
	C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(w.uiMap, w.x / 100, w.y / 100))
	if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
	local link = C_Map.GetUserWaypointHyperlink and C_Map.GetUserWaypointHyperlink()
	ns.Print(("waypoint: %s%s %.1f, %.1f%s"):format(link and (link .. " ") or "", w.zone or "", w.x, w.y,
		w.label and (" (" .. w.label .. ")") or ""))
end

-- A user waypoint (the map pin) at x, y percent on uiMap. Returns true when set.
function M.Waypoint(uiMap, x, y, label, zoneName)
	if not (uiMap and x and UiMapPoint and C_Map.CanSetUserWaypointOnMap and C_Map.CanSetUserWaypointOnMap(uiMap)) then
		ns.Print("can't place a waypoint in " .. (zoneName or "that zone") .. " (dungeon, or map unknown).")
		return false
	end
	ns.SafeCall("waypoint", Apply, { uiMap = uiMap, x = x, y = y, label = label, zone = zoneName })
	return true
end
