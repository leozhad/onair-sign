#!/bin/sh
# Renders the menu, the menu bar icon and every Settings tab with made-up data (no network,
# no real meetings or addresses). Usage: scripts/snapshot.sh [OUT_DIR]   (default: build/snapshots)
# Run scripts/build-app.sh first.
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"
APP="$HERE/build/On Air.app"
OUT="${1:-$HERE/build/snapshots}"
rm -rf "$OUT"
# Placeholder settings live only in this run's argument domain; saved settings are untouched.
"$APP/Contents/MacOS/OnAir" --snapshot "$OUT" --demo \
  -haURL http://homeassistant.local:8123 -personEntity person.you \
  -focusFromPhone YES -focusEntity binary_sensor.iphone_focus -focusReportedAt "$(($(date +%s) - 600))" \
  -speakers "media_player.office, media_player.kitchen" -haVoice en_US-lessac-medium \
  -macOutputs builtin -macCalendars YES -macCalendarIDs "" \
  -guestMode '<false/>' -guestName Maya \
  -calendarEnabled YES -calendarCommand /usr/local/bin/calendar-mcp-server \
  -pageSender alerts.example.com -pageSenderName "" \
  -awsSource cliProfile -awsProfile default \
  -signingHelper /usr/local/bin/aws_signing_helper -barEnabled YES -barHost busybar.local \
  -themeSlug tng -alertsEnabled YES -alertLabel "SEV 2" -alertEntity input_boolean.page_alert -tourAudience me \
  -macOffMode '<false/>' -awayIdle '<true/>' -barAppAutoUpdate '<true/>' -nextWindowHours '<integer>12</integer>' \
  -announce '<true/>' -alertSpeak '<true/>' -alertSoundFirst '<true/>' -barVoice ha \
  -volume '<integer>35</integer>' -macVolume '<integer>80</integer>' -barVolume '<integer>40</integer>' \
  -tourVolume '<integer>100</integer>' \
  -soundWarningBar '<true/>' -soundAlertBar '<true/>' -soundAlertMac '<false/>' -soundTourMac '<false/>'
# Launching the build copy registers it; keep onair:// links going to the installed app.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" >/dev/null 2>&1 || true
ls "$OUT"
