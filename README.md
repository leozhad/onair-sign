# onair-sign

A hallway "on air" sign for a home office. A BUSY Bar outside the door shows when you're on
a Zoom, Teams, Google Meet or Slack Huddle call, and what your next meeting is. Home
Assistant speaks a warning a few minutes before a meeting, but only when you're home.

![On Air architecture](docs/diagrams/onair-sign-architecture.png)

The diagram source is [`docs/diagrams/onair-sign-architecture.drawio`](docs/diagrams/onair-sign-architecture.drawio)
(open it in draw.io to edit).

```
On Air.app (menu bar)
  - calls: which apps hold the mic (Core Audio process objects), Zoom's CptHost process,
    a Google Meet tab in Chrome (AppleScript)
  - calendar: the Calendar app's accounts (EventKit) and/or a local Outlook MCP server,
    every 5 min (30 min at night)
  - titles: shortened by Claude on Amazon Bedrock (AWS CLI profile or IAM Roles Anywhere),
    cached on the Mac
  - Focus: onair://focus/on|off from a Shortcuts automation, or the iPhone's Focus via HA
        |                                   |
        v                                   v
BUSY Bar (local HTTP)                 Home Assistant (REST, token in Keychain)
  ON AIR / IN 3 MIN / DO NOT DISTURB    sensor.onair_call, _next_meeting, _focus, _sign
  / NEXT 12:00 / idle                   spoken warning: Piper on the Sonos speakers
                                      (or a macOS voice on the Mac's own outputs)
```

## Screenshots

Made with `OnAirApp/scripts/snapshot.sh`, which fills the app with made-up data.

| Next meeting | On a call | 3 minutes before | Do Not Disturb | Idle | Page alert |
|---|---|---|---|---|---|
| ![Next meeting](docs/screenshots/menu-next-meeting.png) | ![On a Zoom call](docs/screenshots/menu-on-call.png) | ![Meeting in 3 minutes](docs/screenshots/menu-meeting-soon.png) | ![Do Not Disturb](docs/screenshots/menu-do-not-disturb.png) | ![Idle Ready Room screen](docs/screenshots/menu-idle.png) | ![TNG red alert](docs/screenshots/menu-alert.png) |

Themes change the sign's colours, words, icons, idle screen, page alert and spoken lines.
Built in: Star Trek · TNG, The Matrix, Klingon, James Bond and Borg. A theme is one JSON file, and
can be installed from a GitHub repo or any https link; see [`docs/themes.md`](docs/themes.md).
Page alerts (a Sev 2) come from your paging service's alert emails, a Home Assistant switch or an `onair://alert` link, and each
theme draws its own: red alert, system failure, battle stations, for your eyes only then code red, or resistance is futile. The menu has a Page Alerts switch.

![The four built-in themes](docs/screenshots/themes.png)

The menu bar icon copies the sign and moves the same way. "Sign icon" shows only the
left square, with a red rim on a call and a blinking amber rim just before one.

| Screen | Mini BUSY Bar | Sign icon |
|---|---|---|
| Next meeting | ![](docs/screenshots/menubar-bar-next-meeting.png) | ![](docs/screenshots/menubar-icon-next-meeting.png) |
| On a call | ![](docs/screenshots/menubar-bar-on-call.png) | ![](docs/screenshots/menubar-icon-on-call.png) |
| 3 minutes before | ![](docs/screenshots/menubar-bar-meeting-soon.png) | ![](docs/screenshots/menubar-icon-meeting-soon.png) |
| Do Not Disturb | ![](docs/screenshots/menubar-bar-do-not-disturb.png) | ![](docs/screenshots/menubar-icon-do-not-disturb.png) |
| Idle | ![](docs/screenshots/menubar-bar-idle.png) | ![](docs/screenshots/menubar-icon-idle.png) |
| Page alert | ![](docs/screenshots/menubar-bar-alert.png) | ![](docs/screenshots/menubar-icon-alert.png) |

Settings:

| General | BUSY Bar | Home Assistant | Calendar |
|---|---|---|---|
| ![General settings](docs/screenshots/settings-general.png) | ![BUSY Bar settings](docs/screenshots/settings-busybar.png) | ![Home Assistant settings](docs/screenshots/settings-homeassistant.png) | ![Calendar settings](docs/screenshots/settings-calendar.png) |

| Focus | Page Alerts | Sounds | Theme |
|---|---|---|---|
| ![Focus settings](docs/screenshots/settings-focus.png) | ![Page alert settings](docs/screenshots/settings-pagealerts.png) | ![Sound settings](docs/screenshots/settings-sounds.png) | ![Theme settings](docs/screenshots/settings-theme.png) |

| Folder | What's in it |
|---|---|
| `OnAirApp/` | The menu bar app (SwiftUI), its core library and tests, `scripts/build-app.sh` |
| `homeassistant/` | The Piper `docker-compose.yml`, and the older announcement automation (now off) |
| `busybar-push/` | Send any image, GIF or video to the bar, cropped by Claude on Bedrock |
| `mockups/` | Pixel-accurate mockups of the bar's screens (`busybar-mockup.html`) |
| `docs/` | Hardware survey, call detection, presence and announcement research |

## On Air.app

```
cd OnAirApp
swift test                       # core logic tests
scripts/build-app.sh --install   # builds, signs, copies to ~/Applications and opens it
scripts/snapshot.sh              # renders the UI with made-up data to build/snapshots
scripts/release.sh               # cuts GitHub release vX.Y.Z from ./VERSION (see Releases below)
scripts/push.sh                  # pushes while keeping the repo public (see Releases below)
```

Click the menu bar icon for a live view of the BUSY Bar's screen (read from the device
while the window is open, or a preview when it isn't connected), status, Pause, a test
announcement and Settings. Settings has tabs for General, BUSY Bar, Home Assistant,
Calendar, Focus, Page Alerts, Sounds and Theme.

| Setting | Choices |
|---|---|
| Calendar | The Calendar app's accounts (Google, iCloud, Exchange), an Outlook MCP server, or both. A meeting on both is shown once. Microsoft 365 in the Calendar app needs macOS 27.3, because Exchange Online blocks the old EWS sign-in since October 1, 2026. |
| Outlook MCP server | Any local stdio MCP server that serves your Outlook calendar and mail; On Air calls its `calendar_view` tool (or the tool named in Settings) and, for page emails, `email_search`. If the server needs environment variables, put them in front of the command: `/usr/bin/env NAME=value /path/to/server`. |
| Tool folders | On Air runs the AWS CLI and the MCP server with Homebrew's, `/usr/local/bin` and the system's folders on `PATH`. If they (or a credential helper your AWS profile calls) live somewhere else, add the folders, colon-separated: `defaults write net.leozh.OnAir extraToolPaths -string "$HOME/tools/bin"`. |
| Bedrock credentials | The AWS CLI profile's own sign-in (for example SSO or a `credential_process`), via `aws configure export-credentials`, or IAM Roles Anywhere with a role that can only call Bedrock. **Set Up…** makes the certificate and the role for you with one admin profile, and **Set Up by Hand…** shows the commands. See [docs/roles-anywhere.md](docs/roles-anywhere.md). |
| Bedrock model | Picked by name from Bedrock's own list of text models from every provider (Anthropic, Amazon, Meta, Mistral, OpenAI and more), or Automatic (the newest Claude Haiku that isn't being retired). No model IDs or ARNs to type. |
| Themes | Built in (TNG, Matrix, Klingon, James Bond, Borg) or yours, from a GitHub repo, a link or a folder. All of them live in `~/Library/Application Support/On Air/Themes`; On Air keeps the built-in copies up to date. See [docs/themes.md](docs/themes.md). |
| Mac-off mode | Off by default. On Air sends the bar's own On Air Home app (`OnAirApp/BarApp/`) a heartbeat and the next 12 hours of meetings every minute. On Air also puts the current theme's idle screen in the app's folder. While the Mac sleeps or is off, the app shows those meetings when Home Assistant says you're home, your live flight when you're away and flying (see [Live flight status](#live-flight-status)), and the theme's idle screen with a live clock otherwise. While the Mac is on, the app keeps that idle screen under On Air's, so a gap never shows "Loading...". The bar stays in APPS mode with On Air Home picked. |
| Locked at home | On the power adapter, On Air keeps the Mac from idle sleep while you're home, so a locked Mac shows the same screens. On battery or with the lid closed it sleeps, and the bar shows the theme's idle screen. |
| Updates | Checks GitHub Releases once a day (or Check for Updates…), and installs a new version only if it's signed by the same developer. |
| BUSY Bar | `10.0.4.20` over USB, or its Wi-Fi name or address, with the bar's HTTP access key in Keychain (`busybar-access-key`). macOS only lets apps use plain http with an IP address, so On Air looks up a Wi-Fi name and uses its address, only when it's on your own network. Tested on firmware 1.5.1 (API 27.16.0); firmware 1.0.2 can't play On Air's moving screens. |
| Sounds | One table: a row for each kind of sound (meeting warnings, page alerts, the tour's house-speaker demo) and a box for each output (house speakers, this Mac, the BUSY Bar), with each output's volume and Test button. A kind plays at once on every output ticked in its row. The tour's narration always plays on the bar. |
| Page alert sound | On by default (Settings > Page Alerts > Sound). Before the spoken alert, each output plays the theme's alert sound: your `Sounds/<theme>/alert.*` file, else the built-in theme's synthesized one. The bar and the Mac play the sound and the line as one clip; the house speakers play the sound from Home Assistant's media (uploaded once per sound, into an `onair` folder if you've made one, which needs an administrator's token), then the line about 1.5 s after it ends. If the upload or play fails, the line is still spoken. |
| Home Assistant speakers | Media players, the TTS engine and the Piper voice, picked from lists. Preview plays on the Mac. A new Piper voice downloads on first use. |
| This Mac | Built-in or plugged-in outputs and a macOS voice, at its own volume. macOS lists an AirPlay speaker only while the Mac is already playing to it. |
| BUSY Bar speaker | The bar's own speaker, in Home Assistant's Piper voice or the Mac's, at its own volume; the tour has its own. On Air sends the speech as 16-bit mono PCM at 44.1 kHz and plays it with `/api/audio/play`. |
| Menu bar icon | Mini BUSY Bar, sign icon, or a plain symbol. Still when Reduce Motion is on. |

Links the app handles: `onair://focus/on?name=Do%20Not%20Disturb`, `onair://focus/off`,
`onair://refresh`, `onair://test-announcement`.

### The tour

**Take the Tour…** (in the menu, or Settings > BUSY Bar > Tour) opens a full-screen-capable
panel that plays a narrated tour on the BUSY Bar: each screen, every built-in theme and its
page alert, the house speakers' warning, a made-up flight's next screen and the
[live flight status](#live-flight-status) screen (in TNG, and again with Bond's jet), and a
beam-out at the end. It runs about three minutes. It narrates **for you** by
default ("This is your On Air display…"), or **for someone else** on your behalf, welcoming them
by name and speaking of you by your first name (from macOS, or the name you set). Switch before
Begin Tour, in the panel or in Settings.

While the tour plays, On Air doesn't draw on the bar or announce; Mac-off mode's heartbeat keeps
going. The tour draws at priority 90 as its own app on the bar, and puts On Air's screen and the
bar's volume back when it ends, is halted, the window closes, or On Air quits. The narration uses
the voice On Air speaks with on the bar (Home Assistant's Piper voice, or this Mac's), made once
per voice and line and kept in `~/Library/Application Support/On Air/Tour`.

To add your own sound files, put them in `~/Library/Application Support/On Air/Sounds/<theme>/`
(`tng`, `matrix`, `klingon`, `bond`, `borg`; **Open Sounds Folder** in Settings makes them).
WAV, MP3, M4A or AIFF; anything missing uses the tour's built-in, synthesized sound.

| File | Plays | Longest |
|---|---|---|
| `<theme>/alert.wav` | instead of that theme's page-alert sound, in the tour and before every spoken page alert | 6 s |
| `<theme>/intro.wav` | at the line that presents the theme (TNG: the Themes line), then the narration | 14 s |
| `<theme>/intro.json` | optional `{"leadIn": 0.45, "voiceAt": 5.8, "duck": 0.35}`: seconds of silence before the intro (up to 5 s), to line it up with the screen's animation; where in the intro the narration starts, over it (without it, the narration follows the intro); and the intro's level under the voice (0 to 1) | |
| `tng/transporter.wav` | for the beam-out; the screen's sparkle runs as long | 6 s |

Longer files are cut with a short fade, and each is brought to about the narration's loudness.
`scripts/tour-snapshot.sh` renders the panel to PNG with made-up data (no bar, no Home Assistant).

On first run macOS asks to let On Air find devices on the local network (Home Assistant
and the bar) and to control Google Chrome (Meet tabs). Signing with a Developer ID keeps
those answers across rebuilds.

### Focus

A Shortcuts automation reports Focus, with its name: Automation > Do Not Disturb >
Is Turned On > Run Immediately > Open URLs `onair://focus/on?name=Do%20Not%20Disturb`,
and a second one for Is Turned Off. The iPhone's Focus sensor in Home Assistant is a
slower fallback. The Focus tab shows when Shortcuts last reported, so a missing
automation is easy to spot.

The app can also read Focus from macOS (`INFocusStatusCenter`). That needs the
Communication Notifications capability, so `build-app.sh` embeds a Developer ID
provisioning profile from `~/.config/onair/OnAir_DeveloperID.provisionprofile` (or
`$ONAIR_PROVISION_PROFILE`) and adds the entitlement. Without the file the app still
builds and uses Shortcuts only. macOS only says on or off, so the bar shows DO NOT
DISTURB; a Shortcuts link with a name wins. `OnAir --focus-status` prints the setup.

To make the profile on a new Mac: an Xcode project with bundle ID `net.leozh.OnAir` and
the entitlement, archived, then exported with method `developer-id` and automatic
signing (`xcodebuild -exportArchive ... -allowProvisioningUpdates`). Copy
`Contents/embedded.provisionprofile` from the exported app.

How a call is detected:

| Platform | Signal |
|---|---|
| Zoom | mic held by `us.zoom.*`, or the `CptHost` meeting process (covers joined-muted) |
| Teams | mic held by `com.microsoft.teams2*` |
| Slack Huddle | mic held by `com.tinyspeck.slackmacgap*` |
| Google Meet | Chrome holds the mic and a `meet.google.com/xxx-xxxx-xxx` tab is open; stays on while muted if Chrome is still playing audio |
| FaceTime | mic held by their bundles |

On after 2 s, off after 15 s. Siri, dictation and recorder apps are ignored.

Calendar filter: Busy or Tentative, accepted (or organizer or tentative reply), not
all-day, not cancelled. The platform comes from the join link in the location.
Titles can be shown on the bar, sent to Home Assistant and spoken; each is a separate
switch in Settings.

### Releases and updates

`OnAirApp/VERSION` holds the version. `scripts/release.sh` builds and signs that version,
zips it as `On-Air-X.Y.Z.zip` with a `.sha256`, and creates GitHub release `vX.Y.Z` at the
pushed HEAD, with notes from that version's section of [CHANGELOG.md](CHANGELOG.md). Every
release updates the docs: `release.sh` stops unless CHANGELOG.md has the version's section and
this README's `readme-reviewed` line (at the bottom) names the version, so the README and its
screenshots are checked each time. It also notarizes and staples the
app with notarytool profile `onair-notary`, so a copy downloaded in a browser opens without
a Gatekeeper warning, and it stops if it can't. To set that up once: make an App Store
Connect API key (Users and Access > Integrations > App Store Connect API > Team Keys > +,
Access: Developer), download it, then run `scripts/notary-setup.sh ISSUER_ID`. The script
saves the profile in the keychain, checks it with Apple, keeps a backup of the key that only
you can read in `~/.config/onair/notary`, and deletes the downloaded file. If the keychain
loses the profile, `release.sh` saves it again from the backup.

To push from a machine whose push checks refuse public repos (a work laptop running Code
Defender, for example), use `scripts/push.sh`: it makes the repo private for the push and
public again afterwards, even if the push fails. Elsewhere, plain `git push` works.

The app's updater reads `releases/latest` from the GitHub API, with no account needed. If
the repo is private (or GitHub limits calls) it asks again with the GitHub CLI's token
(`gh auth token`), kept in memory only. It downloads the zip,
checks that the new app meets this app's designated code requirement (same Developer ID
team and bundle ID) and has the release's version, then quits, swaps the app, and opens it.
A copy that isn't signed with a Developer ID can't update itself.

## Live flight status

When you're flying, the BUSY Bar at home shows your flight as it happens, so whoever is home can
follow it without asking. It needs no Mac: Home Assistant follows the flight and the bar's On Air
Home app draws it, in the current theme's look.

- **Before you leave** (from 3 hours out): the departure time, ON TIME or the delay, and the gate.
- **In the air**: the theme's craft moving along a line from origin to destination, with the
  altitude, ground speed, plane type, miles to go and landing time taking turns underneath.
- **After landing**, for an hour: the landing time, baggage claim and arrival gate.
- **Cancelled or diverted**: in the theme's alert colours.

It shows while Home Assistant says you're away and the Mac is off; at home nothing changes.
`OnAirApp/BarApp/README.md` has the screens and the `flight.json` format.

### Setup

1. **FlightAware AeroAPI key.** Sign up for the Personal tier at
   [flightaware.com/aeroapi](https://www.flightaware.com/aeroapi/portal) and create a key. The
   tier includes $5 of queries a month. A poll is $0.005, plus $0.010 for the position in the
   air: about $0.40 for a 40-minute hop, $0.55 for an hour in the air and $1.75 for five hours
   (most of the ground cost is the 3 hours before departure). Change `ground_every`, `air_every` and `done_every` at the top
   of the automation to poll less.
2. **TripIt feed.** In TripIt, Settings > Calendar Feed gives a private iCal URL. In Home
   Assistant add it with Settings > Devices & services > Add integration > Remote Calendar, named
   TripIt, so the entity is `calendar.tripit`. Flights show up titled like `UA123 SFO to SEA`.
3. **The package.** Copy [`OnAirApp/BarApp/home-assistant-flight.yaml`](OnAirApp/BarApp/home-assistant-flight.yaml)
   to `/config/packages/onair_flight.yaml` (packages need
   `homeassistant: packages: !include_dir_named packages` in `configuration.yaml`) and restart
   Home Assistant. The presence package, `home-assistant.yaml`, has to be there too: the bar
   shows the flight only while you're away.
4. **Secrets.** In `secrets.yaml`, next to `busybar_key` from the presence package:

   ```yaml
   aeroapi_key: "YOUR_AEROAPI_KEY"
   busybar_flight_url: "http://BAR_ADDRESS/api/storage/write?path=/ext/apps_data/js_apps/net.leozh.onair_home/flight.json"
   ```

5. **The bar app** must be a version with the live flight screen; reinstall it from
   `OnAirApp/BarApp/` (`pack.sh`, then stage, install and launch).

Each minute the automation looks for the next TripIt flight. TripIt's flight number isn't always
FlightAware's, so it finds the flight once by airline, airports and departure time, then follows
FlightAware's own id. `sensor.on_air_home_flight` shows what it's doing (`finding`, `scheduled`,
`en_route`, `arrived` and so on). AeroAPI's terms limit Personal-tier data to personal use.

## Home Assistant pieces

- Piper: `homeassistant/piper-docker-compose.yml`, bound to `127.0.0.1:10200` on the NAS
  (Home Assistant uses host networking), added with the Wyoming integration.
- Spoken warnings: the app calls `media_player.play_media` with `announce: true` and a
  `media-source://tts/tts.piper` link, only when you're home, not on a call, and inside
  the hours set in Settings. It also fires `onair_meeting_soon` for other automations.
- `homeassistant/automation-meeting-warning.json` is the earlier HA-side version, now off.
- The app uses its own long-lived token (`onair-mac-helper`). Revoke it in your Home
  Assistant profile under Security if the Mac is lost.

## Status

| Part | State |
|---|---|
| On Air.app | Running; calls, calendar, AI titles (AWS CLI profile) and Focus links working |
| Calendar app source | Built and unit-tested; needs the Calendar permission once |
| Piper + Sonos announcement | Working |
| BUSY Bar output | Built and unit-tested; waiting for the hardware |
| `busybar-push` | Tested with a mock device |

When you're away, or the Mac sleeps or quits, the bar shows the theme's idle screen; see
[`docs/themes.md`](docs/themes.md#when-youre-away).

<!-- readme-reviewed: 1.5.1 -->
