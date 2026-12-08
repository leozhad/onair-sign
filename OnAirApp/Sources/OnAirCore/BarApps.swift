import Foundation

/// One JavaScript app on the bar, as GET /api/apps/list and POST /api/apps/stage describe it
/// (the spec's AppInfo). Only the fields On Air uses; the rest are ignored.
public struct BarAppInfo: Equatable, Sendable {
    public let id: String
    public let name: String
    public let version: String

    public init(id: String, name: String = "", version: String) {
        self.id = id
        self.name = name
        self.version = version
    }

    init?(_ object: Any?) {
        guard let o = object as? [String: Any], let id = o["id"] as? String, !id.isEmpty,
              let version = o["version"] as? String else { return nil }
        self.init(id: id, name: o["name"] as? String ?? "", version: version)
    }
}

/// The reply to POST /api/apps/stage: the single-use key for the install, what was staged, and
/// what was installed with the same id before, if anything.
public struct BarAppStage: Equatable, Sendable {
    public let installKey: Int
    public let staged: BarAppInfo
    public let installed: BarAppInfo?

    public init(installKey: Int, staged: BarAppInfo, installed: BarAppInfo? = nil) {
        self.installKey = installKey
        self.staged = staged
        self.installed = installed
    }
}

/// Replies from the bar's apps API (firmware 1.5.1, HTTP API 27.16.0).
public enum BarApps {
    /// `{"apps": [AppInfo]}`. An entry without an id or version is skipped.
    public static func parseList(_ data: Data) throws -> [BarAppInfo] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = o["apps"] as? [Any] else { throw OnAirError.badReply("the bar's app list wasn't readable") }
        return apps.compactMap(BarAppInfo.init)
    }

    /// `{"result": "OK", "install_key": <integer>, "staged": AppInfo, "installed"?: AppInfo}`.
    public static func parseStage(_ data: Data) throws -> BarAppStage {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let key = o["install_key"] as? NSNumber, CFGetTypeID(key) != CFBooleanGetTypeID(),
              key.doubleValue == key.doubleValue.rounded(), let staged = BarAppInfo(o["staged"]) else {
            throw OnAirError.badReply("the bar's answer to the upload had no install key")
        }
        return BarAppStage(installKey: key.intValue, staged: staged, installed: BarAppInfo(o["installed"]))
    }

    /// The bar's own words for a failed call (its JSON `error`) and the HTTP status.
    public static func reason(_ error: Error) -> String {
        guard case OnAirError.http(let code, let body) = error else { return error.localizedDescription }
        if code == 401 { return "the bar refused the access key (HTTP 401). Check it above." }
        let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        let said = (object?["error"] as? String) ?? (object?["message"] as? String) ?? body
        return said.isEmpty ? "HTTP \(code)" : "\(said) (HTTP \(code))"
    }
}

/// The copy of On Air Home inside On Air.app (scripts/build-app.sh puts it in Resources/OnAirHome),
/// so On Air installs the version it was built with and never downloads one.
public struct BundledBarApp: Equatable, Sendable {
    public let package: URL
    public let version: String

    public static let folder = "OnAirHome"
    public static let packageName = "\(BarHome.appID).tgz"

    public init(package: URL, version: String) {
        self.package = package
        self.version = version
    }

    /// The version in the app's manifest.json; nil unless it is On Air Home's.
    public static func manifestVersion(_ data: Data) -> String? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              o["id"] as? String == BarHome.appID,
              let version = o["version"] as? String, !version.isEmpty else { return nil }
        return version
    }

    /// The package and its version in `resources/OnAirHome/`; nil when either is missing.
    public static func find(inResources resources: URL) -> BundledBarApp? {
        let dir = resources.appendingPathComponent(folder)
        let package = dir.appendingPathComponent(packageName)
        guard FileManager.default.fileExists(atPath: package.path),
              let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
              let version = manifestVersion(data) else { return nil }
        return BundledBarApp(package: package, version: version)
    }
}

/// Whether On Air Home is on the bar, and how its version compares with the one On Air carries.
public enum BarAppStatus: Equatable, Sendable {
    /// On Air doesn't drive the bar.
    case off
    case checking
    case unreachable(String)
    case notInstalled
    /// Installed, and not older than the bundled copy (or On Air carries none).
    case installed(String)
    case updateAvailable(installed: String, bundled: String)

    public static func from(apps: [BarAppInfo], bundled: String?, id: String = BarHome.appID) -> BarAppStatus {
        guard let app = apps.first(where: { $0.id == id }) else { return .notInstalled }
        if let bundled, Updates.isNewer(bundled, than: app.version) {
            return .updateAvailable(installed: app.version, bundled: bundled)
        }
        return .installed(app.version)
    }

    public var installedVersion: String? {
        switch self {
        case .installed(let v), .updateAvailable(let v, _): return v
        default: return nil
        }
    }
}

/// What Home Assistant last told On Air Home (its ha.json: `{"home": true, "t": <Unix seconds>}`).
public struct BarHomePresence: Equatable, Sendable {
    public let home: Bool
    public let at: Date

    /// The app ignores older state, as `HA_STALE_AFTER` in main.js does.
    public static let freshFor: TimeInterval = 1800

    public init(home: Bool, at: Date) {
        self.home = home
        self.at = at
    }

    /// The same checks the app makes: `home` a boolean and `t` a number.
    public static func parse(_ data: Data) -> BarHomePresence? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let home = o["home"] as? NSNumber, CFGetTypeID(home) == CFBooleanGetTypeID(),
              let t = o["t"] as? NSNumber, CFGetTypeID(t) != CFBooleanGetTypeID() else { return nil }
        return BarHomePresence(home: home.boolValue, at: Date(timeIntervalSince1970: t.doubleValue))
    }

    public func isFresh(now: Date) -> Bool { abs(now.timeIntervalSince(at)) <= Self.freshFor }
}

/// The apps API calls an install uses. There is deliberately no quit or remove: installing On Air
/// Home never stops or deletes another app.
public protocol BarAppsAPI: Sendable {
    func installedApps() async throws -> [BarAppInfo]
    func stageApp(_ package: Data) async throws -> BarAppStage
    func installApp(key: Int) async throws
    func launchApp(_ id: String) async throws
}

extension BusyBarClient: BarAppsAPI {}

/// Installs or updates On Air Home: stage, install, then (unless told not to) launch.
public enum BarAppInstaller {
    public enum Step: Equatable, Sendable {
        case stage, install, launch

        public var label: String {
            switch self {
            case .stage: return "Sending On Air Home to the bar…"
            case .install: return "Installing On Air Home…"
            case .launch: return "Starting On Air Home…"
            }
        }

        var failure: String {
            switch self {
            case .stage: return "The bar didn't take On Air Home"
            case .install: return "The bar couldn't install On Air Home"
            case .launch: return "The bar didn't start On Air Home"
            }
        }
    }

    public struct Failure: LocalizedError, Equatable {
        public let step: Step
        public let reason: String
        public var errorDescription: String? { "\(step.failure): \(reason)" }
    }

    public struct Outcome: Equatable, Sendable {
        /// The version now installed.
        public let version: String
        /// The version it replaced, if any.
        public let replaced: String?
        /// Whether the bar was asked to start it.
        public let launched: Bool
        /// Asked to start it, but the bar didn't (a BUSY session is on, say): why.
        public let launchProblem: String?

        public init(version: String, replaced: String?, launched: Bool = true, launchProblem: String? = nil) {
            self.version = version
            self.replaced = replaced
            self.launched = launched
            self.launchProblem = launchProblem
        }
    }

    /// Runs the steps, reporting each before it starts. Without `launch` it stops after the
    /// install and leaves whatever the bar shows alone. A failed upload or install throws
    /// `Failure`; a failed launch doesn't, since the app is installed and the bar's APPS menu can
    /// start it. A package that isn't `appID` is never installed.
    public static func run(_ api: some BarAppsAPI, package: Data, appID: String = BarHome.appID, launch: Bool = true,
                           progress: @Sendable (Step) async -> Void) async throws -> Outcome {
        await progress(.stage)
        let stage: BarAppStage
        do { stage = try await api.stageApp(package) } catch { throw Failure(step: .stage, reason: BarApps.reason(error)) }
        guard stage.staged.id == appID else {
            throw Failure(step: .stage, reason: "the package is \(stage.staged.id), not \(appID)")
        }
        await progress(.install)
        do { try await api.installApp(key: stage.installKey) } catch { throw Failure(step: .install, reason: BarApps.reason(error)) }
        guard launch else { return Outcome(version: stage.staged.version, replaced: stage.installed?.version, launched: false) }
        await progress(.launch)
        var launchProblem: String?
        do { try await api.launchApp(appID) } catch { launchProblem = BarApps.reason(error) }
        return Outcome(version: stage.staged.version, replaced: stage.installed?.version, launchProblem: launchProblem)
    }
}

/// When to update On Air Home without being asked: only when it is installed and On Air carries
/// a newer version, at most once per launch, and after a failure not again for `retryAfter`.
/// It never installs On Air Home on a bar that doesn't have it.
public struct BarAppAutoUpdate: Equatable, Sendable {
    public private(set) var updated = false
    public private(set) var retryAt = Date.distantPast
    public static let retryAfter: TimeInterval = 1800

    public init() {}

    public func isDue(_ status: BarAppStatus, enabled: Bool, now: Date) -> Bool {
        guard enabled, !updated, now >= retryAt, case .updateAvailable = status else { return false }
        return true
    }

    public mutating func record(success: Bool, now: Date) {
        if success { updated = true } else { retryAt = now.addingTimeInterval(Self.retryAfter) }
    }
}
