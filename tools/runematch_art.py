"""Draws the original art for Rune Match (Media/runematch_sheet.tga). Needs Pillow.

One 512x128 sheet of 64x64 cells, drawn at 4x and downsampled:
  row 0, cols 0-5  the six runes (glowing gems): each has its own colour, outline shape AND
                   carved glyph, so they stay distinct for colour-blind players
                     1 Fire   red      triangle  flame chevron
                     2 Frost  blue     diamond   six-spoke snowflake
                     3 Nature green    hexagon   branching sprout
                     4 Light  gold     sun disc  cross of rays
                     5 Arcane violet   star      small ring
                     6 Moon   silver   crescent  two dots
  row 0, col 6     board slot (dark rounded well, tinted in game)
  row 0, col 7     selection ring (gold)
  row 1, col 0     Leyline overlay, horizontal (white streak with arrow heads)
  row 1, col 1     Leyline overlay, vertical
  row 1, col 2     Nova overlay (radiant burst ring)
  row 1, col 3     hint glow (soft white, drawn additively)
  row 1, col 4     star (white with dark rim; tinted gold / grey in game)
  row 1, col 5     sparkle flash
  row 1, col 6     beam (soft horizontal glow band, stretched along a row or column)
  row 1, col 7     nova shockwave ring
The order must match RuneMatch.lua.
Run: python tools/runematch_art.py
"""
import os, math
from PIL import Image, ImageDraw, ImageFilter, ImageChops

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Media")
S = 256          # working size of one cell (4x)
C = S / 2

RUNES = [
    ("triangle", (236, 72, 48)),
    ("diamond", (64, 150, 255)),
    ("hexagon", (70, 196, 74)),
    ("sun", (255, 196, 40)),
    ("star", (182, 92, 255)),
    ("crescent", (206, 220, 236)),
]


def save(im, name):
    assert im.mode == "RGBA"
    im.save(os.path.join(OUT, name + ".tga"))
    print(name, im.size)


def poly(n, r, rot=-90, cy=C, cx=C, ry=None):
    ry = ry or r
    return [(cx + math.cos(math.radians(rot + i * 360 / n)) * r, cy + math.sin(math.radians(rot + i * 360 / n)) * ry) for i in range(n)]


def star_pts(r_out, r_in, k=5, cy=C):
    pts = []
    for i in range(k * 2):
        a = math.radians(-90 + i * 180 / k)
        r = r_out if i % 2 == 0 else r_in
        pts.append((C + math.cos(a) * r, cy + math.sin(a) * r))
    return pts


def shape_mask(kind, s):
    """L mask of the rune outline, scaled by s about the centre."""
    m = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(m)
    if kind == "triangle":
        d.polygon(poly(3, 118 * s, cy=C + 16), fill=255)
    elif kind == "diamond":
        d.polygon([(C, C - 112 * s), (C + 88 * s, C), (C, C + 112 * s), (C - 88 * s, C)], fill=255)
    elif kind == "hexagon":
        d.polygon(poly(6, 106 * s, rot=0), fill=255)
    elif kind == "sun":
        r = 96 * s
        d.ellipse((C - r, C - r, C + r, C + r), fill=255)
    elif kind == "star":
        d.polygon(star_pts(118 * s, 54 * s, cy=C + 8), fill=255)
    elif kind == "crescent":
        r = 102 * s
        d.ellipse((C - r, C - r, C + r, C + r), fill=255)
        r2 = 84 * s
        ox, oy = C + 52 * s, C - 34 * s
        d.ellipse((ox - r2, oy - r2, ox + r2, oy + r2), fill=0)
    return m


def gradient(top, bottom):
    g = Image.new("RGBA", (S, S))
    px = g.load()
    for y in range(S):
        t = y / (S - 1)
        c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
        for x in range(S):
            px[x, y] = c + (255,)
    return g


def mix(c, d, t):
    return tuple(int(c[i] + (d[i] - c[i]) * t) for i in range(3))


def scale(c, f):
    return tuple(max(0, min(255, int(v * f))) for v in c)


def paint(base, layer, mask):
    """Paint `layer` (RGBA) onto base through an L mask."""
    tmp = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    tmp.paste(layer, (0, 0), mask)
    return Image.alpha_composite(base, tmp)


def solid(color, alpha=255):
    return Image.new("RGBA", (S, S), color + (alpha,))


def glyph(kind, d, col, w):
    if kind == "triangle":   # flame chevron
        d.line([(C - 30, C + 42), (C, C - 8), (C + 30, C + 42)], fill=col, width=w, joint="curve")
        d.line([(C, C + 42), (C, C + 10)], fill=col, width=w)
    elif kind == "diamond":  # snowflake
        for a in (90, 30, 150):
            dx, dy = math.cos(math.radians(a)) * 44, math.sin(math.radians(a)) * 44
            d.line([(C - dx, C - dy), (C + dx, C + dy)], fill=col, width=w)
    elif kind == "hexagon":  # sprout
        d.line([(C, C + 46), (C, C - 40)], fill=col, width=w)
        d.line([(C, C + 4), (C - 32, C - 26)], fill=col, width=w)
        d.line([(C, C + 4), (C + 32, C - 26)], fill=col, width=w)
    elif kind == "sun":      # cross of rays
        for a in range(0, 360, 45):
            r0, r1 = (16, 50) if a % 90 == 0 else (18, 36)
            ca, sa = math.cos(math.radians(a)), math.sin(math.radians(a))
            d.line([(C + ca * r0, C + sa * r0), (C + ca * r1, C + sa * r1)], fill=col, width=w)
    elif kind == "star":     # ring
        d.ellipse((C - 24, C - 16, C + 24, C + 32), outline=col, width=w)
    elif kind == "crescent":  # two dots on the inner curve
        for (x, y) in ((C - 44, C - 4), (C - 14, C + 40)):
            d.ellipse((x - 11, y - 11, x + 11, y + 11), fill=col)


def rune(kind, color):
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    outer = shape_mask(kind, 1.0)
    # soft outer glow
    glow = outer.filter(ImageFilter.GaussianBlur(14)).point(lambda v: int(v * 0.75))
    im = paint(im, solid(mix(color, (255, 255, 255), 0.2)), glow)
    # dark rim
    im = paint(im, solid(scale(color, 0.32)), outer)
    # body: lit from above
    im = paint(im, gradient(mix(color, (255, 255, 255), 0.18), scale(color, 0.55)), shape_mask(kind, 0.9))
    # table facet
    im = paint(im, gradient(mix(color, (255, 255, 255), 0.45), scale(color, 0.92)), shape_mask(kind, 0.62))
    # carved glyph: a dark groove with a light inner line
    gm = Image.new("L", (S, S), 0)
    glyph(kind, ImageDraw.Draw(gm), 255, 16)
    im = paint(im, solid(scale(color, 0.35), 200), gm)
    gm2 = Image.new("L", (S, S), 0)
    glyph(kind, ImageDraw.Draw(gm2), 255, 7)
    im = paint(im, solid(mix(color, (255, 255, 255), 0.85)), gm2.filter(ImageFilter.GaussianBlur(1.5)))
    # specular highlight, top-left, kept inside the gem
    hl = Image.new("L", (S, S), 0)
    ImageDraw.Draw(hl).ellipse((C - 62, C - 78, C - 14, C - 46), fill=200)
    hl = ImageChops.multiply(hl.filter(ImageFilter.GaussianBlur(8)), shape_mask(kind, 0.86))
    im = paint(im, solid((255, 255, 255)), hl)
    return im


def rounded(r_in, fill, radius, outline=None, width=0):
    m = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(m).rounded_rectangle((C - r_in, C - r_in, C + r_in, C + r_in), radius=radius, fill=fill, outline=outline, width=width)
    return m


def slot():
    im = rounded(124, (54, 44, 36, 255), 28, outline=(20, 15, 11, 255), width=8)
    inner = Image.new("L", (S, S), 0)
    ImageDraw.Draw(inner).rounded_rectangle((C - 104, C - 104, C + 104, C + 104), radius=22, fill=255)
    im = paint(im, gradient((40, 32, 26), (70, 58, 46)), inner.filter(ImageFilter.GaussianBlur(10)))
    return im


def ring():
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    m = Image.new("L", (S, S), 0)
    ImageDraw.Draw(m).rounded_rectangle((C - 118, C - 118, C + 118, C + 118), radius=30, outline=255, width=14)
    im = paint(im, solid((255, 220, 90)), m.filter(ImageFilter.GaussianBlur(7)))
    im = paint(im, solid((255, 236, 150)), m)
    return im


def leyline(vertical):
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    m = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(m)
    d.rounded_rectangle((18, C - 13, S - 18, C + 13), radius=12, fill=255)
    for sgn in (-1, 1):  # arrow heads
        tip = C + sgn * 122
        d.polygon([(tip, C), (tip - sgn * 40, C - 38), (tip - sgn * 40, C + 38)], fill=255)
    im = paint(im, solid((255, 255, 255)), m.filter(ImageFilter.GaussianBlur(10)).point(lambda v: int(v * 0.8)))
    im = paint(im, solid((255, 255, 240)), m)
    core = Image.new("L", (S, S), 0)
    ImageDraw.Draw(core).rectangle((30, C - 4, S - 30, C + 4), fill=255)
    im = paint(im, solid((255, 255, 255)), core)
    return im.rotate(90) if vertical else im


def nova():
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    m = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(m)
    d.ellipse((C - 70, C - 70, C + 70, C + 70), outline=255, width=12)
    for i in range(8):
        a = math.radians(i * 45 + 22.5)
        ca, sa = math.cos(a), math.sin(a)
        r0, r1, w = 82, 124, 13
        nx, ny = -sa * w, ca * w
        d.polygon([(C + ca * r0 + nx, C + sa * r0 + ny), (C + ca * r1, C + sa * r1), (C + ca * r0 - nx, C + sa * r0 - ny)], fill=255)
    im = paint(im, solid((255, 250, 220)), m.filter(ImageFilter.GaussianBlur(9)))
    im = paint(im, solid((255, 255, 245)), m)
    return im


def soft_glow():
    m = Image.new("L", (S, S), 0)
    ImageDraw.Draw(m).ellipse((C - 92, C - 92, C + 92, C + 92), fill=255)
    m = m.filter(ImageFilter.GaussianBlur(26))
    return paint(Image.new("RGBA", (S, S), (0, 0, 0, 0)), solid((255, 255, 255)), m)


def star():
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.polygon(star_pts(122, 52, cy=C + 6), fill=(60, 40, 10, 255))
    d.polygon(star_pts(104, 44, cy=C + 6), fill=(255, 255, 255, 255))
    hi = Image.new("L", (S, S), 0)
    ImageDraw.Draw(hi).polygon(star_pts(104, 44, cy=C + 6), fill=255)
    shade = gradient((255, 255, 255), (170, 170, 170))
    return paint(im, shade, hi)


def sparkle():
    m = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(m)
    d.polygon(star_pts(124, 16, k=4), fill=255)
    d.ellipse((C - 30, C - 30, C + 30, C + 30), fill=255)
    im = paint(Image.new("RGBA", (S, S), (0, 0, 0, 0)), solid((255, 255, 255)), m.filter(ImageFilter.GaussianBlur(6)))
    return paint(im, solid((255, 255, 255)), m)


def beam():
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    px = im.load()
    for y in range(S):
        t = abs(y - C) / C
        a = max(0.0, 1 - t) ** 2.2
        for x in range(S):
            px[x, y] = (255, 255, 255, int(255 * a))
    return im


def shock():
    m = Image.new("L", (S, S), 0)
    ImageDraw.Draw(m).ellipse((C - 108, C - 108, C + 108, C + 108), outline=255, width=22)
    return paint(Image.new("RGBA", (S, S), (0, 0, 0, 0)), solid((255, 255, 255)), m.filter(ImageFilter.GaussianBlur(9)))


def main():
    sheet = Image.new("RGBA", (512 * 4, 128 * 4), (0, 0, 0, 0))
    cells = [rune(k, c) for k, c in RUNES] + [slot(), ring()]
    cells += [leyline(False), leyline(True), nova(), soft_glow(), star(), sparkle(), beam(), shock()]
    for i, im in enumerate(cells):
        sheet.alpha_composite(im, ((i % 8) * S, (i // 8) * S))
    save(sheet.resize((512, 128), Image.LANCZOS), "runematch_sheet")
    # a large preview for eyeballing (not shipped)
    if os.environ.get("RUNEMATCH_PREVIEW"):
        bg = Image.new("RGBA", sheet.size, (40, 32, 26, 255))
        bg.alpha_composite(sheet)
        bg.save(os.environ["RUNEMATCH_PREVIEW"])


if __name__ == "__main__":
    main()
