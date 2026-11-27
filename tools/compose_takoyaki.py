"""Compose Blender takoyaki renders into the app icon and a review sheet.

Usage: python tools/compose_takoyaki.py <render_dir>
  reads  cooked.png, raw.png, loop/0001..0048.png
  writes icon.png (1024, opaque, indigo seigaiha), loop.gif, preview.png
"""

import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

sys.path.insert(0, str(Path(__file__).parent))
import make_icon_takoyaki as base  # noqa: E402  (seigaiha pattern, W = 2048)

S = 1024


def wa_background(size=S, glow=True):
    W = base.W
    img = Image.new("RGB", (W, W), (13, 20, 41))
    img = base.seigaiha(img, (110, 150, 210), 30).convert("RGB")
    arr = np.array(img, np.float32) / 255
    yy, xx = base.yy, base.xx
    d = np.sqrt((xx - 0.5) ** 2 + (yy - 0.52) ** 2)
    arr = arr * (1 - 0.55 * np.clip(1 - d / 0.75, 0, 1)[..., None] ** 1.2)
    if glow:
        arr += (np.clip(1 - d / 0.62, 0, 1) ** 2.0)[..., None] * np.array([0.55, 0.26, 0.08]) * 0.7
    return Image.fromarray((np.clip(arr, 0, 1) * 255).astype(np.uint8)).resize((size, size), Image.LANCZOS)


def icon_background(size=S):
    """App icon: the app's opening screen, deep 藍 indigo with faint 青海波 waves and the warm
    heat glow of the takoyaki. (A bright navy was tried on 2026-11-27 and looked cheap.)"""
    W = base.W
    fill = (14, 20, 41)                      # TakomicColor.ai
    img = base.seigaiha(Image.new("RGB", (W, W), fill), (115, 148, 217), 34, scale=0.14, fill=fill, width=0.004)
    arr = np.array(img.convert("RGB"), np.float32) / 255
    d = np.sqrt((base.xx - 0.5) ** 2 + (base.yy - 0.50) ** 2)
    g = (np.clip(1 - d / 0.72, 0, 1) ** 1.3)[..., None]
    arr = arr * (1 - 0.6 * g) + g * np.array([0.95, 0.45, 0.15]) * 0.95
    return Image.fromarray((np.clip(arr, 0, 1) * 255).astype(np.uint8)).resize((size, size), Image.LANCZOS)


def place(bg, fg, scale=0.98, dy=0.0):
    fg = fg.convert("RGBA")
    n = int(bg.width * scale)
    fg = fg.resize((n, n), Image.LANCZOS)
    out = bg.convert("RGBA")
    out.alpha_composite(fg, ((bg.width - n) // 2, int((bg.height - n) // 2 + dy * bg.height)))
    return out


def main(d):
    d = Path(d)
    cooked = Image.open(d / "cooked.png")
    # The ball fills the icon: crop around it (1.3x) rather than shrinking the whole render.
    z, cx, cy = 1.30, 513, 505
    n = int(cooked.width / z)
    big = cooked.convert("RGBA").crop((cx - n // 2, cy - n // 2, cx - n // 2 + n, cy - n // 2 + n))
    icon = icon_background().convert("RGBA")
    icon.alpha_composite(big.resize(icon.size, Image.LANCZOS))
    icon = icon.convert("RGB")
    icon.save(d / "icon.png")

    frames = sorted((d / "loop").glob("*.png"))
    bg = wa_background(512)
    gif = [place(bg, Image.open(f)).convert("RGB") for f in frames]
    if gif:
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
    for i, (name, label) in enumerate([("cooked.png", "ON（送信中）"), ("raw.png", "OFF（待機）")], start=1):
        sheet.paste(place(ui, Image.open(d / name), scale=0.9).convert("RGB"), (pad + i * (tile + pad), pad))
    for i, label in enumerate(["アイコン", "ON（送信中）", "OFF（待機）"]):
        sd.text((pad + i * (tile + pad) + tile / 2, pad + tile + 28), label, font=font, fill=(235, 235, 240), anchor="mm")
    sheet.save(d / "preview.png")
    print("wrote", d / "icon.png", d / "loop.gif", d / "preview.png")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "design/blender")
