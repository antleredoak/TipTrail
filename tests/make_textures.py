# SPDX-License-Identifier: MIT
"""Draws TipTrail's images from scratch (no game art, no other work).

  Media/TipTrail.tga   the icon: addon list, minimap button, settings window
                       (64 x 64, uncompressed 32-bit TGA, bottom-left origin, BGRA)

The icon, "The Trail", is painted in the style of the game's own icons: a gilded pointer at the top left, a trail
of glowing motes curving down from its tip, and at its end a tooltip card (a dark blue panel in a gold rim, a gold
title line and three lines of text, a sprig of green for the Gatherer). Night sky and mist behind; dark at the
edges, with the bevelled edge the game's icons have. Everything that matters sits inside the middle circle, so the
round cut of the minimap button keeps it. It is drawn at 1024 px and scaled down.

Everything random comes from fixed seeds, so the file is reproduced byte for byte with the versions pinned in
tests/requirements.txt.

Usage:  python3 make_textures.py [--check] [--png <file>]
          writes Media/TipTrail.tga next to this tests folder;
          --check compares instead of writing (exit 1 if the shipped file differs);
          --png also writes the 512 px logo (docs/logo.png: README, GitHub, CurseForge)
"""
import argparse, sys, pathlib
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

S = 1024  # drawing size
HERE = pathlib.Path(__file__).resolve().parent
MEDIA = HERE.parent / "Media"

Y, X = np.mgrid[0:S, 0:S].astype(np.float32)
X = (X + 0.5) / S
Y = (Y + 0.5) / S

# ---------------------------------------------------------------- painting helpers


def rgb(c):
    return np.array(c[:3], dtype=np.float32) / 255.0


def aa(d):
    return np.clip(d * S + 0.5, 0, 1)


def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def noise(scale, seed):
    """Value noise: a random grid scale x scale, smoothly enlarged."""
    rng = np.random.default_rng(seed)
    small = (rng.random((scale, scale)) * 255).astype(np.uint8)
    return np.asarray(Image.fromarray(small, "L").resize((S, S), Image.BICUBIC), dtype=np.float32) / 255.0


def fbm(seed, base=4, octaves=5, persistence=0.55):
    total, amp, norm = np.zeros((S, S), np.float32), 1.0, 0.0
    for i in range(octaves):
        total += amp * noise(base * (2 ** i), seed + i)
        norm += amp
        amp *= persistence
    return total / norm


def sample(img, x, y):
    """Bilinear sample of a 2D array at normalized coordinates."""
    h, w = img.shape
    fx = np.clip(x * w - 0.5, 0, w - 1.001)
    fy = np.clip(y * h - 0.5, 0, h - 1.001)
    x0, y0 = fx.astype(int), fy.astype(int)
    tx, ty = fx - x0, fy - y0
    a = img[y0, x0] * (1 - tx) + img[y0, x0 + 1] * tx
    b = img[y0 + 1, x0] * (1 - tx) + img[y0 + 1, x0 + 1] * tx
    return a * (1 - ty) + b * ty


def warped(seed, strength=0.12, base=3):
    """Swirling smoke: noise looked up through noise."""
    n1, n2 = fbm(seed, base), fbm(seed + 50, base)
    f = fbm(seed + 100, base + 1)
    return sample(f, X + (n1 - 0.5) * strength * 2, Y + (n2 - 0.5) * strength * 2)


def lerp_color(stops, t):
    out = np.zeros(t.shape + (3,), np.float32)
    ts = [s[0] for s in stops]
    for ch in range(3):
        out[..., ch] = np.interp(t, ts, [s[1][ch] / 255 for s in stops])
    return out


def over(base, color, m, alpha=1.0):
    a = np.clip(m * alpha, 0, 1)[..., None]
    col = color if isinstance(color, np.ndarray) else rgb(color)
    base[:] = base * (1 - a) + col * a
    return base


def add(base, color, m, alpha=1.0):
    col = color if isinstance(color, np.ndarray) else rgb(color)
    base[:] = np.clip(base + col * np.clip(m * alpha, 0, 1)[..., None], 0, 1)
    return base


def circle(cx, cy, r):
    return aa(r - np.sqrt((X - cx) ** 2 + (Y - cy) ** 2))


def dist(cx, cy):
    return np.sqrt((X - cx) ** 2 + (Y - cy) ** 2)


def glow(cx, cy, r, power=2.0):
    return np.clip(1 - dist(cx, cy) / r, 0, 1) ** power


def blur(m, r):
    img = Image.fromarray((np.clip(m, 0, 1) * 255).astype(np.uint8), "L").filter(ImageFilter.GaussianBlur(r * S))
    return np.asarray(img, dtype=np.float32) / 255


def vignette(img, strength=0.75, inner=0.42):
    d = np.maximum(np.abs(X - 0.5), np.abs(Y - 0.5)) * 0.55 + dist(0.5, 0.5) * 0.45
    v = smooth(inner, 0.72, d)
    img[:] = img * (1 - strength * v[..., None])


def frame_edge(img):
    """The dark bevelled edge many of the game's icons have painted in."""
    e = np.minimum(np.minimum(X, 1 - X), np.minimum(Y, 1 - Y))
    img[:] = img * (1 - 0.55 * smooth(0.035, 0.0, e)[..., None])
    hi = smooth(0.03, 0.012, e) * smooth(0.0, 0.012, e) * np.clip((1.2 - X - Y), 0, 1)
    add(img, (255, 240, 210), hi, 0.10)


def finish(img, seed=1):
    # a painted look: soft brush-like streaks of light and shade, and contrast
    streaks = sample(fbm(seed + 500, 6, 4), X * 0.6 + Y * 0.25, Y * 1.8)
    img[:] = np.clip(img * (0.92 + 0.16 * streaks[..., None]), 0, 1)
    img[:] = np.clip((img - 0.5) * 1.08 + 0.5, 0, 1)
    return Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8), "RGB")


# ---------------------------------------------------------------- shapes


def polygon(points, soften=0.0015):
    """A filled polygon (points in 0..1), anti-aliased: drawn 4x larger, then reduced."""
    big = Image.new("L", (S * 4, S * 4), 0)
    ImageDraw.Draw(big).polygon([(x * S * 4, y * S * 4) for x, y in points], fill=255)
    small = big.resize((S, S), Image.BOX)
    m = np.asarray(small, dtype=np.float32) / 255
    return blur(m, soften) if soften else m


def rounded_rect(x0, y0, x1, y1, r):
    """A rectangle with round corners (0..1 units), anti-aliased."""
    qx = np.abs(X - (x0 + x1) / 2) - ((x1 - x0) / 2 - r)
    qy = np.abs(Y - (y0 + y1) / 2) - ((y1 - y0) / 2 - r)
    d = np.sqrt(np.maximum(qx, 0) ** 2 + np.maximum(qy, 0) ** 2) + np.minimum(np.maximum(qx, qy), 0) - r
    return aa(-d)


def bezier(p0, p1, p2, t):
    return ((1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t ** 2 * p2[0],
            (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t ** 2 * p2[1])


# ---------------------------------------------------------------- the icon


def the_trail():
    img = np.zeros((S, S, 3), np.float32)
    # Night sky with drifting mist, deep blue to teal.
    sky = fbm(41, 3, 5)
    img[:] = lerp_color([(0, (8, 12, 30)), (0.5, (22, 36, 70)), (0.8, (40, 72, 98)), (1, (90, 120, 140))],
                        np.clip(sky * 0.8 + (1 - Y) * 0.25, 0, 1))
    mist = warped(43, 0.16, 3)
    over(img, (120, 150, 175), smooth(0.55, 0.9, mist), 0.35)
    rng = np.random.default_rng(7)
    for _ in range(22):
        sx, sy = rng.uniform(0.08, 0.92), rng.uniform(0.06, 0.5)
        add(img, (255, 250, 230), glow(sx, sy, rng.uniform(0.004, 0.008), 1.3), 0.8)
    # A warm haze where the trail runs.
    add(img, (255, 200, 120), glow(0.55, 0.38, 0.40, 2.2), 0.16)

    # The trail: motes arcing from the pointer round to the card, brightest by the pointer.
    p0, p1, p2 = (0.42, 0.29), (0.66, 0.27), (0.68, 0.48)
    for i in range(8):
        t = i / 7
        x, y = bezier(p0, p1, p2, t)
        size = 0.017 - 0.008 * t
        strength = 1.0 - 0.45 * t
        add(img, (255, 180, 80), glow(x, y, size * 3.4, 2.0), 0.6 * strength)
        add(img, (255, 240, 190), glow(x, y, size, 0.9), strength)

    # The tooltip card: a dark blue panel in a gold rim, lines of text.
    x0, y0, x1, y1 = 0.40, 0.50, 0.82, 0.80
    over(img, (0, 0, 0), blur(rounded_rect(x0 + 0.012, y0 + 0.018, x1 + 0.012, y1 + 0.018, 0.035), 0.012), 0.6)
    rim = rounded_rect(x0, y0, x1, y1, 0.035)
    light = np.clip(0.75 - ((X - x0) + (Y - y0)) / ((x1 - x0) + (y1 - y0)) * 0.9, 0, 1)
    gold = lerp_color([(0, (70, 40, 12)), (0.45, (170, 112, 40)), (0.8, (235, 196, 110)), (1, (255, 245, 205))], light)
    over(img, gold, rim)
    inner = rounded_rect(x0 + 0.018, y0 + 0.018, x1 - 0.018, y1 - 0.018, 0.022)
    panel = lerp_color([(0, (34, 38, 82)), (1, (10, 12, 34))], np.clip((Y - y0) / (y1 - y0), 0, 1))
    over(img, panel, inner)
    add(img, (120, 140, 220), inner * smooth(y0 + 0.08, y0 + 0.02, Y), 0.18)
    # The title line in gold, three lines of text in pale grey, the last one short.
    over(img, (255, 210, 60), rounded_rect(x0 + 0.045, y0 + 0.045, x0 + 0.24, y0 + 0.072, 0.012))
    for i, (w, col) in enumerate([(0.29, (225, 225, 230)), (0.25, (205, 205, 215)), (0.17, (205, 205, 215))]):
        ly = y0 + 0.105 + i * 0.045
        over(img, col, rounded_rect(x0 + 0.07, ly, x0 + 0.07 + w - 0.04, ly + 0.020, 0.010), 0.9)
    # A sprig of green before the lines: the Gatherer.
    for i in range(3):
        ly = y0 + 0.115 + i * 0.045
        over(img, (90, 190, 70), circle(x0 + 0.048, ly, 0.011), 0.95)
        add(img, (190, 255, 150), circle(x0 + 0.045, ly - 0.004, 0.004), 0.6)

    # The pointer: a gilded arrow, its tip at the top left.
    tip = (0.19, 0.16)
    arrow = [tip, (0.19, 0.44), (0.255, 0.375), (0.30, 0.475), (0.345, 0.455), (0.30, 0.355), (0.385, 0.355)]
    shadow = polygon([(x + 0.015, y + 0.02) for x, y in arrow])
    over(img, (0, 0, 0), blur(shadow, 0.01), 0.65)
    outline = polygon([(x, y) for x, y in arrow], soften=0)
    outline = np.clip(blur(outline, 0.006) * 1.6, 0, 1)
    over(img, (40, 22, 6), outline)
    body = polygon(arrow)
    shade = np.clip(0.85 - ((X - tip[0]) * 1.6 + (Y - tip[1]) * 1.2), 0, 1)
    metal = lerp_color([(0, (90, 52, 14)), (0.4, (185, 125, 45)), (0.75, (240, 200, 115)), (1, (255, 248, 215))], shade)
    inset = np.clip(body - blur(1 - body, 0.006) * 1.2, 0, 1)
    over(img, metal, inset)
    add(img, (255, 255, 230), glow(0.23, 0.25, 0.05, 2.0) * inset, 0.35)
    add(img, (255, 220, 140), glow(tip[0] + 0.01, tip[1] + 0.01, 0.06, 2.0), 0.35)

    vignette(img, 0.75)
    frame_edge(img)
    return finish(img, 41)


def tga(img):
    """Uncompressed 32-bit TGA, bottom-left origin, BGRA."""
    w, h = img.size
    header = bytes([0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, w & 255, w >> 8, h & 255, h >> 8, 32, 8])
    px_ = np.asarray(img.convert("RGBA"), dtype=np.uint8)[::-1]  # bottom row first
    bgra = px_[..., [2, 1, 0, 3]]
    return header + bgra.tobytes()


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--check", action="store_true")
    p.add_argument("--png")
    a = p.parse_args()
    logo = the_trail().resize((512, 512), Image.LANCZOS)
    data = tga(logo.resize((64, 64), Image.LANCZOS))
    target = MEDIA / "TipTrail.tga"
    if a.check:
        same = target.exists() and target.read_bytes() == data
        print(("same: " if same else "DIFFERENT: ") + str(target))
        sys.exit(0 if same else 1)
    MEDIA.mkdir(exist_ok=True)
    target.write_bytes(data)
    print("wrote", target, len(data), "bytes")
    if a.png:
        logo.save(a.png)
        print("wrote", a.png)


if __name__ == "__main__":
    main()
