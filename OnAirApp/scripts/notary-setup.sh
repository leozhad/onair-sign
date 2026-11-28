#!/bin/sh
# Saves an App Store Connect API key for notarization: in the login keychain as notarytool
# profile "onair-notary", checked with Apple, and as a backup copy only you can read in
# ~/.config/onair/notary (Apple lets you download a key once, and release.sh re-saves the
# profile from the backup if the keychain loses it).
#
#   scripts/notary-setup.sh ISSUER_ID [path/to/AuthKey_KEYID.p8]
#   scripts/notary-setup.sh --restore        re-save the profile from the backup
#
# Get the key: App Store Connect > Users and Access > Integrations > App Store Connect API >
# Team Keys > + (Access: Developer) > Generate > Download. The Issuer ID is above the key list.
set -eu
PROFILE="${ONAIR_NOTARY_PROFILE:-onair-notary}"
BACKUP="$HOME/.config/onair/notary"

if [ "${1:-}" = "--restore" ]; then
  KEY="$(ls -t "$BACKUP"/AuthKey_*.p8 2>/dev/null | head -1 || true)"
  [ -n "$KEY" ] && [ -f "$BACKUP/issuer" ] || { echo "No notary key backup in $BACKUP." >&2; exit 1; }
  ISSUER="$(cat "$BACKUP/issuer")"
else
  ISSUER="${1:?usage: scripts/notary-setup.sh ISSUER_ID [AuthKey_KEYID.p8] | --restore}"
  KEY="${2:-$(ls -t "$HOME"/Downloads/AuthKey_*.p8 2>/dev/null | head -1 || true)}"
  [ -n "$KEY" ] && [ -f "$KEY" ] || { echo "No AuthKey_*.p8 found in ~/Downloads. Pass its path." >&2; exit 1; }
fi
KEY_ID="$(basename "$KEY" .p8 | sed 's/^AuthKey_//')"

xcrun notarytool store-credentials "$PROFILE" --key "$KEY" --key-id "$KEY_ID" --issuer "$ISSUER" < /dev/null
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null < /dev/null

if [ "${1:-}" != "--restore" ]; then
  mkdir -p "$BACKUP" && chmod 700 "$BACKUP"
  ( umask 077 && cp "$KEY" "$BACKUP/AuthKey_$KEY_ID.p8" && printf '%s\n' "$ISSUER" > "$BACKUP/issuer" )
  chmod 600 "$BACKUP/AuthKey_$KEY_ID.p8" "$BACKUP/issuer"
  rm -P "$KEY" 2>/dev/null || rm -f "$KEY"
  echo "Saved notarytool profile $PROFILE (key $KEY_ID), kept a backup in $BACKUP, and deleted $KEY"
else
  echo "Re-saved notarytool profile $PROFILE (key $KEY_ID) from $BACKUP"
fi
