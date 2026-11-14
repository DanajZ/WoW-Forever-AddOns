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

files["addons/QuestMobMarker/"] = {
	globals = {
		"QuestMobMarker", "QuestMobMarkerDB", "QuestMobMarker_ToggleAuto",
		"SLASH_QUESTMOBMARKER1", "SLASH_QUESTMOBMARKER2",
		"BINDING_HEADER_QUESTMOBMARKER", "BINDING_NAME_QMM_TOGGLEAUTO",
	},
}
