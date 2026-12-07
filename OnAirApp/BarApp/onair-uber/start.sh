#!/bin/sh
# Starts (or reattaches) the rootless Chrome on the NAS, then the once-a-minute poller.
# Safe to run again; use it from a DSM Task Scheduler boot task to survive restarts.
BASE=${ONAIR_UBER_HOME:-/volume1/docker/onair-uber}
OUT=${ONAIR_UBER_OUT:-/volume1/docker/homeassistant/config/onair_uber}
export HOME=${ONAIR_UBER_USER_HOME:-/var/services/homes/leozh}
export PATH=/usr/local/bin:/usr/bin:/bin
PROFILE=${ONAIR_UBER_PROFILE:-$BASE/data/profiles/default/browser}
mkdir -p "$BASE/data" "$OUT" "$PROFILE"

if ! curl -fsS --max-time 2 http://127.0.0.1:9222/json/version >/dev/null 2>&1; then
  nohup "$BASE/chrome-run" --remote-debugging-port=9222 --no-first-run --no-default-browser-check \
    --headless=new --user-data-dir="$PROFILE" --no-sandbox \
    --disable-blink-features=AutomationControlled \
    --user-agent="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36" \
    about:blank \
    > /tmp/onair-uber-chrome.log 2>&1 < /dev/null &
  echo $! > "$BASE/chrome.pid"
  i=0
  while [ "$i" -lt 30 ]; do
    curl -fsS --max-time 2 http://127.0.0.1:9222/json/version >/dev/null 2>&1 && break
    i=$((i + 1))
    sleep 1
  done
fi

"$BASE/node_modules/.bin/agent-browser" --session "${ONAIR_UBER_BROWSER_SESSION:-uber}" connect 9222 \
  > "$BASE/connect.log" 2>&1 || true

if [ -f "$BASE/poll.pid" ] && kill -0 "$(cat "$BASE/poll.pid")" 2>/dev/null; then
  exit 0
fi
nohup "$BASE/poll.sh" > "$BASE/poll.log" 2>&1 < /dev/null &
echo $! > "$BASE/poll.pid"
