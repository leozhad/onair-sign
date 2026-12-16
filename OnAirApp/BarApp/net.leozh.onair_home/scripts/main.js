// On Air Home: On Air's screens on the BUSY Bar while the Mac is asleep or off.
//
// Leave the bar in APPS mode with this app picked. Two files in the app's own storage feed it:
//   /ext/data/state.json  from On Air every 60 s (Unix seconds):
//     {v, hb, online, theme, soon, next, meetings: [{label, start, end, platform}]}
//   /ext/data/ha.json     from Home Assistant every 10 minutes and when you come or go: {home, t}
//   /ext/data/flight.json from Home Assistant every 2 to 5 minutes around a TripIt flight
//     (home-assistant-flight.yaml, FlightAware AeroAPI): {v, t, stale, id, from, to, st, so..ai, ...}
//   /ext/data/uber.json from Home Assistant while an Uber ride is active after landing at LAX
//     (home-assistant-uber.yaml): {v, t, active, status, driver, car, plate, pickup, arrival, ...}
// While On Air's heartbeat is fresh, the app keeps a stand-in up, the idle screen, at priority 20.
// On Air draws at 50 and always wins, so the stand-in shows only in gaps in On Air's own screen
// (Pause, a mode switch) instead of the launcher's "Loading...". When On Air refuses it (409),
// the app tries again only every 30 s, and it never clears anything while the Mac is on.
// When the heartbeat is stale and you're home, the app shows the meetings On Air last sent, or
// the idle screen. When you're away, or Home Assistant hasn't said, it shows the idle screen, or
// the live flight screen from 3 hours before departure to an hour after landing: the departure
// time, delay and gate; then the craft moving along the route with altitude, speed, plane type,
// miles to go and landing time taking turns; then the landing time and baggage claim. An active
// Uber ride takes the screen until you're home: the driver, car, plate, pickup ETA and the way
// home. Data older than 15 minutes stays up with a small stale mark in the top right corner.
//
// The idle screen is the one of the theme On Air last used, when state.json has its `look`
// (BarHomeLook.swift): On Air puts the files in this app's own folder (look-a/ or look-b/), and
// the app adds the live clock. A moving theme comes as bg.anim, the screen with the clock's turns
// left blank, and one small transparent loop per clock character (g<char code>.anim) that shows
// the glyph exactly when and how the real screen shows the clock. The app draws them all in one
// request at each minute, so they start together and stay in step. Without a look, or if the bar
// refuses it, the app draws its own Star Trek TNG screens. Meeting screens use the theme's colours.
// Guest mode adds look.guest, a loop of the guest room screen, which takes the screen while the
// Mac is off and serves as the stand-in while the Mac is on.
//
// Firmware 1.5.1 rules this follows: one interval, never cleared (the app ends without one, and
// clearInterval then fetch in one callback reboots the bar); one request at a time; every
// response body read; printable ASCII only on screen; never `headers: undefined`. The minute's
// redraw is a one-shot setTimeout; nothing is ever cleared.
// Plain ES5 plus Promise, which the firmware's fetch needs anyway.

var APP = "net.leozh.onair_home";
var API = "http://localhost/api/";
var PRIORITY = 20;              // below On Air's 50, above the launcher's 10
var TICK_MS = 5000;
var READ_STATE_EVERY = 15;      // seconds
var READ_HA_EVERY = 30;
var OFFLINE_AFTER = 180;        // On Air writes every 60 s, and its own screens expire after 180 s
var HA_STALE_AFTER = 1800;      // older than this, ha.json is ignored and the last word stands
var REDRAW_EVERY = 60;          // also redraws an unchanged screen, in case another app took it
var CLEAR_AFTER = 240;          // a heartbeat this old, and still refused: a stale screen is stuck
var CLEAR_AFTER_REFUSALS = 3;
var CLEAR_GAP = 600;            // at most one clear every 10 minutes
var STUCK_AFTER = 60;           // a request chain running this long is given up on
var DEFAULT_SOON = 180;
var DEFAULT_NEXT = 12 * 3600;
var GLYPH_PAD = 1;              // the clock glyph files have a one-pixel margin for the dark edge
var FLIP_LATE_MS = 20;          // the minute's redraw goes this long after the minute turns
var FLIP_RETRY_MS = 250;        // a read still in flight then: try again this soon
var FLIP_GIVE_UP_MS = 5000;     // and after this long, leave it to the next tick
var FLIP_QUIET_MS = 1500;       // ticks start no reads this close before the minute's redraw
var STAND_IN_RETRY = 30;        // s: after On Air's screen refuses the stand-in, wait this long
var TURN_SECONDS = 10;          // a meeting screen's two turns of words take this long each
var READ_FLIGHT_EVERY = 30;     // s: flight.json, read only while you're away and the Mac is off
var FLIGHT_BEFORE = 3 * 3600;   // the live flight screen starts this long before departure
var FLIGHT_AFTER = 3600;        // and ends this long after landing
var FLIGHT_STALE_AFTER = 900;   // data older than this shows with the stale mark
var FLIGHT_GIVE_UP = 6 * 3600;  // and older than this isn't shown at all
var STAT_SECONDS = 5;           // the live flight screen's line 2 turns this often
var MARK = 3;                   // px kept on the right of line 1 for the stale mark
var READ_UBER_EVERY = 15;       // s: uber.json, while away and the Mac is off
var UBER_GIVE_UP = 30 * 60;     // an active ride's data older than this isn't shown

// Star Trek TNG colours and pixel art, from On Air's Themes/tng/theme.json and SignIcons.
var C = {
  onAir: "#FF2E2EFF", onAirUntil: "#FFCC99FF", soon: "#FFCC66FF", next: "#FF9933FF",
  title: "#9999FFFF", idle1: "#FF9933FF", idle2: "#9999FFFF", alert1: "#FF2E2EFF", alert2: "#F4F4F4FF"
};
var COMBADGE = xpm([
  "......SS......",
  "......Ss......",
  ".....SSss.....",
  ".....SSss.....",
  "....SSSsss....",
  "..GGSSSsssGG..",
  ".GGSSSSssssGG.",
  "GGGSSSSssssGGG",
  "GGGSSSSssssGGG",
  "GGSSSSSsssssGG",
  ".GSSSSSsssssG.",
  "..SSSSGGssss..",
  "..SSSGGGGsss..",
  ".SSS......sss.",
  ".SS........ss.",
  ".S..........s."
], { S: "#E8EBF0", s: "#A3AAB5", G: "#E9AE2E" });
var LCARS_LEFT = xpm([".LLLLL", "LLLLLL", "LLLLLL", "LLLLLL", "LLLLLL", "LLLLLL", ".LLLLL"], { L: "#CC99CC" });
var LCARS_RIGHT = xpm([
  "TTTTTTTTTTTTTTTT.",
  "TTTTTTTT...TT.TTT",
  "TTTTTTTT.T.T..TTT",
  "TTTTTTTT.T.TT.TTT",
  "TTTTTTTT.T.TT.TTT",
  "TTTTTTTT...T...TT",
  "TTTTTTTTTTTTTTTT."
], { T: "#FFCC99" });

// App badges: a 16 x 16 rounded square in the app's colour with a white glyph.
var BADGES = {
  zoom: ["#2D7CFF", "camera"], teams: ["#6264D9", "letterT"], slack: ["#611F69", "headphones"],
  meet: ["#00897B", "camera"], facetime: ["#34C759", "camera"],
  other: ["#6E6E73", "calendar"], flight: ["#1C6FB8", "plane"], uber: ["#292929", "car"]
};
// Each glyph: its first row, then its rows.
var GLYPHS = {
  camera: [4, "..########....#.", "..########...##.", "..########..###.", "..##########.##.",
    "..##########.##.", "..########..###.", "..########...##.", "..########....#."],
  letterT: [4, "...##########...", "...##########...", "......####......", "......####......",
    "......####......", "......####......", "......####......", "......####......"],
  headphones: [2, ".....######.....", "...##......##...", "..##........##..", "..#..........#..",
    "..#..........#..", ".###........###.", ".###........###.", ".###........###.", ".###........###.",
    "..##........##.."],
  calendar: [2, "....#......#....", "..############..", "..############..", "..#..........#..",
    "..#.##.##.##.#..", "..#..........#..", "..#.##.##.##.#..", "..#..........#..", "..#.##.##....#..",
    "..############.."],
  plane: [2, ".......##.......", "......####......", "......####......", ".....######.....", "...##########...",
    ".##############.", ".###..####..###.", "......####......", "......####......", ".....######.....",
    "....###..###...."],
  car: [2, "................", ".....######.....", "...##########...", "..##..####..##..",
    ".###..####..###.", "################", "################", ".##..........##.",
    "..##........##..", "...########.....", "................", "................"]
};

// The meeting and flight screens without a theme's (On Air's own defaults, SignTheme.Text).
var SCREENS = {
  next: { icon: "app", x: 18, words: ["NEXT {time}"] },
  soon: { icon: "app", x: 18, words: [], prefix: "IN" },
  now: { icon: "app", x: 18, words: ["IN MEETING"], until: "TIL {time}" },
  flight: { icon: "app", x: 18, words: ["DEP {time}"] },
  inFlight: { icon: "app", x: 18, words: ["IN FLIGHT"], until: "TIL {time}" },
  uber: { icon: "app", x: 18, words: ["UBER RIDE"], pickup: ["PICKUP {time}"], home: ["HOME {time}"] }
};
// The live flight screen without a theme's: its words, and an airliner from the side, nose right
// (SignIcons.craft in On Air). Before departure it uses the flight screen above, in the air the
// in-flight words.
var LIVE = { craft: "", cw: 0, ch: 0, landed: ["LANDED"], cancelled: ["CANCELED"], diverted: ["DIVERTED"] };
var CRAFT_ROWS = ["#........", "##.......", "#########", ".#######.", "...##...."];
var EDGE = ["..xxxxxxxxxxxx..", ".xxxxxxxxxxxxxx."];
var FULL = "xxxxxxxxxxxxxxxx";
var badges = {};

// What the app knows.
var state = null;               // the last good state.json
var home = false;               // Home Assistant's last word: away until it says otherwise
var stateReadAt = -Infinity;
var haReadAt = -Infinity;
var shown = {};                 // id -> {type, path} of this app's elements on screen
var shownKey = "";              // the screen last drawn; "" means draw on the next tick
var drawnAt = 0;
var refusals = 0;               // draws refused in a row (409: a higher priority holds the screen)
var clearedAt = -Infinity;
var plain = false;              // the bar refused the pixel art once: words only from then on
var failedKey = "";
var failedAt = 0;
var running = 0;                // when the current request chain started; 0 when none
var look = null;                // state.look once it checks out: the theme's idle screen
var brokenLook = "";            // a look the bar refused (400): TNG until On Air sends another
var gen = "A";                  // a moving theme screen's ids take turns, so each redraw restarts every loop at once
var shownAnim = "";             // the look key of the moving theme screen on display
var flipAt = 0;                 // ms: when the minute's redraw is due; 0 when none is set
var flipSeq = 0;                // the number of the minute's redraw that counts
var standInAfter = 0;           // no stand-in draw before this (s): On Air's screen refused the last
var flightData = null;          // the last good flight.json
var flightReadAt = -Infinity;
var uberData = null;            // the last good uber.json
var uberReadAt = -Infinity;

function nowSec() { return Math.floor(Date.now() / 1000); }

// h:mm in the bar's own time zone, like On Air's clock (12-hour, no AM or PM).
function clockText(t, h24) {
  var d = new Date(t * 1000), h = d.getHours(), m = d.getMinutes();
  if (!h24) h = h % 12 === 0 ? 12 : h % 12;
  return h + ":" + (m < 10 ? "0" : "") + m;
}

function clock(t) { return clockText(t, false); }

// On Air's colours for the meeting screens: the theme's, where the look gives them.
function palette() {
  var out = {}, k, given = look && look.colors;
  for (k in C) if (C.hasOwnProperty(k)) out[k] = C[k];
  if (given) {
    for (k in given) {
      if (given.hasOwnProperty(k) && out.hasOwnProperty(k) && /^#[0-9A-Fa-f]{8}$/.test(given[k])) out[k] = given[k];
    }
  }
  return out;
}

// Printable ASCII only, upper case: a glyph the font lacks can reboot the bar (firmware #1130).
function ascii(s) {
  if (s === undefined || s === null) return "";
  return String(s).replace(/[^\x20-\x7E]/g, "").replace(/ +/g, " ").replace(/^ | $/g, "")
    .slice(0, 40).toUpperCase();
}

// On Air's 5 x 7 preview font widths, to decide when a line scrolls (Sign.swift, PixelFont).
var NARROW = { "I": 3, "1": 3, ":": 1, ".": 1, "'": 1, ",": 2, " ": 2, "-": 3 };
function textWidth(s) {
  var w = 0;
  for (var i = 0; i < s.length; i++) w += (NARROW[s.charAt(i)] || 5) + (i > 0 ? 1 : 0);
  return w;
}

// XPM2 source for an xpmbitmap element; "." is transparent.
function xpm(rows, palette) {
  var keys = Object.keys(palette);
  var lines = ["! XPM2", rows[0].length + " " + rows.length + " " + (keys.length + 1) + " 1", ". c none"];
  for (var i = 0; i < keys.length; i++) lines.push(keys[i] + " c " + palette[keys[i]]);
  return lines.concat(rows).join("\n");
}

function badge(platform) {
  var key = BADGES.hasOwnProperty(platform) ? platform : "other";
  if (!badges[key]) {
    var glyph = GLYPHS[BADGES[key][1]], rows = [];
    for (var y = 0; y < 16; y++) {
      var frame = y < 2 ? EDGE[y] : (y > 13 ? EDGE[15 - y] : FULL);
      var i = y - glyph[0], g = i >= 0 && i < glyph.length - 1 ? glyph[i + 1] : "", row = "";
      for (var x = 0; x < 16; x++) row += g.charAt(x) === "#" ? "#" : frame.charAt(x);
      rows.push(row);
    }
    badges[key] = xpm(rows, { x: BADGES[key][0], "#": "#F4F4F4" });
  }
  return badges[key];
}

// Elements, laid out like On Air's own (Sign.swift, drawPayload).
function text(id, words, color, x, y, width) {
  var e = { id: id, type: "text", text: ascii(words) || "-", font: "small", color: color, x: x, y: y,
    display: "front" };
  if (width) {
    e.width = width;
    if (textWidth(e.text) > width) { e.scroll_rate = 20; e.scroll_start_delay = 1200; e.scroll_repeat_delay = 800; }
  }
  return e;
}

function image(id, data, x, y) {
  return plain ? null : { id: id, type: "xpmbitmap", data: data, x: x, y: y, align: "top_left", display: "front" };
}

// A PNG of the theme's in the look's folder.
function picture(id, path, x, y) {
  return plain ? null : { id: id, type: "image", path: path, x: x, y: y, display: "front" };
}

function countdown(id, until, color, x, y) {
  return { id: id, type: "countdown", timestamp: String(until), direction: "time_left",
    show_hours: "when_non_zero", color: color, x: x, y: y, align: "top_left", display: "front" };
}

function compact(list) {
  var out = [];
  for (var i = 0; i < list.length; i++) if (list[i]) out.push(list[i]);
  return out;
}

function animation(id, path, x, y, z) {
  return { id: id, type: "animation", path: path, loop: true, x: x, y: y, z_index: z, align: "top_left",
    display: "front" };
}

// look.screens, checked: null unless every screen is there with the right types.
function screensFrom(sc) {
  var names = ["next", "soon", "now", "flight", "inFlight"], i, j;
  if (!sc || typeof sc !== "object") return null;
  function words(w) { return typeof w === "string" && w.length <= 24 && /^[\x20-\x7E]*$/.test(w); }
  function turnList(w) {
    if (!Array.isArray(w) || w.length < 1 || w.length > 2) return false;
    for (var k = 0; k < w.length; k++) if (!words(w[k])) return false;
    return true;
  }
  for (i = 0; i < names.length; i++) {
    var e = sc[names[i]];
    if (!e || typeof e.icon !== "string" || !/^(app|[a-z0-9-]{1,32}\.png)$/.test(e.icon)) return null;
    if (typeof e.x !== "number" || e.x < 0 || e.x > 40 || !Array.isArray(e.words) || e.words.length > 2) return null;
    for (j = 0; j < e.words.length; j++) if (!words(e.words[j])) return null;
    if (e.until !== undefined && !words(e.until)) return null;
    if (e.prefix !== undefined && !words(e.prefix)) return null;
  }
  if (!sc.next.words.length || !sc.now.words.length || !sc.flight.words.length || !sc.inFlight.words.length) return null;
  // Added after the first On Air Home looks: an older theme's look simply has no Uber screen.
  if (sc.uber !== undefined) {
    if (!sc.uber || typeof sc.uber.icon !== "string" || !/^(app|[a-z0-9-]{1,32}\.png)$/.test(sc.uber.icon)) return null;
    if (typeof sc.uber.x !== "number" || sc.uber.x < 0 || sc.uber.x > 40) return null;
    if (!turnList(sc.uber.words) || !turnList(sc.uber.pickup) || !turnList(sc.uber.home)) return null;
  }
  return sc;
}

// state.look, checked: null unless every part the app uses is there and the right type. Its
// screens go on their own when they don't check out.
// The guest room's looping screen, an .anim in the look's slot.
function guestFrom(g) {
  return g && typeof g === "object" && typeof g.anim === "string" &&
    /^look-[ab]\/[a-z0-9-]{1,32}\.anim$/.test(g.anim);
}

// look.screens.live, checked: null unless the craft and every list of words are the right types.
function liveFrom(l) {
  var keys = ["landed", "cancelled", "diverted"], i, j;
  if (l.craft !== "" && !/^[a-z0-9-]{1,32}\.png$/.test(l.craft)) return null;
  if (l.craft !== "" && !(l.cw >= 1 && l.cw <= 12 && l.ch >= 1 && l.ch <= 7)) return null;
  for (i = 0; i < keys.length; i++) {
    var w = l[keys[i]];
    if (!Array.isArray(w) || w.length < 1 || w.length > 2) return null;
    for (j = 0; j < w.length; j++) if (typeof w[j] !== "string" || w[j].length > 24 || !/^[\x20-\x7E]+$/.test(w[j])) return null;
  }
  return l;
}

function lookFrom(s) {
  var l = s && s.look, i;
  if (l && l.guest !== undefined && !guestFrom(l.guest)) delete l.guest;
  if (l && l.screens !== undefined && !screensFrom(l.screens)) delete l.screens;
  if (l && l.screens && l.screens.live !== undefined && !liveFrom(l.screens.live)) delete l.screens.live;
  if (!l || l.v !== 1 || typeof l.key !== "string" || typeof l.dir !== "string" || !/^look-[ab]\/$/.test(l.dir)) {
    return null;
  }
  if (l.kind === "anim") {
    var c = l.clock;
    if (c === undefined || c === null) return l;   // the theme's idle screen has no clock
    if (typeof c.tpl !== "string" || c.tpl.indexOf("{clock}") < 0 || !/^[\x20-\x7E]+$/.test(c.tpl)) return null;
    if (typeof c.x !== "number" || typeof c.w !== "number" || typeof c.y !== "number" || !c.g) return null;
    var need = c.tpl.replace("{clock}", "0123456789:");
    for (i = 0; i < need.length; i++) if (typeof c.g[need.charAt(i)] !== "number") return null;
    return l;
  }
  if (l.kind !== "elements" || !Array.isArray(l.elements) || !l.elements.length || l.elements.length > 12) return null;
  for (i = 0; i < l.elements.length; i++) {
    var e = l.elements[i];
    if (!e || typeof e.id !== "string" || (e.type !== "text" && e.type !== "image")) return null;
    if (e.type === "image" && (typeof e.path !== "string" || e.path.indexOf(l.dir) !== 0)) return null;
    if (e.type === "text" && typeof e.text !== "string") return null;
  }
  return l;
}

// Where each character of the theme's clock goes: the same sum as BarHomeLook.place in On Air.
// The text is centred in line 2's box, then each character follows the last with a 1-pixel gap.
function placeClock(c, s) {
  var total = 0, i, x, out = [];
  for (i = 0; i < s.length; i++) total += c.g[s.charAt(i)] + (i > 0 ? 1 : 0);
  x = c.x + Math.max(0, Math.floor((c.w - total) / 2));
  for (i = 0; i < s.length; i++) { out.push(x); x += c.g[s.charAt(i)] + 1; }
  return out;
}

// The theme's idle screen with the time now.
function themeIdle(l, now) {
  var out = [], i, time = clockText(now, l.h24 === true);
  if (l.kind === "elements") {   // a still screen: On Air's own elements, the time put in
    for (i = 0; i < l.elements.length; i++) {
      var src = l.elements[i], e = {}, k;
      for (k in src) if (src.hasOwnProperty(k)) e[k] = src[k];
      if (e.type === "text" && e.text.indexOf("{clock}") >= 0) {
        e = text(e.id, e.text.replace("{clock}", time), e.color, e.x, e.y, e.width);
      } else if (e.type === "text") {
        e.text = ascii(e.text) || "-";
      }
      out.push(e);
    }
  } else {
    out.push(animation("bg", l.dir + "bg.anim", 0, 0, 0));
    if (l.clock) {
      var c = l.clock, s = c.tpl.replace("{clock}", time), xs = placeClock(c, s);
      for (i = 0; i < s.length; i++) {
        if (s.charAt(i) === " ") continue;
        out.push(animation("c" + i, l.dir + "g" + s.charCodeAt(i) + ".anim", xs[i] - GLYPH_PAD, c.y - GLYPH_PAD, 1));
      }
    }
  }
  out.look = l.key;   // not sent: tells show() this is the theme's screen
  return out;
}

function idleScreen(now) {
  if (look && look.key !== brokenLook) {
    if (look.guest) return guestScreen();
    return themeIdle(look, now);
  }
  return compact([
    image("icon", COMBADGE, 0, 0),
    text("line1", "Ready Room", C.idle1, 16, 0, 56),
    image("art1", LCARS_LEFT, 16, 9),
    text("line2", clock(now), C.idle2, 24, 9, 29),
    image("art2", LCARS_RIGHT, 55, 9)
  ]);
}

// The guest room's own looping screen, when guest mode is on.
function guestScreen() {
  var out = [animation("guest", look.guest.anim, 0, 0, 0)];
  out.look = look.key;   // not sent: tells show() this is the theme's screen
  return out;
}

// The theme's screens (look.screens, else the defaults above), and the icon one of them uses.
function screens() { return (look && look.key !== brokenLook && look.screens) || SCREENS; }

function iconFor(spec, m) {
  var p = BADGES.hasOwnProperty(m.platform) ? m.platform : "other";
  if (m.kind === "flight") p = "flight";
  if (m.kind === "uber") {
    // The theme's own ride art, or a car badge when it has none: never the meeting badge.
    if (look && look.key !== brokenLook && look.screens && spec.icon !== "app") {
      return picture("icon", look.dir + spec.icon, 0, 0);
    }
    return image("icon", badge("uber"), 0, 0);
  }
  if (!look || look.key === brokenLook || !look.screens) return image("icon", badge(p), 0, 0);
  if (spec.icon !== "app") return picture("icon", look.dir + spec.icon, 0, 0);
  return picture("icon", look.dir + "app-" + (p === "flight" ? "other" : p) + ".png", 0, 0);
}

// A screen's words now: two turns take TURN_SECONDS each, the first first, like On Air's.
function turn(list, now) { return list[Math.floor(now / TURN_SECONDS) % list.length]; }

function fill(words, t) { return words.replace("{time}", clock(t)); }

// kind: "now" (in it), "soon" (within the soon window) or "next". A flight keeps its own next
// screen until it leaves, then has its in-flight screen.
function meetingScreen(kind, m, now) {
  var sc = screens(), c = palette(), label = ascii(m.label) || "MEETING", flight = m.kind === "flight", spec, x;
  if (kind === "now") {
    spec = flight ? sc.inFlight : sc.now;
    x = spec.x;
    var second = flight && Math.floor(now / TURN_SECONDS) % 2 === 0 ? label : fill(spec.until || "TIL {time}", m.end);
    return compact([iconFor(spec, m), text("line1", turn(spec.words, now), flight ? c.next : c.onAir, x, 0, 72 - x),
      text("line2", second, flight ? c.title : c.onAirUntil, x, 9, 72 - x)]);
  }
  if (kind === "soon" && !flight) {
    spec = sc.soon;
    x = spec.x;
    var themed = spec.words.length && Math.floor(now / TURN_SECONDS) % 2 === 0, prefix = spec.prefix || "IN";
    return compact([iconFor(spec, m),
      themed ? text("line1", spec.words[0], c.soon, x, 0, 72 - x) : text("line1", prefix, c.soon, x, 0),
      themed ? null : countdown("count", m.start, c.soon, x + textWidth(prefix) + 4, 0),
      text("line2", label, c.title, x, 9, 72 - x)]);
  }
  spec = flight ? sc.flight : sc.next;
  x = spec.x;
  return compact([iconFor(spec, m), text("line1", fill(turn(spec.words, now), m.start), c.next, x, 0, 72 - x),
    text("line2", label, c.title, x, 9, 72 - x)]);
}

// ---- The live flight screen (flight.json from Home Assistant) ----

// flight.json, checked: null unless it has a version, a time, a status and a departure.
function flightFrom(f) {
  if (!f || typeof f !== "object" || f.v !== 1 || typeof f.t !== "number" || typeof f.st !== "string") return null;
  return when(f.so, f.sf, f.eo, f.ef) ? f : null;
}

// The first of these that is a time (Unix seconds), or 0.
function when() {
  for (var i = 0; i < arguments.length; i++) if (typeof arguments[i] === "number" && arguments[i] > 0) return arguments[i];
  return 0;
}

// From 3 hours before departure to an hour after landing (or after it was due to land).
function flightWindow(f) {
  var leaves = when(f.so, f.sf, f.eo, f.ef);
  var lands = when(f.an, f.ai, f.en, f.ei, f.sn, f.si) || leaves + 6 * 3600;
  return [leaves - FLIGHT_BEFORE, lands + FLIGHT_AFTER];
}

// The flight to show now: one in its window whose data isn't too old to trust, or null.
function liveFlight(f, now) {
  if (!f || now - f.t > FLIGHT_GIVE_UP) return null;
  var w = flightWindow(f);
  return now >= w[0] && now <= w[1] ? f : null;
}

function phaseOf(f) {
  if (f.st === "cancelled" || f.st === "diverted") return f.st;
  if (f.st === "landed" || f.st === "arrived" || when(f.an, f.ai)) return "landed";
  if (f.st === "en_route" || f.st === "departed" || when(f.af, f.ao)) return "air";
  return "before";
}

function live() { return screens().live || LIVE; }   // lookFrom has checked it

function hex6(color) { return color.slice(0, 7); }

// Half as bright, for the part of the route still to fly.
function dim(color) {
  var out = "#";
  for (var i = 1; i < 7; i += 2) {
    var v = Math.floor(parseInt(color.slice(i, i + 2), 16) / 2);
    out += (v < 16 ? "0" : "") + v.toString(16).toUpperCase();
  }
  return out;
}

function commas(n) {
  var s = String(Math.round(n)), out = "";
  while (s.length > 3) { out = "," + s.slice(-3) + out; s = s.slice(0, -3); }
  return s + out;
}

// Minutes as "25", or "1:25" from an hour up.
function minutes(m) { return m >= 60 ? Math.floor(m / 60) + ":" + (m % 60 < 10 ? "0" : "") + (m % 60) : String(m); }

function fits(words, width) { return textWidth(words) <= width - 2; }

// Line 2's turns: one item every STAT_SECONDS.
function stat(items, now) { return items[Math.floor(now / STAT_SECONDS) % items.length]; }

function item(words, color) { return { words: ascii(words), color: color }; }

function staleMark(f, now, c) {
  if (f.stale !== true && now - f.t <= FLIGHT_STALE_AFTER) return null;
  return image("stale", xpm(["ss", "ss"], { s: hex6(c.soon) }), 72 - 2, 0);
}

// The flight icon and two lines, beside it: before departure, landed, cancelled and diverted.
function flightCard(f, now, words, color1, items, c) {
  var spec = screens().flight, x = spec.x, line2 = stat(items, now);
  return compact([iconFor(spec, { kind: "flight", platform: "other" }),
    text("line1", turn(words, now), color1, x, 0, 72 - MARK - x),
    text("line2", line2.words, line2.color, x, 9, 72 - x), staleMark(f, now, c)]);
}

// In the air: ORIG, the route with the craft at the flight's progress, DEST; line 2 in turns.
function flightRoute(f, now, items, c) {
  var from = ascii(f.from) || "?", to = ascii(f.to) || "?", lv = live(), i;
  var x0 = textWidth(from) + 3, toX = 72 - MARK - textWidth(to), len = Math.max(8, toX - 3 - x0);
  var themed = look && look.key !== brokenLook && look.screens && lv.craft;
  var cw = themed ? lv.cw : 9, ch = themed ? lv.ch : 5;
  var pct = Math.max(0, Math.min(100, typeof f.pct === "number" ? f.pct : 0));
  var cx = x0 + Math.round(pct / 100 * Math.max(0, len - cw)), row = "";
  for (i = 0; i < len; i++) row += x0 + i < cx + Math.floor(cw / 2) ? "f" : (i % 2 ? "." : "r");
  var track = image("track", xpm([row], { f: hex6(c.next), r: dim(hex6(c.title)) }), x0, 3);
  var craft = themed ? picture("craft", look.dir + lv.craft, cx, Math.max(0, 3 - Math.floor(ch / 2)))
    : image("craft", xpm(CRAFT_ROWS, { "#": "#F4F4F4" }), cx, 1);
  if (track) track.z_index = 1;
  if (craft) craft.z_index = 2;
  var line2 = stat(items, now);
  return compact([text("orig", from, c.next, 0, 0), track, craft, text("dest", to, c.next, toX, 0),
    text("line2", line2.words, line2.color, 0, 9, 72), staleMark(f, now, c)]);
}

function flightScreen(f, now) {
  var c = palette(), sc = screens(), lv = live(), phase = phaseOf(f), items = [], i;
  var route = ascii(f.from) + "-" + ascii(f.to), ident = ascii(f.id);
  if (phase === "cancelled" || phase === "diverted") {
    items = compact([item(route, c.alert2), ident ? item(ident, c.alert2) : null]);
    return flightCard(f, now, lv[phase], c.alert1, items, c);
  }
  if (phase === "landed") {
    var landed = when(f.an, f.ai);
    if (landed) items.push(item("AT " + clock(landed), c.title));
    if (f.bag) items.push(item("BAGS " + f.bag, c.title));
    if (f.agate) items.push(item("GATE " + f.agate, c.title));
    if (!items.length) items.push(item(route, c.title));
    return flightCard(f, now, lv.landed, c.next, items, c);
  }
  if (phase === "air") {
    for (i = 0; i < sc.inFlight.words.length; i++) items.push(item(sc.inFlight.words[i], c.next));
    if (f.alt > 0) items.push(item(commas(f.alt) + " FT", c.title));
    if (f.mph > 0) items.push(item(f.mph + " MPH", c.title));
    if (f.tname || f.type) items.push(item(f.tname || f.type, c.title));
    if (f.togo > 0) items.push(item(commas(f.togo) + " MI TO GO", c.title));
    var lands = when(f.en, f.ei, f.sn, f.si);
    if (lands) items.push(item("LANDS " + clock(lands), c.title));
    return flightRoute(f, now, items, c);
  }
  var leaves = when(f.eo, f.so, f.ef, f.sf), late = typeof f.dly === "number" ? Math.round(f.dly) : 0, words = [];
  for (i = 0; i < sc.flight.words.length; i++) words.push(fill(sc.flight.words[i], leaves));
  var width = 72 - sc.flight.x;
  if (f.st === "delayed" || late >= 15) {
    var full = "DELAYED " + minutes(late);
    items.push(item(late <= 0 ? "DELAYED" : fits(full, width) ? full : "DELAY " + minutes(late), c.soon));
  } else {
    items.push(item("ON TIME", c.title));
  }
  if (f.gate) items.push(item("GATE " + f.gate, c.title));
  else if (f.term) items.push(item("TERM " + f.term, c.title));
  items.push(item(route, c.title));
  if (ident) items.push(item(ident, c.title));
  return flightCard(f, now, words, c.next, items, c);
}

// ---- The Uber ride screen (uber.json from Home Assistant) ----

// uber.json, checked: null unless it has a version, a time and the active flag.
function uberFrom(u) {
  if (!u || typeof u !== "object" || u.v !== 1 || typeof u.t !== "number" || typeof u.active !== "boolean") return null;
  return u;
}

// An active ride's data, while it's fresh enough to trust.
function liveUber(u, now) {
  if (!u || !u.active || now - u.t > UBER_GIVE_UP) return null;
  return u;
}

// Great-circle miles, or -1 when a coordinate is missing.
function milesBetween(lat1, lon1, lat2, lon2) {
  var v = [lat1, lon1, lat2, lon2], i;
  for (i = 0; i < v.length; i++) if (typeof v[i] !== "number" || !isFinite(v[i])) return -1;
  var rad = Math.PI / 180, dLat = (lat2 - lat1) * rad, dLon = (lon2 - lon1) * rad;
  var h = Math.sin(dLat / 2) * Math.sin(dLat / 2)
    + Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin(dLon / 2) * Math.sin(dLon / 2);
  return 2 * 3958.7613 * Math.asin(Math.min(1, Math.sqrt(h)));
}

function uberDistance(u) {
  var d = milesBetween(u.lat, u.lon, u.home_lat, u.home_lon);
  return d >= 0 && d < 1000 ? d : -1;
}

// The ride after landing: the theme's own ride icon and words. Line 1 is the pickup ETA or the
// way home; line 2 opens with the theme's ride words, then the driver, car, plate and distance.
function uberScreen(u, now) {
  var c = palette(), spec = screens().uber || SCREENS.uber, x = spec.x, items = [], i;
  var pickup = ascii(u.pickup), arrival = typeof u.arrival === "number" ? u.arrival : 0, title;
  if (arrival > 0 && !pickup) title = fill(turn(spec.home, now), arrival);
  else if (pickup) title = turn(spec.pickup, now).replace("{time}", pickup);
  else if (u.headline) title = u.headline;
  else title = turn(spec.words, now);
  for (i = 0; i < spec.words.length; i++) if (spec.words[i]) items.push(item(spec.words[i], c.next));
  if (u.headline) items.push(item(u.headline, c.next));
  if (u.detail) items.push(item(u.detail, c.next));
  if (u.driver) items.push(item("DRIVER " + u.driver, c.title));
  var car = ascii([u.car, u.plate].filter(function (v) { return typeof v === "string" && v; }).join(" "));
  if (car) items.push(item(car, c.title));
  if (pickup) items.push(item(turn(spec.pickup, now).replace("{time}", pickup), c.soon));
  if (arrival > 0) items.push(item(fill(turn(spec.home, now), arrival), c.title));
  var d = uberDistance(u);
  if (d >= 0) items.push(item("CAR " + (d < 10 ? d.toFixed(1) : Math.round(d)) + " MI TO HOME", c.title));
  if (u.pin) items.push(item("PIN " + u.pin, c.soon));
  if (u.fare) items.push(item(u.fare, c.title));
  if (!items.length) items.push(item("UBER RIDE", c.title));
  var line2 = stat(items, now);
  return compact([iconFor(spec, { kind: "uber", platform: "uber" }),
    text("line1", title, c.next, x, 0, 72 - x),
    text("line2", line2.words, line2.color, x, 9, 72 - x), staleMark(u, now, c)]);
}

function moving(elements) {
  if (!elements) return false;
  for (var i = 0; i < elements.length; i++) if (elements[i].type === "animation") return true;
  return false;
}

function num(v, fallback) { return typeof v === "number" && v >= 0 ? v : fallback; }

function heartbeatAge(s, now) { return s && typeof s.hb === "number" ? now - s.hb : Infinity; }

function macOnline(s, now) { return !!s && s.online !== false && heartbeatAge(s, now) <= OFFLINE_AFTER; }

// A fresh word from Home Assistant, or the last one.
function homeFrom(ha, now, last) {
  if (ha && typeof ha.home === "boolean" && typeof ha.t === "number" && Math.abs(now - ha.t) <= HA_STALE_AFTER) {
    return ha.home;
  }
  return last;
}

// The screen's elements. The Mac on: the stand-in under On Air's screen.
// Away: an active Uber ride > the live flight in its window > the clock.
// Home: a meeting now > one starting within `soon` > the next within `next` > the clock.
function plan(s, atHome, now) {
  if (macOnline(s, now)) {
    var standIn = idleScreen(now);
    standIn.standIn = true;   // not sent, like `look`
    return standIn;
  }
  // Guest mode is a room sign: while the Mac is off it replaces meetings, flights and rides.
  if (look && look.key !== brokenLook && look.guest) return guestScreen();
  if (!atHome) {
    var u = liveUber(uberData, now);
    if (u) return uberScreen(u, now);
    var f = liveFlight(flightData, now);
    return f ? flightScreen(f, now) : idleScreen(now);
  }
  var list = s && Array.isArray(s.meetings) ? s.meetings : [], next = null;
  for (var i = 0; i < list.length; i++) {
    var m = list[i];
    if (!m || typeof m.start !== "number" || typeof m.end !== "number") continue;
    if (m.start <= now && now < m.end) return meetingScreen("now", m, now);
    if (m.start > now && (!next || m.start < next.start)) next = m;
  }
  if (next && next.start - now <= num(s.soon, DEFAULT_SOON)) return meetingScreen("soon", next, now);
  if (next && next.start - now <= num(s.next, DEFAULT_NEXT)) return meetingScreen("next", next, now);
  return idleScreen(now);
}

// One HTTP call to the bar itself. Always reads the body; never rejects.
function request(method, path, body) {
  var init = { method: method };
  if (body !== undefined) {
    init.headers = { "Content-Type": "application/json" };
    init.body = JSON.stringify(body);
  }
  return fetch(API + path, init).then(function (r) {
    return r.text().then(function (t) { return { status: r.status, text: t }; },
      function () { return { status: r.status, text: "" }; });
  }, function (e) {
    console.warn(method + " " + path + ": " + e);
    return { status: 0, text: "" };
  });
}

// A file in the app's storage, parsed; null when it's missing (400) or broken.
function readJSON(name) {
  return request("GET", "storage/read?path=/ext/data/" + name).then(function (r) {
    if (r.status !== 200) return null;
    try { return JSON.parse(r.text); } catch (e) { console.warn(name + ": " + e); return null; }
  });
}

function typesOf(elements) {
  var out = {};
  for (var i = 0; i < elements.length; i++) out[elements[i].id] = { type: elements[i].type, path: elements[i].path };
  return out;
}

// The new screen plus this app's leftovers, each with a display_until in the past: the bar
// deletes those in the same draw (canvas.c, canvas_element_update), so there's no blank moment.
function withRemovals(elements) {
  var keep = typesOf(elements), out = elements.slice();
  for (var id in shown) {
    if (!shown.hasOwnProperty(id) || keep.hasOwnProperty(id)) continue;
    var was = shown[id], e = { id: id, type: was.type, display_until: "1", display: "front" };
    if (e.type === "text") { e.text = " "; e.font = "small"; }
    else if (e.type === "xpmbitmap") { e.data = xpm(["."], {}); }
    else if (e.type === "animation") { e.path = "gone.anim"; }
    // Firmware 1.6.2 reads an image's file even to delete it, and refuses the whole draw (400)
    // for one that isn't there, so a dropped image names the file it was drawn with.
    else if (e.type === "image") { if (typeof was.path !== "string") continue; e.path = was.path; }
    else if (e.type === "countdown") { e.timestamp = "0"; e.direction = "time_left"; e.show_hours = "when_non_zero"; }
    out.push(e);
  }
  return out;
}

function forget() { shown = {}; shownKey = ""; shownAnim = ""; }

// New ids for every loop: the bar makes new players for them, which all start on the same frame
// (an element redrawn under its old id restarts on its own timer, up to a frame apart).
function renamed(elements) {
  var out = [];
  for (var i = 0; i < elements.length; i++) {
    var e = {}, k;
    for (k in elements[i]) if (elements[i].hasOwnProperty(k)) e[k] = elements[i][k];
    if (e.type === "animation") e.id += gen;
    out.push(e);
  }
  return out;
}

// `force`: draw even an unchanged screen (the minute's redraw restarts the theme's loops).
function show(elements, now, force) {
  var standIn = !!elements.standIn;
  if (standIn && now < standInAfter) return null;   // On Air's screen is up: don't knock every 5 s
  var key = JSON.stringify(elements), theme = elements.look, loops = moving(elements);
  if (!force && key === shownKey && now - drawnAt < REDRAW_EVERY) return null;
  if (!force && key === failedKey && now - failedAt < REDRAW_EVERY) return null;
  var sent = loops ? renamed(elements) : elements;
  var body = { application_name: APP, priority: PRIORITY, elements: withRemovals(sent) };
  return request("POST", "display/draw", body).then(function (r) {
    if (r.status === 200) {
      shown = typesOf(sent); shownKey = key; drawnAt = now; refusals = 0;
      shownAnim = loops ? theme : "";
      if (loops) gen = gen === "A" ? "B" : "A";
      return;
    }
    shownKey = ""; shownAnim = "";
    if (r.status === 409) {   // a higher priority holds the screen, and it deleted ours
      shown = {};
      if (standIn) standInAfter = now + STAND_IN_RETRY;   // On Air's own screen: as it should be
      else refusals++;
      return;
    }
    console.warn("draw " + r.status + ": " + r.text.slice(0, 120));
    if (r.status === 400 && theme) { brokenLook = theme; return; }   // the TNG screens from now on
    if (r.status === 400 && !plain) { plain = true; return; }   // keep the words, drop the art
    failedKey = key; failedAt = now;
  });
}

// One redraw at the next minute, for a moving theme screen. Each one has its own number, so a
// timer left over from one given up on does nothing (timers are never cleared).
function arm() {
  if (flipAt) return;
  var ms = Date.now(), seq = ++flipSeq;
  flipAt = (Math.floor(ms / 60000) + 1) * 60000;
  setTimeout(function () { flip(seq); }, flipAt - ms + FLIP_LATE_MS);
}

function disarm() { flipAt = 0; flipSeq++; }

// At the minute: the clock turns, and every loop restarts together. The built-in themes' loops
// divide a minute, so the restart lands where the loop would have started over anyway.
function flip(seq) {
  if (seq !== flipSeq || !flipAt) return null;
  var now = nowSec();
  if (running && now - running < STUCK_AFTER) {   // one request at a time
    if (Date.now() - flipAt < FLIP_GIVE_UP_MS) setTimeout(function () { flip(seq); }, FLIP_RETRY_MS);
    else disarm();   // the next tick draws it
    return null;
  }
  disarm();
  var started = running = now, screen = plan(state, home, now);
  return Promise.resolve(show(screen, now, moving(screen))).then(null, function (e) { console.error("flip: " + e); })
    .then(function () {
      if (running === started) running = 0;
      if (moving(screen)) arm();
    });
}

function step(now) {
  var p = Promise.resolve();
  if (now - stateReadAt >= READ_STATE_EVERY) {
    p = p.then(function () { return readJSON("state.json"); })
      .then(function (s) { stateReadAt = now; if (s) { state = s; look = lookFrom(s); } });
  }
  if (now - haReadAt >= READ_HA_EVERY) {
    p = p.then(function () { return readJSON("ha.json"); })
      .then(function (h) { haReadAt = now; home = homeFrom(h, now, home); });
  }
  p = p.then(function () {   // only the away screens use them
    if (home || macOnline(state, now)) return null;
    var read = Promise.resolve();
    if (now - flightReadAt >= READ_FLIGHT_EVERY) {
      read = read.then(function () { return readJSON("flight.json"); }).then(function (f) {
        flightReadAt = now;
        var checked = flightFrom(f);
        if (checked) flightData = checked;   // a missing or broken file keeps the last good one
      });
    }
    if (now - uberReadAt >= READ_UBER_EVERY) {
      read = read.then(function () { return readJSON("uber.json"); }).then(function (u) {
        uberReadAt = now;
        var checked = uberFrom(u);
        if (checked) uberData = checked;   // a missing or broken file keeps the last good one
      });
    }
    return read;
  });
  return p.then(function () {
    // A Mac screen with no timeout (older On Air) can hold the bar after the Mac is gone. Never
    // while the Mac is on (CLEAR_AFTER is past OFFLINE_AFTER), and the stand-in's refusals don't count.
    if (state && heartbeatAge(state, now) > CLEAR_AFTER && refusals >= CLEAR_AFTER_REFUSALS
        && now - clearedAt >= CLEAR_GAP) {
      clearedAt = now; refusals = 0;
      console.warn("clearing a stale screen");
      return request("DELETE", "display/draw").then(forget);   // every app's elements
    }
  }).then(function () {
    var screen = plan(state, home, now);
    // A moving theme screen already up is redrawn at the minute only (flip), so its loops never
    // restart part-way through.
    if (moving(screen) && shownAnim === screen.look && flipAt) return null;
    return Promise.resolve(show(screen, now)).then(function () { if (moving(screen)) arm(); });
  });
}

function tick() {
  var now = nowSec(), ms = Date.now();
  if (running && now - running < STUCK_AFTER) return null;
  if (flipAt && ms > flipAt + FLIP_GIVE_UP_MS) disarm();     // a minute's redraw that never ran
  if (flipAt && flipAt - ms < FLIP_QUIET_MS) return null;    // leave the bar free for it
  var started = running = now;
  return step(now).then(null, function (e) { console.error("tick: " + e); })
    .then(function () { if (running === started) running = 0; });
}

setInterval(tick, TICK_MS);
tick();
