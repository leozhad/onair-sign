# On Air Home (BUSY Bar app)

A JavaScript app that runs on the BUSY Bar itself and shows On Air's screens while the Mac is
asleep or off. It's the bar half of On Air's **Mac-off mode** (Settings > BUSY Bar).

| Mac | You | The bar shows |
|---|---|---|
| On (heartbeat under 180 s old) | any | whatever On Air draws; under it, the app keeps the idle screen up as a stand-in for any gap (Pause, a mode switch) |
| Off | home | the theme's meeting screens (IN MEETING / TIL 10:30, the warning with the bar's own countdown, NEXT 2:30 + title), a flight's screens (DEP 9:40 + route, then IN FLIGHT), or the idle screen |
| Off | away, or no word from Home Assistant | the idle screen |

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
| `/ext/user_assets/net.leozh.onair_home/look-a/` or `look-b/` (the app's own folder, drawn by relative path) | On Air, when the theme, idle words, tag or icon change (`HomeLookSync.swift`) | the theme's idle screen, taken apart (`BarHomeLook.swift`), and `look.json` with its key |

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

A flight keeps its flight screen until it leaves (never the countdown), then shows the theme's
in-flight words with the route and the landing time taking turns, while Home Assistant says
you're home. Away, it's the idle screen, as for meetings.

## How it draws

- Priority 20 under its own name; On Air draws at 50, so On Air always wins. On Air's screens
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

Reinstalling the app wipes its folder, look files included. On Air checks for them every 10
minutes and puts them back; quitting and reopening On Air does it at once (30 s after it starts).

## Build and test

```
node OnAirApp/BarApp/test.js     # the app's logic against a fake bar
OnAirApp/BarApp/pack.sh          # OnAirApp/build/net.leozh.onair_home.tgz (ustar, no AppleDouble files)
```

`look-tng.json` is On Air's own `look` for TNG, which `test.js` feeds the app.
`BarHomeLookTests` fails when it goes out of date; refresh it with
`ONAIR_WRITE_FIXTURES=1 swift test --filter BarHomeLookFixtureTests`.

To install: stage the `.tgz` with `POST /api/apps/stage`, install it with the returned key,
launch it, then set the bar's mode selector to APPS and pick On Air Home once, so the APPS menu
brings it back after a restart.
