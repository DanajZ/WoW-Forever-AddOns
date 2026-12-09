local _, ns = ...

-- Add to / Remove from Quest Route in Blizzard's right-click menus on a quest: the quest log
-- (MENU_QUEST_MAP_LOG_TITLE) and the objective tracker (MENU_QUEST_OBJECTIVE_TRACKER, which the
-- campaign tracker shares). Menu.ModifyMenu is Blizzard's way for addons to extend a menu: our
-- callback runs after Blizzard has built it, and adds a divider and one button at the end.
-- Shown while QuestCartography is enabled and the "questMenus" option is on (off by default).
local QM = {}
ns.QuestMenus = QM

local Q, PL = ns.Quests, ns.Plan

local function Shown()
	return ns.Enabled() and ns.db.questMenus
end

-- The quest log's title button carries the quest id itself
local function LogQuestID(owner)
	return owner and type(owner.questID) == "number" and owner.questID or nil
end

-- The tracker's menu is owned by the tracker, not the quest's block, so the quest is the block
-- under the mouse (the header just right-clicked): walk up from it to a frame that is a block.
local function TrackerQuestID()
	local foci = GetMouseFoci and GetMouseFoci()
	local frame = foci and foci[1] or (GetMouseFocus and GetMouseFocus())
	for _ = 1, 4 do
		if not frame then return nil end
		if frame.parentModule and type(frame.id) == "number" then return frame.id end
		frame = frame:GetParent()
	end
end

local function AddEntry(root, questID)
	if not (questID and Shown()) then return end
	if not Q.Get(questID) then return end -- WorldGazetteer doesn't know it: nothing to route
	root:CreateDivider()
	if PL.Has(questID) then
		root:CreateButton("Remove from Quest Route", function()
			ns.SafeCall("remove", PL.Remove, questID)
		end)
	else
		root:CreateButton("Add to Quest Route", function()
			ns.SafeCall("add", PL.Add, questID)
		end)
	end
end

function QM.Init()
	if not (Menu and Menu.ModifyMenu) then
		ns.Log("Menu.ModifyMenu missing: no quest menu entries")
		return
	end
	Menu.ModifyMenu("MENU_QUEST_MAP_LOG_TITLE", function(owner, root)
		ns.SafeCall("quest log menu", AddEntry, root, LogQuestID(owner))
	end)
	Menu.ModifyMenu("MENU_QUEST_OBJECTIVE_TRACKER", function(_, root)
		ns.SafeCall("tracker menu", AddEntry, root, TrackerQuestID())
	end)
end
