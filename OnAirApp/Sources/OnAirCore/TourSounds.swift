import Foundation

// The tour's sounds (Take the Tour… in the menu): the alert sound for each built-in theme, the
// chime, the transporter shimmer, the mix of a sound with the narration, and the narration's
// own polish. All synthesized here: no recorded sound effects or music. Everything is the BUSY
// Bar's PCM (BarSound): 16-bit mono at 44.1 kHz.

/// A theme's alert sound, in the style of that show's alarms. Each plays just before its line.
public enum TourEffect: CaseIterable, Sendable {
    case redAlert, matrix, klingon, bond, borg

    /// Length in seconds, so the panel can time the tour without making the sound.
    public var seconds: Double {
        switch self {
        case .redAlert: return 3 * (TourEffect.whoop + TourEffect.whoopGap)
        case .matrix: return 2.3
        case .klingon: return 2.6
        case .bond: return 3.0
        case .borg: return 2.8
        }
    }

    /// Loudness next to the narration: 1 is about as loud as the voice.
    var level: Double {
        switch self {
        case .redAlert: return 0.95
        case .matrix: return 0.9
        case .klingon: return 1.0
        case .bond: return 1.0
        case .borg: return 0.9
        }
    }

    static let whoop = 0.62, whoopGap = 0.16

    /// The alert of a built-in theme, by its slug ("tng"). Nil for any other theme.
    public init?(themeSlug: String) {
        guard let effect = Self.allCases.first(where: { $0.themeSlug == themeSlug }) else { return nil }
        self = effect
    }

    /// The built-in theme whose alert this is, which is also its folder for your own sound.
    public var themeSlug: String {
        switch self {
        case .redAlert: return "tng"
        case .matrix: return "matrix"
        case .klingon: return "klingon"
        case .bond: return "bond"
        case .borg: return "borg"
        }
    }

    /// The sound, -1 ... 1. Made once, then kept.
    public var samples: [Double] {
        effectLock.lock()
        if let made = effectCache[self] { effectLock.unlock(); return made }
        effectLock.unlock()
        let made: [Double]
        switch self {
        case .redAlert: made = redAlertKlaxon()
        case .matrix: made = matrixFailure()
        case .klingon: made = klingonBattle()
        case .bond: made = bondSting()
        case .borg: made = borgCollective()
        }
        effectLock.lock()
        effectCache[self] = made
        effectLock.unlock()
        return made
    }
}

private let effectLock = NSLock()
nonisolated(unsafe) private var effectCache: [TourEffect: [Double]] = [:]
private let rate = BarSound.sampleRate

// MARK: Mixing and the narration

public enum TourAudio {
    /// How long the beam-out (the shimmer and the screen's sparkle) runs.
    public static let beamSeconds = 3.4
    /// How long the chime before the first line runs.
    public static let chimeSeconds = 0.52
    /// How far the voice starts before an alert sound ends.
    static let effectOverlap = 0.2

    /// Raw bar PCM to samples, -1 ... 1.
    public static func samples(from pcm: Data) -> [Double] {
        pcm.withUnsafeBytes { raw in raw.bindMemory(to: Int16.self).map { Double(Int16(littleEndian: $0)) / 32767 } }
    }

    /// Samples to raw bar PCM, clipped to the 16-bit range.
    public static func pcm(_ x: [Double]) -> Data {
        var out = Data(capacity: x.count * 2)
        for v in x {
            var s = Int16(max(-32767, min(32767, v * 32767))).littleEndian
            out.append(Data(bytes: &s, count: 2))
        }
        return out
    }

    /// The sound for a line: its effect, brought to about the narration's loudness (by its average
    /// power, then softly limited), then the voice, starting just before the effect ends.
    public static func withEffect(_ effect: TourEffect, voice: Data) -> Data {
        mix(alert: effect.samples, level: effect.level, voice: voice)
    }

    /// An alert sound (synthesized or your own), then the voice, as `withEffect` mixes them.
    public static func mix(alert fx: [Double], level: Double, voice: Data) -> Data {
        var out = matched(fx, level: level)
        let v = samples(from: voice)
        out += [Double](repeating: 0, count: max(0, v.count - Int(effectOverlap * rate)))
        add(&out, v, at: Double(fx.count) / rate - effectOverlap)
        return pcm(out)
    }

    /// Brought to about the narration's loudness by its average power, then softly limited.
    static func matched(_ x: [Double], level: Double = 1) -> [Double] {
        let power = x.reduce(0) { $0 + $1 * $1 } / Double(max(1, x.count))
        let gain = 0.18 * level / max(1e-6, power.squareRoot())
        return x.map { softLimit($0 * gain, knee: 0.8, ceiling: 0.98) }
    }

    /// A sound file of yours (WAV, MP3, M4A or AIFF), as samples: at most `seconds` long, with a
    /// short fade at each end so a cut doesn't click.
    public static func soundFile(_ url: URL, seconds: Double) throws -> [Double] {
        var x = samples(from: try BarSound.pcm(fromFile: url))
        guard !x.isEmpty else { throw OnAirError.badReply("\(url.lastPathComponent) has no sound") }
        if x.count > Int(seconds * rate) { x = Array(x.prefix(Int(seconds * rate))) }
        fade(&x, in: 0.005, out: 0.12)
        return x
    }

    /// A short two-note chime.
    public static func chime() -> Data {
        var out: [Double] = []
        func tone(_ hz: Double, _ seconds: Double, _ level: Double) {
            let n = Int(seconds * rate), fade = Int(0.008 * rate)
            for i in 0..<n {
                let env = min(1, Double(i) / Double(fade), Double(n - i) / Double(fade))
                out.append(sin(Double(i) * 2 * .pi * hz / rate) * level * env)
            }
        }
        tone(1046.5, 0.11, 0.35); tone(1568, 0.16, 0.35); tone(0, 0.25, 0)
        return pcm(out)
    }

    /// A transporter-style shimmer: a soft hum and a cloud of high, flickering tones that rise,
    /// swell and fade.
    public static func shimmer() -> Data {
        let n = Int(beamSeconds * rate)
        var noise = Noise(seed: 0x5EED_0F_BEA4)
        func random() -> Double { (noise.next() + 1) / 2 }
        let partials: [(hz: Double, flicker: Double, phase: Double)] = (0..<26).map { _ in
            (1300 + random() * 4700, 7 + random() * 23, random() * 2 * .pi)
        }
        var out = [Double](repeating: 0, count: n)
        var hiss = 0.0, lastWhite = 0.0
        for i in 0..<n {
            let t = Double(i) / rate, q = t / beamSeconds
            let swell = min(1, q / 0.18) * min(1, (1 - q) / 0.3)
            let rise = 1 + 0.18 * q
            var s = 0.0
            for p in partials {
                let flicker = 0.5 + 0.5 * sin(2 * .pi * p.flicker * t + p.phase)
                s += sin(2 * .pi * p.hz * rise * t + p.phase) * flicker * flicker
            }
            s /= Double(partials.count)
            let white = random() * 2 - 1
            hiss = 0.92 * (hiss + white - lastWhite)   // high-passed hiss
            lastWhite = white
            let hum = (sin(2 * .pi * 196 * rise * t) + 0.6 * sin(2 * .pi * 294 * rise * t)) * 0.18
            out[i] = swell * (s * 0.9 + hiss * 0.12 * (0.5 + 0.5 * sin(2 * .pi * 17 * t)) + hum)
        }
        let peak = out.map(abs).max() ?? 1
        return pcm(out.map { $0 / max(1e-6, peak) * 0.7 })
    }

    /// The narration as the tour plays it: a little brighter (high-passed at 170 Hz), a little
    /// roomier (one quiet repeat 28 ms later), and brought to a steady loudness, about -14 dB
    /// with its peaks held under -1.5 dB. Same length as the input.
    ///
    /// shortcut: the loudness is the gated average power of 400 ms blocks, without the K-weighting
    /// or true-peak oversampling of EBU R128; upgrade if lines from different voices sound uneven.
    public static func polish(_ voice: Data) -> Data {
        var x = samples(from: voice)
        guard x.count > 1 else { return voice }
        x = highpass(x, 170)
        let delay = Int(0.028 * rate)
        var y = x
        if x.count > delay { for i in delay..<x.count { y[i] += x[i - delay] * 0.16 } }
        guard let level = loudness(y) else { return pcm(y) }   // silence stays silence
        let gain = pow(10, (targetLoudness - level) / 20)
        return pcm(y.map { softLimit($0 * gain, knee: 0.7, ceiling: peakCeiling) })
    }

    /// Where `polish` brings speech: about -14 dB of average power, peaks under -1.5 dB.
    public static let targetLoudness = -14.0
    public static let peakCeiling = pow(10, -1.5 / 20)

    /// The gated loudness in dB (full scale): the average power of the 400 ms blocks (every
    /// 100 ms) that are above -70 dB and within 10 dB of the rest. Nil for silence.
    static func loudness(_ x: [Double]) -> Double? {
        let block = Int(0.4 * rate), hop = Int(0.1 * rate)
        var powers: [Double] = []
        if x.count <= block {
            powers = [x.reduce(0) { $0 + $1 * $1 } / Double(max(1, x.count))]
        } else {
            var start = 0
            while start + block <= x.count {
                var sum = 0.0
                for i in start..<(start + block) { sum += x[i] * x[i] }
                powers.append(sum / Double(block))
                start += hop
            }
        }
        func db(_ p: Double) -> Double { 10 * log10(max(p, 1e-12)) }
        let loud = powers.filter { db($0) > -70 }
        guard !loud.isEmpty else { return nil }
        let gate = db(loud.reduce(0, +) / Double(loud.count)) - 10
        let kept = loud.filter { db($0) > gate }
        return db(kept.reduce(0, +) / Double(max(1, kept.count)))
    }

    /// Passes quiet samples as they are and bends loud ones smoothly toward `ceiling`.
    static func softLimit(_ s: Double, knee: Double, ceiling: Double) -> Double {
        let a = abs(s)
        guard a > knee else { return s }
        let room = ceiling - knee
        return (s < 0 ? -1 : 1) * (knee + room * tanh((a - knee) / room))
    }
}

// MARK: Your own sounds

/// The tour's sounds, with your own files in place of the synthesized ones where you've added
/// them, in ~/Library/Application Support/On Air/Sounds (nothing in it is part of On Air):
///
/// - `<theme>/alert.wav` plays instead of that theme's alert (at most 6 s).
/// - `tng/transporter.wav` plays for the beam-out (at most 6 s); the screen's sparkle runs as long.
/// - `<theme>/intro.wav` plays at the line that presents the theme (at most 14 s), then the
///   narration. `<theme>/intro.json` (all optional), such as `{"leadIn": 0, "voiceAt": 5.8, "duck": 0.35}`:
///   `leadIn` seconds of silence first, to line the sound up with the screen's animation;
///   `voiceAt` starts the narration that many seconds into the sound, over it; `duck` is the
///   sound's level while the voice plays (0 to 1, with short ramps).
///
/// Each can also be .mp3, .m4a or .aiff. A longer file is cut with a short fade. A file that's
/// missing or won't decode uses today's sound.
public struct TourSoundKit: Sendable {
    public static let fileTypes = ["wav", "mp3", "m4a", "aiff"]
    public static let maxAlertSeconds = 6.0
    public static let maxBeamSeconds = 6.0
    public static let maxIntroSeconds = 14.0
    /// An intro's lead-in is at most this long.
    public static let maxLeadIn = 5.0
    /// The pause between an intro sound and the narration.
    public static let introGap = 0.3

    /// Your alert sounds, -1 ... 1. A theme that isn't here uses its synthesized sound.
    public private(set) var alerts: [TourEffect: [Double]] = [:]
    /// Your intro sounds by theme slug. None: no intro.
    public private(set) var intros: [String: TourIntro] = [:]
    /// Your beam-out sound, as bar PCM. Nil: the synthesized shimmer.
    public private(set) var beam: Data?
    /// What came from your folder, for the log: "tng/alert.wav", say.
    public private(set) var custom: [String] = []

    /// How long the beam-out runs: its sound, and the screen's sparkle with it.
    public var beamSeconds: Double { beam.map(BarSound.seconds) ?? TourAudio.beamSeconds }

    /// The beam-out sound, as bar PCM.
    public func beamSound() -> Data { beam ?? TourAudio.shimmer() }

    /// The synthesized sounds only.
    public static let builtIn = TourSoundKit()

    /// Your file `<folder>/<theme>/<name>.<type>`, if there is one (WAV first, then MP3, M4A, AIFF).
    public static func file(in folder: URL?, theme: String, name: String) -> URL? {
        guard let folder else { return nil }
        let dir = folder.appendingPathComponent(theme, isDirectory: true)
        return fileTypes.lazy.map { dir.appendingPathComponent("\(name).\($0)") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Your alert sound for any theme, `<folder>/<theme>/alert.*`, cut to 6 s with a fade, and its
    /// name for the log ("tng/alert.wav"). Nil when there's no file or it won't decode.
    public static func yourAlert(in folder: URL?, theme: String) -> (samples: [Double], file: String)? {
        guard let url = file(in: folder, theme: theme, name: "alert"),
              let mine = try? TourAudio.soundFile(url, seconds: maxAlertSeconds) else { return nil }
        return (mine, "\(theme)/\(url.lastPathComponent)")
    }

    /// `<theme>/intro.json`: `leadIn` (0 to 5 s), `voiceAt` (0 to 14 s) and `duck` (0 to 1).
    /// A missing file, or a value that isn't a number, leaves that setting at its default.
    public static func introOptions(in folder: URL?, theme: String) -> TourIntro.Options {
        var options = TourIntro.Options()
        guard let folder,
              let data = try? Data(contentsOf: folder.appendingPathComponent(theme).appendingPathComponent("intro.json")),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return options }
        func number(_ key: String) -> Double? {
            guard let n = object[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
            return n.doubleValue
        }
        if let v = number("leadIn") { options.leadIn = min(maxLeadIn, max(0, v)) }
        if let v = number("voiceAt") { options.voiceAt = min(maxIntroSeconds, max(0, v)) }
        if let v = number("duck") { options.duck = min(1, max(0, v)) }
        return options
    }

    /// Reads your files from `folder`; any that's missing or won't decode uses the built-in sound.
    public static func load(from folder: URL?, themes: [String] = TourScript.themes) -> TourSoundKit {
        var kit = TourSoundKit()
        for effect in TourEffect.allCases {
            if let mine = yourAlert(in: folder, theme: effect.themeSlug) {
                kit.alerts[effect] = mine.samples
                kit.custom.append(mine.file)
            }
        }
        for theme in themes {
            if let url = file(in: folder, theme: theme, name: "intro"),
               let mine = try? TourAudio.soundFile(url, seconds: maxIntroSeconds) {
                let options = introOptions(in: folder, theme: theme)
                kit.intros[theme] = TourIntro(samples: TourAudio.matched(mine), options: options)
                kit.custom.append("\(theme)/\(url.lastPathComponent)" + options.note)
            }
        }
        if let url = file(in: folder, theme: "tng", name: "transporter"),
           let mine = try? TourAudio.soundFile(url, seconds: maxBeamSeconds) {
            kit.beam = TourAudio.pcm(TourAudio.matched(mine))
            kit.custom.append("tng/\(url.lastPathComponent)")
        }
        return kit
    }

    /// How long a line's alert sound runs (zero for a line without one).
    public func alertSeconds(_ effect: TourEffect?) -> Double {
        guard let effect else { return 0 }
        return alerts[effect].map { Double($0.count) / rate } ?? effect.seconds
    }

    /// Your intro sound for a line, if the line presents a theme you have one for.
    func intro(for line: TourLine) -> TourIntro? { line.intro ? intros[line.theme] : nil }

    /// How far into a line its narration starts: after the lead-in and the intro (and a short
    /// pause), or at `voiceAt`. Zero without an intro.
    public func introSeconds(_ line: TourLine) -> Double {
        intro(for: line)?.voiceStart ?? 0
    }

    /// Everything the bar plays for a line: your intro for the theme, or the chime, or the theme's
    /// alert sound; then the voice.
    public func sound(for line: TourLine, voice: Data) -> Data {
        if let effect = line.effect {
            if let mine = alerts[effect] { return TourAudio.mix(alert: mine, level: 1, voice: voice) }
            return TourAudio.withEffect(effect, voice: voice)
        }
        if let mine = intro(for: line) { return mine.mixed(with: voice) }
        return (line.chime ? TourAudio.chime() : Data()) + voice
    }

    /// How long the bar's sound for a line runs, without making it.
    public func seconds(for line: TourLine, voiceSeconds: Double) -> Double {
        if line.effect != nil { return alertSeconds(line.effect) + max(0, voiceSeconds - TourAudio.effectOverlap) }
        if let mine = intro(for: line) { return mine.seconds(voiceSeconds: voiceSeconds) }
        return voiceSeconds + (line.chime ? TourAudio.chimeSeconds : 0)
    }
}

/// Your intro sound for a theme, and how the narration joins it.
public struct TourIntro: Sendable {
    public struct Options: Equatable, Sendable {
        /// Seconds of silence before the sound.
        public var leadIn = 0.0
        /// Seconds into the sound at which the narration starts, over it. Nil: after it.
        public var voiceAt: Double?
        /// The sound's level while the voice plays over it, 0 to 1.
        public var duck = 1.0
        public init(leadIn: Double = 0, voiceAt: Double? = nil, duck: Double = 1) {
            self.leadIn = leadIn; self.voiceAt = voiceAt; self.duck = duck
        }

        var note: String {
            var parts: [String] = []
            if leadIn > 0 { parts.append(String(format: "lead-in %.2f s", leadIn)) }
            if let voiceAt { parts.append(String(format: "voice at %.2f s", voiceAt)) }
            if duck < 1 { parts.append(String(format: "duck %.2f", duck)) }
            return parts.isEmpty ? "" : " (" + parts.joined(separator: ", ") + ")"
        }
    }

    /// The sound, -1 ... 1, at about the narration's loudness, without its lead-in.
    public let samples: [Double]
    public let options: Options
    /// How long the duck takes to go down and come back up.
    public static let duckRamp = 0.15

    public init(samples: [Double], options: Options = Options()) {
        self.samples = samples
        self.options = options
    }

    var soundSeconds: Double { Double(samples.count) / rate }

    /// Where the narration starts, from the start of the line.
    public var voiceStart: Double {
        options.leadIn + (options.voiceAt ?? soundSeconds + TourSoundKit.introGap)
    }

    /// How long the line's sound runs: the lead-in and the sound, or the narration's end, whichever is later.
    public func seconds(voiceSeconds: Double) -> Double {
        max(options.leadIn + soundSeconds, voiceStart + voiceSeconds)
    }

    /// The line's sound: the lead-in, the intro, and the voice after it or over it (with the
    /// intro ducked under the voice).
    public func mixed(with voice: Data) -> Data {
        let v = TourAudio.samples(from: voice)
        let lead = Int(options.leadIn * rate)
        let start = Int((voiceStart * rate).rounded())
        guard options.voiceAt != nil else {   // the voice after the intro, as it was
            return TourAudio.pcm([Double](repeating: 0, count: lead) + samples
                + [Double](repeating: 0, count: max(0, start - lead - samples.count))) + voice
        }
        var out = [Double](repeating: 0, count: max(lead + samples.count, start + v.count))
        let ramp = max(1, Int(Self.duckRamp * rate))
        let end = start + v.count
        for (i, s) in samples.enumerated() {
            let t = lead + i
            // 1 before the voice, down to `duck` by the time it starts, up again after it ends.
            let down = t < start - ramp ? 0 : t >= start ? 1 : Double(t - (start - ramp)) / Double(ramp)
            let up = t < end ? 0 : t >= end + ramp ? 1 : Double(t - end) / Double(ramp)
            let depth = v.isEmpty ? 0 : down * (1 - up)
            out[t] = s * (1 - depth * (1 - options.duck))
        }
        for (i, s) in v.enumerated() { out[start + i] += s }
        return TourAudio.pcm(out.map { TourAudio.softLimit($0, knee: 0.8, ceiling: 0.98) })
    }
}

// MARK: Building blocks

private struct Noise {
    var seed: UInt64
    mutating func next() -> Double {   // -1 ... 1
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 11) / Double(1 << 53) * 2 - 1
    }
}

private func blank(_ seconds: Double) -> [Double] { [Double](repeating: 0, count: Int(seconds * rate)) }

private func add(_ base: inout [Double], _ part: [Double], at seconds: Double, gain: Double = 1) {
    let start = max(0, Int(seconds * rate))
    for (i, v) in part.enumerated() where start + i < base.count { base[start + i] += v * gain }
}

private func lowpass(_ x: [Double], _ cutoff: Double) -> [Double] {
    let a = 1 - exp(-2 * .pi * cutoff / rate)
    var y = 0.0
    return x.map { y += a * ($0 - y); return y }
}

private func highpass(_ x: [Double], _ cutoff: Double) -> [Double] {
    let low = lowpass(x, cutoff)
    return zip(x, low).map { $0 - $1 }
}

/// A room: a few short, fading repeats.
private func echo(_ x: [Double], delay: Double, feedback: Double, mix: Double) -> [Double] {
    let d = Int(delay * rate)
    var wet = x
    if d < wet.count { for i in d..<wet.count { wet[i] += wet[i - d] * feedback } }
    return zip(x, wet).map { $0 * (1 - mix) + $1 * mix }
}

private func fade(_ x: inout [Double], in fadeIn: Double, out fadeOut: Double) {
    let a = max(1, Int(fadeIn * rate)), b = max(1, Int(fadeOut * rate))
    for i in 0..<min(a, x.count) { x[i] *= Double(i) / Double(a) }
    for i in 0..<min(b, x.count) { x[x.count - 1 - i] *= Double(i) / Double(b) }
}

private func rounded(_ v: Double, places: Int) -> Double {
    let f = pow(10, Double(places))
    return (v * f).rounded() / f
}

// MARK: The Next Generation: red alert

/// Three rising klaxon whoops with a little ship's-corridor echo.
private func redAlertKlaxon() -> [Double] {
    var out: [Double] = []
    for _ in 0..<3 {
        let n = Int(TourEffect.whoop * rate)
        var phase = 0.0
        for i in 0..<n {
            let t = Double(i) / rate, q = t / TourEffect.whoop
            let hz = 330 * pow(880.0 / 330.0, pow(q, 0.8))
            phase += 2 * .pi * hz / rate
            var s = 0.0
            for k in stride(from: 1, through: 11, by: 2) where Double(k) * hz < 9000 { s += sin(Double(k) * phase) / Double(k) }
            let env = min(1, t / 0.012) * min(1, (TourEffect.whoop - t) / 0.05)
            out.append(s * env)
        }
        out += blank(TourEffect.whoopGap)
    }
    return echo(lowpass(out, 3800), delay: 0.085, feedback: 0.3, mix: 0.3)
}

// MARK: The Matrix: system failure

/// A low hum, bursts of crushed digital tones, falling code ticks and a power-down sweep.
private func matrixFailure() -> [Double] {
    let total = TourEffect.matrix.seconds
    var out = blank(total)
    var noise = Noise(seed: 0x3A7_21C0DE)
    for i in 0..<out.count {   // the hum, wavering
        let t = Double(i) / rate
        let swell = min(1, t / 0.2) * (0.75 + 0.25 * sin(2 * .pi * 6 * t))
        out[i] = (sin(2 * .pi * 110 * t) * 0.3 + sin(2 * .pi * 165.5 * t) * 0.18 + sin(2 * .pi * 330 * t) * 0.08) * swell
    }
    let notes = [220.0, 330, 440, 660, 880, 1320, 1760]
    var at = 0.05
    while at < 1.45 {   // glitch bursts: square tones, crushed to a few levels and held
        let length = 0.03 + (noise.next() + 1) * 0.03
        let hz = notes[Int((noise.next() + 1) / 2 * Double(notes.count - 1))]
        let hold = 4 + Int((noise.next() + 1) * 4)
        var burst = [Double](), held = 0.0
        for i in 0..<Int(length * rate) {
            if i % hold == 0 {
                let square: Double = sin(2 * .pi * hz * Double(i) / rate) >= 0 ? 1 : -1
                held = rounded(square * 0.5 + noise.next() * 0.25, places: 2)
            }
            burst.append(held)
        }
        add(&out, burst, at: at, gain: 0.55)
        at += length + 0.03 + (noise.next() + 1) * 0.06
    }
    for _ in 0..<55 {   // falling code: tiny high ticks
        let t0 = (noise.next() + 1) / 2 * (total - 0.4)
        let hz = 3000 + (noise.next() + 1) * 1500
        let tick = (0..<Int(0.004 * rate)).map { sin(2 * .pi * hz * Double($0) / rate) * exp(-Double($0) / (0.0012 * rate)) }
        add(&out, tick, at: t0, gain: 0.3)
    }
    var phase = 0.0, sweep = [Double]()   // power down
    let n = Int(0.75 * rate)
    for i in 0..<n {
        let q = Double(i) / Double(n)
        let hz = 900 * pow(70.0 / 900.0, q)
        phase += hz / rate
        let saw = 2 * (phase - phase.rounded(.down)) - 1
        sweep.append((saw * 4).rounded() / 4 * (1 - q))
    }
    add(&out, lowpass(sweep, 2500), at: total - 0.8, gain: 0.6)
    fade(&out, in: 0.01, out: 0.08)
    return out
}

// MARK: Klingon: battle stations

/// War drums with a low two-note horn swelling under them.
private func klingonBattle() -> [Double] {
    let total = TourEffect.klingon.seconds
    var out = blank(total)
    var noise = Noise(seed: 0x6B1_A6_0D)
    var horn = blank(total - 0.2)
    for i in 0..<horn.count {   // a brassy fifth, D and A, with a slow swell
        let t = Double(i) / rate
        let swell = min(1, t / 0.9) * min(1, (Double(horn.count) / rate - t) / 0.4)
        let vibrato = 1 + 0.004 * sin(2 * .pi * 5 * t)
        var s = 0.0
        for (hz, level) in [(146.8, 1.0), (147.5, 0.8), (220.0, 0.7), (293.7, 0.35)] {
            let p = hz * vibrato * t
            s += (2 * (p - p.rounded(.down)) - 1) * level   // sawtooth
        }
        horn[i] = s * swell
    }
    add(&out, lowpass(horn, 1100), at: 0.2, gain: 0.22)
    func drum() -> [Double] {
        var phase = 0.0
        return (0..<Int(0.6 * rate)).map { i in
            let t = Double(i) / rate
            let hz = 85 + 170 * exp(-t / 0.035)
            phase += 2 * .pi * hz / rate
            let body = (sin(phase) + 0.45 * sin(2 * phase) + 0.2 * sin(3 * phase)) * exp(-t / 0.22)
            return body + noise.next() * exp(-t / 0.012) * 0.6
        }
    }
    for (beat, gain) in [(0.0, 1.0), (0.3, 0.6), (0.45, 0.8), (0.9, 1.0), (1.2, 0.6), (1.35, 0.8), (1.8, 1.1)] {
        add(&out, lowpass(drum(), 2600), at: beat + 0.02, gain: gain * 0.6)
    }
    out = echo(out, delay: 0.11, feedback: 0.25, mix: 0.25)
    fade(&out, in: 0.005, out: 0.35)
    return out
}

// MARK: James Bond: for your eyes only

/// A pistol shot, then a spy-style guitar chord (E minor with a major seventh and ninth),
/// plucked and shimmering. A chord only, no melody.
private func bondSting() -> [Double] {
    let total = TourEffect.bond.seconds
    var out = blank(total)
    var noise = Noise(seed: 0xB0_0D_7)
    let shot = (0..<Int(0.5 * rate)).map { i -> Double in
        let t = Double(i) / rate
        return noise.next() * (exp(-t / 0.035) + 0.12 * exp(-t / 0.25)) + sin(2 * .pi * 110 * t) * exp(-t / 0.04) * 0.9
    }
    add(&out, lowpass(shot, 4500), at: 0, gain: 0.9)
    let strings = [164.81, 196.0, 246.94, 311.13, 369.99]
    for (k, hz) in strings.enumerated() {   // plucked strings (Karplus-Strong), strummed
        let period = Int(rate / hz)
        var ring = (0..<period).map { _ in noise.next() }
        var pluck = [Double]()
        for i in 0..<Int(2.3 * rate) {
            let j = i % period
            let next = ring[(j + 1) % period]
            pluck.append(ring[j])
            ring[j] = (ring[j] + next) * 0.5 * 0.9965
        }
        add(&out, lowpass(pluck, 3200), at: 0.55 + Double(k) * 0.03, gain: 0.32)
    }
    for i in Int(0.55 * rate)..<out.count {   // the amp's tremolo
        out[i] *= 0.78 + 0.22 * sin(2 * .pi * 6.5 * Double(i) / rate)
    }
    out = echo(out, delay: 0.13, feedback: 0.3, mix: 0.25)
    fade(&out, in: 0.002, out: 0.6)
    return out
}

// MARK: The Borg: the collective

/// A deep machine drone that beats against itself, breathing hiss, and the clank of the cube.
private func borgCollective() -> [Double] {
    let total = TourEffect.borg.seconds
    var out = blank(total)
    var noise = Noise(seed: 0xB06_C0BE)
    for i in 0..<out.count {
        let t = Double(i) / rate
        var s = 0.0
        for k in 1...8 {
            let hz = 110.0 * Double(k)
            s += (sin(2 * .pi * hz * t) + sin(2 * .pi * (hz + 0.35 * Double(k)) * t)) / Double(k)
        }
        out[i] = s * 0.22 * (0.7 + 0.3 * sin(2 * .pi * 0.5 * t))
    }
    out = lowpass(out, 1800)
    var breath = (0..<out.count).map { _ in noise.next() }
    breath = lowpass(highpass(breath, 150), 700)
    for i in 0..<out.count {
        let t = Double(i) / rate
        out[i] += breath[i] * 0.9 * pow(sin(.pi * 0.7 * t), 2)
    }
    let partials: [(Double, Double)] = [(523, 1.0), (1187, 0.7), (1761, 0.55), (2873, 0.4), (3911, 0.25)]
    let clank = (0..<Int(0.3 * rate)).map { i -> Double in
        let t = Double(i) / rate
        let ring = partials.reduce(0.0) { $0 + sin(2 * .pi * $1.0 * t) * $1.1 } * exp(-t / 0.1)
        return ring * 0.35 + sin(2 * .pi * 160 * t) * exp(-t / 0.05) * 0.8
    }
    for at in [0.3, 0.9, 1.5, 2.1] { add(&out, clank, at: at, gain: 0.5) }
    out = echo(out, delay: 0.16, feedback: 0.35, mix: 0.3)
    fade(&out, in: 0.3, out: 0.45)
    return out
}
