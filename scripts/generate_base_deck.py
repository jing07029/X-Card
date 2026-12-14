"""Generate full-bleed celestial artwork. The renderer supplies rank and suit."""

from pathlib import Path
from xml.etree import ElementTree

OUT_DIR = Path(__file__).resolve().parents[1] / "static" / "assets" / "base_deck"
KINDS = ("A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K", "SJ", "BJ")
INK, SKY, CORAL, LILAC, GOLD = "#232c4b", "#4f6ef7", "#f04474", "#7b6cff", "#f0a830"
SILVER = "#edf5ff"
PALETTES = ((SKY, "#eef4ff"), (CORAL, "#fff1f6"), (LILAC, "#f3efff"))


def sparkle(x, y, size, color):
    return f'<path transform="translate({x} {y}) scale({size / 10:g})" fill="{color}" d="M0-10 Q1-1 8 0 Q1 1 0 10 Q-1 1-8 0 Q-1-1 0-10Z"/>'


def crystal(x, y, scale, color):
    """Four pointed pip with contrasting facets and a luminous core."""
    return f"""<g transform="translate({x} {y}) scale({scale})">
  <path fill="{color}" stroke="white" stroke-width="1.5" d="M0-24 6-6 20 0 6 6 0 24-6 6-20 0-6-6Z"/>
  <path fill="white" opacity=".52" d="M0-22V0L-6-6ZM18 0H0L6-6ZM0 22V0L6 6ZM-18 0H0L-6 6Z"/>
  <path fill="{INK}" opacity=".22" d="M0 22-6 6 0 0ZM18 0 6 6 0 0Z"/>
  <path fill="white" d="M0-8 3 0 0 8-3 0Z"/>
</g>"""


def orbits(color):
    return f"""<g fill="none" stroke="{color}">
  <circle r="85" opacity=".52"/>
  <circle r="91" opacity=".45" stroke-dasharray="1 7" stroke-linecap="round"/>
  <ellipse rx="139" ry="53" transform="rotate(-41)" opacity=".32"/>
  <path d="M-85 0A85 85 0 0 1-56-64M85 0A85 85 0 0 1 56 64" stroke-width="3"/>
</g>"""


def pip_art(n, color):
    # Tuck the outer columns inward on tall arrangements to clear both indices.
    if n < 4:
        points = [(-22, 55), (22, -55)]
    else:
        rows = [-55, 55] if n < 6 else [-64, 0, 64] if n < 9 else [-84, -28, 28, 84]
        points = [(x, y) for y in rows for x in (-42, 42)]
    if n % 2:
        points.append((0, 0 if n != 7 else -32))
    elif n in (8, 10):
        points.extend([(0, -35), (0, 35)])
    scale = 1.48 if n < 4 else 1.15 if n < 6 else .95 if n < 9 else .85
    return "\n".join(crystal(x, y, scale, color) for x, y in points)


def compass(color, highlight):
    rays = "".join(
        f'<path transform="rotate({angle})" d="M0-104V-98M0-78V-72"/>'
        for angle in range(0, 360, 15)
    )
    return f"""<g fill="none" stroke="{color}">
  <circle r="63"/><circle r="68" opacity=".4"/>{rays}
  <path d="M0-133 99 0 0 133-99 0Z" opacity=".45"/>
</g>
<g transform="rotate(45)">{crystal(0, 0, 3, highlight)}</g>
{crystal(0, 0, 4.25, color)}
{sparkle(0, -133, 10, color)}{sparkle(0, 133, 10, color)}"""


def court(kind):
    # Cel-shaded insignia: wind blade, ribbon diadem and sun crown.
    if kind == "J":
        return f"""<g transform="rotate(31)" stroke-linejoin="round">
  <path fill="{INK}" d="M-6 45H6V93L0 104-6 93Z"/>
  <path fill="#e2f6ff" stroke="{INK}" stroke-width="3" d="M0-110 15-66 10 41H-10L-15-66Z"/>
  <path fill="{SKY}" d="M0-104 13-65 8 40H0Z"/>
  <path fill="{INK}" d="M-53 16-15 32 0 25 15 32 53 16 34 42 0 53-34 42Z"/>
  <path fill="{GOLD}" d="M-43 25 0 43 43 25 30 38 0 48-30 38Z"/>
  <path fill="{CORAL}" d="M-6 59Q-46 38-74 80L-59 77-60 94Q-34 54-4 68Z"/>
  {crystal(0, 39, .91, LILAC)}
</g>"""
    if kind == "Q":
        return f"""<path fill="{LILAC}" d="M0 10Q-46 88-105 60L-81 87-93 99Q-19 98 0 35Q39 96 103 45L76 45 86 27Q42 65 0 10Z"/>
<path fill="#ffb1d0" stroke="{INK}" stroke-width="3" d="M0 0Q-103-104-74-10Q-64 27 0 12Q86 37 72-45Q55-64 0 0Z"/>
<path fill="{CORAL}" d="M0 5Q-67-31-57 0Q-50 14 0 5Q68 18 57-20Z"/>
<path fill="white" stroke="{INK}" stroke-width="3" d="M-76-61Q-55-24-20-31L0-87 20-31Q55-24 76-61L51-10 0 17-51-10Z"/>
<path fill="{GOLD}" d="M-59-33 0-9 59-33 47-13 0 11-47-13Z"/>
{crystal(0, -15, 1.95, CORAL)}
{crystal(0, 43, .77, LILAC)}"""
    return f"""<path fill="{INK}" stroke="{INK}" stroke-width="5" stroke-linejoin="round"
  d="M-84-51-41-20-34-52-18-34 0-85 18-34 34-52 41-20 84-51 56 37 0 58-56 37Z"/>
<path fill="{LILAC}" d="M-77-42-31 7 0-75 31 7 77-42 52 25 0 41-52 25Z"/>
<path fill="{GOLD}" d="M-77-42-31 7 0-75 31 7 77-42 32 22 0-17-32 22Z"/>
<path fill="none" stroke="{GOLD}" stroke-width="5" d="M-53 32 0 50 53 32"/>
{crystal(0, 6, 1.45, SKY)}
{sparkle(0, -93, 13, GOLD)}{sparkle(0, 77, 12, GOLD)}"""


def spirit(sun):
    if sun:
        rays = "".join(
            f'<path transform="rotate({a})" d="M0-111 5-76 0-68-5-76Z"/>'
            for a in range(0, 360, 30)
        )
        return f"""<g fill="{GOLD}">{rays}<circle r="60"/></g>
<circle r="54" fill="#fff7e2"/>
<g transform="rotate(45)">{crystal(0, 0, 2.15, GOLD)}</g>
{crystal(0, 0, 3, CORAL)}"""
    return f"""<path fill="{INK}" d="M-5-78A78 78 0 1 0 77 12A64 64 0 0 1-5-78Z"/>
<path fill="{LILAC}" d="M-36-61Q-94 45 53 49A73 73 0 0 1-36-61Z"/>
{crystal(32, -34, 1.56, LILAC)}
{sparkle(-11, 2, 14, GOLD)}{sparkle(67, -69, 9, SKY)}"""


def render(kind):
    back = kind == "back"
    if back:
        color, wash = SILVER, "#384a85"
    elif kind == "SJ":
        color, wash = SKY, "#f3efff"
    elif kind == "BJ":
        color, wash = CORAL, "#fff1f6"
    else:
        color, wash = PALETTES[KINDS.index(kind) % 3]
    start = "#26325b" if back else "#ffffff"
    if back:
        art = compass(SILVER, "#869bff")
    elif kind == "A":
        art = compass(SKY, GOLD)
    elif kind in ("J", "Q", "K"):
        art = court(kind)
    elif kind in ("SJ", "BJ"):
        art = spirit(kind == "BJ")
    else:
        art = pip_art(int(kind), color)
    stars = "".join(
        sparkle(x, y, size, SILVER if back else tint)
        for x, y, size, tint in (
            (73, -112, 14, GOLD), (91, -95, 6, color), (-73, 112, 14, color),
            (-91, 95, 6, GOLD), (-95, -35, 7, color), (95, 35, 7, GOLD),
        )
    )
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 320" role="img" aria-labelledby="title">
<title id="title">X-Card · {kind} · Celestial</title>
<defs>
  <linearGradient id="wash" x1="0" y1="0" x2="1" y2="1">
    <stop stop-color="{start}"/><stop offset="1" stop-color="{wash}"/>
  </linearGradient>
  <radialGradient id="glow">
    <stop stop-color="{color}" stop-opacity=".18"/><stop offset="1" stop-color="{color}" stop-opacity="0"/>
  </radialGradient>
</defs>
<rect width="240" height="320" fill="url(#wash)"/>
<circle cx="120" cy="160" r="147" fill="url(#glow)"/>
<path fill="{color}" opacity=".07" d="M0 223Q174 182 240 0V75Q150 209 0 245ZM240 97Q66 138 0 320V245Q90 111 240 75Z"/>
<g transform="translate(120 160)">
{orbits(color)}
{stars}
{art}
</g>
</svg>
"""


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for kind in (*KINDS, "back"):
        svg = render(kind)
        ElementTree.fromstring(svg)
        (OUT_DIR / f"{kind}.svg").write_text(svg, encoding="utf-8")
    print(f"Generated 16 SVG illustrations in {OUT_DIR}")


if __name__ == "__main__":
    main()
