"""Compose Blender takoyaki renders into the app icon and a review sheet.

Usage: python tools/compose_takoyaki.py [design/blender2]
  reads  cooked.png, raw.png, loop/0001..0048.png
  writes icon.png (1024, opaque, indigo seigaiha), loop.gif, preview.png
"""

import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

S = 1024
W = 2 * S  # supersample the wave pattern
yy, xx = np.mgrid[0:W, 0:W].astype(np.float32) / W


def seigaiha(img: Image.Image, color, alpha, scale=0.115, fill=(13, 20, 41)) -> Image.Image:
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
                d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], outline=(*color, alpha), width=int(W * 0.004))
    return Image.alpha_composite(img.convert("RGBA"), layer)


def wa_background(size=S, glow=True):
    img = Image.new("RGB", (W, W), (13, 20, 41))
    img = seigaiha(img, (110, 150, 210), 30).convert("RGB")
    arr = np.array(img, np.float32) / 255
    d = np.sqrt((xx - 0.5) ** 2 + (yy - 0.52) ** 2)
    arr = arr * (1 - 0.55 * np.clip(1 - d / 0.75, 0, 1)[..., None] ** 1.2)
    if glow:
        arr += (np.clip(1 - d / 0.62, 0, 1) ** 2.0)[..., None] * np.array([0.55, 0.26, 0.08]) * 0.7
    return Image.fromarray((np.clip(arr, 0, 1) * 255).astype(np.uint8)).resize((size, size), Image.LANCZOS)


def icon_background() -> Image.Image:
    """App icon: the app's opening screen, deep 藍 indigo with faint 青海波 waves and the warm
    heat glow of the takoyaki. (A bright navy was tried on 2026-11-27 and looked cheap.)"""
    fill = (14, 20, 41)                      # TakomicColor.ai
    img = seigaiha(Image.new("RGB", (W, W), fill), (115, 148, 217), 34, scale=0.14, fill=fill)
    arr = np.array(img.convert("RGB"), np.float32) / 255
    d = np.sqrt((xx - 0.5) ** 2 + (yy - 0.50) ** 2)
    g = (np.clip(1 - d / 0.72, 0, 1) ** 1.3)[..., None]
    arr = arr * (1 - 0.6 * g) + g * np.array([0.95, 0.45, 0.15]) * 0.95
    return Image.fromarray((np.clip(arr, 0, 1) * 255).astype(np.uint8)).resize((S, S), Image.LANCZOS)


def place(bg, fg, scale=0.98):
    fg = fg.convert("RGBA")
    n = int(bg.width * scale)
    fg = fg.resize((n, n), Image.LANCZOS)
    out = bg.convert("RGBA")
    out.alpha_composite(fg, ((bg.width - n) // 2, (bg.height - n) // 2))
    return out


def main(d):
    d = Path(d)
    cooked = Image.open(d / "cooked.png")
    # Ball size as in the first icon (1.0x); 1.3x was tried on 2026-11-27 and felt too big.
    cx, cy = 513, 505
    n = cooked.width
    big = cooked.convert("RGBA").crop((cx - n // 2, cy - n // 2, cx - n // 2 + n, cy - n // 2 + n))
    icon = icon_background().convert("RGBA")
    icon.alpha_composite(big.resize(icon.size, Image.LANCZOS))
    icon = icon.convert("RGB")
    icon.save(d / "icon.png")

    frames = sorted((d / "loop").glob("*.png"))
    if frames:
        bg = wa_background(512)
        gif = [place(bg, Image.open(f)).convert("RGB") for f in frames]
        gif[0].save(d / "loop.gif", save_all=True, append_images=gif[1:], duration=42, loop=0)

    # review sheet: icon (rounded) | ON on dark UI | OFF on dark UI
    tile, pad = 420, 40
    sheet = Image.new("RGB", (pad + 3 * (tile + pad), tile + 2 * pad + 50), (22, 24, 32))
    sd = ImageDraw.Draw(sheet)
    font = ImageFont.truetype(r"C:\Windows\Fonts\YuGothB.ttc", 26)
    mk = Image.new("L", (tile, tile), 0)
    ImageDraw.Draw(mk).rounded_rectangle([0, 0, tile, tile], radius=int(tile * 0.225), fill=255)
    sheet.paste(icon.resize((tile, tile), Image.LANCZOS), (pad, pad), mk)
    ui = wa_background(tile, glow=False)
    for i, name in enumerate(["cooked.png", "raw.png"], start=1):
        sheet.paste(place(ui, Image.open(d / name), scale=0.9).convert("RGB"), (pad + i * (tile + pad), pad))
    for i, label in enumerate(["アイコン", "ON（送信中）", "OFF（待機）"]):
        sd.text((pad + i * (tile + pad) + tile / 2, pad + tile + 28), label, font=font, fill=(235, 235, 240), anchor="mm")
    sheet.save(d / "preview.png")
    print("wrote", d / "icon.png", d / "preview.png")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parents[1] / "design" / "blender2")
