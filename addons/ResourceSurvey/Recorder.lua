local _, ns = ...

-- Records what each NPC and object drops on this account, the same way Everloot
-- counts it: one loot window per corpse or object, and for each item whether it
-- was in that window. Skinning reopens a corpse that was already counted, so it
-- isn't recorded.
local R = {}
ns.Recorder = R

local SEEN_TTL = 1800  -- seconds a looted GUID is remembered, so reopening a corpse doesn't count twice
local seen = {}
local windows = 0

local function SourceKey(guid)
	local unitType, _, _, _, _, idText = strsplit("-", guid or "")
	local id = tonumber(idText)
	if not id then return nil end
	if unitType == "Creature" then return "k" .. id end
	if unitType == "GameObject" then return "o" .. id end
end

local function Purge(now)
	for guid, t in pairs(seen) do
		if now - t > SEEN_TTL then seen[guid] = nil end
	end
end

local function OnLootOpened()
	if IsFishingLoot and IsFishingLoot() then return end
	local now = GetTime()
	Purge(now)
	local windowItems = {}  -- [guid] = { [itemID] = true }
	for slot = 1, GetNumLootItems() do
		local link = GetLootSlotLink(slot)
		local itemID = link and tonumber(link:match("item:(%d+)"))
		local ok, sources = pcall(function() return { GetLootSourceInfo(slot) } end)
		if ok then
			-- pairs of (guid, quantity); area loot can merge several corpses into one window
			for i = 1, #sources, 2 do
				local guid = sources[i]
				if guid and not seen[guid] then
					local items = windowItems[guid] or {}
					windowItems[guid] = items
					if itemID then items[itemID] = true end
				end
			end
		end
	end
	for guid, items in pairs(windowItems) do
		local key = SourceKey(guid)
		seen[guid] = now
		if key then
			local rec = ns.db.loot[key]
			if not rec then
				rec = { n = 0, items = {} }
				ns.db.loot[key] = rec
			end
			rec.n = rec.n + 1
			for itemID in pairs(items) do rec.items[itemID] = (rec.items[itemID] or 0) + 1 end
			windows = windows + 1
		end
	end
end

---------------------------------------------------------------------------
-- Vendors: what each one sells on Forever (QuestieDB's vendor lists are Classic's)
---------------------------------------------------------------------------
-- A route stop buying from this vendor that it doesn't sell gets the route rebuilt
local function CheckRoutes(npcID, rec)
	for _, plan in ipairs(ns.Plans.Tracked()) do
		local missing
		for _, stop in ipairs(plan.route or {}) do
			if stop.kind == "buy" and stop.npcID == npcID then
				for _, itemID in ipairs(stop.items) do
					if not rec.items[itemID] then missing = missing or {}; missing[#missing + 1] = itemID end
				end
			end
		end
		if missing then
			local names = {}
			for i, itemID in ipairs(missing) do names[i] = C_Item.GetItemNameByID(itemID) or ("item " .. itemID) end
			ns.Print(("this vendor doesn't sell %s here; %s's route is updated."):format(table.concat(names, ", "), plan.title))
			ns.Plans.BuildRoute(plan)
		end
	end
end

local function OnMerchant()
	local npcID = ns.DB.UnitNpcID("npc")
	local n = npcID and GetMerchantNumItems and GetMerchantNumItems() or 0
	if n == 0 then return end  -- not loaded yet, or no wares: don't record an empty list
	local items = {}
	for i = 1, n do
		local itemID = GetMerchantItemID(i)
		if itemID then items[itemID] = true end
	end
	if not next(items) then return end
	local rec = { at = time(), items = items }
	ns.db.vendors[npcID] = rec
	ns.Log("vendor " .. npcID .. ": " .. ns.Sources.CountKeys(items) .. " wares recorded")
	CheckRoutes(npcID, rec)
end

function R.Start()
	local f = CreateFrame("Frame")
	f:RegisterEvent("LOOT_OPENED")
	f:SetScript("OnEvent", function() ns.SafeCall("loot", OnLootOpened) end)

	-- wares can arrive a moment after the window opens: read them once things settle
	local m = CreateFrame("Frame")
	m:RegisterEvent("MERCHANT_SHOW")
	m:RegisterEvent("MERCHANT_UPDATE")
	local pending
	m:SetScript("OnEvent", function()
		if pending then return end
		pending = true
		C_Timer.After(0.5, function()
			pending = false
			ns.SafeCall("merchant", OnMerchant)
		end)
	end)
end

function R.Status()
	return "(" .. windows .. " this session" .. (GetLootSourceInfo and "" or "; GetLootSourceInfo missing, nothing recorded") .. ")"
end
