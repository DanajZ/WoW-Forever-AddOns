local _, ns = ...

-- Flight progress
--
-- A bar during flight master flights: how far along the route you are, where
-- you're going and roughly how long until you land.
--
-- The route is read when you pick a destination (a post-hook on TakeTaxiNode,
-- while the flight map is still open): the hops from GetNumRoutes /
-- TaxiGetNodeSlot and each node's spot from C_TaxiMap.GetAllTaxiNodes,
-- converted to world yards. In flight, the player's position is projected onto
-- that line to get the fraction flown. Flights follow curves, so the straight
-- line is only a guide; every finished flight's real duration is saved per
-- route, and the next flight on that route uses it.
--
-- The bar looks like Blizzard's breath/fatigue timer (MirrorTimer.xml). It
-- can't join Edit Mode as a system without tainting it, so it shows a preview
-- while Edit Mode is open and can be dragged then.

local DEFAULT_SPEED = 29   -- yards/second along the straight-line route, until we've learned one
local ARRIVE_YARDS = 250   -- landing this close to the destination counts as a finished flight
local START_WAIT = 15      -- seconds to wait for the flight to start after picking a destination
local TICK = 0.1
local MAX_FLIGHT = 1800     -- seconds: no real flight is longer; anything above is a logout or sleep mid-flight
local MIN_SPEED, MAX_SPEED = 8, 80   -- yards/second along the route: outside this a duration is not a real flight

local M = {
	key = "flightProgress",
	title = "Flight progress",
	defaults = {
		enabled = false,
		scale = 100,
		point = "TOP", relPoint = "TOP", x = 0, y = -200,
	},
	HelpLines = {
		"/gilt flight on | off  (flight progress bar)",
		"/gilt flight reset  (put the bar back in its default spot)",
		"/gilt flight forget  (forget the learned flight times)",
	},
}
ns.FlightProgress = M

local db
local data      -- GiltEdgeDB.flightData: learned times and the flight in progress (kept apart from the settings so Defaults doesn't wipe it)
local frame, bar, text
local driver
local pending   -- route picked on the flight map, waiting for the flight to start
local flight    -- the flight in progress
local preview = false
local loginTime = 0
local watchUntil = 0

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function FormatTime(sec)
	sec = math.max(0, math.floor(sec + 0.5))
	if sec >= 3600 then
		return ("%d:%02d:%02d"):format(math.floor(sec / 3600), math.floor(sec / 60) % 60, sec % 60)
	end
	return ("%d:%02d"):format(math.floor(sec / 60), sec % 60)
end

local function EditModeOpen()
	return EditModeManagerFrame and EditModeManagerFrame:IsShown() or false
end

local function WorldPos(mapID, pos)
	local cont, wp = C_Map.GetWorldPosFromMapPos(mapID, pos)
	if cont and wp then
		local x, y = wp:GetXY()
		return cont, x, y
	end
end

local function PlayerWorldPos()
	local mapID = C_Map.GetBestMapForUnit("player")
	if not mapID then return end
	local pos = C_Map.GetPlayerMapPosition(mapID, "player")
	if not pos then return end
	return WorldPos(mapID, pos)
end

---------------------------------------------------------------------------
-- Reading the route from the open flight map
---------------------------------------------------------------------------
-- Maps whose taxi node list may hold the route: the flight map's, the taxi
-- map's, then the continent you're on.
local function CandidateMaps()
	local maps = {}
	if FlightMapFrame and FlightMapFrame:IsShown() and FlightMapFrame.GetMapID then
		maps[#maps + 1] = FlightMapFrame:GetMapID()
	end
	if GetTaxiMapID then
		maps[#maps + 1] = GetTaxiMapID()
	end
	local id = C_Map.GetBestMapForUnit("player")
	for _ = 1, 10 do
		local info = id and C_Map.GetMapInfo(id)
		if not info then break end
		if info.mapType == Enum.UIMapType.Continent then
			maps[#maps + 1] = id
			break
		end
		id = info.parentMapID
	end
	return maps
end

-- Taxi slots along the route to `slot`: the start, then each hop's end.
local function RouteSlots(slot)
	local slots = {}
	local hops = GetNumRoutes and GetNumRoutes(slot) or 0
	if hops > 0 and TaxiGetNodeSlot then
		slots[1] = TaxiGetNodeSlot(slot, 1, true)
		for hop = 1, hops do
			slots[#slots + 1] = TaxiGetNodeSlot(slot, hop, false)
		end
	end
	return slots
end

local function ReadRoute(slot)
	local slots = RouteSlots(slot)
	for _, mapID in ipairs(CandidateMaps()) do
		local nodes = mapID and C_TaxiMap.GetAllTaxiNodes(mapID)
		if nodes and #nodes > 0 then
			local bySlot, current = {}, nil
			for _, node in ipairs(nodes) do
				bySlot[node.slotIndex] = node
				if node.state == Enum.FlightPathState.Current then current = node end
			end
			local dest = bySlot[slot]
			if dest then
				if #slots < 2 and current then
					slots = { current.slotIndex, slot } -- no hop info: straight from here
				end
				local route = { points = {}, length = 0, cum = {}, mapID = mapID, hops = #slots - 1 }
				local ok = #slots >= 2
				for i, s in ipairs(slots) do
					local node = bySlot[s]
					local cont, x, y
					if node then cont, x, y = WorldPos(mapID, node.position) end
					if not x then ok = false break end
					route.continent = route.continent or cont
					route.points[i] = { x = x, y = y }
				end
				local src = bySlot[slots[1]] or current
				route.dest = dest.name
				route.src = src and src.name or "?"
				route.key = (src and src.nodeID or "?") .. ">" .. dest.nodeID
				if ok then
					for i = 1, #route.points - 1 do
						local a, b = route.points[i], route.points[i + 1]
						route.cum[i] = route.length
						route.length = route.length + math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
					end
				else
					route.points, route.cum, route.length = nil, nil, 0 -- times still work by route key
				end
				return route
			end
		end
	end
end

-- When the node list can't give a route: names only, from the classic taxi
-- functions. No positions, so the bar runs on time (learned per route).
local function NameOnlyRoute(slot)
	if not TaxiNodeName then return end
	local dest = TaxiNodeName(slot)
	if not dest or dest == "" then return end
	local src = "?"
	if NumTaxiNodes and TaxiNodeGetType then
		for i = 1, NumTaxiNodes() do
			if TaxiNodeGetType(i) == "CURRENT" then src = TaxiNodeName(i) or "?" break end
		end
	end
	return { src = src, dest = dest, key = src .. ">" .. dest, length = 0, hops = 0 }
end

-- A flight we didn't see start (turned on mid-flight, or a /reload that lost
-- the saved one): no destination, the bar just counts time flown.
local function UnknownRoute()
	return { src = "?", dest = "Flying", length = 0, hops = 0, unknown = true }
end

---------------------------------------------------------------------------
-- Bar
---------------------------------------------------------------------------
local function SavePosition()
	local point, _, relPoint, x, y = frame:GetPoint(1)
	db.point, db.relPoint, db.x, db.y = point, relPoint, math.floor(x + 0.5), math.floor(y + 0.5)
end

local function ApplyPosition()
	frame:ClearAllPoints()
	frame:SetPoint(db.point, UIParent, db.relPoint, db.x, db.y)
	frame:SetScale((db.scale or 100) / 100)
end

local function CreateBar()
	frame = CreateFrame("Frame", "GiltEdgeFlightProgress", UIParent)
	frame:SetSize(206, 32)
	frame:SetFrameStrata("MEDIUM")
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	frame:EnableMouse(false)
	frame:RegisterForDrag("LeftButton")
	frame:Hide()

	-- Same pieces and offsets as MirrorTimerTemplate.
	bar = CreateFrame("StatusBar", nil, frame)
	bar:SetSize(195, 13)
	bar:SetPoint("TOP", 0, -2)
	local fill = bar:CreateTexture(nil, "ARTWORK")
	fill:SetAtlas("ui-castingbar-filling-standard")
	bar:SetStatusBarTexture(fill)
	bar:SetMinMaxValues(0, 1)
	bar:SetValue(0)
	bar:SetFrameLevel(frame:GetFrameLevel() + 1)

	local textBorder = frame:CreateTexture(nil, "BACKGROUND", nil, 0)
	textBorder:SetAtlas("ui-castingbar-textbox")
	textBorder:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
	textBorder:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, -14)
	local bg = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
	bg:SetAtlas("ui-castingbar-background")
	bg:SetPoint("TOPLEFT", bar, "TOPLEFT", -1, 1)
	bg:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 1, -1)

	-- Border and text above the fill.
	local over = CreateFrame("Frame", nil, frame)
	over:SetAllPoints()
	over:SetFrameLevel(frame:GetFrameLevel() + 2)
	local border = over:CreateTexture(nil, "OVERLAY")
	border:SetAtlas("ui-castingbar-frame")
	border:SetPoint("TOPLEFT", bar, "TOPLEFT", -2, 2)
	border:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 2, -2)
	text = over:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	text:SetJustifyH("CENTER")
	text:SetJustifyV("MIDDLE")
	text:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, 0)
	text:SetPoint("BOTTOMRIGHT", textBorder, "BOTTOMRIGHT", 0, 2)
	text:SetWordWrap(false)

	frame:SetScript("OnDragStart", function(self)
		if preview then self:StartMoving() end
	end)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		self:SetUserPlaced(false) -- we save the spot ourselves
		SavePosition()
	end)
	frame:SetScript("OnEnter", function(self)
		if not preview then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, "Flight progress")
		GameTooltip_AddNormalLine(GameTooltip, "Drag to move. Shown during flight master flights.")
		GameTooltip:Show()
	end)
	frame:SetScript("OnLeave", GameTooltip_Hide)
	ApplyPosition()
end

---------------------------------------------------------------------------
-- Flight tracking
---------------------------------------------------------------------------
-- Fraction of the straight-line route flown, from the player's position. The
-- search starts at the last segment and looks at most two ahead, so a route
-- that doubles back doesn't jump forward.
local function PositionFraction()
	if not (flight.points and flight.length > 0) then return end
	local cont, px, py = PlayerWorldPos()
	if not px or cont ~= flight.continent then return end
	local pts = flight.points
	local first = flight.seg or 1
	local bestSeg, bestD, bestAlong
	for i = first, math.min(first + 2, #pts - 1) do
		local a, b = pts[i], pts[i + 1]
		local dx, dy = b.x - a.x, b.y - a.y
		local len2 = dx * dx + dy * dy
		local t = 0
		if len2 > 0 then
			t = math.max(0, math.min(1, ((px - a.x) * dx + (py - a.y) * dy) / len2))
		end
		local cx, cy = a.x + t * dx, a.y + t * dy
		local d = (px - cx) ^ 2 + (py - cy) ^ 2
		if not bestD or d < bestD then
			bestSeg, bestD, bestAlong = i, d, flight.cum[i] + t * math.sqrt(len2)
		end
	end
	flight.seg = bestSeg
	local last = pts[#pts]
	flight.toDest = math.sqrt((px - last.x) ^ 2 + (py - last.y) ^ 2)
	flight.frac = math.max(flight.frac or 0, bestAlong / flight.length)
	return flight.frac
end

local function Speed()
	return (data.speed and data.speed > 0) and data.speed or DEFAULT_SPEED
end

-- Returns bar value (0-1), seconds left and whether that's a learned time.
local function Estimate(elapsed)
	local known = flight.key and data.times[flight.key]
	local frac = PositionFraction()
	if known then
		return math.min(1, elapsed / known), known - elapsed, true
	end
	local remaining
	if frac and frac >= 0.1 and elapsed >= 15 then
		remaining = elapsed * (1 - frac) / frac
	elseif flight.length > 0 then
		remaining = flight.length / Speed() - elapsed
	end
	if not frac and remaining then
		frac = elapsed / (elapsed + math.max(remaining, 1))
	end
	return frac or 0, remaining, false
end

-- Sets "<dest> - <suffix>" so the suffix (the time) always shows: a name too
-- long for the bar loses its ", Zone" part first, then letters at the end.
-- The last fitting name is cached, since the time only gets shorter.
local fitCache = {}
local function SetLabel(dest, suffix)
	local tail = " - " .. suffix
	if fitCache.dest == dest and fitCache.short then
		text:SetText(fitCache.short .. tail)
		if not text:IsTruncated() then return end
	end
	text:SetText(dest .. tail)
	if not text:IsTruncated() then return end
	fitCache.dest = dest
	local short = dest:match("^(.-),") or dest
	fitCache.short = short
	text:SetText(short .. tail)
	if not text:IsTruncated() then return end
	-- Whole UTF-8 characters, so we never cut one in half.
	local chars = {}
	for c in short:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = c end
	for n = #chars - 1, 1, -1 do
		local cut = table.concat(chars, "", 1, n):gsub("[%s,%-]+$", "") .. "..."
		fitCache.short = cut
		text:SetText(cut .. tail)
		if not text:IsTruncated() then return end
	end
end

local function UpdateBar()
	if preview then
		bar:SetValue(0.6)
		text:SetText("Flight progress (drag to move)")
		frame:Show()
		return
	end
	if not (flight and db.enabled) then
		frame:Hide()
		return
	end
	local elapsed = GetTime() - flight.startGT
	local value, remaining, learned = Estimate(elapsed)
	local eta
	if flight.unknown then
		value = (elapsed % 60) / 60 -- no route: sweep once a minute so it's visibly alive
	end
	bar:SetValue(value)
	if not remaining then
		eta = FormatTime(elapsed) .. " flown"
	elseif remaining <= 0 then
		eta = "landing"
	else
		eta = (learned and "" or "~") .. FormatTime(remaining)
	end
	SetLabel(flight.dest or "?", eta)
	frame:Show()
end

local function StartFlight(route)
	flight = route
	flight.startGT = GetTime()
	flight.startTime = time()
	flight.frac, flight.seg = 0, 1
	data.current = flight
	ns.Trace(("flight: %s -> %s, %d hops, %.0f yd, known %s"):format(flight.src, flight.dest,
		flight.hops or 0, flight.length, tostring(flight.key and data.times[flight.key])))
end

local function FinishFlight()
	local duration = GetTime() - flight.startGT
	local arrived = flight.key and not flight.early
		and (flight.toDest == nil or flight.toDest <= ARRIVE_YARDS)
		and duration > 5
		and duration <= MAX_FLIGHT   -- a flight that spanned a logout or the computer sleeping
		and not flight.unreliable
		and (flight.length <= 0 or (flight.length / duration >= MIN_SPEED and flight.length / duration <= MAX_SPEED))
	if arrived then
		data.times[flight.key] = math.floor(duration + 0.5)
		if flight.length > 0 and not flight.resumed then
			local s = flight.length / duration
			data.speed = (data.speed and data.speed > 0) and (data.speed * 0.7 + s * 0.3) or s
		end
	end
	ns.Trace(("flight ended: %s, %.0fs, %s, %.0f yd from dest"):format(flight.dest or "?", duration,
		arrived and "saved" or (flight.early and "landed early" or "not at destination"), flight.toDest or -1))
	flight, data.current = nil, nil
end

local function Tick()
	local onTaxi = UnitOnTaxi("player")
	if flight then
		if onTaxi then
			UpdateBar()
		elseif not (flight.resumed and GetTime() - loginTime < 5) then
			FinishFlight()
			UpdateBar()
		end
	elseif pending then
		if onTaxi then
			StartFlight(pending)
			pending = nil
			UpdateBar()
		elseif GetTime() - pending.asked > START_WAIT then
			pending = nil
		end
	elseif onTaxi then
		StartFlight(UnknownRoute())
		UpdateBar()
	end
	if not (flight or pending) and GetTime() > watchUntil then driver:Hide() end
end

-- `grace`: keep checking that long even with no flight known yet (control
-- loss can come a moment before UnitOnTaxi turns true).
local function Watch(grace)
	if not (driver and db.enabled) then return end
	if grace then watchUntil = math.max(watchUntil, GetTime() + grace) end
	driver:Show()
end

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------
local function OnTakeTaxiNode(slot)
	if not db.enabled then return end
	local route = ReadRoute(slot)
	if not route then
		route = NameOnlyRoute(slot)
		ns.Trace("flight: couldn't read the route to slot " .. tostring(slot)
			.. (route and (", using names only: " .. route.key) or ""))
		if not route then return end -- the taxi watch still shows an unknown flight
	end
	route.asked = GetTime()
	pending = route
	Watch()
end

local function OnEditMode()
	preview = db.enabled and EditModeOpen()
	frame:EnableMouse(preview)
	UpdateBar()
end

function M.OnLogin(savedDB)
	db = savedDB
	loginTime = GetTime()
	if type(GiltEdgeDB.flightData) ~= "table" then GiltEdgeDB.flightData = {} end
	data = GiltEdgeDB.flightData
	if type(data.times) ~= "table" then data.times = {} end
	if type(data.speed) ~= "number" then data.speed = 0 end
	-- drop wrong values saved by older versions (a flight left running across a logout saved hours)
	for key, secs in pairs(data.times) do
		if type(secs) ~= "number" or secs <= 0 or secs > MAX_FLIGHT then data.times[key] = nil end
	end
	if data.speed ~= 0 and (data.speed < MIN_SPEED or data.speed > MAX_SPEED) then data.speed = 0 end

	CreateBar()
	driver = CreateFrame("Frame")
	driver:Hide()
	local acc = 0
	driver:SetScript("OnUpdate", function(_, elapsed)
		acc = acc + elapsed
		if acc < TICK then return end
		acc = 0
		ns.Try("flight tick", Tick)
	end)

	if TakeTaxiNode then
		hooksecurefunc("TakeTaxiNode", function(slot) ns.Try("flight route", OnTakeTaxiNode, slot) end)
	else
		ns.SetError("flight setup", "TakeTaxiNode not found on this client")
	end
	if TaxiRequestEarlyLanding then
		hooksecurefunc("TaxiRequestEarlyLanding", function()
			if flight then flight.early = true end
		end)
	end
	-- Catch flights the TakeTaxiNode hook missed.
	driver:RegisterEvent("PLAYER_CONTROL_LOST")
	driver:SetScript("OnEvent", function() Watch(3) end)
	if EditModeManagerFrame then
		EditModeManagerFrame:HookScript("OnShow", function() ns.Try("flight edit mode", OnEditMode) end)
		EditModeManagerFrame:HookScript("OnHide", function() ns.Try("flight edit mode", OnEditMode) end)
	end

	-- A flight that was going on before a /reload.
	local cur = data.current
	if type(cur) == "table" and (cur.key or cur.unknown) and cur.startTime then
		flight = cur
		local elapsed = time() - cur.startTime
		if math.abs((GetTime() - (cur.startGT or 0)) - elapsed) > 3 then
			-- Logged out mid-flight (a /reload keeps GetTime going, a relog doesn't): this flight is never
			-- learned from, so the last time saved for the route stays as it was. The bar keeps the real
			-- time since take-off, unless that is longer than any flight (hours offline): then it counts from now.
			cur.unreliable = true
			if elapsed > MAX_FLIGHT then cur.startGT = GetTime() end
		end
		if elapsed > MAX_FLIGHT then cur.unreliable = true end
		cur.resumed = true
		cur.length = cur.length or 0
		Watch()
	else
		data.current = nil
		if UnitOnTaxi("player") then Watch(1) end
	end
end

function M.OnSettingChanged(savedDB)
	db = savedDB
	if not frame then return end
	ApplyPosition()
	if db.enabled then
		if flight then Watch() elseif UnitOnTaxi("player") then Watch(1) end
	else
		pending = nil
	end
	OnEditMode()
end

function M.ResetPosition()
	for _, k in ipairs({ "point", "relPoint", "x", "y" }) do db[k] = M.defaults[k] end
	if frame then ApplyPosition() end
end

function M.Slash(savedDB, msg)
	local cmd = msg:match("^flight%s+(%a+)$")
	if not cmd then return end
	if cmd == "on" or cmd == "off" then
		savedDB.enabled = (cmd == "on")
		ns.SettingChanged(M)
		ns.Msg("flight progress bar " .. (savedDB.enabled and "on" or "off") .. ".")
	elseif cmd == "reset" then
		M.ResetPosition()
		ns.Msg("flight progress bar moved back to its default spot.")
	elseif cmd == "forget" then
		wipe(data.times)
		data.speed = 0
		ns.Msg("learned flight times forgotten.")
	else
		return
	end
	if ns.RefreshOptions then ns.RefreshOptions() end
	return true
end

function M.Debug(savedDB)
	local n = 0
	for _ in pairs(data and data.times or {}) do n = n + 1 end
	ns.Msg(("enabled: %s | on taxi: %s | learned routes: %d | speed: %.1f yd/s%s | edit mode preview: %s"):format(
		tostring(savedDB.enabled), tostring(UnitOnTaxi("player")), n, data and Speed() or 0,
		(data and data.speed > 0) and "" or " (default)", tostring(preview)))
	ns.Msg(("position: %s %s %d %d | scale %d%%"):format(savedDB.point, savedDB.relPoint, savedDB.x, savedDB.y, savedDB.scale))
	local f = flight or pending
	if f then
		ns.Msg(("%s: %s -> %s | key %s | map %s | hops %s | %.0f yd | flown %.0f%% | %.0f yd to go | known time %s"):format(
			flight and "flying" or "pending", tostring(f.src), tostring(f.dest), tostring(f.key), tostring(f.mapID),
			tostring(f.hops), f.length or 0, (f.frac or 0) * 100, f.toDest or -1, tostring(data.times[f.key])))
	else
		ns.Msg("no flight.")
	end
end

ns.RegisterModule(M)
