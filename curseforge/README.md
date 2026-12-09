# CurseForge pages

One folder per published addon, named like the addon's folder:

- `logo.svg` / `logo.png`: the 400x400 project logo, drawn by `tools/curseforge/build_logos.py`. Don't edit by hand.
- `summary.txt`: the one-line summary shown under the project name in CurseForge's lists.
- `description.md`: the project page (CurseForge's Markdown description).
- `release-notes.md`: player-facing notes, newest version first, one `## <version>` section each. The upload
  workflow attaches the top section to the file it uploads. This is not the addon's CHANGELOG.md: write
  for players (what changed for them, how to use it), leave out internals.
- `relations.json` (optional): the dependencies sent with every upload, e.g.
  `[{ "slug": "world-gazetteer", "type": "requiredDependency" }]`. CurseForge keeps relations per file,
  so the project page shows those of the latest file; the author panel's "Default Relations" don't
  reliably reach API uploads. Types: requiredDependency, optionalDependency, embeddedLibrary, tool,
  incompatible. The slug is the name in the project's URL.

Tone and rules are in the `addon-branding` skill: what the addon does, how to turn it on, commands,
requirements. Never use the game name in a project title; the description may say it's made for
WoW Forever.
