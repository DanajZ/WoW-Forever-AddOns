# World Gazetteer

*A searchable atlas of WoW Forever, made for the Forever client (1.60).*

Where does it drop, who sells it, which quest needs it, where does that mob stand? World Gazetteer answers all of it in one window, without leaving the game. Every item, creature, object, quest, spell, zone and faction is in it, and every name links to its own page.

## Features

- **The database window**, laid out like the Auction House: a tab per kind, a category tree (item types, creature roles, gathering nodes, professions, zones by continent), a search box and sortable results.
- **Search with filters**: type a name, or narrow it down:
  - `mobs lvl:20-30 zone:duskwood role:vendor`
  - `items q:rare,epic slot:2h ilvl:50+`
  - `zone:"burning steppes"`
- **Item pages**: every source with its chance (drops, vendors, quests, crafting, containers, fishing, disenchanting), what the item is needed for, and drop rates seen on Forever.
- **Creature pages**: drops, spawn points, what they sell or teach, their quests and reputation.
- **Quest pages**: objectives, who starts and ends it, rewards, the quest chain and the quest text.
- **Mark on Map**: pins on the world map for a creature's or object's spawn points.
- **Alt-click any item** (optional; bags, bank, loot, vendor, character sheet, chat links) to open its page.
- **Show in World Gazetteer** (optional) in your target's and focus's right-click menu.
- Optional tooltip lines: a creature's best drops, and what an item disenchants into.

## Getting started

Type `/gaz`. That's it: nothing changes on your screen until you open the window.

The minimap button, Alt-click on items and Show in World Gazetteer in portrait menus are **off until you turn them on** in `/gaz options`.

## Commands

- `/gaz`: open or close the window
- `/gaz <text>`: search (filters work here too)
- `/gaz item <link>`, `/gaz npc hogger`: open one page
- `/gaz target`: your target's page
- `/gaz syntax`: every search filter
- `/gaz clearmap`: remove World Gazetteer's map pins
- `/gaz options`, `/gaz debug`

## Requirements

**World Gazetteer Data** holds the records. The CurseForge app installs it for you.

## Data sources

Classic data from [CMaNGOS classic-db](https://github.com/cmangos/classic-db) and [QuestieDB](https://github.com/Questie/Questie) (both GPL-3.0) and Forever's own game data via wago.tools. Forever drop rates: Data from Everloot (https://everloot.app), CC BY-SA 4.0. They stay under that licence in this addon. Classic chances are a fallback: where Forever's rates are known, they win.

## The Cartographer's Collection

Addons for WoW Forever that share one look and work well together: **World Gazetteer**, **Quest Cartography**, **Resource Survey**, **Spell Vigil**, **Inventory Seal**, **Fading Ink**, **Gilt Edge** and **Fellowship Register**.

Licensed under GPL-3.0. Found a problem? Leave a comment with what you did and what you saw; `/gaz debug` output helps a lot.
