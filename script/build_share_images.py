"""Build the site's share images: link preview cards, favicon and touch icon.

Writes, all tracked in git:
  assets/images/og/<tab>.jpg            1200x630 card for each tab (home, projects, ...)
  assets/images/og/project-<slug>.jpg   1200x630 card for each _projects/<slug>.md
  assets/favicon.svg                    tab icon, a multicolour watercolour bloom
  favicon.ico, apple-touch-icon.png     fallbacks for older browsers, search results, iOS

_includes/seo.html picks a page's card up by path, so a new project only needs this
script rerun. Colours and fonts come from the design system (design-system/dist/tokens.py),
so this runs locally, not in CI:

  py -3.12 script/build_share_images.py
"""

from __future__ import annotations

import math
import re
import sys
from pathlib import Path

import yaml
from PIL import Image, ImageColor, ImageDraw, ImageFilter, ImageFont, ImageOps

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT.parent / "design-system" / "dist"))
from tokens import DARK, FONT_DIR, LIGHT, WASH  # noqa: E402

OUT = ROOT / "assets" / "images" / "og"
W, H = 1200, 630
PAD = 64
PANEL = (632, 40, W - 40, H - 40)  # photo panel: x0, y0, x1, y1
TEXT_W = PANEL[0] - PAD - 48
GAP = 8
RADIUS = 14
GALLERY = "assets/images/gallery"

# One card per tab. `photos` is one image or three (a mosaic: one wide on top, two squares below).
TABS = {
    "home": {
        "kicker": None,
        "title": "Aryan Kashem",
        "byline": False,
        "photos": [("assets/images/projects/solar-car-electrical-and-software-integration/cover.jpg", (0.5, 0.62)),
                   (f"{GALLERY}/south-france/south-france-8.webp", (0.5, 0.45)),
                   (f"{GALLERY}/realistic-portraits/realisticportrait1.webp", (0.5, 0.4))],
    },
    "projects": {
        "kicker": "Projects",
        "title": "Engineering projects",
        "sub": "Embedded firmware and hardware, from a CAN bootloader to a 288-cell battery pack.",
        "photos": ["assets/images/projects/solar-car-electrical-and-software-integration/cover.jpg"],
        "pos": (0.5, 0.6),
    },
    "experiences": {
        "kicker": "Experience",
        "title": "Where I've worked",
        "sub": "Firmware roles and the systems I built along the way.",
        "photos": ["assets/images/projects/battery-management-system-288-cells-150v-52a/bmstesting.jpg"],
    },
    "photography": {
        "kicker": "Photography",
        "title": "Photography",
        "sub": "Trips and places, from the Rockies to the Sahara.",
        "photos": [f"{GALLERY}/morocco/morocco-16.webp"],
    },
    "art": {
        "kicker": "Art",
        "title": "Sketches and art",
        "sub": "Realistic pencil portraits, studies and mixed media.",
        "photos": [f"{GALLERY}/realistic-portraits/realisticportrait1.webp"],
    },
    "blog": {
        "kicker": "Blog",
        "title": "World Notes",
        "sub": "Writing on science, technology, nature, culture and travel.",
        "photos": [f"{GALLERY}/isle-of-skye/isle-of-skye-37.webp"],
    },
    "resources": {
        "kicker": "Resources",
        "title": "Resources",
        "sub": "Tools and references I use for embedded engineering, photography and travel.",
        "photos": ["assets/images/projects/arm64-operating-system-assembly-and-c-microkernel-for-raspberry-pi-4/cover.jpg"],
    },
    "me": {
        "kicker": "About",
        "title": "More about me",
        "sub": "Music, films, games and every place I've photographed.",
        "photos": [f"{GALLERY}/barcelona/barcelona-5.webp"],
    },
}

INK, SOFT, ACCENT, PAPER, LINE = (LIGHT[k] for k in ("ink", "ink-soft", "accent", "paper", "line"))


def font(name: str, size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(str(FONT_DIR / name), size)


DISPLAY = "Gloock-Regular.ttf"
BODY = "Spectral-Regular.ttf"
MONO = "SplineSansMono-Medium.ttf"


def wrap(draw: ImageDraw.ImageDraw, text: str, f: ImageFont.FreeTypeFont, width: int) -> list[str]:
    """Greedy word wrap to `width` px."""
    lines, line = [], ""
    for word in text.split():
        trial = f"{line} {word}".strip()
        if draw.textlength(trial, font=f) <= width or not line:
            line = trial
        else:
            lines.append(line)
            line = word
    return lines + [line] if line else lines


def fit_title(draw, text: str, width: int, height: int, max_lines: int = 3) -> tuple[ImageFont.FreeTypeFont, list[str]]:
    """Largest Gloock size (84 down to 48) that sets `text` in `max_lines` within `height` px."""
    for size in range(84, 46, -4):
        f = font(DISPLAY, size)
        lines = wrap(draw, text, f, width)
        if len(lines) <= max_lines and len(lines) * int(size * 1.06) <= height:
            return f, lines
    return f, lines[:max_lines]


def clamp_lines(draw, lines: list[str], f, width: int, n: int) -> list[str]:
    """Keeps `n` lines, ending the last with an ellipsis if text was cut."""
    if len(lines) <= n:
        return lines
    last = lines[n - 1]
    while draw.textlength(last + "…", font=f) > width and " " in last:
        last = last.rsplit(" ", 1)[0]
    return lines[: n - 1] + [last.rstrip(",.;:") + "…"]


def tracked(draw, xy, text: str, f, fill, track: float) -> float:
    """Draws `text` with letter spacing `track` (em); returns the end x."""
    x, y = xy
    for ch in text:
        draw.text((x, y), ch, font=f, fill=fill)
        x += draw.textlength(ch, font=f) + track * f.size
    return x


def photo(path: str, size: tuple[int, int], pos=(0.5, 0.5)) -> Image.Image:
    """Cover-crops a photo to `size` around the focal point `pos` (0 to 1 each axis)."""
    im = ImageOps.exif_transpose(Image.open(ROOT / path)).convert("RGB")
    return ImageOps.fit(im, size, Image.LANCZOS, centering=pos)


def paste_rounded(card: Image.Image, im: Image.Image, xy: tuple[int, int]) -> None:
    mask = Image.new("L", im.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, im.width - 1, im.height - 1), RADIUS, fill=255)
    card.paste(im, xy, mask)


def draw_photos(card: Image.Image, photos: list, pos) -> None:
    """One photo fills the panel; three make a mosaic, one wide on top and two squares below.
    A mosaic entry is a path or (path, focal point)."""
    x0, y0, x1, y1 = PANEL
    pw, ph = x1 - x0, y1 - y0
    if len(photos) == 1:
        paste_rounded(card, photo(photos[0], (pw, ph), pos), (x0, y0))
        return
    shots = [p if isinstance(p, tuple) else (p, (0.5, 0.5)) for p in photos]
    top_h, half_w = (ph - GAP) // 2, (pw - GAP) // 2
    bot_h = ph - top_h - GAP
    paste_rounded(card, photo(shots[0][0], (pw, top_h), shots[0][1]), (x0, y0))
    paste_rounded(card, photo(shots[1][0], (half_w, bot_h), shots[1][1]), (x0, y0 + top_h + GAP))
    paste_rounded(card, photo(shots[2][0], (pw - half_w - GAP, bot_h), shots[2][1]),
                  (x0 + half_w + GAP, y0 + top_h + GAP))


def card(kicker: str | None, title: str, sub: str | None, photos: list[str], pos=(0.5, 0.5),
         chips: list[str] | None = None, byline: bool = True) -> Image.Image:
    """One 1200x630 card: text column on paper left, photo panel right."""
    im = Image.new("RGB", (W, H), PAPER)
    d = ImageDraw.Draw(im)
    draw_photos(im, photos, pos)

    if kicker:
        tracked(d, (PAD, PAD - 4), kicker.upper(), font(MONO, 18), ACCENT, 0.16)

    footer_y = H - PAD - 18
    chip_h = 34
    limit = footer_y - 40 - (chip_h + 22 if chips else 0)
    sf = font(BODY, 27)
    sl = int(sf.size * 1.4)
    sub_lines = min(2, len(wrap(d, sub, sf, TEXT_W))) if sub else 0
    y = PAD + 44 if kicker else PAD
    if not kicker and not sub:  # name-only card: set the title large, centred in the column
        tf = font(DISPLAY, 104)
        lines = wrap(d, title, tf, TEXT_W)
        y = (H - len(lines) * int(tf.size * 1.06)) // 2 - 16
    else:
        tf, lines = fit_title(d, title, TEXT_W, limit - y - (22 + sub_lines * sl if sub else 0))
    lh = int(tf.size * 1.06)
    for line in lines:
        d.text((PAD, y), line, font=tf, fill=INK)
        y += lh

    if sub:
        room = max(0, (limit - (y + 22)) // sl)
        y += 22
        for line in clamp_lines(d, wrap(d, sub, sf, TEXT_W), sf, TEXT_W, min(3, room)):
            d.text((PAD, y), line, font=sf, fill=SOFT)
            y += sl

    if chips:
        cf = font(MONO, 15)
        cx, cy = PAD, footer_y - 40 - chip_h
        for chip in chips:
            label = chip.upper()
            w = int(sum(d.textlength(c, font=cf) + 0.06 * cf.size for c in label)) + 28
            if cx + w > PAD + TEXT_W:
                break
            d.rounded_rectangle((cx, cy, cx + w, cy + chip_h), chip_h // 2, outline=LINE, width=2)
            tracked(d, (cx + 14, cy + 8), label, cf, SOFT, 0.06)
            cx += w + 8

    d.rectangle((PAD, footer_y - 14, PAD + 40, footer_y - 11), fill=ACCENT)
    mf = font(MONO, 17)
    x = tracked(d, (PAD, footer_y), "ARYAN KASHEM", mf, INK, 0.12) + 14 if byline else PAD
    tracked(d, (x, footer_y), "akashem06.github.io", mf, SOFT, 0.04)
    return im


def parse_pos(value) -> tuple[float, float]:
    """CSS object-position ('30% 50%', 'left top', 'center') to 0..1 fractions."""
    words = {"left": 0.0, "top": 0.0, "center": 0.5, "right": 1.0, "bottom": 1.0}
    parts = str(value or "center").split()
    vals = [float(p[:-1]) / 100 if p.endswith("%") else words.get(p, 0.5) for p in parts]
    if len(vals) == 1:
        vals.append(0.5)
    if parts and parts[0] in ("top", "bottom"):
        vals.reverse()
    return vals[0], vals[1]


def front_matter(path: Path) -> dict:
    m = re.match(r"^---\s*\n(.*?)\n---", path.read_text(encoding="utf-8"), re.S)
    return yaml.safe_load(m.group(1)) if m else {}


def project_cards() -> int:
    n = 0
    for md in sorted((ROOT / "_projects").glob("*.md")):
        fm = front_matter(md)
        cover = fm.get("image") or (fm.get("gallery") or [{}])[0].get("image")
        if not cover or not (ROOT / cover.lstrip("/")).exists():
            print(f"skip {md.stem}: no cover image")
            continue
        title = fm.get("title", md.stem)
        main, _, rest = title.partition(": ")
        year = str(fm.get("date", ""))[:4]
        kicker = f"Project  /  {year}" if year else "Project"
        out = card(kicker, main, rest or fm.get("summary"), [cover.lstrip("/")],
                   parse_pos(fm.get("cover_pos")), list(fm.get("stack") or [])[:4])
        out.save(OUT / f"project-{md.stem}.jpg", quality=86, optimize=True, progressive=True)
        n += 1
    return n


# ---- Icons ---------------------------------------------------------------------------

# Four overlapping palette washes, (cx, cy, r, light colour, dark colour, opacity), in a 32
# box: lavender, teal, peach and a gold spot, pooling where they cross. Dark mode brightens
# the lavender to lilac and the spot to the dark accent.
BLOOM = [
    (14.5, 13.5, 8.5, WASH["lav"], WASH["lilac"], 0.85),
    (19, 18.5, 7, WASH["teal"], WASH["teal"], 0.7),
    (12.5, 19.5, 6.5, WASH["peach"], WASH["peach"], 0.65),
    (20, 11, 4.5, WASH["gold"], DARK["accent"], 0.75),
]


def favicon_svg() -> str:
    circles = "\n    ".join(f'<circle class="w{i}" cx="{cx}" cy="{cy}" r="{r}" opacity="{o}"/>'
                          for i, (cx, cy, r, _, _, o) in enumerate(BLOOM))
    light = " ".join(f".w{i} {{ fill: {c}; }}" for i, (*_, c, _d, _o) in enumerate(BLOOM))
    dark = " ".join(f".w{i} {{ fill: {c}; }}" for i, (*_, _l, c, _o) in enumerate(BLOOM))
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32" role="img" aria-label="Aryan Kashem">
  <!-- Generated by script/build_share_images.py: the watercolour bloom, four palette washes
       with a turbulence filter fraying the edges. -->
  <defs>
    <filter id="bleed" x="-30%" y="-30%" width="160%" height="160%">
      <feTurbulence type="fractalNoise" baseFrequency="0.09" numOctaves="3" seed="7" result="n"/>
      <feDisplacementMap in="SourceGraphic" in2="n" scale="6"/>
    </filter>
  </defs>
  <style>
    {light}
    @media (prefers-color-scheme: dark) {{ {dark} }}
  </style>
  <g filter="url(#bleed)">
    {circles}
  </g>
</svg>
"""


def wobbly_circle(cx: float, cy: float, r: float, seed: int, k: float) -> list[tuple[float, float]]:
    """A circle with a ragged, painted edge (fixed sine noise, so output is stable)."""
    pts = []
    for i in range(180):
        t = 2 * math.pi * i / 180
        wob = sum(a * math.sin(f * t + seed * p) for a, f, p in ((0.06, 3, 1.3), (0.04, 5, 2.1), (0.025, 9, 0.7)))
        pts.append((cx + k * r * (1 + wob) * math.cos(t), cy + k * r * (1 + wob) * math.sin(t)))
    return pts


def icon_png(px: int, bg: str | None) -> Image.Image:
    """Raster of the bloom at `px` square, on `bg` (iOS needs an opaque tile) or clear."""
    big = px * 4
    k = big / 32 * (0.8 if bg else 1)  # inset on a tile so iOS rounding never clips paint
    off = (big - 32 * k) / 2
    im = Image.new("RGBA", (big, big), bg or (0, 0, 0, 0))
    for i, (cx, cy, r, colour, _, o) in enumerate(BLOOM):
        layer = Image.new("RGBA", im.size, (0, 0, 0, 0))
        rgb = ImageColor.getrgb(colour)
        ImageDraw.Draw(layer).polygon(wobbly_circle(off + cx * k, off + cy * k, r, i + 1, k),
                                      fill=rgb + (int(255 * o),))
        im = Image.alpha_composite(im, layer.filter(ImageFilter.GaussianBlur(big / 160)))
    return im.resize((px, px), Image.LANCZOS)


def build_icons() -> None:
    (ROOT / "assets" / "favicon.svg").write_text(favicon_svg(), encoding="utf-8")
    icon_png(180, LIGHT["paper"]).convert("RGB").save(ROOT / "apple-touch-icon.png", optimize=True)
    icon_png(48, None).save(ROOT / "favicon.ico", sizes=[(16, 16), (32, 32), (48, 48)])


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for slug, t in TABS.items():
        im = card(t["kicker"], t["title"], t.get("sub"), t["photos"], t.get("pos", (0.5, 0.5)),
                  byline=t.get("byline", True))
        im.save(OUT / f"{slug}.jpg", quality=86, optimize=True, progressive=True)
    n = project_cards()
    build_icons()
    print(f"wrote {len(TABS)} tab cards, {n} project cards, favicon.svg, favicon.ico, apple-touch-icon.png")


if __name__ == "__main__":
    main()
