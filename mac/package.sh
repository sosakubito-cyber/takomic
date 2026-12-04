#!/bin/zsh
# Package build/Takomic.app and build/TakomicAudio.driver into an installer.
#
#   mac/package.sh              Developer ID Installer signature, notarized and stapled:
#                               build/Takomic-<version>.pkg (needs `remote.sh release` first;
#                               run it through the agent: `remote.sh package`)
#   UNSIGNED=1 mac/package.sh   unsigned build/Takomic-<version>-dev.pkg for local testing only
#
# Notarization uses the team App Store Connect API key through secrets-run (profile "takomic",
# see notary.py), or a notarytool keychain profile when NOTARY_PROFILE is set.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(cat VERSION)
TEAM=J8KL9H5KRL
OUT=build
PKGID=jp.shibehasu.takomic.mac.pkg
STAGE="$OUT/pkgroot"

[[ -d "$OUT/Takomic.app" && -d "$OUT/TakomicAudio.driver" ]] || { echo "build first (mac/build.sh)"; exit 1; }
if [[ "${UNSIGNED:-0}" != "1" ]]; then
  codesign -dv "$OUT/Takomic.app" 2>&1 | grep -q "Authority=Developer ID Application" ||
    { echo "build/Takomic.app is not signed with Developer ID (run: remote.sh release)"; exit 1; }
fi

rm -rf "$STAGE" "$OUT/Takomic-component.pkg"
mkdir -p "$STAGE/Applications" "$STAGE/Library/Audio/Plug-Ins/HAL"
ditto "$OUT/Takomic.app" "$STAGE/Applications/Takomic.app"
ditto "$OUT/TakomicAudio.driver" "$STAGE/Library/Audio/Plug-Ins/HAL/TakomicAudio.driver"

# Install exactly into /Applications: without this, Installer "relocates" the app to any other
# copy with the same bundle id it finds (for example a build folder).
pkgbuild --analyze --root "$STAGE" "$OUT/components.plist" >/dev/null
n=$(/usr/libexec/PlistBuddy -c "Print" "$OUT/components.plist" | grep -c "RootRelativeBundlePath")
for (( i = 0; i < n; i++ )); do
  /usr/libexec/PlistBuddy -c "Delete :$i:BundleIsRelocatable" "$OUT/components.plist" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Add :$i:BundleIsRelocatable bool false" "$OUT/components.plist"
done

chmod 755 pkg/scripts/preinstall pkg/scripts/postinstall
pkgbuild --root "$STAGE" --component-plist "$OUT/components.plist" --scripts pkg/scripts \
  --identifier "$PKGID" --version "$VERSION" --install-location / "$OUT/Takomic-component.pkg"
sed "s/__VERSION__/$VERSION/" pkg/distribution.xml > "$OUT/distribution.xml"
productbuild --distribution "$OUT/distribution.xml" --resources pkg/resources --package-path "$OUT" \
  "$OUT/Takomic-unsigned.pkg"
rm -rf "$STAGE" "$OUT/Takomic-component.pkg" "$OUT/components.plist" "$OUT/distribution.xml"

if [[ "${UNSIGNED:-0}" == "1" ]]; then
  mv -f "$OUT/Takomic-unsigned.pkg" "$OUT/Takomic-$VERSION-dev.pkg"
  echo "built $OUT/Takomic-$VERSION-dev.pkg (unsigned, for testing on this Mac only)"
  exit 0
fi

INSTALLER_ID=$(security find-identity -v | awk -v t="($TEAM)" '/Developer ID Installer:/ && index($0, t) { print $2; exit }')
[[ -n "$INSTALLER_ID" ]] || { echo "no Developer ID Installer identity for team $TEAM in the keychain"; exit 3; }
PKG="$OUT/Takomic-$VERSION.pkg"
productsign --sign "$INSTALLER_ID" --timestamp "$OUT/Takomic-unsigned.pkg" "$PKG"
rm -f "$OUT/Takomic-unsigned.pkg"
pkgutil --check-signature "$PKG"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$PKG" --keychain-profile "$NOTARY_PROFILE" --wait
else
  # The team App Store Connect API key from the secrets-toolkit profile "takomic" (see notary.py).
  "$HOME/.local/bin/secrets-run" takomic -- /opt/homebrew/bin/python3 notary.py submit "$PKG"
fi
xcrun stapler staple "$PKG"
xcrun stapler validate "$PKG"
spctl --assess --type install -vv "$PKG"
shasum -a 256 "$PKG" | tee "$PKG.sha256"
echo "PACKAGE OK: $PKG"
