#!/usr/bin/env python3
"""Tests for home-assistant-flight.yaml without Home Assistant: `python3 OnAirApp/BarApp/test-flight-ha.py`.

Loads the package with PyYAML (each `!secret name` becomes "<secret:name>"), then runs its
automation and script minute by minute through a small stand-in for Home Assistant's script
engine: Jinja2's sandbox with Home Assistant's template functions, native types for rendered
results (literal_eval, as Home Assistant does), a TripIt calendar and a fake AeroAPI answering
from fixtures/aeroapi (a made-up flight, ZZ12 in TripIt and ZZ1012 to FlightAware, SEA to SFO).
Needs PyYAML and Jinja2.
"""
import ast
import copy
import datetime as dt
import json
import logging
import os
import re
import sys
import traceback

import jinja2
import jinja2.sandbox
import yaml

HERE = os.path.dirname(os.path.abspath(__file__))
PACKAGE = os.path.join(HERE, "home-assistant-flight.yaml")
FIXTURES = os.path.join(HERE, "fixtures", "aeroapi")
UTC = dt.timezone.utc
PST = dt.timezone(dt.timedelta(hours=-8))


def iso(t):
    return dt.datetime.fromtimestamp(t, UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def ts(s):
    return int(dt.datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp())


def fixture(name):
    with open(os.path.join(FIXTURES, name)) as f:
        return json.load(f)


# ---- The package, as Home Assistant's YAML loader reads it ----

class Loader(yaml.SafeLoader):
    pass


Loader.add_constructor("!secret", lambda loader, node: "<secret:%s>" % loader.construct_scalar(node))


def load_package():
    with open(PACKAGE) as f:
        return yaml.load(f, Loader=Loader)


# ---- Home Assistant's templates, close enough ----

class HA:
    """The clock, the states, the bar and the AeroAPI calls of one run of tests."""

    def __init__(self, aero):
        self.now = 0
        self.aero = aero            # path -> (status, content), or raises
        self.states = {}            # entity_id -> {"state", "attributes"}
        self.calls = []             # (now, path) for every AeroAPI call
        self.writes = []            # (now, headers, url, body) for every bar write
        self.calendar = []          # TripIt events
        self.warnings = []
        log = logging.getLogger("template")
        log.handlers = []
        log.propagate = False
        ha = self

        class Catch(logging.Handler):
            def emit(self, record):
                ha.warnings.append(record.getMessage())
        log.addHandler(Catch())
        undefined = jinja2.make_logging_undefined(log, jinja2.Undefined)
        env = jinja2.sandbox.ImmutableSandboxedEnvironment(undefined=undefined,
                                                           extensions=["jinja2.ext.loopcontrols", "jinja2.ext.do"])
        env.globals.update(now=lambda: dt.datetime.fromtimestamp(self.now, PST), timedelta=dt.timedelta,
                           as_timestamp=as_timestamp, state_attr=self.state_attr)
        env.filters.update(as_timestamp=as_timestamp, regex_findall=regex_findall, timestamp_custom=timestamp_custom,
                           to_json=to_json, round=forgiving_round)
        self.env = env

    def state_attr(self, entity, attr):
        s = self.states.get(entity)
        return None if s is None else s["attributes"].get(attr)

    def render(self, value, variables):
        """render_complex: templates in strings, recursively, with native results."""
        if isinstance(value, dict):
            return {k: self.render(v, variables) for k, v in value.items()}
        if isinstance(value, list):
            return [self.render(v, variables) for v in value]
        if not isinstance(value, str) or ("{{" not in value and "{%" not in value):
            return value
        return parse_result(self.env.from_string(value).render(**variables))

    def text(self, template, variables):   # parse_result=False, as rest_command renders
        return self.env.from_string(template).render(**variables)


def as_timestamp(value, default=None):
    try:
        if isinstance(value, dt.datetime):
            return value.timestamp()
        return dt.datetime.fromisoformat(str(value).replace("Z", "+00:00")).timestamp()
    except (ValueError, TypeError):
        if default is None:
            raise
        return default


def regex_findall(value, find="", ignorecase=False):
    return re.findall(find, value, re.IGNORECASE if ignorecase else 0)


def timestamp_custom(value, fmt="%Y-%m-%d %H:%M:%S", local=True, default=None):
    return dt.datetime.fromtimestamp(float(value), PST if local else UTC).strftime(fmt)


def to_json(value, ensure_ascii=False, pretty_print=False, sort_keys=False):
    return json.dumps(value, ensure_ascii=ensure_ascii, indent=2 if pretty_print else None, sort_keys=sort_keys)


def forgiving_round(value, precision=0, method="common", default=None):
    value = round(float(value), precision)
    return int(value) if precision == 0 else value


NUMERIC = re.compile(r"^(-|\+)?\d+(\.\d+)?$")


def parse_result(text):
    """Home Assistant's Template._parse_result."""
    try:
        result = ast.literal_eval(text)
        if not isinstance(result, (str, complex)) and (
                not isinstance(result, (int, float)) or isinstance(result, bool) or NUMERIC.match(text) is not None):
            return result
    except (ValueError, TypeError, SyntaxError, MemoryError):
        pass
    return text


# ---- A small script engine for the actions this package uses ----

class Engine:
    def __init__(self, ha, package):
        self.ha = ha
        self.pkg = package
        self.rest = package["rest_command"]

    def condition(self, cond, v):
        if isinstance(cond, list):
            return all(self.condition(c, v) for c in cond)
        assert cond["condition"] == "template", cond
        result = self.ha.render(cond["value_template"], v)
        return result is True or str(result).lower() == "true"

    def run(self, actions, v):
        """Runs a sequence. Variables set in it stay in `v` (one flat scope is enough here: every
        variable is set before the nested block that reads it)."""
        for a in actions:
            if "variables" in a:
                for k, t in a["variables"].items():
                    v[k] = self.ha.render(t, v)
            elif "condition" in a:
                if not self.condition(a, v):
                    return False
            elif "choose" in a:
                for option in a["choose"]:
                    if self.condition(option["conditions"], v):
                        self.run(option["sequence"], dict(v))
                        break
            elif "if" in a:
                if self.condition(a["if"], v):
                    self.run(a["then"], dict(v))
            elif "event" in a:
                self.fire(a["event"], self.ha.render(a.get("event_data", {}), v))
            elif "action" in a:
                self.call(a, v)
            else:
                raise AssertionError("unknown action %r" % a)
        return True

    def call(self, a, v):
        data = self.ha.render(a.get("data", {}), v)
        name = a["action"]
        try:
            if name == "calendar.get_events":
                entity = self.ha.render(a["target"]["entity_id"], v)
                start = as_timestamp(data["start_date_time"])
                end = start + data["duration"]["hours"] * 3600
                events = [e for e in self.ha.calendar if as_timestamp(e["end"]) > start and as_timestamp(e["start"]) < end]
                result = {entity: {"events": events}}
            elif name == "rest_command.onair_aeroapi":
                cmd = self.rest["onair_aeroapi"]
                assert cmd["headers"]["x-apikey"] == "<secret:aeroapi_key>"
                url = self.ha.text(cmd["url"], data)
                path = url.split("/aeroapi/", 1)[1]
                assert " " not in url, url
                self.ha.calls.append((self.ha.now, path))
                status, content = self.ha.aero(path, self.ha.now)
                result = {"status": status, "content": content, "headers": {}}
            elif name == "rest_command.onair_flight_write":
                cmd = self.rest["onair_flight_write"]
                body = self.ha.text(cmd["payload"], data)
                self.ha.writes.append((self.ha.now, cmd["headers"], cmd["url"], body))
                result = {"status": 200, "content": {"result": "OK"}, "headers": {}}
            elif name == "script.onair_flight_publish":
                script = self.pkg["script"]["onair_flight_publish"]
                sv = dict(data)
                for k, t in script.get("variables", {}).items():
                    sv[k] = self.ha.render(t, sv)
                self.run(script["sequence"], sv)
                result = None
            else:
                raise AssertionError("unknown action " + name)
        except ConnectionError:
            if not a.get("continue_on_error"):
                raise
            return
        if "response_variable" in a:
            v[a["response_variable"]] = result

    def fire(self, event_type, data):
        for block in self.pkg["template"]:
            if any(t["trigger"] == "event" and t["event_type"] == event_type for t in block["triggers"]):
                for s in block["sensor"]:
                    tv = {"trigger": {"event": {"data": data}}}
                    entity = "sensor." + re.sub(r"[^a-z0-9]+", "_", s["name"].lower()).strip("_")
                    self.ha.states[entity] = {"state": self.ha.render(s["state"], tv),
                                              "attributes": {k: self.ha.render(t, tv) for k, t in s["attributes"].items()}}

    def tick(self):
        auto = next(a for a in self.pkg["automation"] if a["id"] == "onair_home_flight")
        assert auto["triggers"] == [{"trigger": "time_pattern", "minutes": "/1"}]
        v = {k: self.ha.render(t, {}) for k, t in auto["variables"].items()}
        self.run(auto["actions"], v)
        return v


# ---- The made-up flight ----

DEP = ts("2027-01-15T18:00:00Z")    # FlightAware's scheduled gate departure
TRIP_START = DEP + 300              # TripIt says 10:05 local, 5 minutes off
TRIP_END = ts("2027-01-15T20:15:00Z")
FID = "ZZZ1012-1799990000-airline-0001p"


def event(summary, start, end, description="", location=""):
    fmt = lambda t: dt.datetime.fromtimestamp(t, PST).isoformat()
    return {"summary": summary, "start": fmt(start), "end": fmt(end), "description": description, "location": location}


def calendar():
    return [
        {"summary": "San Francisco, CA, January 2027", "start": "2027-01-15", "end": "2027-01-18", "description": "", "location": ""},
        event("Dinner at a made-up place", DEP + 20000, DEP + 23600, "[Restaurant]"),
        event("Q4 planning SEA-SFO", DEP - 7200, DEP - 3600),
        event("ZZ12 SEA to SFO", TRIP_START, TRIP_END, "[Flight] SEA to SFO / Made-up Air 12, Terminal N, Gate N12"),
    ]


class Timeline:
    """FlightAware's answers about ZZ1012 over the day, from the fixtures."""
    OUT, OFF, ON, IN = DEP + 1200, DEP + 2700, DEP + 8400, DEP + 8880

    def __init__(self):
        self.base = fixture("flight.json")["flights"][0]
        self.position = fixture("position.json")
        self.fail_from = None   # the first minute at or after this, AeroAPI fails (once)
        self.failed_at = None

    def flight(self, now):
        f = copy.deepcopy(self.base)
        if now >= DEP - 3600:   # a 20-minute delay is posted an hour out
            f.update({"estimated_out": iso(DEP + 1200), "estimated_off": iso(DEP + 2100), "departure_delay": 1200,
                      "estimated_on": iso(DEP + 7500 + 1200), "estimated_in": iso(DEP + 7500 + 1800), "status": "Delayed"})
        if now >= self.OUT:
            f.update({"actual_out": iso(self.OUT), "status": "Taxiing / Delayed"})
        if now >= self.OFF:
            span = self.ON - self.OFF
            f.update({"actual_off": iso(self.OFF), "estimated_on": iso(self.ON), "status": "En Route / Delayed",
                      "progress_percent": min(99, int(100 * (now - self.OFF) / span)), "arrival_delay": 1500})
        if now >= self.ON:
            f.update({"actual_on": iso(self.ON), "progress_percent": 100, "status": "Landed / Taxiing"})
        if now >= self.IN:
            f.update({"actual_in": iso(self.IN), "gate_destination": "B7", "baggage_claim": "5", "status": "Arrived / Gate Arrival"})
        return f

    def __call__(self, path, now):
        if self.fail_from is not None and now >= self.fail_from and self.failed_at in (None, now):
            self.failed_at = now
            if "position" in path:
                return 500, {"title": "Internal error"}
            raise ConnectionError("timeout")
        if path.startswith("flights/ZZ12?"):
            return 200, fixture("flights-none.json")
        if path.startswith("airports/SEA/flights/scheduled_departures?airline=ZZ&"):
            q = dict(kv.split("=", 1) for kv in path.split("?", 1)[1].split("&"))
            assert ts(q["start"]) <= DEP <= ts(q["end"]), q
            return 200, fixture("scheduled-departures.json")
        if path == "flights/" + FID:
            return 200, {"flights": [self.flight(now)], "links": None, "num_pages": 1}
        if path == "flights/%s/position" % FID:
            p = copy.deepcopy(self.position)
            p["last_position"]["timestamp"] = iso(now - 30)
            return 200, p
        return 404, {"title": "Not found", "detail": path}


def day(ha, engine, start, end):
    for t in range(start, end, 60):
        ha.now = t
        engine.tick()


def flights(ha):
    return [(t, json.loads(body)) for t, _, _, body in ha.writes]


def last_before(ha, t):
    return [f for at, f in flights(ha) if at <= t][-1]


# ---- Tests ----

tests = []


def test(fn):
    tests.append(fn)
    return fn


@test
def the_package_loads_and_keeps_its_secrets():
    pkg = load_package()
    assert set(pkg) == {"rest_command", "template", "script", "automation"}, set(pkg)
    rest = pkg["rest_command"]
    assert rest["onair_aeroapi"]["headers"]["x-apikey"] == "<secret:aeroapi_key>"
    assert rest["onair_flight_write"]["url"] == "<secret:busybar_flight_url>"
    assert rest["onair_flight_write"]["headers"]["X-API-Token"] == "<secret:busybar_key>"
    raw = open(PACKAGE).read()
    assert raw.isascii()
    assert "tripit.com" not in raw.lower(), "the feed URL is a secret"
    assert re.search(r"\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b", raw) is None, "no addresses"
    assert re.search(r"https?://(?!aeroapi\.flightaware\.com|www\.flightaware\.com|BAR_ADDRESS)", raw) is None


@test
def tripit_is_fetched_every_15_minutes_and_nothing_else():
    pkg = load_package()
    autos = {a["id"]: a for a in pkg["automation"]}
    assert set(autos) == {"onair_home_flight_feed", "onair_home_flight"}, set(autos)
    feed, flight = autos["onair_home_flight_feed"], autos["onair_home_flight"]
    assert feed["triggers"] == [{"trigger": "time_pattern", "minutes": "/15"}], feed["triggers"]
    assert feed["actions"] == [{"action": "homeassistant.update_entity",
                                "target": {"entity_id": flight["variables"]["calendar"]},
                                "continue_on_error": True}], feed["actions"]


@test
def a_whole_flight():
    pkg = load_package()
    tl = Timeline()
    ha = HA(tl)
    ha.calendar = calendar()
    eng = Engine(ha, pkg)
    window_open = TRIP_START - 3 * 3600
    tl.fail_from = DEP + 3600                       # one poll in the air fails outright
    start, end = window_open - 600, tl.IN + 2 * 3600
    day(ha, eng, start, end)
    assert ha.warnings == [], ha.warnings[:5]

    # Nothing before the window; then TripIt's number, then the airport's schedule, then the id.
    first = ha.calls[0]
    assert first[0] == window_open + (60 - window_open % 60) % 60, (first, window_open)
    assert first[1] == "flights/ZZ12?max_pages=1", first
    assert ha.calls[1][1].startswith("airports/SEA/flights/scheduled_departures?airline=ZZ&start="), ha.calls[1]
    assert ha.calls[1][0] == first[0] + 60
    assert all(p.startswith("flights/" + FID) for _, p in ha.calls[2:]), ha.calls[2:4]

    # Polls: 5 minutes apart on the ground, 3 in the air (with the position), 15 at the gate.
    polls = [t for t, p in ha.calls if p == "flights/" + FID]
    gaps = [b - a for a, b in zip(polls, polls[1:])]
    before = [g for a, g in zip(polls, gaps) if a < tl.OFF - 300]
    air = [g for a, g in zip(polls, gaps) if tl.OFF + 600 <= a < tl.ON - 300]
    done = [g for a, g in zip(polls, gaps) if a > tl.IN + 300]
    assert set(before) == {300}, before
    assert set(air) == {180}, air
    assert set(done) == {900}, done
    positions = [t for t, p in ha.calls if p.endswith("/position")]
    assert positions and all(tl.OFF <= t <= tl.ON + 180 for t in positions), positions
    assert max(t for t, _ in ha.calls) <= tl.IN + 3600, "nothing after the hour at the gate"
    assert max(t for t, _ in ha.calls) > tl.IN + 3600 - 900, "but polls until then"

    # flight.json at each phase. The first comes from the airport's schedule, which pads the type.
    f = flights(ha)[0][1]
    assert (f["type"], f["tname"], f["id"]) == ("E145", "EMBRAER 145", "ZZ1012"), f
    f = last_before(ha, DEP - 7200)
    assert (f["st"], f["id"], f["route"], f["gate"], f["tname"], f["dly"]) == ("scheduled", "ZZ1012", "SEA-SFO", "N12", "EMBRAER 145", 0), f
    assert f["so"] == DEP and f["v"] == 1 and f["stale"] is False and f["t"] <= DEP - 7200
    f = last_before(ha, DEP)
    assert (f["st"], f["dly"], f["eo"]) == ("delayed", 20, DEP + 1200), f
    f = last_before(ha, tl.OFF - 60)
    assert f["st"] == "departed" and f["alt"] is None, f
    f = last_before(ha, tl.OFF + 3000)
    assert f["st"] == "en_route" and f["alt"] == 37000 and f["mph"] == 512 and f["hdg"] == 182, f
    assert 0 < f["pct"] < 100 and f["flown"] + f["togo"] == 679 and f["en"] == tl.ON, f
    f = last_before(ha, tl.ON + 200)
    assert f["st"] == "landed" and f["an"] == tl.ON and f["alt"] is None, f
    f = last_before(ha, tl.IN + 600)
    assert (f["st"], f["bag"], f["agate"], f["ai"]) == ("arrived", "5", "B7", tl.IN), f

    # The failed poll: the last good data again, marked stale, with its own time.
    stale = [(t, f) for t, f in flights(ha) if f["stale"]]
    assert tl.failed_at is not None and [t for t, _ in stale] == [tl.failed_at], ([t for t, _ in stale], tl.failed_at)
    good = last_before(ha, tl.failed_at - 60)
    assert stale[0][1]["t"] == good["t"] and stale[0][1]["alt"] == good["alt"] == 37000
    assert not last_before(ha, tl.failed_at + 180)["stale"], "the next poll is fresh again"

    # Every write: ASCII JSON for the bar, to the secret URL with the bar's key.
    for _, headers, url, body in ha.writes:
        assert body.isascii() and url == "<secret:busybar_flight_url>" and headers == {"X-API-Token": "<secret:busybar_key>"}
        assert len(body) < 1200, len(body)

    cost = sum(0.010 if p.endswith("/position") else 0.005 for _, p in ha.calls)
    print("     %d AeroAPI calls (%d positions), about $%.2f; %d writes" % (len(ha.calls), len(positions), cost, len(ha.writes)))
    assert cost < 1.0, cost
    sensor = ha.states["sensor.on_air_home_flight"]
    assert sensor["state"] == "arrived" and sensor["attributes"]["memo"]["fa"] == FID


@test
def no_flight_no_calls():
    pkg = load_package()
    ha = HA(lambda path, now: (_ for _ in ()).throw(AssertionError("called " + path)))
    ha.calendar = [e for e in calendar() if not e["summary"].startswith("ZZ12")]
    day(ha, Engine(ha, pkg), DEP - 4 * 3600, DEP + 4 * 3600)
    assert ha.calls == [] and ha.writes == [] and ha.warnings == []


@test
def a_flight_found_by_its_own_number_and_one_never_found():
    pkg = load_package()
    tl = Timeline()

    def aero(path, now):
        if path.startswith("flights/ZZ12?"):   # this time FlightAware knows TripIt's number
            return 200, {"flights": [dict(tl.flight(now), ident_iata="ZZ12")], "links": None, "num_pages": 1}
        return tl(path, now)
    ha = HA(aero)
    ha.calendar = calendar()
    day(ha, Engine(ha, pkg), TRIP_START - 3 * 3600, TRIP_START - 3 * 3600 + 600)
    assert ha.calls[0][1] == "flights/ZZ12?max_pages=1" and ha.calls[1][1] == "flights/" + FID, ha.calls[:2]
    assert ha.calls[1][0] - ha.calls[0][0] == 300
    assert flights(ha)[0][1]["id"] == "ZZ12"

    # FlightAware never has it: three tries a minute apart, then again after 10 minutes. No writes.
    ha = HA(lambda path, now: (200, fixture("flights-none.json")) if path.startswith("flights/")
            else (200, {"scheduled_departures": [], "departures": [], "links": None, "num_pages": 1}))
    ha.calendar = calendar()
    day(ha, Engine(ha, pkg), TRIP_START - 3 * 3600, TRIP_START - 3 * 3600 + 20 * 60)
    kinds = [p.split("?")[0].split("/")[-1] for _, p in ha.calls]
    assert kinds[:6] == ["ZZ12", "scheduled_departures", "departures", "ZZ12", "scheduled_departures", "departures"], kinds
    assert ha.calls[3][0] - ha.calls[2][0] == 600
    assert ha.writes == [] and ha.warnings == []
    assert ha.states["sensor.on_air_home_flight"]["state"] == "finding"


@test
def the_right_flight_of_a_crowded_schedule():
    """The schedule has the same route 4 hours later and another route 20 minutes earlier."""
    pkg = load_package()
    ha = HA(Timeline())
    ha.calendar = calendar()
    day(ha, Engine(ha, pkg), TRIP_START - 3 * 3600, TRIP_START - 3 * 3600 + 180)
    memo = ha.states["sensor.on_air_home_flight"]["attributes"]["memo"]
    assert memo["fa"] == FID, memo
    # A TripIt time more than 45 minutes from every one of them matches nothing.
    ha = HA(Timeline())
    ha.calendar = [dict(e) for e in calendar()]
    late = [e for e in ha.calendar if e["summary"].startswith("ZZ12")][0]
    late["start"] = dt.datetime.fromtimestamp(DEP + 2760, PST).isoformat()
    day(ha, Engine(ha, pkg), DEP + 2760 - 3 * 3600, DEP + 2760 - 3 * 3600 + 180)
    assert ha.writes == [], flights(ha)


@test
def a_connection_follows_the_first_leg_until_it_lands():
    pkg = load_package()
    tl = Timeline()
    second_dep = tl.IN + 5400
    second = "ZZZ1034-1799990000-airline-0009p"

    f2 = dict(tl.base, ident="ZZZ1034", ident_iata="ZZ1034", fa_flight_id=second,
              origin=tl.base["destination"], destination=dict(tl.base["destination"], code_iata="LAX", code="KLAX"),
              scheduled_out=iso(second_dep), estimated_out=iso(second_dep))

    def aero(path, now):
        if path.startswith("flights/ZZ34?") or path == "flights/" + second:
            return 200, {"flights": [f2], "links": None, "num_pages": 1}
        return tl(path, now)
    ha = HA(aero)
    ha.calendar = calendar() + [event("ZZ34 SFO to LAX", second_dep, second_dep + 5400)]
    assert tl.OFF < second_dep - 3 * 3600 < tl.ON, "the second leg's window opens while the first is in the air"
    day(ha, Engine(ha, pkg), TRIP_START - 3 * 3600, second_dep)
    ids = [(t, f["id"]) for t, f in flights(ha)]
    switch = [t for t, i in ids if i == "ZZ1034"][0]
    assert all(i == "ZZ1012" for t, i in ids if t < switch)
    assert tl.IN <= switch <= tl.IN + 600, "the first leg until it's at the gate, then the next"
    assert ids[-1][1] == "ZZ1034" and flights(ha)[-1][1]["route"] == "SFO-LAX"
    assert ha.warnings == []


@test
def the_aircraft_names_match_on_air():
    swift = open(os.path.join(HERE, "..", "Sources", "OnAirCore", "AircraftTypes.swift")).read()
    names = dict(re.findall(r'"([A-Z0-9]{2,4})": "([^"]+)"', swift))
    types = load_package()["script"]["onair_flight_publish"]["variables"]["types"]
    assert types == names, set(types.items()) ^ set(names.items())


if __name__ == "__main__":
    failed = 0
    for fn in tests:
        try:
            fn()
            print("ok   " + fn.__name__.replace("_", " "))
        except Exception:
            failed += 1
            print("FAIL " + fn.__name__.replace("_", " "))
            traceback.print_exc()
    print("%d/%d passed" % (len(tests) - failed, len(tests)))
    sys.exit(1 if failed else 0)
