local _, ns = ...

-- What QuestPlanner adds to ForeverDB (a required dependency), while enabled:
--   * quest pages: Add to / Remove from Quest Route, and what limits the quest for you
--   * creature and object pages: Add Its Quests (every quest it starts)
--   * a QuestPlanner section in ForeverDB's minimap button menu
local ICON = "Interface\\Icons\\INV_Scroll_03"
local Q, PL = ns.Quests, ns.Plan

local function Shown()
	return ns.Enabled() and ns.db.dbButtons
end

-- The page again, so its button shows the new state
local function Reopen(kind, id)
	ForeverDB.Open(kind, id)
end

local function QuestPage(page, id)
	if not Shown() then return end
	if PL.Has(id) then
		page:Button("Remove from Quest Route", function()
			ns.SafeCall("remove", PL.Remove, id)
			Reopen("quest", id)
		end, "QuestPlanner: take this quest out of your route.")
	else
		page:Button("Add to Quest Route", function()
			ns.SafeCall("add", PL.Add, id)
			Reopen("quest", id)
		end, "QuestPlanner: add this quest (and any quests it needs first) to your route. /qp shows the route.")
	end
	page:Button("Quest Route", function() ns.Window.Show() end, "QuestPlanner: open the route window.")
	local limits = Q.Limits(id)
	local status = Q.Status(id)
	if #limits > 0 or status ~= "new" then
		page:Header("For you (QuestPlanner)")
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
			ns.Print(("added %d quests from %s%s."):format(#added, ForeverDB.Name(kind, id),
				unknown > 0 and (", " .. unknown .. " not in ForeverDB") or ""))
			for _, qid in ipairs(added) do
				if Q.Blocked(qid) then ns.Print("  " .. Q.Label(qid) .. RED_FONT_COLOR:WrapTextInColorCode("  (not available to you: /qp list)")) end
			end
			ns.SafeCall("route", PL.Build)
		end, "QuestPlanner: add every quest this starts to your route (quests you can't do are listed but left out).")
	end
end

function ns.RegisterWithForeverDB()
	local api = rawget(_G, "ForeverDB")
	if not (api and api.RegisterPageExtension) then
		ns.Log("ForeverDB API missing: no page buttons")
		return
	end
	api.RegisterMenu("QuestPlanner", {
		title = "QuestPlanner",
		icon = ICON,
		entries = {
			{ text = "Quest Route", func = function() ns.Window.Show() end },
			{ text = "Import Quest Log", func = function()
				if ns.Enabled() then ns.SafeCall("import", PL.ImportLog) else ns.Print("QuestPlanner is off. /qp enable turns it on.") end
			end },
			{ text = "QuestPlanner Options", func = function() ns.Options.Open() end },
		},
	})
	api.RegisterPageExtension("QuestPlanner", "quest", QuestPage)
	api.RegisterPageExtension("QuestPlanner", "npc", GiverPage("npc"))
	api.RegisterPageExtension("QuestPlanner", "object", GiverPage("object"))
end
