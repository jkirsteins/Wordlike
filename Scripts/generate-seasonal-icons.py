#!/usr/bin/env python3
"""Generate seasonal app icon variants from the base Wordlike icon.

The base icon is a flat green background with a white glyph. The glyph is
extracted as an alpha mask and composited over themed backgrounds.

Usage: python3 Scripts/generate-seasonal-icons.py [output_dir]
Without output_dir, writes into the AppIcon-<Name>.appiconset folders.
"""

import math
import random
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "Shared" / "Media.xcassets"
BASE_ICON = ASSETS / "AppIcon.appiconset" / "AppIcon-1024.png"

SIZE = 1024
SS = 2  # supersampling factor for drawn shapes
S = SIZE * SS

BASE_GREEN_RED = 101
MAX_BYTES = 500 * 1024  # pre-commit check-added-large-files limit


def glyph_mask():
    red = Image.open(BASE_ICON).convert("RGB").split()[0]
    scale = 255 / (255 - BASE_GREEN_RED)
    return red.point(lambda v: max(0, min(255, round((v - BASE_GREEN_RED) * scale))))


def keepout(mask, grow):
    """Mask of the glyph grown by `grow` px (at SIZE scale), upscaled to S."""
    m = mask.filter(ImageFilter.MaxFilter(grow * 2 + 1)) if grow else mask
    return m.resize((S, S), Image.NEAREST)


def vertical_gradient(top, bottom):
    img = Image.new("RGB", (1, S))
    for y in range(S):
        t = y / (S - 1)
        img.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return img.resize((S, S))


def radial_glow(img, center, radius, color, strength):
    glow = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(glow)
    cx, cy = center
    d.ellipse((cx - radius, cy - radius, cx + radius, cy + radius), fill=round(255 * strength))
    glow = glow.filter(ImageFilter.GaussianBlur(radius / 2))
    img.paste(Image.new("RGB", (S, S), color), (0, 0), glow)


def snowflake(draw, cx, cy, r, color, width, rotation=0.0):
    for i in range(6):
        a = rotation + i * math.pi / 3
        ex, ey = cx + r * math.cos(a), cy + r * math.sin(a)
        draw.line((cx, cy, ex, ey), fill=color, width=width)
        for frac, blen in ((0.45, 0.32), (0.72, 0.24)):
            bx, by = cx + r * frac * math.cos(a), cy + r * frac * math.sin(a)
            for side in (-1, 1):
                ba = a + side * math.pi / 4
                draw.line(
                    (bx, by, bx + r * blen * math.cos(ba), by + r * blen * math.sin(ba)),
                    fill=color,
                    width=width,
                )
        tip = width * 0.6
        draw.ellipse((ex - tip, ey - tip, ex + tip, ey + tip), fill=color)
    draw.ellipse((cx - width, cy - width, cx + width, cy + width), fill=color)


def frost_branch(draw, x0, y0, angle, length, color, width, depth=2):
    """A fern-like frost branch, as seen in corner frost decorations."""
    x1, y1 = x0 + length * math.cos(angle), y0 + length * math.sin(angle)
    draw.line((x0, y0, x1, y1), fill=color, width=width)
    if depth == 0:
        return
    steps = 5 if depth > 1 else 6
    for i in range(1, steps):
        t = i / steps
        bx, by = x0 + (x1 - x0) * t, y0 + (y1 - y0) * t
        blen = length * 0.42 * (1 - t * 0.75)
        for side in (-1, 1):
            frost_branch(draw, bx, by, angle + side * math.pi / 3.2, blen, color, max(2, width - 4), depth - 1)


def corner_frost(draw, color):
    w = 7 * SS
    inset = 45 * SS
    corners = (
        (inset, inset, 0),
        (S - inset, inset, math.pi / 2),
        (S - inset, S - inset, math.pi),
        (inset, S - inset, 3 * math.pi / 2),
    )
    for cx, cy, base in corners:
        for spread in (0.2, 0.8):
            a = base + spread * math.pi / 2
            frost_branch(draw, cx * 1.0, cy * 1.0, a, 190 * SS, color, w)
        frost_branch(draw, cx * 1.0, cy * 1.0, base + math.pi / 4, 150 * SS, color, w, depth=1)


def scatter(rng, count, blocked, min_r, max_r, margin, spacing=1.0):
    """Random non-overlapping circles that avoid `blocked` (an L mask at S)."""
    placed = []
    attempts = 0
    while len(placed) < count and attempts < count * 400:
        attempts += 1
        r = rng.uniform(min_r, max_r)
        x, y = rng.uniform(margin, S - margin), rng.uniform(margin, S - margin)
        if any(blocked.getpixel((int(x + dx * r), int(y + dy * r))) > 0
               for dx, dy in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1),
                              (0.7, 0.7), (-0.7, 0.7), (0.7, -0.7), (-0.7, -0.7))
               if 0 <= x + dx * r < S and 0 <= y + dy * r < S):
            continue
        if any(math.hypot(x - px, y - py) < (r + pr) * spacing for px, py, pr in placed):
            continue
        placed.append((x, y, r))
    return placed


def finish(background, mask, glyph_color=(255, 255, 255), shadow=None):
    img = background.resize((SIZE, SIZE), Image.LANCZOS)
    if shadow:
        offset, blur, opacity = shadow
        sh = ImageChops.offset(mask, 0, offset).filter(ImageFilter.GaussianBlur(blur))
        sh = sh.point(lambda v: round(v * opacity))
        img.paste(Image.new("RGB", (SIZE, SIZE), (0, 0, 0)), (0, 0), sh)
    img.paste(Image.new("RGB", (SIZE, SIZE), glyph_color), (0, 0), mask)
    return img


def winter_scene(mask, extra_blocked=None):
    rng = random.Random(7)
    bg = vertical_gradient((30, 44, 120), (16, 24, 74))
    radial_glow(bg, (S * 0.5, S * 0.45), S * 0.45, (52, 72, 160), 0.55)
    d = ImageDraw.Draw(bg)
    corner_frost(d, (255, 255, 255))

    blocked = keepout(mask, 26)
    corner_block = Image.new("L", (S, S), 0)
    cb = ImageDraw.Draw(corner_block)
    for cx, cy in ((0, 0), (S, 0), (0, S), (S, S)):
        cb.ellipse((cx - 300 * SS, cy - 300 * SS, cx + 300 * SS, cy + 300 * SS), fill=255)
    blocked = ImageChops.lighter(blocked, corner_block)
    if extra_blocked:
        blocked = ImageChops.lighter(blocked, extra_blocked)

    for x, y, r in scatter(rng, 26, blocked, 20 * SS, 40 * SS, 40 * SS, spacing=1.6):
        shade = rng.choice(((255, 255, 255), (214, 226, 255), (184, 202, 250)))
        snowflake(d, x, y, r, shade, max(3, round(r / 7)), rng.uniform(0, math.pi))
    for x, y, r in scatter(rng, 60, blocked, 3 * SS, 7 * SS, 20 * SS, spacing=2.5):
        d.ellipse((x - r, y - r, x + r, y + r), fill=(220, 230, 255))
    return bg


def winter(mask):
    return finish(winter_scene(mask), mask, shadow=(6, 10, 0.25))


STOCKING_HOOK = (664, 632)
STOCKING_TILT = 4


def stocking_layer():
    """A Christmas stocking hung by its heel-side loop, as an RGBA layer at S."""
    u = SS
    ox, oy = 40 * u, 10 * u  # local origin (hook point) inside the layer
    w, h = 260 * u, 260 * u
    red, red_dark = (214, 40, 48), (168, 24, 36)
    green, white = (34, 139, 76), (250, 250, 250)

    def box(x0, y0, x1, y1):
        return (ox + x0 * u, oy + y0 * u, ox + x1 * u, oy + y1 * u)

    body = Image.new("L", (w, h), 0)
    bd = ImageDraw.Draw(body)
    bd.rounded_rectangle(box(4, 58, 104, 200), radius=14 * u, fill=255)
    bd.rounded_rectangle(box(4, 136, 158, 212), radius=38 * u, fill=255)

    def clipped(shape_fn):
        m = Image.new("L", (w, h), 0)
        shape_fn(ImageDraw.Draw(m))
        return ImageChops.multiply(m, body)

    layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    layer.paste(red, (0, 0), body)
    layer.paste(red_dark, (0, 0), clipped(lambda dd: dd.rectangle(box(80, 50, 200, 140), fill=255)))
    for y0 in (98, 126):
        layer.paste(green, (0, 0), clipped(lambda dd, y0=y0: dd.rectangle(box(0, y0, 200, y0 + 12), fill=255)))
    layer.paste(white, (0, 0), clipped(lambda dd: dd.ellipse(box(108, 128, 200, 240), fill=255)))
    layer.paste(white, (0, 0), clipped(lambda dd: dd.pieslice(box(-30, 150, 40, 240), 90, 270, fill=255)))

    d = ImageDraw.Draw(layer)
    d.line((ox, oy, ox, oy + 30 * u), fill=(255, 214, 90), width=5 * u)
    d.ellipse((ox - 7 * u, oy - 7 * u, ox + 7 * u, oy + 7 * u), outline=(255, 214, 90), width=4 * u)
    d.rounded_rectangle(box(-8, 24, 116, 72), radius=20 * u, fill=white)
    for i in range(7):
        x = -2 + i * 19
        d.ellipse(box(x - 9, 60, x + 9, 78), fill=white)
    return layer, (ox, oy)


def christmas(mask):
    layer, (ox, oy) = stocking_layer()
    layer = layer.rotate(STOCKING_TILT, resample=Image.BICUBIC, center=(ox, oy))
    pos = (STOCKING_HOOK[0] * SS - ox, STOCKING_HOOK[1] * SS - oy)
    footprint = Image.new("L", (S, S), 0)
    footprint.paste(layer.split()[3].filter(ImageFilter.MaxFilter(41)), pos)

    bg = winter_scene(mask, footprint).convert("RGBA")
    shadow = Image.new("RGBA", layer.size, (0, 0, 0, 0))
    shadow.putalpha(layer.split()[3].point(lambda v: v * 0.3).filter(ImageFilter.GaussianBlur(10 * SS)))
    bg.alpha_composite(shadow, (pos[0], pos[1] + 8 * SS))
    bg.alpha_composite(layer, pos)
    return finish(bg.convert("RGB"), mask, shadow=(6, 10, 0.25))


def lighten(color, amount):
    return tuple(round(c + (255 - c) * amount) for c in color)


def firework(img, rng, cx, cy, radius, color, particles, droop, tail=0.3):
    trails = Image.new("RGB", (S, S), (0, 0, 0))
    td = ImageDraw.Draw(trails)
    heads = []
    for _ in range(particles):
        a = rng.uniform(0, 2 * math.pi)
        reach = radius * rng.uniform(0.55, 1.0)
        fall = radius * droop * rng.uniform(0.7, 1.3)
        c = tuple(max(0, min(255, round(v * rng.uniform(0.85, 1.1)))) for v in color)
        t_start = rng.uniform(tail * 0.6, tail * 1.4)

        def at(t, a=a, reach=reach, fall=fall):
            e = 1 - (1 - t) ** 2
            return cx + reach * e * math.cos(a), cy + reach * e * math.sin(a) + fall * t * t

        steps = 16
        prev = at(t_start)
        for i in range(1, steps + 1):
            t = t_start + (1 - t_start) * i / steps
            cur = at(t)
            k = i / steps
            td.line((*prev, *cur), fill=tuple(round(v * (0.25 + 0.75 * k)) for v in c),
                    width=max(2, round((2 + 3.5 * k) * SS)))
            prev = cur
        heads.append((prev, c))

    for (x, y), c in heads:
        r = rng.uniform(4, 8) * SS
        td.ellipse((x - r, y - r, x + r, y + r), fill=lighten(c, 0.35))
        for _ in range(rng.randint(0, 3)):
            gx, gy = x + rng.gauss(0, 14 * SS), y + rng.gauss(6 * SS, 14 * SS)
            gr = rng.uniform(1.5, 3) * SS
            td.ellipse((gx - gr, gy - gr, gx + gr, gy + gr), fill=lighten(c, 0.5))

    glow = trails.filter(ImageFilter.GaussianBlur(16 * SS))
    img.paste(ImageChops.screen(img, glow))
    img.paste(ImageChops.screen(img, glow))
    img.paste(ImageChops.screen(img, trails))
    d = ImageDraw.Draw(img)
    for (x, y), c in heads:
        if rng.random() < 0.5:
            r = 2.5 * SS
            d.ellipse((x - r, y - r, x + r, y + r), fill=(255, 255, 255))


def rocket(img, rng, x0, y0, x1, y1, color):
    trail = Image.new("RGB", (S, S), (0, 0, 0))
    d = ImageDraw.Draw(trail)
    steps = 40
    prev = (x0, y0)
    for i in range(1, steps + 1):
        t = i / steps
        cur = (x0 + (x1 - x0) * t + math.sin(t * 9) * 5 * SS, y0 + (y1 - y0) * t)
        d.line((*prev, *cur), fill=tuple(round(v * t * t) for v in color), width=round((1 + 3 * t) * SS))
        if rng.random() < 0.5:
            sx, sy = cur[0] + rng.gauss(0, 6 * SS), cur[1] + rng.uniform(0, 14 * SS)
            sr = rng.uniform(1, 2.5) * SS * t
            d.ellipse((sx - sr, sy - sr, sx + sr, sy + sr), fill=lighten(color, 0.3))
        prev = cur
    r = 7 * SS
    d.ellipse((x1 - r, y1 - r, x1 + r, y1 + r), fill=(255, 255, 255))
    img.paste(ImageChops.screen(img, trail.filter(ImageFilter.GaussianBlur(10 * SS))))
    img.paste(ImageChops.screen(img, trail))


def sparkle(draw, x, y, r, color):
    w = r * 0.22
    draw.polygon(((x, y - r), (x + w, y - w), (x + r, y), (x + w, y + w),
                  (x, y + r), (x - w, y + w), (x - r, y), (x - w, y - w)), fill=color)


def new_year(mask):
    rng = random.Random(2027)
    bg = vertical_gradient((24, 14, 62), (8, 6, 26))
    radial_glow(bg, (S * 0.5, S * 0.5), S * 0.4, (60, 30, 110), 0.5)

    # (x, y, radius, color, particles, droop, tail)
    bursts = (
        (175, 165, 200, (255, 196, 70), 46, 0.75, 0.15),
        (880, 240, 150, (255, 80, 170), 40, 0.12, 0.35),
        (660, 75, 58, (180, 130, 255), 20, 0.1, 0.3),
        (115, 650, 125, (80, 210, 255), 34, 0.12, 0.3),
        (925, 640, 105, (150, 255, 120), 30, 0.15, 0.3),
        (250, 955, 80, (255, 140, 60), 24, 0.15, 0.3),
    )
    for x, y, r, color, n, droop, tail in bursts:
        firework(bg, rng, x * SS, y * SS, r * SS, color, n, droop, tail)
    rocket(bg, rng, 830 * SS, 1060 * SS, 805 * SS, 835 * SS, (255, 220, 150))

    blocked = keepout(mask, 20)
    d = ImageDraw.Draw(bg)
    for x, y, r in scatter(rng, 26, blocked, 4 * SS, 10 * SS, 30 * SS, spacing=4):
        sparkle(d, x, y, r, rng.choice(((255, 240, 200), (255, 255, 255), (255, 210, 120))))
    for x, y, r in scatter(rng, 70, blocked, 1 * SS, 2.5 * SS, 10 * SS, spacing=3):
        d.ellipse((x - r, y - r, x + r, y + r), fill=(200, 190, 255))
    return finish(bg, mask, shadow=(6, 14, 0.45))


def main():
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    mask = glyph_mask()
    for name, fn in (("Winter", winter), ("Christmas", christmas), ("NewYear", new_year)):
        folder = out or ASSETS / f"AppIcon-{name}.appiconset"
        folder.mkdir(parents=True, exist_ok=True)
        path = folder / f"AppIcon-{name}.png"
        fn(mask).save(path, optimize=True)
        if path.stat().st_size > MAX_BYTES:
            subprocess.run(["pngquant", "--quality=92-100", "--speed=1", "--force", "--output", str(path), str(path)],
                           check=True)
        print(path, path.stat().st_size)


if __name__ == "__main__":
    main()
