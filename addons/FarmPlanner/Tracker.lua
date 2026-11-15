local _, ns = ...

-- A "Farm Plans" section in Blizzard's objective tracker, built like its Profession
-- section (Blizzard_ProfessionsRecipeTracker.lua). It stays short on purpose: per
-- tracked plan, the progress and the next step. The full plan lives in the world map's
-- Farm Plan tab; clicking a plan here opens it.
--
-- The tracker also lays out secure quest item buttons, so it is only asked to
-- redraw outside combat; changes during combat wait for PLAYER_REGEN_ENABLED.
local T = {}
ns.Tracker = T
local S, PL = ns.Sources, ns.Plans

local HEADER = "Farm Plans"
local module
local pending

local settings = {
	headerText = HEADER,
	events = { "BAG_UPDATE_DELAYED" },
	blockTemplate = "ObjectiveTrackerAnimBlockTemplate",
	lineTemplate = "ObjectiveTrackerAnimLineTemplate",
}

local function ItemName(itemID)
	return C_Item.GetItemNameByID(itemID) or ("item " .. itemID)
end

local function Place(stop)
	if stop.kind == "buy" then return "Buy from " .. (stop.label or "vendor") end
	return S.ZoneName(stop.area)
end

local function AddLine(block, key, text, done)
	local line = block:AddObjective(key, text, nil, nil,
		done and OBJECTIVE_DASH_STYLE_HIDE or OBJECTIVE_DASH_STYLE_SHOW, OBJECTIVE_TRACKER_COLOR[done and "Complete" or "Normal"])
	if line.Icon then
		line.Icon:SetShown(done)
		if done then line.Icon:SetAtlas("ui-questtracker-tracker-check", false) end
	end
end

---------------------------------------------------------------------------
-- Module
---------------------------------------------------------------------------
local Module = {}

function Module:OnEvent(event)
	if event == "BAG_UPDATE_DELAYED" then T.Refresh() end
end

function Module:LayoutContents()
	for _, plan in ipairs(PL.Tracked()) do
		local ok, fits = pcall(self.AddPlan, self, plan)
		if not ok then
			ns.lastError = "tracker: " .. tostring(fits)
			ns.Log("ERROR " .. ns.lastError)
		elseif not fits then
			return
		end
	end
end

function Module:AddPlan(plan)
	local state = PL.State(plan)
	local block = self:GetBlock("plan" .. plan.id)
	block.plan, block.state = plan, state
	block:SetHeader(plan.title)
	-- every material, like the Profession section: the recipe's reagents, with the base
	-- materials a crafted one is made from indented under it
	for _, e in ipairs(state.entries) do
		if e.need then
			local done = (e.short or 0) == 0
			local text = ("%s%d/%d %s"):format(string.rep("  ", e.depth), math.min(e.have, e.need), e.need, ItemName(e.itemID))
			if e.crafts then text = text .. " (craft)" end
			AddLine(block, "i" .. e.itemID, text, done)
		end
	end
	local step = state.current and state.steps[state.current]
	if step then
		AddLine(block, "next", ("Next: step %d of %d, %s"):format(step.index, #state.steps, Place(step.stop)), false)
	elseif #state.steps > 0 then
		AddLine(block, "next", "Route done", true)
	end
	return self:LayoutBlock(block)
end

function Module:OnBlockHeaderClick(block, mouseButton)
	local plan = block.plan
	if not plan then return end
	if mouseButton == "RightButton" then
		MenuUtil.CreateContextMenu(self:GetContextMenuParent(), function(_, root)
			root:CreateButton("Open plan on the map", function() ns.MapPanel.Open(plan) end)
			local state = block.state
			local step = state and state.current and state.steps[state.current]
			if step then
				root:CreateButton("Waypoint to the next step", function() PL.GoTo(step.stop) end)
			end
			root:CreateButton("Recalculate route from here", function() ns.SafeCall("route", PL.BuildRoute, plan) end)
			root:CreateButton("Open in FarmPlanner", function() ns.UI.ShowSaved(plan) end)
			root:CreateButton("Untrack", function() PL.SetTracked(plan.id, false) end)
		end)
	else
		ns.SafeCall("open map", ns.MapPanel.Open, plan)
	end
end

function Module:OnBlockHeaderEnter(block)
	local state = block.state
	if not state then return end
	GameTooltip:SetOwner(block, "ANCHOR_LEFT")
	GameTooltip_SetTitle(GameTooltip, block.plan.title)
	for _, step in ipairs(state.steps) do
		local text = ("%d. %s"):format(step.index, Place(step.stop))
		if step.done then
			GameTooltip_AddDisabledLine(GameTooltip, text)
		elseif step.index == state.current then
			GameTooltip_AddHighlightLine(GameTooltip, text)
		else
			GameTooltip_AddNormalLine(GameTooltip, text)
		end
	end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	GameTooltip_AddInstructionLine(GameTooltip, "Click: open the plan on the map.  Right-click: options")
	GameTooltip:Show()
end

function Module:OnBlockHeaderLeave()
	GameTooltip_Hide()
end

---------------------------------------------------------------------------
-- Setup and refresh
---------------------------------------------------------------------------
-- ObjectiveTrackerManager adds its container on PLAYER_ENTERING_WORLD + VARIABLES_LOADED;
-- the module can only join once that has happened.
function T.Init(tries)
	if module or not ns.db.useTracker then return end
	local manager, container = rawget(_G, "ObjectiveTrackerManager"), rawget(_G, "ObjectiveTrackerFrame")
	if not (manager and container and manager.SetModuleContainer and rawget(_G, "ObjectiveTrackerModuleMixin")) then
		ns.Log("objective tracker not available")
		return
	end
	if not (manager.containers and manager.containers[container]) or InCombatLockdown() then
		if (tries or 0) < 20 then C_Timer.After(1, function() T.Init((tries or 0) + 1) end) end
		return
	end
	module = CreateFrame("Frame", "FarmPlannerObjectiveTracker", UIParent, "ObjectiveTrackerModuleTemplate")
	Mixin(module, settings, Module)
	module:SetScript("OnEvent", module.OnEvent)
	module:SetHeader(HEADER)
	local professions = rawget(_G, "ProfessionsRecipeTracker")
	module.uiOrder = (professions and professions.uiOrder or 9) + 0.5  -- right after Profession
	manager:SetModuleContainer(module, container)
	ns.Log("tracker module added")
end

function T.Refresh()
	if not module then return end
	if InCombatLockdown() then
		pending = true
		return
	end
	pending = false
	module:MarkDirty()
end

function T.Status()
	if not ns.db.useTracker then return "off" end
	return module and ("on, " .. #PL.Tracked() .. " tracked") or "not added yet"
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_ENTERING_WORLD" then
		C_Timer.After(1, function() ns.SafeCall("tracker", T.Init) end)
	elseif event == "PLAYER_REGEN_ENABLED" and pending then
		T.Refresh()
	end
end)
