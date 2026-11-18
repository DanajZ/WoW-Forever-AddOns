local _, ns = ...

-- Drop rates observed on Forever by Everloot's users (Data\Rates.lua, refreshed by tools/dropdata):
--   rates["k<npcID>" | "o<objectID>"] = "item:loot windows:windows with it:players,..."
-- Unpacked per source on first use; the reverse (item -> sources) is built once when first asked.
local Rates = {}
ns.Rates = Rates

local LETTER = { kill = "k", npc = "k", k = "k", object = "o", o = "o" }
local KIND = { k = "kill", o = "object" }

local bySource, byItem = {}, nil

local function Data()
	return ns.RateData and ns.RateData.rates or {}
end

function Rates.AsOf()
	return ns.RateData and ns.RateData.asOf
end

function Rates.Credit()
	return ns.RateData and ns.RateData.credit or "Everloot (everloot.app), CC BY-SA 4.0"
end

-- { [itemID] = { loots, drops, players } } for one source ("kill"/"npc" or "object", id)
function Rates.Source(kind, id)
	local key = (LETTER[kind] or "k") .. id
	local c = bySource[key]
	if c == nil then
		c = {}
		for item, loots, drops, players in (Data()[key] or ""):gmatch("(%d+):(%d+):(%d+):(%d+)") do
			c[tonumber(item)] = { loots = tonumber(loots), drops = tonumber(drops), players = tonumber(players) }
		end
		bySource[key] = c
	end
	return c
end

local function BuildByItem()
	byItem = {}
	for key, packed in pairs(Data()) do
		local kind, id = KIND[key:sub(1, 1)], tonumber(key:sub(2))
		for item, loots, drops, players in packed:gmatch("(%d+):(%d+):(%d+):(%d+)") do
			item = tonumber(item)
			byItem[item] = byItem[item] or {}
			tinsert(byItem[item], { kind = kind, id = id, loots = tonumber(loots), drops = tonumber(drops), players = tonumber(players) })
		end
	end
end

-- Where an item was seen dropping on Forever: { { kind, id, loots, drops, players } }, most loot windows first
function Rates.Item(itemID)
	if not byItem then BuildByItem() end
	local list = byItem[itemID] or {}
	table.sort(list, function(a, b) return a.loots > b.loots end)
	return list
end

function Rates.HasItem(itemID)
	if not byItem then BuildByItem() end
	return byItem[itemID] ~= nil
end

function Rates.SourceCount()
	local n = 0
	for _ in pairs(Data()) do n = n + 1 end
	return n
end
