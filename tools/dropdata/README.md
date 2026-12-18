# dropdata

Builds the data for ResourceSurvey (`addons/ResourceSurvey/Data/Drops.lua`: reagent sources and recipes; its mob & drop database is WorldGazetteer now) and WorldGazetteer
(`addons/WorldGazetteer_Data/WorldGazetteer_Data.toc`, `addons/WorldGazetteer/Data/Rates.lua`), and GiltEdge's world map NPC icons and library books
(`addons/GiltEdge/Data/MapNPCs.lua`, `addons/GiltEdge/Data/LibraryBooks.lua`, written with WorldGazetteer's data from the same sources), and QuestCartography's
dungeon entrances and transports (`addons/QuestCartography/Data/Dungeons.lua`, `Transports.lua`).
Python 3.10+, standard library only. Data is kept in a local SQLite file (`drops.sqlite`, git-ignored).

## Sources

| Source | What | Refresh | Change detection |
|---|---|---|---|
| [CMaNGOS classic-db](https://github.com/cmangos/classic-db) | Classic loot tables, resolved to the chance an item is in one loot window, for kills, skinning, pickpocketing, objects (chests, herbs, ore), containers and fishing. Also NPC/object names, levels and spawn counts. GPL-3.0. | daily | GitHub ETag on the `Full_DB/` listing (an unchanged listing is a free 304), then the dump's git sha. The 13 MB dump is only downloaded when it changed. |
| [wago.tools](https://wago.tools) DB2 exports of the newest `wowf` build: `SpellReagents`, `SpellEffect`, `SkillLineAbility`, `SkillLine`, `ItemEffect`, `ItemXItemEffect` | Forever's own recipes (4 Silk Cloth -> Bolt of Silk Cloth) and right-click item conversions (Greater <-> Lesser essences). Blizzard's game data. | daily | Newest build on `/api/builds`; the six CSVs are only downloaded for a new build. |
| [Everloot](https://everloot.app/docs/api) `/api/rollups/drops` | Drop rates observed on WoW Forever by players, with loot-window and player counts. CC BY-SA 4.0: keep the credit line wherever the data is shown. | every 30 min (the snapshot is rebuilt about every 10 min) | `dataAsOf`. Changed rates are upserted and every change is kept in `everloot_history`. |

| [QuestieDB](https://github.com/Questie/QuestieDB) Forever build, read from the installed addon in `$WOW_ADDONS/QuestieDB` (read-only) | Forever-only NPCs, objects, items and quests, corrected quest givers/enders, curated spawn points. GPL-3.0. | with the daily check | `X-BUILD-COMMIT` plus the TOC's size and time. Skipped when QuestieDB isn't installed. |

For WorldGazetteer the CMaNGOS import also keeps quests (text, objectives, rewards), quest givers/enders, vendors, trainers
(teaching spells resolved to the spell learned), spawn coordinates, kill reputation and disenchanting; the game files
add items, spells, zones/maps, factions and races (`world.py`).

Wowhead is not used: it blocks scripted access and its robots.txt disallows crawlers.

The CMaNGOS full dump was last regenerated in January 2024. Later fixes live in `Updates/*.sql` as MySQL scripts, which this tool doesn't apply.

## Usage

```powershell
python tools\dropdata\dropdata.py update     # pull what changed; rebuild the Lua file only if something did
python tools\dropdata\dropdata.py watch      # repeat on a schedule until Ctrl+C
python tools\dropdata\dropdata.py watch --deploy   # ...and deploy each addon whose data changed (also works with update/build)
python tools\dropdata\dropdata.py status     # counts, data dates, last runs
python tools\dropdata\dropdata.py build --scope all   # export every item, not just reagents
python tools\dropdata\dropdata.py build --target worldgazetteer   # only WorldGazetteer's files
python tools\dropdata\dropdata.py verify    # decode WorldGazetteer records back and check them
python tools\dropdata\dropdata.py missing   # quests no source gives a starter, for triage
```

`verify` also reports how QuestCartography can place every quest objective: at a camp, inside an instance, at a
vendor, through the quest that rewards the item, or only as a fallback (the quest's dungeon run, a "location
unknown" step at the quest giver, or a note). The fallback lines are the data gaps worth closing.

### Overrides (rare)

`overrides.py` holds hand-made fixes for quests no source covers, such as Ever After, whose quest giver stands
on a hidden ledge inside Blackrock Depths and is in no database. Each entry says where its facts come from.
A starter or ender from it is used only while every source lacks one. When QuestieDB or CMaNGOS gains the
data, the build prints that the entry is no longer needed, and the source's data wins. `inside` marks a
quest set inside an instance, so QuestCartography routes its pickup and turn-in as part of that dungeon's run.
Find candidates with `missing`. Keep the file short: a fix that keeps coming back belongs in the pipeline.

WorldGazetteer's TOC is rebuilt only when CMaNGOS, the game files or QuestieDB changed (or with `--force`); an
Everloot-only change rewrites just `Rates.lua`. Output is deterministic, so an unchanged rebuild leaves git clean.
The format (base64 + zlib + CBOR records in TOC metadata) is documented at the top of `worldgazetteer.py` and `metastore.py`.

Options: `--force` (skip change detection), `--min-chance 0.2` (percent), `--max-sources 100`,
`--interval 1800` / `--classic-interval 86400` (watch), `--db`, `--cache`, `--out`.

Set `EVERLOOT_API_KEY` (free key from everloot.app) for 5,000 rows per page and 2,000 requests per hour.
Without it the API allows 500 rows per page and 30 requests per hour, which is still enough for an hourly pull today.
Never commit the key.

After a rebuild, deploy the addon and `/reload` in game, or pass `--deploy` to have the tool run
`scripts\Deploy-Addon.ps1` for each addon whose data file actually changed (ResourceSurvey, WorldGazetteer, WorldGazetteer_Data,
GiltEdge). A failed deploy is printed and `watch` keeps running. A new `WorldGazetteer_Data.toc` needs a client restart, not just `/reload`.

## Automatic daily refresh (GitHub Actions)

`.github/workflows/data-refresh.yml` runs `update` every day at 05:17 UTC (and on demand: Actions > Data refresh > Run workflow).
It restores `drops.sqlite` and the download cache from the Actions cache, downloads QuestieDB's Forever build from its GitHub release
(`QUESTIEDB_DIR` points `questie.py` at it instead of `$WOW_ADDONS`), runs the update, and opens a pull request with any changed data file and rebase-merges it (main's ruleset only takes pull requests; the repo setting "Allow GitHub Actions to create and approve pull requests" must be on).
Then `scripts/data_release.py` takes each changed addon's next patch version, writes its release notes and changelog line, and the
workflow tags it and calls `curseforge.yml` to upload it (a tag pushed by the workflow's own token starts no workflow, so it is called
directly). No change, no commit and no upload. By hand, "release" off commits only, and "force" rebuilds everything.
Optional secret `EVERLOOT_API_KEY` lifts Everloot's request limit.

## Files

- `dropdata.py`: command line
- `classic.py`: CMaNGOS dump parser and loot resolver
- `everloot.py`: Everloot puller and name linking
- `gamefiles.py`: recipes and item conversions from Forever's game tables
- `export.py`: ResourceSurvey's Lua writer (the packed format is documented at the top)
- `worldgazetteer.py`: WorldGazetteer exporter (record and index formats documented at the top)
- `mapnpcs.py`: GiltEdge's world map NPC icons (town NPCs with a service and their map points)
- `librarybooks.py`: GiltEdge's library books (each book's object position, its quest and the librarians it goes to)
- `travel.py`: QuestCartography's dungeon entrances (QuestieDB's dungeon table) and transports (the client's TaxiPathNode: boats and zeppelins that stop at two or more docks)
- `metastore.py`, `cbor.py`: TOC metadata store writer/reader, CBOR codec
- `world.py`: Forever game tables for WorldGazetteer (items, spells, zones, factions)
- `questie.py`: QuestieDB Forever decoder
- `overrides.py`: hand-made fixes for quests no source covers
- `db.py`: schema and run log
- `net.py`: HTTP with retries, Retry-After and 304 handling
