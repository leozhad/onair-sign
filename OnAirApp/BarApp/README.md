# On Air Home (BUSY Bar app)

A JavaScript app that runs on the BUSY Bar itself and shows On Air's screens while the Mac is
asleep or off. It's the bar half of On Air's **Mac-off mode** (Settings > BUSY Bar).

| Mac | You | The bar shows |
|---|---|---|
| On (heartbeat under 180 s old) | any | whatever On Air draws; the app draws nothing |
| Off | home | IN MEETING / TIL 10:30, IN + a countdown (the warning), NEXT 2:30 + title, or the READY ROOM clock |
| Off | away, or no word from Home Assistant | the READY ROOM clock |

The screens use On Air's Star Trek TNG colours and art, in printable ASCII only.

## How it's fed

| File (the app reads `/ext/data/...`) | Written by | Contents |
|---|---|---|
| `/ext/apps_data/js_apps/net.leozh.onair_home/state.json` | On Air, every 60 s while it drives the bar | `{v, hb, online, theme, soon, next, meetings: [{label, start, end, platform}]}`: the next 12 hours, at most 12 meetings, Unix seconds |
| `/ext/apps_data/js_apps/net.leozh.onair_home/ha.json` | Home Assistant ([home-assistant.yaml](home-assistant.yaml)) every 10 minutes and when you come or go | `{"home": true, "t": 1800000000}` |

- The app draws at priority 20 under its own name; On Air draws at 50, so On Air always wins.
  On Air's screens expire 180 s after its last redraw, so a Mac that dies hands the screen over.
- Before the Mac sleeps or On Air quits, On Air writes `online: false` and clears its screen, so
  the app takes over at once.
- `ha.json` older than 30 minutes is ignored and the last answer stands. Until Home Assistant has
  said anything, the app treats you as away.
- If draws keep being refused while the heartbeat is over 240 s old (a screen with no timeout,
  from an older On Air), the app clears the whole screen, at most once every 10 minutes.

## Build and test

```
node OnAirApp/BarApp/test.js     # the app's logic against a fake bar
OnAirApp/BarApp/pack.sh          # OnAirApp/build/net.leozh.onair_home.tgz (ustar, no AppleDouble files)
```

Install steps are in the Mac-off mode report. In short: stage the `.tgz` with
`POST /api/apps/stage`, install it with the returned key, launch it, then set the bar's mode
selector to APPS and pick On Air Home once, so the APPS menu brings it back after a restart.
