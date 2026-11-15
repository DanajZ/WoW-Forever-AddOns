# ForeverUI

## Unreleased

- Initial version with one feature: the reagent bag shows inside the combined bag window, as its own block of slots at the bottom, instead of in a separate window. Reagent slots get a colored border (green by default; color, opacity and thickness can be changed, or the border turned off). Options panel, `/fui` slash commands (`help`, `debug`, `reagent on`, `reagent off`).
- Bag window size option (50-150%).
- Disenchant button left of the bag search box, with a size option (only if you know Disenchant; hidden in combat). The search box moves right to make room.
- Bag slots bar: hide it from its normal spot, and show it under the bag window while bags are open (scaled to the window's width) (`/fui bagbar ...`).
- Drag the bag window by its title bar or border; the spot is saved (`/fui bagpos reset` puts it back).
- Micro menu: per-button show / hide / show when it has a notification (badge or flash) / show when there are points to spend (Talents, Legacy). `/fui micro on | off`.
- Micro menu: while buttons are hidden, the ones still shown sit at the menu's right edge and fill in leftwards, instead of staying where they'd be in the full menu.
- XP in the player frame: the strip behind your name fills with your experience, in the XP bar's colors (purple, blue while rested, lighter section for how far rested XP reaches), plus XP lines in the player frame tooltip. Fills smoothly on XP gain; hidden at max level. Opacity, height, position and width options. XP numbers (`1,234 / 5,678` in place of your name, percent at the right end) on mouseover of the strip, always, or never; option to always hide your name. Option to hide Blizzard's experience bar (only while it shows XP; reputation etc. still show), also as a checkbox in Edit Mode's Experience Bar settings. `/fui xp on | off | text | name | bar | height | width | move | test`.
- Action bar art: action bars 2-8 get the main action bar's art (frame behind the bar, button slots, dividers between buttons; turned a quarter turn on vertical bars), on by default. Each bar has a "Hide Bar Art" checkbox in Edit Mode and in the options. `/fui barart show | hide`.
- Fix: with "Hide Blizzard's experience bar" on, the bar showed again after a /reload until Edit Mode was opened and closed. The client restores the bar's alpha after login without any hookable call, so while the option is on a light check (10 times a second, only while the bar is hidden) hides it again.
- `/fui debug` also saves its output, plus a trace of recent internal events, to `ForeverUIDB.debugLogs` (last 5 runs). The game writes it to `SavedVariables\ForeverUI.lua` on `/reload` or logout.
