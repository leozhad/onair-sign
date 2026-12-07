# Building and releasing On Air

## Build and test

```
cd OnAirApp
swift test                       # core logic tests
scripts/build-app.sh             # builds and signs build/On Air.app
scripts/build-app.sh --install   # the same, then copies it to ~/Applications and opens it
node BarApp/test.js              # On Air Home against a fake bar
python3 BarApp/test-flight-ha.py # home-assistant-flight.yaml, offline (PyYAML, Jinja2)
BarApp/pack.sh                   # build/net.leozh.onair_home.tgz for the bar
```

`build-app.sh` also runs `BarApp/pack.sh` and puts On Air Home in the app, as
`Contents/Resources/OnAirHome/net.leozh.onair_home.tgz` with the app's `manifest.json` beside it.
Settings > BUSY Bar installs and updates On Air Home from that copy, and reads its version from
the manifest, so each On Air carries the On Air Home it was built and tested with. Run from a clone
(`swift run`), On Air uses `build/net.leozh.onair_home.tgz` once `BarApp/pack.sh` has made it.

`build-app.sh` signs with `$ONAIR_SIGN_IDENTITY`, else the first Developer ID Application identity
in your keychain, else ad hoc. A Developer ID keeps macOS's answers (Local Network, Automation,
Calendar) across rebuilds. A copy that isn't signed with a Developer ID can't update itself.

### Reading Focus from macOS

Reading Focus directly (`INFocusStatusCenter`) needs the Communication Notifications capability,
so `build-app.sh` embeds a Developer ID provisioning profile from
`~/.config/onair/OnAir_DeveloperID.provisionprofile` (or `$ONAIR_PROVISION_PROFILE`) and adds the
entitlement. Without the file the app still builds and takes Focus from Shortcuts and the iPhone.
`OnAir --focus-status` prints the setup.

To make the profile on a new Mac: an Xcode project with bundle ID `net.leozh.OnAir` and the
entitlement, archived, then exported with method `developer-id` and automatic signing
(`xcodebuild -exportArchive ... -allowProvisioningUpdates`). Copy
`Contents/embedded.provisionprofile` from the exported app.

## Screenshots and pictures

Every picture in the docs is made from made-up data:

```
cd OnAirApp
scripts/snapshot.sh              # the menu, the menu bar icon and every Settings tab (run build-app.sh first)
scripts/tour-snapshot.sh         # the tour panel
ONAIR_README_PICTURES=../docs/screenshots swift test --filter ContactSheetTests   # BUSY Bar screens
```

`snapshot.sh` writes to `build/snapshots`: copy `menu-bar-<scene>.png` to
`docs/screenshots/menu-<scene>.png`, and the `menubar-*` and `settings-*` files as they are.
`tour-panel.png` is the tour script's `in-flight.png`, scaled to 1400 pixels wide. The last
command writes `themes.png`, `theme-<slug>-screens.png`, the idle and alert GIFs,
`live-flight.gif` and `uber-ride.gif` straight into `docs/screenshots`.

The architecture diagram is `docs/diagrams/onair-sign-architecture.drawio`. After editing it,
export the PNG with `drawio -x -f png -s 2 -b 10 -o onair-sign-architecture.png
onair-sign-architecture.drawio` and rebuild `preview-url.txt`: an `app.diagrams.net/#create=`
link whose data is the file, URI-encoded, deflated and base64-encoded.

## Releases

`OnAirApp/VERSION` holds the version. `scripts/release.sh`:

1. stops unless the tree is clean, HEAD is pushed, `CHANGELOG.md` has a `## [X.Y.Z]` section, and
   `README.md` ends with `<!-- readme-reviewed: X.Y.Z -->`;
2. builds and signs that version, then notarizes and staples it with notarytool profile
   `onair-notary`, so a downloaded copy opens without a Gatekeeper warning;
3. makes the installer for first-time installs, `On-Air-X.Y.Z.dmg` (`scripts/make-dmg.sh`: On Air,
   an Applications shortcut and a window that says to drag one onto the other), signs, notarizes
   and staples it. The styled window needs [uv](https://docs.astral.sh/uv/) (it runs dmgbuild);
   without it the image is plain. The background is drawn by `Resources/dmg/make-background.py`;
4. zips the app as `On-Air-X.Y.Z.zip` for the updater, and creates GitHub release `vX.Y.Z` at HEAD
   with the disk image, the zip and their `.sha256` files, On Air Home's package (the same file the
   app carries), and that version's CHANGELOG section as the notes.

To set up notarization once: make an App Store Connect API key (Users and Access > Integrations >
App Store Connect API > Team Keys > +, Access: Developer), download it, then run
`scripts/notary-setup.sh ISSUER_ID`. The script saves the profile in the keychain, checks it with
Apple, keeps a backup of the key that only you can read in `~/.config/onair/notary`, and deletes
the downloaded file. If the keychain loses the profile, or is locked, `release.sh` uses the
backup.

To push from a machine whose push checks refuse public repos (a work laptop, for example), use
`scripts/push.sh`: it makes the repo private for the push and public again afterwards, even if
the push fails (`scripts/push.sh --public` if a run was cut short). Elsewhere, plain `git push`
works.

## How the updater works

The app reads `releases/latest` from the GitHub API without an account. If GitHub's limit for
calls without an account is used up, it reads the public Releases page instead; if the repo is
private, it asks again with the GitHub CLI's token (`gh auth token`), kept in memory only. It
downloads the zip, checks that the new app meets this app's designated code requirement (same
Developer ID team and bundle ID) and has the release's version, then quits, swaps the app and
opens it.
