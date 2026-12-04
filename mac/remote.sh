#!/bin/zsh
# Ask the Mac's Takomic build agent (running in the logged-in GUI session) to run a job, and
# stream its log until it finishes. No password needed. Run over SSH, e.g.:
#   ssh mac ~/Projects/takomic-mac/mac/remote.sh dev        (Apple Development signature)
#   ssh mac ~/Projects/takomic-mac/mac/remote.sh release    (Developer ID, hardened runtime)
#   ssh mac ~/Projects/takomic-mac/mac/remote.sh package    (signed + notarized .pkg)
#   ssh mac ~/Projects/takomic-mac/mac/remote.sh setup      (install/refresh the agent)
# The agent is separate from the iOS one (ios/remote.sh) and builds from ~/Projects/takomic-mac.
set -euo pipefail
Q="$HOME/Library/Application Support/TakomicMacBuild"
LABEL=jp.shibehasu.takomic.macbuild
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
mkdir -p "$Q"

if [[ "${1:-}" == "setup" ]]; then
  mkdir -p "$HOME/Library/LaunchAgents"
  sed "s|__HOME__|$HOME|g" "$(dirname "$0")/agent/$LABEL.plist" > "$PLIST"
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$PLIST"
  echo "agent installed: $(launchctl print "gui/$(id -u)/$LABEL" | grep -m1 state)"
  exit 0
fi

job="$*"
[[ -n "$job" ]] || { echo "usage: remote.sh dev | release | package | setup"; exit 2; }
rm -f "$Q/done"
: > "$Q/job.log"
print -r -- "$job" > "$Q/request"

tail -n +1 -f "$Q/job.log" &
tailpid=$!
for _ in {1..3600}; do
  [[ -f "$Q/done" ]] && break
  sleep 1
done
sleep 1
kill $tailpid 2>/dev/null || true
if [[ ! -f "$Q/done" ]]; then
  echo "timed out (is the Mac logged in, and the agent installed? run: remote.sh setup)"; exit 1
fi
code=$(cat "$Q/done")
echo "== finished with exit code $code"
exit "$code"
