#!/bin/sh
# Writes Uber's ride status to Home Assistant's onair_uber folder once a minute, but only while
# enabled exists. Home Assistant creates that file when it wants the bar to show the ride, and
# removes it when Leo is home. The session and its key stay under UBER_HOME on this machine.
BASE=${ONAIR_UBER_HOME:-/volume1/docker/onair-uber}
OUT=${ONAIR_UBER_OUT:-/volume1/docker/homeassistant/config/onair_uber}
UBER_HOME="$BASE/data"
export UBER_HOME
export UBER_AGENT_BROWSER="$BASE/agent-browser-run"
export HOME=${ONAIR_UBER_USER_HOME:-/var/services/homes/leozh}
export PATH=/usr/local/bin:/usr/bin:/bin
mkdir -p "$OUT" "$UBER_HOME"

run_status() {
  if command -v timeout >/dev/null 2>&1; then
    timeout 50 "$BASE/node_modules/.bin/uber" rides status --json
  else
    "$BASE/node_modules/.bin/uber" rides status --json
  fi
}

while :; do
  if [ -f "$OUT/enabled" ]; then
    if run_status > "$OUT/uber.json.tmp" 2> "$UBER_HOME/status.err"; then
      mv "$OUT/uber.json.tmp" "$OUT/uber.json"
    elif [ -s "$OUT/uber.json.tmp" ]; then
      # The CLI's JSON error is useful too: signed out, no ride, or Uber unreachable.
      mv "$OUT/uber.json.tmp" "$OUT/uber.json"
    fi
  fi
  sleep 60
done
