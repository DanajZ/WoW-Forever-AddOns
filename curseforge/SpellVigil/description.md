# Spell Vigil

*A watchful eye on your buffs. Made for the Forever client (1.60).*

When a buff you should have is missing and its spell is ready, Spell Vigil puts a moving border on that spell's action bar button, like a pet's autocast, in your class color. Cast it and the border goes away. Nothing to read: the button you need simply lights up. If you want more, a reminder can also play a sound and show its icon on screen.

## Features

- **Three kinds of reminder**: you lack the buff, someone in your group lacks it, or nobody has yours (a Soulstone kept on someone).
- **Rules you can edit**: any number of conditions, such as you don't carry an item, in or out of combat, in a group or solo, with or without your pet.
- **Items and weapon enchants**: a carried item can glow instead of the spell, and temporary weapon enchants (Firestone, poisons, oils) count too.
- **About to expire** (optional): a buff with little time left glows again before it runs out. You pick how early, for all reminders or per reminder.
- **Alerts** (optional, per reminder), like Blizzard's Cooldown Settings: a sound (the same sounds, or text to speech that reads the reminder's name) and an on-screen icon with the action bar border, Marching Ants or a Flash, shown for as long as the reminder glows.
- **A frame in HUD Edit Mode** for the on-screen icons: drag it, snap it to other frames and the grid, nudge it with the arrow keys, and set orientation, columns, icon size, padding, opacity and names.
- **Works in combat**: the game hides other players' buffs from addons during combat, so Spell Vigil follows your own casts. Rebuff someone (or cast the group version, like Arcane Brilliance) and the reminder clears right away.
- **Example reminders for every class**, all off until you turn them on: class buffs and group buffs (Arcane Intellect, Power Word: Fortitude, Mark of the Wild, Blessings and Auras, Battle Shout), armors and shields, shaman weapon imbues, rogue poisons, conjured food, water and mana gems, Healthstone, Soulstone and Firestone, and a nudge to summon your pet. They're ordinary reminders: edit or delete them, or add your own.
- **The Spell Vigil window**, styled like Blizzard's Cooldown Settings: drag a reminder between sections, drop a spell from your spellbook to add it, right-click to edit or delete.

## Getting started

Spell Vigil is **off until you turn it on**:

1. `/vigil on` (or tick Show reminders in the window or the options).
2. Type `/vigil`. Your class's example reminders wait in Not reminded: drag the ones you want into a section above. Or press Add Reminder, or drop a spell from your spellbook onto the window.
3. Optional: in a reminder's editor, pick a Sound and a Visual under "Alert when it starts glowing". To place the on-screen icons, tick "Show the alert frame in HUD Edit Mode" in the Display tab and open Edit Mode (Esc > Edit Mode).

## Commands

- `/vigil`: open or close the window
- `/vigil on | off`: all reminders
- `/vigil add [self|party|single] <spell>`, `/vigil remove <spell>`
- `/vigil expiring on | off | <seconds>`
- `/vigil list`, `/vigil auras`, `/vigil bars`, `/vigil test`, `/vigil move`, `/vigil debug`

## The Cartographer's Collection

Addons for WoW Forever that share one look and work well together: **World Gazetteer**, **Quest Cartography**, **Resource Survey**, **Spell Vigil**, **Inventory Seal**, **Fading Ink**, **Gilt Edge** and **Fellowship Register**.

Licensed under GPL-3.0. Found a problem? Leave a comment with what you did and what you saw; `/vigil debug` output helps a lot.
