#!/bin/sh
# Cuts a GitHub release of On Air: builds and signs the app at the version in ./VERSION, zips it,
# and creates release vX.Y.Z on GitHub with the zip and its SHA-256. The app's updater installs
# it from there.
#
#   scripts/release.sh              release notes from docs/releases/X.Y.Z.md, else GitHub's own
#
# Notarizes and staples the app with notarytool profile "onair-notary" (or $ONAIR_NOTARY_PROFILE),
# which scripts/notary-setup.sh saves. If the keychain can't give it (lost, or locked while the
# screen is locked), it uses the backup key in ~/.config/onair/notary; with neither the release
# stops. Set ONAIR_NOTARY_PROFILE=none to skip.
#
# Needs: a clean tree with HEAD pushed to origin, the GitHub CLI (gh) signed in, and a
# Developer ID Application identity (the updater only installs builds signed by the same team).
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"
REPO_ROOT="$(git -C "$HERE" rev-parse --show-toplevel)"
cd "$HERE"
VERSION="$(cat VERSION)"
TAG="v$VERSION"
ZIP="build/On-Air-$VERSION.zip"

[ -z "$(git -C "$REPO_ROOT" status --porcelain)" ] || { echo "Commit or stash your changes first." >&2; exit 1; }
git -C "$REPO_ROOT" fetch -q origin
HEAD_SHA="$(git -C "$REPO_ROOT" rev-parse HEAD)"
git -C "$REPO_ROOT" branch -r --contains "$HEAD_SHA" | grep -q . || { echo "Push HEAD to origin first." >&2; exit 1; }
if gh release view "$TAG" >/dev/null 2>&1; then echo "$TAG is already released. Bump VERSION." >&2; exit 1; fi

ONAIR_VERSION="$VERSION" scripts/build-app.sh
APP="build/On Air.app"
codesign -dv "$APP" 2>&1 | grep -q "TeamIdentifier=not set" && { echo "The app isn't signed with a Developer ID." >&2; exit 1; }

NOTARY="${ONAIR_NOTARY_PROFILE:-onair-notary}"
BACKUP="$HOME/.config/onair/notary"
KEY="$(ls -t "$BACKUP"/AuthKey_*.p8 2>/dev/null | head -1 || true)"
# notarytool reads the profile from the keychain, which it can't while the screen is locked
# ("User interaction is not allowed"). Then it uses the backup key file directly.
if [ "$NOTARY" = none ]; then
  set -- --keychain-profile none
elif xcrun notarytool history --keychain-profile "$NOTARY" >/dev/null 2>&1 < /dev/null; then
  set -- --keychain-profile "$NOTARY"
elif [ -n "$KEY" ] && [ -f "$BACKUP/issuer" ]; then
  ONAIR_NOTARY_PROFILE="$NOTARY" scripts/notary-setup.sh --restore >/dev/null 2>&1 || true
  set -- --key "$KEY" --key-id "$(basename "$KEY" .p8 | sed 's/^AuthKey_//')" --issuer "$(cat "$BACKUP/issuer")"
else
  echo "Notarization isn't set up (no notarytool profile $NOTARY). Run scripts/notary-setup.sh, or set ONAIR_NOTARY_PROFILE=none." >&2
  exit 1
fi

rm -f "$ZIP"
if [ "$NOTARY" != none ]; then
  ditto -c -k --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" "$@" --wait < /dev/null
  xcrun stapler staple "$APP"
  spctl --assess --type execute --verbose "$APP"
  rm -f "$ZIP"
fi
ditto -c -k --keepParent "$APP" "$ZIP"
shasum -a 256 "$ZIP" | sed 's#build/##' > "$ZIP.sha256"

NOTES="$REPO_ROOT/docs/releases/$VERSION.md"
if [ -f "$NOTES" ]; then
  set -- --notes-file "$NOTES"
else
  set -- --generate-notes
fi
gh release create "$TAG" "$ZIP" "$ZIP.sha256" --target "$HEAD_SHA" --title "On Air $VERSION" "$@"
git -C "$REPO_ROOT" fetch -q --tags origin
echo "Released $TAG"
