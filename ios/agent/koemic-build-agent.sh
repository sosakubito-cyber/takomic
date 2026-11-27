#!/bin/zsh
# Runs inside the Mac's logged-in (GUI) session via a LaunchAgent, where the login
# keychain is already unlocked, so code signing needs no password.
# It only accepts a fixed set of jobs written to the request file by ios/remote.sh:
#   install <UDID>    -> ios/build_install.sh <UDID>
#   testflight        -> ios/testflight.sh (SKIP_PAUSE=1)
#   upload            -> ios/testflight.sh (UPLOAD_ONLY=1)
set -u
export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
REPO="$HOME/Projects/iphone-mic"
Q="$HOME/Library/Application Support/KoemicBuild"
REQ="$Q/request"
LOG="$Q/job.log"
DONE="$Q/done"

[[ -f "$REQ" ]] || exit 0
job=$(head -n 1 "$REQ" | tr -d '\r')
rm -f "$REQ" "$DONE"
: > "$LOG"

run() {
  echo "== $(date '+%F %T') job: $job" >> "$LOG"
  cd "$REPO" || return 1
  git pull -q --ff-only >> "$LOG" 2>&1 || { echo "git pull failed" >> "$LOG"; return 1; }
  case "$job" in
    install\ *)
      udid=${job#install }
      [[ "$udid" =~ ^[0-9A-Fa-f-]{20,40}$ ]] || { echo "bad UDID" >> "$LOG"; return 2; }
      ios/build_install.sh "$udid" >> "$LOG" 2>&1 ;;
    testflight)
      SKIP_PAUSE=1 ios/testflight.sh >> "$LOG" 2>&1 ;;
    upload)
      UPLOAD_ONLY=1 ios/testflight.sh >> "$LOG" 2>&1 ;;
    *)
      echo "unknown job (allowed: install <UDID> | testflight | upload)" >> "$LOG"; return 2 ;;
  esac
}
run
echo $? > "$DONE"
