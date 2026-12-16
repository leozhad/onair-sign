// Tests for the On Air Home bar app, without a bar: `node OnAirApp/BarApp/test.js`.
// Runs scripts/main.js in a sandbox with a fake bar (fetch), timers and clock.
"use strict";
process.env.TZ = "UTC";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const APP = "net.leozh.onair_home";
const DIR = path.join(__dirname, APP);
const SOURCE = fs.readFileSync(path.join(DIR, "scripts/main.js"), "utf8");
const T0 = 1800000000;   // Unix seconds: 2027-01-15 08:00 UTC

function clockAt(t) {
  const d = new Date(t * 1000), h = d.getHours() % 12, m = d.getMinutes();
  return (h === 0 ? 12 : h) + ":" + (m < 10 ? "0" : "") + m;
}

// A fake bar: files in the app's storage, a draw answer, and a log of every call.
async function boot(files, drawStatus) {
  const bar = { files: files || {}, drawStatus: drawStatus || (() => 200), now: T0, calls: [], intervals: [],
    timers: [], hold: false, held: [], inFlight: 0, maxInFlight: 0, unread: 0, logs: [] };
  class FakeDate extends Date { static now() { return bar.now * 1000; } }
  const ctx = {
    console: { log() {}, info() {}, warn: (m) => bar.logs.push(m), error: (m) => bar.logs.push(m) },
    setInterval: (fn, ms) => { bar.intervals.push(ms); return 1; },
    clearInterval: () => { throw new Error("clearInterval must never be called"); },
    setTimeout: (fn, ms) => { bar.timers.push({ at: bar.now * 1000 + ms, fn }); return bar.timers.length; },
    clearTimeout: () => { throw new Error("clearTimeout must never be called"); },
    Date: FakeDate,
    fetch(url, init) {
      assert.ok(!init || !("headers" in init) || typeof init.headers === "object", "never headers: undefined");
      bar.inFlight++;
      bar.maxInFlight = Math.max(bar.maxInFlight, bar.inFlight);
      const u = new URL(url);
      assert.equal(u.origin, "http://localhost");
      const call = { method: (init && init.method) || "GET", path: u.pathname, t: bar.now,
        query: Object.fromEntries(u.searchParams), body: init && init.body ? JSON.parse(init.body) : undefined };
      bar.calls.push(call);
      let status = 200, text = '{"result":"OK"}';
      if (call.path === "/api/storage/read") {
        const f = bar.files[call.query.path.replace("/ext/data/", "")];
        if (f === undefined) { status = 400; text = '{"error":"Bad Request"}'; }
        else text = typeof f === "string" ? f : JSON.stringify(f);
      } else if (call.path === "/api/display/draw" && call.method === "POST") {
        status = bar.drawStatus(call);
        if (status !== 200) text = '{"error":"x"}';
      }
      return new Promise((resolve) => {
        const answer = () => {
          bar.inFlight--;
          bar.unread++;
          resolve({ status, text: () => { bar.unread--; return Promise.resolve(text); } });
        };
        if (bar.hold) bar.held.push(answer); else setImmediate(answer);   // hold: a slow bar
      });
    },
  };
  vm.createContext(ctx);
  vm.runInContext(SOURCE, ctx);   // starts its interval and runs the first tick
  await settle();
  return { ctx, bar };
}

async function settle() { for (let i = 0; i < 50; i++) await new Promise((r) => setImmediate(r)); }

async function at(app, t) { await until(app, t); app.bar.now = t; await app.ctx.tick(); await settle(); }

// Runs the timers that come due up to t (seconds), in order, then leaves the clock at t.
async function until(app, t) {
  for (;;) {
    const due = app.bar.timers.filter((x) => x.at <= t * 1000).sort((a, b) => a.at - b.at)[0];
    if (!due) break;
    app.bar.timers.splice(app.bar.timers.indexOf(due), 1);
    app.bar.now = due.at / 1000;
    due.fn();
    await settle();
  }
  app.bar.now = t;
}

const draws = (bar) => bar.calls.filter((c) => c.path === "/api/display/draw" && c.method === "POST");
const deletes = (bar) => bar.calls.filter((c) => c.path === "/api/display/draw" && c.method === "DELETE");
const lastDraw = (bar) => draws(bar).at(-1);
const byId = (call, id) => call.body.elements.find((e) => e.id === id);
const visible = (call) => call.body.elements.filter((e) => e.display_until === undefined);

const offline = (extra) => Object.assign({ v: 1, hb: T0 - 600, online: true, theme: "tng", soon: 180, next: 43200,
  meetings: [] }, extra);
const meeting = (start, end, label, platform) => ({ label: label || "Q4 BUDGET", start, end, platform: platform || "zoom" });
const homeFile = (home, t) => ({ home, t: t === undefined ? T0 - 60 : t });

const tests = [];
const test = (name, fn) => tests.push([name, fn]);

test("starts one interval; with the Mac on, a stand-in idle screen under On Air's", async () => {
  const { bar } = await boot({ "state.json": offline({ hb: T0 - 30, meetings: [meeting(T0 - 60, T0 + 600)] }),
    "ha.json": homeFile(true) });
  assert.deepEqual(bar.intervals, [5000]);
  assert.deepEqual(bar.calls.slice(0, 2).map((c) => c.query.path), ["/ext/data/state.json", "/ext/data/ha.json"]);
  assert.equal(draws(bar).length, 1);
  const d = lastDraw(bar);
  assert.equal(d.body.priority, 20, "under On Air's 50");
  assert.equal(byId(d, "line1").text, "READY ROOM", "the idle screen, not the meeting: On Air shows that");
  assert.equal(deletes(bar).length, 0);
});

test("with the Mac on, a refused stand-in waits 30 s, and nothing is ever cleared", async () => {
  const app = await boot({ "state.json": offline({ hb: T0 - 30 }), "ha.json": homeFile(false) }, () => 409);
  const files = app.bar.files;
  for (let s = 5; s <= 600; s += 5) {
    files["state.json"] = offline({ hb: T0 + s - 30 });   // On Air's heartbeat keeps coming
    await at(app, T0 + s);
  }
  const times = draws(app.bar).map((d) => d.t - T0);
  assert.deepEqual(times.slice(0, 4), [0, 30, 60, 90]);
  assert.ok(times.length <= 21, "about one try every 30 s: " + times.length);
  assert.equal(deletes(app.bar).length, 0, "never the stale-screen clear while the Mac is on");
  assert.ok(app.ctx.CLEAR_AFTER > app.ctx.OFFLINE_AFTER, "a heartbeat old enough to clear is one the app calls off");
  assert.equal(app.ctx.refusals, 0, "the stand-in's refusals don't count toward the clear");
});

test("the stand-in fills a gap in On Air's screen within 30 s", async () => {
  let onAir = true;   // On Air's screen is up, then Pause takes it down
  const app = await boot({ "state.json": offline({ hb: T0 - 30 }), "ha.json": homeFile(false) },
    () => (onAir ? 409 : 200));
  await at(app, T0 + 5);
  onAir = false;
  await at(app, T0 + 10);
  assert.equal(draws(app.bar).length, 1, "still waiting");
  for (let s = 15; s <= 30; s += 5) await at(app, T0 + s);
  assert.equal(draws(app.bar).length, 2);
  assert.equal(byId(lastDraw(app.bar), "line1").text, "READY ROOM");
});

test("Mac off and away: the idle screen at priority 20 under the app's own name", async () => {
  const { bar } = await boot({ "state.json": offline(), "ha.json": homeFile(false) });
  const d = lastDraw(bar);
  assert.equal(d.body.application_name, APP);
  assert.equal(d.body.priority, 20);
  assert.deepEqual(d.body.elements.map((e) => e.id), ["icon", "line1", "art1", "line2", "art2"]);
  assert.equal(byId(d, "line1").text, "READY ROOM");
  assert.equal(byId(d, "line1").color, "#FF9933FF");
  assert.equal(byId(d, "line2").text, clockAt(T0));
});

test("no word from Home Assistant counts as away, even with a meeting on", async () => {
  const { bar } = await boot({ "state.json": offline({ meetings: [meeting(T0 - 60, T0 + 600)] }) });
  assert.equal(byId(lastDraw(bar), "line1").text, "READY ROOM");
});

test("Mac off and home: a meeting from the calendar times", async () => {
  const { bar } = await boot({ "state.json": offline({ meetings: [meeting(T0 - 600, T0 + 1200)] }),
    "ha.json": homeFile(true) });
  const d = lastDraw(bar);
  assert.equal(byId(d, "line1").text, "IN MEETING");
  assert.equal(byId(d, "line1").color, "#FF2E2EFF");
  assert.equal(byId(d, "line2").text, "TIL " + clockAt(T0 + 1200));
});

test("the 3-minute warning counts down on the bar itself", async () => {
  const { bar } = await boot({ "state.json": offline({ meetings: [meeting(T0 + 150, T0 + 1950)] }),
    "ha.json": homeFile(true) });
  const d = lastDraw(bar);
  assert.equal(byId(d, "line1").text, "IN");
  assert.deepEqual(byId(d, "count"), { id: "count", type: "countdown", timestamp: String(T0 + 150),
    direction: "time_left", show_hours: "when_non_zero", color: "#FFCC66FF", x: 31, y: 0, align: "top_left",
    display: "front" });
  assert.equal(byId(d, "line2").text, "Q4 BUDGET");
});

test("next meeting inside the window; idle outside it or with next off", async () => {
  const later = [meeting(T0 + 7200, T0 + 9000, "ROADMAP", "teams")];
  let app = await boot({ "state.json": offline({ meetings: later }), "ha.json": homeFile(true) });
  assert.equal(byId(lastDraw(app.bar), "line1").text, "NEXT " + clockAt(T0 + 7200));
  assert.equal(byId(lastDraw(app.bar), "line2").text, "ROADMAP");
  app = await boot({ "state.json": offline({ meetings: later, next: 3600 }), "ha.json": homeFile(true) });
  assert.equal(byId(lastDraw(app.bar), "line1").text, "READY ROOM");
  app = await boot({ "state.json": offline({ meetings: later, next: 0 }), "ha.json": homeFile(true) });
  assert.equal(byId(lastDraw(app.bar), "line1").text, "READY ROOM");
});

test("online: false takes over at once, with a fresh heartbeat", async () => {
  const { bar } = await boot({ "state.json": offline({ hb: T0 - 5, online: false }), "ha.json": homeFile(false) });
  assert.equal(draws(bar).length, 1);
});

test("heartbeat at exactly 180 s is still on; 181 s is off", async () => {
  const now = [meeting(T0 - 60, T0 + 600)];
  let app = await boot({ "state.json": offline({ hb: T0 - 180, meetings: now }), "ha.json": homeFile(true) });
  assert.equal(byId(lastDraw(app.bar), "line1").text, "READY ROOM", "on: the stand-in");
  app = await boot({ "state.json": offline({ hb: T0 - 181, meetings: now }), "ha.json": homeFile(true) });
  assert.equal(byId(lastDraw(app.bar), "line1").text, "IN MEETING", "off: the app's own screens");
});

test("an unchanged screen is sent again only after 60 s", async () => {
  const app = await boot({ "state.json": offline({ meetings: [meeting(T0 - 60, T0 + 3600)] }), "ha.json": homeFile(true) });
  await at(app, T0 + 5);
  await at(app, T0 + 55);
  assert.equal(draws(app.bar).length, 1);
  await at(app, T0 + 60);
  assert.equal(draws(app.bar).length, 2);
});

test("a new layout removes the old one's leftovers in the same draw", async () => {
  const app = await boot({ "state.json": offline({ meetings: [meeting(T0 + 300, T0 + 2000)] }), "ha.json": homeFile(true) });
  assert.equal(byId(lastDraw(app.bar), "line1").text, "NEXT " + clockAt(T0 + 300));
  await at(app, T0 + 125);   // 175 s to go: the warning, which adds a countdown
  assert.ok(byId(lastDraw(app.bar), "count"));
  await at(app, T0 + 310);   // in the meeting: the countdown goes
  const d = lastDraw(app.bar);
  assert.equal(byId(d, "line1").text, "IN MEETING");
  assert.deepEqual(byId(d, "count"), { id: "count", type: "countdown", display_until: "1", display: "front",
    timestamp: "0", direction: "time_left", show_hours: "when_non_zero" });
  assert.equal(deletes(app.bar).length, 0);
});

test("when the Mac comes back, the meeting screen gives way to the stand-in, with no clear", async () => {
  const files = { "state.json": offline({ meetings: [meeting(T0 - 60, T0 + 3600)] }), "ha.json": homeFile(true) };
  const app = await boot(files);
  assert.equal(byId(lastDraw(app.bar), "line1").text, "IN MEETING");
  files["state.json"] = offline({ hb: T0 + 10, meetings: [meeting(T0 - 60, T0 + 3600)] });
  await at(app, T0 + 15);
  assert.equal(byId(lastDraw(app.bar), "line1").text, "READY ROOM");
  assert.equal(deletes(app.bar).length, 0);
});

test("refused draws while the heartbeat is long stale clear the bar, at most every 10 minutes", async () => {
  const app = await boot({ "state.json": offline({ hb: T0 - 300 }) }, () => 409);
  for (const s of [5, 10]) await at(app, T0 + s);   // three refusals
  assert.equal(deletes(app.bar).length, 0);
  await at(app, T0 + 15);
  const d = deletes(app.bar);
  assert.equal(d.length, 1);
  assert.equal(d[0].query.application_name, undefined, "every app's elements");
  for (let s = 20; s < 600; s += 5) await at(app, T0 + s);
  assert.equal(deletes(app.bar).length, 1);
  await at(app, T0 + 615);
  assert.equal(deletes(app.bar).length, 2);
});

test("refused draws without a heartbeat file never clear anything", async () => {
  const app = await boot({}, () => 409);
  for (let s = 5; s < 120; s += 5) await at(app, T0 + s);
  assert.equal(deletes(app.bar).length, 0);
});

test("a stale ha.json keeps the last word from Home Assistant", async () => {
  const files = { "state.json": offline({ meetings: [meeting(T0 - 60, T0 + 3600)] }), "ha.json": homeFile(true) };
  const app = await boot(files);
  files["ha.json"] = homeFile(false, T0 - 3600);
  await at(app, T0 + 30);
  assert.equal(byId(lastDraw(app.bar), "line1").text, "IN MEETING");
  files["ha.json"] = homeFile(false, T0 + 30);
  await at(app, T0 + 60);
  assert.equal(byId(lastDraw(app.bar), "line1").text, "READY ROOM");
});

test("if the bar refuses the pixel art, the words still go up", async () => {
  const app = await boot({ "state.json": offline(), "ha.json": homeFile(false) },
    (call) => (call.body.elements.some((e) => e.type === "xpmbitmap" && !e.display_until) ? 400 : 200));
  await at(app, T0 + 5);
  const d = lastDraw(app.bar);
  assert.deepEqual(visible(d).map((e) => e.id), ["line1", "line2"]);
  assert.equal(draws(app.bar).length, 2);
});

test("screen text is printable ASCII and every XPM is well formed", async () => {
  const odd = [meeting(T0 + 100, T0 + 900, "Caf\u00e9 \u2615 sync", "nope"), meeting(T0 + 2000, T0 + 2600, "", "slack")];
  const app = await boot({ "state.json": offline({ meetings: odd }), "ha.json": homeFile(true) });
  await at(app, T0 + 950);
  await at(app, T0 + 3000);
  for (const d of draws(app.bar)) {
    for (const e of d.body.elements) {
      if (e.type === "text") assert.match(e.text, /^[\x20-\x7E]+$/);
      if (e.type !== "xpmbitmap") continue;
      const lines = e.data.split("\n");
      assert.equal(lines[0], "! XPM2");
      const [w, h, n, cpp] = lines[1].split(" ").map(Number);
      assert.equal(cpp, 1);
      assert.ok(n <= 32 && w <= 72 && h <= 16);
      const keys = lines.slice(2, 2 + n).map((l) => l[0]);
      const rows = lines.slice(2 + n);
      assert.equal(rows.length, h);
      for (const r of rows) { assert.equal(r.length, w); for (const ch of r) assert.ok(keys.includes(ch), ch); }
    }
  }
  const soon = draws(app.bar)[0];
  assert.equal(byId(soon, "line2").text, "CAF SYNC");
  assert.ok(byId(soon, "icon").data.includes("x c #6E6E73"), "an unknown app gets the generic badge");
  assert.equal(byId(lastDraw(app.bar), "line1").text, "READY ROOM");
});

test("one request at a time, and every response body read", async () => {
  const app = await boot({ "state.json": offline({ meetings: [meeting(T0 + 100, T0 + 900)] }), "ha.json": homeFile(true) });
  await Promise.all([app.ctx.tick(), app.ctx.tick()]);   // a second tick while one runs does nothing
  for (let s = 5; s < 1200; s += 5) await at(app, T0 + s);
  assert.equal(app.bar.maxInFlight, 1);
  assert.equal(app.bar.unread, 0);
  assert.deepEqual(app.bar.logs, []);
});

// The theme's idle screen as On Air sends it: look-tng.json is BarHomeLook's own output for TNG
// (BarHomeLookTests checks it is current).
const TNG_LOOK = JSON.parse(fs.readFileSync(path.join(__dirname, "look-tng.json"), "utf8"));
const withLook = (look, extra) => offline(Object.assign({ look }, extra));
const anims = (call) => visible(call).filter((e) => e.type === "animation");
const STILL_LOOK = { v: 1, key: "still", dir: "look-b/", kind: "elements", h24: false, colors: TNG_LOOK.colors, elements: [
  { id: "icon", type: "image", path: "look-b/idle.png", x: 0, y: 0, display: "front" },
  { id: "line1", type: "text", text: "HOME", font: "small", color: "#FF9933FF", x: 18, y: 0, width: 54, display: "front" },
  { id: "line2", type: "text", text: "{clock}", font: "small", color: "#CC99CCFF", x: 18, y: 9, width: 54, display: "front" }] };

test("Mac off: the theme's idle screen, its loops and the live clock's glyphs", async () => {
  const { bar } = await boot({ "state.json": withLook(TNG_LOOK), "ha.json": homeFile(false) });
  const d = lastDraw(bar);
  assert.equal(d.body.priority, 20);
  assert.equal(d.body.application_name, APP);
  assert.equal(clockAt(T0), "8:00");
  // "8:00" is 5 + 1 + 5 + 5 wide plus 3 gaps = 19, centred in 24..52: from x 29. Each glyph file
  // has a 1-pixel margin, so the elements sit one up and one left.
  assert.deepEqual(anims(d).map((e) => [e.id, e.path, e.x, e.y, e.z_index, e.loop]), [
    ["bgA", "look-a/bg.anim", 0, 0, 0, true],
    ["c0A", "look-a/g56.anim", 28, 8, 1, true],
    ["c1A", "look-a/g58.anim", 34, 8, 1, true],
    ["c2A", "look-a/g48.anim", 36, 8, 1, true],
    ["c3A", "look-a/g48.anim", 42, 8, 1, true]]);
  assert.equal(visible(d).length, 5, "nothing else: no TNG art, no text");
});

test("the clock's layout is On Air's own sum (the same numbers as BarHomeLookTests)", async () => {
  const { ctx } = await boot({});
  assert.deepEqual(Array.from(ctx.placeClock(TNG_LOOK.clock, "10:41")), [28, 32, 38, 40, 46]);
  assert.deepEqual(Array.from(ctx.placeClock(TNG_LOOK.clock, "9:41")), [30, 36, 38, 44]);
  assert.deepEqual(Array.from(ctx.placeClock(Object.assign({}, TNG_LOOK.clock, { x: 0, w: 72 }), "12:59")).slice(0, 1), [24]);
});

test("the theme screen is redrawn once a minute, at the minute, with new ids and the old ones gone", async () => {
  const app = await boot({ "state.json": withLook(TNG_LOOK), "ha.json": homeFile(false) });
  for (let s = 5; s <= 55; s += 5) await at(app, T0 + s);
  assert.equal(draws(app.bar).length, 1, "no redraw part-way through the minute");
  const before = app.bar.calls.length;
  await at(app, T0 + 59);
  assert.equal(app.bar.calls.length, before, "no read just before the minute");
  await until(app, T0 + 60.1);
  assert.equal(draws(app.bar).length, 2);
  const d = lastDraw(app.bar);
  assert.equal(d.t, T0 + 60.02, "just after the minute");
  assert.deepEqual(anims(d).map((e) => e.id), ["bgB", "c0B", "c1B", "c2B", "c3B"]);
  assert.equal(anims(d)[3].path, "look-a/g48.anim");
  assert.equal(anims(d)[4].path, "look-a/g49.anim", "8:01");
  const gone = d.body.elements.filter((e) => e.display_until === "1").map((e) => e.id).sort();
  assert.deepEqual(gone, ["bgA", "c0A", "c1A", "c2A", "c3A"]);
  assert.equal(deletes(app.bar).length, 0, "never a blank moment");
  await until(app, T0 + 120.1);
  assert.deepEqual(anims(lastDraw(app.bar)).map((e) => e.id)[0], "bgA");
  assert.equal(draws(app.bar).length, 3);
});

test("the minute's redraw waits for a read still in flight, then goes", async () => {
  const app = await boot({ "state.json": withLook(TNG_LOOK), "ha.json": homeFile(false) });
  for (let s = 5; s <= 40; s += 5) await at(app, T0 + s);
  app.bar.hold = true;               // a slow bar: the read that starts now is still out at the minute
  app.bar.now = T0 + 58;
  const reading = app.ctx.tick();
  await settle();
  assert.equal(app.bar.inFlight, 1);
  await until(app, T0 + 60.1);       // the redraw is due, finds the read out, and tries again shortly
  assert.equal(draws(app.bar).length, 1);
  app.bar.hold = false;
  app.bar.held.splice(0).forEach((answer) => answer());
  await reading;
  await settle();
  await until(app, T0 + 61);
  assert.equal(draws(app.bar).length, 2);
  assert.equal(lastDraw(app.bar).t, T0 + 60.27);
  assert.equal(app.bar.maxInFlight, 1);
  await until(app, T0 + 120.1);
  assert.equal(draws(app.bar).length, 3, "one redraw a minute, never two");
});

test("guest mode: the guest screen wins while the Mac is off", async () => {
  const look = Object.assign({}, TNG_LOOK, { guest: { anim: "look-a/guest.anim" } });
  const app = await boot({ "state.json": withLook(look, { meetings: [meeting(T0 - 60, T0 + 600)] }),
    "ha.json": homeFile(true) });
  const d = lastDraw(app.bar);
  assert.deepEqual(anims(d).map((e) => e.path), ["look-a/guest.anim"]);
  assert.equal(byId(d, "line1"), undefined, "the guest screen is one loop, not the meeting");
});

test("a bad guest screen is dropped and the rest of the look still works", async () => {
  const look = Object.assign({}, STILL_LOOK, { guest: { anim: "../evil.anim" } });
  const { bar } = await boot({ "state.json": withLook(look), "ha.json": homeFile(false) });
  assert.equal(byId(lastDraw(bar), "line1").text, "HOME");
});

test("a theme without a clock is still redrawn at each minute, so its loop restarts there", async () => {
  const look = Object.assign({}, TNG_LOOK);
  delete look.clock;
  const app = await boot({ "state.json": withLook(look), "ha.json": homeFile(false) });
  assert.deepEqual(anims(lastDraw(app.bar)).map((e) => e.id), ["bgA"]);
  await at(app, T0 + 30);
  await until(app, T0 + 60.1);
  assert.deepEqual(anims(lastDraw(app.bar)).map((e) => e.id), ["bgB"]);
  assert.equal(draws(app.bar).length, 2);
});

test("a still theme: On Air's own elements with the time put in", async () => {
  const { bar } = await boot({ "state.json": withLook(STILL_LOOK), "ha.json": homeFile(false) });
  const d = lastDraw(bar);
  assert.deepEqual(visible(d).map((e) => e.id), ["icon", "line1", "line2"]);
  assert.equal(byId(d, "icon").path, "look-b/idle.png");
  assert.equal(byId(d, "line2").text, "8:00");
  assert.equal(byId(d, "line2").color, "#CC99CCFF");
  assert.equal(bar.timers.length, 0, "nothing moves, so no minute's redraw");
});

test("if the bar refuses the theme screen, the TNG screens come back", async () => {
  const app = await boot({ "state.json": withLook(TNG_LOOK), "ha.json": homeFile(false) },
    (call) => (anims(call).length ? 400 : 200));
  await at(app, T0 + 5);
  const d = lastDraw(app.bar);
  assert.equal(byId(d, "line1").text, "READY ROOM");
  assert.ok(byId(d, "art1"), "with the TNG art");
});

test("a look that doesn't check out is ignored", async () => {
  const bad = [Object.assign({}, TNG_LOOK, { dir: "../scripts/" }), Object.assign({}, TNG_LOOK, { v: 2 }),
    Object.assign({}, TNG_LOOK, { clock: Object.assign({}, TNG_LOOK.clock, { g: { "1": 3 } }) }),
    Object.assign({}, TNG_LOOK, { clock: Object.assign({}, TNG_LOOK.clock, { tpl: "\u00e9 {clock}" }) }),
    Object.assign({}, STILL_LOOK, { elements: [{ id: "x", type: "image", path: "elsewhere.png" }] })];
  for (const look of bad) {
    const { bar } = await boot({ "state.json": withLook(look), "ha.json": homeFile(false) });
    assert.equal(byId(lastDraw(bar), "line1").text, "READY ROOM", JSON.stringify(look).slice(0, 60));
  }
});

test("meeting screens take the theme's colours", async () => {
  const { bar } = await boot({ "state.json": withLook(TNG_LOOK, { meetings: [meeting(T0 - 600, T0 + 1200)] }),
    "ha.json": homeFile(true) });
  assert.equal(byId(lastDraw(bar), "line1").color, TNG_LOOK.colors.onAir);
  const look = Object.assign({}, TNG_LOOK, { colors: { onAir: "#00FF00FF", title: "nope" } });
  const app = await boot({ "state.json": withLook(look, { meetings: [meeting(T0 + 300, T0 + 900)] }), "ha.json": homeFile(true) });
  assert.equal(byId(lastDraw(app.bar), "line2").color, "#9999FFFF", "a bad colour keeps TNG's");
  await at(app, T0 + 310);
  assert.equal(byId(lastDraw(app.bar), "line1").color, "#00FF00FF");
});

test("the stand-in is the theme's screen too, and backs off while On Air's screen is up", async () => {
  let onAir = false;
  const files = { "state.json": withLook(TNG_LOOK), "ha.json": homeFile(false) };
  const app = await boot(files, () => (onAir ? 409 : 200));
  onAir = true;   // the Mac is back and On Air draws over everything
  files["state.json"] = withLook(TNG_LOOK, { hb: T0 + 10 });
  await at(app, T0 + 15);
  assert.equal(draws(app.bar).length, 1, "the same theme screen: nothing to send");
  await until(app, T0 + 60.1);   // the minute's redraw is refused...
  assert.equal(draws(app.bar).length, 2);
  for (let s = 65; s <= 85; s += 5) await at(app, T0 + s);
  assert.equal(draws(app.bar).length, 2, "...so 30 s go by before the next try");
  await at(app, T0 + 90);
  assert.equal(draws(app.bar).length, 3);
  assert.deepEqual(anims(lastDraw(app.bar)).map((e) => e.id)[0].slice(0, 2), "bg");
  assert.equal(deletes(app.bar).length, 0);
});

test("with a theme: one request at a time, every body read, no warnings, for half an hour", async () => {
  const meetings = [meeting(T0 + 600, T0 + 900), meeting(T0 + 1300, T0 + 1500)];
  const app = await boot({ "state.json": withLook(TNG_LOOK, { meetings, next: 0 }), "ha.json": homeFile(true) });
  for (let s = 5; s < 1800; s += 5) await at(app, T0 + s);
  assert.equal(app.bar.maxInFlight, 1);
  assert.equal(app.bar.unread, 0);
  assert.deepEqual(app.bar.logs, []);
  const idle = draws(app.bar).filter((d) => anims(d).length);
  for (const d of idle) assert.ok(d.body.elements.length <= 20, "far under the bar's 100");
  const onTheMinute = idle.filter((d) => Math.abs(d.t - Math.floor(d.t / 60) * 60 - 0.02) < 1e-6);
  assert.ok(onTheMinute.length >= 12, "idle redraws land on the minute: " + onTheMinute.length + " of " + idle.length);
  assert.ok(draws(app.bar).some((d) => byId(d, "count")), "the meeting screens still come in between");
});

const trip = (start, end, label) => ({ label: label || "SEA-SFO", start, end, platform: "other", kind: "flight" });
const texts = (call) => visible(call).filter((e) => e.type === "text").map((e) => e.text);

test("Mac off: the theme's next screen, its words taking turns, with the theme's badge", async () => {
  const app = await boot({ "state.json": withLook(TNG_LOOK, { meetings: [meeting(T0 + 7200, T0 + 9000, "ROADMAP", "teams")] }),
    "ha.json": homeFile(true) });
  let d = lastDraw(app.bar);
  assert.equal(byId(d, "line1").text, "BRIEFING");
  assert.equal(byId(d, "line1").color, TNG_LOOK.colors.next);
  assert.equal(byId(d, "line2").text, "ROADMAP");
  assert.deepEqual([byId(d, "icon").type, byId(d, "icon").path], ["image", "look-a/app-teams.png"]);
  await at(app, T0 + 10);
  d = lastDraw(app.bar);
  assert.equal(byId(d, "line1").text, "NEXT " + clockAt(T0 + 7200));
  assert.equal(draws(app.bar).length, 2, "one draw per turn");
  await at(app, T0 + 15);
  assert.equal(draws(app.bar).length, 2, "and none in between");
});

test("the theme's soon screen: its word, then IN and the bar's own countdown", async () => {
  const app = await boot({ "state.json": withLook(TNG_LOOK, { meetings: [meeting(T0 + 150, T0 + 1950)] }),
    "ha.json": homeFile(true) });
  let d = lastDraw(app.bar);
  assert.equal(byId(d, "line1").text, "INCOMING");
  assert.equal(byId(d, "count"), undefined);
  assert.equal(byId(d, "icon").path, "look-a/soon.png", "the combadge");
  assert.equal(byId(d, "line1").x, TNG_LOOK.screens.soon.x);
  await at(app, T0 + 10);
  d = lastDraw(app.bar);
  assert.equal(byId(d, "line1").text, "IN");
  const x = TNG_LOOK.screens.soon.x;
  assert.deepEqual([byId(d, "count").x, byId(d, "count").timestamp], [x + 9 + 4, String(T0 + 150)]);
  assert.equal(byId(d, "line2").text, "Q4 BUDGET");
});

test("a dropped picture is removed with the file it was last drawn with, never gone.png", async () => {
  const app = await boot({ "state.json": withLook(TNG_LOOK, { meetings: [meeting(T0 + 150, T0 + 1950)] }),
    "ha.json": homeFile(true) });
  assert.equal(byId(lastDraw(app.bar), "icon").path, "look-a/soon.png");
  await at(app, T0 + 160);   // the meeting starts: the same id, a new file
  let d = lastDraw(app.bar);
  assert.equal(byId(d, "icon").path, "look-a/app-zoom.png");
  assert.equal(byId(d, "icon").display_until, undefined);
  await at(app, T0 + 1960);   // it ends: the idle screen has no icon
  d = lastDraw(app.bar);
  const gone = byId(d, "icon");
  assert.deepEqual([gone.type, gone.path, gone.display_until], ["image", "look-a/app-zoom.png", "1"]);
  for (const call of draws(app.bar)) {
    assert.ok(!call.body.elements.some((e) => e.path === "gone.png"), "firmware 1.6.2 refuses a missing file");
  }
});

test("the theme's words while a meeting is on", async () => {
  const { bar } = await boot({ "state.json": withLook(TNG_LOOK, { meetings: [meeting(T0 - 600, T0 + 1200)] }),
    "ha.json": homeFile(true) });
  const d = lastDraw(bar);
  assert.deepEqual(texts(d), [TNG_LOOK.screens.now.words[0], "TIL " + clockAt(T0 + 1200)]);
  assert.equal(byId(d, "line1").color, TNG_LOOK.colors.onAir);
  assert.equal(byId(d, "icon").path, "look-a/app-zoom.png");
});

test("a flight: the theme's flight screen to the end, never the countdown, then in flight", async () => {
  const files = { "state.json": withLook(TNG_LOOK, { meetings: [trip(T0 + 7200, T0 + 12_000)] }), "ha.json": homeFile(true) };
  const app = await boot(files);
  let d = lastDraw(app.bar);
  assert.deepEqual(texts(d), ["SHUTTLE", "SEA-SFO"]);
  assert.equal(byId(d, "icon").path, "look-a/flight.png");
  await at(app, T0 + 10);
  assert.deepEqual(texts(lastDraw(app.bar)), ["DEP " + clockAt(T0 + 7200), "SEA-SFO"]);
  files["state.json"] = withLook(TNG_LOOK, { meetings: [trip(T0 + 100, T0 + 5000)] });
  await at(app, T0 + 20);
  d = lastDraw(app.bar);
  assert.deepEqual(texts(d), ["SHUTTLE", "SEA-SFO"], "inside the soon window too");
  assert.equal(byId(d, "count"), undefined);
  await at(app, T0 + 120);
  d = lastDraw(app.bar);
  assert.deepEqual(texts(d), ["AT WARP", "SEA-SFO"]);
  assert.equal(byId(d, "line1").color, TNG_LOOK.colors.next, "not ON AIR red: a flight isn't a call");
  await at(app, T0 + 130);
  assert.deepEqual(texts(lastDraw(app.bar)), ["AT WARP", "TIL " + clockAt(T0 + 5000)]);
  files["ha.json"] = homeFile(false, T0 + 130);
  await at(app, T0 + 150);
  assert.ok(anims(lastDraw(app.bar)).length, "away: the theme's idle screen");
});

test("a flight without a theme look: On Air's plain flight screen and a plane badge", async () => {
  const app = await boot({ "state.json": offline({ meetings: [trip(T0 + 7200, T0 + 12_000, "UA 123")] }),
    "ha.json": homeFile(true) });
  const d = lastDraw(app.bar);
  assert.deepEqual(texts(d), ["DEP " + clockAt(T0 + 7200), "UA 123"]);
  assert.ok(byId(d, "icon").data.includes("x c #1C6FB8"), "the plane badge");
  await at(app, T0 + 7300);
  assert.deepEqual(texts(lastDraw(app.bar)).slice(0, 1), ["IN FLIGHT"]);
});

test("look screens that don't check out are dropped, the rest of the look kept", async () => {
  const bad = [{ next: null }, Object.assign({}, TNG_LOOK.screens, { next: { icon: "../x.png", x: 18, words: ["A"] } }),
    Object.assign({}, TNG_LOOK.screens, { soon: { icon: "app", x: 18, words: ["\u00e9"] } }),
    Object.assign({}, TNG_LOOK.screens, { now: { icon: "app", x: 99, words: ["A"] } }),
    Object.assign({}, TNG_LOOK.screens, { flight: { icon: "app", x: 18, words: ["A", "B", "C"] } })];
  for (const screens of bad) {
    const look = Object.assign({}, TNG_LOOK, { screens });
    let app = await boot({ "state.json": withLook(look, { meetings: [meeting(T0 + 7200, T0 + 9000)] }), "ha.json": homeFile(true) });
    const d = lastDraw(app.bar);
    assert.equal(byId(d, "line1").text, "NEXT " + clockAt(T0 + 7200), JSON.stringify(screens).slice(0, 50));
    assert.equal(byId(d, "icon").type, "xpmbitmap");
    app = await boot({ "state.json": withLook(look), "ha.json": homeFile(false) });
    assert.ok(anims(lastDraw(app.bar)).length, "the idle look still stands");
  }
});

test("if the bar refuses the theme's badges, the words still go up", async () => {
  const app = await boot({ "state.json": withLook(TNG_LOOK, { meetings: [meeting(T0 + 7200, T0 + 9000)] }), "ha.json": homeFile(true) },
    (call) => (visible(call).some((e) => e.type === "image") ? 400 : 200));
  await at(app, T0 + 5);
  const d = lastDraw(app.bar);
  assert.deepEqual(visible(d).map((e) => e.id), ["line1", "line2"]);
});

test("themed meetings and flights for an hour: one request at a time, ASCII only, no warnings", async () => {
  const meetings = [meeting(T0 + 300, T0 + 900, "SYNC", "slack"), trip(T0 + 1500, T0 + 2400), meeting(T0 + 2700, T0 + 3000)];
  const app = await boot({ "state.json": withLook(TNG_LOOK, { meetings }), "ha.json": homeFile(true) });
  for (let s = 5; s < 3600; s += 5) await at(app, T0 + s);
  assert.equal(app.bar.maxInFlight, 1);
  assert.equal(app.bar.unread, 0);
  assert.deepEqual(app.bar.logs, []);
  for (const d of draws(app.bar)) for (const t of texts(d)) assert.match(t, /^[\x20-\x7E]+$/);
  assert.ok(draws(app.bar).length <= 3600 / 10 + 60, "about one draw per turn at most: " + draws(app.bar).length);
});

// ---- The live flight screen: flight.json from Home Assistant (a made-up flight) ----

const DEP = T0 + 7200;   // leaves 2 hours after T0, lands 2 hours later
const flightFile = (extra) => Object.assign({ v: 1, t: T0 - 60, stale: false, id: "ZZ123", from: "SEA", to: "SFO",
  route: "SEA-SFO", st: "scheduled", so: DEP, eo: DEP, ao: null, sf: DEP + 600, ef: DEP + 600, af: null,
  sn: DEP + 7200, en: DEP + 7200, an: null, si: DEP + 7800, ei: DEP + 7800, ai: null, dly: 0, adly: 0, pct: 0,
  alt: null, mph: null, hdg: null, type: "B738", tname: "737-800", reg: "N00000", gate: "C12", term: "",
  agate: "", aterm: "", bag: "", mi: 679, flown: 0, togo: 679 }, extra);
const flying = (extra) => flightFile(Object.assign({ st: "en_route", so: T0 - 3600, eo: T0 - 3600, ao: T0 - 3600,
  sf: T0 - 3000, af: T0 - 3000, sn: T0 + 3600, en: T0 + 3300, si: T0 + 3900, ei: T0 + 3600, pct: 50, alt: 35000,
  mph: 512, hdg: 180, flown: 340, togo: 339 }, extra));
const away = (flight, extra) => Object.assign({ "state.json": offline(), "ha.json": homeFile(false), "flight.json": flight }, extra);
const line2s = async (app, from, count) => {
  const out = [];
  for (let i = 0; i < count; i++) { await at(app, from + i * 5); out.push(byId(lastDraw(app.bar), "line2").text); }
  return out;
};

test("away, Mac off: the flight before it leaves, its time, on time, gate, route and number in turns", async () => {
  const app = await boot(away(flightFile()));
  const d = lastDraw(app.bar);
  assert.equal(d.body.priority, 20);
  assert.equal(byId(d, "line1").text, "DEP " + clockAt(DEP));
  assert.ok(byId(d, "icon").data.includes("x c #1C6FB8"), "the plane badge without a look");
  assert.equal(byId(d, "line1").width, 72 - 3 - 18, "room on the right for the stale mark");
  assert.equal(byId(d, "stale"), undefined, "fresh data: no stale mark");
  assert.deepEqual(await line2s(app, T0, 5), ["ON TIME", "GATE C12", "SEA-SFO", "ZZ123", "ON TIME"]);
  assert.ok(app.bar.calls.some((c) => c.query.path === "/ext/data/flight.json"));
});

test("a delay shows in the soon colour, with the new time, and as h:mm from an hour", async () => {
  let app = await boot(away(flightFile({ st: "delayed", eo: DEP + 1500, dly: 25 })));
  let d = lastDraw(app.bar);
  assert.equal(byId(d, "line1").text, "DEP " + clockAt(DEP + 1500));
  assert.equal(byId(d, "line2").text, "DELAY 25", "DELAYED 25 is wider than the line beside the icon");
  assert.equal(byId(d, "line2").color, "#FFCC66FF");
  app = await boot(away(flightFile({ st: "delayed", eo: DEP + 5100, dly: 85 })));
  assert.equal(byId(lastDraw(app.bar), "line2").text, "DELAY 1:25");
  app = await boot(away(flightFile({ eo: DEP + 300, dly: 5 })));
  assert.equal(byId(lastDraw(app.bar), "line2").text, "ON TIME", "5 minutes isn't a delay");
  const wide = Object.assign({}, TNG_LOOK.screens, { flight: Object.assign({}, TNG_LOOK.screens.flight, { x: 0 }) });
  app = await boot(away(flightFile({ st: "delayed", dly: 25 }), { "state.json": withLook(Object.assign({}, TNG_LOOK, { screens: wide })) }));
  assert.equal(byId(lastDraw(app.bar), "line2").text, "DELAYED 25", "spelled out where it fits");
});

test("in the air: the craft along the route at its progress, the stats taking turns", async () => {
  const app = await boot(away(flying()));
  const d = lastDraw(app.bar);
  assert.deepEqual([byId(d, "orig").text, byId(d, "orig").x, byId(d, "dest").text, byId(d, "dest").x], ["SEA", 0, "SFO", 52]);
  const track = byId(d, "track"), craft = byId(d, "craft");
  assert.deepEqual([track.type, track.x, track.y, track.z_index], ["xpmbitmap", 20, 3, 1]);
  const row = track.data.split("\n").at(-1);
  assert.equal(row.length, 29, "from 3 px after SEA to 3 px before SFO");
  assert.deepEqual([craft.type, craft.x, craft.y, craft.z_index], ["xpmbitmap", 30, 1, 2], "half way: 20 + 10");
  assert.match(row, /^f{14}(r\.|\.r)/, "flown up to the craft's middle, dotted after");
  assert.equal(byId(d, "line1"), undefined);
  assert.deepEqual(await line2s(app, T0, 7),
    ["IN FLIGHT", "35,000 FT", "512 MPH", "737-800", "339 MI TO GO", "LANDS " + clockAt(T0 + 3300), "IN FLIGHT"]);
  assert.equal(byId(lastDraw(app.bar), "line2").width, 72);
  app.bar.files["flight.json"] = flying({ t: T0 + 40, pct: 100, togo: 0 });
  await at(app, T0 + 60);
  assert.equal(byId(lastDraw(app.bar), "craft").x, 40, "at the end of the line: 20 + 29 - 9");
  assert.ok(!texts(lastDraw(app.bar)).some((t) => t.includes("TO GO")), "nothing left to go: no stat");
});

test("taxiing out, the route screen shows, without altitude or speed", async () => {
  const app = await boot(away(flying({ st: "departed", af: null, pct: 0, alt: null, mph: null })));
  assert.equal(byId(lastDraw(app.bar), "craft").x, 20);
  const seen = await line2s(app, T0, 6);
  assert.ok(!seen.some((t) => / FT$| MPH$/.test(t)), seen.join(", "));
});

test("landed: the time and baggage claim for an hour, then the idle screen", async () => {
  const app = await boot(away(flightFile({ st: "landed", so: T0 - 9000, af: T0 - 8400, an: T0 - 600, sn: T0 - 900, bag: "4", agate: "B7" })));
  let d = lastDraw(app.bar);
  assert.equal(byId(d, "line1").text, "LANDED");
  assert.deepEqual(await line2s(app, T0, 3), ["AT " + clockAt(T0 - 600), "BAGS 4", "GATE B7"]);
  await at(app, T0 + 3000);
  assert.equal(byId(lastDraw(app.bar), "line1").text, "LANDED", "59 minutes on");
  await at(app, T0 + 3005);
  assert.equal(byId(lastDraw(app.bar), "line1").text, "READY ROOM", "an hour and 5 s after landing");
});

test("cancelled and diverted: the theme's alert colours", async () => {
  for (const [st, words] of [["cancelled", "CANCELED"], ["diverted", "DIVERTED"]]) {
    const { bar } = await boot(away(flightFile({ st })));
    const d = lastDraw(bar);
    assert.deepEqual([byId(d, "line1").text, byId(d, "line1").color], [words, "#FF2E2EFF"], st);
    assert.deepEqual([byId(d, "line2").text, byId(d, "line2").color], ["SEA-SFO", "#F4F4F4FF"], st);
  }
  const look = Object.assign({}, TNG_LOOK, { colors: Object.assign({}, TNG_LOOK.colors, { alert1: "#00FF00FF" }) });
  const { bar } = await boot(away(flightFile({ st: "cancelled" }), { "state.json": withLook(look) }));
  assert.deepEqual([byId(lastDraw(bar), "line1").text, byId(lastDraw(bar), "line1").color], ["SCRUBBED", "#00FF00FF"]);
});

test("stale data stays up with a small mark; data over 6 hours old isn't shown", async () => {
  for (const f of [flightFile({ t: T0 - 901 }), flightFile({ stale: true }), flying({ t: T0 - 3600 })]) {
    const { bar } = await boot(away(f));
    const mark = byId(lastDraw(bar), "stale");
    assert.ok(mark, JSON.stringify(f).slice(0, 40));
    assert.deepEqual([mark.type, mark.x, mark.y], ["xpmbitmap", 70, 0]);
    assert.ok(mark.data.includes("s c #FFCC66"));
  }
  let app = await boot(away(flightFile({ t: T0 - 900 })));
  assert.equal(byId(lastDraw(app.bar), "stale"), undefined, "15 minutes is still fresh");
  app = await boot(away(flying({ t: T0 - 6 * 3600 - 1 })));
  assert.equal(byId(lastDraw(app.bar), "line1").text, "READY ROOM");
});

test("the window: from 3 hours before departure to an hour after landing", async () => {
  const { ctx } = await boot({});
  const f = flightFile({ t: DEP - 4 * 3600 });
  assert.equal(ctx.liveFlight(f, DEP - 3 * 3600 - 1), null);
  assert.ok(ctx.liveFlight(f, DEP - 3 * 3600));
  assert.ok(ctx.liveFlight(Object.assign({}, f, { t: DEP }), DEP + 7200 + 3600), "an hour after it's due");
  assert.equal(ctx.liveFlight(Object.assign({}, f, { t: DEP }), DEP + 7200 + 3601), null);
  const late = Object.assign({}, f, { t: DEP + 9000, en: DEP + 9000, an: DEP + 9300 });
  assert.ok(ctx.liveFlight(late, DEP + 9300 + 3600), "a late landing moves the end");
  assert.equal(ctx.liveFlight(late, DEP + 9300 + 3601), null);
  // On the bar: idle until the window opens, then the flight with no new read needed.
  const app = await boot(away(flightFile({ so: T0 + 3 * 3600 + 5, eo: T0 + 3 * 3600 + 5 })));
  assert.equal(byId(lastDraw(app.bar), "line1").text, "READY ROOM");
  await at(app, T0 + 5);
  assert.equal(byId(lastDraw(app.bar), "line1").text, "DEP " + clockAt(T0 + 3 * 3600 + 5));
});

test("home, or the Mac on: no live flight, and flight.json isn't read", async () => {
  let app = await boot(away(flying(), { "ha.json": homeFile(true) }));
  assert.equal(byId(lastDraw(app.bar), "line1").text, "READY ROOM", "home: the idle screen");
  app = await boot(away(flying(), { "state.json": offline({ hb: T0 - 30 }) }));
  assert.equal(byId(lastDraw(app.bar), "line1").text, "READY ROOM", "Mac on: the stand-in");
  for (let s = 5; s <= 120; s += 5) await at(app, T0 + s);
  assert.ok(!app.bar.calls.some((c) => c.query.path === "/ext/data/flight.json"));
  app = await boot(away(flying(), { "ha.json": homeFile(true), "state.json": offline({ meetings: [meeting(T0 - 60, T0 + 600)] }) }));
  assert.equal(byId(lastDraw(app.bar), "line1").text, "IN MEETING", "home with a meeting: as before");
});

test("leaving home: the flight shows within a read; coming home: the meetings again", async () => {
  const files = away(flying(), { "ha.json": homeFile(true) });
  const app = await boot(files);
  files["ha.json"] = homeFile(false, T0 + 25);
  await at(app, T0 + 30);
  assert.equal(byId(lastDraw(app.bar), "orig").text, "SEA");
  files["ha.json"] = homeFile(true, T0 + 55);
  await at(app, T0 + 60);
  assert.equal(byId(lastDraw(app.bar), "line1").text, "READY ROOM");
  assert.ok(lastDraw(app.bar).body.elements.some((e) => e.id === "track" && e.display_until === "1"), "the route goes");
});

test("a flight.json that doesn't check out is ignored, and a later bad one keeps the last good", async () => {
  for (const bad of [{ v: 2 }, flightFile({ v: 2 }), flightFile({ st: 3 }), flightFile({ t: "x" }),
    flightFile({ so: null, sf: null, eo: null, ef: null }), "not json"]) {
    const { bar } = await boot(away(bad));
    assert.equal(byId(lastDraw(bar), "line1").text, "READY ROOM", JSON.stringify(bad).slice(0, 40));
  }
  const app = await boot(away(flying()));
  app.bar.files["flight.json"] = "{";
  await at(app, T0 + 30);
  assert.equal(byId(lastDraw(app.bar), "orig").text, "SEA");
  delete app.bar.files["flight.json"];
  await at(app, T0 + 60);
  assert.equal(byId(lastDraw(app.bar), "orig").text, "SEA", "a missing file too");
  assert.deepEqual(app.bar.logs.filter((l) => !/flight\.json/.test(l)), []);
});

test("with a theme: its flight words and art, its craft along the route, its landed words", async () => {
  let app = await boot(away(flightFile(), { "state.json": withLook(TNG_LOOK) }));
  let d = lastDraw(app.bar);
  assert.deepEqual([byId(d, "line1").text, byId(d, "icon").path], ["SHUTTLE", "look-a/flight.png"]);
  assert.equal(byId(d, "line1").x, TNG_LOOK.screens.flight.x);
  await at(app, T0 + 10);
  assert.equal(byId(lastDraw(app.bar), "line1").text, "DEP " + clockAt(DEP));
  app = await boot(away(flying(), { "state.json": withLook(TNG_LOOK) }));
  d = lastDraw(app.bar);
  const live = TNG_LOOK.screens.live;
  assert.deepEqual([byId(d, "craft").type, byId(d, "craft").path], ["image", "look-a/craft.png"]);
  assert.equal(byId(d, "craft").x, 20 + Math.round(0.5 * (29 - live.cw)));
  assert.equal(byId(d, "craft").y, 3 - Math.floor(live.ch / 2));
  assert.equal(byId(d, "line2").text, TNG_LOOK.screens.inFlight.words[0], "the theme's in-flight words first");
  assert.equal(byId(d, "orig").color, TNG_LOOK.colors.next);
  app = await boot(away(flightFile({ st: "arrived", an: T0 - 600, ai: T0 - 300 }), { "state.json": withLook(TNG_LOOK) }));
  assert.equal(byId(lastDraw(app.bar), "line1").text, live.landed[0]);
  const broken = Object.assign({}, TNG_LOOK, { screens: Object.assign({}, TNG_LOOK.screens, { live: { craft: "../x.png" } }) });
  app = await boot(away(flying(), { "state.json": withLook(broken) }));
  assert.equal(byId(lastDraw(app.bar), "craft").type, "xpmbitmap", "a live screen that doesn't check out: the plain craft");
  assert.equal(byId(lastDraw(app.bar), "line2").text, TNG_LOOK.screens.inFlight.words[0], "the rest of the look stays");
});

test("if the bar refuses the pixel art, the flight's words still go up", async () => {
  const app = await boot(away(flying({ stale: true })),
    (call) => (visible(call).some((e) => e.type === "xpmbitmap") ? 400 : 200));
  await at(app, T0 + 5);
  assert.deepEqual(visible(lastDraw(app.bar)).map((e) => e.id), ["orig", "dest", "line2"]);
});

test("a flight from 3 hours out to an hour after landing: one request at a time, ASCII only, no warnings", async () => {
  const files = away(flightFile({ so: T0 + 3 * 3600, eo: T0 + 3 * 3600, t: T0 }));
  const app = await boot(files);
  const leave = T0 + 3 * 3600, land = leave + 3600;
  const kinds = new Set();
  for (let s = 5; s <= 5 * 3600 + 60; s += 5) {
    const t = T0 + s;
    if (s % 300 === 0) {   // Home Assistant writes every 5 minutes (made-up progress)
      const f = t < leave ? flightFile({ so: leave, eo: leave, t }) : t < land
        ? flying({ so: leave, eo: leave, ao: leave, af: leave + 600, sn: land, en: land, t, pct: Math.round((t - leave) / 36) })
        : flightFile({ st: "arrived", so: leave, af: leave + 600, an: land, ai: land + 300, sn: land, t, bag: "7" });
      files["flight.json"] = f;
    }
    await at(app, t);
    const d = lastDraw(app.bar);
    kinds.add(byId(d, "orig") ? "air" : byId(d, "line1") && byId(d, "line1").text);
  }
  assert.equal(app.bar.maxInFlight, 1);
  assert.equal(app.bar.unread, 0);
  assert.deepEqual(app.bar.logs, []);
  for (const d of draws(app.bar)) {
    for (const t of texts(d)) assert.match(t, /^[\x20-\x7E]+$/);
    assert.ok(d.body.elements.length <= 20, "far under the bar's 100");
  }
  assert.ok(kinds.has("air") && kinds.has("LANDED") && kinds.has("READY ROOM"), [...kinds].join(", "));
  assert.ok(draws(app.bar).length <= (5 * 3600) / 5 + 60, "at most a draw a tick: " + draws(app.bar).length);
});

// ---- The Uber ride screen: uber.json from Home Assistant (a made-up ride) ----

const uberFile = (extra) => Object.assign({ v: 1, t: T0 - 30, stale: false, active: true,
  state: "DRIVER_ASSIGNED", status: "DRIVER_ASSIGNED", headline: "Your driver is on the way",
  detail: "Heading to pickup", driver: "Sam Lee", car: "White Toyota Prius", plate: "ABC123", pin: "1234",
  pickup: "4 min", arrival: T0 + 1200, fare: "$24.50", lat: 37.618, lon: -122.375,
  home_lat: 37.7749, home_lon: -122.4194, stops: [] }, extra);
const withUber = (uber, extra) => away(flightFile({ st: "arrived", an: T0 - 600, ai: T0 - 300,
  sn: T0 - 900, si: T0 - 900 }), Object.assign({ "uber.json": uber }, extra));

test("away with an active Uber ride: it takes the screen over the landed flight", async () => {
  const app = await boot(withUber(uberFile()));
  const d = lastDraw(app.bar);
  assert.equal(byId(d, "line1").text, "PICKUP 4 MIN");
  assert.ok(byId(d, "icon").data.includes("x c #292929"), "the car badge");
  assert.ok(app.bar.calls.some((c) => c.query.path === "/ext/data/uber.json"));
  const seen = await line2s(app, T0, 10);
  assert.deepEqual(seen.slice(0, 7),
    ["UBER RIDE", "YOUR DRIVER IS ON THE WAY", "HEADING TO PICKUP", "DRIVER SAM LEE",
      "WHITE TOYOTA PRIUS ABC123", "PICKUP 4 MIN", "HOME " + clockAt(T0 + 1200)]);
  assert.match(seen[7], /^CAR \d+(\.\d+)? MI TO HOME$/);
  assert.deepEqual(seen.slice(8), ["PIN 1234", "$24.50"]);
});

test("the Uber screen uses the theme's own ride art, words and colours", async () => {
  const app = await boot(withUber(uberFile(), { "state.json": withLook(TNG_LOOK) }));
  const d = lastDraw(app.bar);
  assert.equal(byId(d, "line1").text, "TRANSPORT 4 MIN");
  assert.equal(byId(d, "line1").color, TNG_LOOK.colors.next);
  assert.equal(byId(d, "icon").path, "look-a/uber.png");
  assert.deepEqual([byId(d, "line1").x, byId(d, "line2").x], [TNG_LOOK.screens.uber.x, TNG_LOOK.screens.uber.x]);
  assert.deepEqual([byId(d, "line1").width, byId(d, "line2").width], [72 - TNG_LOOK.screens.uber.x, 72 - TNG_LOOK.screens.uber.x],
    "the same full text width as the theme's other screens");
  assert.equal(byId(d, "line2").text, "BEAMING");
});

// A narrow ride icon moves the words to 2 px from its edge, like the other theme screens.
test("the Uber screen's words clear a narrow ride icon", async () => {
  const uber = Object.assign({}, TNG_LOOK.screens.uber, { icon: "uber.png", x: 11 });
  const look = Object.assign({}, TNG_LOOK, { screens: Object.assign({}, TNG_LOOK.screens, { uber }) });
  const app = await boot(withUber(uberFile(), { "state.json": withLook(look) }));
  const d = lastDraw(app.bar);
  assert.equal(byId(d, "icon").path, "look-a/uber.png");
  assert.deepEqual([byId(d, "line1").x, byId(d, "line2").x], [11, 11]);
  assert.deepEqual([byId(d, "line1").width, byId(d, "line2").width], [61, 61]);
});

test("an old look without an Uber screen keeps the plain ride words and car badge", async () => {
  const screens = Object.assign({}, TNG_LOOK.screens);
  delete screens.uber;
  const look = Object.assign({}, TNG_LOOK, { screens });
  const app = await boot(withUber(uberFile(), { "state.json": withLook(look) }));
  const d = lastDraw(app.bar);
  assert.equal(byId(d, "line1").text, "PICKUP 4 MIN");
  assert.ok(byId(d, "icon").data.includes("x c #292929"), "the car badge, not the meeting badge");
});

test("once the driver is on the way, line 1 is the arrival home", async () => {
  const app = await boot(withUber(uberFile({ pickup: null, headline: "On the way home" })));
  assert.equal(byId(lastDraw(app.bar), "line1").text, "HOME " + clockAt(T0 + 1200));
});

test("stale Uber data stays with a mark; inactive, old and broken data give the flight back", async () => {
  let app = await boot(withUber(uberFile({ t: T0 - 901 })));
  assert.ok(byId(lastDraw(app.bar), "stale"), "the stale mark");
  for (const u of [uberFile({ active: false }), uberFile({ t: T0 - 1801 }), { v: 2 }, "not json"]) {
    app = await boot(withUber(u));
    assert.equal(byId(lastDraw(app.bar), "line1").text, "LANDED");
  }
});

test("a broken or missing uber.json keeps the last good ride", async () => {
  const app = await boot(withUber(uberFile()));
  app.bar.files["uber.json"] = "{";
  await at(app, T0 + 15);
  assert.equal(byId(lastDraw(app.bar), "line1").text, "PICKUP 4 MIN");
  delete app.bar.files["uber.json"];
  await at(app, T0 + 30);
  assert.equal(byId(lastDraw(app.bar), "line1").text, "PICKUP 4 MIN");
});

test("home, or the Mac on: no Uber ride, and uber.json isn't read", async () => {
  let app = await boot(withUber(uberFile(), { "ha.json": homeFile(true) }));
  assert.ok(!app.bar.calls.some((c) => c.query.path === "/ext/data/uber.json"));
  app = await boot(withUber(uberFile(), { "state.json": offline({ hb: T0 - 30 }) }));
  assert.ok(!app.bar.calls.some((c) => c.query.path === "/ext/data/uber.json"));
});

test("Uber distances are miles, and missing coordinates are -1", async () => {
  const app = await boot(withUber(uberFile()));
  const miles = app.ctx.milesBetween(0, 0, 0, 1);
  assert.ok(miles > 68 && miles < 70, String(miles));
  assert.equal(app.ctx.milesBetween(0, 0, 0, "x"), -1);
});

// The bar's JerryScript leaves out ECMAScript's optional Annex B methods: calling one throws
// "TypeError: Expected a function" on the device only (Node has them), which stopped every tick.
test("uses no Annex B string methods, which the bar's engine lacks", () => {
  const banned = /\.(substr|anchor|big|blink|bold|fixed|fontcolor|fontsize|italics|link|small|strike|sub|sup|trimLeft|trimRight)\(/g;
  const code = SOURCE.replace(/\/\/[^\n]*/g, "");
  assert.deepEqual(code.match(banned) || [], []);
  assert.ok(!/\bescape\(|\bunescape\(|__proto__|\.getYear\(|\.setYear\(|\.toGMTString\(/.test(code));
});

test("the manifest fits the firmware's rules", () => {
  const raw = fs.readFileSync(path.join(DIR, "appmeta/manifest.json"));
  assert.ok(raw.length <= 512, "manifest is at most 512 bytes");
  const m = JSON.parse(raw);
  assert.equal(m.id, path.basename(DIR));
  assert.match(m.id, /^[a-z0-9_.]{1,32}$/);
  assert.equal(m.api_version, "27.16.0");
  assert.equal(m.format_version, 1);
  assert.match(m.version, /^\d+\.\d+\.\d+$/);
});

(async () => {
  let failed = 0;
  for (const [name, fn] of tests) {
    try { await fn(); console.log("ok   " + name); }
    catch (e) { failed++; console.log("FAIL " + name + "\n     " + (e && e.stack || e)); }
  }
  console.log(`${tests.length - failed}/${tests.length} passed`);
  process.exit(failed ? 1 : 0);
})();
