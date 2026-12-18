local _, ns = ...

-- Where you can walk from one zone into the next: { uiMapID, x, y (percent), uiMapID it leads to }.
-- A crossing may add the spot where it comes out, { uiMapID, x, y, uiMapID it leads to, x, y }, when the
-- two zone maps don't line up there (a tunnel): it is then two points joined by a short hop.
-- One point per way through; it counts in both zones (Travel.lua). Every point was measured in-game
-- for this addon (Dec 2026), by hovering the road, pass, gate or lift on the Blizzard world map of the
-- first zone and reading the cursor position. A few yards off doesn't matter: a route only needs to
-- go through the right place. Zones with no crossing between them fall back to a straight line,
-- counted slower. Checked to have none: Elwynn Forest-Duskwood, Arathi Highlands-The Hinterlands,
-- Alterac Mountains-Silverpine Forest, Darkshore-Felwood/Moonglade.
ns.CROSSINGS = {
	-- Eastern Kingdoms
	{ 1429, 32.2, 49.2, 1453 },  -- Elwynn Forest to Stormwind City
	{ 1429, 20.5, 80.1, 1436 },  -- Elwynn Forest to Westfall
	{ 1429, 98.2, 72.0, 1433 },  -- Elwynn Forest to Redridge Mountains
	{ 1436, 68.3, 63.3, 1431 },  -- Westfall to Duskwood
	{ 1431, 94.1, 11.4, 1433 },  -- Duskwood to Redridge Mountains
	{ 1431, 45.0, 85.0, 1434 },  -- Duskwood to Stranglethorn Vale
	{ 1431, 88.7, 41.0, 1430 },  -- Duskwood to Deadwind Pass
	{ 1433, 42.2, 9.2, 1428 },  -- Redridge Mountains to Burning Steppes
	{ 1433, 97.4, 68.6, 1435 },  -- Redridge Mountains to Swamp of Sorrows
	{ 1435, 4.3, 62.2, 1430 },  -- Swamp of Sorrows to Deadwind Pass
	{ 1435, 33.1, 75.2, 1419 },  -- Swamp of Sorrows to Blasted Lands
	{ 1428, 30.0, 43.5, 1427 },  -- Burning Steppes to Searing Gorge (through Blackrock Mountain)
	{ 1427, 78.4, 16.6, 1432 },  -- Searing Gorge to Loch Modan (the gate)
	{ 1427, 67.7, 53.2, 1418, 6.6, 61.6 },  -- Searing Gorge to Badlands (at Grimesilt Dig Site, inside the zone; comes out at the south end of the Badlands road)
	{ 1432, 25.0, 9.3, 1437, 54.1, 71.8 },  -- Loch Modan to Wetlands (North Gate Pass; comes out at the Dun Algaz tunnel)
	{ 1432, 47.2, 82.1, 1418, 48.9, 12.8 },  -- Loch Modan to Badlands (comes out at the north end of the Badlands road)
	{ 1432, 18.5, 16.6, 1426 },  -- Loch Modan to Dun Morogh (the tunnel)
	{ 1426, 52.2, 36.8, 1455 },  -- Dun Morogh to Ironforge
	{ 1437, 51.1, 11.5, 1417 },  -- Wetlands to Arathi Highlands (Thandol Span road north of Dun Modr)
	{ 1417, 21.0, 30.4, 1424 },  -- Arathi Highlands to Hillsbrad Foothills (gate in Thoradin's Wall)
	{ 1424, 55.1, 13.7, 1416 },  -- Hillsbrad Foothills to Alterac Mountains
	{ 1424, 12.1, 45.7, 1421 },  -- Hillsbrad Foothills to Silverpine Forest
	{ 1424, 85.6, 31.9, 1425 },  -- Hillsbrad Foothills to The Hinterlands
	{ 1416, 80.6, 33.3, 1422 },  -- Alterac Mountains to Western Plaguelands
	{ 1421, 67.5, 5.6, 1420 },  -- Silverpine Forest to Tirisfal Glades
	{ 1420, 61.8, 63.7, 1458 },  -- Tirisfal Glades to Undercity (Ruins of Lordaeron)
	{ 1420, 84.8, 70.2, 1422 },  -- Tirisfal Glades to Western Plaguelands (The Bulwark)
	{ 1422, 69.4, 50.6, 1423 },  -- Western Plaguelands to Eastern Plaguelands
	{ 1422, 67.8, 88.4, 1425 },  -- Western Plaguelands to The Hinterlands
	-- Kalimdor
	{ 1438, 36.8, 55.2, 1457 },  -- Teldrassil to Darnassus
	{ 1439, 27.3, 94.5, 1440 },  -- Darkshore to Ashenvale
	{ 1439, 36.2, 97.9, 1440 },  -- Darkshore to Ashenvale
	{ 1439, 41.7, 96.8, 1440 },  -- Darkshore to Ashenvale
	{ 1440, 59.2, 38.3, 1448 },  -- Ashenvale to Felwood
	{ 1440, 93.0, 46.4, 1447 },  -- Ashenvale to Azshara
	{ 1440, 42.4, 72.9, 1442 },  -- Ashenvale to Stonetalon Mountains (Talondeep Path)
	{ 1440, 68.8, 87.9, 1413 },  -- Ashenvale to The Barrens
	{ 1448, 64.9, 7.7, 1450 },  -- Felwood to Moonglade (Timbermaw Hold, same point as Winterspring)
	{ 1448, 64.9, 7.7, 1452 },  -- Felwood to Winterspring
	{ 1411, 45.0, 11.5, 1454 },  -- Durotar to Orgrimmar (city gate)
	{ 1411, 35.2, 42.4, 1413 },  -- Durotar to The Barrens (bridge west of Razor Hill)
	{ 1413, 41.6, 59.9, 1412 },  -- The Barrens to Mulgore
	{ 1413, 35.5, 28.1, 1442 },  -- The Barrens to Stonetalon Mountains
	{ 1413, 50.5, 78.2, 1445 },  -- The Barrens to Dustwallow Marsh
	{ 1413, 44.4, 93.9, 1441 },  -- The Barrens to Thousand Needles (the Great Lift)
	{ 1412, 41.1, 30.4, 1456 },  -- Mulgore to Thunder Bluff (lift)
	{ 1412, 36.4, 37.9, 1456 },  -- Mulgore to Thunder Bluff (lift)
	{ 1442, 29.1, 82.2, 1443 },  -- Stonetalon Mountains to Desolace
	{ 1443, 42.0, 95.4, 1444 },  -- Desolace to Feralas (road south past Gelkis Village)
	{ 1444, 90.3, 42.0, 1441 },  -- Feralas to Thousand Needles
	{ 1441, 75.3, 96.8, 1446 },  -- Thousand Needles to Tanaris (south edge of the Shimmering Flats)
	{ 1446, 26.7, 55.8, 1449 },  -- Tanaris to Un'Goro Crater (through Thistleshrub Valley)
	{ 1449, 29.7, 22.4, 1451 },  -- Un'Goro Crater to Silithus (north-west path up out of the crater)
	-- Forever's own zones
	{ 2548, 31.6, 28.6, 1418 },  -- Riverglades to Badlands
	{ 2548, 15.4, 70.7, 1433 },  -- Riverglades to Redridge Mountains
	{ 2548, 25.4, 74.6, 1433 },  -- Riverglades to Redridge Mountains
}
