"""Generate the Takomic app icon (1024x1024, opaque) with numpy + Pillow.

Design: Kotoball's family look (near-black ink, a glow, a glossy orb) in Takomic's own
mint-to-cyan-to-indigo palette. Inside the orb, white voice bars rise like a level meter.

Usage: python tools/make_icon.py <out.png> [--size 1024]
"""

import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

S = 1024
SS = 2  # supersampling
W = S * SS


def lerp(a, b, t):
    return a + (b - a) * t


def main(out: str) -> None:
    y, x = np.mgrid[0:W, 0:W].astype(np.float32) / W
    img = np.zeros((W, W, 3), np.float32)

    # Background: near-black ink with a teal glow behind the orb.
    ink = np.array([0.035, 0.045, 0.06])
    img[:] = ink
    cx, cy, r = 0.5, 0.5, 0.265
    d = np.sqrt((x - cx) ** 2 + (y - cy) ** 2)
    glow = np.clip(1 - d / 0.66, 0, 1) ** 1.8
    img += glow[..., None] * np.array([0.02, 0.32, 0.34]) * 1.35
    glow2 = np.clip(1 - np.sqrt((x - 0.78) ** 2 + (y - 0.85) ** 2) / 0.5, 0, 1) ** 2
    img += glow2[..., None] * np.array([0.10, 0.05, 0.35]) * 0.35

    # Orb: diagonal gradient mint -> cyan -> indigo, with soft shading and a highlight.
    mint = np.array([0.62, 0.98, 0.82])
    cyan = np.array([0.16, 0.80, 0.86])
    indigo = np.array([0.30, 0.36, 0.95])
    t = np.clip(((x - (cx - r)) * 0.45 + (y - (cy - r)) * 0.55) / (2 * r), 0, 1)
    grad = np.where(t[..., None] < 0.55,
                    lerp(mint, cyan, (t / 0.55)[..., None]),
                    lerp(cyan, indigo, ((t - 0.55) / 0.45)[..., None]))
    # 3D shading: darker towards the lower-right rim.
    shade = 1 - 0.28 * np.clip((x - cx) * 0.6 + (y - cy) * 0.8 + 0.1, 0, 1) / 0.5
    orb = grad * shade[..., None]
    # Specular highlight (upper-left).
    hd = np.sqrt((x - (cx - 0.10)) ** 2 + ((y - (cy - 0.12)) * 1.15) ** 2)
    hl = np.clip(1 - hd / 0.17, 0, 1) ** 2.4
    orb = orb + hl[..., None] * 0.55
    # Rim light.
    rim = np.clip(1 - np.abs(d - r) / 0.012, 0, 1) * np.clip((cy - y) / r + 0.3, 0, 1)
    orb = orb + rim[..., None] * 0.10
    mask = np.clip((r - d) * W / 1.5, 0, 1)  # anti-aliased edge
    img = img * (1 - mask[..., None]) + orb * mask[..., None]

    im = Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8), "RGB")

    # Voice bars (white, rounded) inside the orb.
    bars = Image.new("L", (W, W), 0)
    bd = ImageDraw.Draw(bars)
    heights = [0.20, 0.36, 0.52, 0.36, 0.20]
    bw = 0.042 * W
    gap = 0.030 * W
    total = len(heights) * bw + (len(heights) - 1) * gap
    x0 = cx * W - total / 2
    for i, h in enumerate(heights):
        hh = h * r * 2 * W * 0.62
        left = x0 + i * (bw + gap)
        bd.rounded_rectangle([left, cy * W - hh / 2, left + bw, cy * W + hh / 2], radius=bw / 2, fill=255)
    shadow = bars.filter(ImageFilter.GaussianBlur(10 * SS))
    dark = Image.new("RGB", (W, W), (10, 60, 80))
    im = Image.composite(dark, im, shadow.point(lambda v: int(v * 0.35)))
    white = Image.new("RGB", (W, W), (250, 255, 255))
    im = Image.composite(white, im, bars.point(lambda v: int(v * 0.96)))

    im = im.resize((S, S), Image.LANCZOS)
    im.save(out, "PNG")
    print("wrote", out)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "icon.png")
