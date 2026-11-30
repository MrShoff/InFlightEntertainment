"""Draws the original art for Memory Match (Media/memory_*.tga). Needs Pillow.

  memory_back  128x128  card back: deep blue field, gold lattice, compass-star medallion, gold frame
  memory_face  128x128  card front: dark slot inside a bronze-gold frame (the icon sits on top)
  memory_glow  128x128  soft gold halo around a card, drawn with ADD blend on a match
Drawn at 4x and downsampled for smooth edges.
Run: python tools/memory_art.py
"""
import os, math
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Media")
SZ = 128
S = 4
N = SZ * S

GOLD = (222, 178, 92, 255)
GOLD_DARK = (120, 84, 34, 255)
GOLD_LIGHT = (255, 230, 150, 255)


def save(im, name):
    im = im.resize((SZ, SZ), Image.LANCZOS)
    assert im.mode == "RGBA"
    im.save(os.path.join(OUT, name + ".tga"))
    print(name, im.size)


def frame(d, inset, radius, fill, width):
    d.rounded_rectangle([inset, inset, N - 1 - inset, N - 1 - inset], radius=radius, outline=fill, width=width)


def back():
    im = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    r = 12 * S
    # outer dark rim, then the field with a vertical gradient
    d.rounded_rectangle([0, 0, N - 1, N - 1], radius=r, fill=(18, 12, 8, 255))
    field = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    fd = ImageDraw.Draw(field)
    for y in range(N):
        t = y / (N - 1)
        c = (int(28 + 16 * (1 - t)), int(36 + 18 * (1 - t)), int(78 + 30 * (1 - t)), 255)
        fd.line([(0, y), (N, y)], fill=c)
    mask = Image.new("L", (N, N), 0)
    ImageDraw.Draw(mask).rounded_rectangle([6 * S, 6 * S, N - 1 - 6 * S, N - 1 - 6 * S], radius=9 * S, fill=255)
    im.paste(field, (0, 0), mask)
    # faint gold diamond lattice inside the field
    lat = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    ld = ImageDraw.Draw(lat)
    step = 16 * S
    for k in range(-N, 2 * N, step):
        ld.line([(k, 0), (k + N, N)], fill=(222, 178, 92, 46), width=S)
        ld.line([(k, N), (k + N, 0)], fill=(222, 178, 92, 46), width=S)
    im.paste(Image.alpha_composite(im, lat), (0, 0), mask)
    # gold frame: bright line, dark keyline inside it
    frame(d, 3 * S, 11 * S, GOLD, 3 * S)
    frame(d, 6 * S, 9 * S, GOLD_DARK, S)
    frame(d, 11 * S, 6 * S, (222, 178, 92, 150), S)
    # corner studs
    for (x, y) in ((16, 16), (112, 16), (16, 112), (112, 112)):
        cx, cy, rr = x * S, y * S, 3 * S
        d.polygon([(cx, cy - rr), (cx + rr, cy), (cx, cy + rr), (cx - rr, cy)], fill=GOLD)
    # central medallion: dark disc, gold ring, eight-point compass star
    c = N / 2
    R = 30 * S
    d.ellipse([c - R - 3 * S, c - R - 3 * S, c + R + 3 * S, c + R + 3 * S], fill=(14, 16, 34, 255))
    d.ellipse([c - R, c - R, c + R, c + R], outline=GOLD, width=3 * S)
    d.ellipse([c - R + 6 * S, c - R + 6 * S, c + R - 6 * S, c + R - 6 * S], outline=(222, 178, 92, 120), width=S)

    def star(points, outer, inner, rot, col, shade):
        for k in range(points):
            a = rot + k * 2 * math.pi / points
            a1 = a - math.pi / points
            a2 = a + math.pi / points
            tip = (c + math.cos(a) * outer, c + math.sin(a) * outer)
            l = (c + math.cos(a1) * inner, c + math.sin(a1) * inner)
            rgt = (c + math.cos(a2) * inner, c + math.sin(a2) * inner)
            d.polygon([(c, c), l, tip], fill=col)
            d.polygon([(c, c), tip, rgt], fill=shade)

    star(4, 22 * S, 6 * S, -math.pi / 4, (170, 128, 60, 255), (120, 84, 34, 255))
    star(4, 27 * S, 7 * S, -math.pi / 2, GOLD_LIGHT, GOLD)
    d.ellipse([c - 4 * S, c - 4 * S, c + 4 * S, c + 4 * S], fill=(40, 60, 140, 255), outline=GOLD_LIGHT, width=S)
    save(im, "memory_back")


def face():
    im = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    r = 12 * S
    d.rounded_rectangle([0, 0, N - 1, N - 1], radius=r, fill=(18, 12, 8, 255))
    # bevelled bronze frame: light top-left, dark bottom-right
    d.rounded_rectangle([2 * S, 2 * S, N - 1 - 2 * S, N - 1 - 2 * S], radius=11 * S, fill=(176, 134, 66, 255))
    d.rounded_rectangle([5 * S, 5 * S, N - 1 - 2 * S, N - 1 - 2 * S], radius=10 * S, fill=(96, 66, 28, 255))
    d.rounded_rectangle([5 * S, 5 * S, N - 1 - 5 * S, N - 1 - 5 * S], radius=9 * S, fill=(150, 112, 52, 255))
    # dark slot behind the icon (icon covers ~76% of the card)
    d.rounded_rectangle([10 * S, 10 * S, N - 1 - 10 * S, N - 1 - 10 * S], radius=5 * S, fill=(14, 10, 8, 255))
    d.rounded_rectangle([10 * S, 10 * S, N - 1 - 10 * S, N - 1 - 10 * S], radius=5 * S, outline=(60, 42, 20, 255), width=S)
    save(im, "memory_face")


def glow():
    im = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    # a thick gold rounded ring, blurred into a halo; the centre stays mostly clear
    d.rounded_rectangle([14 * S, 14 * S, N - 1 - 14 * S, N - 1 - 14 * S], radius=14 * S, outline=(255, 214, 110, 255), width=9 * S)
    im = im.filter(ImageFilter.GaussianBlur(6 * S))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([14 * S, 14 * S, N - 1 - 14 * S, N - 1 - 14 * S], radius=13 * S, outline=(255, 240, 180, 200), width=2 * S)
    save(im, "memory_glow")


if __name__ == "__main__":
    back(); face(); glow()
