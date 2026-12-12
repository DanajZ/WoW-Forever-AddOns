# Spell Vigil

*A watchful eye on your buffs. Made for the Forever client (1.60).*

When a buff you should have is missing and its spell is ready, Spell Vigil puts a moving border on that spell's action bar button, like a pet's autocast, in your class color. Cast it and the border goes away. No pop-ups, no sounds, nothing to read: the button you need simply lights up.

## Features

- **Three kinds of reminder**: you lack the buff, someone in your group lacks it, or nobody has yours (a Soulstone kept on someone).
- **Rules you can edit**: any number of conditions, such as you don't carry an item, in or out of combat, in a group or solo, with or without your pet.
- **Items and weapon enchants**: a carried item can glow instead of the spell, and temporary weapon enchants (Firestone, poisons, oils) count too.
- **About to expire** (optional): a buff with little time left glows again before it runs out. You pick how early.
- **Example reminders for every class**, all off until you turn them on: class buffs and group buffs (Arcane Intellect, Power Word: Fortitude, Mark of the Wild, Blessings and Auras, Battle Shout), armors and shields, shaman weapon imbues, rogue poisons, conjured food, water and mana gems, Healthstone, Soulstone and Firestone, and a nudge to summon your pet. They're ordinary reminders: edit or delete them, or add your own.
- **The Spell Vigil window**, styled like Blizzard's Cooldown Settings: drag a reminder between sections, drop a spell from your spellbook to add it, right-click to edit.

## Getting started

Spell Vigil is **off until you turn it on**:

1. `/vigil on` (or tick Show reminders in the window or the options).
2. Warlocks get the built-in reminders right away. Every class can add its own: type `/vigil`, then press Add Reminder or drop a spell from your spellbook onto the window.

## Commands

- `/vigil`: open or close the window
- `/vigil on | off`: all reminders
- `/vigil add [self|party|single] <spell>`, `/vigil remove <spell>`
- `/vigil expiring on | off | <seconds>`
- `/vigil list`, `/vigil auras`, `/vigil bars`, `/vigil test`, `/vigil debug`

## The Cartographer's Collection

Addons for WoW Forever that share one look and work well together: **World Gazetteer**, **Quest Cartography**, **Resource Survey**, **Spell Vigil**, **Inventory Seal**, **Fading Ink**, **Gilt Edge** and **Fellowship Register**.

Licensed under GPL-3.0. Found a problem? Leave a comment with what you did and what you saw; `/vigil debug` output helps a lot.
