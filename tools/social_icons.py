"""Generates the header link icons (Media/twitch.tga, Media/x.tga) with the stdlib only.

Simple original glyphs: a purple chat bubble and a white X on a black rounded square.
64x64, 32-bit TGA with alpha, 4x4 supersampled for smooth edges.
Run: python -I tools/social_icons.py
"""
import os, struct

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Media")
N, SS = 64, 4


def rounded_rect(x, y, x0, y0, x1, y1, r):
    cx = min(max(x, x0 + r), x1 - r)
    cy = min(max(y, y0 + r), y1 - r)
    return x0 <= x <= x1 and y0 <= y <= y1 and (x - cx) ** 2 + (y - cy) ** 2 <= r * r


def triangle(x, y, a, b, c):
    def s(p, q, r):
        return (p[0] - r[0]) * (q[1] - r[1]) - (q[0] - r[0]) * (p[1] - r[1])
    d1, d2, d3 = s((x, y), a, b), s((x, y), b, c), s((x, y), c, a)
    neg = d1 < 0 or d2 < 0 or d3 < 0
    pos = d1 > 0 or d2 > 0 or d3 > 0
    return not (neg and pos)


def segment(x, y, ax, ay, bx, by, w):
    dx, dy = bx - ax, by - ay
    t = max(0.0, min(1.0, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)))
    px, py = ax + t * dx, ay + t * dy
    return (x - px) ** 2 + (y - py) ** 2 <= (w / 2) ** 2


def render(shade):
    """shade(x, y) -> (r, g, b) or None, coordinates in 0..64 with y down."""
    rows = []
    for py in range(N):
        row = []
        for px in range(N):
            acc = [0, 0, 0, 0]
            for sy in range(SS):
                for sx in range(SS):
                    c = shade(px + (sx + 0.5) / SS, py + (sy + 0.5) / SS)
                    if c:
                        acc[0] += c[0]; acc[1] += c[1]; acc[2] += c[2]; acc[3] += 1
            n = acc[3]
            if n:
                row.append((acc[0] // n, acc[1] // n, acc[2] // n, round(255 * n / (SS * SS))))
            else:
                row.append((0, 0, 0, 0))
        rows.append(row)
    return rows


def save_tga(rows, name):
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, N, N, 32, 0x28)  # top-left origin, 8-bit alpha
    data = bytearray(header)
    for row in rows:
        for r, g, b, a in row:
            data += bytes((b, g, r, a))
    with open(os.path.join(OUT, name), "wb") as f:
        f.write(data)


PURPLE, WHITE, BLACK = (145, 70, 255), (255, 255, 255), (0, 0, 0)


def twitch(x, y):
    eye = (25 <= x <= 30 or 36 <= x <= 41) and 17 <= y <= 31
    if eye and rounded_rect(x, y, 6, 6, 58, 46, 10):
        return WHITE
    if rounded_rect(x, y, 6, 6, 58, 46, 10) or triangle(x, y, (14, 40), (32, 44), (14, 59)):
        return PURPLE
    return None


def xmark(x, y):
    if not rounded_rect(x, y, 3, 3, 61, 61, 12):
        return None
    if segment(x, y, 19, 19, 45, 45, 7) or segment(x, y, 45, 19, 19, 45, 7):
        return WHITE
    return BLACK


save_tga(render(twitch), "twitch.tga")
save_tga(render(xmark), "x.tga")
print("ok")
