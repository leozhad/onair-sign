import AppKit
import OnAirCore
import os

/// The tour's own settings (Settings > BUSY Bar > Tour, and the tour panel).
@MainActor
enum TourPrefs {
    /// "me" (the default) narrates to you; "guest" narrates to someone else on your behalf.
    static let audience = "tourAudience"
    static let guestName = "tourGuestName"
    /// Empty: your first name, from macOS.
    static let ownerName = "tourOwnerName"
    /// The bar's speaker volume during the tour. On Air puts the bar's own volume back after.
    static let volume = "tourVolume"
    static let defaultVolume = 100

    /// Your first name, from macOS. Screenshots use a made-up one.
    static var defaultOwner: String {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--demo") || args.contains("--tour-snapshot") { return "Alex" }
        return TourAudience.firstName(of: NSFullUserName())
    }

    static var forGuest: Bool { UserDefaults.standard.string(forKey: audience) == "guest" }

    static var current: TourAudience {
        guard forGuest else { return .me }
        let d = UserDefaults.standard
        let owner = TourAudience.clean(d.string(forKey: ownerName) ?? "")
        return .guest(name: d.string(forKey: guestName) ?? "", owner: owner.isEmpty ? defaultOwner : owner)
    }

    /// Your own sound files: Sounds/<theme>/alert.wav, and Sounds/tng/transporter.wav for the beam-out.
    static var soundsFolder: URL { AppModel.supportDir.appendingPathComponent("Sounds", isDirectory: true) }
    /// The narration, made once per voice and line.
    static var cacheFolder: URL { AppModel.supportDir.appendingPathComponent("Tour", isDirectory: true) }
}

/// Plays the tour on the BUSY Bar, inside On Air, and reports where it is for the panel. On Air
/// stops drawing and announcing while the tour has the bar (its Mac-off heartbeat keeps going),
/// and gets the bar back when the tour ends, is halted, or On Air quits.
@MainActor
final class TourRunner: ObservableObject {
    enum Phase: Equatable { case standby, preparing, running, halting, done, halted, failed(String) }

    @Published private(set) var phase: Phase = .standby
    @Published private(set) var current: Int?
    @Published private(set) var stepStarted = Date()
    @Published private(set) var preview: TourClip?
    @Published private(set) var detail = ""
    @Published private(set) var barVersion: String?
    /// When the tour began speaking, and how long it runs (known once it's loaded).
    @Published private(set) var startedAt: Date?
    @Published private(set) var plannedSeconds: Double?
    /// How long the last tour ran, when it finished or was halted.
    @Published private(set) var lastRunSeconds: Double?
    /// The run time worked out from the saved narration, before anything is loaded.
    @Published private(set) var estimate: Double?
    /// How much of the display is loaded on the bar, 0 to 1, while the tour loads.
    @Published private(set) var loadProgress = 0.0
    /// The bar's speaker volume as the bar reports it, and the volume the tour plays at.
    @Published private(set) var barVolume: Int?
    @Published private(set) var tourVolume: Int
    /// The script for the chosen audience, and the panel's list of steps.
    @Published private(set) var lines: [TourLine] = []
    @Published private(set) var steps: [TourStep] = []
    @Published private(set) var audience: TourAudience = .me

    private let model: AppModel
    /// Screenshots: no bar, no Home Assistant, no Keychain.
    let demo: Bool
    private let cache: TourAudioCache
    private let macSpeaker = MacSpeaker()
    private let log = Logger(subsystem: "net.leozh.OnAir", category: "tour")
    private var haltRequested = false
    private var polling = false

    var isBusy: Bool { [.preparing, .running, .halting].contains(phase) }

    init(model: AppModel, demo: Bool = false) {
        self.model = model
        self.demo = demo
        cache = TourAudioCache(folder: TourPrefs.cacheFolder)
        let saved = UserDefaults.standard.object(forKey: TourPrefs.volume) as? Int
        tourVolume = min(100, max(0, saved ?? TourPrefs.defaultVolume))
        refresh()
    }

    // MARK: What the panel shows

    /// Who the panel says the tour speaks to.
    var audienceText: String {
        switch audience {
        case .me: return "You"
        case .guest(let name, _): return TourAudience.clean(name).isEmpty ? "A guest" : TourAudience.clean(name)
        }
    }

    /// The house speakers the tour's demo warning plays on (the Tour row in Settings > Sound & Alerts):
    /// Home Assistant's media players and this Mac's outputs.
    var houseSpeakerCount: Int {
        let routing = Prefs.routing
        return (haReady && routing.isOn(.tour, .homeAssistant) ? Prefs.speakerList.count : 0)
            + (routing.isOn(.tour, .mac) ? Prefs.lines(Prefs.Key.macOutputs).count : 0)
    }

    /// Home Assistant has a URL and a token (read from the Keychain at each full refresh).
    private var haReady = false

    /// Reads the audience, the names, the speakers and your sound files again, and rebuilds the
    /// script and the step list. Not during a tour. `rereadSetup: false` skips the Keychain, for
    /// a name being typed.
    func refresh(rereadSetup: Bool = true) {
        guard !isBusy else { return }
        if rereadSetup { haReady = demo ? !Prefs.string(Prefs.Key.haURL).isEmpty : model.homeAssistant() != nil }
        // Settings > Sound & Alerts can change the tour's volume too.
        let saved = UserDefaults.standard.object(forKey: TourPrefs.volume) as? Int
        tourVolume = min(100, max(0, saved ?? TourPrefs.defaultVolume))
        audience = TourPrefs.current
        let house = houseSpeakerCount > 0 ? TourScript.houseLine(warningTemplate: model.theme.speech.warning) : nil
        lines = TourScript.lines(for: audience, houseLine: house)
        steps = TourScript.steps(lines)
        refreshStandby()
        refreshEstimate()
    }

    /// Switches who the tour speaks to, before it starts.
    func setAudience(guest: Bool) {
        guard !isBusy else { return }
        UserDefaults.standard.set(guest ? "guest" : "me", forKey: TourPrefs.audience)
        refresh()
    }

    func refreshEstimate() {
        let kit = TourSoundKit.load(from: TourPrefs.soundsFolder)
        let voice = narrationVoiceKey, houseVoice = houseVoiceKey
        var seconds: [Double] = [], house: [Int: Double] = [:]
        for (n, line) in lines.enumerated() {
            guard let length = cache.cachedNarrationSeconds(line.text, voice: voice) else { estimate = nil; return }
            seconds.append(kit.seconds(for: line, voiceSeconds: length))
            if let text = line.house, let houseVoice {
                guard let length = cache.cachedSeconds(text, voice: houseVoice) else { estimate = nil; return }
                house[n] = length
            }
        }
        estimate = TourScript.runTime(lines: lines, soundSeconds: seconds, houseSeconds: house, beamSeconds: kit.beamSeconds)
    }

    /// What the panel's display shows while no tour runs: the first theme's standby screen, now.
    func refreshStandby() {
        guard !isBusy else { return }
        preview = TourScreens.clip(.idle, theme: theme(lines.first?.theme ?? "tng"), now: Date())
    }

    func checkBar() async {
        guard !demo else { barVersion = "4.2.0"; return }
        guard let bar = model.barClient() else { barVersion = nil; return }
        barVersion = try? await bar.version()
    }

    /// Reads the bar's volume. Skipped while the tour loads, to keep the bar's traffic down.
    func pollVolume() async {
        guard !demo else { barVolume = Prefs.int(Prefs.Key.barVolume); return }
        guard !polling, phase != .preparing else { return }
        polling = true
        defer { polling = false }
        guard let bar = model.barClient() else { barVolume = nil; return }
        barVolume = (try? await bar.volume()) ?? nil
    }

    /// Sets the tour's volume. During a tour it changes the bar's speaker at once.
    func setTourVolume(_ value: Int) {
        let volume = min(100, max(0, value))
        tourVolume = volume
        UserDefaults.standard.set(volume, forKey: TourPrefs.volume)
        guard phase == .running, !demo, let bar = tourBar() else { return }
        Task {
            try? await bar.setVolume(volume)
            await pollVolume()
        }
    }

    /// For panel snapshots only: shows the panel as it looks during step `n`, without the bar.
    func pose(step n: Int) {
        guard steps.indices.contains(n) else { return }
        phase = .running
        startedAt = Date().addingTimeInterval(-Double(n) * 7.5)
        plannedSeconds = estimate ?? 180
        var clip: TourClip?
        if case .line(let i) = steps[n].kind { clip = TourScreens.clip(lines[i], theme: theme(lines[i].theme), now: Date()) }
        enter(n, clip)
    }

    // MARK: Running

    func start() {
        guard !isBusy else { return }
        Task { await run() }
    }

    func halt() {
        guard isBusy, phase != .halting else { return }
        haltRequested = true
        phase = .halting
        detail = "Stopping the tour"
    }

    /// Halts a tour and waits until the bar has been given back, at most `seconds`.
    func haltAndWait(seconds: Double) async {
        halt()
        let end = Date().addingTimeInterval(seconds)
        while isBusy, Date() < end { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    private func run() async {
        guard !isBusy else { return }
        refresh()
        guard !demo else { return }
        guard let bar = tourBar() else {
            phase = .failed("Turn on Drive my BUSY Bar in Settings > BUSY Bar.")
            detail = "Turn on Drive my BUSY Bar in Settings > BUSY Bar."
            return
        }
        haltRequested = false
        phase = .preparing
        current = nil
        startedAt = nil
        plannedSeconds = nil
        lastRunSeconds = nil
        loadProgress = 0
        let lines = self.lines
        let kit = TourSoundKit.load(from: TourPrefs.soundsFolder)
        if !kit.custom.isEmpty { log.info("tour: your sounds \(kit.custom.joined(separator: ", "), privacy: .public)") }
        var tookBar = false, volumeChanged = false
        var volumeBefore: Int?
        do {
            let voice = narrationVoice()
            let houseVoice = self.houseVoice()
            var sounds: [Data] = [], houseLengths: [Int: Double] = [:]
            for (n, line) in lines.enumerated() {
                if haltRequested { throw CancellationError() }
                detail = "Loading the narration · \(n + 1) of \(lines.count)"
                let spoken = try await cache.narration(line.text, voice: voice.key) { try await voice.make(line.text) }
                sounds.append(await Task.detached { kit.sound(for: line, voice: spoken) }.value)
                if let house = line.house, let houseVoice {
                    houseLengths[n] = try await cache.seconds(house, voice: houseVoice.key) { try await houseVoice.measure(house) }
                }
            }
            let beamSound = await Task.detached { kit.beamSound() }.value
            let planned = TourScript.runTime(lines: lines, soundSeconds: sounds.map(BarSound.seconds),
                                             houseSeconds: houseLengths, beamSeconds: kit.beamSeconds)
            estimate = planned
            detail = "Contacting the BUSY Bar"
            barVersion = try await bar.version()
            if haltRequested { throw CancellationError() }

            // From here the bar is the tour's: On Air stops drawing and announcing until the end.
            model.setTourActive(true)
            tookBar = true
            let now = Date()
            var clips: [TourClip] = []
            for (n, line) in lines.enumerated() {
                if haltRequested { throw CancellationError() }
                detail = "Loading the display · \(n + 1) of \(lines.count)"
                loadProgress = Double(n + 1) / Double(lines.count)
                let c = TourScreens.clip(line, theme: theme(line.theme), now: now)
                clips.append(c)
                try await AppModel.upload("tour-\(n).anim", BusyAnim.encode(frames: c.frames, fps: c.fps), to: bar)
                try await AppModel.upload("tour-\(n).wav", sounds[n], to: bar)
            }
            let last = lines[lines.count - 1]
            let base = TourScreens.clip(last, theme: theme(last.theme), now: now).frames.first ?? []
            let beam = TourClip(frames: TourScreens.beamFrames(from: base, fps: 12, seconds: kit.beamSeconds), fps: 12, loops: false)
            try await AppModel.upload("tour-beam.anim", BusyAnim.encode(frames: beam.frames, fps: beam.fps), to: bar)
            try await AppModel.upload("tour-beam.wav", beamSound, to: bar)

            volumeBefore = (try? await bar.volume()) ?? nil
            if haltRequested { throw CancellationError() }
            try await bar.setVolume(tourVolume)
            volumeChanged = true
            phase = .running
            detail = ""
            log.info("tour: starting, \(lines.count) lines, planned \(Int(planned)) s")
            let started = Date()
            startedAt = started
            plannedSeconds = planned
            Task { await pollVolume() }
            for (n, line) in lines.enumerated() {
                enter(step(.line(n)), clips[n])
                try await show("tour-\(n).anim", on: bar)
                try await bar.play(sound: "tour-\(n).wav")
                guard await hold(TourScript.hold(line, soundSeconds: BarSound.seconds(sounds[n]))) else { throw CancellationError() }
                if let house = line.house, let seconds = houseLengths[n] {
                    enter(step(.house(n)), nil)
                    // On Air's own announcement path, where the Tour row says (never the bar: it's the tour's).
                    Task { await self.model.speak(house, as: .tour) }
                    guard await hold(seconds + TourScript.houseLeadIn) else { throw CancellationError() }
                }
            }
            enter(step(.energize), beam)
            try await show("tour-beam.anim", loop: false, on: bar)
            try await bar.play(sound: "tour-beam.wav")
            _ = await hold(kit.beamSeconds + 0.4)
            try await bar.clear()
            try? await bar.setVolume(volumeBefore ?? Prefs.int(Prefs.Key.barVolume))
            lastRunSeconds = Date().timeIntervalSince(started)
            log.info("tour: done in \(Int(Date().timeIntervalSince(started))) s")
            phase = .done
            detail = ""
        } catch {
            if let startedAt { lastRunSeconds = Date().timeIntervalSince(startedAt) }
            if tookBar {
                try? await bar.stopSound()
                try? await bar.clear()
            }
            if volumeChanged { try? await bar.setVolume(volumeBefore ?? Prefs.int(Prefs.Key.barVolume)) }
            if haltRequested || error is CancellationError {
                log.info("tour: halted")
                phase = .halted
                detail = ""
            } else {
                log.error("tour: failed: \(error.localizedDescription, privacy: .public)")
                phase = .failed(error.localizedDescription)
                detail = error.localizedDescription
            }
        }
        if tookBar { model.setTourActive(false) }
        current = nil
        startedAt = nil
        haltRequested = false
        refreshStandby()
        refreshEstimate()
        await pollVolume()
    }

    // MARK: Pieces

    /// On Air's own bar client, as its own app on the bar ("tour"), so the tour's screens and
    /// sounds never touch On Air's.
    private func tourBar() -> BusyBarClient? {
        model.barClient().map { BusyBarClient(host: $0.host, accessKey: $0.accessKey, application: "tour") }
    }

    private func theme(_ slug: String) -> SignTheme {
        model.themes.themes.first { $0.slug == slug } ?? (model.theme.slug == slug ? model.theme : .fallback)
    }

    private func step(_ kind: TourStep.Kind) -> Int {
        steps.first { $0.kind == kind }?.id ?? 0
    }

    private func enter(_ step: Int, _ clip: TourClip?) {
        current = step
        stepStarted = Date()
        if let clip { preview = clip }
    }

    /// Waits, in small steps, so Halt works at once. False when halted.
    private func hold(_ seconds: Double) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if haltRequested { return false }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return !haltRequested
    }

    /// Shows one of the tour's loops at priority 90, above On Air's own screens (50). It lapses
    /// after two minutes if the Mac goes quiet.
    private func show(_ name: String, loop: Bool = true, on bar: BusyBarClient) async throws {
        try await bar.draw(["application_name": bar.application, "priority": 90, "elements": [
            ["id": "screen", "type": "animation", "path": name, "loop": loop, "x": 0, "y": 0, "display": "front", "timeout": 120],
        ]])
    }

    // MARK: Voices

    /// Whether On Air speaks on the bar in Home Assistant's Piper voice (Settings > Sound & Alerts >
    /// BUSY Bar speaker), which needs Home Assistant set up. Otherwise it's this Mac's voice.
    private var usesPiper: Bool {
        !demo && Prefs.string(Prefs.Key.barVoice) != "mac" && haReady
    }

    private var narrationVoiceKey: String {
        usesPiper ? "ha|\(Prefs.string(Prefs.Key.ttsEngine))|\(Prefs.string(Prefs.Key.haVoice))"
                  : "mac|\(Prefs.string(Prefs.Key.macVoice))"
    }

    /// The narration's voice, the same one On Air uses for the bar's speaker.
    private func narrationVoice() -> (key: String, make: (String) async throws -> Data) {
        let key = narrationVoiceKey
        if usesPiper, let ha = model.homeAssistant() {
            let engine = Prefs.string(Prefs.Key.ttsEngine), voice = Prefs.string(Prefs.Key.haVoice)
            return (key, { try await Self.piper(ha, engine: engine, voice: voice, text: $0) })
        }
        let speaker = macSpeaker, voice = Prefs.string(Prefs.Key.macVoice)
        return (key, { await speaker.renderForBar($0, voiceID: voice) })
    }

    /// The house speakers' voice: Piper when the tour plays on Home Assistant's speakers, else this Mac's.
    private var houseVoiceKey: String? {
        guard houseSpeakerCount > 0 else { return nil }
        let piper = haReady && !Prefs.speakerList.isEmpty && Prefs.routing.isOn(.tour, .homeAssistant)
        return piper ? "ha|\(Prefs.string(Prefs.Key.ttsEngine))|\(Prefs.string(Prefs.Key.haVoice))"
                     : "mac|\(Prefs.string(Prefs.Key.macVoice))"
    }

    /// Measures how long the house speakers take to say a line, in the voice they'll use.
    private func houseVoice() -> (key: String, measure: (String) async throws -> Double)? {
        guard let key = houseVoiceKey else { return nil }
        if key.hasPrefix("ha|"), let ha = model.homeAssistant() {
            let engine = Prefs.string(Prefs.Key.ttsEngine), voice = Prefs.string(Prefs.Key.haVoice)
            return (key, { BarSound.seconds(try await Self.piper(ha, engine: engine, voice: voice, text: $0)) })
        }
        let speaker = macSpeaker, voice = Prefs.string(Prefs.Key.macVoice)
        return (key, { BarSound.seconds(await speaker.renderForBar($0, voiceID: voice)) })
    }

    /// Piper on Home Assistant, as the bar's PCM.
    nonisolated private static func piper(_ ha: HomeAssistantClient, engine: String, voice: String, text: String) async throws -> Data {
        let url = try await ha.ttsAudioURL(engine: engine, message: text, voice: voice)
        let (file, _) = try await URLSession.shared.download(from: url)
        let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension
        let local = FileManager.default.temporaryDirectory.appendingPathComponent("onair-tour-\(UUID().uuidString).\(ext)")
        try FileManager.default.moveItem(at: file, to: local)
        defer { try? FileManager.default.removeItem(at: local) }
        return try BarSound.pcm(fromFile: local)
    }
}
