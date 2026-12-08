# Resource Survey

*Know where to farm before you set out. Made for the Forever client (1.60).*

Tell Resource Survey what you need (an item, or a recipe's reagents) and it ranks the zones to farm it in: by how many sources spawn there, whether they suit your level, and how often they drop it. Save it as a plan and it maps out a route: a vendor stop for what you can buy, and as few farming zones as possible for the rest.

## Features

- **Farm Reagents** button in your profession window (optional), or `/survey <item>`. Set an amount (20 crafts, or 20 of an item) and it counts what's already in your bags and bank.
- **Crafted reagents** break down into what they're made of (Bolt of Silk Cloth into Silk Cloth, bars into ore).
- **Drop rates** from three sources, best first: the loot you've recorded yourself, Forever rates from Everloot, and Classic chances as a fallback.
- **Saved plans with a route**, ordered from where you stand.
- **On the world map**: a Resource Survey tab next to the quest log with your plan's steps and waypoints, the route as a line, and each step's farm area drawn in red, so it never reads as a quest.
- **On the minimap**: your farm spawns as dots, and the next step on its edge.
- **While farming**: an icon by the nameplate of mobs that drop what you still need, and a line in their tooltip.
- **Auction prices** in the planner when Auctionator is installed.

## Getting started

Type `/survey <item>`, or `/survey recipe` with a recipe open in your profession window. Press **Save Plan** to get a route.

Everything Resource Survey adds to the game's own windows is **off until you turn it on** in `/survey options`: the Farm Reagents button, the world map tab, the route and farm areas on the map, the minimap dots, nameplate icons and tooltip lines. Tick the ones you want.

## Commands

- `/survey`: open or close the planner
- `/survey <item>`, `/survey 20 <item>`: plan an item, or an amount of it
- `/survey recipe`: plan the recipe open in your profession window
- `/survey plans`, `/survey plan <number>`, `/survey route`
- `/survey map`: where to find your plan on the map
- `/survey db [name]`: look it up in World Gazetteer
- `/survey options`, `/survey forget`, `/survey debug`

## Requirements

**World Gazetteer** (and its data); the CurseForge app installs both for you. Optional: **Auctionator** for prices.

## Credits

Forever drop rates: Data from Everloot (https://everloot.app), CC BY-SA 4.0. Classic drop chances from [CMaNGOS classic-db](https://github.com/cmangos/classic-db) and spawns from [QuestieDB](https://github.com/Questie/Questie) (both GPL-3.0); recipes from Forever's own game files via wago.tools. The Everloot rates stay under CC BY-SA 4.0 in this addon.

## The Cartographer's Collection

Addons for WoW Forever that share one look and work well together: **World Gazetteer**, **Quest Cartography**, **Resource Survey**, **Spell Vigil**, **Inventory Seal**, **Fading Ink**, **Gilt Edge** and **Fellowship Register**.

Licensed under GPL-3.0. Found a problem? Leave a comment with what you did and what you saw; `/survey debug` output helps a lot.
