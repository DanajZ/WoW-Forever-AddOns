# Quest Cartography

*Your quests, charted into one route. Made for the Forever client (1.60).*

Pick the quests you want to do, from your quest log or ones you haven't found yet, and Quest Cartography plans the order: every pickup, objective and turn-in, timed with walking, the flight paths you know, boats, zeppelins and the tram. Then it walks you through it, step by step, on the world map, the minimap and an on-screen tracker.

## Features

- **Any quest**: import your quest log, search for quests in the route window, or add them from World Gazetteer's quest pages. Quests a quest needs first are added too.
- **Smart objectives**: kills and drops go to the best camp near the quest; items you can buy go to a vendor.
- **Real travel**: on foot you cross from zone to zone where you actually can, not over mountains. It only uses flight paths you know: it learns them when you open a flight master's map.
- **Dungeon quests**: everything a dungeon needs becomes one run, with as few runs as possible. You can save the dungeon runs for the end, or leave dungeon quests out.
- **Quests that rule each other out** (only one of two can be done) aren't both put in the route.
- **On the map**: the route as a line with numbered steps (all of them, or only the next few), the next step on the minimap, and the current step's area.
- **Route tracker**: the next steps on screen. It can sit right below Blizzard's quest tracker and move with it.

## Getting started

Quest Cartography is **off until you turn it on**:

1. `/qcart enable`
2. `/qcart import` to add the quests in your log, or `/qcart add <quest>` for others.
3. `/qcart` opens the route window. The first step is on your map.

## Commands

- `/qcart`: open or close the route window
- `/qcart enable | disable`
- `/qcart add <quest>`, `/qcart remove <quest>`, `/qcart import`, `/qcart clear`
- `/qcart route`: plan again from where you stand
- `/qcart next`: waypoint to the next step
- `/qcart list`, `/qcart tracker`, `/qcart options`, `/qcart debug`

## Requirements

**World Gazetteer** (and its data). The CurseForge app installs both for you.

## The Cartographer's Collection

Addons for WoW Forever that share one look and work well together: **World Gazetteer**, **Quest Cartography**, **Resource Survey**, **Spell Vigil**, **Inventory Seal**, **Fading Ink**, **Gilt Edge** and **Fellowship Register**.

Licensed under GPL-3.0. Found a problem? Leave a comment with what you did and what you saw; `/qcart debug` output helps a lot.
