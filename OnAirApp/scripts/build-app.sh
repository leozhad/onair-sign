#!/bin/sh
# Builds "On Air.app", signs it, and (with --install) puts it in ~/Applications and opens it.
# Signing identity: $ONAIR_SIGN_IDENTITY, else the first "Developer ID Application" identity,
# else ad hoc. A stable identity keeps macOS permissions (Local Network, Automation) across rebuilds.
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"
cd "$HERE"
APP="$HERE/build/On Air.app"
VERSION="${ONAIR_VERSION:-$(cat "$HERE/VERSION" 2>/dev/null || echo 1.0)}"
BUILD="$(git -C "$HERE" rev-list --count HEAD 2>/dev/null || echo 1)"

swift build -c release
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/OnAir "$APP/Contents/MacOS/OnAir"

if [ ! -f build/AppIcon.icns ]; then
  rm -rf build/AppIcon.iconset
  swift scripts/make-icon.swift build/AppIcon.iconset >/dev/null
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Built-in themes (open JSON format, see docs/themes.md).
ditto Themes "$APP/Contents/Resources/Themes"
# The CloudFormation template for Settings > Calendar > Set Up IAM Roles Anywhere.
cp Resources/roles-anywhere.yaml "$APP/Contents/Resources/roles-anywhere.yaml"
# On Air Home, the BUSY Bar app, for Settings > BUSY Bar's Install button and automatic updates:
# the package, and its manifest, which says which version this copy of On Air carries.
BarApp/pack.sh >/dev/null
mkdir -p "$APP/Contents/Resources/OnAirHome"
cp build/net.leozh.onair_home.tgz "$APP/Contents/Resources/OnAirHome/net.leozh.onair_home.tgz"
cp BarApp/net.leozh.onair_home/appmeta/manifest.json "$APP/Contents/Resources/OnAirHome/manifest.json"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>net.leozh.OnAir</string>
  <key>CFBundleName</key><string>On Air</string>
  <key>CFBundleDisplayName</key><string>On Air</string>
  <key>CFBundleExecutable</key><string>OnAir</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHumanReadableCopyright</key><string>Leo Zhadanovsky</string>
  <key>NSLocalNetworkUsageDescription</key>
  <string>On Air talks to Home Assistant and your BUSY Bar on your home network.</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>On Air checks Google Chrome for an open Google Meet tab, so it can show when you're in a Meet call.</string>
  <key>NSFocusStatusUsageDescription</key>
  <string>On Air shows Do Not Disturb on your BUSY Bar when a Focus is on.</string>
  <key>NSCalendarsFullAccessUsageDescription</key>
  <string>On Air reads your meetings from the Calendar app to show the next one on your BUSY Bar and warn you before it starts.</string>
  <key>NSCalendarsUsageDescription</key>
  <string>On Air reads your meetings from the Calendar app to show the next one on your BUSY Bar and warn you before it starts.</string>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>net.leozh.OnAir</string>
      <key>CFBundleURLSchemes</key><array><string>onair</string></array>
    </dict>
  </array>
</dict>
</plist>
EOF

# Reading Focus directly needs the Communication Notifications entitlement, which Apple only
# honours with a Developer ID provisioning profile embedded in the app. Without the profile the
# app still builds, and Focus comes from Shortcuts links only.
PROFILE="${ONAIR_PROVISION_PROFILE:-$HOME/.config/onair/OnAir_DeveloperID.provisionprofile}"
FOCUS_ENTITLEMENTS=""
if [ -f "$PROFILE" ]; then
  PROFILE_TEAM="$(security cms -D -i "$PROFILE" 2>/dev/null | plutil -extract TeamIdentifier.0 raw -o - - 2>/dev/null || true)"
  if [ -n "$PROFILE_TEAM" ]; then
    cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
    FOCUS_ENTITLEMENTS="  <key>com.apple.application-identifier</key><string>$PROFILE_TEAM.net.leozh.OnAir</string>
  <key>com.apple.developer.team-identifier</key><string>$PROFILE_TEAM</string>
  <key>com.apple.developer.usernotifications.communication</key><true/>"
    echo "Embedded provisioning profile (team $PROFILE_TEAM): Focus can be read directly"
  fi
fi

cat > build/OnAir.entitlements <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.automation.apple-events</key><true/>
  <key>com.apple.security.personal-information.calendars</key><true/>
$FOCUS_ENTITLEMENTS
</dict>
</plist>
EOF

IDENTITY="${ONAIR_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)}"
if [ -n "$IDENTITY" ]; then
  codesign --force --options runtime --timestamp --entitlements build/OnAir.entitlements --sign "$IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"
echo "Built $APP (signed: ${IDENTITY:-ad hoc})"

# Only the installed copy should answer onair:// links (Shortcuts' Focus automations).
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true

if [ "${1:-}" = "--install" ]; then
  osascript -e 'tell application id "net.leozh.OnAir" to quit' >/dev/null 2>&1 || true
  sleep 1
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/On Air.app"
  ditto "$APP" "$HOME/Applications/On Air.app"
  "$LSREGISTER" -f "$HOME/Applications/On Air.app" >/dev/null 2>&1 || true
  open "$HOME/Applications/On Air.app"
  echo "Installed and opened ~/Applications/On Air.app"
fi
