local _, ns = ...

-- A "Farm Reagents" button on the profession window's recipe page that plans the
-- selected recipe. Blizzard_Professions loads on demand, so Core.lua calls this
-- when it loads (or at login if it already has). The button only shows while the
-- professionButton option is on; /survey recipe works either way.
--
-- It normally sits on the form's bottom row, left of Track Recipe. Tall recipes
-- (many reagents plus an enchant slot, e.g. Enchant Weapon - Revelation) fill the
-- form down to that row, and Auctionator's "To Craft" line lands under the
-- button, so for those the button moves to the page's bottom bar, left of the
-- Create / Enchant buttons.
local hooked, button, form, page

local BUTTON_WIDTH = 120
local ROW_GAP = 4 -- the form's content must end this far above the bottom row

function ns.UpdateProfessionButton()
	if button then button:SetShown(ns.db.professionButton and true or false) end
end

-- ============================================================================
-- Placement
-- ============================================================================

local function LowestBottom(frames)
	local lowest
	for _, f in ipairs(frames) do
		if f and f:IsShown() then
			local ok, bottom = pcall(f.GetBottom, f)
			if ok and bottom and (not lowest or bottom < lowest) then lowest = bottom end
		end
	end
	return lowest
end

-- true when the recipe's reagents (or anything another addon puts under them)
-- reach the bottom row the button normally sits on
local function IsTallRecipe()
	local track = form.TrackRecipeCheckbox
	if not track then return false end
	local ok, rowTop = pcall(track.GetTop, track)
	if not ok or not rowTop then return false end
	local frames = { form.Reagents, form.OptionalReagents, _G.AuctionatorCraftingInfoProfessionsFrame }
	for _, f in ipairs(form.extraSlotFrames or {}) do frames[#frames + 1] = f end
	local lowest = LowestBottom(frames)
	return lowest ~= nil and lowest < rowTop + ROW_GAP
end

-- the leftmost of the page's craft controls that is showing
local function LeftmostCraftControl()
	for _, key in ipairs({ "CreateAllButton", "CreateMultipleInputBox", "CreateButton" }) do
		local f = page[key]
		if f and f:IsShown() then return f end
	end
end

local function PlaceButton()
	if not button then return end
	local tall = IsTallRecipe()
	local craft = tall and LeftmostCraftControl()
	button:ClearAllPoints()
	if craft then
		-- the bar is narrow left of Create All, so fit the button to its text there
		button:SetWidth(math.min(BUTTON_WIDTH, button:GetTextWidth() + 24))
		-- the count box's minus button sits outside its left edge
		local gap = craft == page.CreateMultipleInputBox and -28 or -10
		button:SetPoint("RIGHT", craft, "LEFT", gap, 0)
		ns.professionButtonSpot = "bottom bar, left of " .. (craft:GetDebugName() or "?")
	elseif form.TrackRecipeCheckbox then
		button:SetWidth(BUTTON_WIDTH)
		button:SetPoint("RIGHT", form.TrackRecipeCheckbox, "LEFT", -12, 0)
		ns.professionButtonSpot = tall and "bottom row (no craft button found)" or "bottom row"
	else
		button:SetWidth(BUTTON_WIDTH)
		button:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 20, 20)
		ns.professionButtonSpot = "form corner"
	end
end

-- Blizzard and Auctionator finish laying out the recipe in their own Init hooks
-- and the page shows or hides Create All afterwards, so place on the next frame
local function QueuePlace()
	C_Timer.After(0, function() ns.SafeCall("recipe button", PlaceButton) end)
end

-- ============================================================================
-- Setup
-- ============================================================================

function ns.HookProfessions()
	if hooked then return end
	page = ProfessionsFrame and ProfessionsFrame.CraftingPage
	form = page and page.SchematicForm
	if not form then return end
	hooked = true

	button = CreateFrame("Button", "ResourceSurveyRecipeButton", form, "UIPanelButtonTemplate")
	button:SetSize(BUTTON_WIDTH, 22)
	button:SetText("Farm Reagents")
	button:SetScript("OnClick", function() ns.SafeCall("recipe", ns.PlanSelectedRecipe) end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, "Resource Survey")
		GameTooltip_AddNormalLine(GameTooltip, "Show where to farm this recipe's reagents.")
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	PlaceButton()

	if type(form.Init) == "function" then hooksecurefunc(form, "Init", QueuePlace) end
	form:HookScript("OnShow", QueuePlace)
	ns.UpdateProfessionButton()
end
