import Foundation
import OnAirCore

/// AppModel is what On Air Home's installer (OnAirCore/OnAirHomeInstaller.swift) works through:
/// the bar, Settings' switches, the theme's look and the main loop.
extension AppModel: OnAirHomeHost {
    var barKey: String { "\(Prefs.bool(Prefs.Key.barEnabled))|\(Prefs.string(Prefs.Key.barHost))" }

    var autoUpdatesOnAirHome: Bool { Prefs.bool(Prefs.Key.barAppAutoUpdate) }

    var handsOverToOnAirHome: Bool {
        get { Prefs.bool(Prefs.Key.macOffMode) }
        set { Prefs.set(Prefs.Key.macOffMode, newValue) }
    }

    func onAirHomeBar() -> (any OnAirHomeBar)? { barClient() }

    func waitForHomeLook() async { await homeLook.waitUntilIdle() }

    /// The copy inside On Air.app, or, run from a clone, BarApp/pack.sh's package.
    static func bundledOnAirHome() -> BundledBarApp? {
        if let resources = Bundle.main.resourceURL, let found = BundledBarApp.find(inResources: resources) { return found }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let package = root.appendingPathComponent("build/\(BundledBarApp.packageName)")
        guard FileManager.default.fileExists(atPath: package.path),
              let data = try? Data(contentsOf: root.appendingPathComponent("BarApp/\(BarHome.appID)/appmeta/manifest.json")),
              let version = BundledBarApp.manifestVersion(data) else { return nil }
        return BundledBarApp(package: package, version: version)
    }
}
