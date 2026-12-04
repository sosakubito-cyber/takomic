#!/bin/zsh
# Make mac/Resources/AppIcon.icns from the iOS app icon (1024 px), with the rounded-square
# mask macOS icons use. Run on the Mac when the iOS icon changes.
set -euo pipefail
cd "$(dirname "$0")"
SRC=../ios/iPhoneMic/Assets.xcassets/AppIcon.appiconset/icon-1024.png
TMP=$(mktemp -d)
SET="$TMP/AppIcon.iconset"
mkdir -p "$SET" Resources
# macOS app icons: 824 px artwork with ~185 px corner radius centered on a 1024 canvas.
swift - "$SRC" "$TMP/masked.png" <<'SWIFT'
import AppKit
let a = CommandLine.arguments
let src = NSImage(contentsOfFile: a[1])!
let size = 1024.0, inset = 100.0, radius = 185.0
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let rect = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
src.draw(in: rect)
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
SWIFT
for s in 16 32 128 256 512; do
  sips -z $s $s "$TMP/masked.png" --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$TMP/masked.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o Resources/AppIcon.icns
rm -rf "$TMP"
echo "wrote Resources/AppIcon.icns"
