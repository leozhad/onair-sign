# On Air

On Air turns a [BUSY Bar](https://busy.app/products/busy-bar) in the hallway into an "on air" sign
for a home office. A Mac menu bar app shows on the bar when you're on a call, your next meeting, Do
Not Disturb and page alerts, in a theme you pick. With Home Assistant, your speakers warn you before
a meeting when you're home, and the bar keeps going while the Mac sleeps, down to your flight, live,
while you travel.

![The five built-in themes: idle, next meeting, on a call, Do Not Disturb and a page alert](docs/screenshots/themes.png)

## What it does

| | |
|---|---|
| Calls | ON AIR while Zoom, Teams, Google Meet, a Slack huddle or FaceTime has a call, with the app and when it ends |
| Meetings | The next meeting and its title, then a countdown 3 minutes before. Flights get their own screen and are never announced. |
| Focus | DO NOT DISTURB, or the Focus's name, from macOS, Shortcuts or your iPhone |
| Page alerts | The theme's red alert when your paging service emails a page, a Home Assistant switch turns on, or a link asks |
| Sounds | Spoken warnings and page alerts on the house speakers, the Mac or the bar's speaker, as you choose |
| Themes | Star Trek TNG, The Matrix, Klingon, James Bond and Borg, or your own from GitHub or any link |
| Mac-off mode | On Air Home, an app on the bar, carries on with your meetings while the Mac sleeps |
| Live flight status | While you fly, the bar at home follows your flight, through Home Assistant and FlightAware |
| Uber ride home | After your flight lands at LAX, the bar follows your Uber: driver, car, plate, pickup ETA, arrival home and distance |
| Guest room | While a guest stays, the bar shows their name and a room screen in your theme's style, with meeting and travel screens set aside |
| The tour | A narrated tour of about four minutes of every screen on the bar, for you or a guest |
| Updates | From GitHub Releases, with no account |

A call shows 2 seconds after its app takes the microphone (for Meet, Chrome with a Meet tab open;
Zoom also by its meeting process, so joining muted counts) and clears 15 seconds after it ends. The menu bar icon copies the sign; click it
for a live view of the bar, Pause, the Page Alerts switch, a test announcement, the tour and
Settings. Guest room mode is in the menu and in Settings > BUSY Bar: type the guest's name and
the bar shows it instead of meetings, flights and Uber rides. Urgent page alerts still show, and
meeting warnings stay quiet. On Air Home keeps the guest screen on the bar when the Mac is off.

| Next meeting | On a call | Page alert |
|---|---|---|
| ![The menu before a meeting](docs/screenshots/menu-next-meeting.png) | ![The menu on a Zoom call](docs/screenshots/menu-on-call.png) | ![The menu during a page alert](docs/screenshots/menu-alert.png) |
| ![Mini BUSY Bar icon](docs/screenshots/menubar-bar-next-meeting.png) ![Sign icon](docs/screenshots/menubar-icon-next-meeting.png) | ![Mini BUSY Bar icon](docs/screenshots/menubar-bar-on-call.png) ![Sign icon](docs/screenshots/menubar-icon-on-call.png) | ![Mini BUSY Bar icon](docs/screenshots/menubar-bar-alert.png) ![Sign icon](docs/screenshots/menubar-icon-alert.png) |

## What you need

- A Mac with macOS 14 or later, and a BUSY Bar over Wi-Fi or USB. On Air is tested on the bar's
  firmware 1.6.2 (API 29.1.0) and 1.5.1 (API 27.16.0); 1.0.2 can't play its moving screens.
- For the parts you want:
  - **Calendars**: Calendar app accounts (Google, iCloud, Exchange), a local MCP server for your
    Outlook calendar and mail, or both. Microsoft 365 in the Calendar app needs macOS 27.3, since
    Exchange Online has blocked the old EWS sign-in from October 1, 2026.
  - **Home Assistant**, for presence (its iPhone app, a UniFi network), the house speakers with
    Piper, Mac-off mode and live flight status.
  - **Amazon Bedrock** in an AWS account, to shorten titles for the sign.
  - **A paging service** that emails each page.
  - **A FlightAware AeroAPI key** and a **TripIt** calendar feed, for live flight status.
  - **An always-on machine** running `@crafter/uber-cli`, for Uber ride status after a LAX landing.

## Install

1. Download `On-Air-X.Y.Z.dmg` from [Releases](https://github.com/leozhad/onair-sign/releases/latest),
   open it and drag **On Air** onto **Applications**, then open it from Applications. The installer
   and the app are signed and notarized.
2. Allow what macOS asks: the local network (the bar and Home Assistant), Google Chrome (to see a
   Meet tab) and, if you use the Calendar app, your calendars.
3. Open Settings from the menu bar icon and set up the parts you have.

On Air looks for a new version once a day (Settings > General > Updates) and installs one only if
it's signed by the same developer.

## Set up

### BUSY Bar

Settings > BUSY Bar: turn on **Drive my BUSY Bar** and enter its address (`10.0.4.20` over USB, or
its Wi-Fi name or address) and its HTTP access key; over Wi-Fi, turn on the bar's HTTP API over
Wi-Fi. macOS allows plain http only to an IP address, so On Air looks up a Wi-Fi name, on your own
network only.

A call, the 3-minute warning and a page alert show over a status you set with the bar's Draw tool;
the other screens let your status win. When another app has the screen, Settings says "Connected,
screen held" and On Air tries again every 30 seconds.

### Home Assistant

Settings > Home > Home Assistant: the address, a long-lived token (your profile > Security) and your person
entity. On Air speaks warnings only when you're home, and not while you're using the Mac
(Settings > Sound & Alerts > Quiet at the Mac, on by default). It keeps `sensor.onair_call`, `_next_meeting`,
`_focus` and `_sign` current, and fires `onair_meeting_soon` before a meeting.
[`homeassistant/`](homeassistant/) has Piper's `docker-compose` file (add it with the Wyoming
integration) and an On Air dashboard.

### Calendar

Settings > Calendar: the Calendar app's accounts, an Outlook MCP server, or both. On Air reads them
every 5 minutes (30 at night) and counts busy or tentative meetings you've accepted or organized, not
all-day or cancelled; the app comes from the join link. Three switches send titles to the bar, to Home
Assistant and to the spoken warnings.

- **Outlook MCP server**: any local stdio MCP server for your Outlook calendar and mail. On Air calls
  `calendar_view` (or the tool named in Settings) and `email_search`. Put environment variables in
  front of the command (`/usr/bin/env NAME=value /path/to/server`), and add tool folders outside
  Homebrew's and the system's with `defaults write net.leozh.OnAir extraToolPaths -string "$HOME/tools/bin"`.
- **Amazon Bedrock** shortens titles to fit the sign, cached on the Mac. Sign in with an AWS CLI
  profile, or let **Set Up…** make IAM Roles Anywhere for you: a certificate on this Mac and a role
  that can only call Bedrock models ([docs/roles-anywhere.md](docs/roles-anywhere.md)). The model is
  picked by name, or Automatic (the newest Claude Haiku).

### Focus

Settings > Home > Focus > **Read Focus from macOS** shows DO NOT DISTURB for any Focus. For its name, add a
Shortcuts automation: Do Not Disturb > Is Turned On > Run Immediately > Open URLs
`onair://focus/on?name=Do%20Not%20Disturb`, and another for Is Turned Off with `onair://focus/off`.
The iPhone's Focus through Home Assistant is a slower fallback.

### Page alerts

Settings > Sound & Alerts > Page alerts. An alert holds the sign until it's cleared in the menu, from its switch or
after the time you set. It comes from your paging service's emails (enter the sender, or its domain,
in **Sender contains**; On Air checks Outlook every minute through the MCP server), a Home Assistant
switch such as `input_boolean.on_air_alert`, or `onair://alert?level=SEV2` (`onair://alert/off`).
Only the severity goes to the sign and Home Assistant unless you turn on **Show on the sign** for the
page's title. See [docs/themes.md](docs/themes.md#page-alerts).

### Sound & Alerts

Settings > Sound & Alerts sets where meeting warnings, page alerts and the tour's demo play: the house
speakers, this Mac or the bar's speaker, each with a volume and a Test button. Its values are fields
with steppers. It also sets how long before a meeting the warning comes and the hours On Air speaks.
Page alerts play the theme's alert sound first. [docs/sounds.md](docs/sounds.md) has the details and
how to add your own sounds.

### Themes

Settings > Theme picks a theme and previews every screen. **Get a theme** installs one from a GitHub
repo or any https link; themes are only colours, words and pictures. To make one, copy a built-in
theme in the Themes folder. [docs/themes.md](docs/themes.md) has each theme's screens and the format.

### Mac-off mode

Every minute, On Air sends On Air Home, the bar's own app, a heartbeat, the next 12 hours of meetings
and the theme's look, and Home Assistant tells it whether you're home. When the Mac sleeps, the bar
shows your meetings while you're home, your flight while you're away and flying, your Uber after a
LAX landing, and otherwise the theme's idle screen with a live clock.

1. Settings > BUSY Bar > On Air Home > **Install**. On Air carries the matching On Air Home,
   installs it on the bar over your network and starts it, and sets When the Mac sleeps or quits to
   **Hand over to On Air Home**. Then pick On Air Home once in the bar's APPS menu, so it comes back
   after the bar restarts. The section says whether it's installed and which version; with **Keep On
   Air Home up to date** on, On Air updates it when a new On Air carries a newer one, without
   starting it, so the bar keeps showing what it was. To install it by hand instead, see
   [OnAirApp/BarApp/README.md](OnAirApp/BarApp/README.md#install).
2. Add the presence package [home-assistant.yaml](OnAirApp/BarApp/home-assistant.yaml) to Home
   Assistant, as its first lines say. The same section shows what Home Assistant last told the bar.
   The package also starts On Air Home again, once, when the bar comes back from a restart (a
   nightly firmware update, say) with no app running, so it works with the Mac away. It begins in
   a dry run that only leaves a notification; its first lines say how to let it start the app.

**Keep the sign current when the Mac is locked at home**, in the same section, keeps a Mac on the
power adapter from idle sleep while you're home.

### Live flight status

![The live flight screen: the shuttle crosses SEA to LAX while altitude, speed, plane, miles to go and landing time take turns](docs/screenshots/live-flight.gif)

While you fly, the bar at home shows your flight with no Mac needed: the departure time, any delay
and the gate before you leave; the theme's craft along the route in the air, with altitude, speed,
plane, miles to go and landing time; and the landing time, baggage claim and gate for an hour after.
Home Assistant follows the flight and On Air Home draws it while you're away and the Mac is off.
It works for a trip of any length, and a flight you book or change on the road shows within 15
minutes.

1. Make a key on FlightAware's AeroAPI Personal tier ([flightaware.com/aeroapi](https://www.flightaware.com/aeroapi/portal)).
   It includes $5 of queries a month, and a flight costs about $0.40 (40 minutes in the air) to
   $1.75 (five hours). `ground_every` at the top of the automation polls less before departure.
2. Add TripIt's private feed (TripIt > Settings > Calendar Feed) to Home Assistant as a Remote
   Calendar named TripIt.
3. Copy [home-assistant-flight.yaml](OnAirApp/BarApp/home-assistant-flight.yaml) to
   `/config/packages/onair_flight.yaml`, add the two secrets its first lines name, and restart Home
   Assistant. It needs the presence package and On Air Home 0.4.1 or later.

AeroAPI's terms limit Personal-tier data to personal use. The screens and `flight.json` are in
[OnAirApp/BarApp/README.md](OnAirApp/BarApp/README.md#live-flight-status).

### Uber ride home

![The Uber ride screen: the pickup ETA on line 1 while the driver, car and plate, pickup, arrival home and distance from home take turns](docs/screenshots/uber-ride.gif)

After your TripIt flight lands at LAX, the bar follows your Uber home with no Mac: the driver, car,
plate and pickup ETA, then the arrival home and how far the car is from home. A small poller on an
always-on NAS runs `@crafter/uber-cli`; Home Assistant starts it at landing and stops it when
you're home. The CLI's encrypted session stays on the NAS, and the poller only reads ride status.

1. Set up the NAS poller in [OnAirApp/BarApp/onair-uber/](OnAirApp/BarApp/onair-uber/README.md)
   and sign in once with your phone and Uber's SMS code.
2. Copy [home-assistant-uber.yaml](OnAirApp/BarApp/home-assistant-uber.yaml) to
   `/config/packages/onair_uber.yaml`. It needs the live flight package and the presence package.
3. Add the `busybar_uber_url` secret its first lines name, then restart Home Assistant. It needs
   On Air Home 0.4.5 or later. `input_boolean.onair_uber_track` turns on at a LAX landing and off
   when you're home. Getting home also marks that flight done in `input_text.onair_uber_done_key`,
   so later trips out don't start it again until a new flight lands at LAX. Turn it on by hand to
   follow a ride away from LAX.

### The tour

![The tour panel during the live flight step](docs/screenshots/tour-panel.png)

**Take the Tour…** in the menu (or Settings > BUSY Bar > Tour) plays a narrated tour of about four
minutes on the bar: each screen, every theme and its page alert, guest room mode, the house
speakers' warning, a made-up flight to LAX and the Uber ride home after it lands, and a beam-out
to end. It narrates for you, or for a guest by name. On Air's own screens and announcements wait
until it ends.

### Settings and links

Settings has six panes, and every adjustable number has its own field and stepper.

<details>
<summary>Every Settings tab</summary>

| General | BUSY Bar | Home |
|---|---|---|
| ![General settings](docs/screenshots/settings-general.png) | ![BUSY Bar settings](docs/screenshots/settings-busybar.png) | ![Home settings](docs/screenshots/settings-home.png) |

| Calendar | Sound & Alerts | Theme |
|---|---|---|
| ![Calendar settings](docs/screenshots/settings-calendar.png) | ![Sound and alerts settings](docs/screenshots/settings-sound-alerts.png) | ![Theme settings](docs/screenshots/settings-theme.png) |

</details>

On Air answers `onair://focus/on?name=…`, `onair://focus/off`, `onair://alert?level=SEV2`,
`onair://alert/off`, `onair://refresh`, `onair://test-announcement` and `onair://test-page-alert`.

## How it fits together

![On Air architecture](docs/diagrams/onair-sign-architecture.png)

Edit [the draw.io source](docs/diagrams/onair-sign-architecture.drawio) in draw.io, or open the link
in [preview-url.txt](docs/diagrams/preview-url.txt).

## Privacy and security

- On Air opens no ports. It reaches the bar and Home Assistant on your network, and the internet
  only for what you set up: Bedrock, GitHub (updates and themes), and your calendar and mail.
- The bar's access key (`busybar-access-key`) and the Home Assistant token (`onair-ha-token`) live
  in your Keychain. If the Mac is lost, revoke the token in Home Assistant.
- AWS sign-in is a CLI profile's own, or IAM Roles Anywhere: a certificate and key only your user can
  read, for a role that can only list and call Bedrock models. No long-lived keys.
- Meeting titles reach the bar, Home Assistant, the warnings and Bedrock only with their switches
  on. A page sends only its severity unless you turn on page titles.
- Home Assistant keeps the bar's key and the AeroAPI key in its `secrets.yaml`; the bar holds no
  Home Assistant token. With the bar's key, Home Assistant writes On Air Home's data files, reads
  the bar's status and which app runs, and starts On Air Home after a restart. It never installs,
  stops or removes an app.
- Uber ride status comes from an unofficial CLI on your NAS. Its encrypted session and key stay
  there, and the poller only reads ride status; it never requests or cancels a ride.
- The updater installs only builds signed by the same developer. Themes are data (JSON, PNG and
  text, over https, 8 MB at most).
- The screenshots and pictures here use made-up data.

## Building from source

```
git clone https://github.com/leozhad/onair-sign
cd onair-sign/OnAirApp
swift test
scripts/build-app.sh --install   # builds, signs, copies to ~/Applications and opens it
```

Sign with a Developer ID so macOS keeps its permissions across rebuilds and the app can update
itself. [docs/building.md](docs/building.md) covers signing, reading Focus from macOS, the
screenshots, On Air Home's tests and the release script.

## Releases

`OnAirApp/VERSION` holds the version and [CHANGELOG.md](CHANGELOG.md) the notes;
`OnAirApp/scripts/release.sh` builds, notarizes and publishes the GitHub release. For each release:

1. Add the version's `## [X.Y.Z] - YYYY-MM-DD` section to CHANGELOG.md.
2. Review this README, its screenshots and the architecture diagram. Retake the pictures
   ([how](docs/building.md#screenshots-and-pictures)), and update the diagram when the release
   changes how the parts connect.
3. Set the last line of this file to `<!-- readme-reviewed: X.Y.Z -->`. `release.sh` stops without
   it or the CHANGELOG section.
4. Commit and push (`scripts/push.sh` where push checks refuse public repos), then run
   `scripts/release.sh`.

## What's in this repo

| Folder | What's in it |
|---|---|
| `OnAirApp/` | The menu bar app (SwiftUI), its core library and tests, the built-in themes and scripts |
| `OnAirApp/BarApp/` | On Air Home for the BUSY Bar, and its Home Assistant packages |
| `homeassistant/` | Piper's `docker-compose` file, the On Air dashboard, and an older announcement automation (off) |
| `busybar-push/` | Sends any image, GIF or video to the bar, cropped by Claude on Bedrock |
| `mockups/` | Pixel mockups of the bar's screens |
| `docs/` | Themes, sounds, building, IAM Roles Anywhere, and research on the hardware, call detection and presence |

## Licence

On Air is under the BSD 3-Clause licence ([LICENSE](LICENSE)). The files in `busybar-push/vendor/`
come from the BUSY Bar firmware and stay under GPL-2.0-or-later. Star Trek, The Matrix, James Bond
and the other names the themes nod to belong to their owners; the themes are unofficial, and their
pixel art and sounds were made for this project.

<!-- readme-reviewed: 1.8.3 -->
