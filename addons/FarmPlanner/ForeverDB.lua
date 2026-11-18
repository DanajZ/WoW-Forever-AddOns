local _, ns = ...

-- What FarmPlanner adds to ForeverDB (its mob & drop database, a required dependency):
--   * a FarmPlanner section in ForeverDB's minimap button / compartment menu
--   * item pages: the auction price and a Plan Farming button
--   * creature and object pages: the loot you recorded from them
-- and the one-time move of the settings ForeverDB took over (drop tooltips, portrait menu entry,
-- minimap button and its position).
local ICON = "Interface\\Icons\\INV_Misc_Map_01"

local function Pct(rate)
	local pct = rate * 100
	return pct >= 10 and ("%.0f%%"):format(pct) or ("%.1f%%"):format(pct)
end

---------------------------------------------------------------------------
-- Settings that moved to ForeverDB (called on ADDON_LOADED, before ForeverDB builds its button)
---------------------------------------------------------------------------
function ns.MigrateToForeverDB()
	local db, fdb = ns.db, rawget(_G, "ForeverDBDB")
	if db.movedToForeverDB or type(fdb) ~= "table" then return end
	-- only choices that differ from the defaults carry over
	if db.dropTooltips == true then fdb.dropTooltip = true end
	if db.targetMenu == false then fdb.unitMenu = false end
	if db.minimapButton == false then fdb.minimapButton = false end
	-- ForeverDB's button takes the place FarmPlanner's had
	if type(db.minimapAngle) == "number" and (fdb.minimapAngle == nil or fdb.minimapAngle == 200) then
		fdb.minimapAngle = db.minimapAngle
	end
	db.dropTooltips, db.targetMenu, db.minimapButton, db.minimapAngle = nil, nil, nil, nil
	db.movedToForeverDB = true
	ns.Log("settings moved to ForeverDB")
end

---------------------------------------------------------------------------
-- Page extensions
---------------------------------------------------------------------------
local function ItemPage(page, itemID)
	local price = ns.Planner.AuctionPrice(itemID)
	if price then page:Text("Auction price  " .. C_CurrencyInfo.GetCoinTextureString(price)) end
	page:Button("Plan Farming", function() ns.SafeCall("plan", ns.PlanItemOrRecipe, itemID) end,
		"FarmPlanner: where to farm it, zones ranked by spawns, your level and drop rates. A recipe plans its reagents.")
end

-- The loot this account recorded from a source ("k" creature / "o" object)
local function OwnLoot(page, key)
	local rec = ns.db.loot[key]
	if not (rec and rec.n and rec.n > 0) then return end
	local items = {}
	for itemID, count in pairs(rec.items or {}) do items[#items + 1] = { itemID = itemID, count = count } end
	table.sort(items, function(a, b)
		if a.count ~= b.count then return a.count > b.count end
		return a.itemID < b.itemID
	end)
	page:Header(("Your loot  (%d %s, FarmPlanner)"):format(rec.n, rec.n == 1 and "loot" or "loots"))
	for i, e in ipairs(items) do
		if i > 25 then
			page:Text(GRAY_FONT_COLOR:WrapTextInColorCode(("and %d more"):format(#items - 25)))
			break
		end
		page:Link("item", e.itemID, ("%s  (%d)"):format(Pct(e.count / rec.n), e.count))
	end
end

---------------------------------------------------------------------------
-- Registration (PLAYER_LOGIN)
---------------------------------------------------------------------------
function ns.RegisterWithForeverDB()
	ForeverDB.RegisterMenu("FarmPlanner", {
		title = "FarmPlanner",
		icon = ICON,
		entries = {
			{ text = "Planner", func = function() ns.UI.Toggle() end },
			{ text = "Farm Plan on the Map", func = function() ns.SafeCall("open map", ns.MapPanel.Open) end },
			{ text = "FarmPlanner Options", func = function() ns.Options.Open() end },
		},
	})
	ForeverDB.RegisterPageExtension("FarmPlanner", "item", ItemPage)
	ForeverDB.RegisterPageExtension("FarmPlanner", "npc", function(page, id) OwnLoot(page, "k" .. id) end)
	ForeverDB.RegisterPageExtension("FarmPlanner", "object", function(page, id) OwnLoot(page, "o" .. id) end)
end
