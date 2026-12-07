-- luacheck config for WoW addons (WoW runs Lua 5.1).
-- The WoW API is far too large to list, so reading unknown globals (113) is allowed.
-- What we DO catch: accidentally creating globals (111/112), unused/shadowed locals,
-- unreachable code, and syntax errors.
std = "lua51"
max_line_length = false
codes = true
exclude_files = { "dist/", "**/Libs/", "**/libs/" }

ignore = {
	"113", -- accessing undefined global (WoW API)
	"212", -- unused argument (event handlers, callbacks)
	"432", -- shadowing upvalue argument (self in nested methods)
}

-- Globals an addon is allowed to SET. Keep these intentional and prefixed.
-- Add per-addon entries below rather than loosening the rules globally.
globals = {
	"SlashCmdList",
	"StaticPopupDialogs",
}

files["addons/GiltEdge/"] = {
	globals = {
		"GiltEdgeDB",
		"SLASH_GILTEDGE1",
	},
}

files["addons/FadingInk/"] = {
	globals = {
		"FadingInkDB",
		"SLASH_FADINGINK1",
	},
}

files["addons/SpellVigil/"] = {
	globals = {
		"SpellVigilDB",
		"SLASH_SPELLVIGIL1",
	},
}

files["addons/ResourceSurvey/"] = {
	globals = {
		"ResourceSurveyDB",
		"SLASH_RESOURCESURVEY1",
	},
}

files["addons/WorldGazetteer/"] = {
	globals = {
		"WorldGazetteer", "WorldGazetteerDB",
		"SLASH_WORLDGAZETTEER1",
	},
}

files["addons/FellowshipRegister/"] = {
	globals = {
		"FellowshipRegisterDB",
		"SLASH_FELLOWSHIPREGISTER1",
	},
}

files["addons/InventorySeal/"] = {
	globals = {
		"InventorySealDB", "InventorySeal",
		"SLASH_INVENTORYSEAL1",
		"BINDING_HEADER_INVENTORYSEAL", "BINDING_NAME_INVENTORYSEAL_TOGGLE",
	},
}

files["addons/QuestCartography/"] = {
	globals = {
		"QuestCartographyDB", "QuestCartographyCharDB",
		"SLASH_QUESTCARTOGRAPHY1",
	},
}
