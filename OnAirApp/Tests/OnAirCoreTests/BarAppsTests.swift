import XCTest
@testable import OnAirCore

/// Installing and updating On Air Home from On Air: the apps API's replies, the version check,
/// the install's steps against a fake bar, and when an update runs on its own. No network.
final class BarAppsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Replies

    func testAppListIsParsedAndToleratesExtraFields() throws {
        let reply = """
        {"apps": [
          {"id": "app.busy.clock", "name": "Clock", "version": "1.2.0", "api_version": "27.0.0", "author": "BUSY",
           "description": "", "icon_path": "/ext/apps_assets/shared/images/unknown_app_front_8x8.image", "is_debug": false},
          {"id": "net.leozh.onair_home", "name": "On Air Home", "version": "0.4.1", "api_version": "27.16.0",
           "author": "On Air", "description": "x", "icon_path": "", "is_debug": false, "something_new": [1, 2]},
          {"name": "no id"}
        ], "also_new": true}
        """
        let apps = try BarApps.parseList(Data(reply.utf8))
        XCTAssertEqual(apps, [BarAppInfo(id: "app.busy.clock", name: "Clock", version: "1.2.0"),
                              BarAppInfo(id: "net.leozh.onair_home", name: "On Air Home", version: "0.4.1")])
        XCTAssertEqual(try BarApps.parseList(Data(#"{"apps": []}"#.utf8)), [])
        XCTAssertThrowsError(try BarApps.parseList(Data(#"{"result": "OK"}"#.utf8)))
        XCTAssertThrowsError(try BarApps.parseList(Data("not json".utf8)))
    }

    func testStageReplyGivesTheKeyAndBothVersions() throws {
        let reply = """
        {"result": "OK", "install_key": 123456789,
         "staged": {"id": "net.leozh.onair_home", "name": "On Air Home", "version": "0.4.2", "api_version": "27.16.0",
                    "author": "On Air", "description": "", "icon_path": "", "is_debug": false},
         "installed": {"id": "net.leozh.onair_home", "name": "On Air Home", "version": "0.4.1", "api_version": "27.16.0",
                       "author": "On Air", "description": "", "icon_path": "", "is_debug": false},
         "extra": "ignored"}
        """
        let stage = try BarApps.parseStage(Data(reply.utf8))
        XCTAssertEqual(stage.installKey, 123_456_789)
        XCTAssertEqual(stage.staged.version, "0.4.2")
        XCTAssertEqual(stage.installed?.version, "0.4.1")
        let fresh = try BarApps.parseStage(Data(#"{"result":"OK","install_key":7,"staged":{"id":"a","version":"1.0.0"}}"#.utf8))
        XCTAssertEqual(fresh.installKey, 7)
        XCTAssertNil(fresh.installed)
    }

    func testStageReplyWithoutAnIntegerKeyIsRefused() {
        for bad in [#"{"result":"OK","staged":{"id":"a","version":"1"}}"#,
                    #"{"result":"OK","install_key":"7","staged":{"id":"a","version":"1"}}"#,
                    #"{"result":"OK","install_key":true,"staged":{"id":"a","version":"1"}}"#,
                    #"{"result":"OK","install_key":1.5,"staged":{"id":"a","version":"1"}}"#,
                    #"{"result":"OK","install_key":7}"#,
                    #"{"error":"Invalid package","error_code":"invalid_parameter"}"#] {
            XCTAssertThrowsError(try BarApps.parseStage(Data(bad.utf8)), bad)
        }
    }

    func testFailuresUseTheBarsOwnWords() {
        XCTAssertEqual(BarApps.reason(OnAirError.http(409, #"{"error":"API version required by the application is not compatible with the firmware"}"#)),
                       "API version required by the application is not compatible with the firmware (HTTP 409)")
        XCTAssertEqual(BarApps.reason(OnAirError.http(413, "")), "HTTP 413")
        XCTAssertEqual(BarApps.reason(OnAirError.http(503, "busy")), "busy (HTTP 503)")
        XCTAssertTrue(BarApps.reason(OnAirError.http(401, "")).contains("access key"))
    }

    // MARK: Versions

    func testStatusComparesTheInstalledAndBundledVersions() {
        let home = { (v: String) in [BarAppInfo(id: "app.busy.clock", version: "9.9.9"), BarAppInfo(id: BarHome.appID, version: v)] }
        XCTAssertEqual(BarAppStatus.from(apps: [BarAppInfo(id: "app.busy.clock", version: "1.0.0")], bundled: "0.4.1"), .notInstalled)
        XCTAssertEqual(BarAppStatus.from(apps: home("0.4.1"), bundled: "0.4.1"), .installed("0.4.1"))
        XCTAssertEqual(BarAppStatus.from(apps: home("0.4.0"), bundled: "0.4.1"), .updateAvailable(installed: "0.4.0", bundled: "0.4.1"))
        XCTAssertEqual(BarAppStatus.from(apps: home("0.9.0"), bundled: "0.10.0"), .updateAvailable(installed: "0.9.0", bundled: "0.10.0"))
        XCTAssertEqual(BarAppStatus.from(apps: home("0.5.0"), bundled: "0.4.1"), .installed("0.5.0"), "a newer copy is left alone")
        XCTAssertEqual(BarAppStatus.from(apps: home("0.4.0"), bundled: nil), .installed("0.4.0"))
        XCTAssertEqual(BarAppStatus.updateAvailable(installed: "0.4.0", bundled: "0.4.1").installedVersion, "0.4.0")
        XCTAssertNil(BarAppStatus.notInstalled.installedVersion)
    }

    // MARK: The bundled copy

    func testBundledVersionComesFromItsManifest() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("onair-bundled-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appendingPathComponent(BundledBarApp.folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertNil(BundledBarApp.find(inResources: dir), "nothing bundled")
        try Data(#"{"format_version":1,"id":"net.leozh.onair_home","version":"0.4.1"}"#.utf8)
            .write(to: folder.appendingPathComponent("manifest.json"))
        XCTAssertNil(BundledBarApp.find(inResources: dir), "a manifest without the package")
        try Data([0x1F, 0x8B]).write(to: folder.appendingPathComponent(BundledBarApp.packageName))
        let found = try XCTUnwrap(BundledBarApp.find(inResources: dir))
        XCTAssertEqual(found.version, "0.4.1")
        XCTAssertEqual(found.package.lastPathComponent, "net.leozh.onair_home.tgz")
        XCTAssertNil(BundledBarApp.manifestVersion(Data(#"{"id":"someone.else","version":"1.0.0"}"#.utf8)))
        XCTAssertNil(BundledBarApp.manifestVersion(Data(#"{"id":"net.leozh.onair_home"}"#.utf8)))
    }

    /// The manifest build-app.sh copies is the app's own, so the version On Air reads is the one it installs.
    func testRepositoryManifestGivesAVersion() throws {
        let manifest = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("BarApp/net.leozh.onair_home/appmeta/manifest.json")
        let version = try XCTUnwrap(BundledBarApp.manifestVersion(try Data(contentsOf: manifest)))
        XCTAssertNotNil(version.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression), version)
    }

    // MARK: Home Assistant's word

    func testPresenceIsReadLikeTheAppReadsIt() throws {
        let p = try XCTUnwrap(BarHomePresence.parse(Data(#"{"home": true, "t": 1799999000}"#.utf8)))
        XCTAssertTrue(p.home)
        XCTAssertTrue(p.isFresh(now: now))
        XCTAssertFalse(p.isFresh(now: now.addingTimeInterval(1801)))
        XCTAssertEqual(BarHomePresence.parse(Data(#"{"home": false, "t": 1800000000}"#.utf8))?.home, false)
        XCTAssertNil(BarHomePresence.parse(Data(#"{"home": 1, "t": 1800000000}"#.utf8)), "home must be a boolean")
        XCTAssertNil(BarHomePresence.parse(Data(#"{"home": true, "t": "1800000000"}"#.utf8)), "t must be a number")
        XCTAssertNil(BarHomePresence.parse(Data("{}".utf8)))
    }

    // MARK: Installing

    func testInstallStagesInstallsThenLaunchesAndNothingElse() async throws {
        let bar = FakeBar()
        let steps = StepLog()
        let package = Data("package".utf8)
        let outcome = try await BarAppInstaller.run(bar, package: package) { await steps.add($0) }
        let calls = await bar.calls
        XCTAssertEqual(calls, ["stage 7 bytes", "install 42", "launch net.leozh.onair_home"])
        let reported = await steps.steps
        XCTAssertEqual(reported, [.stage, .install, .launch])
        XCTAssertEqual(outcome, BarAppInstaller.Outcome(version: "0.4.2", replaced: "0.4.1", launchProblem: nil))
    }

    func testInstallWithoutLaunchLeavesTheBarAlone() async throws {
        let bar = FakeBar()
        let steps = StepLog()
        let outcome = try await BarAppInstaller.run(bar, package: Data("package".utf8), launch: false) { await steps.add($0) }
        let calls = await bar.calls
        XCTAssertEqual(calls, ["stage 7 bytes", "install 42"], "no launch")
        let reported = await steps.steps
        XCTAssertEqual(reported, [.stage, .install])
        XCTAssertEqual(outcome, BarAppInstaller.Outcome(version: "0.4.2", replaced: "0.4.1", launched: false))
    }

    func testFailedUploadStopsBeforeInstalling() async {
        let bar = FakeBar(failing: "stage", error: OnAirError.http(409, #"{"error":"API version required by the application is not compatible with the firmware"}"#))
        do {
            _ = try await BarAppInstaller.run(bar, package: Data()) { _ in }
            XCTFail("should throw")
        } catch let failure as BarAppInstaller.Failure {
            XCTAssertEqual(failure.step, .stage)
            XCTAssertEqual(failure.localizedDescription,
                           "The bar didn't take On Air Home: API version required by the application is not compatible with the firmware (HTTP 409)")
        } catch { XCTFail("\(error)") }
        let calls = await bar.calls
        XCTAssertEqual(calls, ["stage 0 bytes"])
    }

    func testFailedInstallIsReportedAndNothingIsLaunched() async {
        let bar = FakeBar(failing: "install", error: OnAirError.http(400, #"{"error":"Invalid parameters"}"#))
        do {
            _ = try await BarAppInstaller.run(bar, package: Data("x".utf8)) { _ in }
            XCTFail("should throw")
        } catch let failure as BarAppInstaller.Failure {
            XCTAssertEqual(failure.step, .install)
        } catch { XCTFail("\(error)") }
        let calls = await bar.calls
        XCTAssertEqual(calls, ["stage 1 bytes", "install 42"])
    }

    func testFailedLaunchStillCountsAsInstalled() async throws {
        let bar = FakeBar(failing: "launch", error: OnAirError.http(409, #"{"error":"A higher-priority application is already running"}"#))
        let outcome = try await BarAppInstaller.run(bar, package: Data("x".utf8)) { _ in }
        XCTAssertEqual(outcome.version, "0.4.2")
        XCTAssertEqual(outcome.launchProblem, "A higher-priority application is already running (HTTP 409)")
    }

    func testAPackageForAnotherAppIsNeverInstalled() async {
        let bar = FakeBar(stagedID: "someone.else")
        do {
            _ = try await BarAppInstaller.run(bar, package: Data("x".utf8)) { _ in }
            XCTFail("should throw")
        } catch let failure as BarAppInstaller.Failure {
            XCTAssertEqual(failure.step, .stage)
        } catch { XCTFail("\(error)") }
        let calls = await bar.calls
        XCTAssertEqual(calls, ["stage 1 bytes"])
    }

    // MARK: Automatic updates

    func testAutomaticUpdateOnlyWhenInstalledAndOlder() {
        let auto = BarAppAutoUpdate()
        XCTAssertTrue(auto.isDue(.updateAvailable(installed: "0.4.0", bundled: "0.4.1"), enabled: true, now: now))
        XCTAssertFalse(auto.isDue(.updateAvailable(installed: "0.4.0", bundled: "0.4.1"), enabled: false, now: now), "switched off")
        XCTAssertFalse(auto.isDue(.notInstalled, enabled: true, now: now), "never installs it unasked")
        XCTAssertFalse(auto.isDue(.installed("0.4.1"), enabled: true, now: now), "already current")
        XCTAssertFalse(auto.isDue(.unreachable("timed out"), enabled: true, now: now))
        XCTAssertFalse(auto.isDue(.off, enabled: true, now: now))
        XCTAssertFalse(auto.isDue(.checking, enabled: true, now: now))
    }

    func testAutomaticUpdateRunsOncePerLaunchAndRetriesAfterAFailure() {
        let older = BarAppStatus.updateAvailable(installed: "0.4.0", bundled: "0.4.1")
        var auto = BarAppAutoUpdate()
        auto.record(success: false, now: now)
        XCTAssertFalse(auto.isDue(older, enabled: true, now: now.addingTimeInterval(60)), "waits after a failure")
        XCTAssertTrue(auto.isDue(older, enabled: true, now: now.addingTimeInterval(BarAppAutoUpdate.retryAfter)), "then tries again")
        auto.record(success: true, now: now.addingTimeInterval(BarAppAutoUpdate.retryAfter))
        XCTAssertFalse(auto.isDue(older, enabled: true, now: now.addingTimeInterval(86_400)), "at most once per launch")
    }
}

/// A bar that answers the apps API from memory and logs each call.
private actor FakeBar: BarAppsAPI {
    private(set) var calls: [String] = []
    private let failing: String?
    private let error: Error
    private let stagedID: String

    init(failing: String? = nil, error: Error = OnAirError.http(500, ""), stagedID: String = BarHome.appID) {
        self.failing = failing
        self.error = error
        self.stagedID = stagedID
    }

    func installedApps() async throws -> [BarAppInfo] {
        calls.append("list")
        return []
    }

    func stageApp(_ package: Data) async throws -> BarAppStage {
        calls.append("stage \(package.count) bytes")
        if failing == "stage" { throw error }
        return BarAppStage(installKey: 42, staged: BarAppInfo(id: stagedID, version: "0.4.2"),
                           installed: BarAppInfo(id: stagedID, version: "0.4.1"))
    }

    func installApp(key: Int) async throws {
        calls.append("install \(key)")
        if failing == "install" { throw error }
    }

    func launchApp(_ id: String) async throws {
        calls.append("launch \(id)")
        if failing == "launch" { throw error }
    }
}

private actor StepLog {
    private(set) var steps: [BarAppInstaller.Step] = []
    func add(_ step: BarAppInstaller.Step) { steps.append(step) }
}
