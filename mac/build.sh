#!/bin/zsh
# Build Takomic for Mac: the menu bar app (build/Takomic.app) and the HAL plug-in
# (build/TakomicAudio.driver), both universal (arm64 + x86_64).
#
#   mac/build.sh                  debug build, ad-hoc signed (no keychain needed; works over SSH)
#   mac/build.sh --test           also builds and runs the plug-in test (no admin rights needed)
#   mac/build.sh --release --sign "Developer ID Application: …"   hardened runtime, timestamped
#   mac/build.sh --sign "Apple Development: …"                    debug build with a stable signature
#
# Signing with a real identity needs the unlocked login keychain, so run it through the build
# agent (mac/remote.sh), which lives in the logged-in GUI session.
set -euo pipefail
cd "$(dirname "$0")"

VERSION=$(cat VERSION)
BUILD=${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}
MODE=debug
SIGN=-
RUN_TEST=0
while (( $# )); do
  case "$1" in
    --release) MODE=release ;;
    --sign) SIGN="$2"; shift ;;
    --test) RUN_TEST=1 ;;
    *) echo "unknown option $1"; exit 2 ;;
  esac
  shift
done

OUT=${OUT:-build}
MIN_OS=13.0
mkdir -p "$OUT"

sign() { # sign <path> [entitlements]
  local args=(--force --sign "$SIGN")
  if [[ "$SIGN" != "-" ]]; then args+=(--options runtime); fi
  if [[ "$MODE" == "release" ]]; then args+=(--timestamp); fi
  if [[ -n "${2:-}" ]]; then args+=(--entitlements "$2"); fi
  codesign "${args[@]}" "$1"
}

# --- HAL plug-in --------------------------------------------------------------------------
DRV="$OUT/TakomicAudio.driver"
rm -rf "$DRV"
mkdir -p "$DRV/Contents/MacOS"
clang -arch arm64 -arch x86_64 -mmacosx-version-min=$MIN_OS -bundle -O2 -Wall -Wextra -Werror \
  -fvisibility=hidden -framework CoreFoundation \
  Driver/TakomicAudio.c -o "$DRV/Contents/MacOS/TakomicAudio"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Driver/Info.plist > "$DRV/Contents/Info.plist"
sign "$DRV"
echo "built $DRV"

if (( RUN_TEST )); then
  clang -O1 -Wall -framework CoreFoundation Driver/driver_test.c -o "$OUT/driver_test"
  "$OUT/driver_test" "$DRV"
fi

# --- Menu bar app -------------------------------------------------------------------------
[[ -d App ]] || exit 0
APP="$OUT/Takomic.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
SWIFT_FLAGS=(-O -whole-module-optimization -swift-version 5)
[[ "$MODE" == "debug" ]] && SWIFT_FLAGS=(-Onone -g -D DEBUG -swift-version 5)
for arch in arm64 x86_64; do
  swiftc "${SWIFT_FLAGS[@]}" -target $arch-apple-macos$MIN_OS -parse-as-library \
    -module-name Takomic App/*.swift -o "$OUT/Takomic-$arch"
done
lipo -create "$OUT/Takomic-arm64" "$OUT/Takomic-x86_64" -output "$APP/Contents/MacOS/Takomic"
rm -f "$OUT/Takomic-arm64" "$OUT/Takomic-x86_64"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" App/Info.plist > "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
for lang in en ja; do # lets macOS offer a per-app language (the strings themselves are in the code)
  mkdir -p "$APP/Contents/Resources/$lang.lproj"
  printf '/* Takomic */
' > "$APP/Contents/Resources/$lang.lproj/InfoPlist.strings"
done
[[ -f Resources/MenuIcon.png ]] && cp Resources/MenuIcon*.png "$APP/Contents/Resources/"
sign "$APP" App/Takomic.entitlements
echo "built $APP ($MODE, $VERSION build $BUILD, signed with: $SIGN)"
