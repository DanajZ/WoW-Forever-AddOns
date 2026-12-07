local _, ns = ...

-- Where you can walk from one zone into the next: { uiMapID, x, y (percent), uiMapID it leads to }.
-- The zone-crossing arrows Leatrix_Maps draws for this client (Leatrix_Maps_Icons.lua). Walking
-- from zone to zone goes through these (Travel.lua): a straight line across a zone border can
-- run over mountains with no way through (the Hinterlands and Arathi Highlands only meet by air).
-- Not every open border has an arrow; zones with no crossing between them fall back to a straight
-- line, counted slower. Add one here when a route crosses where there's no way through.
ns.CROSSINGS = {
	-- Alterac Mountains
	{ 1416, 80.7, 34.2, 1422 },  -- to Western Plaguelands
	{ 1416, 51.8, 68.8, 1424 },  -- to Hillsbrad Foothills
	{ 1416, 81.7, 77.5, 1424 },  -- to Hillsbrad Foothills
	-- Arathi Highlands
	{ 1417, 45.4, 88.9, 1437 },  -- to Wetlands
	{ 1417, 20.9, 30.6, 1424 },  -- to Hillsbrad Foothills
	-- Badlands
	{ 1418, 51.1, 14.8, 1432 },  -- to Loch Modan
	{ 1418, 5.3, 61.1, 1427 },  -- to Searing Gorge
	{ 1418, 54.8, 92.5, 2548 },  -- to Riverglades
	-- Blasted Lands
	{ 1419, 52.2, 10.7, 1435 },  -- to Swamp of Sorrows
	-- Tirisfal Glades
	{ 1420, 83.4, 70.6, 1422 },  -- to Western Plaguelands
	{ 1420, 61.9, 65.0, 1458 },  -- to Undercity
	{ 1420, 54.9, 72.7, 1421 },  -- to Silverpine Forest
	-- Silverpine Forest
	{ 1421, 66.3, 79.8, 1424 },  -- to Hillsbrad Foothills
	{ 1421, 67.7, 5.0, 1420 },  -- to Tirisfal Glades
	-- Western Plaguelands
	{ 1422, 44.1, 87.1, 1416 },  -- to Alterac Mountains
	{ 1422, 28.6, 57.5, 1420 },  -- to Tirisfal Glades
	{ 1422, 69.7, 50.3, 1423 },  -- to Eastern Plaguelands
	{ 1422, 65.3, 86.4, 1425 },  -- to The Hinterlands
	-- Eastern Plaguelands
	{ 1423, 11.8, 61.5, 1422 },  -- to Western Plaguelands
	-- Hillsbrad Foothills
	{ 1424, 84.6, 31.8, 1425 },  -- to The Hinterlands
	{ 1424, 54.8, 11.3, 1416 },  -- to Alterac Mountains
	{ 1424, 13.7, 46.2, 1421 },  -- to Silverpine Forest
	{ 1424, 81.0, 56.1, 1417 },  -- to Arathi Highlands
	{ 1424, 75.5, 24.6, 1416 },  -- to Alterac Mountains
	-- The Hinterlands
	{ 1425, 24.1, 30.4, 1422 },  -- to Western Plaguelands
	{ 1425, 6.4, 61.5, 1424 },  -- to Hillsbrad Foothills
	-- Dun Morogh
	{ 1426, 84.3, 31.1, 1432 },  -- to Loch Modan
	{ 1426, 82.2, 53.5, 1432 },  -- to Loch Modan
	{ 1426, 30.5, 34.5, 1437 },  -- to Wetlands
	{ 1426, 53.3, 35.1, 1455 },  -- to Ironforge
	-- Searing Gorge
	{ 1427, 78.5, 17.4, 1432 },  -- to Loch Modan
	{ 1427, 33.6, 79.0, 1428 },  -- to Burning Steppes
	{ 1427, 68.8, 53.9, 1418 },  -- to Badlands
	-- Burning Steppes
	{ 1428, 78.3, 77.8, 1433 },  -- to Redridge Mountains
	{ 1428, 31.9, 50.4, 1427 },  -- to Searing Gorge
	-- Elwynn Forest
	{ 1429, 21.0, 79.6, 1436 },  -- to Westfall
	{ 1429, 93.2, 72.3, 1433 },  -- to Redridge Mountains
	{ 1429, 32.2, 49.7, 1453 },  -- to Stormwind City
	-- Deadwind Pass
	{ 1430, 32.0, 35.3, 1431 },  -- to Duskwood
	{ 1430, 58.8, 42.2, 1435 },  -- to Swamp of Sorrows
	-- Duskwood
	{ 1431, 7.9, 63.8, 1436 },  -- to Westfall
	{ 1431, 44.6, 87.9, 1434 },  -- to Stranglethorn Vale
	{ 1431, 94.2, 10.3, 1433 },  -- to Redridge Mountains
	{ 1431, 88.4, 40.9, 1430 },  -- to Deadwind Pass
	-- Loch Modan
	{ 1432, 18.4, 83.0, 1427 },  -- to Searing Gorge
	{ 1432, 20.4, 17.4, 1426 },  -- to Dun Morogh
	{ 1432, 46.8, 76.9, 1418 },  -- to Badlands
	{ 1432, 21.5, 66.2, 1426 },  -- to Dun Morogh
	{ 1432, 25.4, 10.9, 1437 },  -- to Wetlands
	-- Redridge Mountains
	{ 1433, 2.2, 90.6, 1431 },  -- to Duskwood
	{ 1433, 3.0, 72.3, 1429 },  -- to Elwynn Forest
	{ 1433, 41.7, 7.1, 1428 },  -- to Burning Steppes
	{ 1433, 44.8, 9.8, 2548 },  -- to Riverglades
	{ 1433, 66.4, 18.6, 2548 },  -- to Riverglades
	{ 1433, 96.5, 70.1, 1435 },  -- to Swamp of Sorrows
	-- Stranglethorn Vale
	{ 1434, 39.2, 6.5, 1431 },  -- to Duskwood
	-- Swamp of Sorrows
	{ 1435, 3.7, 61.1, 1430 },  -- to Deadwind Pass
	{ 1435, 33.4, 74.8, 1419 },  -- to Blasted Lands
	-- Westfall
	{ 1436, 62.0, 17.9, 1429 },  -- to Elwynn Forest
	{ 1436, 67.9, 62.8, 1431 },  -- to Duskwood
	-- Wetlands
	{ 1437, 51.3, 10.3, 1417 },  -- to Arathi Highlands
	{ 1437, 56.0, 70.3, 1432 },  -- to Loch Modan
	-- Stormwind City
	{ 1453, 74.5, 92.3, 1429 },  -- to Elwynn Forest
	-- Ironforge
	{ 1455, 21.9, 77.5, 1426 },  -- to Dun Morogh
	-- Undercity
	{ 1458, 66.2, 5.2, 1420 },  -- to Tirisfal Glades
	-- Riverglades
	{ 2548, 32.0, 30.2, 1418 },  -- to Badlands
	{ 2548, 16.3, 69.0, 1433 },  -- to Redridge Mountains
	{ 2548, 25.3, 72.8, 1433 },  -- to Redridge Mountains
	-- Durotar
	{ 1411, 35.1, 42.4, 1413 },  -- to The Barrens
	{ 1411, 45.5, 12.3, 1454 },  -- to Orgrimmar
	-- Mulgore
	{ 1412, 64.9, 64.0, 1413 },  -- to The Barrens
	{ 1412, 38.4, 40.8, 1456 },  -- to Thunder Bluff
	{ 1412, 39.5, 29.4, 1456 },  -- to Thunder Bluff
	{ 1412, 42.3, 29.8, 1456 },  -- to Thunder Bluff
	{ 1412, 35.5, 36.0, 1456 },  -- to Thunder Bluff
	-- The Barrens
	{ 1413, 41.2, 58.6, 1412 },  -- to Mulgore
	{ 1413, 49.8, 78.4, 1445 },  -- to Dustwallow Marsh
	{ 1413, 44.1, 91.5, 1441 },  -- to Thousand Needles
	{ 1413, 36.3, 27.5, 1442 },  -- to Stonetalon Mountains
	{ 1413, 48.8, 7.1, 1440 },  -- to Ashenvale
	{ 1413, 62.6, 19.2, 1411 },  -- to Durotar
	-- Teldrassil
	{ 1438, 55.9, 89.7, 1457 },  -- to Darnassus
	{ 1438, 36.2, 54.4, 1457 },  -- to Darnassus
	-- Darkshore
	{ 1439, 43.3, 94.0, 1440 },  -- to Ashenvale
	{ 1439, 37.5, 94.8, 1440 },  -- to Ashenvale
	{ 1439, 27.7, 92.9, 1440 },  -- to Ashenvale
	-- Ashenvale
	{ 1440, 29.1, 14.8, 1439 },  -- to Darkshore
	{ 1440, 42.3, 71.1, 1442 },  -- to Stonetalon Mountains
	{ 1440, 55.8, 30.2, 1448 },  -- to Felwood
	{ 1440, 94.2, 47.3, 1447 },  -- to Azshara
	{ 1440, 68.6, 86.8, 1413 },  -- to The Barrens
	{ 1440, 20.6, 16.1, 1439 },  -- to Darkshore
	{ 1440, 9.5, 10.7, 1439 },  -- to Darkshore
	-- Thousand Needles
	{ 1441, 74.9, 93.3, 1446 },  -- to Tanaris
	{ 1441, 8.3, 11.9, 1444 },  -- to Feralas
	{ 1441, 32.2, 23.9, 1413 },  -- to The Barrens
	-- Stonetalon Mountains
	{ 1442, 80.2, 92.4, 1413 },  -- to The Barrens
	{ 1442, 30.4, 75.4, 1443 },  -- to Desolace
	{ 1442, 78.2, 42.8, 1440 },  -- to Ashenvale
	-- Desolace
	{ 1443, 53.4, 5.9, 1442 },  -- to Stonetalon Mountains
	{ 1443, 41.6, 94.4, 1444 },  -- to Feralas
	-- Feralas
	{ 1444, 44.9, 7.7, 1443 },  -- to Desolace
	{ 1444, 88.7, 41.1, 1441 },  -- to Thousand Needles
	-- Dustwallow Marsh
	{ 1445, 30.0, 47.1, 1413 },  -- to The Barrens
	-- Tanaris
	{ 1446, 50.6, 24.4, 1441 },  -- to Thousand Needles
	{ 1446, 27.1, 57.7, 1449 },  -- to Un'Goro Crater
	-- Azshara
	{ 1447, 10.6, 75.3, 1440 },  -- to Ashenvale
	-- Felwood
	{ 1448, 65.0, 8.3, 1452 },  -- to Winterspring
	{ 1448, 54.5, 89.2, 1440 },  -- to Ashenvale
	-- Un'Goro Crater
	{ 1449, 70.5, 78.6, 1446 },  -- to Tanaris
	{ 1449, 29.4, 22.3, 1451 },  -- to Silithus
	-- Silithus
	{ 1451, 82.4, 16.0, 1449 },  -- to Un'Goro Crater
	-- Winterspring
	{ 1452, 27.9, 34.5, 1448 },  -- to Felwood
	-- Orgrimmar
	{ 1454, 52.4, 83.7, 1411 },  -- to Durotar
	{ 1454, 18.1, 60.6, 1413 },  -- to The Barrens
	-- Thunder Bluff
	{ 1456, 35.7, 62.8, 1412 },  -- to Mulgore
	{ 1456, 51.3, 31.3, 1412 },  -- to Mulgore
	-- Darnassus
	{ 1457, 30.3, 41.4, 1438 },  -- to Teldrassil
	{ 1457, 86.9, 35.8, 1438 },  -- to Teldrassil
}
