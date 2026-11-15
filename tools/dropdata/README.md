# dropdata

Builds the drop-rate data file for the FarmPlanner addon (`addons/FarmPlanner/Data/Drops.lua`).
Python 3.10+, standard library only. Data is kept in a local SQLite file (`drops.sqlite`, git-ignored).

## Sources

| Source | What | Refresh | Change detection |
|---|---|---|---|
| [CMaNGOS classic-db](https://github.com/cmangos/classic-db) | Classic loot tables, resolved to the chance an item is in one loot window, for kills, skinning, pickpocketing, objects (chests, herbs, ore), containers and fishing. Also NPC/object names, levels and spawn counts. GPL-3.0. | daily | GitHub ETag on the `Full_DB/` listing (an unchanged listing is a free 304), then the dump's git sha. The 13 MB dump is only downloaded when it changed. |
| [wago.tools](https://wago.tools) DB2 exports of the newest `wowf` build: `SpellReagents`, `SpellEffect`, `SkillLineAbility`, `SkillLine`, `ItemEffect`, `ItemXItemEffect` | Forever's own recipes (4 Silk Cloth -> Bolt of Silk Cloth) and right-click item conversions (Greater <-> Lesser essences). Blizzard's game data. | daily | Newest build on `/api/builds`; the six CSVs are only downloaded for a new build. |
| [Everloot](https://everloot.app/docs/api) `/api/rollups/drops` | Drop rates observed on WoW Forever by players, with loot-window and player counts. CC BY-SA 4.0: keep the credit line wherever the data is shown. | every 30 min (the snapshot is rebuilt about every 10 min) | `dataAsOf`. Changed rates are upserted and every change is kept in `everloot_history`. |

Wowhead is not used: it blocks scripted access and its robots.txt disallows crawlers.

The CMaNGOS full dump was last regenerated in January 2024. Later fixes live in `Updates/*.sql` as MySQL scripts, which this tool doesn't apply.

## Usage

```powershell
python tools\dropdata\dropdata.py update     # pull what changed; rebuild the Lua file only if something did
python tools\dropdata\dropdata.py watch      # repeat on a schedule until Ctrl+C
python tools\dropdata\dropdata.py status     # counts, data dates, last runs
python tools\dropdata\dropdata.py build --scope all   # export every item, not just reagents
```

Options: `--force` (skip change detection), `--min-chance 0.2` (percent), `--max-sources 100`,
`--interval 1800` / `--classic-interval 86400` (watch), `--db`, `--cache`, `--out`.

Set `EVERLOOT_API_KEY` (free key from everloot.app) for 5,000 rows per page and 2,000 requests per hour.
Without it the API allows 500 rows per page and 30 requests per hour, which is still enough for an hourly pull today.
Never commit the key.

After a rebuild, deploy the addon and `/reload` in game.

## Files

- `dropdata.py`: command line
- `classic.py`: CMaNGOS dump parser and loot resolver
- `everloot.py`: Everloot puller and name linking
- `gamefiles.py`: recipes and item conversions from Forever's game tables
- `export.py`: Lua writer (the packed format is documented at the top)
- `db.py`: schema and run log
- `net.py`: HTTP with retries, Retry-After and 304 handling
