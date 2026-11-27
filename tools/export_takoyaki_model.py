"""Prepare the real-time takoyaki for the iOS app (SceneKit).

Usage:
  blender -b --factory-startup -P tools/blender_takoyaki.py -- design/blender2 --only export
  python tools/export_takoyaki_model.py [design/blender2]

Reads  <dir>/model/takoyaki.usdc and the baked maps (cooked_/raw_ color, rough, normal)
Writes ios/iPhoneMic/Takoyaki3D/
  takoyaki.usdc                    ball, mayo, aonori, Flake_00..10 (Y up, metres = ball radius 1)
  tako_cooked_color.jpg ...        ball maps, sauce painted in; *_coat.jpg = where the sauce shines
  tako_raw_color.jpg ...           the plain grilled ball (mic off)
  tako_katsuobushi.jpg             fibre texture for the shavings
  tako_env.jpg                     a soft studio for reflections (window lights like the Blender scene)
"""

import shutil
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SRC = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "design" / "blender2"
OUT = ROOT / "ios" / "iPhoneMic" / "Takoyaki3D"


def jpg(img: Image.Image, name: str, size=None, q=86):
    if size:
        img = img.resize(size, Image.LANCZOS)
    img.convert("RGB").save(OUT / name, "JPEG", quality=q, optimize=True)


def ball_maps(prefix: str, coat_max: float):
    m = SRC / "model"
    jpg(Image.open(m / f"{prefix}_color.png"), f"tako_{prefix}_color.jpg", (2048, 1024))
    rough = Image.open(m / f"{prefix}_rough.png").convert("L")
    jpg(rough, f"tako_{prefix}_rough.jpg", (1024, 512), q=90)
    # Sauce is the smooth part (roughness 0.22) of a 0.46 crust: let it carry the clear coat.
    r = np.asarray(rough, np.float32) / 255
    coat = np.clip((0.44 - r) / 0.20, 0, 1) * coat_max
    jpg(Image.fromarray((coat * 255).astype(np.uint8)), f"tako_{prefix}_coat.jpg", (1024, 512), q=90)
    jpg(Image.open(m / f"{prefix}_normal.png"), f"tako_{prefix}_normal.jpg", (2048, 1024), q=92)


def katsuobushi():
    """Shaved bonito: reddish-brown fibres along the length (U) on pale tan, like the shader."""
    rng = np.random.default_rng(4)
    w, h = 512, 128
    base = rng.random((h // 16, w // 2)).astype(np.float32)
    n = np.asarray(Image.fromarray((base * 255).astype(np.uint8)).resize((w, h), Image.BICUBIC), np.float32) / 255
    fine = rng.random((h // 4, w)).astype(np.float32)
    n = 0.7 * n + 0.3 * np.asarray(Image.fromarray((fine * 255).astype(np.uint8)).resize((w, h), Image.BICUBIC), np.float32) / 255
    t = np.clip((n - 0.30) / 0.45, 0, 1)[..., None]
    dark = np.array([196, 142, 112], np.float32)     # sRGB of the shader's fibre colour
    pale = np.array([247, 224, 196], np.float32)
    img = dark * (1 - t) + pale * t
    jpg(Image.fromarray(img.astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.6)), "tako_katsuobushi.jpg", q=88)


def environment():
    """Equirectangular studio: dim blue-grey room, a big warm window upper left (the key light),
    warm rim behind, and two small bright panels in front that put glints on the sauce."""
    w, h = 1024, 512
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    lon = (xx / w) * 2 * np.pi - np.pi          # 0 = straight ahead of the camera (-Z in SceneKit)
    lat = np.pi / 2 - (yy / h) * np.pi
    img = np.zeros((h, w, 3), np.float32)
    img += np.array([0.10, 0.11, 0.14]) * (0.6 + 0.4 * np.clip(lat / 1.2, 0, 1))[..., None]

    def panel(lon0, lat0, wl, hl, color, gain):
        d = np.maximum(np.abs(((lon - lon0 + np.pi) % (2 * np.pi)) - np.pi) / wl, np.abs(lat - lat0) / hl)
        img[...] += (np.clip(1.6 - d * 1.6, 0, 1) ** 2)[..., None] * np.array(color) * gain

    panel(np.radians(-145), np.radians(45), 0.55, 0.35, [1.0, 0.88, 0.74], 2.2)    # key, upper left front
    panel(np.radians(40), np.radians(30), 0.45, 0.30, [1.0, 0.78, 0.58], 1.4)      # rim, behind right
    panel(np.radians(135), np.radians(18), 0.22, 0.10, [1.0, 0.96, 0.92], 2.6)     # glint right
    panel(np.radians(-125), np.radians(16), 0.16, 0.08, [1.0, 0.94, 0.88], 2.0)    # glint left
    img = np.clip(img, 0, 1) ** (1 / 2.2)
    jpg(Image.fromarray((img * 255).astype(np.uint8)), "tako_env.jpg", q=90)


def main():
    if OUT.exists():
        shutil.rmtree(OUT)
    OUT.mkdir(parents=True)
    shutil.copy(SRC / "model" / "takoyaki.usdc", OUT / "takoyaki.usdc")
    ball_maps("cooked", 1.0)
    ball_maps("raw", 0.25)
    katsuobushi()
    environment()
    total = sum(p.stat().st_size for p in OUT.iterdir())
    print(f"wrote {len(list(OUT.iterdir()))} files to {OUT} ({total / 1e6:.2f} MB)")


if __name__ == "__main__":
    main()
