"""Draws the original art for Gryphon Glide (Media/glide_*.tga). Needs Pillow.

Everything here is drawn from scratch in a painterly Classic-WoW-ish palette:
  glide_sky      64x256   vertical sky gradient
  glide_clouds   512x256  soft cumulus band (alpha, tiles horizontally)
  glide_far      512x256  distant snowy peaks (alpha, tiles horizontally)
  glide_hills    512x256  rolling green hills with pines (alpha, tiles horizontally)
  glide_ground   128x64   grass edge over a dirt road (tiles horizontally)
  glide_tower    128x1024 stone watchtower, crenellated top at the top of the image
  glide_tower_horde 128x1024 the tower flipped to hang from the sky, Horde banner and iron spikes
  glide_crag     128x1024 (unused since the Horde tower) hanging rock column
  glide_gryphon  512x256  sprite sheet, 8 tilt angles (columns) x 4 poses (rows) of 64x64:
                          rows = wings up, wings level, wings down, wings folded (crashed)
  glide_medal    128x128  greyscale winged medal, tinted per tier in game
Run: python tools/glide_art.py
"""
import os, math, random
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Media")
ANGLES = [25, 10, 0, -15, -30, -45, -60, -80]  # must match Glide.lua


def save(im, name):
    assert im.mode == "RGBA"
    im.save(os.path.join(OUT, name + ".tga"))
    print(name, im.size)


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(len(a)))


def ramp(stops, t):
    for i in range(len(stops) - 1):
        t0, c0 = stops[i]
        t1, c1 = stops[i + 1]
        if t <= t1:
            return lerp(c0, c1, (t - t0) / (t1 - t0) if t1 > t0 else 0)
    return stops[-1][1]


def clamp(v, lo=0, hi=255):
    return max(lo, min(hi, int(v)))


def shade(c, f):
    return (clamp(c[0] * f), clamp(c[1] * f), clamp(c[2] * f))


SKY = [(0.0, (30, 56, 120)), (0.45, (80, 134, 196)), (0.8, (164, 196, 222)), (1.0, (236, 214, 168))]
HAZE = (168, 196, 220)


# --------------------------------------------------------------------------- sky
def sky():
    im = Image.new("RGBA", (64, 256))
    px = im.load()
    for y in range(256):
        c = ramp(SKY, y / 255)
        for x in range(64):
            px[x, y] = c + (255,)
    save(im, "glide_sky")


# --------------------------------------------------------------------------- clouds
def clouds():
    W, H = 512, 256
    rng = random.Random(7)
    big = Image.new("RGBA", (W * 3, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(big)
    clusters = []
    for i in range(9):
        s = rng.uniform(0.6, 1.2)
        puffs = [(rng.uniform(-50, 50) * s, rng.uniform(-10, 8) * s, rng.uniform(16, 30) * s) for _ in range(7)]
        clusters.append((i * W / 9 + rng.uniform(-20, 20), rng.uniform(40, 170), puffs))
    for k in range(3):  # identical copies side by side so the blurred middle tile wraps seamlessly
        for cx, cy, puffs in clusters:
            cx += k * W
            for dx, dy, r in puffs:  # shaded underside
                d.ellipse((cx + dx - r * 1.3, cy + dy - r * 0.55 + 6, cx + dx + r * 1.3, cy + dy + r * 0.75 + 6), fill=(186, 196, 216, 190))
            for dx, dy, r in puffs:  # sunlit tops
                d.ellipse((cx + dx - r * 1.15, cy + dy - r * 0.8, cx + dx + r * 1.15, cy + dy + r * 0.45), fill=(250, 248, 242, 215))
    big = big.filter(ImageFilter.GaussianBlur(3.5))
    save(big.crop((W, 0, 2 * W, H)), "glide_clouds")


# --------------------------------------------------------------------------- distant peaks
def periodic(x, W, terms):
    return sum(a * math.sin(2 * math.pi * k * x / W + p) for a, k, p in terms)


def far():
    W, H = 512, 256
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = im.load()
    rng = random.Random(3)

    def height(x):
        h = 110
        for a, k, p in ((48, 3, 0.4), (30, 5, 1.9), (16, 9, 0.7), (7, 17, 2.2)):
            h += a * (1 - abs(math.sin(math.pi * k * x / W + p))) ** 1.6
        return h + periodic(x, W, ((4, 23, 0.3), (2, 41, 1.0)))

    hs = [height(x) for x in range(W)]
    for x in range(W):
        top = H - hs[x]
        slope = hs[(x + 1) % W] - hs[(x - 1) % W]
        lit = 1.12 if slope > 0 else 0.86
        snowline = H - 150 + 6 * math.sin(2 * math.pi * 7 * x / W)
        for y in range(max(0, int(top)), H):
            depth = (y - top) / max(1, H - top)
            rock = lerp((112, 124, 158), (78, 92, 128), min(1, depth * 1.4))
            if y < snowline and y - top < 26 + 10 * math.sin(x * 0.21):
                rock = (226, 232, 244)
            c = shade(rock, lit)
            c = lerp(c, HAZE, 0.38 + 0.25 * depth)
            n = rng.randint(-4, 4)
            a = 255 if y >= top + 1 else int(255 * (1 - (top - int(top))))
            px[x, y] = (clamp(c[0] + n), clamp(c[1] + n), clamp(c[2] + n), a)
    save(im, "glide_far")


# --------------------------------------------------------------------------- hills
def hills():
    W, H = 512, 256
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = im.load()
    rng = random.Random(11)
    back = [88 + periodic(x, W, ((16, 2, 2.0), (9, 5, 0.3), (4, 13, 1.1))) for x in range(W)]
    front = [58 + periodic(x, W, ((14, 3, 0.5), (8, 7, 1.3), (3, 15, 2.6))) for x in range(W)]
    for layer, cols, tint in ((back, ((84, 128, 78), (62, 104, 66)), 0.35), (front, ((98, 150, 62), (56, 100, 42)), 0.0)):
        for x in range(W):
            top = H - layer[x]
            for y in range(max(0, int(top)), H):
                depth = (y - top) / max(1, layer[x])
                c = lerp(cols[0], cols[1], min(1, depth * 1.6))
                if y - top < 3:
                    c = lerp(c, (150, 190, 96), 0.55)
                c = lerp(c, HAZE, tint)
                n = rng.randint(-5, 5)
                px[x, y] = (clamp(c[0] + n), clamp(c[1] + n), clamp(c[2] + n), 255)
    d = ImageDraw.Draw(im)
    trees = []
    for i in range(26):
        tx = (i * W / 26 + rng.uniform(-8, 8)) % W
        trees.append((tx, rng.uniform(16, 30), i % 3 == 0))
    for tx, th, onBack in trees:
        base = H - (back if onBack else front)[int(tx) % W] + 6
        col = (46, 84, 60) if onBack else (34, 72, 38)
        col = lerp(col, HAZE, 0.3 if onBack else 0.0)
        for k in (-W, 0, W):
            x = tx + k
            d.rectangle((x - 1, base - 4, x + 1, base + 2), fill=(70, 52, 36, 255))
            for j in range(3):
                w = th * (0.42 - j * 0.1)
                y0 = base - 3 - j * th * 0.28
                d.polygon([(x - w, y0), (x + w, y0), (x, y0 - th * 0.5)], fill=col + (255,))
    save(im, "glide_hills")


# --------------------------------------------------------------------------- ground
def ground():
    W, H = 128, 64
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = im.load()
    rng = random.Random(5)
    for x in range(W):
        for y in range(6, H):
            if y < 16:
                c = lerp((86, 146, 54), (52, 104, 38), (y - 6) / 10)
            elif y < 19:
                c = (70, 58, 40)
            else:
                t = (y - 19) / (H - 19)
                c = lerp((150, 116, 74), (106, 80, 52), t)
                if 30 <= y <= 33 or 46 <= y <= 49:
                    c = shade(c, 0.86)  # cart ruts
            n = rng.randint(-7, 7)
            px[x, y] = (clamp(c[0] + n), clamp(c[1] + n), clamp(c[2] + n), 255)
    d = ImageDraw.Draw(im)
    for i in range(46):  # grass blades poking up
        x = rng.uniform(0, W)
        h = rng.uniform(3, 7)
        col = (118, 176, 70, 255) if i % 2 else (74, 132, 48, 255)
        for k in (-W, 0, W):
            d.line([(x + k, 8), (x + k + rng.uniform(-1.5, 1.5), 8 - h)], fill=col, width=1)
    for i in range(22):  # pebbles
        x, y, r = rng.uniform(0, W), rng.uniform(22, 60), rng.uniform(1.2, 2.8)
        col = (176, 160, 136, 255) if i % 2 else (96, 82, 66, 255)
        for k in (-W, 0, W):
            d.ellipse((x + k - r, y - r * 0.7, x + k + r, y + r * 0.7), fill=col)
    save(im, "glide_ground")


# --------------------------------------------------------------------------- stone tower
def tower(horde=False):
    W, H = 128, 1024
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = im.load()
    rng = random.Random(21)
    L, R = 10, 118

    def cyl(x):  # rounded light from the left
        u = (x - L) / (R - L)
        return 0.62 + 0.5 * math.sin(math.pi * min(1, max(0, u * 0.9 + 0.05))) - 0.18 * u

    # body bricks
    rowH, brickW = 22, 27
    for row in range(0, H // rowH + 1):
        y0 = 56 + row * rowH
        off = 0 if row % 2 == 0 else 13
        x = L - off
        while x < R:
            base = 122 + rng.randint(-14, 14)
            tint = (base, base - 4 + rng.randint(-3, 3), base - 10)
            for yy in range(y0, min(H, y0 + rowH)):
                for xx in range(max(L, x), min(R, x + brickW)):
                    edge = xx == x or yy == y0
                    c = (58, 54, 50) if (xx == x or yy == y0 + rowH - 1) else tint
                    if not edge and (yy == y0 + 1):
                        c = shade(c, 1.15)
                    n = rng.randint(-6, 6)
                    f = cyl(xx)
                    px[xx, yy] = (clamp((c[0] + n) * f), clamp((c[1] + n) * f), clamp((c[2] + n) * f), 255)
            x += brickW
    # shadow under the corbel
    for yy in range(56, 70):
        for xx in range(L, R):
            r, g, b, a = px[xx, yy]
            f = 0.55 + 0.45 * (yy - 56) / 14
            px[xx, yy] = (clamp(r * f), clamp(g * f), clamp(b * f), a)
    # corbel band + parapet + merlons
    def block(x0, y0, x1, y1, base):
        for yy in range(y0, y1):
            for xx in range(x0, x1):
                c = base
                if yy == y0 or xx == x0:
                    c = shade(base, 1.2)
                if yy == y1 - 1 or xx == x1 - 1:
                    c = shade(base, 0.55)
                n = rng.randint(-6, 6)
                f = 0.75 + 0.35 * (1 - (xx - 2) / 124)
                px[xx, yy] = (clamp((c[0] + n) * f), clamp((c[1] + n) * f), clamp((c[2] + n) * f), 255)
    for i in range(6):
        block(2 + i * 21, 38, 2 + (i + 1) * 21, 56, (118, 112, 104))
    for i in range(4):
        block(2 + i * 31, 26, 2 + (i + 1) * 31, 38, (132, 126, 118))
    for x0 in (2, 36, 70, 104):
        block(x0, 4, x0 + 22, 26, (138, 132, 124))
    d = ImageDraw.Draw(im)
    if horde:
        horde_trim(im, d, rng)
        im = im.transpose(Image.FLIP_TOP_BOTTOM)  # hangs from the sky, battlements facing the gap
        horde_banner(im)
        save(im, "glide_tower_horde")
        return
    # banner: deep blue with gold trim and a gold sun-wing emblem
    d.polygon([(46, 58), (82, 58), (82, 150), (64, 138), (46, 150)], fill=(38, 62, 138, 255))
    d.line([(46, 58), (46, 150), (64, 138), (82, 150), (82, 58)], fill=(214, 176, 66, 255), width=2)
    d.rectangle((44, 56, 84, 60), fill=(214, 176, 66, 255))
    d.ellipse((57, 82, 71, 96), fill=(226, 190, 80, 255))
    d.polygon([(64, 98), (50, 88), (55, 104)], fill=(226, 190, 80, 255))
    d.polygon([(64, 98), (78, 88), (73, 104)], fill=(226, 190, 80, 255))
    for i in range(6):  # banner folds
        x = 50 + i * 5
        d.line([(x, 62), (x, 140)], fill=(28, 48, 112, 255), width=1)
    # arrow slits
    for y in range(240, H - 40, 190):
        d.rectangle((60, y - 2, 68, y + 30), fill=(150, 142, 130, 255))
        d.rectangle((62, y, 66, y + 26), fill=(22, 18, 16, 255))
        d.rectangle((58, y + 30, 70, y + 33), fill=(160, 152, 140, 255))
    save(im, "glide_tower")


# Horde dressing for the hanging tower: blood-red war banner with black iron trim (the
# emblem is the game's own Horde crest, laid over it in Glide.lua), iron-banded corbel,
# black spikes jutting from the battlements, and a red war-paint stripe down the stone.
def horde_trim(im, d, rng):
    """Iron dressing drawn on the upright tower, before it is flipped."""
    IRON, IRON_HI = (34, 30, 30, 255), (92, 86, 84, 255)
    d.rectangle((2, 44, 125, 50), fill=IRON)  # iron band riveted round the corbel
    for x in range(8, 124, 14):
        d.ellipse((x - 2, 45, x + 2, 49), fill=IRON_HI)
    for y in (10, 30):  # spikes jutting sideways from the parapet
        d.polygon([(2, y), (2, y + 8), (-1, y + 4)], fill=IRON)
        d.polygon([(125, y), (125, y + 8), (128, y + 4)], fill=IRON)
    for x0 in (2, 36, 70, 104):  # a spike on each merlon (points at the gap once flipped)
        cx = x0 + 11
        d.polygon([(cx - 4, 6), (cx + 4, 6), (cx, 0)], fill=IRON)
        d.line([(cx - 1, 5), (cx, 1)], fill=IRON_HI, width=1)
    for y in range(160, 1024, 150):  # riveted iron straps up the stone
        d.rectangle((10, y, 117, y + 5), fill=IRON)
        for x in range(16, 116, 18):
            d.ellipse((x - 2, y + 1, x + 2, y + 4), fill=IRON_HI)


def horde_banner(im):
    """Blood-red war banner hanging DOWN from an iron bar (drawn after the flip). The crest
    itself is the game's own Horde emblem, laid over the banner in Glide.lua."""
    d = ImageDraw.Draw(im)
    RED, DARK, IRON, IRON_HI = (150, 22, 16, 255), (96, 12, 8, 255), (34, 30, 30, 255), (92, 86, 84, 255)
    top, bot = 1024 - 176, 1024 - 64   # bar above, swallowtail just above the iron corbel band
    d.polygon([(44, top), (84, top), (84, bot), (64, bot - 14), (44, bot)], fill=RED)
    for i in range(7):
        x = 48 + i * 5
        d.line([(x, top + 4), (x, bot - 18)], fill=DARK, width=1)
    d.line([(44, top), (44, bot), (64, bot - 14), (84, bot), (84, top)], fill=IRON, width=3)
    d.rectangle((40, top - 4, 88, top + 3), fill=IRON)
    for x in (42, 86):
        d.ellipse((x - 3, top - 4, x + 3, top + 3), fill=IRON_HI)


# --------------------------------------------------------------------------- hanging crag
def crag():
    W, H = 128, 1024
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = im.load()
    rng = random.Random(33)
    solid = H - 14  # flat underside; stalactites hang below it

    def edge(y, p):
        return 3.5 + 2.5 * math.sin(y * 0.031 + p) + 1.5 * math.sin(y * 0.11 + 2 * p)

    for y in range(H):
        l = 6 + edge(y, 0.0)
        r = 122 - edge(y, 1.7)
        if y > solid - 18:  # underside narrows a little
            k = (y - (solid - 18)) / 18
            l, r = l + 8 * k * k, r - 8 * k * k
        if y > solid:
            continue
        band = 0.5 + 0.5 * math.sin(y * 0.09 + math.sin(y * 0.013) * 3)
        base = lerp((122, 104, 86), (98, 86, 76), band)
        for x in range(int(l), int(math.ceil(r))):
            u = (x - l) / max(1, r - l)
            f = 1.12 - 0.5 * u
            if x - l < 2:
                f = 1.3
            if r - x < 2:
                f = 0.5
            c = base
            if y > solid - 26:
                f *= 0.6 + 0.4 * (solid - y) / 26  # underside in shadow
            n = rng.randint(-10, 10)
            a = 255
            if x == int(l):
                a = int(255 * (1 - (l - int(l))))
            px[x, y] = (clamp((c[0] + n) * f), clamp((c[1] + n) * f), clamp((c[2] + n) * f), a)
    d = ImageDraw.Draw(im)
    for i in range(70):  # cracks
        x, y = rng.uniform(16, 112), rng.uniform(0, solid - 30)
        d.line([(x, y), (x + rng.uniform(-10, 10), y + rng.uniform(6, 18))], fill=(66, 56, 50, 255), width=1)
    for i in range(40):  # lichen
        x, y = rng.uniform(14, 60), rng.uniform(0, solid - 40)
        d.ellipse((x, y, x + rng.uniform(2, 5), y + rng.uniform(2, 4)), fill=(112, 136, 78, 255))
    for x0 in (20, 34, 52, 70, 88, 102):  # stalactites
        w = rng.uniform(5, 8)
        h = rng.uniform(8, 13)
        d.polygon([(x0 - w, solid - 1), (x0 + w, solid - 1), (x0 + 1, solid + h)], fill=(70, 60, 54, 255))
        d.line([(x0 - w + 1, solid), (x0, solid + h - 2)], fill=(104, 92, 82, 255), width=1)
    save(im, "glide_crag")


# --------------------------------------------------------------------------- gryphon
S, PAD = 256, 32  # drawing cell; padded so rotated wings never clip
BODY = (212, 160, 78)
BODY_DARK = (164, 112, 52)
WHITE = (240, 236, 224)
WING = (150, 98, 52)
WING_LIGHT = (196, 150, 92)
BEAK = (242, 184, 44)
OUTLINE = (44, 28, 18)

WINGS = {
    "up": [(134, 102), (126, 52), (108, 10), (84, 4), (70, 22), (74, 48), (88, 76), (104, 100)],
    "mid": [(136, 100), (100, 72), (54, 60), (18, 66), (30, 82), (62, 96), (96, 108), (120, 112)],
    "down": [(136, 104), (112, 126), (88, 168), (70, 206), (96, 200), (116, 170), (134, 132)],
    "fold": [(144, 98), (100, 92), (62, 100), (50, 112), (84, 118), (132, 116)],
}


def gryphon_cell(pose):
    im = Image.new("RGBA", (S + 2 * PAD, S + 2 * PAD), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)

    def P(pts):
        return [(x + PAD, y + PAD) for x, y in pts]

    def E(x0, y0, x1, y1):
        return (x0 + PAD, y0 + PAD, x1 + PAD, y1 + PAD)

    wing = WINGS[pose]
    if pose == "up":  # far wing peeks out behind the body
        far = [(x + 14, y + 10) for x, y in wing]
        d.polygon(P(far), fill=shade(WING, 0.62) + (255,))
    # tail with a dark tuft
    d.line(P([(76, 132), (52, 124), (28, 112)]), fill=BODY + (255,), width=10, joint="curve")
    d.ellipse(E(10, 100, 34, 122), fill=BODY_DARK + (255,))
    # hind legs trailing back
    d.polygon(P([(84, 136), (100, 150), (70, 172), (52, 170)]), fill=BODY_DARK + (255,))
    d.polygon(P([(96, 140), (114, 150), (86, 176), (68, 176)]), fill=BODY + (255,))
    # lion body
    d.ellipse(E(64, 100, 178, 162), fill=BODY + (255,))
    d.ellipse(E(84, 132, 170, 162), fill=shade(BODY, 1.1) + (255,))
    # saddle blanket, blue with gold trim
    d.polygon(P([(104, 100), (146, 98), (150, 120), (108, 124)]), fill=(40, 66, 146, 255))
    d.line(P([(108, 124), (150, 120)]), fill=(222, 182, 70, 255), width=4)
    # feathered chest + head
    d.ellipse(E(140, 80, 200, 160), fill=WHITE + (255,))
    d.polygon(P([(170, 66), (150, 50), (176, 58)]), fill=WHITE + (255,))  # ear tufts
    d.polygon(P([(178, 62), (164, 40), (186, 56)]), fill=shade(WHITE, 0.9) + (255,))
    d.ellipse(E(166, 54, 222, 108), fill=WHITE + (255,))
    for i in range(4):  # chest feather scallops
        d.arc(E(150 + i * 6, 112 + i * 9, 176 + i * 6, 130 + i * 9), 20, 160, fill=shade(WHITE, 0.78) + (255,), width=3)
    # beak
    d.polygon(P([(214, 70), (246, 84), (240, 96), (218, 96)]), fill=BEAK + (255,))
    d.polygon(P([(240, 88), (246, 84), (244, 100)]), fill=shade(BEAK, 0.7) + (255,))
    d.line(P([(218, 88), (240, 90)]), fill=shade(BEAK, 0.6) + (255,), width=2)
    # eye
    if pose == "fold":
        d.line(P([(196, 74), (208, 78)]), fill=OUTLINE + (255,), width=4)
    else:
        d.ellipse(E(198, 70, 210, 82), fill=(24, 16, 12, 255))
        d.ellipse(E(203, 72, 207, 76), fill=(255, 255, 255, 255))
        d.line(P([(194, 66), (212, 70)]), fill=shade(WHITE, 0.6) + (255,), width=3)  # brow
    # talons tucked under the chest
    d.polygon(P([(160, 152), (176, 158), (172, 172), (158, 166)]), fill=BEAK + (255,))
    # near wing on top
    d.polygon(P(wing), fill=WING + (255,))
    sx, sy = wing[0]
    for vx, vy in wing[2:-1]:  # feather lines
        d.line(P([(sx, sy), (vx, vy)]), fill=shade(WING, 0.7) + (255,), width=3)
    cov = [(sx + (x - sx) * 0.42, sy + (y - sy) * 0.42) for x, y in wing]  # light coverts near the shoulder
    d.polygon(P(cov), fill=WING_LIGHT + (255,))

    # dark cartoon outline from the alpha mask
    alpha = im.getchannel("A")
    grown = alpha.filter(ImageFilter.MaxFilter(11))
    out = Image.new("RGBA", im.size, OUTLINE + (0,))
    out.putalpha(grown)
    out.alpha_composite(im)
    return out


def gryphon():
    sheet = Image.new("RGBA", (512, 256), (0, 0, 0, 0))
    for row, pose in enumerate(("up", "mid", "down", "fold")):
        cell = gryphon_cell(pose)
        for col, ang in enumerate(ANGLES):
            r = cell.rotate(ang, resample=Image.BICUBIC, center=(PAD + 128, PAD + 118))
            r = r.resize((64, 64), Image.LANCZOS)
            sheet.alpha_composite(r, (col * 64, row * 64))
    save(sheet, "glide_gryphon")


# --------------------------------------------------------------------------- medal
def medal():
    B = 512
    im = Image.new("RGBA", (B, B), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    for side in (-1, 1):  # wings, three feather tiers
        for i in range(5):
            ang = math.radians(200 - i * 22) if side < 0 else math.radians(-20 + i * 22)
            L = 220 - i * 20
            x0, y0 = 256 + side * 70, 250
            x1, y1 = x0 + math.cos(ang) * L, y0 - math.sin(ang) * L * 0.75
            w = 34
            nx, ny = -math.sin(ang) * w, -math.cos(ang) * w * 0.75
            g = 150 + i * 18
            d.polygon([(x0 + nx, y0 + ny), (x1, y1), (x0 - nx, y0 - ny)], fill=(g, g, g, 255), outline=(70, 70, 70, 255))
    d.ellipse((136, 120, 376, 360), fill=(90, 90, 90, 255))
    d.ellipse((150, 134, 362, 346), fill=(235, 235, 235, 255))
    d.ellipse((176, 160, 336, 320), fill=(185, 185, 185, 255))
    pts = []  # five-point star
    for i in range(10):
        a = math.radians(90 + i * 36)
        r = 64 if i % 2 == 0 else 27
        pts.append((256 + math.cos(a) * r, 240 - math.sin(a) * r))
    d.polygon(pts, fill=(255, 255, 255, 255))
    d.arc((168, 152, 344, 328), 200, 320, fill=(255, 255, 255, 255), width=8)
    im = im.resize((128, 128), Image.LANCZOS)
    save(im, "glide_medal")


if __name__ == "__main__":
    sky(); clouds(); far(); hills(); ground(); tower(); tower(horde=True); gryphon(); medal()
