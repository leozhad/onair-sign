import XCTest
@testable import OnAirCore

/// A page alert's sound before its spoken line: where it comes from, how it's mixed and timed on
/// each output, and the name Home Assistant keeps it under. No network.
final class PageAlertSoundTests: XCTestCase {
    private let rate = BarSound.sampleRate

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("alert-sounds-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func tone(_ seconds: Double, hz: Double = 330) -> [Double] {
        (0..<Int(seconds * rate)).map { 0.3 * sin(2 * .pi * hz * Double($0) / rate) }
    }

    /// Also checks BarSound.wav: AVAudioFile has to read the file back.
    private func writeWAV(_ url: URL, seconds: Double) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try BarSound.wav(TourAudio.pcm(tone(seconds))).write(to: url)
    }

    private func clip(_ seconds: Double, theme: String = "tng", hz: Double = 330) -> AlertClip {
        AlertClip(theme: theme, samples: tone(seconds, hz: hz), level: 1, source: "test")
    }

    func testTheSoundIsOnByDefault() {
        XCTAssertEqual(AlertClip.settingKey, "alertSoundFirst")
        XCTAssertEqual(AlertClip.registered[AlertClip.settingKey] as? Bool, true)
        XCTAssertEqual(AlertClip.registered.count, 1)
    }

    func testEachOutputsOrderAndTiming() {
        let house = AlertSoundTiming(.homeAssistant, soundSeconds: 3)
        XCTAssertFalse(house.oneClip, "the house speakers play the sound, then a separate announcement")
        XCTAssertEqual(house.voiceAt, 3 + AlertSoundTiming.speakerStart, accuracy: 1e-9)
        XCTAssertEqual(AlertSoundTiming.speakerStart, 1.5)
        for output in [SoundOutput.mac, .bar] {
            let t = AlertSoundTiming(output, soundSeconds: 3)
            XCTAssertTrue(t.oneClip, "\(output): one clip, sound then voice")
            XCTAssertEqual(t.voiceAt, 2.8, accuracy: 1e-9, "\(output): the voice starts just before the sound ends")
        }
        XCTAssertEqual(AlertSoundTiming(.bar, soundSeconds: 0.1).voiceAt, 0, "never before the clip starts")
    }

    func testTheMixIsTheSoundThenTheVoice() {
        let alert = clip(2)
        let voice = TourAudio.pcm(tone(1, hz: 440))
        let mixed = alert.then(voice)
        XCTAssertEqual(mixed.count % 2, 0)
        XCTAssertEqual(BarSound.seconds(mixed), 2 + 1 - 0.2, accuracy: 0.001)
        XCTAssertEqual(BarSound.seconds(mixed), AlertSoundTiming(.bar, soundSeconds: alert.seconds).voiceAt + 1, accuracy: 0.001,
                       "the clip ends when the voice does")
        XCTAssertEqual(BarSound.seconds(alert.pcm), 2, accuracy: 0.001, "the house speakers' sound is the sound alone")
        XCTAssertEqual(BarSound.seconds(alert.then(Data())), 2, accuracy: 0.001)
        let peak = TourAudio.samples(from: alert.pcm).map(abs).max() ?? 0
        XCTAssertLessThanOrEqual(peak, 0.98, "brought to the voice's loudness, under the limit")
        XCTAssertGreaterThan(peak, 0.1)
    }

    func testTheSameSoundAsTheTour() throws {
        let voice = TourAudio.pcm(tone(1, hz: 440))
        let line = TourLine(label: "", scene: .alert, theme: "matrix", text: "", effect: .matrix)
        let builtIn = try XCTUnwrap(AlertClip.load(theme: "matrix", folder: nil))
        XCTAssertEqual(builtIn.then(voice), TourSoundKit.builtIn.sound(for: line, voice: voice), "matrix: the tour's synthesized alert")
        XCTAssertEqual(builtIn.seconds, TourEffect.matrix.seconds, accuracy: 0.01)
        XCTAssertEqual(builtIn.source, "built in")
    }

    func testYourFileWinsAndAnyThemeCanHaveOne() throws {
        let dir = try folder()
        try writeWAV(dir.appendingPathComponent("tng/alert.wav"), seconds: 2)
        try writeWAV(dir.appendingPathComponent("borg/alert.wav"), seconds: 9)          // cut to 6 s
        try writeWAV(dir.appendingPathComponent("kc-mine/alert.wav"), seconds: 1)       // a theme of yours

        let tng = try XCTUnwrap(AlertClip.load(theme: "tng", folder: dir))
        XCTAssertEqual(tng.seconds, 2, accuracy: 0.01)
        XCTAssertEqual(tng.source, "tng/alert.wav")
        XCTAssertEqual(tng.level, 1)
        let kit = TourSoundKit.load(from: dir)
        let line = TourLine(label: "", scene: .alert, theme: "tng", text: "", effect: .redAlert)
        let voice = TourAudio.pcm(tone(1, hz: 440))
        XCTAssertEqual(tng.then(voice), kit.sound(for: line, voice: voice), "the same clip the tour plays")

        XCTAssertEqual(try XCTUnwrap(AlertClip.load(theme: "borg", folder: dir)).seconds, TourSoundKit.maxAlertSeconds, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(AlertClip.load(theme: "kc-mine", folder: dir)).seconds, 1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(AlertClip.load(theme: "klingon", folder: dir)).source, "built in", "no file: synthesized")
        XCTAssertNil(AlertClip.load(theme: "kc-other", folder: dir), "a theme of yours without a file: the line alone")
        XCTAssertNil(AlertClip.load(theme: "plain", folder: nil))

        XCTAssertEqual(AlertClip.describe(theme: "tng", folder: dir), "Yours: tng/alert.wav")
        XCTAssertEqual(AlertClip.describe(theme: "klingon", folder: dir), "The theme's built-in sound")
        XCTAssertEqual(AlertClip.describe(theme: "kc-other", folder: dir), "None for this theme")
    }

    func testTheUploadNameFollowsTheThemeAndTheSound() {
        let name = clip(1).uploadName
        XCTAssertNotNil(name.range(of: #"^onair-alert-tng-[0-9a-f]{12}\.wav$"#, options: .regularExpression), name)
        XCTAssertEqual(clip(1).uploadName, name, "the same sound keeps its name, so it's uploaded once")
        XCTAssertNotEqual(clip(1, hz: 440).uploadName, name, "a changed file gets a new name")
        XCTAssertNotEqual(clip(1, theme: "borg").uploadName.prefix(17), name.prefix(17))
        XCTAssertTrue(clip(1, theme: "borg").uploadName.hasPrefix("onair-alert-borg-"))
    }

    func testTheWAVHeader() {
        let pcm = TourAudio.pcm(tone(0.5))
        let wav = BarSound.wav(pcm)
        XCTAssertEqual(wav.count, pcm.count + 44)
        XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: wav[8..<16], as: UTF8.self), "WAVEfmt ")
        let rate = wav[24..<28].withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        XCTAssertEqual(rate, 44_100)
        XCTAssertEqual(wav.suffix(pcm.count), pcm)
    }

    func testTheUploadFormAndTheMediaLink() {
        let body = HomeAssistantClient.multipart(boundary: "B", fields: [("media_content_id", HomeAssistantClient.mediaFolder)],
                                                 file: (field: "file", filename: "onair-alert-tng-0.wav", contentType: "audio/wav",
                                                        data: Data([1, 2, 3])))
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("--B\r\nContent-Disposition: form-data; name=\"media_content_id\"\r\n\r\nmedia-source://media_source/local/onair\r\n"))
        XCTAssertTrue(text.contains("--B\r\nContent-Disposition: form-data; name=\"file\"; filename=\"onair-alert-tng-0.wav\"\r\nContent-Type: audio/wav\r\n\r\n"))
        XCTAssertTrue(text.hasSuffix("\r\n--B--\r\n"))
        XCTAssertNotNil(body.range(of: Data([1, 2, 3])))

        XCTAssertEqual(HomeAssistantClient.mediaID(folder: HomeAssistantClient.mediaFolder, filename: "a.wav"),
                       "media-source://media_source/local/onair/a.wav")
        XCTAssertEqual(HomeAssistantClient.mediaID(folder: HomeAssistantClient.mediaRoot, filename: "a.wav"),
                       "media-source://media_source/local/a.wav")
    }
}
