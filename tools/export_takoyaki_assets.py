"""Export the Blender takoyaki icon into the iOS app and the Windows host.

Usage: python tools/export_takoyaki_assets.py [design/blender2]
  ios/iPhoneMic/Assets.xcassets/AppIcon.appiconset/icon-1024.png
  windows/Takomic.Host/takomic.ico

The in-app takoyaki is drawn live in 3D: see tools/export_takoyaki_model.py.
"""

import sys
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
SRC = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "design" / "blender2"


def main():
    icon = Image.open(SRC / "icon.png").convert("RGB")
    icon.save(ROOT / "ios" / "iPhoneMic" / "Assets.xcassets" / "AppIcon.appiconset" / "icon-1024.png")

    # Windows: rounded square, like the iOS home-screen shape.
    big = icon.resize((256, 256), Image.LANCZOS).convert("RGBA")
    mask = Image.new("L", (256 * 4, 256 * 4), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, 256 * 4 - 1, 256 * 4 - 1], radius=int(256 * 4 * 0.2), fill=255)
    big.putalpha(mask.resize((256, 256), Image.LANCZOS))
    ico = ROOT / "windows" / "Takomic.Host" / "takomic.ico"
    big.save(ico, sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
    print("wrote", ico)


if __name__ == "__main__":
    main()
