"""Tests for home-assistant-uber.yaml without Home Assistant.

    python3 OnAirApp/BarApp/test-uber-ha.py

Loads the package and the made-up Uber CLI answer in fixtures/uber-status.json, then renders the
package's trigger and publish templates with the same small Home Assistant stand-in the flight
package's tests use. Needs PyYAML and Jinja2.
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


def test_landing_at_lax_starts_and_home_stops():
    pkg = load_package()
    variables = automation(pkg, "onair_uber_track")["actions"][0]["variables"]
    ha = flight.HA(lambda path, now: (200, {}))
    ha.env.globals["is_state"] = lambda entity, value: ha.states.get(entity, {}).get("state") == value
    state(ha, "sensor.on_air_home_flight", "arrived", memo={"flight": {"to": "LAX", "st": "arrived"}})
    state(ha, "person.leo_zhadanovsky", "not_home")
    state(ha, "input_boolean.onair_uber_track", "off")
    got = render_variables(ha, variables)
    assert got["landed_lax"] is True, got
    assert got["track"] is True, got

    # A later flight that isn't LAX doesn't unlatch it on the way home.
    state(ha, "sensor.on_air_home_flight", "en_route", memo={"flight": {"to": "SFO", "st": "en_route"}})
    state(ha, "input_boolean.onair_uber_track", "on")
    got = render_variables(ha, variables)
    assert got["landed_lax"] is False and got["track"] is True, got

    state(ha, "person.leo_zhadanovsky", "home")
    got = render_variables(ha, variables)
    assert got["track"] is False, got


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
    failed = 0
    for fn in [test_landing_at_lax_starts_and_home_stops, test_publish_shapes_the_bar_file,
               test_no_ride_is_still_valid_and_inactive, test_bad_cli_error_is_inactive_not_an_exception]:
        try:
            fn()
            print("ok   " + fn.__name__.replace("_", " "))
        except Exception:
            failed += 1
            print("FAIL " + fn.__name__.replace("_", " "))
            import traceback
            traceback.print_exc()
    print("%d/%d passed" % (4 - failed, 4))
    sys.exit(1 if failed else 0)
