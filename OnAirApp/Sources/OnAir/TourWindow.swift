import AppKit
import OnAirCore
import SwiftUI

/// The tour's window: opened from Take the Tour… in the menu or Settings, full screen capable.
/// While it's open On Air shows in the Dock and the app switcher, so the panel can go full
/// screen in its own space; it goes back to the menu bar only when the window closes.
@MainActor
final class TourController: NSObject, NSWindowDelegate {
    static let shared = TourController()
    /// The controller, if the tour has been opened since On Air started.
    private(set) static var loaded: TourController?

    let runner = TourRunner(model: .shared)
    private var window: NSWindow?

    private override init() {
        super.init()
        Self.loaded = self
    }

    func show() {
        runner.refresh()
        if window == nil { window = makeWindow() }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func toggleFullScreen() { window?.toggleFullScreen(nil) }

    /// Before quitting or sleeping: halts a tour and waits until the bar is On Air's again.
    static func haltIfRunning(waiting seconds: Double = 3) async {
        guard let tour = loaded, tour.runner.isBusy else { return }
        await tour.runner.haltAndWait(seconds: seconds)
    }

    /// Closing the window halts the tour, so the bar is never left without a way to stop it.
    func windowWillClose(_ notification: Notification) {
        runner.halt()
        NSApp.setActivationPolicy(.accessory)
    }

    private func makeWindow() -> NSWindow {
        let size = PanelRoot.design
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "On Air Tour"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.backgroundColor = .black
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.fullScreenPrimary]
        w.contentAspectRatio = size
        w.contentMinSize = NSSize(width: size.width * 0.7, height: size.height * 0.7)
        w.contentView = NSHostingView(rootView: PanelRoot(runner: runner) { [weak self] in self?.toggleFullScreen() })
        w.delegate = self
        w.center()
        w.setFrameAutosaveName("OnAirTourPanel")
        return w
    }

    // MARK: Snapshots

    /// `OnAir --tour-snapshot PATH [--snapshot-step N] [--snapshot-size WxH]` draws the panel to a
    /// PNG without the bar, Home Assistant or the Keychain (`--demo` is implied). Set the
    /// narration with `-tourAudience guest -tourGuestName Sam` (this run only). See
    /// scripts/tour-snapshot.sh.
    static func writeSnapshot(to url: URL, arguments args: [String]) async {
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        let runner = TourRunner(model: .shared, demo: true)
        await runner.checkBar()
        await runner.pollVolume()
        if let n = value("--snapshot-step").flatMap(Int.init) { runner.pose(step: n) }
        let size = value("--snapshot-size").map { $0.split(separator: "x").compactMap { Double($0) } }
            .flatMap { $0.count == 2 ? CGSize(width: $0[0], height: $0[1]) : nil } ?? PanelRoot.design
        let view = NSHostingView(rootView: PanelRoot(runner: runner).frame(width: size.width, height: size.height))
        view.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 1_500_000_000)   // let the animation run a little
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("Saved \(url.path)")
    }
}

/// Settings > BUSY Bar > Tour: who the tour speaks to, and your own sounds.
struct TourSettingsSection: View {
    @AppStorage(TourPrefs.audience) private var audience = "me"
    @AppStorage(TourPrefs.guestName) private var guest = ""
    @AppStorage(TourPrefs.ownerName) private var owner = ""

    var body: some View {
        Section {
            Picker("Narrate", selection: $audience) {
                Text("For me").tag("me")
                Text("For someone else").tag("guest")
            }
            if audience == "guest" {
                TextField("Guest's name", text: $guest, prompt: Text("Their name"))
                TextField("Your name", text: $owner, prompt: Text(TourPrefs.defaultOwner.isEmpty ? "Your first name" : TourPrefs.defaultOwner))
            }
            DisclosureGroup("Your own sounds") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Add sound files to Sounds/<theme>, such as Sounds/tng: alert.wav plays instead of that theme's alert, in the tour and before spoken page alerts, intro.wav plays when the tour presents the theme (an intro.json such as {\"leadIn\": 0.5, \"voiceAt\": 5.8, \"duck\": 0.35} waits first, starts the voice over the sound, and lowers the sound under it), and tng/transporter.wav plays for the beam-out. MP3, M4A and AIFF work too. The Sounds folder is in ~/Library/Application Support/On Air.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Open Sounds Folder") { Self.openSoundsFolder() }
                        .help("Add your own alert and beam-out sounds")
                }
                .padding(.top, 4)
            }
            HStack {
                Spacer()
                Button("Take the Tour…") { TourController.shared.show() }
            }
        } header: {
            Text("Tour")
        } footer: {
            Footer("The tour shows each screen on the BUSY Bar and explains it, in the voice On Air uses for the bar's speaker. For someone else, it welcomes them by name and speaks of you by yours. Its volume, and where its house-speaker demo plays, are in Settings > Sound & Alerts.")
        }
    }

    /// Makes the Sounds folder, with one folder per built-in theme, and shows it in Finder.
    static func openSoundsFolder() {
        let folder = TourPrefs.soundsFolder
        for slug in TourScript.themes {
            try? FileManager.default.createDirectory(at: folder.appendingPathComponent(slug, isDirectory: true),
                                                     withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(folder)
    }
}
