local _, ns = ...

-- What QuestCartography adds to WorldGazetteer (a required dependency), while enabled:
--   * quest pages: Add to / Remove from Quest Route, and what limits the quest for you
--   * creature and object pages: Add Its Quests (every quest it starts)
--   * a QuestCartography section in WorldGazetteer's minimap button menu
local ICON = "Interface\\AddOns\\QuestCartography\\Media\\Icon"
local Q, PL = ns.Quests, ns.Plan

local function Shown()
	return ns.Enabled() and ns.db.dbButtons
end

-- The page again, so its button shows the new state
local function Reopen(kind, id)
	WorldGazetteer.Open(kind, id)
end

local function QuestPage(page, id)
	if not Shown() then return end
	if PL.Has(id) then
		page:Button("Remove from Quest Route", function()
			ns.SafeCall("remove", PL.Remove, id)
			Reopen("quest", id)
		end, "Quest Cartography: take this quest out of your route.")
	else
		page:Button("Add to Quest Route", function()
			ns.SafeCall("add", PL.Add, id)
			Reopen("quest", id)
		end, "Quest Cartography: add this quest (and any quests it needs first) to your route. /qcart shows the route.")
	end
	page:Button("Quest Route", function() ns.Window.Show() end, "Quest Cartography: open the route window.")
	local limits = Q.Limits(id)
	local status = Q.Status(id)
	if #limits > 0 or status ~= "new" then
		page:Header("For you (Quest Cartography)")
		page:Text(GRAY_FONT_COLOR:WrapTextInColorCode(Q.STATUS_TEXT[status]))
		for _, l in ipairs(limits) do
			page:Text((l.blocking and RED_FONT_COLOR or NORMAL_FONT_COLOR):WrapTextInColorCode(l.text))
		end
	end
end

-- Creatures and objects that start quests: add them all at once
local function GiverPage(kind)
	return function(page, id, record)
		if not Shown() then return end
		local starts = record and Q.AsList(record.qs) or {}
		if #starts == 0 then return end
		page:Button(("Add Its Quests (%d)"):format(#starts), function()
			local added, unknown = PL.AddMany(starts)
			ns.Print(("added %d quests from %s%s."):format(#added, WorldGazetteer.Name(kind, id),
				unknown > 0 and (", " .. unknown .. " not in World Gazetteer") or ""))
			for _, qid in ipairs(added) do
				if Q.Blocked(qid) then ns.Print("  " .. Q.Label(qid) .. RED_FONT_COLOR:WrapTextInColorCode("  (not available to you: /qcart list)")) end
			end
			ns.SafeCall("route", PL.Build)
		end, "Quest Cartography: add every quest this starts to your route (quests you can't do are listed but left out).")
	end
end

function ns.RegisterWithWorldGazetteer()
	local api = rawget(_G, "WorldGazetteer")
	if not (api and api.RegisterPageExtension) then
		ns.Log("WorldGazetteer API missing: no page buttons")
		return
	end
	api.RegisterMenu("QuestCartography", {
		title = "Quest Cartography",
		icon = ICON,
		entries = {
			{ text = "Quest Route", func = function() ns.Window.Show() end },
			{ text = "Import Quest Log", func = function()
				if ns.Enabled() then ns.SafeCall("import", PL.ImportLog) else ns.Print("Quest Cartography is off. /qcart enable turns it on.") end
			end },
			{ text = "Quest Cartography Options", func = function() ns.Options.Open() end },
		},
	})
	api.RegisterPageExtension("QuestCartography", "quest", QuestPage)
	api.RegisterPageExtension("QuestCartography", "npc", GiverPage("npc"))
	api.RegisterPageExtension("QuestCartography", "object", GiverPage("object"))
end
