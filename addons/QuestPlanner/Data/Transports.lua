local _, ns = ...

-- Boats, zeppelins and the Deeprun Tram, as links between two docks.
--   kind      "boat" | "zeppelin" | "tram"
--   faction   who can use it: "Alliance", "Horde", or nil for everyone
--   time      seconds for one trip, the average wait at the dock included
--   a, b      { uiMapID, x, y (percent), name }
-- Dock coordinates are the travel icons Leatrix_Maps draws for this client (Leatrix_Maps_Icons.lua),
-- which include Forever's own routes (Zephras Isle, Riverglades, Stormwind - Auberdine).
-- The Menethil - Southshore - Auberdine boat stops at all three: it is two links that meet at Southshore.
ns.TRANSPORTS = {
	-- zeppelins
	{ kind = "zeppelin", faction = "Horde", time = 210, a = { 1411, 51.0, 13.9, "Orgrimmar" }, b = { 1420, 60.6, 58.9, "Undercity" } },
	{ kind = "zeppelin", faction = "Horde", time = 210, a = { 1411, 50.5, 12.7, "Orgrimmar" }, b = { 1434, 31.2, 30.4, "Grom'gol" } },
	{ kind = "zeppelin", faction = "Horde", time = 210, a = { 1420, 61.9, 58.9, "Undercity" }, b = { 1434, 31.5, 29.1, "Grom'gol" } },
	{ kind = "zeppelin", faction = "Horde", time = 210, a = { 1412, 34.3, 26.1, "Thunder Bluff" }, b = { 2521, 57.7, 81.0, "Zephras Isle" } },
	-- boats
	{ kind = "boat", time = 210, a = { 1434, 25.7, 73.1, "Booty Bay" }, b = { 1413, 63.8, 38.8, "Ratchet" } },
	{ kind = "boat", time = 210, a = { 1446, 68.6, 23.0, "Tanaris" }, b = { 2548, 80.6, 54.6, "Riverglades" } },
	{ kind = "boat", faction = "Alliance", time = 210, a = { 1437, 4.7, 63.8, "Menethil Harbor" }, b = { 1445, 71.7, 56.7, "Theramore" } },
	{ kind = "boat", faction = "Alliance", time = 150, a = { 1437, 4.5, 56.7, "Menethil Harbor" }, b = { 1424, 50.7, 70.4, "Southshore" } },
	{ kind = "boat", faction = "Alliance", time = 180, a = { 1424, 50.7, 70.4, "Southshore" }, b = { 1439, 32.3, 44.1, "Auberdine" } },
	{ kind = "boat", faction = "Alliance", time = 210, a = { 1453, 21.8, 56.9, "Stormwind Harbor" }, b = { 1439, 30.5, 40.9, "Auberdine" } },
	{ kind = "boat", faction = "Alliance", time = 120, a = { 1438, 54.8, 97.2, "Rut'theran Village" }, b = { 1439, 33.3, 39.8, "Auberdine" } },
	{ kind = "boat", faction = "Alliance", time = 120, a = { 1444, 43.1, 42.8, "Feralas coast" }, b = { 1444, 31.0, 39.5, "Feathermoon" } },
	{ kind = "boat", faction = "Alliance", time = 210, a = { 1416, 12.8, 51.2, "Alterac Mountains" }, b = { 2521, 65.8, 83.8, "Zephras Isle" } },
	-- tram
	{ kind = "tram", faction = "Alliance", time = 90, a = { 1453, 66.6, 34.7, "Stormwind (Deeprun Tram)" }, b = { 1455, 73.0, 50.2, "Ironforge (Deeprun Tram)" } },
}
