import XCTest
@testable import OnAirCore

/// The Mac side of installing On Air Home: when On Air checks the bar, when it updates on its own,
/// what a click does, and what Settings says. A fake bar and a fake AppModel log every call in one
/// list, so the tests check the order too. No network.
final class OnAirHomeInstallerTests: XCTestCase {
    private var package: URL!

    override func setUpWithError() throws {
        package = FileManager.default.temporaryDirectory.appendingPathComponent("onair-home-\(UUID().uuidString).tgz")
        try Data("package".utf8).write(to: package)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: package)
    }

    @MainActor
    private func make(installed: String?, host configure: (FakeHost) -> Void = { _ in }) -> (OnAirHomeInstaller, FakeHost, FakeHomeBar, Clock) {
        let log = CallLog()
        let bar = FakeHomeBar(log: log, installed: installed)
        let host = FakeHost(log: log, bar: bar)
        configure(host)
        let clock = Clock()
        let installer = OnAirHomeInstaller(bundled: BundledBarApp(package: package, version: "0.4.2"), now: { clock.now })
        return (installer, host, bar, clock)
    }

    // MARK: Updating on its own

    @MainActor
    func testAnOlderCopyIsUpdatedWithoutStartingIt() async {
        let (installer, host, _, _) = make(installed: "0.4.1")
        await installer.check(host)
        XCTAssertEqual(host.log.calls, ["list", "read ha.json", "wait for look", "stage", "install 42", "installed", "list", "read ha.json"],
                       "no launch, so the bar keeps showing what it was")
        XCTAssertEqual(installer.status, .installed("0.4.2"))
        XCTAssertEqual(installer.job, .done("Updated On Air Home from 0.4.1 to 0.4.2. The bar runs the new version the next time it starts the app."))
        XCTAssertFalse(host.handsOverToOnAirHome, "an update on its own leaves When the Mac sleeps or quits alone")
    }

    @MainActor
    func testNeverInstallsOnABarWithoutIt() async {
        let (installer, host, _, _) = make(installed: nil)
        await installer.check(host)
        XCTAssertEqual(host.log.calls, ["list"])
        XCTAssertEqual(installer.status, .notInstalled)
        XCTAssertEqual(installer.presence, .unknown)
        XCTAssertEqual(installer.job, .idle)
    }

    @MainActor
    func testNoUpdateWhenSwitchedOffCurrentOrDuringTheTour() async {
        let (off, offHost, _, _) = make(installed: "0.4.1") { $0.autoUpdatesOnAirHome = false }
        await off.check(offHost)
        XCTAssertEqual(offHost.log.calls, ["list", "read ha.json"])
        XCTAssertEqual(off.status, .updateAvailable(installed: "0.4.1", bundled: "0.4.2"))

        let (current, currentHost, _, _) = make(installed: "0.4.2")
        await current.check(currentHost)
        XCTAssertEqual(currentHost.log.calls, ["list", "read ha.json"])
        XCTAssertEqual(current.status, .installed("0.4.2"))

        let (tour, tourHost, _, _) = make(installed: "0.4.1") { $0.tourActive = true }
        await tour.check(tourHost)
        XCTAssertEqual(tourHost.log.calls, ["list", "read ha.json"], "the tour has the bar")
    }

    @MainActor
    func testUpdatesAtMostOncePerLaunch() async {
        let (installer, host, bar, clock) = make(installed: "0.4.1")
        bar.keepsOldVersion = true   // the bar still lists 0.4.1 afterwards
        await installer.check(host)
        XCTAssertEqual(host.log.calls.filter { $0 == "stage" }.count, 1)
        clock.now += OnAirHomeInstaller.checkEvery
        await installer.check(host)
        XCTAssertEqual(host.log.calls.filter { $0 == "stage" }.count, 1, "not again until On Air restarts")
    }

    @MainActor
    func testAFailedUpdateIsShownAndTriedAgainAfterHalfAnHour() async {
        let (installer, host, bar, clock) = make(installed: "0.4.1")
        bar.failing = ["stage"]
        await installer.check(host)
        XCTAssertEqual(installer.job, .failed("The bar didn't take On Air Home: HTTP 500"))
        XCTAssertFalse(host.log.calls.contains("installed"), "nothing was installed, so the look isn't resent")
        XCTAssertEqual(installer.status, .updateAvailable(installed: "0.4.1", bundled: "0.4.2"))

        bar.failing = []
        clock.now += 600
        await installer.check(host)
        XCTAssertEqual(host.log.calls.filter { $0 == "stage" }.count, 1, "waits after a failure")
        clock.now += BarAppAutoUpdate.retryAfter
        await installer.check(host)
        XCTAssertEqual(host.log.calls.filter { $0 == "stage" }.count, 2, "then tries again")
        XCTAssertEqual(installer.status, .installed("0.4.2"))
    }

    // MARK: When it checks

    @MainActor
    func testChecksEveryHalfHourAndAtOnceWhenTheBarChanges() async {
        let (installer, host, _, clock) = make(installed: "0.4.2")
        XCTAssertTrue(installer.isCheckDue(host), "at launch")
        await installer.check(host)
        XCTAssertFalse(installer.isCheckDue(host))
        clock.now += OnAirHomeInstaller.checkEvery - 1
        XCTAssertFalse(installer.isCheckDue(host))
        host.barKey = "true|busybar.example.net"
        XCTAssertTrue(installer.isCheckDue(host), "a new address checks at once")
        await installer.check(host)
        clock.now += OnAirHomeInstaller.checkEvery
        XCTAssertTrue(installer.isCheckDue(host))
    }

    @MainActor
    func testScreenshotsNeverTouchTheBar() async {
        let (installer, host, _, _) = make(installed: "0.4.1") { $0.isDemo = true }
        XCTAssertFalse(installer.isCheckDue(host))
        await installer.check(host)
        XCTAssertEqual(host.log.calls, [])
    }

    // MARK: What the bar says

    @MainActor
    func testWithoutABarItSaysOff() async {
        let (installer, host, _, _) = make(installed: "0.4.1") { $0.hasBar = false }
        await installer.check(host)
        XCTAssertEqual(installer.status, .off)
        XCTAssertEqual(host.log.calls, [])
        await installer.install(host)
        XCTAssertEqual(installer.job, .failed("Turn on Drive my BUSY Bar first."))
    }

    @MainActor
    func testAnUnreachableBarIsShownAndNothingIsInstalled() async {
        let (installer, host, bar, _) = make(installed: "0.4.1")
        bar.listError = OnAirError.http(401, "")
        await installer.check(host)
        XCTAssertEqual(installer.status, .unreachable("the bar refused the access key (HTTP 401). Check it above."))
        XCTAssertEqual(installer.presence, .unknown)
        XCTAssertEqual(host.log.calls, ["list"])
    }

    @MainActor
    func testHomeAssistantsWordIsReadFromTheBar() async {
        let (installer, host, bar, _) = make(installed: "0.4.2")
        bar.ha = .success(Data(#"{"home": false, "t": 1800000000}"#.utf8))
        await installer.check(host)
        XCTAssertEqual(installer.presence, .word(BarHomePresence(home: false, at: Date(timeIntervalSince1970: 1_800_000_000))))

        bar.ha = .failure(OnAirError.http(404, ""))
        await installer.check(host)
        XCTAssertEqual(installer.presence, .none, "no ha.json yet")

        bar.ha = .success(Data("garbage".utf8))
        await installer.check(host)
        XCTAssertEqual(installer.presence, .unreadable)

        bar.ha = .failure(URLError(.timedOut))
        await installer.check(host)
        XCTAssertEqual(installer.presence, .unknown)
    }

    // MARK: A click

    @MainActor
    func testAClickInstallsStartsItAndHandsOver() async {
        let (installer, host, _, _) = make(installed: nil)
        await installer.check(host)
        await installer.install(host)
        XCTAssertEqual(host.log.calls, ["list", "wait for look", "stage", "install 42", "launch net.leozh.onair_home",
                                        "installed", "list", "read ha.json"],
                       "the look upload finishes before the install replaces its folder")
        XCTAssertTrue(host.handsOverToOnAirHome)
        XCTAssertEqual(installer.job, .done("Installed On Air Home 0.4.2. When the Mac sleeps or quits, it now hands over to On Air Home."))
        XCTAssertEqual(installer.status, .installed("0.4.2"))
    }

    @MainActor
    func testAClickLeavesHandOverOnAndSaysWhenTheBarDidntStartIt() async {
        let (installer, host, bar, _) = make(installed: "0.4.2") { $0.handsOverToOnAirHome = true }
        bar.failing = ["launch"]
        await installer.install(host)
        XCTAssertTrue(host.handsOverToOnAirHome)
        XCTAssertEqual(installer.job, .done("Reinstalled On Air Home 0.4.2. The bar didn't start it (HTTP 500), so pick On Air Home in its APPS menu."))
    }

    @MainActor
    func testAClickIsRefusedDuringTheTourOrWithoutABundledCopy() async {
        let (installer, host, _, _) = make(installed: "0.4.1") { $0.tourActive = true }
        await installer.install(host)
        XCTAssertEqual(installer.job, .failed("The tour has the bar. Try again when it ends."))
        XCTAssertEqual(host.log.calls, [])

        let log = CallLog()
        let bareHost = FakeHost(log: log, bar: FakeHomeBar(log: log, installed: "0.4.1"))
        let bare = OnAirHomeInstaller(bundled: nil)
        await bare.check(bareHost)
        XCTAssertEqual(bare.status, .installed("0.4.1"), "nothing to compare with, so no update")
        XCTAssertEqual(log.calls, ["list", "read ha.json"])
        await bare.install(bareHost)
        XCTAssertEqual(bare.job, .failed("This copy of On Air doesn't carry On Air Home. Build it with scripts/build-app.sh."))
    }

    @MainActor
    func testAFailedInstallIsShown() async {
        let (installer, host, bar, _) = make(installed: "0.4.1") { $0.autoUpdatesOnAirHome = false }
        bar.failing = ["install"]
        await installer.install(host)
        XCTAssertEqual(installer.job, .failed("The bar couldn't install On Air Home: HTTP 500"))
        XCTAssertEqual(host.log.calls, ["wait for look", "stage", "install 42", "list", "read ha.json"])
        XCTAssertFalse(host.handsOverToOnAirHome)
    }

    // MARK: Settings' words

    func testSummaries() {
        typealias O = BarAppInstaller.Outcome
        XCTAssertEqual(OnAirHomeInstaller.summary(O(version: "0.4.2", replaced: nil), handedOver: false),
                       "Installed On Air Home 0.4.2.")
        XCTAssertEqual(OnAirHomeInstaller.summary(O(version: "0.4.1", replaced: "0.4.2"), handedOver: false),
                       "Replaced On Air Home 0.4.2 with 0.4.1.")
        XCTAssertEqual(OnAirHomeInstaller.summary(O(version: "0.4.2", replaced: "0.4.1", launched: false), handedOver: false),
                       "Updated On Air Home from 0.4.1 to 0.4.2. The bar runs the new version the next time it starts the app.")
    }
}

/// Every call the fake bar and fake AppModel see, in order.
@MainActor
private final class CallLog {
    var calls: [String] = []
}

private final class Clock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
}

/// AppModel's part: Settings' switches, and what happens around an install.
@MainActor
private final class FakeHost: OnAirHomeHost {
    let log: CallLog
    let bar: FakeHomeBar
    var hasBar = true
    var isDemo = false
    var tourActive = false
    var barKey = "true|busybar.local"
    var autoUpdatesOnAirHome = true
    var handsOverToOnAirHome = false

    init(log: CallLog, bar: FakeHomeBar) {
        self.log = log
        self.bar = bar
    }

    func onAirHomeBar() -> (any OnAirHomeBar)? { hasBar ? bar : nil }
    func waitForHomeLook() async { log.calls.append("wait for look") }
    func onAirHomeInstalled() { log.calls.append("installed") }
}

/// A bar with On Air Home at `installed` (or without it), answering from memory.
@MainActor
private final class FakeHomeBar: OnAirHomeBar {
    let log: CallLog
    var installed: String?
    var failing: Set<String> = []
    var listError: Error?
    var keepsOldVersion = false
    var ha: Result<Data, Error> = .success(Data(#"{"home": true, "t": 1800000000}"#.utf8))

    init(log: CallLog, installed: String?) {
        self.log = log
        self.installed = installed
    }

    func installedApps() async throws -> [BarAppInfo] {
        log.calls.append("list")
        if let listError { throw listError }
        let clock = BarAppInfo(id: "app.busy.clock", version: "1.0.0")
        return [clock] + (installed.map { [BarAppInfo(id: BarHome.appID, version: $0)] } ?? [])
    }

    func stageApp(_ package: Data) async throws -> BarAppStage {
        log.calls.append("stage")
        if failing.contains("stage") { throw OnAirError.http(500, "") }
        return BarAppStage(installKey: 42, staged: BarAppInfo(id: BarHome.appID, version: "0.4.2"),
                           installed: installed.map { BarAppInfo(id: BarHome.appID, version: $0) })
    }

    func installApp(key: Int) async throws {
        log.calls.append("install \(key)")
        if failing.contains("install") { throw OnAirError.http(500, "") }
        if !keepsOldVersion { installed = "0.4.2" }
    }

    func launchApp(_ id: String) async throws {
        log.calls.append("launch \(id)")
        if failing.contains("launch") { throw OnAirError.http(500, "") }
    }

    func readFile(_ path: String) async throws -> Data {
        XCTAssertEqual(path, BarHome.haPath)
        log.calls.append("read ha.json")
        return try ha.get()
    }
}
