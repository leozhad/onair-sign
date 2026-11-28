#!/bin/sh
# Makes the installer disk image for first-time installs: build/On-Air-X.Y.Z.dmg, with On Air,
# an Applications shortcut and a window that says to drag one onto the other. Signs it with the
# Developer ID Application identity. release.sh then notarizes and staples it.
#
#   scripts/make-dmg.sh [path/to/On Air.app]     default: build/On Air.app, version from ./VERSION
#
# The styled window needs dmgbuild, run through uv (`uvx`). Without uv it makes a plain image with
# the same two items.
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"
cd "$HERE"
APP="${1:-build/On Air.app}"
VERSION="$(cat VERSION)"
DMG="build/On-Air-$VERSION.dmg"
ART="Resources/dmg"
[ -d "$APP" ] || { echo "No app at $APP. Run scripts/build-app.sh first." >&2; exit 1; }
rm -f "$DMG"

if command -v uvx >/dev/null 2>&1; then
  TIFF="$(mktemp -d)/background.tiff"
  tiffutil -cathidpicheck "$ART/background.png" "$ART/background@2x.png" -out "$TIFF" >/dev/null 2>&1
  uvx --quiet --from dmgbuild dmgbuild -s "$ART/settings.py" -D app="$APP" -D background="$TIFF" \
    "On Air $VERSION" "$DMG" >/dev/null
  rm -rf "$(dirname "$TIFF")"
else
  echo "uv isn't installed: making a plain disk image." >&2
  STAGE="$(mktemp -d)"
  ditto "$APP" "$STAGE/On Air.app"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -quiet -volname "On Air $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
  rm -rf "$STAGE"
fi

IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)"
[ -n "$IDENTITY" ] || { echo "No Developer ID Application identity to sign the image with." >&2; exit 1; }
codesign --force --sign "$IDENTITY" --timestamp "$DMG"
codesign --verify "$DMG"
echo "Made $DMG"
