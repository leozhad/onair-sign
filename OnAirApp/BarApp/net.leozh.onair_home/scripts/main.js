// On Air Home: On Air's screens on the BUSY Bar while the Mac is asleep or off.
//
// Leave the bar in APPS mode with this app picked. Two files in the app's own storage feed it:
//   /ext/data/state.json  from On Air every 60 s (Unix seconds):
//     {v, hb, online, theme, soon, next, meetings: [{label, start, end, platform}]}
//   /ext/data/ha.json     from Home Assistant every 10 minutes and when you come or go: {home, t}
// While On Air's heartbeat is fresh, the app draws nothing: On Air draws at priority 50 and owns
// the screen. When the heartbeat is stale and you're home, the app shows the clock and the
// meetings On Air last sent, in On Air's Star Trek TNG look (whatever `theme` says). When you're
// away, or Home Assistant hasn't said, it shows the idle screen.
//
// Firmware 1.5.1 rules this follows: one interval, never cleared (the app ends without one, and
// clearInterval then fetch in one callback reboots the bar); one request at a time; every
// response body read; printable ASCII only on screen; never `headers: undefined`.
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

// Star Trek TNG colours and pixel art, from On Air's Themes/tng/theme.json and SignIcons.
var C = {
  onAir: "#FF2E2EFF", onAirUntil: "#CFCFCFFF", soon: "#FFB020FF", next: "#F4F4F4FF",
  title: "#8DBBFFFF", idle1: "#FF9933FF", idle2: "#9999FFFF"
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
  meet: ["#00897B", "camera"], chime: ["#1E88E5", "bell"], facetime: ["#34C759", "camera"],
  other: ["#6E6E73", "calendar"]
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
  bell: [2, ".......##.......", ".....######.....", "....########....", "....########....",
    "....########....", "...##########...", "...##########...", "..############..", "..############..",
    "................", "......####......"],
  calendar: [2, "....#......#....", "..############..", "..############..", "..#..........#..",
    "..#.##.##.##.#..", "..#..........#..", "..#.##.##.##.#..", "..#..........#..", "..#.##.##....#..",
    "..############.."]
};
var EDGE = ["..xxxxxxxxxxxx..", ".xxxxxxxxxxxxxx."];
var FULL = "xxxxxxxxxxxxxxxx";
var badges = {};

// What the app knows.
var state = null;               // the last good state.json
var home = false;               // Home Assistant's last word: away until it says otherwise
var stateReadAt = -Infinity;
var haReadAt = -Infinity;
var shown = {};                 // id -> type of this app's elements on screen
var shownKey = "";              // the screen last drawn; "" means draw on the next tick
var drawnAt = 0;
var refusals = 0;               // draws refused in a row (409: a higher priority holds the screen)
var clearedAt = -Infinity;
var plain = false;              // the bar refused the pixel art once: words only from then on
var failedKey = "";
var failedAt = 0;
var running = 0;                // when the current request chain started; 0 when none

function nowSec() { return Math.floor(Date.now() / 1000); }

// h:mm in the bar's own time zone, like On Air's clock.
function clock(t) {
  var d = new Date(t * 1000), h = d.getHours() % 12, m = d.getMinutes();
  return (h === 0 ? 12 : h) + ":" + (m < 10 ? "0" : "") + m;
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

function countdown(id, until, color, x, y) {
  return { id: id, type: "countdown", timestamp: String(until), direction: "time_left",
    show_hours: "when_non_zero", color: color, x: x, y: y, align: "top_left", display: "front" };
}

function compact(list) {
  var out = [];
  for (var i = 0; i < list.length; i++) if (list[i]) out.push(list[i]);
  return out;
}

function idleScreen(now) {
  return compact([
    image("icon", COMBADGE, 0, 0),
    text("line1", "Ready Room", C.idle1, 16, 0, 56),
    image("art1", LCARS_LEFT, 16, 9),
    text("line2", clock(now), C.idle2, 24, 9, 29),
    image("art2", LCARS_RIGHT, 55, 9)
  ]);
}

function meetingScreen(kind, m) {
  var icon = image("icon", badge(m.platform), 0, 0), label = ascii(m.label) || "MEETING";
  if (kind === "now") {
    return compact([icon, text("line1", "In meeting", C.onAir, 18, 0, 54),
      text("line2", "Til " + clock(m.end), C.onAirUntil, 18, 9, 54)]);
  }
  if (kind === "soon") {
    return compact([icon, text("line1", "In", C.soon, 18, 0), countdown("count", m.start, C.soon, 31, 0),
      text("line2", label, C.title, 18, 9, 54)]);
  }
  return compact([icon, text("line1", "Next " + clock(m.start), C.next, 18, 0, 54),
    text("line2", label, C.title, 18, 9, 54)]);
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

// The screen's elements, or null: the Mac is on, so On Air decides.
// Home: a meeting now > one starting within `soon` > the next within `next` > the clock.
function plan(s, atHome, now) {
  if (macOnline(s, now)) return null;
  if (!atHome) return idleScreen(now);
  var list = s && Array.isArray(s.meetings) ? s.meetings : [], next = null;
  for (var i = 0; i < list.length; i++) {
    var m = list[i];
    if (!m || typeof m.start !== "number" || typeof m.end !== "number") continue;
    if (m.start <= now && now < m.end) return meetingScreen("now", m);
    if (m.start > now && (!next || m.start < next.start)) next = m;
  }
  if (next && next.start - now <= num(s.soon, DEFAULT_SOON)) return meetingScreen("soon", next);
  if (next && next.start - now <= num(s.next, DEFAULT_NEXT)) return meetingScreen("next", next);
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
  for (var i = 0; i < elements.length; i++) out[elements[i].id] = elements[i].type;
  return out;
}

// The new screen plus this app's leftovers, each with a display_until in the past: the bar
// deletes those in the same draw (canvas.c, canvas_element_update), so there's no blank moment.
function withRemovals(elements) {
  var keep = typesOf(elements), out = elements.slice();
  for (var id in shown) {
    if (!shown.hasOwnProperty(id) || keep.hasOwnProperty(id)) continue;
    var e = { id: id, type: shown[id], display_until: "1", display: "front" };
    if (e.type === "text") { e.text = " "; e.font = "small"; }
    else if (e.type === "xpmbitmap") { e.data = xpm(["."], {}); }
    else if (e.type === "countdown") { e.timestamp = "0"; e.direction = "time_left"; e.show_hours = "when_non_zero"; }
    out.push(e);
  }
  return out;
}

function forget() { shown = {}; shownKey = ""; }

function show(elements, now) {
  if (!elements) {   // the Mac is on: take ours down once
    refusals = 0;
    if (!shownKey && !Object.keys(shown).length) return null;
    return request("DELETE", "display/draw?application_name=" + APP).then(forget);   // 400: already gone
  }
  var key = JSON.stringify(elements);
  if (key === shownKey && now - drawnAt < REDRAW_EVERY) return null;
  if (key === failedKey && now - failedAt < REDRAW_EVERY) return null;
  var body = { application_name: APP, priority: PRIORITY, elements: withRemovals(elements) };
  return request("POST", "display/draw", body).then(function (r) {
    if (r.status === 200) {
      shown = typesOf(elements); shownKey = key; drawnAt = now; refusals = 0;
      return;
    }
    shownKey = "";
    if (r.status === 409) { shown = {}; refusals++; return; }   // the winner deleted ours
    console.warn("draw " + r.status + ": " + r.text.slice(0, 120));
    if (r.status === 400 && !plain) { plain = true; return; }   // keep the words, drop the art
    failedKey = key; failedAt = now;
  });
}

function step(now) {
  var p = Promise.resolve();
  if (now - stateReadAt >= READ_STATE_EVERY) {
    p = p.then(function () { return readJSON("state.json"); })
      .then(function (s) { stateReadAt = now; if (s) state = s; });
  }
  if (now - haReadAt >= READ_HA_EVERY) {
    p = p.then(function () { return readJSON("ha.json"); })
      .then(function (h) { haReadAt = now; home = homeFrom(h, now, home); });
  }
  return p.then(function () {
    // A Mac screen with no timeout (older On Air) can hold the bar after the Mac is gone.
    if (state && heartbeatAge(state, now) > CLEAR_AFTER && refusals >= CLEAR_AFTER_REFUSALS
        && now - clearedAt >= CLEAR_GAP) {
      clearedAt = now; refusals = 0;
      console.warn("clearing a stale screen");
      return request("DELETE", "display/draw").then(forget);   // every app's elements
    }
  }).then(function () { return show(plan(state, home, now), now); });
}

function tick() {
  var now = nowSec();
  if (running && now - running < STUCK_AFTER) return null;
  var started = running = now;
  return step(now).then(null, function (e) { console.error("tick: " + e); })
    .then(function () { if (running === started) running = 0; });
}

setInterval(tick, TICK_MS);
tick();
