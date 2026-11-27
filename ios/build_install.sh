#!/bin/zsh
# Build, sign and install iPhone Mic on a paired iPhone, then launch it.
# Usage (on the Mac, or via `ssh -t mac`):  ios/build_install.sh <device UDID>
#   List devices: xcrun devicectl list devices
# Over SSH the login keychain is locked, so this asks for the Mac login
# password once (typed by you into the terminal; never stored).
set -euo pipefail
export PATH=/opt/homebrew/bin:$PATH
cd "$(dirname "$0")"
DEVICE=${1:?usage: build_install.sh <device UDID>}

if ! security show-keychain-info ~/Library/Keychains/login.keychain-db >/dev/null 2>&1; then
  echo "Unlocking the login keychain for code signing:"
  security unlock-keychain ~/Library/Keychains/login.keychain-db
fi

xcodegen generate -q
xcodebuild -project iPhoneMic.xcodeproj -scheme iPhoneMic -configuration Release \
  -destination "generic/platform=iOS" -derivedDataPath build \
  -allowProvisioningUpdates build -quiet
echo "BUILD OK"

xcrun devicectl device install app --device "$DEVICE" \
  build/Build/Products/Release-iphoneos/Takomic.app
xcrun devicectl device process launch --device "$DEVICE" jp.shibehasu.koemic || \
  echo "(installed; launch it from the home screen if it did not open)"
echo "INSTALL OK"
