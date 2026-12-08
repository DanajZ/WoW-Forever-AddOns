# CurseForge pages

One folder per published addon, named like the addon's folder:

- `logo.svg` / `logo.png`: the 400x400 project logo, drawn by `tools/curseforge/build_logos.py`. Don't edit by hand.
- `summary.txt`: the one-line summary shown under the project name in CurseForge's lists.
- `description.md`: the project page (CurseForge's Markdown description).
- `release-notes.md`: player-facing notes, newest version first, one `## <version>` section each. The upload
  workflow attaches the top section to the file it uploads. This is not the addon's CHANGELOG.md: write
  for players (what changed for them, how to use it), leave out internals.

Tone and rules are in the `addon-branding` skill: what the addon does, how to turn it on, commands,
requirements. Never use the game name in a project title; the description may say it's made for
WoW Forever.
