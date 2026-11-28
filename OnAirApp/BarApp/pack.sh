#!/bin/sh
# Packs the On Air Home app for the BUSY Bar into OnAirApp/build/net.leozh.onair_home.tgz
# (or the path given). macOS tar would add AppleDouble files and PAX headers, which the bar's
# tar reader can't use (busy-tools #18), so: COPYFILE_DISABLE, ustar, no xattrs.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
APP=net.leozh.onair_home
OUT="${1:-$HERE/../build/$APP.tgz}"

size=$(wc -c < "$HERE/$APP/appmeta/manifest.json")
[ "$size" -le 512 ] || { echo "manifest.json is $size bytes; the bar takes at most 512" >&2; exit 1; }
grep -q "\"id\": \"$APP\"" "$HERE/$APP/appmeta/manifest.json" || { echo "manifest id must be $APP" >&2; exit 1; }

mkdir -p "$(dirname "$OUT")"
cd "$HERE"
COPYFILE_DISABLE=1 tar --format ustar --no-xattrs --exclude .DS_Store \
  --uid 0 --gid 0 --uname onair --gname onair -czf "$OUT" "$APP"
tar -tzvf "$OUT"
echo "Packed $OUT"
