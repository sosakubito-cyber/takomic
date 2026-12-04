"""Takomic for Windows: tray icon frames (a takoyaki; steam rises while audio is received).

Makes, from the Blender render design/blender2/icon_single.png:
  windows/Takomic.Host/tray/tray_idle.ico        the ball, no steam (16/20/24/32 px)
  windows/Takomic.Host/tray/tray_steam{0..3}.ico steam loop, shown at 4 fps while receiving
  windows/Takomic.Host/tray/header_idle.png      the same art at 96 px for the main window
  windows/Takomic.Host/tray/header_steam{0..3}.png
  design/windows-0.2.6/tray_frames_sheet.png     enlarged sheet on light and dark taskbars

Each size is drawn on its own (8x supersampled, then reduced), not scaled down from 32 px,
so the 16 px frames stay crisp. The steam is white with a soft grey edge so it reads on both
the light and the dark Windows taskbar.

Usage: python tools/make_tray_icons.py
"""

import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "design" / "blender2" / "icon_single.png"
OUT = ROOT / "windows" / "Takomic.Host" / "tray"
SHEET = ROOT / "design" / "windows-0.2.6" / "tray_frames_sheet.png"

SIZES = [16, 20, 24, 32]
STEAM_FRAMES = 4
SS = 8  # supersampling

# Where the ball sits, in units of the icon size (x0, y0, x1, y1). It leaves room above for steam,
# and stays in the same place in every frame so nothing jumps when the steam starts.
BALL = (0.03, 0.14, 0.97, 1.0)
WISPS_X = (0.30, 0.50, 0.70)


def load_ball() -> Image.Image:
    im = Image.open(SRC).convert("RGBA")
    # The render carries a faint contact shadow over the whole frame: keep only the ball itself.
    a = im.getchannel("A").point(lambda v: 0 if v < 200 else min(255, (v - 200) * 255 // 40))
    im.putalpha(a)
    return im.crop(a.getbbox())


def draw_ball(canvas: Image.Image, ball: Image.Image, size_px: int) -> None:
    W = canvas.width
    x0, y0, x1, y1 = (int(v * W) for v in BALL)
    bw, bh = x1 - x0, y1 - y0
    scale = min(bw / ball.width, bh / ball.height)
    b = ball.resize((max(1, int(ball.width * scale)), max(1, int(ball.height * scale))), Image.LANCZOS)
    if size_px <= 24:
        # Small sizes: a little brighter so the dark sauce does not vanish on a dark taskbar.
        r, g, bl, a = b.split()
        lift = lambda v: min(255, int(v * 1.18 + 10))
        b = Image.merge("RGBA", (r.point(lift), g.point(lift), bl.point(lift), a))
    bx = x0 + (bw - b.width) // 2
    by = y1 - b.height
    # A thin soft rim of light around the ball: keeps the silhouette on dark taskbars.
    rim = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    mask = Image.new("L", canvas.size, 0)
    mask.paste(b.getchannel("A"), (bx, by))
    grown = mask.filter(ImageFilter.MaxFilter(max(3, (SS // 2) * 2 + 1)))
    rim.putalpha(grown.point(lambda v: v * 90 // 255))
    rim_rgb = Image.new("RGBA", canvas.size, (240, 214, 170, 0))
    rim_rgb.putalpha(rim.getchannel("A"))
    canvas.alpha_composite(rim_rgb)
    canvas.alpha_composite(b, (bx, by))


def draw_steam(canvas: Image.Image, frame: int, size_px: int) -> None:
    """Three wavy wisps rising from the top of the ball; each fades as it goes up."""
    W = canvas.width
    t = frame / STEAM_FRAMES
    base, top, length = 0.36, 0.0, 0.28
    lw = max(1.1, 1.15 * size_px / 18) * SS  # stroke width in supersampled pixels
    edge = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    core = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    de, dc = ImageDraw.Draw(edge), ImageDraw.Draw(core)
    for i, x in enumerate(WISPS_X):
        p = (t + i * 0.37) % 1.0
        y0 = base - p * 0.22
        y1 = max(top + 0.02, y0 - length)
        pts = []
        y = y0
        while y >= y1:
            sway = 0.04 * math.sin((base - y) * 14 + (t + i * 0.3) * 2 * math.pi)
            pts.append(((x + sway) * W, y * W))
            y -= 0.02
        if len(pts) < 2:
            continue
        alpha = int(255 * (1 - p * 0.55))
        de.line(pts, fill=(70, 72, 84, int(alpha * 0.42)), width=int(lw * 1.8), joint="curve")
        dc.line(pts, fill=(255, 252, 244, alpha), width=int(lw), joint="curve")
        for (px, py) in (pts[0], pts[-1]):  # round caps
            r1, r2 = lw * 0.9, lw * 0.5
            de.ellipse([px - r1, py - r1, px + r1, py + r1], fill=(70, 72, 84, int(alpha * 0.42)))
            dc.ellipse([px - r2, py - r2, px + r2, py + r2], fill=(255, 252, 244, alpha))
    canvas.alpha_composite(edge.filter(ImageFilter.GaussianBlur(SS * 0.35)))
    canvas.alpha_composite(core)


def render(ball: Image.Image, size_px: int, frame) -> Image.Image:
    W = size_px * SS
    c = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    draw_ball(c, ball, size_px)
    if frame is not None:
        draw_steam(c, frame, size_px)
    return c.resize((size_px, size_px), Image.LANCZOS)


def save_ico(path: Path, images) -> None:
    images = sorted(images, key=lambda im: im.width)
    biggest = images[-1]
    biggest.save(path, format="ICO", sizes=[(im.width, im.height) for im in images],
                 append_images=images[:-1])


def sheet(frames) -> Image.Image:
    """frames: list of (label, {size: image}). Light and dark taskbar backgrounds, x1 and x8."""
    zoom = 8
    names = [label for label, _ in frames]
    cell = 32 * zoom + 80
    pad = 24
    rows = [("Light taskbar", (243, 243, 243), (30, 30, 30)), ("Dark taskbar", (32, 32, 32), (235, 235, 235))]
    width = pad + len(frames) * cell
    height = pad + len(rows) * (cell + 120)
    out = Image.new("RGB", (width, height), (255, 255, 255))
    d = ImageDraw.Draw(out)
    try:
        font = ImageFont.truetype("segoeui.ttf", 18)
    except OSError:
        font = ImageFont.load_default()
    y = pad
    for title, bg, fg in rows:
        d.rectangle([0, y - pad // 2, width, y + cell + 110], fill=bg)
        d.text((pad, y - 6), title + "   (each frame: 32 px enlarged x8; below it 16 / 20 / 24 / 32 px at actual size)", fill=fg, font=font)
        for col, (label, imgs) in enumerate(frames):
            x = pad + col * cell
            big = imgs[32].resize((32 * zoom, 32 * zoom), Image.NEAREST)
            out.paste(big, (x, y + 24), big)
            d.text((x, y + 24 + 32 * zoom + 4), label, fill=fg, font=font)
            sx = x
            for s in SIZES:  # actual size, like on the taskbar
                out.paste(imgs[s], (sx, y + 24 + 32 * zoom + 34), imgs[s])
                sx += s + 14
        y += cell + 120
    return out


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    SHEET.parent.mkdir(parents=True, exist_ok=True)
    ball = load_ball()
    frames = []
    for name, frame in [("idle", None)] + [(f"steam{i}", i) for i in range(STEAM_FRAMES)]:
        imgs = {s: render(ball, s, frame) for s in SIZES}
        save_ico(OUT / f"tray_{name}.ico", list(imgs.values()))
        render(ball, 96, frame).save(OUT / f"header_{name}.png")
        frames.append((name, imgs))
        print("wrote", f"tray_{name}.ico", f"header_{name}.png")
    sheet(frames).save(SHEET)
    print("wrote", SHEET.relative_to(ROOT))


if __name__ == "__main__":
    main()
