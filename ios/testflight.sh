#!/bin/zsh
# Archive Takomic and upload it to App Store Connect (TestFlight).
# Usage (on the Mac, or via `ssh -t mac`):  ios/testflight.sh
#   UPLOAD_ONLY=1 ios/testflight.sh   -> re-upload the last archive only
# The app record must exist in App Store Connect before the upload step;
# the script pauses before uploading so it can be created on the first run.
set -euo pipefail
export PATH=/opt/homebrew/bin:$PATH
cd "$(dirname "$0")"

if ! security show-keychain-info ~/Library/Keychains/login.keychain-db >/dev/null 2>&1; then
  echo "Unlocking the login keychain for code signing:"
  security unlock-keychain ~/Library/Keychains/login.keychain-db
fi

if [[ "${UPLOAD_ONLY:-0}" == "1" && -d build/Takomic.xcarchive ]]; then
  # Retry just the upload of the existing archive (e.g. after a server timeout).
  BUILD=$(/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleVersion" build/Takomic.xcarchive/Info.plist)
  SKIP_PAUSE=1
else
  BUILD=$(date +%Y%m%d%H%M)
  xcodegen generate -q
  rm -rf build/Takomic.xcarchive build/export
  xcodebuild -project iPhoneMic.xcodeproj -scheme iPhoneMic -configuration Release \
    -destination "generic/platform=iOS" -archivePath build/Takomic.xcarchive \
    -allowProvisioningUpdates CURRENT_PROJECT_VERSION="$BUILD" archive -quiet
  echo "ARCHIVE OK (build $BUILD)"
fi

if [[ "${SKIP_PAUSE:-0}" != "1" ]]; then
  echo "Make sure the app record exists in App Store Connect, then press Enter to upload."
  read -r _
fi

cat > build/ExportOptions.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>J8KL9H5KRL</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

xcodebuild -exportArchive -archivePath build/Takomic.xcarchive \
  -exportOptionsPlist build/ExportOptions.plist -exportPath build/export \
  -allowProvisioningUpdates
echo "UPLOAD OK (build $BUILD) - it appears in TestFlight after processing (usually 5-30 min)"
