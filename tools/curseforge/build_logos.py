"""Builds the CurseForge project logos: curseforge/<Name>/logo.svg and logo.png (400x400).

Every logo shares one frame (dark leather, gold border); each addon adds its own emblem.
The PNG is rendered with headless Edge (or Chrome) at 2x and downscaled with Pillow.

Usage: python tools/curseforge/build_logos.py [Name ...]   (no names = every logo)
"""
import math
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "curseforge"
SIZE = 400
C = SIZE / 2

BROWSERS = [
	r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
	r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
	r"C:\Program Files\Google\Chrome\Application\chrome.exe",
]

INK = "#2a180c"
INK_SOFT = "#5a3a1e"


# ---------------------------------------------------------------------------
# Geometry helpers
# ---------------------------------------------------------------------------

def polar(r, deg, cx=C, cy=C):
	"""Point at radius r, angle deg (0 = up, clockwise)."""
	rad = math.radians(deg - 90)
	return cx + r * math.cos(rad), cy + r * math.sin(rad)


def pts(points):
	return " ".join(f"{x:.1f},{y:.1f}" for x, y in points)


def star(cx, cy, r_out, r_in, n=5, rot=0):
	return [polar(r_out if i % 2 == 0 else r_in, rot + i * 180 / n, cx, cy) for i in range(2 * n)]


# ---------------------------------------------------------------------------
# Shared frame
# ---------------------------------------------------------------------------

DEFS = f"""
	<radialGradient id="leather" cx="50%" cy="42%" r="72%">
		<stop offset="0" stop-color="#4b2d1b"/>
		<stop offset="0.6" stop-color="#2c1a10"/>
		<stop offset="1" stop-color="#140b06"/>
	</radialGradient>
	<radialGradient id="vignette" cx="50%" cy="50%" r="70%">
		<stop offset="0.6" stop-color="#000" stop-opacity="0"/>
		<stop offset="1" stop-color="#000" stop-opacity="0.55"/>
	</radialGradient>
	<filter id="grain" x="0" y="0" width="{SIZE}" height="{SIZE}" filterUnits="userSpaceOnUse">
		<feTurbulence type="fractalNoise" baseFrequency="0.7" numOctaves="3" seed="7"/>
		<feColorMatrix values="0 0 0 0 0.08  0 0 0 0 0.04  0 0 0 0 0.02  0.9 0 0 0 -0.32"/>
	</filter>
	<filter id="shadow" x="-30%" y="-30%" width="160%" height="160%">
		<feGaussianBlur stdDeviation="7"/>
	</filter>
	<linearGradient id="gold" x1="0" y1="0" x2="0" y2="1">
		<stop offset="0" stop-color="#fbe7a6"/>
		<stop offset="0.45" stop-color="#d9a945"/>
		<stop offset="1" stop-color="#8a5a1c"/>
	</linearGradient>
	<linearGradient id="goldSide" x1="0" y1="0" x2="1" y2="0">
		<stop offset="0" stop-color="#8a5a1c"/>
		<stop offset="0.5" stop-color="#f4d888"/>
		<stop offset="1" stop-color="#8a5a1c"/>
	</linearGradient>
	<radialGradient id="parchment" cx="45%" cy="40%" r="65%">
		<stop offset="0" stop-color="#f6e9c6"/>
		<stop offset="0.65" stop-color="#dcc28c"/>
		<stop offset="1" stop-color="#b8955a"/>
	</radialGradient>
"""


def frame():
	corners = []
	for x, y in ((44, 44), (SIZE - 44, 44), (44, SIZE - 44), (SIZE - 44, SIZE - 44)):
		corners.append(f'<polygon points="{pts([(x, y - 7), (x + 7, y), (x, y + 7), (x - 7, y)])}" fill="url(#gold)"/>')
	return f"""
	<rect width="{SIZE}" height="{SIZE}" fill="url(#leather)"/>
	<rect width="{SIZE}" height="{SIZE}" fill="#000" filter="url(#grain)"/>
	<rect width="{SIZE}" height="{SIZE}" fill="url(#vignette)"/>
	<rect x="12" y="12" width="{SIZE - 24}" height="{SIZE - 24}" rx="30" fill="none" stroke="url(#gold)" stroke-width="7"/>
	<rect x="27" y="27" width="{SIZE - 54}" height="{SIZE - 54}" rx="20" fill="none" stroke="#d9a945" stroke-opacity="0.5" stroke-width="1.5"/>
	{''.join(corners)}
"""


def shadow_circle(r, dy=7, cx=C, cy=C):
	return f'<circle cx="{cx}" cy="{cy + dy}" r="{r}" fill="#000" opacity="0.55" filter="url(#shadow)"/>'


def shadow_rect(x, y, w, h, rx=6, dy=8, transform=""):
	t = f' transform="{transform}"' if transform else ""
	return f'<rect x="{x}" y="{y + dy}" width="{w}" height="{h}" rx="{rx}" fill="#000" opacity="0.55" filter="url(#shadow)"{t}/>'


def compass(cx=C, cy=C, s=1.0):
	"""The World Gazetteer compass rose on a parchment disk, scaled by s."""
	ticks = []
	for i in range(72):
		deg = i * 5
		inner = 84 if i % 9 == 0 else (90 if i % 2 == 0 else 94)
		(x1, y1), (x2, y2) = polar(100 * s, deg, cx, cy), polar(inner * s, deg, cx, cy)
		ticks.append(f'<line x1="{x1:.1f}" y1="{y1:.1f}" x2="{x2:.1f}" y2="{y2:.1f}"/>')

	def point(length, half, deg, light, dark):
		tip = polar(length * s, deg, cx, cy)
		left, right = polar(half * s, deg - 45, cx, cy), polar(half * s, deg + 45, cx, cy)
		return (f'<polygon points="{pts([tip, left, (cx, cy)])}" fill="{light}"/>'
			f'<polygon points="{pts([tip, right, (cx, cy)])}" fill="{dark}"/>')

	rose = []
	for deg in (45, 135, 225, 315):
		rose.append(point(60, 11, deg, "#b08544", INK_SOFT))
	for deg in (90, 180, 270):
		rose.append(point(96, 19, deg, "#d4a24a", INK))
	rose.append(point(96, 19, 0, "#d9503a", "#8e2216"))

	return f"""
	{shadow_circle(116 * s, 7 * s, cx, cy)}
	<circle cx="{cx}" cy="{cy}" r="{113 * s:.1f}" fill="url(#parchment)" stroke="url(#gold)" stroke-width="{max(6 * s, 3.5):.1f}"/>
	<circle cx="{cx}" cy="{cy}" r="{100 * s:.1f}" fill="none" stroke="{INK_SOFT}" stroke-width="{1.5 * s:.2f}"/>
	<g stroke="{INK_SOFT}" stroke-width="{1.3 * s:.2f}">{''.join(ticks)}</g>
	<g stroke="{INK}" stroke-width="{s:.2f}" stroke-linejoin="round">{''.join(rose)}</g>
	<circle cx="{cx}" cy="{cy}" r="{9 * s:.1f}" fill="url(#gold)" stroke="{INK}" stroke-width="{1.5 * s:.2f}"/>
"""


def ragged_rect(x, y, w, h, seed=0.0, amp=2.5):
	"""A rectangle with slightly uneven (torn paper) edges."""
	out = []
	steps = 14
	for i in range(steps):
		t = i / steps
		out.append((x + w * t, y + amp * math.sin(9 * t + seed)))
	for i in range(steps):
		t = i / steps
		out.append((x + w + amp * math.sin(7 * t + seed + 1), y + h * t))
	for i in range(steps):
		t = i / steps
		out.append((x + w - w * t, y + h + amp * math.sin(8 * t + seed + 2)))
	for i in range(steps):
		t = i / steps
		out.append((x + amp * math.sin(10 * t + seed + 3), y + h - h * t))
	return out


def text(x, y, s, size=17, fill=INK):
	"""Text centred on (x, y). Times New Roman has lining numerals (Georgia's old-style figures sit
	off-centre), and the baseline is placed by hand: dominant-baseline isn't reliable for this."""
	baseline = y + size * 0.33   # about half the cap height below the centre
	return (f'<text x="{x}" y="{baseline:.1f}" font-family="\'Times New Roman\', serif" font-weight="bold" '
		f'font-size="{size}" fill="{fill}" text-anchor="middle">{s}</text>')


# ---------------------------------------------------------------------------
# Emblems (one per addon folder name)
# ---------------------------------------------------------------------------

def emblem_gazetteer():
	"""World Gazetteer (WorldGazetteer): a compass rose on a parchment disk."""
	return "", compass()


def emblem_gazetteer_data():
	"""World Gazetteer Data (WorldGazetteer_Data): the compass resting on a stack of bound volumes."""
	defs = """
	<linearGradient id="spineBrown" x1="0" y1="0" x2="0" y2="1">
		<stop offset="0" stop-color="#7a4a24"/><stop offset="1" stop-color="#3f2410"/>
	</linearGradient>
	<linearGradient id="spineRed" x1="0" y1="0" x2="0" y2="1">
		<stop offset="0" stop-color="#8e2a1c"/><stop offset="1" stop-color="#4f0f09"/>
	</linearGradient>
	<linearGradient id="spineBlue" x1="0" y1="0" x2="0" y2="1">
		<stop offset="0" stop-color="#2f5279"/><stop offset="1" stop-color="#14243a"/>
	</linearGradient>
"""

	def volume(x, y, w, h, fill):
		bands = "".join(
			f'<rect x="{bx}" y="{y + 3}" width="4" height="{h - 6}" fill="url(#gold)"/>'
			for bx in (x + 14, x + 22, x + w - 26, x + w - 18))
		label = f'<rect x="{x + w / 2 - 22}" y="{y + h / 2 - 6}" width="44" height="12" rx="2" fill="url(#parchment)" stroke="{INK_SOFT}" stroke-width="1"/>'
		return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="5" fill="{fill}" stroke="{INK}" stroke-width="1.5"/>'
			f"{bands}{label}")

	return defs, f"""
	{shadow_rect(100, 206, 200, 100, 8)}
	{volume(106, 270, 188, 36, "url(#spineBrown)")}
	{volume(120, 236, 166, 34, "url(#spineRed)")}
	{volume(100, 204, 182, 32, "url(#spineBlue)")}
	{compass(C, 138, 0.6)}
"""


def emblem_seal():
	"""Inventory Seal (InventorySeal): a red wax seal stamped with a gold ring and diamond, on ribbon tails."""
	defs = """
	<radialGradient id="wax" cx="38%" cy="32%" r="75%">
		<stop offset="0" stop-color="#dc5544"/>
		<stop offset="0.55" stop-color="#9b1d14"/>
		<stop offset="1" stop-color="#560c07"/>
	</radialGradient>
	<radialGradient id="waxInner" cx="40%" cy="35%" r="70%">
		<stop offset="0" stop-color="#bf3324"/>
		<stop offset="1" stop-color="#6e120c"/>
	</radialGradient>
	<linearGradient id="ribbon" x1="0" y1="0" x2="1" y2="0">
		<stop offset="0" stop-color="#7a5518"/>
		<stop offset="0.5" stop-color="#d9a945"/>
		<stop offset="1" stop-color="#8a5a1c"/>
	</linearGradient>
"""
	blob = []
	for i in range(144):
		t = i * 2.5
		th = math.radians(t)
		r = 104 + 5 * math.sin(6 * th + 0.3) + 3.5 * math.sin(11 * th + 1.7) + 2 * math.sin(17 * th)
		blob.append(polar(r, t))

	left_tail = [(176, 236), (210, 248), (176, 352), (160, 334), (140, 346)]
	right_tail = [(SIZE - x, y) for x, y in left_tail]
	# The stamp: a gold ring around a gold diamond (the frame's corner ornament), the same mark the
	# addon puts on favorite items (seal_marker).
	diamond = [(C, C - 34), (C + 24, C), (C, C + 34), (C - 24, C)]

	return defs, f"""
	<g stroke="#4a300d" stroke-width="1.5" stroke-linejoin="round">
		<polygon points="{pts(left_tail)}" fill="url(#ribbon)"/>
		<polygon points="{pts(right_tail)}" fill="url(#ribbon)"/>
	</g>
	{shadow_circle(108)}
	<polygon points="{pts(blob)}" fill="url(#wax)" stroke="#4a0a06" stroke-width="1.5"/>
	<circle cx="{C}" cy="{C + 2}" r="77" fill="none" stroke="#e0705f" stroke-opacity="0.35" stroke-width="3"/>
	<circle cx="{C}" cy="{C}" r="75" fill="url(#waxInner)" stroke="#4f0a06" stroke-width="4"/>
	<circle cx="{C}" cy="{C}" r="60" fill="none" stroke="#3a0a06" stroke-width="14"/>
	<circle cx="{C}" cy="{C}" r="60" fill="none" stroke="url(#gold)" stroke-width="8"/>
	<polygon points="{pts(diamond)}" fill="url(#gold)" stroke="#3a0a06" stroke-width="3" stroke-linejoin="round"/>
	<ellipse cx="160" cy="146" rx="34" ry="13" transform="rotate(-35 160 146)" fill="#fff" opacity="0.13"/>
"""


def emblem_vigil():
	"""Spell Vigil (SpellVigil): a lit candle inside a ring of autocast-style sparks."""
	defs = """
	<radialGradient id="glow" cx="50%" cy="50%" r="50%">
		<stop offset="0" stop-color="#ffe08a" stop-opacity="0.6"/>
		<stop offset="1" stop-color="#ffb347" stop-opacity="0"/>
	</radialGradient>
	<radialGradient id="flame" cx="50%" cy="72%" r="65%">
		<stop offset="0" stop-color="#fffbe6"/>
		<stop offset="0.4" stop-color="#ffd25a"/>
		<stop offset="0.8" stop-color="#f08a24"/>
		<stop offset="1" stop-color="#c4501a"/>
	</radialGradient>
	<linearGradient id="wax" x1="0" y1="0" x2="1" y2="0">
		<stop offset="0" stop-color="#bfa878"/>
		<stop offset="0.4" stop-color="#f6ead0"/>
		<stop offset="1" stop-color="#cdb58a"/>
	</linearGradient>
"""
	fx, fy = C, 148
	return defs, f"""
	<circle cx="{fx}" cy="{fy}" r="112" fill="url(#glow)"/>
	<circle cx="{fx}" cy="{fy}" r="74" fill="none" stroke="#ffe9a8" stroke-width="5" stroke-linecap="round" stroke-dasharray="0.1 19.27"/>
	<circle cx="{fx}" cy="{fy}" r="74" fill="none" stroke="#ffe9a8" stroke-opacity="0.25" stroke-width="1.5"/>
	<ellipse cx="{C}" cy="312" rx="70" ry="14" fill="#000" opacity="0.5" filter="url(#shadow)"/>
	<circle cx="268" cy="296" r="13" fill="none" stroke="url(#gold)" stroke-width="5"/>
	<ellipse cx="{C}" cy="300" rx="64" ry="15" fill="url(#gold)" stroke="{INK_SOFT}" stroke-width="1.5"/>
	<ellipse cx="{C}" cy="296" rx="48" ry="9" fill="#8a5a1c"/>
	<rect x="178" y="186" width="44" height="110" fill="url(#wax)"/>
	<ellipse cx="{C}" cy="296" rx="22" ry="5" fill="#bfa878"/>
	<ellipse cx="{C}" cy="186" rx="22" ry="6" fill="#fff4d8"/>
	<path d="M180,188 C180,205 186,210 186,222 C186,230 178,230 178,222 Z" fill="#f6ead0"/>
	<line x1="{C}" y1="186" x2="{C}" y2="170" stroke="{INK}" stroke-width="3" stroke-linecap="round"/>
	<path d="M200,96 C214,122 224,142 214,162 C208,174 192,174 186,162 C176,142 188,122 200,96 Z" fill="url(#flame)"/>
	<ellipse cx="{C}" cy="160" rx="5" ry="9" fill="#fffef5"/>
"""


def emblem_cartography():
	"""Quest Cartography (QuestCartography): a numbered, dotted route across a map scrap, ending at a pin."""
	scrap = ragged_rect(80, 92, 240, 216, seed=0.7)
	contours = "".join(
		f'<ellipse cx="{cx}" cy="{cy}" rx="{rx}" ry="{ry}" transform="rotate({rot} {cx} {cy})"/>'
		for cx, cy, rx, ry, rot in (
			(150, 160, 46, 26, -20), (150, 160, 30, 15, -20),
			(262, 250, 40, 22, 15), (262, 250, 22, 11, 15)))
	route = "M112,282 C140,246 132,214 170,202 S238,196 244,162 S272,132 290,124"
	stops = "".join(
		f'<circle cx="{x}" cy="{y}" r="15" fill="url(#gold)" stroke="{INK}" stroke-width="1.5"/>{text(x, y, n)}'
		for x, y, n in ((112, 282, 1), (170, 202, 2), (244, 162, 3)))
	px, py = 290, 124
	pin = (f'<path d="M{px},{py} C{px - 8},{py - 14} {px - 15},{py - 22} {px - 15},{py - 30} '
		f'A15,15 0 1 1 {px + 15},{py - 30} C{px + 15},{py - 22} {px + 8},{py - 14} {px},{py} Z" '
		f'fill="#c0392b" stroke="#4a0a06" stroke-width="1.5"/>'
		f'<circle cx="{px}" cy="{py - 30}" r="5.5" fill="#fbe7a6"/>')
	return "", f"""
	<g transform="rotate(-5 {C} {C})">
		{shadow_rect(80, 92, 240, 216, 4)}
		<polygon points="{pts(scrap)}" fill="url(#parchment)" stroke="#8a6a3a" stroke-width="1.5"/>
		<g fill="none" stroke="{INK_SOFT}" stroke-opacity="0.3" stroke-width="1.5">{contours}</g>
	</g>
	<path d="{route}" fill="none" stroke="#9b1d14" stroke-width="4.5" stroke-linecap="round" stroke-dasharray="9 8"/>
	{stops}
	{pin}
"""


def emblem_survey():
	"""Resource Survey (ResourceSurvey): a magnifying glass over an herb and a vein of ore."""
	defs = """
	<radialGradient id="lens" cx="40%" cy="35%" r="70%">
		<stop offset="0" stop-color="#f3e7c4"/>
		<stop offset="1" stop-color="#c4a56a"/>
	</radialGradient>
	<linearGradient id="leaf" x1="0" y1="0" x2="1" y2="1">
		<stop offset="0" stop-color="#7cb552"/><stop offset="1" stop-color="#355e22"/>
	</linearGradient>
	<linearGradient id="handleWood" x1="0" y1="0" x2="1" y2="0">
		<stop offset="0" stop-color="#2a180c"/><stop offset="0.45" stop-color="#7a5232"/><stop offset="1" stop-color="#2a180c"/>
	</linearGradient>
	<clipPath id="lensClip"><circle cx="178" cy="176" r="78"/></clipPath>
"""
	lx, ly = 178, 176

	def leaf(x, y, rot, rx=17, ry=7):
		return f'<ellipse cx="{x}" cy="{y}" rx="{rx}" ry="{ry}" transform="rotate({rot} {x} {y})" fill="url(#leaf)" stroke="#24401a" stroke-width="1"/>'

	petals = "".join(
		f'<circle cx="{x:.1f}" cy="{y:.1f}" r="7" fill="#f6efe2" stroke="#b9a58a" stroke-width="0.8"/>'
		for x, y in (polar(8, a, 160, 128) for a in range(0, 360, 72)))
	ore = (f'<polygon points="206,214 232,206 246,226 236,246 210,244 200,230" fill="#5d6a75" stroke="#2c343b" stroke-width="1.2"/>'
		f'<polygon points="206,214 232,206 224,226 200,230" fill="#9aa8b3"/>'
		f'<polygon points="224,226 246,226 236,246" fill="#46515b"/>'
		f'<circle cx="214" cy="232" r="3" fill="#f4d888"/><circle cx="228" cy="218" r="2.2" fill="#f4d888"/>'
		f'<circle cx="234" cy="236" r="2" fill="#f4d888"/>')
	return defs, f"""
	<g transform="translate({C} {C}) scale(1.12) translate(-207 -209)">
	<g transform="translate(236 234) rotate(-45)">
		<rect x="-12" y="4" width="24" height="98" rx="10" fill="#000" opacity="0.5" filter="url(#shadow)"/>
		<rect x="-12" y="0" width="24" height="100" rx="10" fill="url(#handleWood)" stroke="{INK}" stroke-width="1.5"/>
		<rect x="-14" y="0" width="28" height="18" rx="3" fill="url(#goldSide)" stroke="{INK_SOFT}" stroke-width="1"/>
		<rect x="-13" y="88" width="26" height="12" rx="5" fill="url(#goldSide)" stroke="{INK_SOFT}" stroke-width="1"/>
	</g>
	{shadow_circle(86, 7, lx, ly)}
	<g clip-path="url(#lensClip)">
		<circle cx="{lx}" cy="{ly}" r="78" fill="url(#lens)"/>
		<path d="M160,250 C158,210 166,180 160,136" fill="none" stroke="#355e22" stroke-width="4" stroke-linecap="round"/>
		{leaf(144, 214, -30)}{leaf(176, 196, 30)}{leaf(146, 176, -35, 15, 6)}{leaf(174, 160, 35, 13, 5.5)}
		{petals}
		<circle cx="160" cy="128" r="5" fill="#f2c94c"/>
		{ore}
		<path d="M122,150 A62,62 0 0 1 166,112" fill="none" stroke="#fff" stroke-opacity="0.45" stroke-width="6" stroke-linecap="round"/>
	</g>
	<circle cx="{lx}" cy="{ly}" r="78" fill="none" stroke="url(#gold)" stroke-width="14"/>
	<circle cx="{lx}" cy="{ly}" r="71" fill="none" stroke="{INK}" stroke-opacity="0.6" stroke-width="2"/>
	</g>
"""


def emblem_fading_ink():
	"""Fading Ink (FadingInk): lines of writing that fade away toward the top of the page."""
	lines = []
	widths = (120, 104, 132, 92, 128, 112, 84)
	opacity = (0.1, 0.18, 0.3, 0.45, 0.65, 0.85, 1.0)
	dashes = ("4 12", "9 10", "16 8", None, None, None, None)
	for i, (w, o, d) in enumerate(zip(widths, opacity, dashes)):
		y = 124 + i * 26
		dash = f' stroke-dasharray="{d}"' if d else ""
		lines.append(f'<line x1="138" y1="{y}" x2="{138 + w}" y2="{y}" stroke-opacity="{o}"{dash}/>')
	specks = "".join(
		f'<circle cx="{x}" cy="{y}" r="{r}" fill="{INK}" opacity="{o}"/>'
		for x, y, r, o in ((170, 104, 2.2, 0.12), (214, 98, 1.6, 0.1), (240, 108, 2, 0.08), (192, 110, 1.4, 0.14)))
	return "", f"""
	<g transform="rotate(-4 {C} {C})">
		{shadow_rect(112, 86, 176, 228, 6)}
		<rect x="112" y="86" width="176" height="228" rx="6" fill="url(#parchment)" stroke="#8a6a3a" stroke-width="1.5"/>
		<rect x="122" y="96" width="156" height="208" rx="3" fill="none" stroke="#8a6a3a" stroke-opacity="0.4" stroke-width="1"/>
		<g stroke="{INK}" stroke-width="8" stroke-linecap="round">{''.join(lines)}</g>
		{specks}
	</g>
"""


def emblem_gilt_edge():
	"""Gilt Edge (GiltEdge): a fine bound book whose gilded page edges catch the light."""
	defs = """
	<linearGradient id="cover" x1="0" y1="0" x2="1" y2="1">
		<stop offset="0" stop-color="#2f5279"/><stop offset="1" stop-color="#132238"/>
	</linearGradient>
	<linearGradient id="pagesRight" x1="0" y1="0" x2="1" y2="0">
		<stop offset="0" stop-color="#8a5a1c"/><stop offset="0.5" stop-color="#fbe7a6"/><stop offset="1" stop-color="#b8862b"/>
	</linearGradient>
	<linearGradient id="pagesBottom" x1="0" y1="0" x2="0" y2="1">
		<stop offset="0" stop-color="#b8862b"/><stop offset="0.5" stop-color="#f4d888"/><stop offset="1" stop-color="#8a5a1c"/>
	</linearGradient>
"""
	x, y, w, h = 116, 100, 146, 190
	page_lines = "".join(
		f'<line x1="{x + w + 3 + i * 3.4:.1f}" y1="{y + 10 + i * 2.4:.1f}" x2="{x + w + 3 + i * 3.4:.1f}" y2="{y + h + 2 + i * 2.4:.1f}"/>'
		for i in range(1, 6))
	corners = "".join(
		f'<polygon points="{pts(p)}" fill="url(#gold)" stroke="{INK_SOFT}" stroke-width="0.8"/>'
		for p in (
			[(x, y), (x + 26, y), (x, y + 26)],
			[(x + w, y), (x + w - 26, y), (x + w, y + 26)],
			[(x, y + h), (x + 26, y + h), (x, y + h - 26)],
			[(x + w, y + h), (x + w - 26, y + h), (x + w, y + h - 26)]))
	cx, cy = x + w / 2, y + h / 2
	ornament = (f'<polygon points="{pts([(cx, cy - 34), (cx + 22, cy), (cx, cy + 34), (cx - 22, cy)])}" fill="none" stroke="url(#gold)" stroke-width="3"/>'
		f'<polygon points="{pts([(cx, cy - 18), (cx + 11, cy), (cx, cy + 18), (cx - 11, cy)])}" fill="url(#gold)"/>')
	glints = "".join(
		f'<polygon points="{pts(star(gx, gy, r, r * 0.22, 4))}" fill="#fffbe6"/>'
		for gx, gy, r in ((285, 150, 14), (214, 309, 10), (288, 262, 8)))
	return defs, f"""
	{shadow_rect(x + 8, y + 8, w + 22, h + 16, 6)}
	<rect x="{x + 24}" y="{y + 18}" width="{w}" height="{h}" rx="6" fill="#0f1b2c" stroke="{INK}" stroke-width="1.5"/>
	<polygon points="{pts([(x + w, y + 6), (x + w + 20, y + 20), (x + w + 20, y + h + 12), (x + w, y + h)])}" fill="url(#pagesRight)"/>
	<polygon points="{pts([(x + 6, y + h), (x + w, y + h), (x + w + 20, y + h + 12), (x + 24, y + h + 12)])}" fill="url(#pagesBottom)"/>
	<g stroke="#8a5a1c" stroke-opacity="0.55" stroke-width="1">{page_lines}</g>
	<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="6" fill="url(#cover)" stroke="{INK}" stroke-width="1.5"/>
	<rect x="{x + 12}" y="{y + 12}" width="{w - 24}" height="{h - 24}" rx="3" fill="none" stroke="url(#gold)" stroke-width="2.5"/>
	{corners}
	{ornament}
	{glints}
"""


def emblem_register():
	"""Fellowship Register (FellowshipRegister): an open register of names, one flagged, with a quill."""
	defs = """
	<linearGradient id="gutterL" x1="98" y1="0" x2="200" y2="0" gradientUnits="userSpaceOnUse">
		<stop offset="0.6" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity="0.28"/>
	</linearGradient>
	<linearGradient id="gutterR" x1="302" y1="0" x2="200" y2="0" gradientUnits="userSpaceOnUse">
		<stop offset="0.6" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity="0.28"/>
	</linearGradient>
	<linearGradient id="feather" x1="0" y1="0" x2="1" y2="0">
		<stop offset="0" stop-color="#d9cfb8"/><stop offset="0.5" stop-color="#fbf6ea"/><stop offset="1" stop-color="#cfc2a4"/>
	</linearGradient>
"""
	cover = ("M200,156 C165,138 120,134 86,142 L86,300 C120,294 165,298 200,314 "
		"C235,298 280,294 314,300 L314,142 C280,134 235,138 200,156 Z")
	left = "M200,148 C168,130 128,126 98,134 L98,290 C128,284 168,288 200,304 Z"
	right = "M200,148 C232,130 272,126 302,134 L302,290 C272,284 232,288 200,304 Z"
	rows = []
	for i, w in enumerate((64, 52, 70, 46, 60, 56)):
		yl = 166 + i * 21
		rows.append(f'<line x1="114" y1="{yl}" x2="{114 + w}" y2="{yl}"/>')
	for i, w in enumerate((58, 66, 44, 62, 50)):
		yr = 166 + i * 21
		rows.append(f'<line x1="214" y1="{yr}" x2="{214 + w}" y2="{yr}"/>')
	# The flagged name, written in red ink.
	flag = '<line x1="214" y1="208" x2="258" y2="208" stroke="#9b1d14" stroke-width="3.5" stroke-linecap="round"/>'
	quill = ('<path d="M246,246 C266,196 300,140 338,96 C330,142 300,196 254,250 Z" fill="url(#feather)" stroke="#8a7a5a" stroke-width="1.2"/>'
		'<path d="M250,248 C272,200 304,146 336,100" fill="none" stroke="#a8977a" stroke-width="1.2"/>'
		'<path d="M246,246 L240,262 L254,250 Z" fill="#2a180c"/>')
	return defs, f"""
	<path d="{cover}" fill="#000" opacity="0.5" filter="url(#shadow)" transform="translate(0 8)"/>
	<path d="{cover}" fill="#6e1a12" stroke="{INK}" stroke-width="1.5"/>
	<path d="{left}" fill="url(#parchment)" stroke="#8a6a3a" stroke-width="1.2"/>
	<path d="{right}" fill="url(#parchment)" stroke="#8a6a3a" stroke-width="1.2"/>
	<path d="{left}" fill="url(#gutterL)"/>
	<path d="{right}" fill="url(#gutterR)"/>
	<g stroke="{INK}" stroke-opacity="0.75" stroke-width="3" stroke-linecap="round">{''.join(rows)}</g>
	{flag}
	{quill}
"""


EMBLEMS = {
	"WorldGazetteer": emblem_gazetteer,
	"WorldGazetteer_Data": emblem_gazetteer_data,
	"QuestCartography": emblem_cartography,
	"ResourceSurvey": emblem_survey,
	"SpellVigil": emblem_vigil,
	"InventorySeal": emblem_seal,
	"FadingInk": emblem_fading_ink,
	"GiltEdge": emblem_gilt_edge,
	"FellowshipRegister": emblem_register,
}


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

def seal_marker():
	"""Inventory Seal's favorite marker on item buttons: a small wax seal with a thick dark outline
	and a gold ring, drawn on a transparent background so it reads on top of any item icon."""
	defs = """
	<radialGradient id="markWax" cx="38%" cy="32%" r="75%">
		<stop offset="0" stop-color="#f0644e"/>
		<stop offset="0.55" stop-color="#b8231a"/>
		<stop offset="1" stop-color="#6e0f09"/>
	</radialGradient>
"""
	blob = []
	for i in range(144):
		t = i * 2.5
		th = math.radians(t)
		r = 148 + 9 * math.sin(6 * th + 0.3) + 5 * math.sin(11 * th + 1.7)
		blob.append(polar(r, t))
	diamond = [(C, C - 42), (C + 30, C), (C, C + 42), (C - 30, C)]
	return defs, f"""
	<polygon points="{pts(blob)}" fill="url(#markWax)" stroke="#140504" stroke-width="24" stroke-linejoin="round" paint-order="stroke"/>
	<circle cx="{C}" cy="{C}" r="98" fill="none" stroke="#3a0a06" stroke-width="30"/>
	<circle cx="{C}" cy="{C}" r="98" fill="none" stroke="url(#gold)" stroke-width="18"/>
	<polygon points="{pts(diamond)}" fill="url(#gold)" stroke="#3a0a06" stroke-width="8" stroke-linejoin="round"/>
	<ellipse cx="148" cy="128" rx="44" ry="18" transform="rotate(-35 148 128)" fill="#fff" opacity="0.22"/>
"""


# Extra textures an addon ships besides its icon: (file name, drawing, size in pixels).
EXTRAS = {
	"InventorySeal": [("Seal.tga", seal_marker, 64)],
}

ICON_SIZE = 128     # in-game icons: power of two
# How the emblem is sized in each in-game icon, from its measured outline (not guessed):
#   ("side", f):   the emblem's longest side is f of the icon. For square places (AddOns list, menus).
#   ("radius", f): the emblem's farthest visible pixel from its centre sits at f of the icon's
#                  radius. For places Blizzard masks round (portraits, minimap buttons). Blizzard's gold
#                  portrait ring covers the texture's outer edge, so f leaves room for it: at 0.90 the
#                  compass rim and the bottom of the book and candle were cut off in-game (Dec 2026).
#                  The round icon is centred on the emblem's visual weight, not its box (see emblem_shape).
ICON_FIT = {"Icon.tga": ("side", 0.84), "IconRound.tga": ("radius", 0.74)}
ALPHA_EDGE = 110    # alpha counted as part of the emblem when measuring (soft shadows/glows aren't)

LEATHER = f"""
	<rect width="{SIZE}" height="{SIZE}" fill="url(#leather)"/>
	<rect width="{SIZE}" height="{SIZE}" fill="#000" filter="url(#grain)"/>
	<rect width="{SIZE}" height="{SIZE}" fill="url(#vignette)"/>
"""


def svg_doc(defs, inner):
	return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{SIZE}" height="{SIZE}" viewBox="0 0 {SIZE} {SIZE}">\n'
		f"<defs>{DEFS}{defs}</defs>\n{inner}\n</svg>\n")


def build_svg(name):
	"""The CurseForge logo: the shared frame with the emblem as drawn."""
	defs, body = EMBLEMS[name]()
	return svg_doc(defs, frame() + body)


def build_icon_svg(name, fit, shape):
	"""An in-game icon: the emblem on leather, centred on its measured box and scaled by `fit`
	(see ICON_FIT). Blizzard draws its own border (and a round mask on portraits), so there's no frame."""
	defs, body = EMBLEMS[name]()
	(x0, y0, x1, y1), radius, centre = shape
	mode, f = fit
	if mode == "radius":
		k = f * (SIZE / 2) / radius
		cx, cy = centre
	else:
		k = f * SIZE / max(x1 - x0, y1 - y0)
		cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
	body = f'<g transform="translate({C} {C}) scale({k:.4f}) translate({-cx:.2f} {-cy:.2f})">{body}</g>'
	return svg_doc(defs, LEATHER + body)


def render(svg_path, png_path=None, size=SIZE, fmt="PNG", transparent=False):
	"""Renders an SVG at 2x and downsizes it. Returns the full-size image; saves it if png_path is set."""
	browser = next((b for b in BROWSERS if Path(b).exists()), None)
	if not browser:
		sys.exit("No Edge or Chrome found to render the PNG.")
	with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
		shot = Path(profile) / "shot.png"
		args = [browser, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=2",
			f"--user-data-dir={profile}", f"--screenshot={shot}", f"--window-size={SIZE},{SIZE}"]
		if transparent:
			args.append("--default-background-color=00000000")
		subprocess.run(args + [svg_path.as_uri()], check=True, capture_output=True, timeout=120)
		img = Image.open(shot).convert("RGBA" if transparent else "RGB")
		img.load()
	if img.size != (2 * SIZE, 2 * SIZE):
		print(f"  note: screenshot was {img.size[0]}x{img.size[1]}, cropping to {2 * SIZE}x{2 * SIZE}")
		img = img.crop((0, 0, 2 * SIZE, 2 * SIZE))
	if png_path:
		out = img.resize((size, size), Image.LANCZOS)
		if fmt == "TGA":
			out.save(png_path, format="TGA")
		else:
			out.save(png_path, optimize=True)
	return img


def emblem_shape(name, work):
	"""The emblem's visible extent from a transparent render, in SVG units: its box (x0, y0, x1, y1),
	a centre for round icons, and its radius (the farthest visible pixel from that centre).

	The round centre is halfway between the box's centre and the emblem's centroid (centre of its
	solid pixels). The box alone lets thin details (the candle's dotted glow, the quill tip) pull the
	solid part of the emblem off centre; the centroid alone over-corrects for lopsided shapes."""
	defs, body = EMBLEMS[name]()
	svg = work / f"{name}-measure.svg"
	svg.write_text(svg_doc(defs, body), encoding="utf-8")
	img = render(svg, transparent=True)
	solid = img.getchannel("A").point(lambda a: 255 if a >= ALPHA_EDGE else 0)
	box = solid.getbbox()
	if not box:
		sys.exit(f"{name}: the emblem rendered empty")
	scale = img.size[0] / SIZE
	box = tuple(v / scale for v in box)
	# Centroid and radius on a 200 px copy (fast enough in plain Python, plenty precise for 128 px).
	small = solid.resize((SIZE // 2, SIZE // 2), Image.BILINEAR)
	step = SIZE / small.size[0]
	px = small.load()
	sx = sy = n = 0
	for y in range(small.size[1]):
		for x in range(small.size[0]):
			if px[x, y] >= 128:
				sx, sy, n = sx + x + 0.5, sy + y + 0.5, n + 1
	cx = ((box[0] + box[2]) / 2 + sx / n * step) / 2
	cy = ((box[1] + box[3]) / 2 + sy / n * step) / 2
	radius = 0.0
	for y in range(small.size[1]):
		for x in range(small.size[0]):
			if px[x, y] >= 128:
				radius = max(radius, math.hypot((x + 0.5) * step - cx, (y + 0.5) * step - cy))
	return box, radius, (cx, cy)


def main(names):
	for name in names or EMBLEMS:
		if name not in EMBLEMS:
			sys.exit(f"No logo defined for {name}. Known: {', '.join(EMBLEMS)}")
		# CurseForge logo (framed, 400x400), kept in the repo only.
		folder = OUT / name
		folder.mkdir(parents=True, exist_ok=True)
		svg = folder / "logo.svg"
		svg.write_text(build_svg(name), encoding="utf-8")
		render(svg, folder / "logo.png")
		print(f"Built {folder / 'logo.png'}")

		# In-game icons (no frame), shipped with the addon in Media\.
		media = ROOT / "addons" / name / "Media"
		media.mkdir(parents=True, exist_ok=True)
		with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
			shape = emblem_shape(name, Path(tmp))
		for file, fit in ICON_FIT.items():
			icon_svg = folder / file.replace(".tga", ".svg").lower()
			icon_svg.write_text(build_icon_svg(name, fit, shape), encoding="utf-8")
			render(icon_svg, media / file, ICON_SIZE, "TGA")
			print(f"Built {media / file}")

		for file, draw, size in EXTRAS.get(name, []):
			defs, body = draw()
			extra_svg = folder / file.replace(".tga", ".svg").lower()
			extra_svg.write_text(svg_doc(defs, body), encoding="utf-8")
			render(extra_svg, media / file, size, "TGA", transparent=True)
			print(f"Built {media / file}")


if __name__ == "__main__":
	main(sys.argv[1:])
