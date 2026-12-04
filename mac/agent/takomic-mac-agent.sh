#!/bin/zsh
# Runs inside the Mac's logged-in (GUI) session via a LaunchAgent, where the login keychain is
# already unlocked, so code signing needs no password. Same pattern as ios/agent/.
# It only accepts a fixed set of jobs written to the request file by mac/remote.sh:
#   dev        -> mac/build.sh --test --sign <Apple Development identity of team J8KL9H5KRL>
#   release    -> mac/build.sh --release --test --sign "Developer ID Application: … (J8KL9H5KRL)"
#   package    -> mac/package.sh (pkgbuild, productsign, notarize, staple)
#   notary-shape | notary-check -> mac/notary.py (field names only / notarytool history)
#   notary-store -> save the key as notarytool profile takomic-notary
#   devid-certs -> mac/devid_certs.py (Developer ID certificates via the App Store Connect API)
#   devid-import -> mac/devid_csr.py import (keys made by `devid_csr.py csr` + downloaded .cer)
#   reset-host -> quit Takomic, delete its host key/certificate and pairings (before a re-signed install)
#   notary-pull -> copy the API key item's notes from Bitwarden to the keychain (secret-pull)
set -u
export PATH=$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
REPO="$HOME/Projects/takomic-mac"
Q="$HOME/Library/Application Support/TakomicMacBuild"
REQ="$Q/request"
LOG="$Q/job.log"
DONE="$Q/done"
TEAM=J8KL9H5KRL

[[ -f "$REQ" ]] || exit 0
job=$(head -n 1 "$REQ" | tr -d '\r')
rm -f "$REQ" "$DONE"
: > "$LOG"

identity() { # identity <kind>: the SHA-1 of the first valid identity of that kind for our team
  security find-identity -v -p codesigning | awk -v k="$1" -v t="($TEAM)" \
    'index($0, k) && index($0, t) { print $2; exit }'
}

run() {
  echo "== $(date '+%F %T') job: $job" >> "$LOG"
  cd "$REPO/mac" || return 1
  case "$job" in
    dev)
      id=$(identity "Apple Development:")
      # Our team's development certificate is issued to a person, so match the team in OU instead.
      [[ -n "$id" ]] || id=$(security find-identity -v -p codesigning | awk '/Apple Development: Yuki Ueda/ { print $2; exit }')
      [[ -n "$id" ]] || { echo "no Apple Development identity" >> "$LOG"; return 3; }
      ./build.sh --test --sign "$id" >> "$LOG" 2>&1 ;;
    release)
      id=$(identity "Developer ID Application:")
      [[ -n "$id" ]] || { echo "no Developer ID Application identity for team $TEAM in the keychain" >> "$LOG"; return 3; }
      ./build.sh --release --test --sign "$id" >> "$LOG" 2>&1 ;;
    package)
      ./package.sh >> "$LOG" 2>&1 ;;
    notary-shape)
      "$HOME/.local/bin/secrets-run" takomic -- /opt/homebrew/bin/python3 notary.py shape >> "$LOG" 2>&1 ;;
    notary-pull)
      # Copy the API key item's notes (issuer id etc.) from Bitwarden into the keychain.
      "$HOME/.local/bin/secret-pull" bundle/app-store-connect/fushigi-touch-ci         bundle-notes/app-store-connect/fushigi-touch-ci --notes >> "$LOG" 2>&1 ;;
    notary-store)
      secrets-run takomic -- /opt/homebrew/bin/python3 notary.py store >> "$LOG" 2>&1 ;;
    devid-certs)
      secrets-run takomic -- "$REPO/.venv/bin/python" devid_certs.py >> "$LOG" 2>&1 ;;
    devid-import)
      "$REPO/.venv/bin/python" devid_csr.py import >> "$LOG" 2>&1 ;;
    reset-host)
      # Before installing a build with another signature: quit Takomic and forget the dev host key,
      # certificate and paired test phones, so the new build makes its own without keychain prompts.
      pkill -x Takomic; sleep 1
      while security delete-key -l "Takomic host key" >/dev/null 2>&1; do :; done
      while security delete-certificate -c "Takomic " >/dev/null 2>&1; do :; done
      rm -rf "$HOME/Library/Application Support/Takomic"
      echo "host identity and pairings reset" >> "$LOG" ;;
    notary-check)
      "$HOME/.local/bin/secrets-run" takomic -- /opt/homebrew/bin/python3 notary.py check >> "$LOG" 2>&1 ;;
    *)
      echo "unknown job (allowed: dev | release | package | notary-shape | notary-pull | notary-check | notary-store | devid-certs | devid-import | reset-host)" >> "$LOG"; return 2 ;;
  esac
}
run
echo $? > "$DONE"
