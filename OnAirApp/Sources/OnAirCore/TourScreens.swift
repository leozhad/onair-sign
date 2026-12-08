import CryptoKit
import Foundation

// The tour's screens, drawn by On Air's own planner and renderer for a made-up meeting, and the
// cache that keeps the tour's narration on the Mac.

/// One looping picture for the bar and the panel: frames, and how fast they play.
public struct TourClip: Sendable {
    public var frames: [[RGB?]]
    public var fps: Int
    public var loops = true

    public init(frames: [[RGB?]], fps: Int, loops: Bool = true) {
        self.frames = frames
        self.fps = fps
        self.loops = loops
    }

    public func frame(at seconds: Double) -> [RGB?] {
        guard !frames.isEmpty else { return [] }
        let n = Int(max(0, seconds) * Double(fps))
        return frames[loops ? n % frames.count : min(n, frames.count - 1)]
    }
}

public enum TourScreens {
    /// How long each of a screen's two turns of words shows, as On Air alternates them (AppModel).
    public static let turnSeconds = 3.0

    /// What the bar shows for a scene, in a theme: a Zoom meeting about an hour and a half away
    /// (or two and a half minutes away, or already on), a flight leaving about as soon, a Focus,
    /// a page, or the away screen. `alternate` is the second turn of words that take turns.
    /// `.inFlight`, `.ride` and `.guest` are not planner screens: they give the idle screen.
    public static func screen(_ scene: TourScene, _ theme: SignTheme, now: Date, alternate: Bool = false) -> SignScreen {
        if scene == .guest { return GuestRoom.screen(theme, name: TourScript.guestName) }
        let later = Date(timeIntervalSince1970: ((now.timeIntervalSince1970 + 5400) / 900).rounded(.down) * 900)
        let start = scene == .soon ? now.addingTimeInterval(150) : scene == .call ? now.addingTimeInterval(-300) : later
        let meeting = Meeting(id: "tour", start: start, end: start.addingTimeInterval(1800), platform: .zoom,
                              title: TourScript.meetingTitle.display)
        let flight = Meeting(id: "tour-flight", start: later, end: later.addingTimeInterval(7200), platform: .other,
                             title: flightTitle.display, flight: TourScript.flight)
        let next: Meeting? = scene == .next || scene == .soon ? meeting : scene == .flight ? flight : nil
        let input = SignInput(
            now: now, call: scene == .call ? .zoom : nil, callUntil: scene == .call ? meeting.end : nil, next: next,
            nextTitle: next.map { $0.flight == nil ? TourScript.meetingTitle : flightTitle },
            focus: scene == .dnd ? FocusState(isOn: true, name: "Do Not Disturb", source: "Tour") : .off,
            showFocus: true, showNext: true, showTitles: true, soonWindow: 180, nextWindow: 12 * 3600,
            isHome: true, paused: false, alternate: alternate, theme: theme, alert: scene == .alert ? "SEV 2" : nil)
        return scene == .away ? SignPlanner.away(input) : SignPlanner.plan(input)
    }

    /// The made-up flight's calendar title, as the sign would get it.
    static let flightTitle = CleanTitle(display: [TourScript.flight.route, TourScript.flight.number].compactMap { $0 }.joined(separator: " "),
                                        spoken: "flight")

    /// How long each stat shows on the tour's live flight screen: quicker than the bar's 5 s
    /// (LiveFlightScreen.statSeconds), so one line shows them all.
    public static let flightStatSeconds = 2.0
    /// The made-up flight's length, SEA to LAX, in statute miles.
    static let flightMiles = 954.0

    /// The made-up flight in the air, `percent` of the way, landing in about an hour.
    public static func liveFlight(percent: Double, now: Date) -> LiveFlight {
        let codes = (TourScript.flight.route ?? "").split(separator: "-").map(String.init)
        let lands = Date(timeIntervalSince1970: ((now.timeIntervalSince1970 + 3900) / 300).rounded(.down) * 300)
        return LiveFlight(from: codes.first ?? "", to: codes.last ?? "", percent: percent, altitude: 35_000, mph: 512,
                          aircraft: "737-800", milesToGo: Int((flightMiles * (1 - percent / 100)).rounded()), lands: lands)
    }

    /// On Air Home's live flight screen as a loop: each stat in turn, `flightStatSeconds` each,
    /// while the craft flies from a quarter to three quarters of the way. Miles to go is read at
    /// the start of its turn, so it holds still while it shows.
    static func inFlightClip(_ theme: SignTheme, now: Date) -> TourClip {
        let fps = 8, icons = SignIcons.set(for: theme)
        let turns = max(1, LiveFlightScreen.stats(liveFlight(percent: 50, now: now), theme: theme).count)
        let count = Int(Double(turns) * flightStatSeconds * Double(fps))
        func percent(_ frame: Int) -> Double { 25 + 50 * Double(frame) / Double(count) }
        let frames = (0..<count).map { n -> [RGB?] in
            let turnStart = n / Int(flightStatSeconds * Double(fps)) * Int(flightStatSeconds * Double(fps))
            var f = liveFlight(percent: percent(n), now: now)
            f.milesToGo = liveFlight(percent: percent(turnStart), now: now).milesToGo
            return LiveFlightScreen.render(f, theme: theme, icons: icons, phase: Double(n) / Double(fps),
                                           statSeconds: flightStatSeconds)
        }
        return TourClip(frames: frames, fps: fps)
    }

    /// How long each turn shows on the tour's ride screen: the meeting screens' 3 s, long enough
    /// for the widest turn, the car's distance from home, to scroll fully into view.
    public static let rideStatSeconds = turnSeconds

    /// The made-up Uber ride home after the flight lands at LAX: the driver is on the way to the
    /// pickup, and the ride reaches home in about half an hour.
    public static func ride(now: Date) -> UberRide {
        let home = Date(timeIntervalSince1970: ((now.timeIntervalSince1970 + 1800) / 300).rounded(.down) * 300)
        return UberRide(driver: "Sam", car: "Prius", plate: "ZZ12", pickup: "4 min", arrival: home, milesToHome: 14)
    }

    /// On Air Home's Uber ride screen as a loop: each turn of line 2 once, `rideStatSeconds` each.
    static func rideClip(_ theme: SignTheme, now: Date) -> TourClip {
        let fps = 8, icons = SignIcons.set(for: theme), ride = ride(now: now)
        let count = Int(Double(UberRideScreen.stats(ride, theme: theme).count) * rideStatSeconds * Double(fps))
        let frames = (0..<count).map {
            UberRideScreen.render(ride, theme: theme, icons: icons, phase: Double($0) / Double(fps), statSeconds: rideStatSeconds)
        }
        return TourClip(frames: frames, fps: fps)
    }

    /// A line's screen as a loop: 12 frames a second for alerts, 8 for the rest.
    public static func clip(_ line: TourLine, theme: SignTheme, now: Date) -> TourClip {
        clip(line.scene, theme: theme, now: now)
    }

    public static func clip(_ scene: TourScene, theme: SignTheme, now: Date) -> TourClip {
        if scene == .inFlight { return inFlightClip(theme, now: now) }
        if scene == .ride { return rideClip(theme, now: now) }
        let s = screen(scene, theme, now: now)
        let fps = s.animationFPS ?? (s.kind == .alert ? 12 : 8)
        var icons = SignIcons.set(for: theme)
        GuestRoom.addIcons(theme, to: &icons)
        // Words that take turns (BRIEFING, then NEXT 9:45) take them as on the sign.
        let second = screen(scene, theme, now: now, alternate: true)
        guard second != s, !s.isAnimated, !second.isAnimated else {
            return TourClip(frames: SignRenderer.frames(s, icons: icons, fps: fps), fps: fps)
        }
        let turn = Int(turnSeconds * Double(fps))
        func frames(_ screen: SignScreen) -> [[RGB?]] {
            (0..<turn).map { SignRenderer.render(screen, icons: icons, phase: Double($0) / Double(fps)) }
        }
        return TourClip(frames: frames(s) + frames(second), fps: fps)
    }

    /// The screen beams out: sparkles gather over the lit pixels, the picture fades under them,
    /// then the sparkles fade too. Runs `seconds`, the length of the beam-out sound.
    public static func beamFrames(from base: [RGB?], fps: Int, seconds: Double = TourAudio.beamSeconds) -> [[RGB?]] {
        let count = max(1, Int(seconds * Double(fps)))
        var seed: UInt64 = 0xB3A0_7E57
        func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
        let sparkle = [RGB(r: 255, g: 255, b: 255), RGB(r: 190, g: 225, b: 255), RGB(r: 255, g: 235, b: 170)]
        return (0..<count).map { f in
            let q = Double(f) / Double(max(1, count - 1))
            let picture = max(0, 1 - q / 0.55)                       // the picture fades by 55 %
            let density = q < 0.45 ? q / 0.45 : max(0, 1 - (q - 0.45) / 0.55)
            return base.map { px -> RGB? in
                guard let px else { return random() < density * 0.04 ? sparkle[Int(random() * 3)].scaled(density) : nil }
                if random() < density * 0.55 { return sparkle[Int(random() * 3)].scaled(0.6 + 0.4 * random()) }
                let dimmed = px.scaled(picture)
                return Int(dimmed.r) + Int(dimmed.g) + Int(dimmed.b) > 0 ? dimmed : nil
            }
        }
    }
}

/// The tour's narration, kept on the Mac (~/Library/Application Support/On Air/Tour) so each
/// line is made once per voice. A line's file is named by a hash of its voice and its words.
public struct TourAudioCache: Sendable {
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    static func key(_ parts: [String]) -> String {
        SHA256.hash(data: Data(parts.joined(separator: "|").utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    func narrationFile(_ text: String, voice: String) -> URL {
        folder.appendingPathComponent("\(Self.key([voice, text])).raw")
    }

    func secondsFile(_ text: String, voice: String) -> URL {
        folder.appendingPathComponent("\(Self.key(["house", voice, text])).seconds")
    }

    /// A line's narration if it's already made (no network), for timing the tour.
    public func cachedNarration(_ text: String, voice: String) -> Data? {
        guard let data = try? Data(contentsOf: narrationFile(text, voice: voice)), !data.isEmpty else { return nil }
        return data
    }

    /// How long a line's cached narration plays, from its file's size alone.
    public func cachedNarrationSeconds(_ text: String, voice: String) -> Double? {
        let path = narrationFile(text, voice: voice).path
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int, size > 0 else { return nil }
        return Double(size / 2) / BarSound.sampleRate
    }

    /// A line's narration, polished (`TourAudio.polish`): from the cache, or made with `make`
    /// (which returns the voice as bar PCM) and then kept.
    public func narration(_ text: String, voice: String, make: () async throws -> Data) async throws -> Data {
        if let data = cachedNarration(text, voice: voice) { return data }
        let raw = try await make()
        guard !raw.isEmpty else { throw OnAirError.badReply("no speech audio") }
        let polished = TourAudio.polish(raw)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try polished.write(to: narrationFile(text, voice: voice), options: .atomic)
        return polished
    }

    /// How long a house speaker line plays, if it's been measured.
    public func cachedSeconds(_ text: String, voice: String) -> Double? {
        (try? String(contentsOf: secondsFile(text, voice: voice), encoding: .utf8)).flatMap(Double.init)
    }

    /// How long a house speaker line plays: measured once with `measure`, then kept.
    public func seconds(_ text: String, voice: String, measure: () async throws -> Double) async throws -> Double {
        if let value = cachedSeconds(text, voice: voice) { return value }
        let value = try await measure()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try String(value).write(to: secondsFile(text, voice: voice), atomically: true, encoding: .utf8)
        return value
    }
}
