# On Air Home (BUSY Bar app)

A JavaScript app that runs on the BUSY Bar itself and shows On Air's screens while the Mac is
asleep or off. It's the bar half of On Air's **Mac-off mode** (Settings > BUSY Bar).

| Mac | You | The bar shows |
|---|---|---|
| On (heartbeat under 180 s old) | any | whatever On Air draws; under it, the app keeps the idle screen up as a stand-in for any gap (Pause, a mode switch) |
| Off | guest mode on | the guest's name and the theme's guest room screen, with its animation |
| Off | home | the theme's meeting screens (IN MEETING / TIL 10:30, the warning with the bar's own countdown, NEXT 2:30 + title), a flight's screens (DEP 9:40 + route, then IN FLIGHT), or the idle screen |
| Off | away, or no word from Home Assistant | an active Uber ride after a LAX landing (`uber.json`), the live flight while a flight from Home Assistant's `flight.json` is in its window, otherwise the idle screen |

The idle screen is the one of the theme On Air last used, with a live clock, once On Air has
put that theme's files on the bar. Until then, or if the bar refuses them, it's the app's own
Star Trek TNG READY ROOM screen. The meeting and flight screens are the theme's too: its words,
colours, badges and art, as On Air draws them, with two turns of words taking 10 s each. Without
a look they're On Air's plain ones. Everything on screen is printable ASCII.

## How it's fed

| File | Written by | Contents |
|---|---|---|
| `/ext/apps_data/js_apps/net.leozh.onair_home/state.json` (the app reads `/ext/data/state.json`) | On Air, every 60 s while it drives the bar | `{v, hb, online, theme, soon, next, meetings: [{label, start, end, platform, kind}], look}`: the next 12 hours, at most 12 meetings, Unix seconds. A flight has `kind: "flight"` and its route or flight number as `label` (FLIGHT with titles off) |
| `/ext/apps_data/js_apps/net.leozh.onair_home/ha.json` (`/ext/data/ha.json`) | Home Assistant ([home-assistant.yaml](home-assistant.yaml)) every 10 minutes and when you come or go | `{"home": true, "t": 1800000000}` |
| `/ext/apps_data/js_apps/net.leozh.onair_home/flight.json` (`/ext/data/flight.json`) | Home Assistant ([home-assistant-flight.yaml](home-assistant-flight.yaml)) every 3 to 15 minutes around a TripIt flight | the flight's live status from FlightAware; see [Live flight status](#live-flight-status). The app reads it every 30 s, only while you're away and the Mac is off |
| `/ext/apps_data/js_apps/net.leozh.onair_home/uber.json` (`/ext/data/uber.json`) | Home Assistant ([home-assistant-uber.yaml](home-assistant-uber.yaml)) while an Uber ride is active after a LAX landing | the driver, car, plate, pickup ETA, arrival home, car position and fare; see [Uber ride status](#uber-ride-status). The app reads it every 15 s, only while you're away and the Mac is off |
| `/ext/user_assets/net.leozh.onair_home/look-a/` or `look-b/` (the app's own folder, drawn by relative path) | On Air, when the theme, idle words, tag, icon or guest room changes (`HomeLookSync.swift`) | the theme's idle screen, taken apart (`BarHomeLook.swift`), the guest room loop when guest mode is on, and `look.json` with its key |

`look` in state.json says which folder holds the current theme and how to put the clock in:

- `kind: "anim"` (a moving idle screen, like every built-in theme): `bg.anim` is the idle screen
  with the clock's turns left blank. Each clock character has its own small transparent loop,
  `g<char code>.anim` (`g58.anim` is the colon), as long as `bg.anim`. It shows the glyph in the
  theme's font and colour, with the dark edge effects get, exactly when the real idle screen
  shows the clock, and nothing otherwise. `clock` gives the template (`{clock}`), line 2's box
  (`x`, `w`, `y`) and each character's width (`g`); the app centres the time in the box with a
  1-pixel gap between characters, the same sum On Air uses.
- `kind: "elements"` (a still idle screen): On Air's own draw elements, with `{clock}` in the
  text and the images in the folder.
- `colors`: the theme's colours for the meeting screens. `h24: false`: On Air's clock is h:mm.
- `screens`: the theme's `next`, `soon`, `now` (a meeting on), `flight` and `inFlight` screens,
  each `{icon, x, words}`: `icon` is `app` (the app's badge, `app-<app>.png` in the folder) or a
  file in the folder, `x` is where the words start, and `words` are one or two turns with
  `{time}` to fill. `soon.prefix` goes before the bar's own countdown (IN, or a theme's word when
  it leaves room); `now.until` and `inFlight.until` are line 2 (`TIL {time}`). Screens that
  don't check out are dropped and the rest of the look stays.
- `screens.live`: the live flight screen's `craft` (`craft.png` in the folder, with its size
  `cw` x `ch`, at most 12 x 7) and its `landed`, `cancelled` and `diverted` words. `colors` adds
  `alert1` and `alert2`, the theme's alert colours. Without `live` the app flies its own plain
  airliner and says LANDED, CANCELED and DIVERTED.
- `guest`: the guest room screen, `{anim: "look-a/guest.anim"}`. It is there only while guest mode
  is on. The app shows it instead of meetings, flights and the Uber ride when the Mac is off, and
  as the stand-in under On Air's screen while the Mac is on.

A flight in the calendar keeps its flight screen until it leaves (never the countdown), then
shows the theme's in-flight words with the route and the landing time taking turns, while Home
Assistant says you're home. Away, it's the live flight screen below when Home Assistant tracks
the flight, and the idle screen otherwise.

## Live flight status

While you're away and the Mac is off, the bar shows your flight as it happens, so whoever is
home can follow it. Home Assistant's [home-assistant-flight.yaml](home-assistant-flight.yaml)
finds your next flight in TripIt, asks FlightAware AeroAPI about it, and writes `flight.json`.
It needs no Mac, so a trip of any length works, and it fetches TripIt every 15 minutes, so a
flight you book or change on the road shows within 15 minutes.
The app shows it from 3 hours before departure to an hour after landing, in the theme's look:

| Phase | Line 1 | Line 2 (one item every 5 s) |
|---|---|---|
| Before it leaves | the theme's flight words with the departure time (SHUTTLE, then DEP 9:40), beside the flight icon | ON TIME or DELAYED 25 (DELAY 25 where that doesn't fit, 1:25 from an hour) in the soon colour; GATE C12 (or TERM 4); the route; the flight number |
| Taxiing and in the air | the origin, the route line with the theme's craft at the flight's progress (flown part solid, the rest dotted), the destination | the theme's in-flight words (AT WARP), altitude (35,000 FT), ground speed (512 MPH), the plane (737-800), miles to go (339 MI TO GO), LANDS 11:20 |
| Landed, for an hour | the theme's landed words (DOCKED, then LANDED) | AT 11:24, BAGS 5, GATE B7 |
| Cancelled or diverted | CANCELED or DIVERTED (or the theme's words) in the alert colour | the route and the flight number, in the second alert colour |

Times are the bar's own time zone, which is home's. Data more than 15 minutes old (Home
Assistant couldn't reach FlightAware, or is down) stays up with a 2 x 2 mark in the soon colour
in the top right corner; data more than 6 hours old isn't shown. A missing or broken
`flight.json` keeps the last good one. Home, or with the Mac on, nothing changes.

`flight.json` is compact ASCII JSON, Unix seconds, `null` where FlightAware has nothing:

| Field | What it is |
|---|---|
| `v`, `t`, `stale` | format 1; when the data came from FlightAware; `true` when the latest poll failed and this is the last good data |
| `id`, `from`, `to`, `route` | the flight number shown (FlightAware's, ZZ1012), the airports (IATA) and `SEA-SFO` |
| `st` | `scheduled`, `delayed` (15 minutes or more), `departed` (left the gate), `en_route`, `landed`, `arrived` (at the gate), `cancelled` or `diverted` |
| `so`, `eo`, `ao` | scheduled, estimated and actual gate departure (out) |
| `sf`, `ef`, `af` | takeoff (off) |
| `sn`, `en`, `an` | landing (on) |
| `si`, `ei`, `ai` | gate arrival (in) |
| `dly`, `adly` | departure and arrival delay, minutes |
| `pct`, `mi`, `flown`, `togo` | progress (%), the filed route's statute miles, miles flown and to go |
| `alt`, `mph`, `hdg` | altitude (feet), ground speed (mph) and heading (degrees), in the air |
| `type`, `tname`, `reg` | the ICAO type (E145), its short name (EMBRAER 145) and the registration |
| `gate`, `term`, `agate`, `aterm`, `bag` | origin gate and terminal, destination gate and terminal, baggage claim |

To try it without a flight, write a made-up `flight.json` (Mac off, `ha.json` saying away):

```sh
now=$(date +%s)
printf '{"v":1,"t":%d,"id":"ZZ123","from":"SEA","to":"SFO","route":"SEA-SFO","st":"en_route","so":%d,"af":%d,"en":%d,"pct":40,"alt":35000,"mph":512,"tname":"737-800","mi":679,"togo":407}' \
  "$now" "$((now-3600))" "$((now-3000))" "$((now+3300))" |
  curl -sS -X POST -H "X-API-Token: $BAR_KEY" --data-binary @- \
  "$BAR/api/storage/write?path=/ext/apps_data/js_apps/net.leozh.onair_home/flight.json"
```

## Uber ride status

After a TripIt flight lands at LAX, the bar follows the Uber ride home with no Mac. A small poller on
the always-on NAS runs [`@crafter/uber-cli`](https://github.com/crafter-station/uber-cli) every
minute and writes the CLI's raw JSON to Home Assistant's `/config/onair_uber/uber.json`.
[home-assistant-uber.yaml](home-assistant-uber.yaml) starts that poller when
`sensor.on_air_home_flight` says the flight landed or arrived at LAX, stops it when
`person.leo_zhadanovsky` is home, and writes the compact `uber.json` below to the bar. The flight
sensor keeps showing that landing until the next TripIt flight is near, so getting home stores the
flight's memo key in `input_text.onair_uber_done_key`, and the same landing never starts the poller
again: not on a brief away reading at home, an errand, or leaving for the next trip. A new flight
has a new key. Turning `input_boolean.onair_uber_track` on by hand works for a ride away from LAX.

The Uber session is encrypted by the CLI and stays in its `UBER_HOME` on the NAS. No Uber password,
SMS code or session key belongs in this repo. The poller only reads ride status; it never requests
or cancels a ride.

The app shows an active ride in the theme's own ride art and words, ahead of the landed flight.
Line 1 is the theme's pickup words with the ETA, or its home words with the arrival time once
the pickup ETA is gone. Line 2 opens with the theme's ride words, then takes turns with the
driver, car and plate, pickup ETA, arrival home, the car's distance from home, PIN and fare. Both
lines use the theme's text width and scroll like its other screens. Data more than 15 minutes old
gets the small stale mark; data more than 30 minutes old isn't shown. A missing or broken file
keeps the last good one. Home, or with the Mac on, nothing changes.

`uber.json` is compact ASCII JSON, Unix seconds, `null` where Uber has nothing:

| Field | What it is |
|---|---|
| `v`, `t`, `stale`, `active` | format 1; when Home Assistant read the ride; `true` when the latest poll failed; whether there is a ride to show |
| `state`, `status`, `headline`, `detail` | Uber's ride state and its own words |
| `driver`, `car`, `plate`, `pin`, `fare` | who is coming, what they drive, and the pickup PIN |
| `pickup` | Uber's short pickup ETA, such as `4 min` |
| `arrival` | when Uber expects to reach the destination, Unix seconds, 0 when unknown |
| `lat`, `lon` | the car's position |
| `home_lat`, `home_lon` | `zone.home`, so the bar can say how far the car is from home |
| `stops` | Uber's waypoints, for future screens |

To try it without a ride, write a made-up active `uber.json` (Mac off, `ha.json` saying away):

```sh
now=$(date +%s)
printf '{"v":1,"t":%d,"active":true,"stale":false,"status":"DRIVER_ASSIGNED","headline":"DRIVER ON THE WAY","driver":"Sam","car":"White Prius","plate":"ABC123","pin":"1234","pickup":"4 min","arrival":%d,"lat":37.618,"lon":-122.375,"home_lat":37.7749,"home_lon":-122.4194}' \
  "$now" "$((now+1200))" | curl -sS -X POST -H "X-API-Token: $BAR_KEY" --data-binary @- \
  "$BAR/api/storage/write?path=/ext/apps_data/js_apps/net.leozh.onair_home/uber.json"
```

## How it draws

- Priority 20 under its own name; On Air draws at 50, or 60 for a call, the 3-minute warning and
  a page, so On Air always wins. On Air's screens
  expire 180 s after its last redraw, so a Mac that dies hands the screen over.
- While the Mac is on, a stand-in the bar refuses (409: On Air's screen is up) is tried again
  only after 30 s, and its refusals never count toward the stale-screen clear below. On Air
  takes its old elements down in the same draw as its new ones, so its own redraws leave no gap.
- A moving theme screen is drawn in one request, every loop and glyph under new ids (A and B in
  turn), with the old ids removed in the same draw: the bar starts the new loops on the same
  frame and the screen is never blank. It's redrawn once a minute, at the minute, by a one-shot
  `setTimeout`, so the clock turns and the loops restart together. The built-in themes' loops
  (6 and 15 s) divide a minute, so the restart falls where the loop would start over anyway.
- Before the Mac sleeps or On Air quits, On Air writes `online: false` and clears its screen, so
  the app takes over at once.
- `ha.json` older than 30 minutes is ignored and the last answer stands. Until Home Assistant has
  said anything, the app treats you as away.
- If draws keep being refused while the heartbeat is over 240 s old (a screen with no timeout,
  from an older On Air), the app clears the whole screen, at most once every 10 minutes. It
  never does this while the Mac is on.

Reinstalling the app wipes its folder, look files included. When On Air does the install, it puts
them back at once. Otherwise it checks for them every 10 minutes and puts them back; quitting and
reopening On Air does it at once (30 s after it starts).

## Build and test

```
node OnAirApp/BarApp/test.js                # the app's logic against a fake bar
python3 OnAirApp/BarApp/test-flight-ha.py   # home-assistant-flight.yaml, offline (PyYAML, Jinja2)
python3 OnAirApp/BarApp/test-uber-ha.py     # home-assistant-uber.yaml, offline
python3 OnAirApp/BarApp/test-onair-home-ha.py   # home-assistant.yaml's relaunch, offline
OnAirApp/BarApp/pack.sh                     # OnAirApp/build/net.leozh.onair_home.tgz (ustar, no AppleDouble files)
```

`test-flight-ha.py` runs the package's automation and script minute by minute through Jinja2's
sandbox with Home Assistant's template functions, a made-up TripIt calendar and made-up AeroAPI
answers (`fixtures/aeroapi/`, shaped like real ones): finding the flight, the poll cadence, every
phase of `flight.json`, a failed poll, a connection, and the aircraft table matching
`AircraftTypes.swift`.

`test-uber-ha.py` runs the tracking automation's actions minute by minute: a LAX landing starts
the poller, home stops it and marks the flight done, and a brief away reading, an errand and
leaving for the next trip with the old flight still showing don't start it again, while a new LAX
flight does and turning it on by hand still works. It also renders the publish templates with the
made-up Uber CLI answer in `fixtures/uber-status.json`: driver, car, plate, PIN, pickup ETA,
arrival and home coordinates, no ride, and a CLI error.

`test-onair-home-ha.py` runs `home-assistant.yaml`'s relaunch every 2 minutes against a made-up
bar: a start after two "App is not running" reads, another app, the app not installed, errors and
odd answers, once per boot, a bar just up, a broken run of reads, dry run, a start that doesn't
take, an update that stops the app, and a Home Assistant restart.

`look-tng.json` is On Air's own `look` for TNG, which `test.js` feeds the app.
`BarHomeLookTests` fails when it goes out of date; refresh it with
`ONAIR_WRITE_FIXTURES=1 swift test --filter BarHomeLookFixtureTests`.

## Install

On Air installs it: Settings > BUSY Bar > On Air Home > **Install** (or **Update**). On Air carries
the version it was built with, so it needs no download. It stages, installs and launches the app
with the bar's apps API (`POST /api/apps/stage`, `/api/apps/install`, `/api/apps/launch`), never
quits or removes another app, puts the theme's look back at once, and turns on handing over to On
Air Home. It checks `GET /api/apps/list` when it starts, every 30 minutes and when the pane opens,
and with **Keep On Air Home up to date** on (the default) it updates an installed copy that's older
than its own, at most once per launch. An update on its own only stages and installs: it doesn't
launch the app, so the bar keeps showing what it was and runs the new version the next time it
starts the app. It never installs the app on a bar that doesn't have it. The same section shows
what Home Assistant last wrote to `ha.json`.

The bar's APPS menu remembers the app you pick there, and a launch through the API doesn't change
that, so pick On Air Home in the menu once. As a backstop, the presence package
([home-assistant.yaml](home-assistant.yaml)) starts On Air Home again when the bar answers
`GET /api/apps/running` with 404 `{"error":"App is not running"}` on two reads 3 minutes apart,
with the bar up 5 minutes and the app in `/api/apps/list`. It does that at most once per bar boot
(`system.boot_time` in `GET /api/status`), plus one retry if the start doesn't take, then leaves a
Home Assistant notification. A new On Air Home version starts the count again. It begins in a dry
run that only says it would start the app; the package's first lines say how to go live.

### By hand

Without On Air, or from a clone, download `net.leozh.onair_home.tgz` from the [latest release](https://github.com/leozhad/onair-sign/releases/latest)
(or pack it from a clone with `OnAirApp/BarApp/pack.sh`, into `OnAirApp/build/`), then stage,
install and launch it with the bar's HTTP API (HTTP API over Wi-Fi on, and the bar's access key):

```sh
BAR='http://BAR_ADDRESS'; BAR_KEY='BAR_ACCESS_KEY'
curl -sS -X POST -H "X-API-Token: $BAR_KEY" "$BAR/api/apps/quit"     # when updating; 409 if nothing runs
curl -sS -X POST -H "X-API-Token: $BAR_KEY" -H 'Content-Type: application/octet-stream' \
  --data-binary @net.leozh.onair_home.tgz "$BAR/api/apps/stage"   # gives install_key
curl -sS -X POST -H "X-API-Token: $BAR_KEY" "$BAR/api/apps/install?install_key=INSTALL_KEY"
curl -sS -X POST -H "X-API-Token: $BAR_KEY" "$BAR/api/apps/launch?app_id=net.leozh.onair_home"
```

Then set the bar's mode selector to APPS and pick On Air Home once, so the APPS menu brings it
back after a restart. Reinstall only while On Air can reach the bar, since installing wipes the
look files and only On Air puts them back.
