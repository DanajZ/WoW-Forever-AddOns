# WoW Forever AddOns

World of Warcraft addons for the WoW Forever client (interface 16001).

| Addon | Description |
| --- | --- |
| [QuestMobMarker](addons/QuestMobMarker) | Quest icon above enemy nameplates for mobs you still need, with optional auto lock-on. |

## Setup

Point `WOW_ADDONS` at your game's `Interface\AddOns` folder (one time, per user), then open a new terminal:

```powershell
[Environment]::SetEnvironmentVariable('WOW_ADDONS', 'C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns', 'User')
```

## Deploy

```powershell
# Link repo addons into $env:WOW_ADDONS (junctions; existing folders are backed up to AddOns.backup\)
powershell -ExecutionPolicy Bypass -File scripts\Link-Addon.ps1                       # all addons
powershell -ExecutionPolicy Bypass -File scripts\Link-Addon.ps1 -Name QuestMobMarker  # one addon
powershell -ExecutionPolicy Bypass -File scripts\Link-Addon.ps1 -Name QuestMobMarker -Unlink
```

After linking, `/reload` in-game picks up code changes. New files or TOC changes need a full client restart.

## Zip for sharing

```powershell
powershell -ExecutionPolicy Bypass -File scripts\Package-Addon.ps1 -Name QuestMobMarker   # -> dist\
```

Extract the zip into another machine's `Interface\AddOns\`.
