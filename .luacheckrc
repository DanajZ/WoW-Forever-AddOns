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

files["addons/ForeverUI/"] = {
	globals = {
		"ForeverUIDB",
		"SLASH_FOREVERUI1", "SLASH_FOREVERUI2",
		"SLASH_FOREVERUIQMM1",
	},
}

files["addons/ChatSweeper/"] = {
	globals = {
		"ChatSweeperDB",
		"SLASH_CHATSWEEPER1", "SLASH_CHATSWEEPER2",
	},
}

files["addons/BuffReminder/"] = {
	globals = {
		"BuffReminderDB",
		"SLASH_BUFFREMINDER1", "SLASH_BUFFREMINDER2",
	},
}

files["addons/FarmPlanner/"] = {
	globals = {
		"FarmPlannerDB",
		"SLASH_FARMPLANNER1", "SLASH_FARMPLANNER2",
	},
}

files["addons/ForeverDB/"] = {
	globals = {
		"ForeverDB", "ForeverDBDB",
		"SLASH_FOREVERDB1", "SLASH_FOREVERDB2",
	},
}

files["addons/PartyLedger/"] = {
	globals = {
		"PartyLedgerDB",
		"SLASH_PARTYLEDGER1", "SLASH_PARTYLEDGER2",
	},
}

files["addons/FavoriteItems/"] = {
	globals = {
		"FavoriteItemsDB", "FavoriteItems",
		"SLASH_FAVORITEITEMS1", "SLASH_FAVORITEITEMS2",
		"BINDING_HEADER_FAVORITEITEMS", "BINDING_NAME_FAVORITEITEMS_TOGGLE",
	},
}

files["addons/QuestPlanner/"] = {
	globals = {
		"QuestPlannerDB", "QuestPlannerCharDB",
		"SLASH_QUESTPLANNER1", "SLASH_QUESTPLANNER2",
	},
}
