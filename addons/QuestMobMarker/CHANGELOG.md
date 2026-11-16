# QuestMobMarker

## Unreleased

- Remove auto lock-on (TAB/keybind targeting, on-screen toggle button, quest-log right-click flagging, `/qmm toggle|on|off|list|clear`, key bindings).
- Remove the nameplate draw-distance option (the addon no longer changes `nameplateMaxDistance`).
- Remove unused code flagged by luacheck.
- Fix: non-quest mobs got a quest icon mid-fight because the tooltip's "40% Threat" line was read as an unfinished objective.

## v1.0.0

- Initial release: quest icons above enemy nameplates, optional auto lock-on via secure TAB/keybind, options panel, `/qmm` slash commands.
