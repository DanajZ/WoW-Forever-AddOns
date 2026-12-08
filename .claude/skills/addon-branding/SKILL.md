---
name: addon-branding
description: Brand identity for this repo's addons ("The Cartographer's Collection"): naming rules, the logo/icon motif, the CurseForge clash check, and the registry of every addon's public name and emblem. Use before creating a new addon, renaming one, picking or changing a public name, drawing or changing a logo or in-game icon, or writing a CurseForge project page.
---

# Addon branding: The Cartographer's Collection

Every addon in this repo is published as part of one collection with a shared identity. The idea is an
old-world explorer's kit: maps, registers, surveys, seals, instruments and archives. It should feel
classic, serious and established, never cartoonish or like a magical gadget. The collection is
recognized by three things together: the **name style**, the **motif** (one emblem on a shared
leather-and-gold frame), and the **registry** below that keeps them consistent.

The identity is important to the user. Don't invent a name, emblem or style for an addon without going
through the process below, and don't quietly drift from the established look.

## Registry

Everything follows the public name: the folder and TOC are the public name without spaces, the
SavedVariables are `<Folder>DB` (and `<Folder>CharDB` per character), the global table (if any) is
`<Folder>`, and the addon has **one** slash command, short and themed, with no aliases.

| Public name | Folder | Command | Emblem | Accent | Formerly |
|---|---|---|---|---|---|
| World Gazetteer | WorldGazetteer | `/gaz` | Compass rose on a parchment disk, red north point | parchment, red | ForeverDB |
| World Gazetteer Data | WorldGazetteer_Data | — | Small compass resting on three bound volumes | blue, red, brown spines | ForeverDB_Data |
| Quest Cartography | QuestCartography | `/qcart` | Map scrap, dotted red route through gold stops 1-2-3 to a red pin | parchment, red | QuestPlanner |
| Resource Survey | ResourceSurvey | `/survey` | Magnifying glass over an herb sprig and an ore nugget | green, steel | FarmPlanner |
| Spell Vigil | SpellVigil | `/vigil` | Lit candle in a ring of glowing autocast-style dots | warm glow | BuffReminder |
| Inventory Seal | InventorySeal | `/seal` | Red wax seal stamped with a gold ring and diamond, gold ribbon tails (the same seal, outlined, marks favorite items: `Media/Seal.tga`) | wax red | FavoriteItems |
| Fading Ink | FadingInk | `/ink` | Parchment page whose lines of ink fade out toward the top | ink | ChatSweeper |
| Gilt Edge | GiltEdge | `/gilt` | Blue bound book with gold corners, gleaming gilded page edges | blue | ForeverUI |
| Fellowship Register | FellowshipRegister | `/fellows` | Open register with a quill, one name in red ink | red cover | PartyLedger |

Add a row whenever an addon is created or renamed. Before choosing a command, search the exported
Blizzard UI source for it (`"/<cmd>"` in `BlizzardInterfaceCode`) and check it isn't one of the
commands in this table.

## Naming rules

- English. One to three words. Easy to say, spell and search for.
- Drawn from the collection's vocabulary: cartography, records and registers, surveys, archives,
  instruments, bookbinding, scribes and seals. The name should hint at what the addon does
  (Fading Ink deletes old chat lines; Inventory Seal protects items).
- CurseForge moderation forbids, in the project name: the game name ("World of Warcraft", "WoW"),
  class names, version numbers or other technical info. We also leave out **"Forever"** (the client's
  name) so names don't read as game branding.
- Avoid generic single dictionary words (Almanac, Itinerary, Keepsake, Nudge: nearly all taken) and
  crowded patterns, especially the "-wise" suffix that several Forever authors already use.
- Don't pick a name close to an existing addon that does the same job, even if the exact title is
  free (e.g. "Group Dossier" vs. the existing "Dossier Forever").
- Check author names too: "ForeverUI" is an existing CurseForge author, so a project with that name
  would look like theirs.
- A data or companion addon is "<Parent name> Data" (or "<Parent name> <Role>"), with the parent's
  emblem in its logo.

### Already ruled out (taken or too close; don't propose again)

Almanac, Gazetteer (alone), Gleaner, Itinerary, Waymaker, Nudge, Keepsake, Keepsafe, Party Ledger,
Grudgebook, Pugbook, Wayfarer, Hearthkit, Questwright, Fieldnotes, Hoard Keeper, Framewise, Questwise,
Farmwise, Routewise, QuestRoute, Questpath, Quest Compass, Errands, Lantern, Codex, Chat Pruning,
Interface Details, Group Dossier, Field Kit, Odds and Ends, Marginalia (user found it odd).

Also free when checked but not chosen: Errand Runner, Dropwise, Spellnudge, Keepwise, Pugwise,
Lorewise, Lorelex, Niceties, Trimmings, Chat Broom, Harvest Index (weak match), Party Dossier, Quest Register, Realm Index, Personal Effects, Inkfade, Finishing Touches.

## Clash check (do this for every candidate name)

1. Search CurseForge's WoW section: `https://www.curseforge.com/wow/search?search=<name>` (spaces as
   `%20`). Use the `web-fetch` agent if there's no WebFetch tool; check several names in one request.
2. Classify each: **TAKEN** (same or near-identical title), **SIMILAR** (the words or stem appear in a
   longer title), or **FREE**. Also note any addon in the results that does the **same job**,
   whatever its name.
3. Caveat: CurseForge result pages are long, and the fetch tool often returns the result list only as a
   summary. When the header ("N Projects found for ...") wasn't read verbatim, tell the user, and ask
   them to type the name into CurseForge's search before creating the project.
4. Optionally check WoWInterface: `https://www.wowinterface.com/downloads/search.php?search=<name>`.
   Wago's search can't be read by the fetch tool.
5. Report the results in a table, recommend one name with reasons, and let the user decide.

## Visual identity

The logo generator is `tools/curseforge/build_logos.py`. Run `python tools/curseforge/build_logos.py
[Folder ...]`. It writes:

- `curseforge/<Folder>/logo.svg` and `logo.png`: the CurseForge logo, 400x400, framed. CurseForge
  requires 400x400, not a solid color, no copyrighted imagery, and not WebP.
- `addons/<Folder>/Media/Icon.tga` and `IconRound.tga`: the in-game icons, 128x128, emblem on
  leather with **no frame** (Blizzard draws its own borders). The script renders the emblem on a
  transparent background, measures its real outline, and centres and scales it from that, so an
  emblem drawn off-centre still comes out centred. `Icon.tga` (emblem fills 84%) is for square
  places: the TOC `## IconTexture`, the addon compartment, menu entries, map tabs. `IconRound.tga`
  is for places Blizzard masks round: `SetPortraitToAsset` portraits and minimap buttons. Its emblem
  is scaled so its farthest visible pixel sits at 74% of the circle's radius, because Blizzard's gold
  portrait ring covers the texture's outer edge (at 90% the compass rim and the bottoms of the book and
  candle were cut off in-game), and centred halfway between its box and the centre of its solid
  pixels, so thin details like the candle's glow dots don't pull the solid part off centre. Using the
  square icon there cuts the emblem's corners off and looks cramped. Check round icons in-game after
  changing them: a contact sheet doesn't show the ring.
- Extra textures an addon draws on other frames (Inventory Seal's favorite marker `Seal.tga`) are
  listed in `EXTRAS`. They're rendered with a transparent background and need a thick dark outline
  to stay visible at 14-16 px on any item icon; never reuse a Blizzard atlas for the addon's own mark.

Rules for every emblem:

- **Shared frame (logo only):** dark grained leather, gold double border with rounded corners, small
  gold diamonds in the four corners. Never change the frame for one addon; it's what ties the
  collection together.
- **One central object**, drawn as a real-world thing from the explorer's kit. No scenes, no
  characters, no text (apart from tiny numerals, as on the Quest Cartography stops).
- **Palette:** leather browns, gold gradients (`#fbe7a6 → #d9a945 → #8a5a1c`), parchment
  (`#f6e9c6 → #b8955a`), ink (`#2a180c`), wax red (`#9b1d14`). One extra accent colour per addon at
  most (Gilt Edge's blue, Resource Survey's green), and different from its neighbours'.
- **Original only:** drawn from shapes in code. Never trace, copy or embed Blizzard icons or anyone
  else's art.
- **Readable small:** check every new emblem at 64 px (CurseForge lists) and 24 px (AddOns list).
  Build a contact sheet with Pillow in the scratchpad and look at it before showing the user.
- Use the shared helpers (`compass`, `ragged_rect`, `star`, `shadow_rect`, `shadow_circle`, `text`)
  and the shared gradients (`gold`, `goldSide`, `parchment`) so new emblems match.

## Process: new addon

1. Understand what the addon does (its TOC `## Notes` and the user's description).
2. Propose 3-5 names that follow the naming rules, each with a one-line reason and an emblem idea.
3. Run the clash check on all of them, then recommend one. The user picks. Choose the slash command
   at the same time (short, themed, free in Blizzard's code and in the registry).
4. Create the addon under its final names from the start: folder `addons/<PublicNameNoSpaces>/`,
   `<Folder>.toc`, SavedVariables `<Folder>DB`, `SLASH_<FOLDER>1` only, frame and popup names
   prefixed with the folder name, and the `.luacheckrc` block.
5. Add an `emblem_<name>()` function and an `EMBLEMS` entry (keyed by folder) in `build_logos.py`,
   build, and review the contact sheet (logo next to two or three existing logos, plus the small
   sizes).
6. In the TOC: `## Title: <Public name>` and `## IconTexture: Interface\AddOns\<Folder>\Media\Icon`.
   Use the same icon path for the addon's window portrait (`SetPortraitToAsset`), minimap button and
   any button it adds to another addon. All player-visible text (Settings category, window titles,
   chat prefix, menus, tooltips, help) uses the public name with spaces.
7. Add the row to the registry above, and mention the name and icon in the addon's CHANGELOG.
8. When it's going on CurseForge, also write `curseforge/<Folder>/` (summary, description, release
   notes) in the collection's tone: what it does, how to turn it on, commands, requirements.

## Process: renaming an addon

A full rename changes everything at once, so public and internal names always match: CurseForge
name, `## Title`, logo, player-visible text, folder, TOC file, SavedVariables, global table, slash
command (no alias for the old one), frame / popup / binding names, other addons' `## Dependencies`
and API calls, `.luacheckrc`, the data pipeline's output paths, CLAUDE.md and this registry.
That's how the Dec 2026 rename was done (ForeverDB → WorldGazetteer and the rest).

What a rename costs, and how to handle it:

- **Saved settings:** the client stores them in `WTF\Account\<id>\SavedVariables\<Folder>.lua` (and
  per character under `<Realm>\<Character>\SavedVariables\`), under the variable names from the TOC.
  A new folder starts empty. With the game closed, copy each old file to the new file name and rename
  the variables inside (`FarmPlannerDB = ` → `ResourceSurveyDB = `). Keep the old files as a backup.
  Ask before touching the user's WTF folder.
- **Deployed copies:** remove the old folders from AddOns (`Deploy-Addon.ps1 -Remove -Name <Old>`)
  before deploying the new ones, so the two versions never load side by side.
- **Key bindings** are stored by binding name; the user sets a renamed binding's key again once.
- **Once an addon is published on CurseForge**, a folder or SavedVariables rename would wipe every
  player's settings. After publishing, change only the public name and visible text, unless the
  addon migrates its own saved data, and discuss it with the user first.
- Run the clash check for the new name, update the registry, and add a CHANGELOG line with the old
  and new names and command.
- A generated TOC (WorldGazetteer_Data) is changed in its generator
  (`tools/dropdata/worldgazetteer.py` `HEADER`), not by hand.
