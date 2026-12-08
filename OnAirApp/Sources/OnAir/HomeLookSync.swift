import Foundation
import OnAirCore
import os

/// Mac-off mode: keeps the current theme's idle screen (BarHomeLook) in On Air Home's own folder
/// on the bar, so the app shows that theme while the Mac is off.
///
/// It uploads only when the look changes (theme, idle words, tag or icon), when Mac-off mode is
/// turned on, at start when the bar doesn't already hold this look, and when a check every ten
/// minutes (one small read) finds the files gone (reinstalling the app wipes its folder), and at
/// once after On Air installs or updates the app itself (`forget()`).
/// Uploads go to the slot state.json doesn't name, so they never overwrite what the app may be
/// playing, stand-in included. Everything here is best effort: a failure is logged and tried
/// again a minute later, and never holds up On Air's screen.
@MainActor
final class HomeLookSync {
    private(set) var look: BarHomeLook?
    private var inputKey = ""
    /// The look the bar holds, and in which slot.
    private var onBar: (key: String, dir: String)?
    private var checkedAt = Date.distantPast
    private var retryAt = Date.distantPast
    private var firstTry: Date?
    /// True while it reads or writes the app's folder.
    private(set) var busy = false
    private let log = Logger(subsystem: "net.leozh.OnAir", category: "home-look")

    static let checkEvery: TimeInterval = 600
    static let retryAfter: TimeInterval = 60
    /// Before its first upload after On Air starts (when it can't know which slot the app plays),
    /// the app has read the new state.json, which names no look yet (it reads it every 15 s), and
    /// moved to its TNG stand-in, or On Air's own screen has replaced it.
    static let settle: TimeInterval = 30

    /// Builds the look again, and looks at the bar again.
    func reset() {
        inputKey = ""
        checkedAt = .distantPast
    }

    /// On Air Home was installed again, which empties its folder: the bar holds no look now, so
    /// state.json names none until the next sync puts it back. With a known slot that's at once,
    /// into the other slot, which the app can't be playing; without one, after the usual settle.
    func forget() {
        if let dir = onBar?.dir { onBar = ("", dir) } else { firstTry = nil }
        checkedAt = .distantPast
        retryAt = .distantPast
    }

    /// Waits for a sync under way to finish (an install would wipe its files midway), up to a minute.
    func waitUntilIdle() async {
        var tries = 0
        while busy, tries < 240 {
            tries += 1
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    /// state.json's `look`: only once the bar holds the current look.
    var stateField: [String: Any]? {
        guard let look, let onBar, onBar.key == look.key else { return nil }
        return look.state(dir: onBar.dir)
    }

    /// True when it put a new look on the bar, so state.json should go out again now.
    func sync(_ bar: BusyBarClient, inputKey key: String, build: () -> BarHomeLook, now: Date) async -> Bool {
        if firstTry == nil { firstTry = now }
        guard now >= retryAt else { return false }
        if onBar == nil, let firstTry, now < firstTry.addingTimeInterval(Self.settle) { return false }
        if key != inputKey || look == nil { look = build(); inputKey = key }
        guard let look else { return false }
        if let onBar, onBar.key == look.key, now.timeIntervalSince(checkedAt) < Self.checkEvery { return false }
        let home = BusyBarClient(host: bar.host, accessKey: bar.accessKey, application: BarHome.appID)
        busy = true
        defer { busy = false }
        do {
            // Already there? (After a restart, a theme switched back, or the half-hourly check.)
            let dirs = onBar.map { known in [known.dir] + BarHomeLook.slots.filter { $0 != known.dir } } ?? BarHomeLook.slots
            for dir in dirs {
                if try await home.lookKey(in: dir) == look.key {
                    onBar = (look.key, dir)
                    checkedAt = now
                    return false
                }
            }
            // The other slot from the one state.json last named, so a Mac that sleeps mid-upload
            // leaves the app a whole look.
            let dir = BarHomeLook.slots.first { $0 != onBar?.dir } ?? BarHomeLook.slots[0]
            for file in look.files { try await home.uploadAsset(dir + file.name, data: file.data) }
            let marker = try JSONSerialization.data(withJSONObject: ["key": look.key])
            try await home.uploadAsset(dir + BarHomeLook.marker, data: marker)
            onBar = (look.key, dir)
            checkedAt = now
            let bytes = look.files.reduce(marker.count) { $0 + $1.data.count }
            log.info("home look \(look.key, privacy: .public): \(look.files.count + 1) files, \(bytes) bytes in \(dir, privacy: .public)")
            return true
        } catch {
            log.error("home look: \(error.localizedDescription, privacy: .public)")
            retryAt = now.addingTimeInterval(Self.retryAfter)
            return false
        }
    }
}

extension BusyBarClient {
    /// The key in a slot's marker file; nil when the slot is empty or holds something else.
    func lookKey(in dir: String) async throws -> String? {
        do {
            let data = try await readFile("/ext/user_assets/\(BarHome.appID)/\(dir)\(BarHomeLook.marker)")
            return (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["key"] as? String
        } catch OnAirError.http {
            return nil   // no such file
        }
    }
}

extension AppModel {
    /// Mac-off mode: keeps the theme's idle screen in On Air Home's folder. True when it uploaded.
    func syncHomeLook(_ bar: BusyBarClient, _ now: Date) async -> Bool {
        let idleText = Prefs.string(Prefs.Key.idleText), idleTag = Prefs.string(Prefs.Key.idleTag)
        let iconPath = Prefs.string(Prefs.Key.idleIconPath)
        let guestOn = Prefs.bool(Prefs.Key.guestMode)
        let guestName = Prefs.string(Prefs.Key.guestName)
        let theme = self.theme, icons = self.icons
        let key = [theme.slug, "\(themes.themes.count)", idleText, idleTag, iconPath,
                   guestOn ? "guest:\(guestName)" : ""].joined(separator: "|")
        return await homeLook.sync(bar, inputKey: key, build: {
            BarHomeLook.build(SignInput(
                now: now, call: nil, callUntil: nil, next: nil, nextTitle: nil, focus: .off, showFocus: false,
                showNext: false, showTitles: false, soonWindow: 0, nextWindow: 0, isHome: true, paused: false,
                alternate: false, theme: theme, idleText: idleText, idleTag: idleTag, customIdleIcon: !iconPath.isEmpty),
                icons: icons, guestName: guestOn ? guestName : nil)
        }, now: now)
    }
}
