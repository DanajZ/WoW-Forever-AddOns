local _, ns = ...

---------------------------------------------------------------------------
-- Message categories
---------------------------------------------------------------------------
-- Mirrors the client's Chat Settings window (General Config > Chat / Other).
-- `group` is a key into Blizzard's ChatTypeGroup table, which lists the
-- CHAT_MSG_* events behind each checkbox. Each CHAT_MSG_<TYPE> event is
-- added to a chat window with ChatTypeInfo[<TYPE>].id as its first extra
-- argument, which is how we recognise a message's type later.
-- `types` is a fallback used when the group is missing on this client.

ns.SECTIONS = {
	{
		title = "Player Messages",
		entries = {
			{ key = "SAY",                  label = "Say" },
			{ key = "EMOTE",                label = "Emote" },
			{ key = "YELL",                 label = "Yell" },
			{ key = "GUILD",                label = "Guild Chat" },
			{ key = "OFFICER",              label = "Officer Chat" },
			{ key = "GUILD_DISCORD",        label = "Guild Discord Chat" },
			{ key = "GUILD_ACHIEVEMENT",    label = "Guild Announce" },
			{ key = "ACHIEVEMENT",          label = "Achievement Announce" },
			{ key = "WHISPER",              label = "Whisper" },
			{ key = "BN_WHISPER",           label = "Blizzard Whispers" },
			{ key = "PARTY",                label = "Party" },
			{ key = "PARTY_LEADER",         label = "Party Leader" },
			{ key = "RAID",                 label = "Raid" },
			{ key = "RAID_LEADER",          label = "Raid Leader" },
			{ key = "RAID_WARNING",         label = "Raid Warning" },
			{ key = "INSTANCE_CHAT",        label = "Instance" },
			{ key = "INSTANCE_CHAT_LEADER", label = "Instance Leader" },
			{ key = "VOICE_TEXT",           label = "Voice Chat Transcription" },
		},
	},
	{
		title = "Combat",
		entries = {
			{ key = "COMBAT_XP_GAIN",        label = "Experience" },
			{ key = "COMBAT_HONOR_GAIN",     label = "Honor" },
			{ key = "COMBAT_FACTION_CHANGE", label = "Reputation" },
			{ key = "SKILL",                 label = "Skill-ups" },
			{ key = "LOOT",                  label = "Item Loot" },
			{ key = "CURRENCY",              label = "Currency" },
			{ key = "MONEY",                 label = "Money Loot" },
			{ key = "TRADESKILLS",           label = "Tradeskills" },
			{ key = "OPENING",               label = "Opening" },
			{ key = "PET_INFO",              label = "Pet Info" },
			{ key = "COMBAT_MISC_INFO",      label = "Misc Info" },
		},
	},
	{
		title = "Player vs. Player",
		entries = {
			{ key = "BG_HORDE",    label = "Battleground Horde",    types = { "BG_SYSTEM_HORDE" } },
			{ key = "BG_ALLIANCE", label = "Battleground Alliance", types = { "BG_SYSTEM_ALLIANCE" } },
			{ key = "BG_NEUTRAL",  label = "Battleground Neutral",  types = { "BG_SYSTEM_NEUTRAL" } },
		},
	},
	{
		title = "Other",
		entries = {
			{ key = "SYSTEM",                label = "System Messages" },
			{ key = "ERRORS",                label = "Errors" },
			{ key = "IGNORED",               label = "Ignored" },
			{ key = "CHANNEL",               label = "Channel Notices" },
			{ key = "TARGETICONS",           label = "Target Icons" },
			{ key = "BN_INLINE_TOAST_ALERT", label = "Blizzard Services Alerts" },
			{ key = "PING",                  label = "Ping" },
			{ key = "COLLECTED_APPEARANCE",  label = "Appearance Collection" },
		},
	},
	{
		title = "Creature Messages",
		entries = {
			{ key = "MONSTER_SAY",          label = "Say" },
			{ key = "MONSTER_EMOTE",        label = "Emote" },
			{ key = "MONSTER_YELL",         label = "Yell" },
			{ key = "MONSTER_WHISPER",      label = "Whisper" },
			{ key = "MONSTER_BOSS_EMOTE",   label = "Boss Emote" },
			{ key = "MONSTER_BOSS_WHISPER", label = "Boss Whisper" },
		},
	},
}

-- Numbered chat channels (General, Trade, LocalDefense, ...). Messages in
-- channel N use ChatTypeInfo["CHANNEL"..N]. Labels are filled in from the
-- current channel list when the options panel is shown.
ns.NUM_CHANNELS = 10
do
	local entries = {}
	for i = 1, ns.NUM_CHANNELS do
		entries[i] = { key = "CHANNEL" .. i, label = "Channel " .. i, types = { "CHANNEL" .. i }, channel = i }
	end
	ns.SECTIONS[#ns.SECTIONS + 1] = { title = "Channels", entries = entries, isChannels = true }
end

-- Types removed by default: the Combat section (loot, XP, rep, ...).
ns.DEFAULT_ON = {
	COMBAT_XP_GAIN = true, COMBAT_HONOR_GAIN = true, COMBAT_FACTION_CHANGE = true,
	SKILL = true, LOOT = true, CURRENCY = true, MONEY = true, TRADESKILLS = true,
	OPENING = true, PET_INFO = true, COMBAT_MISC_INFO = true,
}

-- Each type has two optional triggers; a line is deleted at whichever comes first:
--   fade  = true: once the line has faded out of the chat window
--   delay = N > 0: N seconds after the line arrived (0 = off)
ns.DEFAULT_FADE = true
ns.DEFAULT_DELAY = 0
ns.MAX_DELAY_DIGITS = 4
ns.MAX_DELAY = 9999
