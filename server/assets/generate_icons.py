#!/usr/bin/env python3
"""Regenerates the tray icons in this folder. Standard library only.

    python3 server/assets/generate_icons.py

Writes:
  tray-color-64.png     Windows notification area icon: the brand tile (blue gradient) with the house mark.
  tray-template-44.png  macOS menu bar template image: black house mark on transparent. macOS recolours it
                        for light and dark menu bars, and draws it at 22 points (44 pixels at 2x).

The mark is the same house, door and antenna dot as `web/src/art/Logo.tsx`, in the same 32 unit space.
"""
import math
import os
import struct
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
SS = 6  # supersampling per axis

# Brand colours from web/src/design/tokens.css (--accent, --accent-2) and Logo.tsx (#1D4ED8 start).
BLUE_DEEP = (0x1D, 0x4E, 0xD8)
BLUE = (0x25, 0x63, 0xEB)
SKY = (0x38, 0xBD, 0xF8)

HOUSE = [(9.5, 16.4), (16.0, 10.6), (22.5, 16.4), (22.5, 22.2), (20.7, 24.0), (11.3, 24.0), (9.5, 22.2)]
DOOR = (13.5, 16.4, 18.5, 24.0, 2.5)  # x0, y0, x1, y1, corner radius
DOT = (16.0, 7.3, 1.45)


def seg_dist(px, py, ax, ay, bx, by):
    dx, dy = bx - ax, by - ay
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - (ax + t * dx), py - (ay + t * dy))


def in_poly(px, py, poly):
    inside = False
    n = len(poly)
    for i in range(n):
        ax, ay = poly[i]
        bx, by = poly[(i + 1) % n]
        if (ay > py) != (by > py) and px < (bx - ax) * (py - ay) / (by - ay) + ax:
            inside = not inside
    return inside


def stroke_dist(px, py, poly):
    n = len(poly)
    return min(seg_dist(px, py, *poly[i], *poly[(i + 1) % n]) for i in range(n))


def in_round_rect(px, py, x0, y0, x1, y1, r):
    cx = min(max(px, x0 + r), x1 - r)
    cy = min(max(py, y0 + r), y1 - r)
    return math.hypot(px - cx, py - cy) <= r


def lerp(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def color_sample(x, y):
    """Returns (r, g, b, a) for one point of the colour icon, in 32 unit space."""
    if not in_round_rect(x, y, 2, 2, 30, 30, 9):
        return (0, 0, 0, 0)
    # Gradient along the bottom-left to top-right diagonal.
    t = max(0.0, min(1.0, ((x - 4) - (y - 28)) / 48.0))
    base = lerp(BLUE_DEEP, BLUE, t / 0.55) if t < 0.55 else lerp(BLUE, SKY, (t - 0.55) / 0.45)
    r, g, b, a = base[0], base[1], base[2], 1.0
    white_a = 0.0
    if in_poly(x, y, HOUSE):
        white_a = 0.18
    if stroke_dist(x, y, HOUSE) <= 0.95:
        white_a = 1.0
    if in_round_rect(x, y, *DOOR):
        white_a = 0.96
    if math.hypot(x - DOT[0], y - DOT[1]) <= DOT[2]:
        white_a = 0.92
    r = r + (255 - r) * white_a
    g = g + (255 - g) * white_a
    b = b + (255 - b) * white_a
    return (r, g, b, a)


def template_sample(x, y):
    """Black mark for the menu bar. Heavier strokes so it stays legible at 22 points."""
    on = False
    if stroke_dist(x, y, HOUSE) <= 1.25:
        on = True
    if in_round_rect(x, y, 13.2, 16.4, 18.8, 24.0, 2.8):
        on = True
    if math.hypot(x - DOT[0], y - DOT[1]) <= 1.7:
        on = True
    return (0, 0, 0, 1.0 if on else 0.0)


def render(size, sample, view):
    """Renders `view` = (x0, y0, span) of the 32 unit space into a size x size RGBA image."""
    vx, vy, span = view
    scale = span / size
    rows = []
    for j in range(size):
        row = bytearray()
        for i in range(size):
            acc = [0.0, 0.0, 0.0, 0.0]
            for sj in range(SS):
                for si in range(SS):
                    x = vx + (i + (si + 0.5) / SS) * scale
                    y = vy + (j + (sj + 0.5) / SS) * scale
                    r, g, b, a = sample(x, y)
                    acc[0] += r * a
                    acc[1] += g * a
                    acc[2] += b * a
                    acc[3] += a
            n = SS * SS
            alpha = acc[3] / n
            if acc[3] > 0:
                row += bytes([round(acc[0] / acc[3]), round(acc[1] / acc[3]), round(acc[2] / acc[3]), round(255 * alpha)])
            else:
                row += bytes([0, 0, 0, 0])
        rows.append(bytes(row))
    return rows


def write_png(path, size, rows):
    raw = b"".join(b"\x00" + row for row in rows)

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as handle:
        handle.write(png)


if __name__ == "__main__":
    write_png(os.path.join(HERE, "tray-color-64.png"), 64, render(64, color_sample, (0, 0, 32)))
    # Crop to the mark: x 6..26, y 5..25 centred, 20 units across.
    write_png(os.path.join(HERE, "tray-template-44.png"), 44, render(44, template_sample, (5.5, 4.0, 21.0)))
    print("wrote tray-color-64.png and tray-template-44.png")
