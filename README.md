# WoW Forever AddOns

World of Warcraft addons for the WoW Forever client (interface 16001).

| Addon | Description |
| --- | --- |
| [ForeverUI](addons/ForeverUI) | Small UI improvements: bags, action bar art, micro menu, XP on the player frame, quest icons above enemy nameplates. |

## Setup

Point `WOW_ADDONS` at your game's `Interface\AddOns` folder (one time, per user), then open a new terminal:

```powershell
[Environment]::SetEnvironmentVariable('WOW_ADDONS', 'C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns', 'User')
```

## Deploy

```powershell
# Copy repo addons into $env:WOW_ADDONS (a snapshot: switching branches doesn't change the game's copy)
powershell -ExecutionPolicy Bypass -File scripts\Deploy-Addon.ps1                       # all addons
powershell -ExecutionPolicy Bypass -File scripts\Deploy-Addon.ps1 -Name ForeverUI  # one addon
powershell -ExecutionPolicy Bypass -File scripts\Deploy-Addon.ps1 -Status               # what's deployed, from which branch/commit
powershell -ExecutionPolicy Bypass -File scripts\Deploy-Addon.ps1 -Name ForeverUI -Remove
```

Re-run the deploy after editing code, then `/reload` in-game. New files or TOC changes need a full client restart. A same-named folder that this script didn't create is moved to `AddOns.backup\`, never deleted.

## Zip for sharing

```powershell
powershell -ExecutionPolicy Bypass -File scripts\Package-Addon.ps1 -Name ForeverUI   # -> dist\
```

Extract the zip into another machine's `Interface\AddOns\`.
