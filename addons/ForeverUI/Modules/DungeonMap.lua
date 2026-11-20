local _, ns = ...

-- Your position on DungeonJournal's dungeon maps
--
-- The DungeonJournal addon (ForeverDungeonJournal, third party: we only read
-- it and hook it, never change its files) shows dungeon maps with boss pins,
-- in its own window and on the world map (M) while you're inside. This adds
-- your arrow, and dots for your group, like Blizzard's world map.
--
-- How: a UnitPositionFrame, the same kind of frame Blizzard's world map uses
-- for the player arrow (GroupMembersDataProvider.lua). The game itself puts
-- the units on it from the map ID we give it, so it works even where addons
-- can't read coordinates (C_Map.GetPlayerMapPosition can be hidden inside
-- instances). The frame covers the journal's map art exactly
-- (frame.dungeonMapArtHolder), since the journal draws Blizzard's 1002x668
-- map layer stretched over that frame.
--
-- Only floors drawn from Blizzard's map art (they have a uiMapID) can show
-- it. The journal's hand-drawn maps of Forever's own dungeons are just
-- pictures with no map ID, so they get nothing.
--
-- Journal surface we rely on (all read only):
--   ForeverDungeonJournal_NS: GetSelectedDungeon(), DUNGEON_MAPS[name].floors,
--     RenderCustomDungeonMap(data, floor) (post-hooked: runs on every redraw),
--     FindMapArtID(name, floorData)
--   ForeverDungeonJournalFrame: dungeonMapPanel, dungeonMapArtHolder, dungeonMapFloor
-- If any of it is missing, the module does nothing and /fui debug says why.

local CHECK_INTERVAL = 1 -- seconds between floor / roster checks while the map shows
local PARTY_SIZE = 12    -- group member dots, like the world map's
local PLAYER_ATLAS = "UI-WorldMapArrow"
local MEMBER_ATLAS = "WhiteCircle-RaidBlips"
local RAID_MEMBER_ATLAS = "WhiteDotCircle-RaidBlips"

local M = {
	key = "dungeonMap",
	title = "DungeonJournal map position",
	defaults = {
		enabled = true, -- show your arrow on the journal's dungeon maps
		party = true,   -- and your group
		size = 24,      -- arrow size, px
	},
	HelpLines = {
		"/fui dmap on | off  (your arrow on DungeonJournal's dungeon maps)",
		"/fui dmap party on | off  (your group's dots on those maps)",
	},
}
ns.DungeonMap = M

local db
local hooked = false
local pos          -- the UnitPositionFrame
local hookedPanel  -- the journal map panel we put OnShow/OnHide hooks on
local mapIDCache = setmetatable({}, { __mode = "k" }) -- [floorData] = map ID or false
local lastKey      -- what's on the frame now, to skip redundant redraws
local status = { reason = "not started" }
local driver = CreateFrame("Frame")

local canaccessvalue = rawget(_G, "canaccessvalue")

---------------------------------------------------------------------------
-- The journal
---------------------------------------------------------------------------
local function FDJ() return rawget(_G, "ForeverDungeonJournal_NS") end
local function Journal() return rawget(_G, "ForeverDungeonJournalFrame") end

local function HasArt(mapID)
	if not (C_Map and C_Map.GetMapArtLayers) then return false end
	local ok, layers = pcall(C_Map.GetMapArtLayers, mapID)
	return ok and type(layers) == "table" and layers[1] ~= nil
end

-- Map ID behind a journal floor, as the journal picks it: its stored
-- uiMapID, or (if this client has no art under that ID) the one the journal
-- finds by name. nil for the journal's own pictures.
local function FloorMapID(dungeon, floorData)
	if type(floorData) ~= "table" or floorData.texture or not floorData.uiMapID then return nil end
	local cached = mapIDCache[floorData]
	if cached ~= nil then return cached or nil end
	local id = floorData.uiMapID
	if not HasArt(id) then
		local fdj = FDJ()
		if fdj and fdj.FindMapArtID then
			local ok, found = pcall(fdj.FindMapArtID, dungeon, floorData)
			if ok and type(found) == "number" then id = found end
		end
	end
	mapIDCache[floorData] = id or false
	return id
end

-- What the journal's map shows now: dungeon name, floor index, floor table, all floors.
local function CurrentFloor()
	local fdj, journal = FDJ(), Journal()
	if not (fdj and journal and fdj.GetSelectedDungeon and fdj.DUNGEON_MAPS) then return nil end
	local dungeon = fdj.GetSelectedDungeon()
	local data = dungeon and fdj.DUNGEON_MAPS[dungeon]
	local floors = data and data.floors
	if type(floors) ~= "table" then return dungeon end
	local index = journal.dungeonMapFloor or 1
	return dungeon, index, floors[index], floors
end

local function BestMap()
	if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
	local ok, id = pcall(C_Map.GetBestMapForUnit, "player")
	if ok and type(id) == "number" then return id end
	return nil
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local function EnsureFrame(holder)
	if pos then
		if pos:GetParent() ~= holder then
			pos:SetParent(holder)
			pos:ClearAllPoints()
			pos:SetAllPoints(holder)
		end
		return pos
	end
	pos = CreateFrame("UnitPositionFrame", nil, holder)
	pos:SetAllPoints(holder)
	-- Above the boss pins (holder + 10) and below the floor buttons (+ 30).
	pos:SetFrameLevel(holder:GetFrameLevel() + 20)
	-- Clicks, the mouse wheel and dragging stay with the journal's map.
	pos:EnableMouse(false)
	-- The minimap's ping, as Blizzard's map uses when it opens.
	pcall(function()
		pos:SetPlayerPingTexture(Enum.PingTextureType.Center, "Interface\\minimap\\UI-Minimap-Ping-Center", 32, 32)
		pos:SetPlayerPingTexture(Enum.PingTextureType.Expand, "Interface\\minimap\\UI-Minimap-Ping-Expand", 32, 32)
		pos:SetPlayerPingTexture(Enum.PingTextureType.Rotation, "Interface\\minimap\\UI-Minimap-Ping-Rotate", 70, 70)
		pos:SetPlayerPingScale(0.65)
	end)
	return pos
end

local function Members()
	if not db.party then return 0, "" end
	if IsInRaid() then return MAX_RAID_MEMBERS or 40, "raid" end
	if IsInGroup() then return MAX_PARTY_MEMBERS or 4, "party" end
	return 0, ""
end

local function AddUnits(mapID)
	pos:SetUiMapID(mapID)
	pos:ClearUnits()
	pos:AddUnit("player", PLAYER_ATLAS, db.size, db.size, 1, 1, 1, 1, 7, true)
	local count, base = Members()
	local atlas = base == "raid" and RAID_MEMBER_ATLAS or MEMBER_ATLAS
	for i = 1, count do
		local unit = base .. i
		if UnitExists(unit) and not UnitIsUnit(unit, "player") then
			local _, class = UnitClass(unit)
			local r, g, b = 1, 1, 1
			if class then r, g, b = GetClassColor(class) end
			pos:AddUnit(unit, atlas, PARTY_SIZE, PARTY_SIZE, r, g, b, 1, 6, false)
		end
	end
	pos:FinalizeUnits()
end

local function Hide(reason)
	status.reason = reason
	if pos and pos:IsShown() then pos:Hide() end
	lastKey = nil
end

-- Called after every journal map redraw, when its map shows or hides, and
-- every CHECK_INTERVAL while it shows.
local function Refresh(ping)
	if not db.enabled then return Hide("off") end
	local journal = Journal()
	local holder = journal and journal.dungeonMapArtHolder
	local panel = journal and journal.dungeonMapPanel
	if not (holder and panel) then return Hide("journal map not built yet") end
	if not panel:IsVisible() then return Hide("journal map not open") end

	local dungeon, index, floorData, floors = CurrentFloor()
	status.dungeon, status.floor = dungeon, index
	status.mapID, status.best = nil, nil
	if not floorData then return Hide("no dungeon map selected") end
	local mapID = FloorMapID(dungeon, floorData)
	status.mapID = mapID
	if not mapID then return Hide("this floor is the journal's own picture (no map ID)") end

	-- Only on the floor you're on: the other floors share the instance's
	-- coordinates, so the arrow would show at your spot on the wrong floor.
	local best = BestMap()
	status.best = best
	if best and best ~= mapID then
		for i, f in ipairs(floors) do
			if FloorMapID(dungeon, f) == best then
				return Hide(("you're on floor %d"):format(i))
			end
		end
		return Hide("you're not in this dungeon")
	end

	local count, base = Members()
	local key = ("%d|%s|%d|%d"):format(mapID, base, count > 0 and GetNumGroupMembers() or 0, db.size)
	EnsureFrame(holder)
	-- Ping when the arrow appears or moves to another map, not on every
	-- redraw (the journal redraws on each mouse wheel zoom step).
	if key ~= lastKey then
		if not lastKey or not lastKey:find("^" .. mapID .. "|") then ping = true end
		AddUnits(mapID)
		lastKey = key
	end
	if not pos:IsShown() then
		pos:Show()
		ping = true
	end
	if ping then pcall(pos.StartPlayerPing, pos, 2, 0.25) end
	status.reason = "shown"
end

local function SafeRefresh(ping)
	local ok, err = pcall(Refresh, ping)
	if not ok then
		ns.SetError("dungeon map", err)
		status.reason = "error"
		if pos then pos:Hide() end
		lastKey = nil
	end
end

local acc = 0
local function OnUpdate(_, dt)
	acc = acc + dt
	if acc < CHECK_INTERVAL then return end
	acc = 0
	SafeRefresh(false)
end

local function HookPanel()
	local journal = Journal()
	local panel = journal and journal.dungeonMapPanel
	if not panel or panel == hookedPanel then return end
	hookedPanel = panel
	panel:HookScript("OnShow", function()
		driver:SetScript("OnUpdate", OnUpdate)
		SafeRefresh(true)
	end)
	panel:HookScript("OnHide", function()
		driver:SetScript("OnUpdate", nil)
		SafeRefresh(false)
	end)
	if panel:IsVisible() then driver:SetScript("OnUpdate", OnUpdate) end
end

local function OnRender()
	if not db then return end
	HookPanel()
	SafeRefresh(false)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
driver:SetScript("OnEvent", function(_, event)
	if event == "GROUP_ROSTER_UPDATE" then lastKey = nil end
	SafeRefresh(false)
end)

local function Attach()
	if hooked then return true end
	local fdj = FDJ()
	if not (fdj and type(fdj.RenderCustomDungeonMap) == "function") then
		status.reason = "DungeonJournal not loaded"
		return false
	end
	if not C_Map then return false end
	hooksecurefunc(fdj, "RenderCustomDungeonMap", OnRender)
	driver:RegisterEvent("GROUP_ROSTER_UPDATE")
	driver:RegisterEvent("ZONE_CHANGED")
	driver:RegisterEvent("ZONE_CHANGED_INDOORS")
	driver:RegisterEvent("ZONE_CHANGED_NEW_AREA")
	driver:RegisterEvent("PLAYER_ENTERING_WORLD")
	hooked = true
	status.reason = "waiting for the journal's map"
	HookPanel()
	SafeRefresh(true)
	return true
end

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------
function M.OnLogin(savedDB)
	db = savedDB
	Attach()
end

function M.OnSettingChanged(savedDB)
	db = savedDB
	lastKey = nil
	if not hooked then Attach() end
	if hooked then SafeRefresh(false) end
end

function M.Slash(savedDB, msg)
	local arg = msg:match("^dmap (%a+)$")
	local party = msg:match("^dmap party (%a+)$")
	if arg == "on" or arg == "off" then
		savedDB.enabled = (arg == "on")
		ns.Msg("position on DungeonJournal maps: " .. arg)
	elseif party == "on" or party == "off" then
		savedDB.party = (party == "on")
		ns.Msg("group on DungeonJournal maps: " .. party)
	else
		return false
	end
	ns.SettingChanged(M)
	if ns.RefreshOptions then ns.RefreshOptions() end
	return true
end

local function MapName(id)
	if not (id and C_Map and C_Map.GetMapInfo) then return "-" end
	local ok, info = pcall(C_Map.GetMapInfo, id)
	return ("%d %s"):format(id, ok and info and info.name or "?")
end

local function Accessible(v)
	return not canaccessvalue or canaccessvalue(v)
end

function M.Debug(savedDB)
	ns.Msg(("enabled: %s | group: %s | size: %d | journal loaded: %s | hooked: %s | state: %s"):format(
		tostring(savedDB.enabled), tostring(savedDB.party), savedDB.size,
		tostring(FDJ() ~= nil), tostring(hooked), tostring(status.reason)))
	local dungeon, index, floorData = CurrentFloor()
	ns.Msg(("  journal map: %s, floor %s (stored uiMapID %s) | drawn on map: %s"):format(
		tostring(dungeon or "-"), tostring(index or "-"),
		tostring(type(floorData) == "table" and floorData.uiMapID or "-"), MapName(status.mapID)))
	local best = BestMap()
	local inInstance, instanceType = IsInInstance()
	ns.Msg(("  you: map %s | in instance: %s (%s)"):format(MapName(best), tostring(inInstance), tostring(instanceType)))
	-- Whether addons may read your position here (the arrow doesn't need it).
	if best and C_Map.GetPlayerMapPosition then
		local ok, p = pcall(C_Map.GetPlayerMapPosition, best, "player")
		local text
		if not ok then text = "error: " .. tostring(p)
		elseif p == nil then text = "nil (hidden from addons here)"
		elseif not Accessible(p) then text = "secret"
		else
			local x, y = p:GetXY()
			text = ("%.3f, %.3f"):format(x, y)
		end
		ns.Msg("  C_Map.GetPlayerMapPosition: " .. text)
	end
	if pos then
		ns.Msg(("  arrow frame: %s | ui map %s | size %.0fx%.0f"):format(
			pos:IsVisible() and "visible" or "hidden", tostring(pos:GetUiMapID()),
			pos:GetWidth() or 0, pos:GetHeight() or 0))
	end
end

ns.RegisterModule(M)
