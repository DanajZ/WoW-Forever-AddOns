"""Prepare automatic data releases (used by .github/workflows/data-refresh.yml).

  python scripts/data_release.py <date> <Name> [<Name> ...]

For each addon: take the next patch version after its newest "<Name>/v*" tag, put a data-refresh
entry at the top of curseforge/<Name>/release-notes.md and addons/<Name>/CHANGELOG.md (when it has
one), and print "<Name>/v<x.y.z>" on its own line. The workflow commits, tags and uploads those.
"""

import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

NOTES = {
	"ResourceSurvey": "Forever drop rates from Everloot refreshed, so farming routes and drop chances reflect the latest reports.",
	"WorldGazetteer": "Forever drop rates from Everloot refreshed. Install the latest World Gazetteer Data as well for quest, NPC and item data.",
	"WorldGazetteer_Data": "Quest, NPC and item data refreshed from the latest game files and databases.",
	"GiltEdge": "World map NPC icons and library books refreshed.",
	"QuestCartography": "Dungeon entrance and transport data refreshed.",
}


def NextVersion(name):
	tags = subprocess.run(["git", "tag", "--list", f"{name}/v*", "--sort=-v:refname"],
		cwd=ROOT, capture_output=True, text=True, check=True).stdout.split()
	for tag in tags:
		m = re.fullmatch(rf"{re.escape(name)}/v(\d+)\.(\d+)\.(\d+)", tag)
		if m:
			major, minor, patch = map(int, m.groups())
			return f"{major}.{minor}.{patch + 1}"
	return "1.0.0"


def Prepend(path, marker, text):
	"""Insert text before the first line that starts with marker."""
	with open(path, encoding="utf-8", newline="") as f:
		content = f.read()
	nl = "\r\n" if "\r\n" in content else "\n"
	text = text.replace("\n", nl)
	i = content.find(marker)
	if i < 0:
		raise SystemExit(f"{path}: no line starting with {marker!r}")
	with open(path, "w", encoding="utf-8", newline="") as f:
		f.write(content[:i] + text + content[i:])


def Main(argv):
	if len(argv) < 2:
		raise SystemExit(__doc__)
	date, names = argv[0], argv[1:]
	for name in names:
		if name not in NOTES:
			raise SystemExit(f"unknown addon {name}")
		version = NextVersion(name)
		Prepend(os.path.join(ROOT, "curseforge", name, "release-notes.md"), "## ",
			f"## {version}\n\n- **Data:** {NOTES[name]}\n\n")
		changelog = os.path.join(ROOT, "addons", name, "CHANGELOG.md")
		if os.path.exists(changelog):
			Prepend(changelog, "- ", f"- Data: {NOTES[name]} ({date})\n")
		print(f"{name}/v{version}")


if __name__ == "__main__":
	Main(sys.argv[1:])
