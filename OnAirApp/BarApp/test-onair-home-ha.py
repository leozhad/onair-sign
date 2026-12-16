#!/usr/bin/env python3
"""Tests for home-assistant.yaml's On Air Home relaunch, without Home Assistant or a bar.

    python3 OnAirApp/BarApp/test-onair-home-ha.py

Loads the package and runs the onair_home_relaunch automation every 2 minutes through the same
small Home Assistant stand-in the flight package's tests use (test-flight-ha.py), against a
made-up bar that answers /api/apps/running, /api/status, /api/apps/list and /api/apps/launch.
Needs PyYAML and Jinja2.
"""
import importlib.util
import os
import re
import sys
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("flight_tests", os.path.join(HERE, "test-flight-ha.py"))
flight = importlib.util.module_from_spec(spec)
spec.loader.exec_module(flight)

PACKAGE = os.path.join(HERE, "home-assistant.yaml")
APP = "net.leozh.onair_home"
NOT_RUNNING = (404, {"error": "App is not running"})
T0 = 1800000000
DRY = "input_boolean.onair_home_relaunch_dry_run"


def load_package():
    with open(PACKAGE) as f:
        return flight.yaml.load(f, Loader=flight.Loader)


class Bar:
    """The bar's answers. `running` is (status, body), or an exception to raise (no answer)."""

    def __init__(self, boot=T0 - 3600, version="0.5.0"):
        self.boot = boot
        self.running = NOT_RUNNING
        self.status_error = None
        self.apps = [{"id": "app.busy.clock", "version": "1.0.0"}, {"id": APP, "version": version}]
        self.launch_works = True
        self.launches = []
        self.reads = []

    def uptime(self, now):
        s = max(0, now - self.boot)
        return "%02dd %02dh %02dm %02ds" % (s // 86400, s % 86400 // 3600, s % 3600 // 60, s % 60)

    def answer(self, what, now):
        self.reads.append((now, what))
        if what == "running":
            if isinstance(self.running, Exception):
                raise self.running
            return self.running
        if what == "status":
            if self.status_error:
                return self.status_error
            return 200, {"firmware": {"version": "1.6.2"},
                         "system": {"api_semver": "29.1.0", "uptime": self.uptime(now), "boot_time": self.boot}}
        if what == "apps":
            return 200, {"apps": self.apps}
        if what == "launch":
            self.launches.append(now)
            if self.launch_works:
                self.running = (200, {"app_id": APP})
            return 200, {"result": "OK"}
        raise AssertionError(what)


class Engine(flight.Engine):
    def __init__(self, ha, package, bar):
        super().__init__(ha, package)
        self.bar = bar
        self.notes = []

    def call(self, a, v):
        name = a["action"]
        data = self.ha.render(a.get("data", {}), v)
        try:
            if name.startswith("rest_command.onair_home_bar_"):
                cmd = self.rest[name.split(".", 1)[1]]
                assert cmd["headers"]["X-API-Token"] == "<secret:busybar_key>", cmd
                assert cmd["url"].startswith("<secret:busybar_"), cmd
                status, content = self.bar.answer(name.rsplit("_", 1)[1], self.ha.now)
                result = {"status": status, "content": content, "headers": {}}
            elif name == "persistent_notification.create":
                self.notes.append((self.ha.now, data))
                result = None
            else:
                raise AssertionError("unknown action " + name)
        except ConnectionError:
            if not a.get("continue_on_error"):
                raise
            return
        if "response_variable" in a:
            v[a["response_variable"]] = result

    def tick(self):
        auto = next(x for x in self.pkg["automation"] if x["id"] == "onair_home_relaunch")
        assert auto["triggers"] == [{"trigger": "time_pattern", "minutes": "/2"}], auto["triggers"]
        self.run(auto["actions"], {})

    def memo(self):
        return self.ha.state_attr("sensor.on_air_home_relaunch", "memo") or {}


def setup(dry_run=False, **bar_args):
    pkg = load_package()
    ha = flight.HA(lambda path, now: (500, {}))
    ha.env.globals["is_state"] = lambda entity, value: ha.states.get(entity, {}).get("state") == value
    ha.states[DRY] = {"state": "on" if dry_run else "off", "attributes": {}}
    ha.now = T0
    bar = Bar(**bar_args)
    return ha, bar, Engine(ha, pkg, bar)


def run_for(ha, eng, seconds):
    end = ha.now + seconds
    while ha.now < end:
        eng.tick()
        ha.now += 120


def check_no_warnings(ha):
    assert not ha.warnings, ha.warnings


# ---- Tests ----

tests = []


def test(fn):
    tests.append(fn)
    return fn


@test
def the_package_loads_keeps_its_secrets_and_starts_in_dry_run():
    pkg = load_package()
    assert set(pkg) == {"input_boolean", "template", "rest_command", "automation"}, set(pkg)
    assert pkg["input_boolean"]["onair_home_relaunch_dry_run"]["initial"] is True
    rest = pkg["rest_command"]
    assert rest["onair_home_presence"]["url"] == "<secret:busybar_url>"
    for name, secret in [("running", "busybar_running_url"), ("status", "busybar_status_url"),
                         ("apps", "busybar_apps_url"), ("launch", "busybar_launch_url")]:
        assert rest["onair_home_bar_" + name]["url"] == "<secret:%s>" % secret
        assert rest["onair_home_bar_" + name]["headers"]["X-API-Token"] == "<secret:busybar_key>"
    assert rest["onair_home_bar_launch"]["method"] == "post"
    raw = open(PACKAGE).read()
    assert raw.isascii()
    assert re.search(r"\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b", raw) is None, "no addresses"
    assert re.search(r"https?://(?!BAR_ADDRESS)", raw) is None, "only placeholder URLs"
    assert "leozh.net" not in raw.replace("net.leozh.onair_home", "")


@test
def no_app_after_a_restart_starts_on_air_home_once():
    ha, bar, eng = setup()
    eng.tick()                       # first 404: watching
    assert bar.launches == [] and eng.memo()["phase"] == "watching", eng.memo()
    ha.now += 120
    eng.tick()                       # 2 minutes later: not yet 3
    assert bar.launches == []
    ha.now += 120
    eng.tick()                       # 4 minutes after the first: start it
    assert bar.launches == [T0 + 240], bar.launches
    assert eng.memo()["tries"] == 1 and eng.memo()["boot"] == bar.boot and eng.memo()["ver"] == "0.5.0", eng.memo()
    ha.now += 120
    run_for(ha, eng, 3600)
    assert bar.launches == [T0 + 240], bar.launches
    assert eng.memo()["ok"] is True and eng.memo()["phase"] == "running", eng.memo()
    assert eng.notes == [], eng.notes
    check_no_warnings(ha)


@test
def a_404_whose_body_is_text_counts_too():
    ha, bar, eng = setup()
    bar.running = (404, '{"error":"App is not running"}\n')
    run_for(ha, eng, 600)
    assert len(bar.launches) == 1, bar.launches


@test
def another_app_running_is_left_alone():
    ha, bar, eng = setup()
    bar.running = (200, {"app_id": "app.busy.clock"})
    run_for(ha, eng, 3600)
    assert bar.launches == [] and eng.notes == []
    assert eng.memo().get("phase") == "other_app", eng.memo()
    assert [w for _, w in bar.reads] == ["running"] * 30, "only the running read while an app runs"


@test
def not_installed_is_left_alone():
    ha, bar, eng = setup()
    bar.apps = [{"id": "app.busy.clock", "version": "1.0.0"}]
    run_for(ha, eng, 3600)
    assert bar.launches == [] and eng.notes == []
    assert eng.memo()["phase"] == "not_installed", eng.memo()


@test
def errors_and_odd_answers_do_nothing():
    odd = [ConnectionError("timeout"), (401, {"error": "Unauthorized"}), (500, {"error": "Internal"}),
           (503, "busy"), (500, {"error": "App is not running"}), (404, {"error": "Not found"}), (404, "App is not running"),
           (404, {"error": "App is not running", "app_id": APP}), (200, "not json"), (200, {})]
    for answer in odd:
        ha, bar, eng = setup()
        bar.running = answer
        run_for(ha, eng, 3600)
        assert bar.launches == [] and eng.notes == [], (answer, bar.launches)
    # A 404, but the status read fails or is odd: nothing either.
    for status in [(500, {}), (200, {"system": {"uptime": "a while", "boot_time": T0 - 3600}}), (200, "x")]:
        ha, bar, eng = setup()
        bar.status_error = status
        run_for(ha, eng, 3600)
        assert bar.launches == [] and eng.notes == [], status


@test
def once_per_boot_then_a_new_boot_may_start_it_again():
    ha, bar, eng = setup()
    run_for(ha, eng, 600)
    assert len(bar.launches) == 1
    bar.running = NOT_RUNNING        # left on purpose (or it died) after a start that took
    run_for(ha, eng, 3 * 3600)
    assert len(bar.launches) == 1, bar.launches
    assert len(eng.notes) == 1 and "stopped" in eng.notes[0][1]["message"], eng.notes
    assert eng.notes[0][1]["notification_id"] == "onair_home_relaunch"
    # The next night's update restarts the bar: a new boot_time, a new count.
    bar.boot = ha.now
    run_for(ha, eng, 1800)
    assert len(bar.launches) == 2, bar.launches
    assert bar.launches[1] >= bar.boot + 300 + 180, (bar.launches, bar.boot)
    check_no_warnings(ha)


@test
def a_bar_just_up_waits_five_minutes():
    ha, bar, eng = setup(boot=T0 - 60)
    run_for(ha, eng, 240)            # uptime 1 and 3 minutes: too soon
    assert bar.launches == [] and eng.memo()["phase"] == "waiting", eng.memo()
    run_for(ha, eng, 1800)
    assert len(bar.launches) == 1
    assert bar.launches[0] - bar.boot >= 300 + 180, bar.launches[0] - bar.boot


@test
def one_404_or_a_broken_run_of_them_isnt_enough():
    ha, bar, eng = setup()
    eng.tick()
    ha.now += 120
    bar.running = (200, {"app_id": APP})   # an install, a moment without the app
    eng.tick()
    ha.now += 120
    bar.running = NOT_RUNNING
    eng.tick()                              # 240 s after the first 404, but not two in a row
    assert bar.launches == [], bar.launches
    ha.now += 120
    bar.running = ConnectionError("timeout")
    eng.tick()
    ha.now += 120
    bar.running = NOT_RUNNING
    eng.tick()
    assert bar.launches == [], "no answer breaks the run too"
    ha.now += 120
    eng.tick()
    assert bar.launches == []
    ha.now += 120
    eng.tick()
    assert len(bar.launches) == 1


@test
def dry_run_only_says_it_would():
    ha, bar, eng = setup(dry_run=True)
    run_for(ha, eng, 3600)
    assert bar.launches == []
    assert len(eng.notes) == 1, eng.notes
    assert "would start On Air Home" in eng.notes[0][1]["message"], eng.notes
    assert eng.memo()["tries"] == 0 and eng.memo()["dry"] is True
    ha.states[DRY]["state"] = "off"         # going live in the same boot starts it at once
    eng.tick()
    assert len(bar.launches) == 1 and len(eng.notes) == 1


@test
def a_missing_dry_run_switch_is_a_dry_run():
    ha, bar, eng = setup()
    del ha.states[DRY]
    run_for(ha, eng, 3600)
    assert bar.launches == [] and len(eng.notes) == 1


@test
def a_start_that_doesnt_take_is_tried_once_more_then_reported():
    ha, bar, eng = setup()
    bar.launch_works = False
    run_for(ha, eng, 6 * 3600)
    assert len(bar.launches) == 2, bar.launches
    assert bar.launches[1] - bar.launches[0] >= 180, bar.launches
    assert len(eng.notes) == 1 and "twice" in eng.notes[0][1]["message"], eng.notes
    assert eng.memo()["phase"] == "gave_up" and eng.memo()["told"] is True, eng.memo()
    check_no_warnings(ha)


@test
def an_update_that_stops_it_counts_again():
    ha, bar, eng = setup()
    run_for(ha, eng, 600)
    assert len(bar.launches) == 1
    bar.apps[1]["version"] = "0.5.1"        # On Air updates On Air Home; the install stops it
    bar.running = NOT_RUNNING
    run_for(ha, eng, 600)
    assert len(bar.launches) == 2, bar.launches
    assert eng.memo()["ver"] == "0.5.1" and eng.memo()["tries"] == 1, eng.memo()
    run_for(ha, eng, 3600)
    assert len(bar.launches) == 2 and eng.notes == []


@test
def the_count_survives_a_home_assistant_restart():
    ha, bar, eng = setup()
    run_for(ha, eng, 600)
    saved = dict(ha.states)
    bar.running = NOT_RUNNING
    ha2, _, eng2 = setup()
    ha2.now = ha.now
    ha2.states.update(saved)                # the trigger-based sensor restores its memo
    eng2.bar = bar
    run_for(ha2, eng2, 3600)
    assert len(bar.launches) == 1, bar.launches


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
