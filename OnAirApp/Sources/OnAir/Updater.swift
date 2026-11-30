import AppKit
import OnAirCore
import os
import Security

/// Checks GitHub Releases once a day (and on request), and installs a new version in place:
/// download, check the signature matches this app's developer, swap the bundle, open it again.
@MainActor
final class Updater: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case upToDate(Date)
        case available(Updates.Release)
        case installing(String)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    private var token: String?
    private let log = Logger(subsystem: "net.leozh.OnAir", category: "updates")

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var available: Updates.Release? {
        if case .available(let r) = state { return r }
        return nil
    }

    var statusText: String {
        switch state {
        case .idle:
            if let last = Prefs.date(Prefs.Key.updateCheckedAt) {
                return "On Air \(Self.currentVersion). Last checked \(last.formatted(date: .abbreviated, time: .shortened))."
            }
            return "On Air \(Self.currentVersion)."
        case .checking: return "Checking for updates…"
        case .upToDate: return "On Air \(Self.currentVersion) is the newest version."
        case .available(let r): return "On Air \(r.version) is available. You have \(Self.currentVersion)."
        case .installing(let step): return step
        case .failed(let why): return why
        }
    }

    /// Called from the main loop: checks once a day when automatic checks are on.
    func checkIfDue() {
        guard Prefs.bool(Prefs.Key.updateAutoCheck), state != .checking else { return }
        if case .installing = state { return }
        let last = Prefs.date(Prefs.Key.updateCheckedAt) ?? .distantPast
        guard Date().timeIntervalSince(last) > 86_400 else { return }
        Task { await check(userAsked: false) }
    }

    func check(userAsked: Bool) async {
        state = .checking
        do {
            let (release, token) = try await Updates.latest()
            self.token = token
            Prefs.set(Prefs.Key.updateCheckedAt, Date())
            guard let release, Updates.isNewer(release.version, than: Self.currentVersion) else {
                state = .upToDate(Date())
                return
            }
            // An automatic check stays quiet about a version you chose to skip.
            if !userAsked, Prefs.string(Prefs.Key.updateSkipped) == release.version {
                state = .idle
                return
            }
            state = .available(release)
            if userAsked { confirmInstall(release) }
        } catch {
            log.error("update check failed: \(error.localizedDescription, privacy: .public)")
            state = userAsked ? .failed("Couldn't check for updates: \(error.localizedDescription)") : .idle
        }
    }

    /// The standard update question, with the release notes.
    func confirmInstall(_ release: Updates.Release) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "A new version of On Air is available"
        alert.informativeText = "On Air \(release.version) is available. You have \(Self.currentVersion). On Air will quit, install it, and open again."
        alert.addButton(withTitle: "Install and Relaunch")
        alert.addButton(withTitle: "Not Now")
        alert.addButton(withTitle: "Skip This Version")
        let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 160))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            let text = NSTextView(frame: scroll.bounds)
            text.isEditable = false
            text.autoresizingMask = [.width]
            text.textContainerInset = NSSize(width: 6, height: 6)
            if let styled = try? AttributedString(markdown: notes, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                text.textStorage?.setAttributedString(NSAttributedString(styled))
            } else {
                text.string = notes
            }
            text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            text.textColor = .labelColor
            scroll.documentView = text
            alert.accessoryView = scroll
        }
        switch alert.runModal() {
        case .alertFirstButtonReturn: Task { await install(release) }
        case .alertThirdButtonReturn:
            Prefs.set(Prefs.Key.updateSkipped, release.version)
            state = .idle
        default: break
        }
    }

    func install(_ release: Updates.Release) async {
        let fm = FileManager.default
        let current = Bundle.main.bundleURL
        guard !current.path.contains("/AppTranslocation/") else {
            return fail("Move On Air to your Applications folder, open it from there, then try again.")
        }
        guard fm.isWritableFile(atPath: current.deletingLastPathComponent().path) else {
            return fail("On Air can't replace itself in \(current.deletingLastPathComponent().path). Download the new version from GitHub instead.")
        }
        let work = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("net.leozh.OnAir/Updates/\(release.version)", isDirectory: true)
        try? fm.removeItem(at: work)
        do {
            state = .installing("Downloading On Air \(release.version)…")
            let zip = try await Updates.download(release, token: token, to: work)
            state = .installing("Checking the download…")
            let unzipped = work.appendingPathComponent("app", isDirectory: true)
            try run("/usr/bin/ditto", ["-x", "-k", zip.path, unzipped.path])
            guard let app = try fm.contentsOfDirectory(at: unzipped, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "app" }) else { return fail("The download has no app in it.") }
            if let problem = Self.verify(app, version: release.version) { return fail(problem) }
            state = .installing("Installing…")
            try relaunch(replacing: current, with: app)
        } catch {
            fail("Couldn't install the update: \(error.localizedDescription)")
        }
    }

    private func fail(_ why: String) {
        log.error("update failed: \(why, privacy: .public)")
        state = .failed(why)
    }

    /// The new app must be signed by the same developer as this one (its designated requirement),
    /// be On Air, and be the version the release says.
    static func verify(_ app: URL, version: String) -> String? {
        var me: SecCode?
        var staticMe: SecStaticCode?
        var requirement: SecRequirement?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &staticMe) == errSecSuccess, let staticMe,
              SecCodeCopyDesignatedRequirement(staticMe, [], &requirement) == errSecSuccess, let requirement else {
            return "This copy of On Air can't check signatures. Download the new version from GitHub."
        }
        var info: CFDictionary?
        if SecCodeCopySigningInformation(staticMe, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
           (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] == nil {
            return "This copy of On Air isn't signed with a Developer ID, so it can't update itself. Download the new version from GitHub."
        }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
            return "The download isn't a signed app."
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else {
            return "The download isn't signed by On Air's developer, so On Air didn't install it."
        }
        guard let bundle = Bundle(url: app), bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version else {
            return "The download isn't On Air \(version)."
        }
        return nil
    }

    /// A small script waits for On Air to quit, swaps the app (putting the old one back if the
    /// copy fails), and opens the new one.
    private func relaunch(replacing current: URL, with new: URL) throws {
        let script = """
        pid="$1"; new="$2"; dest="$3"
        while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
        old="$dest.previous"
        rm -rf "$old"
        if mv "$dest" "$old" && /usr/bin/ditto "$new" "$dest"; then
          rm -rf "$old"
        else
          rm -rf "$dest"; mv "$old" "$dest"
        fi
        /usr/bin/open "$dest"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "onair-update", String(ProcessInfo.processInfo.processIdentifier), new.path, current.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        log.info("installing update, quitting")
        // Quit from the run loop, not from inside this task. terminate waits for
        // applicationShouldTerminate's reply, which comes from a main-actor task, and the main
        // queue doesn't start that task while this one is still running: On Air would never quit,
        // and the swap would wait for ever.
        RunLoop.main.perform { NSApp.terminate(nil) }
    }

    private func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw OnAirError.badReply("\(tool) failed") }
    }
}
