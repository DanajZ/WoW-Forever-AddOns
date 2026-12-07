# CLAUDE.md

Monorepo of World of Warcraft addons targeting **WoW Forever** (Blizzard product `wowf`, client 1.60.x, TOC interface `16001`). Each addon lives in `addons/<Name>/`. Deployment is local only: addons are linked into the game's AddOns folder on this machine. There is no CurseForge or other publishing pipeline.

## Repo layout

```
addons/<Name>/          one folder per addon; folder name == TOC name
  <Name>.toc            metadata + load order
  *.lua / *.xml         code
  Bindings.xml          optional; loaded automatically by the client (not listed in the TOC)
  CHANGELOG.md          human-readable history (not shipped in zips)
scripts/
  Deploy-Addon.ps1      deploy: copy addons/<Name> into $env:WOW_ADDONS (snapshot, survives branch switches)
  Package-Addon.ps1     build dist/<Name>-<version>.zip for sharing by hand
  AddonBuild.ps1        shared helpers (file filter, version stamping); dot-sourced by the two above
tools/
  dropdata/             Python pipeline: CMaNGOS, QuestieDB, Everloot and Forever game files (wago.tools) -> SQLite (git-ignored)
                        -> addons/FarmPlanner/Data/Drops.lua, addons/ForeverDB_Data (records in TOC metadata), ForeverDB/Data/Rates.lua,
                        ForeverUI/Data/MapNPCs.lua (world map NPC icons)
.github/workflows/
  lint.yml              luacheck on push/PR
.luacheckrc             lint rules; per-addon allowed globals go here
```

## Deploy location

The deploy target is the **`WOW_ADDONS`** environment variable, which points at the game's `Interface\AddOns` folder. Never hardcode a game path in scripts or docs; read `$env:WOW_ADDONS` (scripts may accept an `-AddOnsPath` override). Scripts must fail with a clear message when it's unset rather than falling back to a guessed path.

On this machine it is `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns`. Saved variables are in `_forever_\WTF\Account\<id>\SavedVariables\<Name>.lua` (`WTF` sits next to `Interface`). Other third-party addons in that folder (ImprovedForever, Leatrix_Maps, RareScanner, Auctionator, ...) are useful references for what works on this client. Read them, but never edit them; CurseForge manages them.

## Blizzard UI source and API reference (exported from this client)

The user exported the client's own UI code to `_forever_\BlizzardInterfaceCode\Interface\AddOns\`, which is `$env:WOW_ADDONS\..\..\BlizzardInterfaceCode\Interface\AddOns`. It matches this exact client build, so **search it before guessing** how an API or Blizzard frame behaves:

- `Blizzard_APIDocumentationGenerated/*Documentation.lua` documents every `C_*` namespace, function, event and enum available on this client, with arguments, return values and whether it's protected/secret (e.g. `NamePlateDocumentation.lua`, `QuestLogDocumentation.lua`, `TooltipInfoDocumentation.lua`). If a function isn't there, assume it doesn't exist on Forever.
- The other `Blizzard_*` folders hold the real FrameXML Lua/XML. Use them for templates (`UICheckButtonTemplate`, `SecureActionButtonTemplate`), mixins, and how Blizzard frames like nameplates and the quest log are built and named.

It's read-only reference material outside the repo. Never edit or copy it into the repo. It goes stale when the client patches; if the build in `.build.info` changes, ask the user to re-export (`exportInterfaceFiles code` at the login-screen console).

## Target client facts

- Interface `16001` = client 1.60.1. It runs the **modern (retail-style) API**: `C_QuestLog`, `C_NamePlate`, `C_TooltipInfo`, `Settings.RegisterCanvasLayoutCategory`, `Menu.ModifyMenu`, `C_AddOns`, etc. Classic-era globals like `GetQuestLogTitle` may not exist.
- The flavor's internal name is `camelot`: a flavor-specific TOC would be `<Name>_Camelot.toc`. A single `<Name>.toc` with a multi-value `## Interface:` line is the norm here.
- Nameplates are **restricted**: anchoring to them works, but measuring them (`GetTop`, `GetHeight`) errors. Wrap any such access in `pcall`.
- Lua is 5.1 (WoW flavor): no `goto`, no integer division `//`, no `utf8` library. Use `bit`, `strsplit`, `wipe`, `tinsert`, etc.
- Don't guess about API availability on this client. Feature-detect (`if C_Foo and C_Foo.Bar then`), and when unsure say so and ask the user to check in-game with `/dump C_Foo` rather than assuming.
- **Secret values:** the client hides some unit data from addons (`UnitGUID`, `UnitCreatureID` and others are documented `SecretWhenUnitIdentityRestricted`, e.g. on some nameplates). Splitting, comparing or concatenating a secret value is blocked and logged as taint. Check `canaccessvalue(v)` (a global) before touching such a value; `ForeverDB.UnitNpcID` shows the pattern.

## Taint and the world map (learned the hard way)

An addon that touches Blizzard's world map the wrong way gets blamed for actions Blizzard's own code later tries. The symptom: shift-clicking the waypoint pin (the diamond) shows "<Addon> has been blocked from an action only available to the Blizzard UI", because that click copies `/way` with the protected `CopyToClipboard()`. Both ForeverDB and FarmPlanner hit this in Nov 2026. Four guesses were wrong before the taint log settled it, so read the log first next time.

What taints the map, and what to do instead:

- **Opening or switching the map from addon code** (`OpenWorldMap`, `ToggleWorldMap`, `WorldMapFrame:SetMapID`, `OpenMapToUserWaypoint`, even right after a click on the addon's own button). Blizzard then sets the map's zoom/scroll state inside the addon's call, so that state is addon-tainted. Any waypoint placed on that map afterwards, even by the player's own ctrl-click, has its position computed from it, and copying it is blocked. Reopening the map with M does not clear this. **Never open or switch the world map from addon code.** Mark things on the map and tell the player which zone to open (ForeverDB "Mark on Map", FarmPlanner `/farm map`).
- **Registering a data provider** (`WorldMapFrame:AddDataProvider`). Blizzard's map code then calls the addon on every refresh. **Don't add data providers.** Draw on a frame parented to `WorldMapFrame:GetCanvas()` and redraw from `hooksecurefunc(WorldMapFrame, "OnMapChanged" / "OnCanvasScaleChanged" / "OnCanvasSizeChanged", ...)` plus `WorldMapFrame:HookScript("OnShow"/"OnHide", ...)`. Hooks never taint Blizzard's code (`ForeverDB/UI/Map.lua`, `FarmPlanner/MapOverlay.lua`).
- **Placing a waypoint from addon code** (`C_Map.SetUserWaypoint` + `C_SuperTrack.SetSuperTrackedUserWaypoint`) turned out to be **fine** once the two points above were fixed: the user confirmed shift-click copying works on waypoints the addons place.
- Related: acquiring a map pin calls the protected `SetPassThroughButtons`, so anything that makes Blizzard draw pins inside an addon's call can be blocked.

How to diagnose taint (don't guess):

1. Ask the user to run `/console taintLog 1`, `/reload`, reproduce, then `/reload` again so the log is flushed.
2. Read `$env:WOW_ADDONS\..\..\Logs\taint.log` yourself (it sits in `_forever_\Logs`). "Execution tainted by <Addon> while reading field <x>" names the tainted table field and the Blizzard line that read it. "An action was blocked because of taint from <Addon> - <Function>()" names the protected call. Check the file's timestamp against the test: if logging was off, the file is stale.
3. Then look up the Blizzard code at that line in the exported UI source to see where the field was written.
4. Ask the user to turn it off afterwards (`/console taintLog 0`).

## Addon code conventions

- Start every file with `local ADDON_NAME, ns = ...` and share state between files through `ns`. Expose at most one global table named after the addon, and only if other addons or keybindings need it.
- **No accidental globals.** Everything is `local` unless it truly has to be global (SavedVariables, `SLASH_*`, `BINDING_*`, functions called from `Bindings.xml`). Add each intentional global to that addon's block in `.luacheckrc`.
- Prefix every named frame and global with the addon name (or a short unique tag like `QMM`) to avoid collisions.
- SavedVariables: declare them in the TOC, initialize them on `ADDON_LOADED` for `ADDON_NAME`, and merge in a `defaults` table so new options get default values for existing users. Never assume a saved table has the current shape.
- **Everything is opt-in.** When you add a feature, module or option to an addon, its default in `defaults` must be off (`false`/disabled), so existing users see no change until they turn it on. This applies to new addons too: a fresh install changes nothing until the player enables a module (in the options panel or with a slash command). Mention the new toggle in the CHANGELOG line and tell the user how to enable it for testing.
- Build UI on `PLAYER_LOGIN`. Register heavy runtime events only after that.
- **Combat lockdown:** secure frames, attributes, bindings and protected functions (`TargetUnit`, `CastSpell`, `SetOverrideBinding*` on secure frames, `SetCVar` for some CVars) can't change while `InCombatLockdown()` is true. Guard with `InCombatLockdown()` and defer to `PLAYER_REGEN_ENABLED`. Addons cannot target or cast on their own. They can only prepare a `SecureActionButtonTemplate` that the player clicks or presses a key for.
- Throttle `OnUpdate` work with an elapsed-time accumulator. Never scan every frame.
- Wrap calls to flaky or client-specific APIs in `pcall`. Keep the last error somewhere a `/<cmd> debug` command can print it. Errors in a WoW event handler otherwise disappear or spam the user.
- Each addon should have a slash command with `help` and `debug` subcommands. `debug` prints internal state, which is the main way to diagnose issues the user reports.
- Style: tabs for indentation in Lua/TOC/XML, `PascalCase` for functions, `camelCase` for locals and fields, `UPPER_SNAKE` for constants. Use section banners like the existing code does.

## Visual style: match the official UI

Anything an addon draws in the game must look like part of Blizzard's own UI on this client, so it blends in seamlessly. Never use flat color boxes, plain fonts or homemade borders where Blizzard has a look for that kind of element.

- **Copy, don't invent.** Before styling a new element, find the closest Blizzard equivalent in the exported UI source and use its templates, atlases, fonts and sizes. Prefer inheriting the real template (`UIPanelButtonTemplate`, `UICheckButtonTemplate`, `WowStyle1DropdownTemplate`, `ContainerFrameItemButtonTemplate`, `PortraitFrameFlatTemplate`, ...). If a template can't be used (e.g. a secure button), rebuild it with the same atlases and proportions.
- **Buttons with icons** use the action-button art, as `ActionButtonTemplate.xml` does: `UI-HUD-ActionBar-IconFrame-Background`, the icon masked with `UI-HUD-ActionBar-IconFrame-Mask`, normal `UI-HUD-ActionBar-IconFrame`, pushed `...-IconFrame-Down`, highlight `...-IconFrame-Mouseover`. Keep the 45x45 button / 46x45 frame proportions when scaling.
- **Fonts and colors:** use Blizzard font objects (`GameFontNormal`, `GameFontHighlight`, `GameFontNormalLarge`, `NumberFontNormal`, ...) and color constants (`NORMAL_FONT_COLOR`, `HIGHLIGHT_FONT_COLOR`, item quality colors) rather than raw RGB.
- **Placement and scale:** line new elements up with the frame they join, using the same spacing Blizzard uses there. Match the parent's scale, keep at least the spacing Blizzard leaves between neighboring elements, and don't cover existing art.
- **Tooltips** go through `GameTooltip` with Blizzard's helpers (`GameTooltip_SetTitle`, `GameTooltip_AddNormalLine`, `SetSpellByID`, ...).
- **Options panels** use the Settings canvas and the standard templates (checkbox, slider, dropdown, panel button, color swatch).
- **Options panel controls must show the saved value.** Don't rely on a control's own `OnShow` to load its state: inside the Settings window on this client it doesn't fire reliably, and every checkbox showed unchecked while the settings were on (QuestPlanner, FarmPlanner, Dec 2026). Set each control's state when it's created, and refresh every control from the panel's `OnShow` (keep a list of refresh functions; see `QuestPlanner/Options.lua`). Use `SetChecked(ns.db[key] and true or false)`. Anything else that changes a setting (a slash command, a right-click menu) is then picked up the next time the panel opens.
- **Exceptions:** user-customizable decoration (like a border color they pick) is fine, but its default should look at home next to the stock UI. Temporary helpers such as a drag handle may be simple, but should still use Blizzard art where it exists.
- After a visual change, tell the user what to look at in-game; Claude can't see the result, so ask for a screenshot or description if placement or look is uncertain.

## TOC rules

- `## Interface:` takes a comma-separated list. `16001` must always be included. Extra flavors are fine if the code feature-detects.
- `## Version: @project-version@`: `Deploy-Addon.ps1` and `Package-Addon.ps1` replace this when they copy the files.
- Use `## IconTexture:` and `## Notes:` for the in-game addon list.

## Dev loop

1. Edit code.
2. `powershell -ExecutionPolicy Bypass -File scripts\Deploy-Addon.ps1 -Name <Name>` copies the addon into `$env:WOW_ADDONS` (omit `-Name` for every addon). The copy is a snapshot, so switching branches doesn't change what the game loads until you deploy again. `@project-version@` becomes the tag or `dev-<hash>[-dirty]`, and a `.deploy-info` file records branch/commit/time (`-Status` lists it). The script replaces only folders it deployed itself (or old junctions); any other same-named folder is moved to `AddOns.backup\`, never deleted. `-Remove` removes a deployed addon.
3. In-game: `/reload` picks up Lua/XML changes. **Adding or renaming files or changing the TOC needs a full client restart.**
4. Debug tools in-game: `/console scriptErrors 1` (or the BugSack/BugGrabber addons), `/dump <expr>`, `/fstack` (frame under the mouse), `/etrace` (event trace), and the addon's own `/<cmd> debug`.

Claude cannot run the game. After a change, tell the user exactly what to test in-game and what output to expect, and ask for `/dump` or `debug` output instead of guessing at runtime behavior. Don't claim something works in-game when it has only been reviewed.

Deploying into the game folder is outside the repo, so it's the user's call. Run `Deploy-Addon.ps1` only when asked, and never delete anything else in the AddOns folder.

## Checks before committing

- Run `luacheck .` from the repo root (installed at `C:\Users\Danaj\bin\luacheck.exe`; CI runs it too). It must report 0 warnings / 0 errors.
- Check that new intentional globals are listed in `.luacheckrc` and new files are listed in the TOC in load order.
- Generated data files (`FarmPlanner/Data/Drops.lua`, `ForeverDB/Data/Rates.lua`, `ForeverDB_Data/ForeverDB_Data.toc`, `ForeverUI/Data/MapNPCs.lua`, ...) that show up as modified are real refreshes from the `tools/dropdata` pipeline: always check them in. Commit them on their own, separate from code changes, as `Refresh drop and rate data from Everloot (<date>)`. Don't revert or leave them out.
- `.vscode/settings.json` is auto-generated (the Lua language server adds the WoW globals the code uses to it). Whenever it shows up as modified, check it in with whatever else you're committing. Don't leave it out because you didn't edit it yourself.
- Add a line at the top of the addon's `CHANGELOG.md` list (newest first) describing the change. There is no `## Unreleased` section: everything pushed counts as released.

## Versioning and zips

- To mark a version, `git tag <Name>/v<x.y.z>`.
- `powershell -ExecutionPolicy Bypass -File scripts\Package-Addon.ps1 -Name <Name>` writes `dist/<Name>-<version>.zip` (layout `<Name>/...`, the version taken from the latest `<Name>/v*` tag). Use it to share an addon or install it by hand on another machine.

Never commit or tag on the user's behalf unless they ask.

## Adding a new addon

Create `addons/<Name>/` with `<Name>.toc` and the Lua files, plus a `CHANGELOG.md`. Add a `files["addons/<Name>/"]` block to `.luacheckrc`, then (when the user wants it deployed) run `Deploy-Addon.ps1 -Name <Name>`.
