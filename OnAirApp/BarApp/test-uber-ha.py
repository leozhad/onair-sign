"""Tests for home-assistant-uber.yaml without Home Assistant.

    python3 OnAirApp/BarApp/test-uber-ha.py

Loads the package and the made-up Uber CLI answer in fixtures/uber-status.json. Runs the tracking
automation's actions tick by tick (which branch runs, the helpers it sets, the NAS poller's
`enabled` flag) and renders the publish templates, with the same small Home Assistant stand-in the
flight package's tests use. Needs PyYAML and Jinja2.
"""
import copy
import importlib.util
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("flight_tests", os.path.join(HERE, "test-flight-ha.py"))
flight = importlib.util.module_from_spec(spec)
spec.loader.exec_module(flight)

PACKAGE = os.path.join(HERE, "home-assistant-uber.yaml")
FIXTURE = os.path.join(HERE, "fixtures", "uber-status.json")
T0 = 1800000000   # the fixture's 2027-01-15 08:00 UTC


def load_package():
    with open(PACKAGE) as f:
        return flight.yaml.load(f, Loader=flight.Loader)


def raw_fixture():
    with open(FIXTURE) as f:
        return json.load(f)


def automation(pkg, name):
    return next(a for a in pkg["automation"] if a["id"] == name)


def render_variables(ha, variables):
    out = {}
    for key, template in variables.items():
        out[key] = ha.render(template, out)
    return out


def state(ha, entity, value, **attributes):
    ha.states[entity] = {"state": value, "attributes": attributes}


TRACK = "input_boolean.onair_uber_track"
DONE = "input_text.onair_uber_done_key"
PERSON = "person.leo_zhadanovsky"
FLIGHT = "sensor.on_air_home_flight"
LANDED = "JX2-TPELAX-1797349200"     # made-up memo keys: airline+number-route-start
NEXT_OUT = "AS1234-LAXORD-1797700000"
NEXT_IN = "AS1235-ORDLAX-1797900000"


class Tracker:
    """Home Assistant's state machine and the NAS poller's `enabled` flag, for onair_uber_track."""

    def __init__(self):
        self.pkg = load_package()
        self.auto = automation(self.pkg, "onair_uber_track")
        self.ha = flight.HA(lambda path, now: (200, {}))
        states = lambda entity: self.ha.states.get(entity, {}).get("state", "unknown")
        self.ha.env.globals.update(states=states, is_state=lambda entity, value: states(entity) == value)
        self.enabled = False
        self.calls = []
        state(self.ha, TRACK, "off")
        state(self.ha, DONE, "unknown")  # a new input_text with no `initial`, as Home Assistant 2026.11 shows it
        state(self.ha, PERSON, "home")
        self.memo(None)

    def memo(self, key, to="LAX", st="landed"):
        if key is None:
            state(self.ha, FLIGHT, "unavailable")
        else:
            state(self.ha, FLIGHT, st, memo={"key": key, "st": st, "flight": {"to": to, "st": st}})

    def where(self, place):
        state(self.ha, PERSON, place)

    def tick(self):
        """One run of the automation's actions, as Home Assistant's script engine runs them."""
        self.calls = []
        self.vars = {}
        self.run(self.auto["actions"], self.vars)
        return self

    def test(self, conditions, v):
        return all(self.ha.render(c["value_template"], v) is True for c in conditions)

    def run(self, actions, v):
        for a in actions:
            if "variables" in a:
                for k, t in a["variables"].items():
                    v[k] = self.ha.render(t, v)
            elif "if" in a:
                self.run(a["then"] if self.test(a["if"], v) else a.get("else", []), dict(v))
            elif "choose" in a:
                pick = next((o["sequence"] for o in a["choose"] if self.test(o["conditions"], v)), a.get("default", []))
                self.run(pick, dict(v))
            else:
                self.call(a, v)

    def call(self, a, v):
        name = a["action"]
        target = self.ha.render(a.get("target", {}), v).get("entity_id")
        data = self.ha.render(a.get("data", {}), v)
        self.calls.append(name)
        if name == "input_boolean.turn_on":
            state(self.ha, target, "on")
        elif name == "input_boolean.turn_off":
            state(self.ha, target, "off")
        elif name == "input_text.set_value":
            state(self.ha, target, str(data["value"]))
        elif name == "shell_command.onair_uber_enable":
            self.enabled = True
        elif name == "shell_command.onair_uber_disable":
            self.enabled = False
        else:
            raise AssertionError("unknown action " + name)

    @property
    def on(self):
        return self.ha.states[TRACK]["state"] == "on"

    @property
    def done(self):
        return self.ha.states[DONE]["state"]


def test_helpers_survive_a_restart():
    pkg = load_package()
    helper = pkg["input_text"]["onair_uber_done_key"]
    assert "initial" not in helper, helper
    assert helper["max"] >= len(LANDED), helper
    assert "initial" not in pkg["input_boolean"]["onair_uber_track"], pkg["input_boolean"]


def test_landing_at_lax_arms():
    t = Tracker()
    t.where("not_home")
    t.memo(LANDED)
    t.tick()
    assert t.vars["landed_lax"] is True and t.vars["fresh"] is True and t.vars["track"] is True, t.vars
    assert t.calls == ["input_boolean.turn_on", "shell_command.onair_uber_enable"], t.calls
    assert t.on and t.enabled and t.done == "unknown", (t.on, t.enabled, t.done)

    # A cleared flight sensor, or a later flight that isn't LAX, doesn't stop the ride home.
    t.memo(None)
    t.tick()
    assert t.on and t.enabled, t.calls
    t.memo(NEXT_OUT, to="ORD", st="scheduled")
    t.tick()
    assert t.on and t.enabled and t.calls == ["shell_command.onair_uber_enable"], t.calls


def test_home_stops_and_records_the_key():
    t = Tracker()
    t.where("not_home")
    t.memo(LANDED)
    t.tick()
    t.where("home")
    t.tick()
    assert t.calls == ["input_boolean.turn_off", "input_text.set_value", "shell_command.onair_uber_disable"], t.calls
    assert not t.on and not t.enabled and t.done == LANDED, (t.on, t.enabled, t.done)
    # Later minutes at home don't write the key again.
    t.tick()
    assert t.calls == ["input_boolean.turn_off", "shell_command.onair_uber_disable"], t.calls


def finished_trip():
    t = Tracker()
    t.where("not_home")
    t.memo(LANDED)
    t.tick()
    t.where("home")
    t.tick()
    assert t.done == LANDED and not t.on
    return t


def test_a_flap_after_home_stays_off():
    # 2026-12-16: home at 05:09 UTC, then away 05:31-06:51 and 08:02-08:13 with the memo still landed at LAX.
    t = finished_trip()
    for place in ["not_home", "home", "not_home", "not_home", "home"]:
        t.where(place)
        t.tick()
        assert t.vars["fresh"] is False and t.vars["track"] is False, (place, t.vars)
        assert "input_boolean.turn_on" not in t.calls and "input_text.set_value" not in t.calls, t.calls
        assert not t.on and not t.enabled and t.done == LANDED, (place, t.on, t.enabled)


def test_an_errand_stays_off():
    t = finished_trip()
    t.where("not_home")
    for _ in range(90):     # an hour and a half away
        t.tick()
        assert not t.on and not t.enabled, t.calls
    assert t.calls == ["shell_command.onair_uber_disable"], t.calls


def test_leaving_for_the_next_trip_with_the_old_memo_stays_off():
    # The flight sensor keeps the landed LAX memo until 3 hours before the next TripIt flight.
    t = finished_trip()
    t.where("not_home")
    t.tick()
    assert not t.on and not t.enabled, t.calls
    t.memo(NEXT_OUT, to="ORD", st="scheduled")
    t.tick()
    t.memo(NEXT_OUT, to="ORD", st="landed")
    t.tick()
    assert not t.on and not t.enabled and t.done == LANDED, t.calls


def test_a_new_lax_flight_arms():
    t = finished_trip()
    t.where("not_home")
    t.memo(NEXT_IN, st="en_route")
    t.tick()
    assert not t.on and not t.enabled, t.calls
    t.memo(NEXT_IN, st="landed")
    t.tick()
    assert t.vars["fresh"] is True and t.on and t.enabled, t.vars
    t.memo(NEXT_IN, st="arrived")
    t.tick()
    assert t.on and t.enabled, t.calls
    t.where("home")
    t.tick()
    assert not t.on and not t.enabled and t.done == NEXT_IN, (t.on, t.done)


def test_manual_on_still_works():
    t = finished_trip()
    t.where("not_home")
    t.memo(NEXT_OUT, to="ORD", st="scheduled")
    state(t.ha, TRACK, "on")    # turned on by hand to test a ride away from LAX
    t.tick()
    assert t.vars["track"] is True and t.enabled and t.on, t.vars
    assert t.calls == ["shell_command.onair_uber_enable"], t.calls
    # Also with the finished LAX memo still there.
    t.memo(LANDED)
    t.tick()
    assert t.on and t.enabled, t.calls
    # Home ends it, and leaves the done key alone: no new landing was finished.
    t.where("home")
    t.tick()
    assert not t.on and not t.enabled and t.done == LANDED, (t.on, t.done)
    assert "input_text.set_value" not in t.calls, t.calls


def test_home_before_landing_keeps_the_flight_armable():
    # At home while a LAX flight is still in the air (a visitor's trip, say), nothing is marked done.
    t = Tracker()
    t.memo(NEXT_IN, st="en_route")
    t.tick()
    assert t.done == "unknown" and not t.on, t.done
    t.memo(None)
    t.tick()
    assert t.done == "unknown" and not t.on and not t.enabled, t.calls


def test_publish_shapes_the_bar_file():
    pkg = load_package()
    variables = automation(pkg, "onair_uber_publish")["actions"][0]["variables"]
    ha = flight.HA(lambda path, now: (200, {}))
    ha.now = T0
    raw = raw_fixture()
    state(ha, "sensor.on_air_home_uber_raw", "DRIVER_ASSIGNED", result=raw["result"])
    state(ha, "zone.home", "0", latitude=37.7749, longitude=-122.4194)
    got = render_variables(ha, variables)
    u = got["uber"]
    assert u["v"] == 1 and u["t"] == T0 and u["active"] is True, u
    assert u["driver"] == "Sam Lee" and u["car"] == "White Toyota Prius", u
    assert u["plate"] == "ABC123" and u["pin"] == "1234" and u["pickup"] == "4 min", u
    assert u["arrival"] == T0 + 1200, u
    assert abs(u["lat"] - 37.618) < 0.0001 and abs(u["home_lon"] + 122.4194) < 0.0001, u
    assert len(u["stops"]) == 2, u
    body = json.loads(ha.text(pkg["rest_command"]["onair_uber_write"]["payload"], {"uber": u}))
    assert body["driver"] == "Sam Lee" and body["arrival"] == T0 + 1200, body


def test_no_ride_is_still_valid_and_inactive():
    pkg = load_package()
    variables = automation(pkg, "onair_uber_publish")["actions"][0]["variables"]
    ha = flight.HA(lambda path, now: (200, {}))
    ha.now = T0
    state(ha, "sensor.on_air_home_uber_raw", "idle", result={"state": "idle", "trip": None})
    state(ha, "zone.home", "0", latitude=37.7749, longitude=-122.4194)
    got = render_variables(ha, variables)
    assert got["trip"] is None, got
    assert got["uber"]["active"] is False, got
    assert got["uber"]["arrival"] == 0, got


def test_bad_cli_error_is_inactive_not_an_exception():
    pkg = load_package()
    variables = automation(pkg, "onair_uber_publish")["actions"][0]["variables"]
    ha = flight.HA(lambda path, now: (200, {}))
    ha.now = T0
    state(ha, "sensor.on_air_home_uber_raw", "unavailable")
    got = render_variables(ha, variables)
    assert got["raw"] is None, got
    assert got["uber"]["active"] is False, got


if __name__ == "__main__":
    tests = [test_helpers_survive_a_restart, test_landing_at_lax_arms, test_home_stops_and_records_the_key,
             test_a_flap_after_home_stays_off, test_an_errand_stays_off,
             test_leaving_for_the_next_trip_with_the_old_memo_stays_off, test_a_new_lax_flight_arms,
             test_manual_on_still_works, test_home_before_landing_keeps_the_flight_armable,
             test_publish_shapes_the_bar_file, test_no_ride_is_still_valid_and_inactive,
             test_bad_cli_error_is_inactive_not_an_exception]
    failed = 0
    for fn in tests:
        try:
            fn()
            print("ok   " + fn.__name__.replace("_", " "))
        except Exception:
            failed += 1
            print("FAIL " + fn.__name__.replace("_", " "))
            import traceback
            traceback.print_exc()
    print("%d/%d passed" % (len(tests) - failed, len(tests)))
    sys.exit(1 if failed else 0)
