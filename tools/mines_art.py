"""Draws the original art for Minesweeper (Media/mines_*.tga). Needs Pillow.

  mines_mine   64x64  round iron mine with spikes and a glint
  mines_flag   64x64  red pennant on a dark pole with a small base
  mines_cross  64x64  red X drawn over a wrongly flagged tile
Drawn at 4x and downsampled for smooth edges.
Run: python tools/mines_art.py
"""
import os, math
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Media")
S = 4
N = 64 * S


def save(im, name):
    im = im.resize((64, 64), Image.LANCZOS)
    assert im.mode == "RGBA"
    im.save(os.path.join(OUT, name + ".tga"))
    print(name, im.size)


def mine():
    im = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    c = N / 2
    # spikes: eight rounded bars from the centre
    for k in range(8):
        a = k * math.pi / 4
        x, y = c + math.cos(a) * 27 * S, c + math.sin(a) * 27 * S
        d.line([(c, c), (x, y)], fill=(150, 140, 122, 255), width=6 * S)
        d.ellipse([x - 4 * S, y - 4 * S, x + 4 * S, y + 4 * S], fill=(150, 140, 122, 255))
    # body with a darker rim
    r = 18 * S
    d.ellipse([c - r - 2 * S, c - r - 2 * S, c + r + 2 * S, c + r + 2 * S], fill=(16, 14, 14, 255))
    d.ellipse([c - r, c - r, c + r, c + r], fill=(84, 80, 82, 255))
    # glint
    g = 6 * S
    gx, gy = c - 7 * S, c - 7 * S
    d.ellipse([gx - g, gy - g, gx + g, gy + g], fill=(220, 220, 215, 255))
    save(im, "mines_mine")


def flag():
    im = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    # base
    d.rectangle([16 * S, 50 * S, 48 * S, 55 * S], fill=(20, 16, 12, 255))
    d.rectangle([22 * S, 45 * S, 42 * S, 50 * S], fill=(20, 16, 12, 255))
    # pole
    d.rectangle([33 * S, 8 * S, 37 * S, 47 * S], fill=(24, 18, 12, 255))
    # pennant (pointing left), with a darker lower half for shading
    d.polygon([(35 * S, 7 * S), (35 * S, 33 * S), (9 * S, 20 * S)], fill=(214, 34, 24, 255))
    d.polygon([(35 * S, 20 * S), (35 * S, 33 * S), (9 * S, 20 * S)], fill=(160, 20, 14, 255))
    d.line([(35 * S, 7 * S), (12 * S, 19 * S)], fill=(255, 110, 90, 255), width=2 * S)
    save(im, "mines_flag")


def cross():
    im = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    for (a, b) in (((10, 10), (54, 54)), ((54, 10), (10, 54))):
        d.line([(a[0] * S, a[1] * S), (b[0] * S, b[1] * S)], fill=(20, 0, 0, 200), width=11 * S)
    for (a, b) in (((10, 10), (54, 54)), ((54, 10), (10, 54))):
        d.line([(a[0] * S, a[1] * S), (b[0] * S, b[1] * S)], fill=(255, 52, 36, 255), width=7 * S)
    save(im, "mines_cross")


if __name__ == "__main__":
    mine(); flag(); cross()
