#!/bin/zsh
# Ask the Mac's build agent (running in the logged-in GUI session) to run a job, and
# stream its log until it finishes. No password needed. Run over SSH, e.g.:
#   ssh mac ~/Projects/iphone-mic/ios/remote.sh install <iPhone UDID>
#   ssh mac ~/Projects/iphone-mic/ios/remote.sh testflight
#   ssh mac ~/Projects/iphone-mic/ios/remote.sh upload
#   ssh mac ~/Projects/iphone-mic/ios/remote.sh setup    (install/refresh the agent)
set -euo pipefail
Q="$HOME/Library/Application Support/KoemicBuild"
PLIST="$HOME/Library/LaunchAgents/jp.shibehasu.koemic.build.plist"
mkdir -p "$Q"

if [[ "${1:-}" == "setup" ]]; then
  mkdir -p "$HOME/Library/LaunchAgents"
  sed "s|__HOME__|$HOME|g" "$(dirname "$0")/agent/jp.shibehasu.koemic.build.plist" > "$PLIST"
  launchctl bootout "gui/$(id -u)/jp.shibehasu.koemic.build" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$PLIST"
  echo "agent installed: $(launchctl print "gui/$(id -u)/jp.shibehasu.koemic.build" | grep -m1 state)"
  exit 0
fi

job="$*"
[[ -n "$job" ]] || { echo "usage: remote.sh install <UDID> | testflight | upload | setup"; exit 2; }
rm -f "$Q/done"
: > "$Q/job.log"
print -r -- "$job" > "$Q/request"

# Follow the log until the agent writes the exit code.
tail -n +1 -f "$Q/job.log" &
tailpid=$!
for _ in {1..1800}; do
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
