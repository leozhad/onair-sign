import Foundation
import OnAirCore
import os

/// On Air Home, the bar's own app for Mac-off mode: finds out whether it's on the bar and which
/// version, installs or updates it from the copy inside On Air with one click (Settings > BUSY
/// Bar), and keeps it up to date. The API calls and their order are in BarAppInstaller.
///
/// It checks when On Air starts, every 30 minutes, when Settings > BUSY Bar opens, and when the
/// bar's address, Drive switch or access key change. It never quits or removes an app, never
/// installs On Air Home unasked, and doesn't run while the tour has the bar.
@MainActor
final class OnAirHomeInstaller: ObservableObject {
    enum Job: Equatable {
        case idle
        case running(String)
        case done(String)
        case failed(String)
    }

    /// What Home Assistant last told On Air Home (its ha.json on the bar).
    enum Presence: Equatable {
        /// Not read: the bar is off or unreachable, or On Air Home isn't installed.
        case unknown
        /// No ha.json yet: Home Assistant's package hasn't written it.
        case none
        case word(BarHomePresence)
        case unreadable
    }

    @Published private(set) var status: BarAppStatus = .off
    @Published private(set) var presence: Presence = .unknown
    @Published private(set) var job: Job = .idle

    /// The copy inside On Air.app, or, run from a clone, BarApp/pack.sh's package.
    let bundled: BundledBarApp? = OnAirHomeInstaller.findBundled()

    static let checkEvery: TimeInterval = 1800
    private var due = Date.distantPast
    private var checking = false
    private var barKey: String?
    private var auto = BarAppAutoUpdate()
    private let log = Logger(subsystem: "net.leozh.OnAir", category: "home-app")

    var isInstalling: Bool { if case .running = job { return true }; return false }

    private static func findBundled() -> BundledBarApp? {
        if let resources = Bundle.main.resourceURL, let found = BundledBarApp.find(inResources: resources) { return found }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let package = root.appendingPathComponent("build/\(BundledBarApp.packageName)")
        guard FileManager.default.fileExists(atPath: package.path),
              let data = try? Data(contentsOf: root.appendingPathComponent("BarApp/\(BarHome.appID)/appmeta/manifest.json")),
              let version = BundledBarApp.manifestVersion(data) else { return nil }
        return BundledBarApp(package: package, version: version)
    }

    /// From the main loop: a check when one is due (and the update it may bring).
    func checkIfDue(model: AppModel, now: Date) {
        let key = "\(Prefs.bool(Prefs.Key.barEnabled))|\(Prefs.string(Prefs.Key.barHost))"
        if key != barKey { barKey = key; due = .distantPast }
        guard now >= due, !checking, !isInstalling else { return }
        Task { await self.check(model: model) }
    }

    /// Settings opened, or a new access key saved.
    func checkNow(model: AppModel) {
        guard !model.isDemo, !checking, !isInstalling else { return }
        Task { await self.check(model: model) }
    }

    func check(model: AppModel) async {
        guard !checking, !isInstalling else { return }
        checking = true
        due = Date().addingTimeInterval(Self.checkEvery)
        await refresh(model)
        checking = false
        if bundled != nil, !model.tourActive,
           auto.isDue(status, enabled: Prefs.bool(Prefs.Key.barAppAutoUpdate), now: Date()) {
            log.info("updating On Air Home on its own")
            await install(model: model, automatic: true)
        }
    }

    private func refresh(_ model: AppModel) async {
        guard let bar = model.barClient() else { status = .off; presence = .unknown; return }
        if status == .off { status = .checking }
        do {
            status = BarAppStatus.from(apps: try await bar.installedApps(), bundled: bundled?.version)
        } catch {
            log.error("couldn't list the bar's apps: \(error.localizedDescription, privacy: .public)")
            status = .unreachable(BarApps.reason(error))
            presence = .unknown
            return
        }
        presence = status.installedVersion == nil ? .unknown : await readPresence(bar)
    }

    private func readPresence(_ bar: BusyBarClient) async -> Presence {
        do {
            return BarHomePresence.parse(try await bar.readFile(BarHome.haPath)).map(Presence.word) ?? .unreadable
        } catch OnAirError.http {
            return .none   // the bar answers a missing file with an HTTP error
        } catch {
            return .unknown
        }
    }

    /// Stage, install and start the bundled copy, then put the theme's look back right away (the
    /// install wipes the app's folder). A click also turns on handing over to On Air Home, which
    /// is what the app is for; an automatic update leaves that setting alone.
    func install(model: AppModel, automatic: Bool = false) async {
        guard !isInstalling else { return }
        guard !model.tourActive else { job = .failed("The tour has the bar. Try again when it ends."); return }
        guard let bar = model.barClient() else { job = .failed("Turn on Drive my BUSY Bar first."); return }
        guard let bundled, let package = try? Data(contentsOf: bundled.package) else {
            job = .failed("This copy of On Air doesn't carry On Air Home. Build it with scripts/build-app.sh.")
            return
        }
        job = .running(BarAppInstaller.Step.stage.label)
        // A look upload under way writes into the folder the install replaces: let it finish.
        await model.homeLook.waitUntilIdle()
        do {
            let outcome = try await BarAppInstaller.run(bar, package: package) { step in
                await MainActor.run { self.job = .running(step.label) }
            }
            auto.record(success: true, now: Date())
            model.onAirHomeInstalled()
            var said = "Installed On Air Home \(outcome.version)."
            if let old = outcome.replaced {
                said = old == outcome.version ? "Reinstalled On Air Home \(old)."
                    : Updates.isNewer(outcome.version, than: old) ? "Updated On Air Home from \(old) to \(outcome.version)."
                    : "Replaced On Air Home \(old) with \(outcome.version)."
            }
            if !automatic, !Prefs.bool(Prefs.Key.macOffMode) {
                Prefs.set(Prefs.Key.macOffMode, true)
                said += " When the Mac sleeps or quits, it now hands over to On Air Home."
            }
            if let problem = outcome.launchProblem {
                said += " The bar didn't start it (\(problem)), so pick On Air Home in its APPS menu."
            }
            job = .done(said)
            log.info("\(said, privacy: .public)")
            Task { await model.tick() }   // the heartbeat and the theme's look go out now
        } catch {
            auto.record(success: false, now: Date())
            job = .failed(error.localizedDescription)
            log.error("On Air Home install: \(error.localizedDescription, privacy: .public)")
        }
        await refresh(model)
    }

    /// Screenshots: a bar with the bundled version installed, and Home Assistant's word from a few minutes ago.
    func applyDemo(now: Date) {
        status = .installed(bundled?.version ?? "0.4.1")
        presence = .word(BarHomePresence(home: true, at: now.addingTimeInterval(-240)))
        job = .idle
    }
}
