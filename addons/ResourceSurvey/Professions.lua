local _, ns = ...

-- A "Farm Reagents" button on the profession window's recipe page that plans the
-- selected recipe. Blizzard_Professions loads on demand, so Core.lua calls this
-- when it loads (or at login if it already has).
local hooked

function ns.HookProfessions()
	if hooked then return end
	local form = ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.SchematicForm
	if not form then return end
	hooked = true

	local button = CreateFrame("Button", "ResourceSurveyRecipeButton", form, "UIPanelButtonTemplate")
	button:SetSize(120, 22)
	-- on the bottom row, left of the Track Recipe checkbox: the top of the form holds the
	-- recipe's name and requirements, which run long for some professions (enchanting)
	local track = form.TrackRecipeCheckbox
	if track then
		button:SetPoint("RIGHT", track, "LEFT", -12, 0)
	else
		button:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 20, 20)
	end
	button:SetText("Farm Reagents")
	button:SetScript("OnClick", function() ns.SafeCall("recipe", ns.PlanSelectedRecipe) end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, "Resource Survey")
		GameTooltip_AddNormalLine(GameTooltip, "Show where to farm this recipe's reagents.")
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
end
