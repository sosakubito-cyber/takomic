"""Takomic icon: a takoyaki (the orb) on an indigo 青海波 (seigaiha) background.

Grilled ball, glossy sauce, a mayonnaise zigzag, aonori flecks and katsuobushi flakes.
Usage: python tools/make_icon_takoyaki.py <out.png>
"""

import math
import random
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

S = 1024
SS = 2
W = S * SS
yy, xx = np.mgrid[0:W, 0:W].astype(np.float32) / W


def lerp3(stops, t):
    t = np.clip(t, 0, 1)
    n = len(stops) - 1
    seg = np.minimum((t * n).astype(int), n - 1)
    f = (t * n - seg)[..., None]
    a = np.array(stops)[seg]
    b = np.array(stops)[seg + 1]
    return a * (1 - f) + b * f


def seigaiha(img: Image.Image, color, alpha, scale=0.115, fill=(13, 20, 41), width=0.004):
    """Overlapping concentric half-circles, the classic wave pattern."""
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    R = W * scale
    rows = int(W / (R * 0.5)) + 3
    cols = int(W / (2 * R)) + 3
    for row in range(rows):
        cy = row * R * 0.5
        offset = (R if row % 2 else 0) - R
        for col in range(cols):
            cx = offset + col * 2 * R
            # Each scale is painted over the row above it, which creates the overlap.
            d.ellipse([cx - R, cy - R, cx + R, cy + R], fill=(*fill, 255))
            for f in (1.0, 0.78, 0.56, 0.34):
                rr = R * f
                d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], outline=(*color, alpha), width=int(W * width))
    return Image.alpha_composite(img.convert("RGBA"), layer)


def main(out: str) -> None:
    # Background: deep 藍 indigo with a warm glow behind the ball.
    ink = np.array([0.05, 0.08, 0.16])
    img = np.zeros((W, W, 3), np.float32) + ink
    bg = Image.fromarray((img * 255).astype(np.uint8), "RGB")
    bg = seigaiha(bg, (110, 150, 210), 30).convert("RGB")
    arr = np.array(bg, np.float32) / 255
    cx, cy, r = 0.5, 0.53, 0.30
    d = np.sqrt((xx - cx) ** 2 + (yy - cy) ** 2)
    arr = arr * (1 - 0.55 * np.clip(1 - d / 0.75, 0, 1)[..., None] ** 1.2)  # calm the pattern near the ball
    arr += (np.clip(1 - d / 0.62, 0, 1) ** 2.0)[..., None] * np.array([0.55, 0.26, 0.08]) * 0.75

    # The grilled ball.
    t = ((xx - (cx - r)) * 0.4 + (yy - (cy - r)) * 0.6) / (2 * r)
    crust = lerp3([(0.98, 0.78, 0.42), (0.86, 0.52, 0.20), (0.50, 0.24, 0.08)], t)
    rng = np.random.default_rng(3)
    spots = rng.random((W // 64, W // 64)).astype(np.float32)
    spots = Image.fromarray((spots * 255).astype(np.uint8)).resize((W, W), Image.BICUBIC)
    spots = np.array(spots.filter(ImageFilter.GaussianBlur(18)), np.float32) / 255
    crust = crust * (0.88 + 0.20 * spots[..., None])  # soft, uneven grill colour
    shade = 1 - 0.35 * np.clip((xx - cx) * 0.5 + (yy - cy) * 0.9 + r * 0.3, 0, None) / (r * 1.5)
    crust = crust * shade[..., None]
    m = np.clip((r - d) * W / 1.5, 0, 1)
    arr = arr * (1 - m[..., None]) + crust * m[..., None]

    im = Image.fromarray((np.clip(arr, 0, 1) * 255).astype(np.uint8), "RGB").convert("RGBA")
    dr = ImageDraw.Draw(im, "RGBA")
    CX, CY, R = cx * W, cy * W, r * W

    # Sauce: a glossy dark cap with a wavy lower edge.
    sauce = Image.new("L", (W, W), 0)
    sd = ImageDraw.Draw(sauce)
    pts = []
    for i in range(361):
        a = math.radians(180 + i / 2)  # upper half (180°..360°)
        pts.append((CX + R * 0.985 * math.cos(a), CY + R * 0.985 * math.sin(a)))
    for i in range(0, 101):
        u = i / 100
        x = CX + R * 0.98 - u * R * 1.96
        y = CY + R * 0.10 + R * 0.10 * math.sin(u * math.pi * 3.2) + R * 0.05 * math.sin(u * math.pi * 7)
        pts.append((x, y))
    sd.polygon(pts, fill=255)
    sauce = sauce.filter(ImageFilter.GaussianBlur(3))
    sauce_np = np.array(sauce, np.float32)[..., None] / 255
    base = np.array(im.convert("RGB"), np.float32) / 255
    sauce_col = np.array([0.30, 0.12, 0.05]) * (0.85 + 0.3 * (1 - (yy - (cy - r)) / (2 * r)))[..., None]
    base = base * (1 - sauce_np * 0.94) + sauce_col * sauce_np * 0.94
    # Sauce gloss.
    hd = np.sqrt((xx - (cx - r * 0.35)) ** 2 + ((yy - (cy - r * 0.55)) * 1.6) ** 2)
    base += (np.clip(1 - hd / (r * 0.35), 0, 1) ** 2.2)[..., None] * 0.55 * sauce_np
    im = Image.fromarray((np.clip(base, 0, 1) * 255).astype(np.uint8), "RGB").convert("RGBA")
    dr = ImageDraw.Draw(im, "RGBA")

    # Mayonnaise: one thin, continuous drizzle swinging back and forth over the sauce,
    # stamped as round dabs so the line stays smooth.
    path = []
    for i in range(1400):
        u = i / 1399
        y = CY - R * 0.62 + u * R * 0.62
        half = math.sqrt(max(0.0, R * R * 0.80 - (y - CY) ** 2))   # stay inside the ball
        x = CX + half * 0.92 * math.sin(u * math.pi * 7.0)
        path.append((x, y))
    rad = W * 0.0065
    for (x, y) in path:
        dr.ellipse([x + 3 - rad, y + 6 - rad, x + 3 + rad, y + 6 + rad], fill=(50, 18, 8, 22))
    for (x, y) in path:
        dr.ellipse([x - rad, y - rad, x + rad, y + rad], fill=(255, 251, 238, 255))

    # Aonori: fine green flecks on the sauce.
    rnd = random.Random(11)
    for _ in range(110):
        a = rnd.uniform(math.pi * 1.08, math.pi * 1.92)
        rr = rnd.uniform(0.05, 0.9) * R
        x, y = CX + rr * math.cos(a), CY + rr * math.sin(a) * 0.95
        s = rnd.uniform(2.5, 6) * SS
        dr.ellipse([x - s, y - s * 0.6, x + s, y + s * 0.6], fill=(70, 130, 45, 230))

    # Katsuobushi: thin, curled shavings resting on top (translucent pink-tan, darker veins).
    def shaving(x0, y0, length, width, angle, seed):
        rr = random.Random(seed)
        top, bot = [], []
        for i in range(25):
            u = i / 24
            x = x0 + (u - 0.5) * length
            wob = math.sin(u * math.pi * 2 + seed) * width * 0.35
            w = width * (0.45 + 0.55 * math.sin(u * math.pi)) * rr.uniform(0.85, 1.1)
            top.append((x, y0 + wob - w / 2))
            bot.append((x, y0 + wob + w / 2))
        poly = top + bot[::-1]
        layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
        ld = ImageDraw.Draw(layer)
        ld.polygon(poly, fill=(238, 196, 168, 225))
        for j in range(3):
            vy = y0 + (j - 1) * width * 0.22
            ld.line([(x0 - length * 0.4, vy), (x0 + length * 0.4, vy + width * 0.1)], fill=(196, 128, 104, 170), width=SS)
        ld.line(top, fill=(176, 112, 92, 200), width=SS * 2)
        return layer.rotate(angle, center=(x0, y0), resample=Image.BICUBIC)

    for (fx, fy, ln, wd, ang, sd_) in [(-0.30, -0.80, 0.34, 0.11, -28, 1), (0.02, -0.90, 0.40, 0.12, 6, 2),
                                       (0.32, -0.78, 0.30, 0.10, 32, 3), (-0.08, -0.70, 0.26, 0.09, -12, 4),
                                       (0.18, -0.66, 0.24, 0.08, 18, 5)]:
        layer = shaving(CX + fx * R, CY + fy * R, ln * R, wd * R, ang, sd_)
        shadow = layer.split()[3].filter(ImageFilter.GaussianBlur(6)).point(lambda v: int(v * 0.35))
        sh = Image.new("RGBA", (W, W), (40, 12, 4, 0))
        sh.putalpha(shadow)
        im = Image.alpha_composite(im, Image.Image.transform(sh, sh.size, Image.AFFINE, (1, 0, -5, 0, 1, -8)))
        im = Image.alpha_composite(im, layer)

    im = im.convert("RGB").resize((S, S), Image.LANCZOS)
    im.save(out)
    print("wrote", out)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "takoyaki.png")
