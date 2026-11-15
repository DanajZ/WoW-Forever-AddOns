# ForeverUI

## Unreleased

- Initial version with one feature: the reagent bag shows inside the combined bag window, as its own block of slots at the bottom, instead of in a separate window. Reagent slots get a colored border (green by default; color, opacity and thickness can be changed, or the border turned off). Options panel, `/fui` slash commands (`help`, `debug`, `reagent on`, `reagent off`).
- Bag window size option (50-150%).
- Disenchant button left of the bag search box, with a size option (only if you know Disenchant; hidden in combat). The search box moves right to make room.
- Bag slots bar: hide it from its normal spot, and show it under the bag window while bags are open (scaled to the window's width) (`/fui bagbar ...`).
- Drag the bag window by its title bar or border; the spot is saved (`/fui bagpos reset` puts it back).
- Micro menu: per-button show / hide / show when it has a notification (badge or flash) / show when there are points to spend (Talents, Legacy). `/fui micro on | off`.
