"""Five Takomic icon concepts, each a different direction (drafts for choosing one).

  1 hanko     — 声 as a vermilion seal (印) on washi: Japanese, unmistakably "koe"
  2 itodenwa  — 糸電話 (tin-can phone): two cups, the string carries a voice wave
  3 bubble    — a speech bubble that is also a monitor: your voice, inside the PC
  4 enso      — 円相 brush circle whose tail becomes a sound wave: calm, artful
  5 orb       — the Kotoball-family glossy orb with voice bars (tools/make_icon.py)

Usage: python tools/icon_concepts.py <out_dir>
Note: concepts 1 uses the Yu Mincho glyph for 声 as a placeholder; a final icon would
need a custom-drawn glyph (font licence for logo use is not cleared).
"""

import math
import random
import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

S = 1024
SS = 2
W = S * SS
FONT_MINCHO = r"C:\Windows\Fonts\yumindb.ttf"


def finish(img: Image.Image, path: Path) -> None:
    img.convert("RGB").resize((S, S), Image.LANCZOS).save(path)
    print("wrote", path)


def paper(base=(244, 238, 226), grain=10, seed=1) -> Image.Image:
    rng = np.random.default_rng(seed)
    noise = rng.normal(0, grain, (W // 4, W // 4))
    n = Image.fromarray(np.clip(128 + noise, 0, 255).astype(np.uint8)).resize((W, W), Image.BICUBIC)
    n = n.filter(ImageFilter.GaussianBlur(2))
    arr = np.array(n, np.float32)[..., None] - 128
    out = np.clip(np.array(base, np.float32) + arr * 0.35, 0, 255).astype(np.uint8)
    return Image.fromarray(np.repeat(out, 1, axis=2) if out.ndim == 3 else out, "RGB")


def vgradient(top, bottom) -> Image.Image:
    t = np.linspace(0, 1, W, dtype=np.float32)[:, None, None]
    arr = np.array(top, np.float32) * (1 - t) + np.array(bottom, np.float32) * t
    return Image.fromarray(np.repeat(arr, W, axis=1).astype(np.uint8), "RGB")


def dgradient(c1, c2) -> Image.Image:
    y, x = np.mgrid[0:W, 0:W].astype(np.float32) / W
    t = ((x + y) / 2)[..., None]
    arr = np.array(c1, np.float32) * (1 - t) + np.array(c2, np.float32) * t
    return Image.fromarray(arr.astype(np.uint8), "RGB")


# 1 ─ 声 as a hanko seal ------------------------------------------------------
def hanko(path: Path) -> None:
    img = paper()
    seal = Image.new("L", (W, W), 0)
    d = ImageDraw.Draw(seal)
    m = int(W * 0.17)
    d.rounded_rectangle([m, m, W - m, W - m], radius=int(W * 0.10), fill=255)
    # 声 knocked out of the seal.
    glyph = Image.new("L", (W, W), 0)
    gd = ImageDraw.Draw(glyph)
    font = ImageFont.truetype(FONT_MINCHO, int(W * 0.50))
    bbox = gd.textbbox((0, 0), "声", font=font)
    gw, gh = bbox[2] - bbox[0], bbox[3] - bbox[1]
    gd.text(((W - gw) / 2 - bbox[0], (W - gh) / 2 - bbox[1]), "声", font=font, fill=255)
    seal = ImageChops.subtract(seal, glyph)
    # Inner border line like a real seal.
    border = Image.new("L", (W, W), 0)
    ImageDraw.Draw(border).rounded_rectangle([m + 34, m + 34, W - m - 34, W - m - 34],
                                             radius=int(W * 0.075), outline=255, width=14)
    seal = ImageChops.subtract(seal, border)
    # Uneven ink: knock out speckles so it reads as stamped.
    rng = np.random.default_rng(7)
    speck = (rng.random((W // 6, W // 6)) > 0.93).astype(np.uint8) * 255
    speck = Image.fromarray(speck).resize((W, W), Image.NEAREST).filter(ImageFilter.GaussianBlur(3))
    seal = ImageChops.subtract(seal, speck.point(lambda v: int(v * 0.8)))
    seal = seal.filter(ImageFilter.GaussianBlur(1.2))
    ink = Image.new("RGB", (W, W), (206, 44, 36))
    img = Image.composite(ink, img, seal)
    finish(img, path)


# 2 ─ 糸電話 (tin-can phone) --------------------------------------------------
def cup(draw: ImageDraw.ImageDraw, cx, cy, angle, scale, body, rim, shade):
    # A paper cup seen from the side: trapezoid + ellipse mouth, rotated.
    def rot(px, py):
        a = math.radians(angle)
        return (cx + px * math.cos(a) - py * math.sin(a), cy + px * math.sin(a) + py * math.cos(a))
    s = scale
    poly = [rot(-0.55 * s, -0.42 * s), rot(0.55 * s, -0.30 * s), rot(0.55 * s, 0.30 * s), rot(-0.55 * s, 0.42 * s)]
    draw.polygon(poly, fill=body)
    shade_poly = [rot(-0.55 * s, 0.10 * s), rot(0.55 * s, 0.08 * s), rot(0.55 * s, 0.30 * s), rot(-0.55 * s, 0.42 * s)]
    draw.polygon(shade_poly, fill=shade)
    # mouth (open end) on the -x side
    pts = [rot(-0.55 * s + 0.12 * s * math.cos(t), 0.42 * s * math.sin(t)) for t in np.linspace(0, 2 * math.pi, 60)]
    draw.polygon(pts, fill=rim)
    return rot(0.55 * s, 0)  # bottom centre: where the string attaches


def itodenwa(path: Path) -> None:
    img = dgradient((40, 30, 92), (18, 120, 140))
    d = ImageDraw.Draw(img)
    a = cup(d, W * 0.25, W * 0.30, 35, W * 0.22, (250, 247, 240), (255, 196, 120), (226, 220, 210))
    b = cup(d, W * 0.75, W * 0.70, 215, W * 0.22, (250, 247, 240), (255, 196, 120), (226, 220, 210))
    # String: straight line with a voice wave in the middle third.
    pts = []
    n = 400
    for i in range(n + 1):
        t = i / n
        x = a[0] + (b[0] - a[0]) * t
        y = a[1] + (b[1] - a[1]) * t
        mid = max(0.0, 1 - abs(t - 0.5) / 0.2)
        amp = W * 0.05 * mid
        nx, ny = -(b[1] - a[1]), (b[0] - a[0])
        ln = math.hypot(nx, ny)
        off = amp * math.sin(t * math.pi * 18)
        pts.append((x + nx / ln * off, y + ny / ln * off))
    d.line(pts, fill=(255, 255, 255), width=int(W * 0.012), joint="curve")
    finish(img, path)


# 3 ─ speech bubble that is a monitor ----------------------------------------
def bubble(path: Path) -> None:
    img = dgradient((255, 122, 89), (236, 60, 120))
    mask = Image.new("L", (W, W), 0)
    d = ImageDraw.Draw(mask)
    l, t, r, b = W * 0.16, W * 0.22, W * 0.84, W * 0.68
    d.rounded_rectangle([l, t, r, b], radius=int(W * 0.07), fill=255)
    # Tail drawn like a monitor stand that leans into a speech-bubble tail.
    d.polygon([(W * 0.40, b - 4), (W * 0.56, b - 4), (W * 0.34, W * 0.84)], fill=255)
    shadow = mask.filter(ImageFilter.GaussianBlur(28)).point(lambda v: int(v * 0.35))
    img = Image.composite(Image.new("RGB", (W, W), (90, 10, 40)), img, ImageChops.offset(shadow, 0, 18))
    img = Image.composite(Image.new("RGB", (W, W), (255, 251, 247)), img, mask)
    # Screen bezel and waveform.
    d2 = ImageDraw.Draw(img)
    d2.rounded_rectangle([l + 40, t + 40, r - 40, b - 40], radius=int(W * 0.045), fill=(32, 26, 48))
    cx, cy = W / 2, (t + b) / 2
    heights = [0.10, 0.20, 0.32, 0.18, 0.28, 0.14, 0.08]
    bw = W * 0.032
    gap = W * 0.024
    x0 = cx - (len(heights) * bw + (len(heights) - 1) * gap) / 2
    for i, h in enumerate(heights):
        hh = h * W * 0.55
        x = x0 + i * (bw + gap)
        col = (255, 150 + i * 12, 110 + i * 10)
        d2.rounded_rectangle([x, cy - hh / 2, x + bw, cy + hh / 2], radius=bw / 2, fill=col)
    finish(img, path)


# 4 ─ 円相 brush circle turning into a sound wave ----------------------------
def enso(path: Path) -> None:
    img = paper(base=(240, 234, 222), seed=3)
    ink = Image.new("L", (W, W), 0)
    d = ImageDraw.Draw(ink)
    rng = random.Random(4)
    cx, cy, R = W * 0.5, W * 0.52, W * 0.30
    start, end = math.radians(-60), math.radians(250)
    steps = 900
    for i in range(steps):
        u = i / steps
        a = start + (end - start) * u
        # Brush pressure: heavy start, thinning, dry tail.
        width = W * (0.075 * (1 - u) ** 0.6 + 0.012)
        r = R + W * 0.008 * math.sin(u * 7)
        x, y = cx + r * math.cos(a), cy + r * math.sin(a)
        for _ in range(3):
            jx, jy = rng.gauss(0, width * 0.08), rng.gauss(0, width * 0.08)
            rr = width / 2 * rng.uniform(0.85, 1.0)
            d.ellipse([x + jx - rr, y + jy - rr, x + jx + rr, y + jy + rr], fill=255)
    # The dry tail leaves the circle and becomes a voice wave.
    a = end
    x0, y0 = cx + R * math.cos(a), cy + R * math.sin(a)
    pts = []
    for i in range(240):
        u = i / 240
        x = x0 + W * 0.40 * u
        y = y0 - W * 0.02 * u + W * 0.045 * math.sin(u * math.pi * 5) * (1 - u) * (u ** 0.3) * 1.6
        pts.append((x, y))
    d.line(pts, fill=255, width=int(W * 0.010), joint="curve")
    # Dry-brush texture.
    rng2 = np.random.default_rng(5)
    dry = (rng2.random((W // 3, W // 3)) > 0.80).astype(np.uint8) * 255
    dry = Image.fromarray(dry).resize((W, W), Image.BILINEAR).filter(ImageFilter.GaussianBlur(1))
    ink = ImageChops.subtract(ink, dry.point(lambda v: int(v * 0.35)))
    ink = ink.filter(ImageFilter.GaussianBlur(1.5))
    img = Image.composite(Image.new("RGB", (W, W), (24, 22, 28)), img, ink)
    # Small vermilion dot = the voice.
    dd = ImageDraw.Draw(img)
    r = W * 0.035
    dd.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(214, 52, 40))
    finish(img, path)


def main(out_dir: str) -> None:
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    hanko(out / "1_hanko.png")
    itodenwa(out / "2_itodenwa.png")
    bubble(out / "3_bubble_monitor.png")
    enso(out / "4_enso.png")
    subprocess.run([sys.executable, str(Path(__file__).with_name("make_icon.py")), str(out / "5_orb.png")], check=True)
    # Contact sheet with rounded-corner previews like the home screen.
    names = ["1_hanko", "2_itodenwa", "3_bubble_monitor", "4_enso", "5_orb"]
    tile, pad = 300, 40
    sheet = Image.new("RGB", (pad + len(names) * (tile + pad), tile + 2 * pad + 50), (24, 24, 28))
    sd = ImageDraw.Draw(sheet)
    label_font = ImageFont.truetype(r"C:\Windows\Fonts\YuGothB.ttc", 26)
    labels = ["1 声の印", "2 糸電話", "3 吹き出しモニター", "4 円相", "5 オーブ"]
    for i, n in enumerate(names):
        im = Image.open(out / f"{n}.png").resize((tile, tile), Image.LANCZOS)
        m = Image.new("L", (tile, tile), 0)
        ImageDraw.Draw(m).rounded_rectangle([0, 0, tile, tile], radius=int(tile * 0.225), fill=255)
        x = pad + i * (tile + pad)
        sheet.paste(im, (x, pad), m)
        sd.text((x + tile / 2, pad + tile + 30), labels[i], font=label_font, fill=(235, 235, 240), anchor="mm")
    sheet.save(out / "sheet.png")
    print("wrote", out / "sheet.png")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "icon_concepts")
