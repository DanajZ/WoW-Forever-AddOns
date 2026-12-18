local _, ns = ...

-- Roads inside a zone: [uiMapID] = { road, ... }, a road being a list of { x, y } points (percent),
-- joined in order. Points that are the same in two roads are one junction. Measured in-game for this
-- addon (Dec 2026) by hovering the road on the Blizzard world map and reading the cursor position.
-- Only zones listed here are affected (Travel.lua): in them, a trip between crossings and places goes
-- along the roads, because a straight line would cut through the mountains. Zones with no roads
-- here are still crossed in a straight line.
ns.ROADS = {
	-- Loch Modan: the road along the west shore, from the Searing Gorge gate north past Thelsamar,
	-- splitting at the top into the Wetlands (North Gate Pass) and the Dun Morogh tunnel
	[1432] = {
		{ { 17.0, 84.7 }, { 27.6, 65.5 }, { 32.3, 50.3 }, { 31.8, 41.8 }, { 26.7, 22.9 }, { 25.0, 9.3 } },
		{ { 26.7, 22.9 }, { 18.5, 16.6 } },
	},
	-- Badlands: from Kargath east, then north to the Loch Modan road, and south to Searing Gorge
	[1418] = {
		{ { 6.3, 44.4 }, { 14.3, 44.6 }, { 19.6, 49.6 }, { 24.4, 51.9 }, { 29.8, 47.8 }, { 35.3, 44.3 },
			{ 43.9, 39.2 }, { 51.0, 31.6 }, { 54.4, 23.5 }, { 48.9, 12.8 } },
		{ { 6.3, 44.4 }, { 4.1, 46.5 }, { 4.6, 50.9 }, { 5.2, 55.5 }, { 6.6, 61.6 } },   -- south from Kargath to the Searing Gorge road
	},
}
