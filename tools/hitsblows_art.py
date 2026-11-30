"""Draws the original art for Hits and Blows (Media/hitsblows_*.tga). Needs Pillow.

Every gem has its own colour AND its own cut, so the game is playable without
telling colours apart (the order must match GEMS in HitsAndBlows.lua):
  hitsblows_gem1   ruby       red     round brilliant (16 sides)
  hitsblows_gem2   sapphire   blue    square (princess cut)
  hitsblows_gem3   emerald    green   emerald cut (rectangle with clipped corners)
  hitsblows_gem4   topaz      yellow  triangle (trillion)
  hitsblows_gem5   amethyst   purple  diamond / rhombus
  hitsblows_gem6   moonstone  white   hexagon
  hitsblows_gem7   fire opal  orange  pear / teardrop (Hard mode only)
  hitsblows_socket   64x64  dark recessed setting with a gold rim
  hitsblows_hit      32x32  solid gold peg (right gem, right spot)
  hitsblows_blow     32x32  silver ring peg (right gem, wrong spot)
Run: python tools/hitsblows_art.py
"""
import os, math
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Media")
SS = 4  # supersampling factor
LIGHT = (-0.55, -0.83)  # light from the top left (image y points down)


def save(im, name):
    assert im.mode == "RGBA"
    im.save(os.path.join(OUT, name + ".tga"))
    print(name, im.size)


def clamp(v):
    return max(0, min(255, int(round(v))))


def shade(c, f):
    return (clamp(c[0] * f), clamp(c[1] * f), clamp(c[2] * f))


def mix(a, b, t):
    return tuple(clamp(a[i] + (b[i] - a[i]) * t) for i in range(3))


def regular(n, r, rot=0.0, sx=1.0, sy=1.0):
    return [(math.cos(rot + i * 2 * math.pi / n) * r * sx, math.sin(rot + i * 2 * math.pi / n) * r * sy) for i in range(n)]


def outline_for(cut):
    if cut == "round":
        return regular(16, 1.0, math.pi / 16)
    if cut == "square":
        return [(-0.82, -0.82), (0.82, -0.82), (0.82, 0.82), (-0.82, 0.82)]
    if cut == "emerald":
        w, h, k = 0.7, 0.92, 0.26
        return [(-w + k, -h), (w - k, -h), (w, -h + k), (w, h - k), (w - k, h), (-w + k, h), (-w, h - k), (-w, -h + k)]
    if cut == "triangle":
        return [(math.cos(a) * 1.16, math.sin(a) * 1.16 + 0.2) for a in (-math.pi / 2, math.pi / 6, 5 * math.pi / 6)]
    if cut == "rhombus":
        return [(0, -1.0), (0.74, 0), (0, 1.0), (-0.74, 0)]
    if cut == "hexagon":
        return regular(6, 0.95, 0)
    if cut == "pear":
        pts = []
        for i in range(24):  # round bottom, pointed top
            t = i / 24 * 2 * math.pi
            x = math.sin(t) * 0.72
            y = -math.cos(t)
            if y < 0:  # upper half narrows to a point
                x *= (1 + y) ** 0.8
            pts.append((x, y * 0.98 + 0.06))
        return pts
    raise ValueError(cut)


GEMS = [
    ("gem1", "round", (210, 28, 44)),
    ("gem2", "square", (36, 88, 222)),
    ("gem3", "emerald", (30, 168, 72)),
    ("gem4", "triangle", (240, 196, 36)),
    ("gem5", "rhombus", (150, 64, 210)),
    ("gem6", "hexagon", (222, 228, 236)),
    ("gem7", "pear", (244, 120, 24)),
]


def gem(name, cut, base, size=64):
    S = size * SS
    c = S / 2
    R = S * 0.44
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    # soft drop shadow
    sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out = [(c + x * R, c + y * R) for x, y in outline_for(cut)]
    ImageDraw.Draw(sh).polygon([(x + S * 0.03, y + S * 0.045) for x, y in out], fill=(0, 0, 0, 150))
    sh = sh.filter(ImageFilter.GaussianBlur(S * 0.03))
    im.alpha_composite(sh)
    d = ImageDraw.Draw(im)
    inner = [(c + x * R * 0.52, c + y * R * 0.52 - S * 0.02) for x, y in outline_for(cut)]
    n = len(out)
    # crown facets: one quad per outer edge, lit by its outward direction
    for i in range(n):
        j = (i + 1) % n
        mx, my = (out[i][0] + out[j][0]) / 2 - c, (out[i][1] + out[j][1]) / 2 - c
        ln = math.hypot(mx, my) or 1
        dot = (mx * LIGHT[0] + my * LIGHT[1]) / ln
        f = 0.82 + 0.38 * dot
        col = shade(base, f) if f <= 1 else mix(base, (255, 255, 255), (f - 1) * 0.9)
        d.polygon([out[i], out[j], inner[j], inner[i]], fill=col + (255,))
        # split each crown facet with a darker star facet for sparkle
        mid_o = ((out[i][0] + out[j][0]) / 2, (out[i][1] + out[j][1]) / 2)
        col2 = shade(col, 0.86)
        d.polygon([out[i], mid_o, inner[i]], fill=col2 + (255,))
    # table
    d.polygon(inner, fill=mix(base, (255, 255, 255), 0.22) + (255,))
    # table gradient: lighter at the top left
    tg = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    tm = Image.new("L", (S, S), 0)
    ImageDraw.Draw(tm).polygon(inner, fill=255)
    tgd = ImageDraw.Draw(tg)
    for k in range(24):
        a = int(70 * (1 - k / 24))
        r = R * 0.6 * (1 - k / 30)
        tgd.ellipse((c - R * 0.35 - r, c - R * 0.42 - r, c - R * 0.35 + r, c - R * 0.42 + r), fill=(255, 255, 255, a // 6))
    im.paste(Image.alpha_composite(im, tg), (0, 0), tm)
    d = ImageDraw.Draw(im)
    # facet edges
    edge = shade(base, 0.45) + (255,)
    for i in range(n):
        d.line([out[i], inner[i]], fill=edge, width=SS)
    d.polygon(inner, outline=shade(base, 0.6) + (255,), width=SS)
    d.polygon(out, outline=shade(base, 0.32) + (255,), width=int(SS * 1.6))
    # glint
    gx, gy = c - R * 0.28, c - R * 0.36
    for rr, a in ((S * 0.07, 255), (S * 0.035, 255)):
        d.polygon([(gx, gy - rr), (gx + rr * 0.22, gy - rr * 0.22), (gx + rr, gy), (gx + rr * 0.22, gy + rr * 0.22),
                   (gx, gy + rr), (gx - rr * 0.22, gy + rr * 0.22), (gx - rr, gy), (gx - rr * 0.22, gy - rr * 0.22)],
                  fill=(255, 255, 255, a))
    im = im.resize((size, size), Image.LANCZOS)
    save(im, "hitsblows_" + name)


def socket(size=64):
    S = size * SS
    c = S / 2
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    R = S * 0.47
    d.ellipse((c - R, c - R, c + R, c + R), fill=(58, 40, 20, 255))
    # gold rim, lighter on the top left
    for k in range(int(S * 0.06)):
        r = R - k
        t = k / (S * 0.06)
        d.arc((c - r, c - r, c + r, c + r), 180, 300, fill=mix((240, 200, 120), (150, 110, 50), t) + (255,), width=2)
        d.arc((c - r, c - r, c + r, c + r), 300, 540, fill=mix((150, 110, 50), (90, 62, 26), t) + (255,), width=2)
    # recessed well: darker toward the top left (inner shadow)
    Rw = R * 0.84
    for k in range(40):
        t = k / 40
        r = Rw * (1 - t * 0.9)
        off = (1 - t) * Rw * 0.06
        col = mix((10, 8, 6), (38, 30, 22), t)
        d.ellipse((c - r + off, c - r + off, c + r + off, c + r + off), fill=col + (255,))
    im = im.resize((size, size), Image.LANCZOS)
    save(im, "hitsblows_socket")


def peg(name, ring, size=32):
    S = size * SS
    c = S / 2
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    R = S * 0.44
    if ring:  # silver ring: hollow middle
        for k in range(30):
            t = k / 30
            r = R * (1 - t * 0.04)
            d.ellipse((c - r, c - r, c + r, c + r), fill=mix((250, 252, 255), (150, 156, 168), t) + (255,))
        d.ellipse((c - R, c - R, c + R, c + R), outline=(60, 62, 70, 255), width=SS)
        ri = R * 0.48
        d.ellipse((c - ri, c - ri, c + ri, c + ri), fill=(0, 0, 0, 0), outline=(70, 72, 82, 255), width=SS)
    else:  # solid gold ball with a shine
        for k in range(40):
            t = k / 40
            r = R * (1 - t)
            ox, oy = -t * R * 0.3, -t * R * 0.35
            d.ellipse((c - r + ox, c - r + oy, c + r + ox, c + r + oy), fill=mix((150, 92, 10), (255, 236, 150), t ** 0.8) + (255,))
        d.ellipse((c - R, c - R, c + R, c + R), outline=(90, 52, 6, 255), width=SS)
        rs = R * 0.16
        sx, sy = c - R * 0.36, c - R * 0.4
        d.ellipse((sx - rs, sy - rs, sx + rs, sy + rs), fill=(255, 255, 240, 255))
    im = im.resize((size, size), Image.LANCZOS)
    save(im, "hitsblows_" + name)


if __name__ == "__main__":
    for nm, cut, col in GEMS:
        gem(nm, cut, col)
    socket()
    peg("hit", False)
    peg("blow", True)
