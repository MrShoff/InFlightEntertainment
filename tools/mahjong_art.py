"""Draws the original tile art for Mahjong (Media/mahjong_*.tga). Needs Pillow.

  mahjong_faces  512x512  42 tile faces in an 8x6 grid of 64x85 cells (transparent,
                          drawn on top of the tile body). Face id f (1..42) sits at
                          column (f-1) % 8, row (f-1) // 8 -- must match Mahjong.lua.
                            1-9   Coins    gold coins, 1 to 9 (corner index)
                            10-18 Staves   green staves, 1 to 9 (corner index)
                            19-27 Runes    crimson numerals over a blue rune
                            28-31 Winds    N E S W
                            32-34 Dragons  Fire (red flame), Nature (green leaf), Frost (blue frame)
                            35-38 Herbs    Peacebloom, Silverleaf, Mageroyal, Briarthorn (pink frame; any two match)
                            39-42 Seasons  Spring, Summer, Autumn, Winter (teal frame; any two match)
  mahjong_tile   128x128  rounded tile body in greys, tinted in game (ivory face, jade side, shadow)
  mahjong_glow   128x128  rounded outline glow for selection / hints (additive, tinted in game)
Everything is drawn from scratch. Run: python tools/mahjong_art.py [preview.png]
"""
import os, sys, math
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Media")
CW, CH = 64, 85          # atlas cell
SS = 4                   # supersampling
W, H = CW * SS, CH * SS

FONT_DIR = os.path.join(os.environ.get("WINDIR", "C:/Windows"), "Fonts")


def font(size, bold=True):
    for name in (("georgiab.ttf", "timesbd.ttf", "arialbd.ttf") if bold else ("georgia.ttf", "arial.ttf")):
        p = os.path.join(FONT_DIR, name)
        if os.path.exists(p):
            return ImageFont.truetype(p, size)
    return ImageFont.load_default()


def save(im, name):
    assert im.mode == "RGBA"
    im.save(os.path.join(OUT, name + ".tga"))
    print(name, im.size)


INK = (40, 26, 14, 255)
GOLD = (226, 170, 52, 255)
GOLD_HI = (250, 214, 110, 255)
GOLD_DK = (120, 74, 14, 255)
CRIMSON = (176, 22, 26, 255)
NAVY = (22, 48, 104, 255)
GREEN = (36, 132, 64, 255)
GREEN_DK = (16, 70, 34, 255)
GREEN_HI = (110, 196, 110, 255)
RED = (196, 36, 30, 255)
RED_DK = (104, 14, 10, 255)


def text_center(d, cx, cy, s, f, fill, stroke=0, stroke_fill=None):
    b = d.textbbox((0, 0), s, font=f, stroke_width=stroke)
    d.text((cx - (b[0] + b[2]) / 2, cy - (b[1] + b[3]) / 2), s, font=f, fill=fill,
           stroke_width=stroke, stroke_fill=stroke_fill)


def index(d, n, color):
    text_center(d, 30, 36, str(n), font(64), color, stroke=2, stroke_fill=color)


# --------------------------------------------------------------------------- coins
COIN_POS = {
    1: [(0.5, 0.52)],
    2: [(0.5, 0.3), (0.5, 0.74)],
    3: [(0.28, 0.27), (0.5, 0.52), (0.72, 0.77)],
    4: [(0.3, 0.32), (0.7, 0.32), (0.3, 0.72), (0.7, 0.72)],
    5: [(0.28, 0.28), (0.72, 0.28), (0.5, 0.52), (0.28, 0.76), (0.72, 0.76)],
    6: [(x, y) for y in (0.26, 0.52, 0.78) for x in (0.32, 0.68)],
    7: [(0.24, 0.2), (0.5, 0.31), (0.76, 0.42)] + [(x, y) for y in (0.62, 0.84) for x in (0.32, 0.68)],
    8: [(x, y) for y in (0.2, 0.41, 0.62, 0.83) for x in (0.32, 0.68)],
    9: [(x, y) for y in (0.24, 0.52, 0.8) for x in (0.22, 0.5, 0.78)],
}
COIN_R = {1: 0.30, 2: 0.17, 3: 0.15, 4: 0.16, 5: 0.145, 6: 0.14, 7: 0.115, 8: 0.105, 9: 0.11}
GEMS = [(196, 36, 30), (36, 110, 196), (36, 150, 70)]


def coin(d, cx, cy, r, gem):
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=GOLD_DK)
    r1 = r * 0.86
    d.ellipse((cx - r1, cy - r1, cx + r1, cy + r1), fill=GOLD)
    d.ellipse((cx - r1, cy - r1, cx + r1 * 0.6, cy + r1 * 0.6), fill=GOLD_HI)
    d.ellipse((cx - r1 * 0.8, cy - r1 * 0.8, cx + r1, cy + r1), fill=GOLD)
    r2 = r * 0.58
    d.ellipse((cx - r2, cy - r2, cx + r2, cy + r2), outline=GOLD_DK, width=max(3, int(r * 0.1)))
    r3 = r * 0.3
    d.ellipse((cx - r3, cy - r3, cx + r3, cy + r3), fill=gem + (255,))


def coins(n):
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    top, bot = 40, H - 12
    for k, (x, y) in enumerate(COIN_POS[n]):
        cx = 18 + x * (W - 36)
        cy = top + y * (bot - top)
        coin(d, cx, cy, COIN_R[n] * W, GEMS[(k + n) % 3] if n > 1 else GEMS[0])
    if n > 1:
        index(d, n, CRIMSON)
    return im


# --------------------------------------------------------------------------- staves
def stave(d, cx, cy, h, w, red=False):
    body, dark, hi = (RED, RED_DK, (240, 120, 100, 255)) if red else (GREEN, GREEN_DK, GREEN_HI)
    x0, x1, y0, y1 = cx - w / 2, cx + w / 2, cy - h / 2, cy + h / 2
    d.rounded_rectangle((x0, y0, x1, y1), radius=w / 2, fill=dark)
    d.rounded_rectangle((x0 + 4, y0 + 4, x1 - 4, y1 - 4), radius=w / 2 - 4, fill=body)
    d.rectangle((x0 + w * 0.3, y0 + 8, x0 + w * 0.45, y1 - 8), fill=hi)
    for t in (0.0, 0.5, 1.0):  # joints
        yy = y0 + 6 + t * (h - 12)
        d.rectangle((x0, yy - 4, x1, yy + 4), fill=dark)


STAVE_LAYOUT = {
    2: [[0.5], [0.5]],
    3: [[0.5], [0.3, 0.7]],
    4: [[0.3, 0.7], [0.3, 0.7]],
    5: [[0.25, 0.75], [0.5], [0.25, 0.75]],
    6: [[0.2, 0.5, 0.8], [0.2, 0.5, 0.8]],
    7: [[0.5], [0.2, 0.5, 0.8], [0.2, 0.5, 0.8]],
    8: [[0.14, 0.38, 0.62, 0.86], [0.14, 0.38, 0.62, 0.86]],
    9: [[0.2, 0.5, 0.8], [0.2, 0.5, 0.8], [0.2, 0.5, 0.8]],
}


def staves(n):
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    if n == 1:  # a single tall staff with a crystal
        cx = W / 2
        d.rounded_rectangle((cx - 12, 120, cx + 12, H - 22), radius=12, fill=GREEN_DK)
        d.rounded_rectangle((cx - 7, 124, cx + 7, H - 26), radius=7, fill=GREEN)
        for yy in (170, 230, 290):
            d.rectangle((cx - 13, yy - 4, cx + 13, yy + 4), fill=GOLD_DK)
        d.polygon([(cx, 26), (cx + 36, 76), (cx, 128), (cx - 36, 76)], fill=(20, 70, 140, 255))
        d.polygon([(cx, 38), (cx + 24, 76), (cx, 114), (cx - 24, 76)], fill=(80, 170, 240, 255))
        d.polygon([(cx - 4, 46), (cx - 18, 76), (cx - 4, 80)], fill=(200, 236, 255, 255))
        d.arc((cx - 46, 64, cx + 46, 150), 200, 340, fill=GOLD_DK, width=8)
        return im
    rows = STAVE_LAYOUT[n]
    top, bot = 70, H - 12
    rh = (bot - top) / len(rows)
    for r, xs in enumerate(rows):
        for k, x in enumerate(xs):
            red = (n == 5 and r == 1) or (n == 7 and r == 0) or (n == 9 and k == 1)
            w = 40 if len(xs) < 4 else 34
            stave(d, 16 + x * (W - 32), top + (r + 0.5) * rh, rh - 12, w, red)
    index(d, n, GREEN_DK)
    return im


# --------------------------------------------------------------------------- runes
def runes(n):
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    text_center(d, W / 2, 116, str(n), font(158), CRIMSON, stroke=3, stroke_fill=RED_DK)
    # the suit's rune: a diamond pierced by a staff, with two arms
    cx, cy = W / 2, 262
    col = NAVY
    d.line((cx, cy - 56, cx, cy + 56), fill=col, width=12)
    d.polygon([(cx, cy - 34), (cx + 34, cy), (cx, cy + 34), (cx - 34, cy)], outline=col, width=11)
    d.line((cx - 34, cy - 50, cx - 8, cy - 26), fill=col, width=10)
    d.line((cx + 34, cy - 50, cx + 8, cy - 26), fill=col, width=10)
    d.line((cx - 34, cy + 50, cx - 8, cy + 26), fill=col, width=10)
    d.line((cx + 34, cy + 50, cx + 8, cy + 26), fill=col, width=10)
    return im


# --------------------------------------------------------------------------- winds
def wind(letter):
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    text_center(d, W / 2, 140, letter, font(176), NAVY, stroke=3, stroke_fill=(10, 22, 60, 255))
    cx, cy, r = W / 2, 272, 34  # little compass star
    pts = []
    for k in range(8):
        a = -math.pi / 2 + k * math.pi / 4
        rr = r if k % 2 == 0 else r * 0.38
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    d.polygon(pts, fill=GOLD_DK)
    d.ellipse((cx - 7, cy - 7, cx + 7, cy + 7), fill=GOLD_HI)
    return im


# --------------------------------------------------------------------------- dragons
def flame(d, cx, cy, s, outer, inner):
    def shape(k):
        return [(cx, cy - 120 * k), (cx + 30 * k, cy - 60 * k), (cx + 62 * k, cy - 70 * k), (cx + 64 * k, cy + 10 * k),
                (cx + 46 * k, cy + 70 * k), (cx, cy + 96 * k), (cx - 46 * k, cy + 70 * k), (cx - 64 * k, cy + 10 * k),
                (cx - 50 * k, cy - 50 * k), (cx - 26 * k, cy - 20 * k)]
    d.polygon(shape(s), fill=outer)
    d.polygon(shape(s * 0.6), fill=inner)


def dragon(kind):
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    cx, cy = W / 2, H / 2 + 4
    if kind == "fire":
        big = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        bd = ImageDraw.Draw(big)
        flame(bd, cx, cy + 18, 1.25, RED_DK, (0, 0, 0, 0))
        flame(bd, cx, cy + 18, 1.1, RED, (0, 0, 0, 0))
        flame(bd, cx, cy + 40, 0.7, (246, 150, 40, 255), (0, 0, 0, 0))
        flame(bd, cx, cy + 56, 0.38, (255, 226, 110, 255), (0, 0, 0, 0))
        im.alpha_composite(big)
    elif kind == "nature":
        leaf = [(cx, cy - 140)]
        for k in range(1, 20):
            t = k / 20
            leaf.append((cx + 86 * math.sin(math.pi * t), cy - 140 + 270 * t))
        leaf.append((cx, cy + 130))
        for k in range(19, 0, -1):
            t = k / 20
            leaf.append((cx - 86 * math.sin(math.pi * t), cy - 140 + 270 * t))
        d.polygon(leaf, fill=GREEN_DK)
        inner = [(cx + (x - cx) * 0.84, cy - 4 + (y - cy) * 0.88) for x, y in leaf]
        d.polygon(inner, fill=GREEN)
        d.line((cx, cy - 110, cx, cy + 150), fill=GREEN_DK, width=9)
        for k in range(4):
            yy = cy - 70 + k * 50
            d.line((cx, yy + 26, cx - 44, yy - 8), fill=GREEN_DK, width=6)
            d.line((cx, yy + 26, cx + 44, yy - 8), fill=GREEN_DK, width=6)
    else:  # frost: double blue frame with an ice crystal
        blue, ice = (28, 84, 170, 255), (120, 200, 250, 255)
        d.rectangle((28, 40, W - 28, H - 40), outline=blue, width=14)
        d.rectangle((52, 64, W - 52, H - 64), outline=ice, width=8)
        d.polygon([(cx, cy - 74), (cx + 40, cy), (cx, cy + 74), (cx - 40, cy)], fill=blue)
        d.polygon([(cx, cy - 52), (cx + 22, cy), (cx, cy + 52), (cx - 22, cy)], fill=ice)
    return im


# --------------------------------------------------------------------------- herbs and seasons (wildcard groups)
PINK, TEAL = (196, 64, 148, 255), (26, 140, 140, 255)


def group_frame(d, col):
    d.rounded_rectangle((14, 14, W - 14, H - 14), radius=26, outline=col, width=9)
    for x, y in ((30, 30), (W - 30, 30), (30, H - 30), (W - 30, H - 30)):
        d.ellipse((x - 9, y - 9, x + 9, y + 9), fill=col)


def petals(d, cx, cy, n, r, w, col, dark, rot=0.0):
    for k in range(n):
        a = rot + k * 2 * math.pi / n
        px, py = cx + r * math.cos(a), cy + r * math.sin(a)
        pts = []
        for j in range(24):
            t = j / 24 * 2 * math.pi
            ex, ey = r * 0.62 * math.cos(t), w * math.sin(t)
            pts.append((px + ex * math.cos(a) - ey * math.sin(a), py + ex * math.sin(a) + ey * math.cos(a)))
        d.polygon(pts, fill=col, outline=dark, width=4)


def stem(d, cx, cy, top):
    d.line((cx, top, cx, cy + 150), fill=GREEN_DK, width=10)
    d.ellipse((cx - 50, cy + 70, cx, cy + 100), fill=GREEN)
    d.ellipse((cx, cy + 40, cx + 50, cy + 70), fill=GREEN)


def herb(kind):
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    group_frame(d, PINK)
    cx, cy = W / 2, H / 2 - 22
    if kind == "peacebloom":
        stem(d, cx, cy, cy)
        petals(d, cx, cy, 5, 48, 26, (250, 250, 246, 255), (120, 120, 110, 255), -math.pi / 2)
        d.ellipse((cx - 20, cy - 20, cx + 20, cy + 20), fill=(240, 196, 30, 255), outline=GOLD_DK, width=4)
    elif kind == "silverleaf":
        d.line((cx, cy + 10, cx, cy + 150), fill=(90, 96, 104, 255), width=10)
        for a in (-math.pi / 2, -math.pi / 2 - 0.75, -math.pi / 2 + 0.75, -math.pi / 2 - 1.45, -math.pi / 2 + 1.45):
            petals(d, cx + 0 * math.cos(a), cy + 40, 1, 0, 0, (0, 0, 0, 0), (0, 0, 0, 0))
            pts = []
            for j in range(24):
                t = j / 24 * 2 * math.pi
                ex, ey = 62 + 62 * math.cos(t), 20 * math.sin(t)
                pts.append((cx + ex * math.cos(a) - ey * math.sin(a), cy + 40 + ex * math.sin(a) + ey * math.cos(a)))
            d.polygon(pts, fill=(200, 208, 220, 255), outline=(84, 92, 110, 255), width=5)
    elif kind == "mageroyal":
        stem(d, cx, cy, cy)
        petals(d, cx, cy, 6, 46, 22, (150, 70, 200, 255), (70, 20, 100, 255), 0)
        d.ellipse((cx - 16, cy - 16, cx + 16, cy + 16), fill=(250, 220, 120, 255), outline=(70, 20, 100, 255), width=4)
    else:  # briarthorn: red cross-petals and thorny stem
        d.line((cx, cy, cx, cy + 150), fill=GREEN_DK, width=10)
        for k in range(3):
            yy = cy + 50 + k * 34
            d.polygon([(cx - 4, yy), (cx - 26, yy - 10), (cx - 4, yy - 14)], fill=GREEN_DK)
            d.polygon([(cx + 4, yy + 16), (cx + 26, yy + 6), (cx + 4, yy + 2)], fill=GREEN_DK)
        petals(d, cx, cy, 4, 46, 28, (214, 30, 44, 255), RED_DK, math.pi / 4)
        d.ellipse((cx - 14, cy - 14, cx + 14, cy + 14), fill=(60, 10, 10, 255))
    return im


def season(kind):
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    group_frame(d, TEAL)
    cx, cy = W / 2, H / 2
    if kind == "spring":  # a sprout
        d.line((cx, cy + 110, cx, cy - 20), fill=GREEN_DK, width=12)
        d.ellipse((cx - 86, cy - 70, cx, cy - 10), fill=GREEN, outline=GREEN_DK, width=6)
        d.ellipse((cx, cy - 100, cx + 86, cy - 40), fill=GREEN_HI, outline=GREEN_DK, width=6)
        d.ellipse((cx - 70, cy + 96, cx + 70, cy + 130), fill=(120, 80, 40, 255))
    elif kind == "summer":  # the sun
        for k in range(12):
            a = k * math.pi / 6
            d.polygon([(cx + 56 * math.cos(a - 0.17), cy + 56 * math.sin(a - 0.17)), (cx + 100 * math.cos(a), cy + 100 * math.sin(a)),
                       (cx + 56 * math.cos(a + 0.17), cy + 56 * math.sin(a + 0.17))], fill=(236, 130, 20, 255))
        d.ellipse((cx - 60, cy - 60, cx + 60, cy + 60), fill=(250, 200, 30, 255), outline=(200, 100, 10, 255), width=6)
    elif kind == "autumn":  # an acorn
        d.ellipse((cx - 50, cy - 40, cx + 50, cy + 100), fill=(196, 120, 40, 255), outline=(100, 50, 10, 255), width=6)
        d.pieslice((cx - 64, cy - 86, cx + 64, cy + 10), 180, 360, fill=(110, 70, 30, 255), outline=(60, 30, 10, 255), width=6)
        for k in range(-2, 3):
            d.line((cx + k * 22, cy - 66 + abs(k) * 6, cx + k * 22 + 10, cy - 40), fill=(60, 30, 10, 255), width=4)
        d.line((cx, cy - 86, cx + 14, cy - 120), fill=(60, 30, 10, 255), width=10)
    else:  # winter: a snowflake
        col = (40, 120, 200, 255)
        for k in range(6):
            a = k * math.pi / 3 - math.pi / 2
            ex, ey = cx + 96 * math.cos(a), cy + 96 * math.sin(a)
            d.line((cx, cy, ex, ey), fill=col, width=12)
            for t, l in ((0.5, 30), (0.78, 22)):
                bx, by = cx + 96 * t * math.cos(a), cy + 96 * t * math.sin(a)
                for s in (-1, 1):
                    b = a + s * 0.8
                    d.line((bx, by, bx + l * math.cos(b), by + l * math.sin(b)), fill=col, width=9)
        d.ellipse((cx - 16, cy - 16, cx + 16, cy + 16), fill=(170, 220, 250, 255), outline=col, width=5)
    return im


def faces():
    out = []
    for n in range(1, 10): out.append(coins(n))
    for n in range(1, 10): out.append(staves(n))
    for n in range(1, 10): out.append(runes(n))
    for l in "NESW": out.append(wind(l))
    for k in ("fire", "nature", "frost"): out.append(dragon(k))
    for k in ("peacebloom", "silverleaf", "mageroyal", "briarthorn"): out.append(herb(k))
    for k in ("spring", "summer", "autumn", "winter"): out.append(season(k))
    assert len(out) == 42
    atlas = Image.new("RGBA", (512, 512), (0, 0, 0, 0))
    for i, im in enumerate(out):
        small = im.resize((CW, CH), Image.LANCZOS)
        atlas.alpha_composite(small, ((i % 8) * CW, (i // 8) * CH))
    save(atlas, "mahjong_faces")
    return atlas


# --------------------------------------------------------------------------- tile body + glow
def body():
    S = 4
    w, h = 128 * S, 166 * S  # drawn at the tile's aspect, squeezed into 128x128 (stretched back in game)
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    r = 15 * S
    d.rounded_rectangle((0, 0, w - 1, h - 1), radius=r, fill=(70, 70, 70, 255))
    d.rounded_rectangle((3 * S, 3 * S, w - 1 - 3 * S, h - 1 - 3 * S), radius=r - 3 * S, fill=(200, 200, 200, 255))
    d.rounded_rectangle((3 * S, 3 * S, w - 1 - 6 * S, h - 1 - 6 * S), radius=r - 3 * S, fill=(255, 255, 255, 255))
    d.rounded_rectangle((7 * S, 7 * S, w - 1 - 8 * S, h - 1 - 8 * S), radius=r - 6 * S, fill=(238, 238, 238, 255))
    im = im.filter(ImageFilter.GaussianBlur(S * 0.8))
    # restore a crisp alpha edge
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, w - 1, h - 1), radius=r, fill=255)
    im.putalpha(mask)
    save(im.resize((128, 128), Image.LANCZOS), "mahjong_tile")
    return im


def glow():
    S = 4
    w, h = 128 * S, 166 * S
    im = Image.new("RGBA", (w, h), (255, 255, 255, 0))
    a = Image.new("L", (w, h), 0)
    ImageDraw.Draw(a).rounded_rectangle((5 * S, 5 * S, w - 1 - 5 * S, h - 1 - 5 * S), radius=13 * S, outline=255, width=7 * S)
    a = a.filter(ImageFilter.GaussianBlur(3 * S))
    ImageDraw.Draw(a).rounded_rectangle((4 * S, 4 * S, w - 1 - 4 * S, h - 1 - 4 * S), radius=13 * S, outline=255, width=3 * S)
    im.putalpha(a)
    save(im.resize((128, 128), Image.LANCZOS), "mahjong_glow")


if __name__ == "__main__":
    atlas = faces()
    b = body()
    glow()
    if len(sys.argv) > 1:  # preview: every face on an ivory tile at in-game size (42x55), shown 2x
        tile = b.resize((42, 55), Image.LANCZOS)
        r_, g_, b_, a_ = tile.split()
        tile = Image.merge("RGBA", (r_, g_.point(lambda v: v * 246 // 255), b_.point(lambda v: v * 224 // 255), a_))
        prev = Image.new("RGBA", (8 * 46, 6 * 59), (40, 36, 30, 255))
        for i in range(42):
            col, row = i % 8, i // 8
            t = tile.copy()
            f = atlas.crop((col * CW, row * CH, (col + 1) * CW, (row + 1) * CH)).resize((36, 48), Image.LANCZOS)
            t.alpha_composite(f, (3, 3))
            prev.alpha_composite(t, (col * 46 + 2, row * 59 + 2))
        prev.resize((prev.size[0] * 2, prev.size[1] * 2), Image.NEAREST).save(sys.argv[1])
