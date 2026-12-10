"""Reproducible, dependency-free SVG artwork for the protected inner window.

Run from any working directory: python scripts/generate_base_deck.py.
These are illustrations, not full cards: rank/suit indices belong to the
future renderer's opaque protected corners, outside this 240 × 320 window.
"""

from pathlib import Path
from xml.etree import ElementTree

OUT_DIR = Path(__file__).resolve().parents[1] / "static" / "assets" / "base_deck"
NAVY, CRIMSON, GOLD, PAPER = "#172b46", "#ad2942", "#ba944d", "#f7f1e4"
KINDS = ("A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K", "SJ", "BJ")

DEFS = f"""<defs>
  <linearGradient id="paper" x2="1" y2="1"><stop stop-color="#fffdf6"/><stop offset="1" stop-color="{PAPER}"/></linearGradient>
  <linearGradient id="gold" x2=".8" y2="1"><stop stop-color="#e5c87e"/><stop offset=".55" stop-color="{GOLD}"/><stop offset="1" stop-color="#896731"/></linearGradient>
  <g id="star"><path d="M0-13 3.4-4.5 12.4-4 5.5 2 7.7 11 0 6-7.7 11-5.5 2-12.4-4-3.4-4.5Z"/></g>
  <g id="fleur"><path d="M0-22C-19-5-13 3-5 7-22-2-23 15-7 13L-3 16-6 20H6L3 16 7 13C23 15 22-2 5 7 13 3 19-5 0-22Z"/><path d="M-8 10H8" stroke="{PAPER}" stroke-width="1.5"/></g>
  <g id="spade"><path d="M0-38C-12-24-32-13-32 4-32 25-8 27-2 12L-9 34H9L2 12C8 27 32 25 32 4 32-13 12-24 0-38Z"/></g>
  <g id="bell"><circle r="5" fill="url(#gold)"/><path d="M-3 1H3" stroke="{NAVY}"/></g>
  <g id="diamond"><path d="M0-13 9 0 0 13-9 0Z"/></g>
</defs>"""


def frame(dark: bool = False) -> str:
    ink = GOLD if dark else NAVY
    background = NAVY if dark else "url(#paper)"
    grain = " ".join(
        f"M{x} {y}h.6" for x in range(26, 220, 12) for y in range(30, 295, 12)
    )
    return f"""<rect width="240" height="320" rx="12" fill="{background}"/>
<path d="{grain}" fill="none" stroke="{GOLD}" stroke-opacity=".13"/>
<path d="M40 14H200M40 306H200M14 44V276M226 44V276" stroke="{GOLD}" fill="none"/>
<path d="M20 43Q20 20 43 20M197 20Q220 20 220 43M220 277Q220 300 197 300M43 300Q20 300 20 277" fill="none" stroke="{ink}" stroke-width="1.5"/>
<g fill="{GOLD}"><use href="#diamond" transform="translate(120 17) scale(.3)"/><use href="#diamond" transform="translate(120 303) scale(.3)"/></g>"""


def pip_art(number: int) -> str:
    rows = {
        2: [(120, 95), (120, 225)],
        3: [(120, 78), (120, 160), (120, 242)],
        4: [(x, y) for y in (95, 225) for x in (76, 164)],
        5: [(x, y) for y in (85, 235) for x in (76, 164)] + [(120, 160)],
        6: [(x, y) for y in (80, 160, 240) for x in (76, 164)],
        7: [(x, y) for y in (80, 160, 240) for x in (76, 164)] + [(120, 120)],
        8: [(x, y) for y in (80, 160, 240) for x in (76, 164)]
        + [(120, 120), (120, 200)],
        9: [(x, y) for y in (65, 127, 193, 255) for x in (76, 164)] + [(120, 160)],
        10: [(x, y) for y in (65, 127, 193, 255) for x in (76, 164)]
        + [(120, 98), (120, 222)],
    }
    body = f'<path d="M120 40 199 160 120 280 41 160Z" fill="none" stroke="{GOLD}" stroke-opacity=".25"/>'
    for index, (x, y) in enumerate(rows[number]):
        angle = 180 if y > 160 else 0
        color = CRIMSON if index % 3 == 0 else NAVY
        body += f'<g transform="translate({x} {y}) rotate({angle})"><circle r="24" fill="none" stroke="{GOLD}" stroke-width=".6"/><use href="#fleur" fill="{color}" transform="scale(.8)"/></g>'
    return body


def ace_art() -> str:
    rays = "".join(
        f'<path d="M0-90V-103" transform="rotate({a})"/>' for a in range(0, 360, 15)
    )
    return f"""<g transform="translate(120 166)"><g stroke="{GOLD}">{rays}</g>
<circle r="83" fill="none" stroke="{GOLD}" stroke-width="1.2"/><circle r="77" fill="none" stroke="{GOLD}" stroke-dasharray="1 5"/>
<use href="#spade" fill="{NAVY}" transform="scale(1.7)"/><use href="#fleur" fill="url(#gold)" transform="translate(0 -4) scale(.7)"/>
<path d="M-36-66-43-94-20-82 0-106 20-82 43-94 36-66Z" fill="{CRIMSON}" stroke="{GOLD}" stroke-width="2"/>
<path d="M-31-72H31" stroke="{GOLD}"/><g fill="url(#gold)"><circle cy="-98" r="3"/><circle cx="-39" cy="-88" r="3"/><circle cx="39" cy="-88" r="3"/></g>
<path d="M-56 67Q-77 37-67 15M56 67Q77 37 67 15" fill="none" stroke="{CRIMSON}" stroke-width="3"/>
<path d="M-66 45-79 34M-69 31-80 20M66 45 79 34M69 31 80 20" stroke="{GOLD}" stroke-width="3"/>
</g><text x="120" y="286" text-anchor="middle" font-family="Georgia,serif" font-size="9" letter-spacing="4" fill="{NAVY}">THE CROWN</text>"""


def royal_art(kind: str) -> str:
    queen, king = kind == "Q", kind == "K"
    crown = (
        f'<path d="M79 93 70 58 97 72 120 43 143 72 170 58 161 93Z" fill="url(#gold)" stroke="{NAVY}" stroke-width="2"/>'
        if king
        else f'<path d="M80 93 83 62 103 78 120 55 137 78 157 62 160 93Z" fill="{CRIMSON}" stroke="{GOLD}" stroke-width="3"/>'
        if queen
        else f'<path d="M76 92Q66 57 101 53L158 68 168 86 133 78 113 94Z" fill="{NAVY}" stroke="{GOLD}" stroke-width="2"/><path d="M148 65Q156 31 178 40 179 56 148 65" fill="{CRIMSON}" stroke="{GOLD}"/>'
    )
    beard = (
        f'<path d="M94 154Q94 200 120 207 151 186 147 150L131 170 120 162 109 170Z" fill="{NAVY}" stroke="{GOLD}"/>'
        if king
        else ""
    )
    hair = (
        f'<path d="M85 98Q61 145 80 193L101 176 96 121M153 98Q180 142 161 193L143 176 148 121" fill="{NAVY}" stroke="{GOLD}"/>'
        if queen
        else ""
    )
    emblem = "fleur" if queen else "spade" if king else "diamond"
    title = {"J": "THE SENTINEL", "Q": "THE SOVEREIGN", "K": "THE MONARCH"}[kind]
    return f"""<path d="M120 33 196 87V231L120 281 44 231V87Z" fill="none" stroke="{GOLD}"/>
<path d="M120 44 184 92V226L120 268 56 226V92Z" fill="{NAVY}" fill-opacity=".035"/>
<path d="M46 262V100M194 262V100" stroke="{GOLD}" stroke-width="4"/>
<use href="#fleur" transform="translate(46 94) scale(.55)" fill="{CRIMSON}"/><use href="#star" transform="translate(194 94) scale(.6)" fill="url(#gold)"/>
<path d="M62 256 75 206 103 183H137L165 206 178 256Z" fill="{CRIMSON}" stroke="{GOLD}" stroke-width="2"/>
<path d="M81 205 120 230 159 205 150 258H90Z" fill="{NAVY}" stroke="{GOLD}"/>
<path d="M101 179 120 208 139 179V204L120 223 101 204Z" fill="{PAPER}" stroke="{GOLD}"/>
{hair}<path d="M88 99Q82 127 95 155L111 171H130L146 155Q159 128 151 99Z" fill="#edcfad" stroke="{NAVY}" stroke-width="2"/>
<path d="M91 101Q105 126 149 102V93H92Z" fill="{NAVY}"/>
<path d="M98 128Q105 123 112 128M128 128Q135 123 142 128" fill="none" stroke="{NAVY}" stroke-width="2"/>
<circle cx="106" cy="130" r="2" fill="{NAVY}"/><circle cx="134" cy="130" r="2" fill="{NAVY}"/>
<path d="M120 130 116 143H123M110 153Q120 158 130 153" fill="none" stroke="{CRIMSON}" stroke-width="1.5"/>
{beard}{crown}<circle cx="120" cy="239" r="15" fill="url(#gold)"/>
<use href="#{emblem}" transform="translate(120 239) scale(.35)" fill="{NAVY}"/>
<path d="M74 233 87 240M166 233 153 240" stroke="{GOLD}" stroke-width="3"/>
<text x="120" y="290" text-anchor="middle" font-family="Georgia,serif" font-size="8" letter-spacing="2.5" fill="{NAVY}">{title}</text>"""


def joker_art(big: bool) -> str:
    primary, secondary = (CRIMSON, NAVY) if big else (NAVY, CRIMSON)
    title = "THE SUN JESTER" if big else "THE MOON JESTER"
    halo = (
        '<circle cx="120" cy="135" r="75" fill="url(#gold)" fill-opacity=".14"/>'
        if big
        else '<path d="M168 64A75 75 0 1 0 182 184 67 67 0 0 1 168 64" fill="url(#gold)" fill-opacity=".25"/>'
    )
    stars = "".join(
        f'<use href="#star" transform="translate({x} {y}) scale({s})" fill="{GOLD}"/>'
        for x, y, s in [
            (46, 85, 0.5),
            (193, 65, 0.6),
            (40, 196, 0.4),
            (198, 191, 0.45),
            (120, 35, 0.4),
        ]
    )
    return f"""{halo}{stars}<path d="M56 256 78 203 108 189H137L165 211 184 256Z" fill="{primary}" stroke="{GOLD}" stroke-width="2"/>
<path d="M120 201V256H184L155 213Z" fill="{secondary}"/>
<path d="M76 191 99 209 120 189 141 209 164 191 153 229 131 213 119 239 108 213 86 228Z" fill="{PAPER}" stroke="{GOLD}"/>
<path d="M85 117Q80 158 101 179 123 200 147 173 162 150 152 115Z" fill="#efd5b2" stroke="{NAVY}" stroke-width="2"/>
<path d="M87 136 106 124 116 136 104 146Z" fill="{secondary}"/><path d="M124 136 135 124 155 136 137 145Z" fill="{primary}"/>
<path d="M97 135 109 135M132 135 144 135" stroke="{PAPER}" stroke-width="2"/>
<path d="M119 139 114 151 123 152" fill="none" stroke="{CRIMSON}"/>
<path d="M101 158Q122 181 144 155 129 169 101 158Z" fill="{CRIMSON}"/>
<path d="M83 122Q76 75 48 94L59 61Q94 45 114 94 119 47 144 51L169 86Q144 70 141 113 164 81 188 104L184 131Q170 110 153 126Z" fill="{primary}" stroke="{GOLD}" stroke-width="2"/>
<path d="M114 94Q119 47 144 51L169 86Q144 70 141 113L120 118Z" fill="{secondary}" stroke="{GOLD}"/>
<use href="#bell" transform="translate(48 94)"/><use href="#bell" transform="translate(169 86)"/><use href="#bell" transform="translate(184 131)"/>
<path d="M84 120Q120 107 155 123" fill="none" stroke="url(#gold)" stroke-width="6"/>
<use href="#diamond" transform="translate(120 253) scale(.65)" fill="url(#gold)"/>
<text x="120" y="287" text-anchor="middle" font-family="Georgia,serif" font-size="8" letter-spacing="3" fill="{NAVY}">{title}</text>"""


def back_art() -> str:
    lattice = "".join(
        f'<path d="M{x} 24 216 {240 - x}M24 {x} {240 - x} 296"/>'
        for x in range(-200, 460, 24)
    )
    flourishes = "".join(
        f'<g transform="translate(120 160) rotate({a})"><path d="M0-98C48-108 71-64 47-39 20-12 8-43 24-54 43-67 53-42 40-27" fill="none" stroke="{GOLD}" stroke-width="1.5"/><use href="#fleur" transform="translate(0 -106) scale(.4)" fill="{GOLD}"/></g>'
        for a in (0, 90, 180, 270)
    )
    return f"""<svg x="25" y="25" width="190" height="270" viewBox="25 25 190 270"><g stroke="{GOLD}" stroke-opacity=".12" fill="none">{lattice}</g></svg>
{flourishes}<path d="M120 82 179 160 120 238 61 160Z" fill="{CRIMSON}" stroke="url(#gold)" stroke-width="3"/>
<path d="M120 96 167 160 120 224 73 160Z" fill="{NAVY}" stroke="{GOLD}"/>
<circle cx="120" cy="160" r="34" fill="none" stroke="{GOLD}" stroke-dasharray="1 3"/>
<use href="#fleur" transform="translate(120 160) scale(1.2)" fill="url(#gold)"/>"""


def render(kind: str) -> str:
    if kind == "back":
        art = back_art()
    elif kind == "A":
        art = ace_art()
    elif kind in ("J", "Q", "K"):
        art = royal_art(kind)
    elif kind in ("SJ", "BJ"):
        art = joker_art(kind == "BJ")
    else:
        art = pip_art(int(kind))
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 320" role="img" aria-labelledby="title">\n'
        f'<title id="title">X-Card · {kind} · Royal Atelier</title>\n{DEFS}\n'
        f"{frame(kind == 'back')}\n{art}\n</svg>\n"
    )


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for kind in (*KINDS, "back"):
        svg = render(kind)
        ElementTree.fromstring(svg)
        (OUT_DIR / f"{kind}.svg").write_text(svg, encoding="utf-8")
    print(f"Generated 16 SVG illustrations in {OUT_DIR}")


if __name__ == "__main__":
    main()
