"""Five orb-based Takomic icon concepts — the glossy-orb family look, each with its own idea
so it reads as Takomic, not Kotoball.

  A mic-head    — the orb IS a microphone head: a soft grille of light dots
  B bubble      — the orb has a speech-bubble tail: a drop of voice
  C twin        — a small orb (phone) sends a beam of light to a big orb (PC)
  D ripple      — sound ripples spread from the orb across the dark
  E liquid      — a glass orb half-filled with glowing liquid whose surface is a voice wave

Usage: python tools/icon_orbs.py <out_dir>
"""

import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

S = 1024
SS = 2
W = S * SS
yy, xx = np.mgrid[0:W, 0:W].astype(np.float32) / W


def lerp3(stops, t):
    """Piecewise-linear gradient through RGB stops (0..1 floats)."""
    t = np.clip(t, 0, 1)
    n = len(stops) - 1
    seg = np.minimum((t * n).astype(int), n - 1)
    f = (t * n - seg)[..., None]
    a = np.array(stops)[seg]
    b = np.array(stops)[seg + 1]
    return a * (1 - f) + b * f


def background(glow_rgb, ink=(0.035, 0.04, 0.055), cx=0.5, cy=0.5, reach=0.66, power=1.8, gain=1.3):
    img = np.zeros((W, W, 3), np.float32) + np.array(ink)
    d = np.sqrt((xx - cx) ** 2 + (yy - cy) ** 2)
    img += (np.clip(1 - d / reach, 0, 1) ** power)[..., None] * np.array(glow_rgb) * gain
    return img


def orb(img, cx, cy, r, stops, highlight=0.55, shade=0.30):
    d = np.sqrt((xx - cx) ** 2 + (yy - cy) ** 2)
    t = ((xx - (cx - r)) * 0.45 + (yy - (cy - r)) * 0.55) / (2 * r)
    col = lerp3(stops, t)
    s = 1 - shade * np.clip((xx - cx) * 0.6 + (yy - cy) * 0.8 + r * 0.4, 0, None) / (r * 1.6)
    col = col * s[..., None]
    hd = np.sqrt((xx - (cx - r * 0.38)) ** 2 + ((yy - (cy - r * 0.45)) * 1.15) ** 2)
    col = col + (np.clip(1 - hd / (r * 0.62), 0, 1) ** 2.4)[..., None] * highlight
    rim = np.clip(1 - np.abs(d - r) / (r * 0.045), 0, 1) * np.clip((cy - yy) / r + 0.3, 0, 1)
    col = col + rim[..., None] * 0.10
    m = np.clip((r - d) * W / 1.5, 0, 1)[..., None]
    return img * (1 - m) + col * m, m[..., 0]


def to_image(arr):
    return Image.fromarray((np.clip(arr, 0, 1) * 255).astype(np.uint8), "RGB")


def finish(img, path):
    img.resize((S, S), Image.LANCZOS).save(path)
    print("wrote", path)


TEAL = [(0.62, 0.98, 0.82), (0.16, 0.80, 0.86), (0.30, 0.36, 0.95)]
VIOLET = [(0.88, 0.80, 1.0), (0.62, 0.45, 1.0), (0.30, 0.20, 0.80)]
AMBER = [(1.0, 0.92, 0.62), (1.0, 0.66, 0.28), (0.86, 0.32, 0.20)]
AURORA = [(0.70, 1.0, 0.80), (0.30, 0.85, 0.95), (0.62, 0.42, 1.0)]


# A ─ microphone head -----------------------------------------------------------
def mic_head(path):
    img = background((0.03, 0.30, 0.34))
    cx, cy, r = 0.5, 0.47, 0.27
    img, m = orb(img, cx, cy, r, TEAL)
    # Grille: dots on a sphere, brighter and bigger towards the front.
    im = to_image(img)
    d = ImageDraw.Draw(im, "RGBA")
    for lat in np.linspace(-1.25, 1.25, 11):
        for lon in np.linspace(-1.4, 1.4, 13):
            x3 = math.cos(lat) * math.sin(lon)
            y3 = math.sin(lat)
            z3 = math.cos(lat) * math.cos(lon)
            if z3 < 0.15:
                continue
            px, py = (cx + r * 0.94 * x3) * W, (cy + r * 0.94 * y3) * W
            rad = W * 0.0085 * (0.4 + 0.6 * z3)
            a = int(150 * z3)
            d.ellipse([px - rad, py - rad, px + rad, py + rad], fill=(255, 255, 255, a))
    # Short neck + base ring, so it reads as a mic.
    d.rounded_rectangle([W * 0.475, W * 0.745, W * 0.525, W * 0.80], radius=W * 0.02, fill=(150, 230, 235, 230))
    d.rounded_rectangle([W * 0.40, W * 0.80, W * 0.60, W * 0.83], radius=W * 0.015, fill=(150, 230, 235, 230))
    finish(im, path)


# B ─ speech-bubble orb ---------------------------------------------------------
def bubble(path):
    img = background((0.20, 0.10, 0.40))
    cx, cy, r = 0.52, 0.47, 0.28
    # Tail: a soft cone at the lower-left merged with the orb.
    tail = Image.new("L", (W, W), 0)
    ImageDraw.Draw(tail).polygon([(W * 0.33, W * 0.62), (W * 0.47, W * 0.72), (W * 0.24, W * 0.84)], fill=255)
    tail = np.array(tail.filter(ImageFilter.GaussianBlur(1)), np.float32) / 255
    t = ((xx - (cx - r)) * 0.45 + (yy - (cy - r)) * 0.55) / (2 * r)
    tail_col = lerp3(VIOLET, t) * 0.85
    img = img * (1 - tail[..., None]) + tail_col * tail[..., None]
    img, m = orb(img, cx, cy, r, VIOLET)
    im = to_image(img)
    d = ImageDraw.Draw(im)
    # Three dots "..." = someone is speaking.
    for i in range(3):
        px = (cx - 0.11 + i * 0.11) * W
        rr = W * 0.032
        d.ellipse([px - rr, cy * W - rr, px + rr, cy * W + rr], fill=(255, 255, 255))
    finish(im, path)


# C ─ twin orbs (phone → PC) -----------------------------------------------------
def twin(path):
    img = background((0.30, 0.18, 0.05), cx=0.62, cy=0.58)
    # Beam from the small orb to the big one.
    beam = Image.new("L", (W, W), 0)
    bd = ImageDraw.Draw(beam)
    x0, y0, x1, y1 = W * 0.27, W * 0.30, W * 0.60, W * 0.62
    pts = []
    for i in range(300):
        u = i / 299
        x = x0 + (x1 - x0) * u
        y = y0 + (y1 - y0) * u + W * 0.025 * math.sin(u * math.pi * 6) * math.sin(u * math.pi)
        pts.append((x, y))
    bd.line(pts, fill=255, width=int(W * 0.012), joint="curve")
    glow = beam.filter(ImageFilter.GaussianBlur(18))
    b = np.array(beam, np.float32)[..., None] / 255
    g = np.array(glow, np.float32)[..., None] / 255
    img = img + g * np.array([1.0, 0.7, 0.3]) * 0.9
    img = img * (1 - b) + np.array([1.0, 0.95, 0.85]) * b
    img, _ = orb(img, 0.62, 0.62, 0.24, AMBER)
    img, _ = orb(img, 0.25, 0.28, 0.085, AMBER, highlight=0.7)
    finish(to_image(img), path)


# D ─ ripples -------------------------------------------------------------------
def ripple(path):
    img = background((0.02, 0.22, 0.30), reach=0.75, gain=1.0)
    cx, cy, r = 0.5, 0.5, 0.17
    d = np.sqrt((xx - cx) ** 2 + (yy - cy) ** 2)
    for k, (rad, a) in enumerate([(0.25, 0.55), (0.33, 0.35), (0.41, 0.20), (0.49, 0.10)]):
        ring = np.clip(1 - np.abs(d - rad) / 0.006, 0, 1)
        img = img + ring[..., None] * np.array([0.55, 0.95, 1.0]) * a
    img, _ = orb(img, cx, cy, r, TEAL, highlight=0.65)
    finish(to_image(img), path)


# E ─ liquid glass orb ----------------------------------------------------------
def liquid(path):
    img = background((0.12, 0.10, 0.36), reach=0.7)
    cx, cy, r = 0.5, 0.5, 0.29
    d = np.sqrt((xx - cx) ** 2 + (yy - cy) ** 2)
    inside = np.clip((r - d) * W / 1.5, 0, 1)
    # Glass: faint fill + rim.
    glass = np.array([0.80, 0.90, 1.0]) * 0.06
    img = img * (1 - inside[..., None] * 0.6) + glass * inside[..., None]
    surface = cy - 0.02 + 0.03 * np.sin((xx - cx) / r * math.pi * 2.2)
    liquid_mask = inside * np.clip((yy - surface) * W / 2.0, 0, 1)
    t = (yy - (cy - r)) / (2 * r)
    col = lerp3(AURORA, np.clip(t * 1.2 - 0.1 + (xx - cx) * 0.4, 0, 1))
    img = img * (1 - liquid_mask[..., None]) + col * liquid_mask[..., None]
    # Glowing surface line.
    line = inside * np.clip(1 - np.abs(yy - surface) / 0.006, 0, 1)
    img = img + line[..., None] * np.array([0.9, 1.0, 1.0]) * 0.9
    # Rim and highlight.
    rim = np.clip(1 - np.abs(d - r) / 0.006, 0, 1)
    img = img + rim[..., None] * np.array([0.75, 0.85, 1.0]) * 0.6
    hd = np.sqrt((xx - (cx - r * 0.42)) ** 2 + ((yy - (cy - r * 0.50)) * 1.4) ** 2)
    img = img + (np.clip(1 - hd / (r * 0.38), 0, 1) ** 2.5)[..., None] * 0.45 * inside[..., None]
    finish(to_image(img), path)


def main(out_dir):
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    items = [("A_mic_head", mic_head, "A マイクの頭"), ("B_bubble", bubble, "B 吹き出しオーブ"),
             ("C_twin", twin, "C ふたつのオーブ"), ("D_ripple", ripple, "D 波紋"),
             ("E_liquid", liquid, "E 液体のオーブ")]
    for name, fn, _ in items:
        fn(out / f"{name}.png")
    tile, pad = 300, 40
    sheet = Image.new("RGB", (pad + len(items) * (tile + pad), tile + 2 * pad + 50), (24, 24, 28))
    sd = ImageDraw.Draw(sheet)
    font = ImageFont.truetype(r"C:\Windows\Fonts\YuGothB.ttc", 26)
    for i, (name, _, label) in enumerate(items):
        im = Image.open(out / f"{name}.png").resize((tile, tile), Image.LANCZOS)
        mk = Image.new("L", (tile, tile), 0)
        ImageDraw.Draw(mk).rounded_rectangle([0, 0, tile, tile], radius=int(tile * 0.225), fill=255)
        x = pad + i * (tile + pad)
        sheet.paste(im, (x, pad), mk)
        sd.text((x + tile / 2, pad + tile + 30), label, font=font, fill=(235, 235, 240), anchor="mm")
    sheet.save(out / "sheet.png")
    print("wrote", out / "sheet.png")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "icon_orbs")
