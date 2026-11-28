import CryptoKit
import Foundation

/// A page alert's sound, played before its spoken line (Settings > Page Alerts > Play the theme's
/// alert sound first). The same sound the tour plays for the theme: your file in
/// Sounds/<theme>/alert.*, else a built-in theme's synthesized one.
public struct AlertClip: Sendable {
    /// The setting's key, and its default: on.
    public static let settingKey = "alertSoundFirst"
    public static let registered: [String: Any] = [settingKey: true]

    public let theme: String
    /// The sound as found, -1 ... 1, before it's brought to the voice's loudness.
    public let samples: [Double]
    /// Loudness next to the voice, as the tour mixes it: 1 for your file, the effect's own level otherwise.
    public let level: Double
    /// Where it came from, for the log: "tng/alert.wav", or "built in".
    public let source: String

    public init(theme: String, samples: [Double], level: Double, source: String) {
        self.theme = theme; self.samples = samples; self.level = level; self.source = source
    }

    /// The theme's alert sound: your file first, then the built-in theme's synthesized sound.
    /// Nil for a theme of yours without a file: the line is spoken alone.
    public static func load(theme: String, folder: URL?) -> AlertClip? {
        if let mine = TourSoundKit.yourAlert(in: folder, theme: theme) {
            return AlertClip(theme: theme, samples: mine.samples, level: 1, source: mine.file)
        }
        guard let effect = TourEffect(themeSlug: theme) else { return nil }
        return AlertClip(theme: theme, samples: effect.samples, level: effect.level, source: "built in")
    }

    /// What Settings shows for the theme's sound, without decoding it.
    public static func describe(theme: String, folder: URL?) -> String {
        if let url = TourSoundKit.file(in: folder, theme: theme, name: "alert") { return "Yours: \(theme)/\(url.lastPathComponent)" }
        return TourEffect(themeSlug: theme) == nil ? "None for this theme" : "The theme's built-in sound"
    }

    public var seconds: Double { Double(samples.count) / BarSound.sampleRate }

    /// The sound alone as bar PCM, at about the voice's loudness (for the house speakers).
    public var pcm: Data { TourAudio.pcm(TourAudio.matched(samples, level: level)) }

    /// One clip, as the tour mixes it: the sound, then the voice starting just before it ends
    /// (for this Mac and the BUSY Bar).
    public func then(_ voice: Data) -> Data { TourAudio.mix(alert: samples, level: level, voice: voice) }

    /// The name Home Assistant keeps the sound under: the theme and a hash of the WAV, so an
    /// unchanged sound is uploaded once and a changed file gets a new name.
    public var uploadName: String { Self.uploadName(theme: theme, wav: BarSound.wav(pcm)) }

    static func uploadName(theme: String, wav: Data) -> String {
        let hash = SHA256.hash(data: wav).prefix(6).map { String(format: "%02x", $0) }.joined()
        return "onair-alert-\(theme)-\(hash).wav"
    }
}

/// When the voice starts after the alert sound, on each output.
public struct AlertSoundTiming: Equatable, Sendable {
    /// True: one clip, sound then voice (this Mac, the BUSY Bar). False: the sound, then a
    /// separate announcement (house speakers, where Home Assistant plays each on its own).
    public let oneClip: Bool
    /// Seconds from the sound's start to the voice's start.
    public let voiceAt: Double

    /// How long a Sonos takes to start an announcement after Home Assistant sends it.
    public static let speakerStart = 1.5

    public init(_ output: SoundOutput, soundSeconds: Double) {
        switch output {
        case .homeAssistant:
            oneClip = false
            voiceAt = soundSeconds + Self.speakerStart
        case .mac, .bar:
            oneClip = true
            voiceAt = max(0, soundSeconds - TourAudio.effectOverlap)
        }
    }
}
