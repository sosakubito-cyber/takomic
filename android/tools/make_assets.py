"""Builds the Android images from the shared design files (run from the repo root):

    python android/tools/make_assets.py

- launcher icons: the iOS app icon (legacy PNGs) and an adaptive icon (takoyaki on indigo)
- the takoyaki switch: raw batter (mic off) and cooked (mic on), WebP
"""
from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
RES = ROOT / "android/app/src/main/res"
ICON = ROOT / "ios/iPhoneMic/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
COOKED = ROOT / "design/takoyaki3d/takoyaki_cooked.png"
RAW = ROOT / "design/takoyaki3d/takoyaki_raw.png"

DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}


def save(img: Image.Image, path: Path, **kw) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path, **kw)


def main() -> None:
    icon = Image.open(ICON).convert("RGB")
    cooked = Image.open(COOKED).convert("RGBA")
    for name, f in DENSITIES.items():
        d = RES / f"mipmap-{name}"
        # Legacy icon (Android 7 and launchers without adaptive icons): the iOS artwork.
        save(icon.resize((round(48 * f),) * 2, Image.LANCZOS), d / "ic_launcher.png")
        # Adaptive icon foreground: 108 dp canvas, the takoyaki inside the 66 dp safe zone.
        canvas = round(108 * f)
        ball = round(70 * f)
        fg = Image.new("RGBA", (canvas, canvas), (0, 0, 0, 0))
        b = cooked.resize((ball, ball), Image.LANCZOS)
        fg.alpha_composite(b, ((canvas - ball) // 2, (canvas - ball) // 2))
        save(fg, d / "ic_launcher_foreground.png")
    # The adaptive icon's background is res/drawable/ic_launcher_background.xml (indigo + glow).
    for src, name in ((RAW, "takoyaki_raw"), (COOKED, "takoyaki_cooked")):
        img = Image.open(src).convert("RGBA").resize((640, 640), Image.LANCZOS)
        save(img, RES / f"drawable-nodpi/{name}.webp", quality=88, method=6)


if __name__ == "__main__":
    main()
