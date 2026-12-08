import Combine
import Foundation
import os

/// The bar calls On Air Home's installer makes: the apps API, and reading the app's ha.json.
public protocol OnAirHomeBar: BarAppsAPI {
    func readFile(_ path: String) async throws -> Data
}

extension BusyBarClient: OnAirHomeBar {}

/// What the installer needs from the rest of On Air. AppModel is the real one; the tests use a fake.
@MainActor
public protocol OnAirHomeHost: AnyObject {
    /// Screenshots with made-up data: never touch the bar.
    var isDemo: Bool { get }
    /// The tour has the bar.
    var tourActive: Bool { get }
    /// Changes with the bar's address and Drive switch, so a check runs at once.
    var barKey: String { get }
    /// Settings > BUSY Bar > Keep On Air Home up to date.
    var autoUpdatesOnAirHome: Bool { get }
    /// When the Mac sleeps or quits: hand over to On Air Home.
    var handsOverToOnAirHome: Bool { get set }
    /// The bar, when On Air drives one.
    func onAirHomeBar() -> (any OnAirHomeBar)?
    /// Lets a look upload under way finish: it writes into the folder an install replaces.
    func waitForHomeLook() async
    /// On Air Home was just installed and its folder is new: send state.json and the look again.
    func onAirHomeInstalled()
}

/// On Air Home, the bar's own app for Mac-off mode: finds out whether it's on the bar and which
/// version, installs or updates it from the copy inside On Air with one click (Settings > BUSY
/// Bar), and keeps it up to date. The API calls and their order are in BarAppInstaller.
///
/// It checks when On Air starts, every 30 minutes, when Settings > BUSY Bar opens, and when the
/// bar's address, Drive switch or access key change. It never quits or removes an app, never
/// installs On Air Home unasked, and doesn't run while the tour has the bar. A click starts the app
/// on the bar; an update on its own doesn't, so it never takes over what the bar is showing.
@MainActor
public final class OnAirHomeInstaller: ObservableObject {
    public enum Job: Equatable {
        case idle
        case running(String)
        case done(String)
        case failed(String)
    }

    /// What Home Assistant last told On Air Home (its ha.json on the bar).
    public enum Presence: Equatable {
        /// Not read: the bar is off or unreachable, or On Air Home isn't installed.
        case unknown
        /// No ha.json yet: Home Assistant's package hasn't written it.
        case none
        case word(BarHomePresence)
        case unreadable
    }

    @Published public private(set) var status: BarAppStatus = .off
    @Published public private(set) var presence: Presence = .unknown
    @Published public private(set) var job: Job = .idle

    /// The copy inside On Air.app, or, run from a clone, BarApp/pack.sh's package.
    public let bundled: BundledBarApp?

    public static let checkEvery: TimeInterval = 1800
    private let now: () -> Date
    private var due = Date.distantPast
    private var checking = false
    private var barKey: String?
    private var auto = BarAppAutoUpdate()
    private let log = Logger(subsystem: "net.leozh.OnAir", category: "home-app")

    public init(bundled: BundledBarApp?, now: @escaping () -> Date = { Date() }) {
        self.bundled = bundled
        self.now = now
    }

    public var isInstalling: Bool { if case .running = job { return true }; return false }

    /// Whether the main loop should check now: every 30 minutes, and at once after the bar's
    /// address or Drive switch changes.
    public func isCheckDue(_ host: any OnAirHomeHost) -> Bool {
        if host.barKey != barKey { barKey = host.barKey; due = .distantPast }
        return !host.isDemo && now() >= due && !checking && !isInstalling
    }

    /// From the main loop: a check when one is due (and the update it may bring).
    public func checkIfDue(_ host: any OnAirHomeHost) {
        guard isCheckDue(host) else { return }
        Task { await self.check(host) }
    }

    /// Settings opened, or a new access key saved.
    public func checkNow(_ host: any OnAirHomeHost) {
        guard !host.isDemo, !checking, !isInstalling else { return }
        Task { await self.check(host) }
    }

    public func check(_ host: any OnAirHomeHost) async {
        guard !host.isDemo, !checking, !isInstalling else { return }
        checking = true
        due = now().addingTimeInterval(Self.checkEvery)
        await refresh(host)
        checking = false
        if bundled != nil, !host.tourActive,
           auto.isDue(status, enabled: host.autoUpdatesOnAirHome, now: now()) {
            log.info("updating On Air Home on its own")
            await install(host, automatic: true)
        }
    }

    private func refresh(_ host: any OnAirHomeHost) async {
        guard let bar = host.onAirHomeBar() else { status = .off; presence = .unknown; return }
        if status == .off { status = .checking }
        do {
            status = BarAppStatus.from(apps: try await bar.installedApps(), bundled: bundled?.version)
        } catch {
            log.error("couldn't list the bar's apps: \(error.localizedDescription, privacy: .public)")
            status = .unreachable(BarApps.reason(error))
            presence = .unknown
            return
        }
        presence = status.installedVersion == nil ? .unknown : await Self.readPresence(bar)
    }

    private static func readPresence(_ bar: any OnAirHomeBar) async -> Presence {
        do {
            return BarHomePresence.parse(try await bar.readFile(BarHome.haPath)).map(Presence.word) ?? .unreadable
        } catch OnAirError.http {
            return .none   // the bar answers a missing file with an HTTP error
        } catch {
            return .unknown
        }
    }

    /// Stage and install the bundled copy, then put the theme's look back right away (the install
    /// wipes the app's folder). A click also starts the app and turns on handing over to On Air
    /// Home, which is what the app is for. An update on its own does neither: the bar runs the new
    /// version the next time it starts the app.
    public func install(_ host: any OnAirHomeHost, automatic: Bool = false) async {
        guard !isInstalling else { return }
        guard !host.tourActive else { job = .failed("The tour has the bar. Try again when it ends."); return }
        guard let bar = host.onAirHomeBar() else { job = .failed("Turn on Drive my BUSY Bar first."); return }
        guard let bundled, let package = try? Data(contentsOf: bundled.package) else {
            job = .failed("This copy of On Air doesn't carry On Air Home. Build it with scripts/build-app.sh.")
            return
        }
        job = .running(BarAppInstaller.Step.stage.label)
        await host.waitForHomeLook()
        do {
            let outcome = try await BarAppInstaller.run(bar, package: package, launch: !automatic) { step in
                await MainActor.run { self.job = .running(step.label) }
            }
            auto.record(success: true, now: now())
            host.onAirHomeInstalled()
            var handedOver = false
            if !automatic, !host.handsOverToOnAirHome {
                host.handsOverToOnAirHome = true
                handedOver = true
            }
            let said = Self.summary(outcome, handedOver: handedOver)
            job = .done(said)
            log.info("\(said, privacy: .public)")
        } catch {
            auto.record(success: false, now: now())
            job = .failed(error.localizedDescription)
            log.error("On Air Home install: \(error.localizedDescription, privacy: .public)")
        }
        await refresh(host)
    }

    /// The line under Status after an install that worked.
    public nonisolated static func summary(_ outcome: BarAppInstaller.Outcome, handedOver: Bool) -> String {
        var said = "Installed On Air Home \(outcome.version)."
        if let old = outcome.replaced {
            said = old == outcome.version ? "Reinstalled On Air Home \(old)."
                : Updates.isNewer(outcome.version, than: old) ? "Updated On Air Home from \(old) to \(outcome.version)."
                : "Replaced On Air Home \(old) with \(outcome.version)."
        }
        if handedOver { said += " When the Mac sleeps or quits, it now hands over to On Air Home." }
        if !outcome.launched {
            said += " The bar runs the new version the next time it starts the app."
        } else if let problem = outcome.launchProblem {
            said += " The bar didn't start it (\(problem)), so pick On Air Home in its APPS menu."
        }
        return said
    }

    /// Screenshots: a bar with the bundled version installed, and Home Assistant's state from a few minutes ago.
    public func applyDemo(now: Date) {
        status = .installed(bundled?.version ?? "0.4.1")
        presence = .word(BarHomePresence(home: true, at: now.addingTimeInterval(-240)))
        job = .idle
    }
}
