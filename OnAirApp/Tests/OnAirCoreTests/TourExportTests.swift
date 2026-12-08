import Foundation
import XCTest
@testable import OnAirCore

/// `ONAIR_TOUR_EXPORT=/tmp/onair-tour-assets ONAIR_TOUR_CACHE="$HOME/Library/Application Support/On Air" swift test --filter TourExportTests`
/// Writes the exact screens and sounds the tour sends to the BUSY Bar and the house speakers.
/// Missing narration is made with Home Assistant's current Piper voice and added to the cache.
final class TourExportTests: XCTestCase {
    func testExportTour() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let outPath = env["ONAIR_TOUR_EXPORT"], let cachePath = env["ONAIR_TOUR_CACHE"] else { throw XCTSkip("set the paths") }
        let out = URL(fileURLWithPath: outPath)
        let cache = URL(fileURLWithPath: cachePath)
        let sounds = cache.appendingPathComponent("Sounds")
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let defaults = UserDefaults(suiteName: "net.leozh.OnAir")
        let engine = defaults?.string(forKey: "ttsEngine") ?? "tts.piper"
        let voice = defaults?.string(forKey: "haVoice") ?? "en_US-kathleen-medium"
        let voiceKey = "ha|\(engine)|\(voice)"
        let voiceDir = env["ONAIR_TOUR_VOICE_DIR"].map { URL(fileURLWithPath: $0) }
        let houseText = TourScript.houseLine(warningTemplate: "Bridge to Captain. Incoming transmission. Please report to your ready room. {app} in {minutes} {minuteWord}.{title}")
        let lines = TourScript.lines(for: .me, houseLine: houseText)
        let kit = TourSoundKit.load(from: sounds)
        let audioCache = TourAudioCache(folder: cache.appendingPathComponent("Tour"))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var manifest: [[String: Any]] = []
        var missing: [String] = []

        var houseRaw = Self.voice(houseText, voiceKey: voiceKey, cache: audioCache, voiceDir: voiceDir)
        if houseRaw == nil { missing.append("house line") }

        for (n, line) in lines.enumerated() {
            let theme = Themes.load(line.theme)
            let clip = TourScreens.clip(line, theme: theme, now: now)
            let dir = out.appendingPathComponent(String(format: "%02d", n))
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var framePaths: [String] = []
            for (i, frame) in clip.frames.enumerated() {
                let name = String(format: "frame-%04d.json", i)
                try write(frame, to: dir.appendingPathComponent(name))
                framePaths.append(name)
            }
            var entry: [String: Any] = [
                "index": n, "label": line.label, "scene": String(describing: line.scene), "theme": line.theme,
                "text": line.text, "minSeconds": line.minSeconds, "fps": clip.fps, "frames": framePaths,
            ]
            let raw = Self.voice(line.text, voiceKey: voiceKey, cache: audioCache, voiceDir: voiceDir)
            if let raw {
                let sound = kit.sound(for: line, voice: raw)
                try BarSound.wav(sound).write(to: dir.appendingPathComponent("bar.wav"))
                entry["barSeconds"] = BarSound.seconds(sound)
            } else { missing.append("line \(n): \(line.label)") }
            if let houseRaw, line.house != nil {
                try BarSound.wav(houseRaw).write(to: dir.appendingPathComponent("house.wav"))
                entry["houseSeconds"] = BarSound.seconds(houseRaw)
            }
            manifest.append(entry)
        }
        let last = lines[lines.count - 1]
        let base = TourScreens.clip(last, theme: Themes.load(last.theme), now: now).frames.first ?? []
        let beam = TourClip(frames: TourScreens.beamFrames(from: base, fps: 12, seconds: kit.beamSeconds), fps: 12, loops: false)
        for (i, frame) in beam.frames.enumerated() {
            try write(frame, to: out.appendingPathComponent(String(format: "beam-%04d.json", i)))
        }
        let beamSound = kit.beamSound()
        try BarSound.wav(beamSound).write(to: out.appendingPathComponent("beam.wav"))
        let meta: [String: Any] = ["lines": manifest, "beam": ["fps": beam.fps, "frames": beam.frames.count,
                                                              "seconds": BarSound.seconds(beamSound)],
                                   "missing": missing]
        let data = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: out.appendingPathComponent("manifest.json"))
        print("exported \(lines.count) lines, missing: \(missing)")
    }

    /// A cached line, or the matching file from the voice folder (made with the same Piper voice).
    private static func voice(_ text: String, voiceKey: String, cache: TourAudioCache, voiceDir: URL?) -> Data? {
        if let cached = cache.cachedNarration(text, voice: voiceKey) { return cached }
        let key = TourAudioCache.key([voiceKey, text])
        guard let url = voiceDir?.appendingPathComponent("\(key).mp3"), let data = try? Data(contentsOf: url),
              let raw = try? TourAudio.polish(BarSound.pcm(fromFile: url)), !data.isEmpty else { return nil }
        let file = cache.narrationFile(text, voice: voiceKey)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? raw.write(to: file, options: .atomic)
        return raw
    }

    private func write(_ pixels: [RGB?], to url: URL) throws {
        let rows = (0..<SignGeometry.height).map { y -> [[Int?]] in
            (0..<SignGeometry.width).map { x -> [Int?] in
                guard let p = pixels[y * SignGeometry.width + x] else { return [nil, nil, nil] }
                return [Int(p.r), Int(p.g), Int(p.b)]
            }
        }
        let data = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
        try data.write(to: url)
    }
}
