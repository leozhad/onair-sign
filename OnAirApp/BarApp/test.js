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
    inFlight: 0, maxInFlight: 0, unread: 0, logs: [] };
  class FakeDate extends Date { static now() { return bar.now * 1000; } }
  const ctx = {
    console: { log() {}, info() {}, warn: (m) => bar.logs.push(m), error: (m) => bar.logs.push(m) },
    setInterval: (fn, ms) => { bar.intervals.push(ms); return 1; },
    clearInterval: () => { throw new Error("clearInterval must never be called"); },
    Date: FakeDate,
    fetch(url, init) {
      assert.ok(!init || !("headers" in init) || typeof init.headers === "object", "never headers: undefined");
      bar.inFlight++;
      bar.maxInFlight = Math.max(bar.maxInFlight, bar.inFlight);
      const u = new URL(url);
      assert.equal(u.origin, "http://localhost");
      const call = { method: (init && init.method) || "GET", path: u.pathname,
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
      return new Promise((resolve) => setImmediate(() => {
        bar.inFlight--;
        bar.unread++;
        resolve({ status, text: () => { bar.unread--; return Promise.resolve(text); } });
      }));
    },
  };
  vm.createContext(ctx);
  vm.runInContext(SOURCE, ctx);   // starts its interval and runs the first tick
  await settle();
  return { ctx, bar };
}

async function settle() { for (let i = 0; i < 50; i++) await new Promise((r) => setImmediate(r)); }

async function at(app, t) { app.bar.now = t; await app.ctx.tick(); }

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

test("starts one interval and draws nothing while the Mac is on", async () => {
  const { bar } = await boot({ "state.json": offline({ hb: T0 - 30 }), "ha.json": homeFile(true) });
  assert.deepEqual(bar.intervals, [5000]);
  assert.deepEqual(bar.calls.map((c) => c.query.path), ["/ext/data/state.json", "/ext/data/ha.json"]);
  assert.equal(draws(bar).length, 0);
  assert.equal(deletes(bar).length, 0);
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
    direction: "time_left", show_hours: "when_non_zero", color: "#FFB020FF", x: 31, y: 0, align: "top_left",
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
  let app = await boot({ "state.json": offline({ hb: T0 - 180 }) });
  assert.equal(draws(app.bar).length, 0);
  app = await boot({ "state.json": offline({ hb: T0 - 181 }) });
  assert.equal(draws(app.bar).length, 1);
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

test("when the Mac comes back, the app takes its screen down once", async () => {
  const files = { "state.json": offline(), "ha.json": homeFile(false) };
  const app = await boot(files);
  files["state.json"] = offline({ hb: T0 + 10 });
  await at(app, T0 + 15);
  await at(app, T0 + 30);
  const d = deletes(app.bar);
  assert.equal(d.length, 1);
  assert.equal(d[0].query.application_name, APP);
  assert.equal(draws(app.bar).length, 1);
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
