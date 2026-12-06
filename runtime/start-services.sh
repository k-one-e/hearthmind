#!/bin/bash
# Called by Hearthmind.app on launch: makes sure both services run.
# Exits 0 once the chat server answers, 1 after about 2 minutes.
# shellcheck source=runtime/env.sh
. "$(dirname "$0")/env.sh"
uid="$(id -u)"
for a in ollama webui voice terminal editor; do
  label="$AGENT_PREFIX.$a"
  [ -f "$HOME/Library/LaunchAgents/$label.plist" ] || continue
  if ! launchctl print "gui/$uid/$label" >/dev/null 2>&1; then
    launchctl bootstrap "gui/$uid" "$HOME/Library/LaunchAgents/$label.plist" 2>/dev/null || true
  fi
done

up() { [ "$(curl -s --noproxy '*' -m 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$HM_WEBUI_PORT/health")" = 200 ]; }
up && exit 0
launchctl kickstart "gui/$uid/$AGENT_PREFIX.ollama" 2>/dev/null || true
launchctl kickstart "gui/$uid/$AGENT_PREFIX.webui" 2>/dev/null || true
for _ in $(seq 1 120); do up && exit 0; sleep 1; done
exit 1
