#!/bin/zsh
# Remove Takomic for Mac. Run in Terminal: zsh uninstall.sh   (asks for your password once)
#   --all   also delete paired phones, the host certificate and its key, and logs
set -u
echo "Removing Takomic (the app and the Takomic Microphone driver)…"
pkill -x Takomic 2>/dev/null
osascript -e 'tell application "System Events" to delete login item "Takomic"' >/dev/null 2>&1
sudo /bin/sh -c '
  rm -rf /Applications/Takomic.app /Library/Audio/Plug-Ins/HAL/TakomicAudio.driver
  pkgutil --forget jp.shibehasu.takomic.mac.pkg >/dev/null 2>&1
  killall coreaudiod 2>/dev/null
  true'
if [[ "${1:-}" == "--all" ]]; then
  rm -rf "$HOME/Library/Application Support/Takomic" "$HOME/Library/Logs/Takomic"
  defaults delete jp.shibehasu.takomic.mac >/dev/null 2>&1
  while security delete-key -l "Takomic host key" >/dev/null 2>&1; do :; done
  while security delete-certificate -c "Takomic " >/dev/null 2>&1; do :; done
  echo "Also removed paired phones, the host key and logs."
fi
echo "Done."
