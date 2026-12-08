#!/bin/sh
# Renders the tour panel (Take the Tour… in the menu) to PNG files with made-up data: no BUSY Bar,
# no Home Assistant, no Keychain, and a throwaway home folder, so your settings and your On Air
# folder are never touched. Usage: scripts/tour-snapshot.sh [OUT_DIR]   (default: build/snapshots/tour)
#
# One shot by hand: OnAir --tour-snapshot FILE.png [--snapshot-step N] [--snapshot-size WxH]
#   [-tourAudience guest -tourGuestName NAME -tourOwnerName NAME]
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$HERE/build/snapshots/tour}"
cd "$HERE"
swift build >/dev/null
BIN="$(swift build --show-bin-path)/OnAir"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/onair-tour-snapshot.XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT
mkdir -p "$OUT"

shot() {
  name="$1"; shift
  CFFIXED_USER_HOME="$SCRATCH" "$BIN" --tour-snapshot "$OUT/$name.png" --demo \
    -haURL http://homeassistant.local:8123 -speakers "media_player.office, media_player.kitchen" "$@"
}

# Step numbers follow the step list in TourTests.testTheStepList (house speakers on).
shot standby
shot guest -tourAudience guest -tourGuestName Sam -tourOwnerName Alex
shot warning --snapshot-step 3
shot house-speakers --snapshot-step 4 -tourAudience guest -tourGuestName Sam -tourOwnerName Alex
shot next-flight --snapshot-step 6
shot in-flight --snapshot-step 7 -tourAudience guest -tourGuestName Sam -tourOwnerName Alex
shot ride-home --snapshot-step 8
shot guest-room --snapshot-step 10
shot red-alert --snapshot-step 11
shot bond-jet --snapshot-step 19
shot borg --snapshot-step 20
shot energize --snapshot-step 24
shot no-house-speakers -speakers ""
shot full-screen --snapshot-size 1728x1117
ls "$OUT"
