local _, ns = ...

-- Map zoom (EXPERIMENT)
--
-- Lets the world map zoom in further than Blizzard allows. The map's zoom
-- steps are a list Blizzard builds in
-- MapCanvasScrollControllerMixin:CreateZoomLevels() (Blizzard_MapCanvas/
-- MapCanvas_ScrollContainerMixin.lua) every time the map's zone or size
-- changes; the mouse wheel, clicks and ZoomIn() are clamped to its last entry.
-- A post-hook on WorldMapFrame.ScrollContainer.CreateZoomLevels appends a few
-- deeper steps (same art layer, larger scale) after Blizzard builds it.
--
-- Taint warning: this writes into Blizzard's own zoomLevels table, so zoom
-- and scroll values the map computes from our entries count as addon-made.
-- That is the kind of state that blocked shift-click copying of the waypoint
-- pin before (see CLAUDE.md, "Taint and the world map"). This module exists to
-- test whether it does here too; check the taint log before keeping it.
-- Turning it off takes effect on the next map change, but anything already
-- tainted stays that way until /reload.

local STEP_FACTOR = 1.5 -- each added step zooms in about this much more

local M = {
	key = "mapZoom",
	title = "Map zoom",
	defaults = {
		enabled = true,
		maxZoom = 300, -- percent of Blizzard's deepest zoom
	},
	HelpLines = {
		"/fui mapzoom on | off  (let the world map zoom in further; experimental)",
		"/fui mapzoom <150-400>  (deepest zoom, in percent of Blizzard's)",
	},
}
ns.MapZoom = M

local db
local hooked = false
local last = {} -- what the hook did last time: mapID, blizzard max, our max, steps added

---------------------------------------------------------------------------
-- Zoom levels
---------------------------------------------------------------------------
local function ExtendZoomLevels(sc)
	last.mapID, last.blizzMax, last.ourMax, last.added = sc.mapID, nil, nil, 0
	if not db.enabled then return end
	local levels = sc.zoomLevels
	-- Only maps that already zoom (zone and city maps); continent and world
	-- maps have a single step and stay as Blizzard made them.
	if type(levels) ~= "table" or #levels < 2 then return end
	local top = levels[#levels]
	if not (top.scale and top.scale > 0) then return end
	last.blizzMax = top.scale

	local mult = db.maxZoom / 100
	if mult <= 1 then return end
	local steps = math.max(1, math.ceil(math.log(mult) / math.log(STEP_FACTOR)))
	for i = 1, steps do
		levels[#levels + 1] = { scale = top.scale * mult ^ (i / steps), layerIndex = top.layerIndex }
	end
	last.ourMax = levels[#levels].scale
	last.added = steps
	ns.Trace(("map zoom: map %s, max %.3f -> %.3f (%d steps)"):format(
		tostring(sc.mapID), last.blizzMax, last.ourMax, steps))
end

local function Setup()
	if hooked then return end
	local map = rawget(_G, "WorldMapFrame")
	local sc = map and map.ScrollContainer
	if not (sc and sc.CreateZoomLevels) then
		ns.SetError("map zoom setup", "WorldMapFrame.ScrollContainer.CreateZoomLevels not found")
		return
	end
	hooksecurefunc(sc, "CreateZoomLevels", function(self)
		ns.Try("map zoom", ExtendZoomLevels, self)
	end)
	hooked = true
end

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------
function M.OnLogin(savedDB)
	db = savedDB
	if rawget(_G, "WorldMapFrame") then
		Setup()
	else
		-- Blizzard_WorldMap is load-on-demand on some clients.
		local f = CreateFrame("Frame")
		f:RegisterEvent("ADDON_LOADED")
		f:SetScript("OnEvent", function(self, _, name)
			if name == "Blizzard_WorldMap" then
				self:UnregisterAllEvents()
				ns.Try("map zoom setup", Setup)
			end
		end)
	end
end

-- Nothing to do right away: calling Blizzard's CreateZoomLevels ourselves
-- would taint more of the map. The new setting applies the next time the map
-- opens or changes zone.
function M.OnSettingChanged(savedDB)
	db = savedDB
end

function M.Slash(savedDB, msg)
	local arg = msg:match("^mapzoom (%w+)$")
	if not arg then return false end
	local pct = tonumber(arg)
	if arg == "on" or arg == "off" then
		savedDB.enabled = (arg == "on")
		ns.Msg("extra map zoom: " .. arg .. " (applies when the map next opens or changes zone)")
	elseif pct and pct >= 150 and pct <= 400 then
		savedDB.maxZoom = math.floor(pct / 50 + 0.5) * 50
		ns.Msg(("deepest map zoom: %d%% of Blizzard's (applies when the map next opens or changes zone)"):format(
			savedDB.maxZoom))
	else
		return false
	end
	ns.SettingChanged(M)
	if ns.RefreshOptions then ns.RefreshOptions() end
	return true
end

function M.Debug(savedDB)
	ns.Msg(("enabled: %s | max zoom: %d%% | hooked: %s"):format(
		tostring(savedDB.enabled), savedDB.maxZoom, tostring(hooked)))
	ns.Msg(("  last build: map %s | blizzard max scale: %s | ours: %s | steps added: %s"):format(
		tostring(last.mapID),
		last.blizzMax and ("%.3f"):format(last.blizzMax) or "-",
		last.ourMax and ("%.3f"):format(last.ourMax) or "-",
		tostring(last.added or "-")))
	local map = rawget(_G, "WorldMapFrame")
	local sc = map and map.ScrollContainer
	if sc and sc.GetCanvasScale then
		local ok, scale = pcall(sc.GetCanvasScale, sc)
		ns.Msg(("  current canvas scale: %s | zoom steps: %s"):format(
			ok and ("%.3f"):format(scale) or tostring(scale),
			type(sc.zoomLevels) == "table" and #sc.zoomLevels or "-"))
	end
end

ns.RegisterModule(M)
