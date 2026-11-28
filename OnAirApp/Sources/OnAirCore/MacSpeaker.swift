import AVFoundation
import CoreAudio
import Foundation

/// A place this Mac can play sound: a built-in or plugged-in output, or an AirPlay receiver.
public struct AudioOutput: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable { case builtIn, airPlay, bluetooth, usb, display, other }

    /// The device UID, plus "#<data source>" for one AirPlay receiver.
    public let id: String
    public let name: String
    public let kind: Kind
    public let deviceUID: String
    public let dataSource: UInt32?

    public init(id: String, name: String, kind: Kind, deviceUID: String, dataSource: UInt32?) {
        self.id = id; self.name = name; self.kind = kind; self.deviceUID = deviceUID; self.dataSource = dataSource
    }

    public var symbol: String {
        switch kind {
        case .builtIn: return "laptopcomputer"
        case .airPlay: return "airplayaudio"
        case .bluetooth: return "headphones"
        case .usb: return "cable.connector"
        case .display: return "display"
        case .other: return "speaker.wave.2"
        }
    }
}

/// Lists outputs with Core Audio. AirPlay receivers are the data sources of the "AirPlay" device.
public enum AudioOutputs {
    static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func uint32Array(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                            _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [UInt32] {
        var addr = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var values = [UInt32](repeating: 0, count: Int(size) / MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &values) == noErr else { return [] }
        return values
    }

    static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        uint32Array(object, selector, scope).first
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    static func dataSourceName(_ device: AudioObjectID, _ source: UInt32) -> String? {
        var addr = address(kAudioDevicePropertyDataSourceNameForIDCFString, kAudioObjectPropertyScopeOutput)
        var id = source
        var name: Unmanaged<CFString>?
        return withUnsafeMutablePointer(to: &id) { idPtr in
            withUnsafeMutablePointer(to: &name) { namePtr in
                var translation = AudioValueTranslation(
                    mInputData: idPtr, mInputDataSize: UInt32(MemoryLayout<UInt32>.size),
                    mOutputData: namePtr, mOutputDataSize: UInt32(MemoryLayout<Unmanaged<CFString>?>.size))
                var size = UInt32(MemoryLayout<AudioValueTranslation>.size)
                guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &translation) == noErr else { return nil }
                return namePtr.pointee?.takeRetainedValue() as String?
            }
        }
    }

    static func hasOutput(_ device: AudioObjectID) -> Bool {
        !uint32Array(device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput).isEmpty
    }

    public static func deviceID(uid: String) -> AudioObjectID? {
        uint32Array(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
            .first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    public static func list() -> [AudioOutput] {
        var out: [AudioOutput] = []
        for device in uint32Array(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices) where hasOutput(device) {
            guard let uid = string(device, kAudioDevicePropertyDeviceUID) else { continue }
            let name = string(device, kAudioObjectPropertyName) ?? uid
            let transport = uint32(device, kAudioDevicePropertyTransportType) ?? 0
            switch transport {
            case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate:
                continue   // app loopback devices (Zoom, Teams) and aggregates aren't speakers
            case kAudioDeviceTransportTypeAirPlay:
                for source in uint32Array(device, kAudioDevicePropertyDataSources, kAudioObjectPropertyScopeOutput) {
                    out.append(AudioOutput(id: "\(uid)#\(source)", name: dataSourceName(device, source) ?? "AirPlay \(source)",
                                           kind: .airPlay, deviceUID: uid, dataSource: source))
                }
            default:
                let kind: AudioOutput.Kind
                switch transport {
                case kAudioDeviceTransportTypeBuiltIn: kind = .builtIn
                case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: kind = .bluetooth
                case kAudioDeviceTransportTypeUSB: kind = .usb
                case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: kind = .display
                default: kind = .other
                }
                out.append(AudioOutput(id: uid, name: name, kind: kind, deviceUID: uid, dataSource: nil))
            }
        }
        return out.sorted { ($0.kind == .airPlay ? 1 : 0, $0.name) < ($1.kind == .airPlay ? 1 : 0, $1.name) }
    }

    /// The choice that follows whatever output the Mac is set to (System Settings > Sound > Output).
    public static let systemDefaultID = "system-default"

    /// The Mac's current default output, as it appears in `list()`. For AirPlay, the receivers it
    /// is playing to now.
    public static func defaultOutputs(in all: [AudioOutput] = list()) -> [AudioOutput] {
        guard let device = uint32(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice),
              device != 0, let uid = string(device, kAudioDevicePropertyDeviceUID) else { return [] }
        let matches = all.filter { $0.deviceUID == uid }
        guard matches.count > 1 else { return matches }
        let current = Set(uint32Array(device, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput))
        return matches.filter { $0.dataSource.map(current.contains) ?? false }
    }

    /// The outputs for saved choices: each chosen output that's here now, and the Mac's default
    /// output if "System default" is chosen, without doubles.
    public static func resolve(_ ids: [String], all: [AudioOutput] = list(),
                               defaults: (([AudioOutput]) -> [AudioOutput])? = nil) -> [AudioOutput] {
        var out = all.filter { ids.contains($0.id) }
        if ids.contains(systemDefaultID) {
            for output in (defaults ?? { defaultOutputs(in: $0) })(all) where !out.contains(output) { out.append(output) }
        }
        return out
    }

    /// Points the AirPlay device at these receivers. Returns the earlier choice, to put back afterwards.
    static func selectDataSources(_ device: AudioObjectID, _ sources: [UInt32]) -> [UInt32]? {
        let before = uint32Array(device, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput)
        var addr = address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput)
        var values = sources
        var status = AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(values.count * MemoryLayout<UInt32>.size), &values)
        if status != noErr, sources.count > 1 {   // some systems take one receiver at a time
            var first = sources[0]
            status = AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &first)
        }
        return status == noErr ? before : nil
    }
}

/// A macOS voice for the picker.
public struct MacVoice: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let detail: String
}

/// Speaks with a macOS voice on chosen outputs, without changing the Mac's default output.
public final class MacSpeaker: @unchecked Sendable {
    private let synth = AVSpeechSynthesizer()

    public init() {}

    /// Installed voices for the user's language (and English), best quality first.
    public static func voices() -> [MacVoice] {
        let lang = String(Locale.preferredLanguages.first?.prefix(2) ?? "en")
        let rank: (AVSpeechSynthesisVoiceQuality) -> Int = { q in q == .premium ? 0 : q == .enhanced ? 1 : 2 }
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(lang) || $0.language.hasPrefix("en") }
            .filter { !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { (rank($0.quality), $0.name) < (rank($1.quality), $1.name) }
            .map { v in
                let quality = v.quality == .premium ? "Premium" : v.quality == .enhanced ? "Enhanced" : ""
                let region = Locale.current.localizedString(forIdentifier: v.language) ?? v.language
                return MacVoice(id: v.identifier, name: v.name, detail: [region, quality].filter { !$0.isEmpty }.joined(separator: ", "))
            }
    }

    /// Renders the speech to buffers first, then plays them on every output at once, at `volume`
    /// (0 to 1, where 1 is the voice's full level; the Mac's own volume still applies).
    public func speak(_ text: String, voiceID: String, outputs: [AudioOutput], volume: Float = 1) async throws {
        guard !outputs.isEmpty else { return }
        let buffers = await render(text, voiceID: voiceID)
        guard let format = buffers.first?.format else { throw OnAirError.badReply("no speech audio") }
        try await play(buffers, format: format, outputs: outputs, volume: volume)
    }

    /// Plays a clip in the bar's PCM (BarSound: 16-bit mono, 44.1 kHz) on every output at once,
    /// such as a page alert's sound mixed with its line.
    public func play(pcm: Data, outputs: [AudioOutput], volume: Float = 1) async throws {
        guard !outputs.isEmpty else { return }
        let frames = pcm.count / 2
        guard frames > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: BarSound.sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let out = buffer.floatChannelData?[0] else { throw OnAirError.badReply("no audio to play") }
        buffer.frameLength = AVAudioFrameCount(frames)
        pcm.withUnsafeBytes { raw in
            for (i, s) in raw.bindMemory(to: Int16.self).enumerated() { out[i] = Float(Int16(littleEndian: s)) / 32767 }
        }
        try await play([buffer], format: format, outputs: outputs, volume: volume)
    }

    /// Plays buffers on every output at once.
    private func play(_ buffers: [AVAudioPCMBuffer], format: AVAudioFormat, outputs: [AudioOutput], volume: Float) async throws {
        // AirPlay receivers share one Core Audio device: point it at all of them, then put it back.
        var restore: [(AudioObjectID, [UInt32])] = []
        let airplay = Dictionary(grouping: outputs.filter { $0.dataSource != nil }, by: \.deviceUID)
        for (uid, receivers) in airplay {
            if let device = AudioOutputs.deviceID(uid: uid),
               let before = AudioOutputs.selectDataSources(device, receivers.compactMap(\.dataSource)) {
                restore.append((device, before))
            }
        }
        defer { for (device, before) in restore where !before.isEmpty { _ = AudioOutputs.selectDataSources(device, before) } }

        let devices = Array(Set(outputs.map(\.deviceUID)))
        try await withThrowingTaskGroup(of: Void.self) { group in
            for uid in devices {
                guard let device = AudioOutputs.deviceID(uid: uid) else { continue }
                let isAirPlay = airplay[uid] != nil
                group.addTask {
                    try await self.play(buffers, format: format, on: device, leadIn: isAirPlay ? 0.8 : 0.1, volume: volume)
                }
            }
            try await group.waitForAll()
        }
    }

    /// The speech as the BUSY Bar's speaker plays it (see BarSound).
    public func renderForBar(_ text: String, voiceID: String) async -> Data {
        BarSound.pcm(from: await render(text, voiceID: voiceID))
    }

    private func render(_ text: String, voiceID: String) async -> [AVAudioPCMBuffer] {
        let utterance = AVSpeechUtterance(string: text)
        if !voiceID.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: voiceID) { utterance.voice = voice }
        return await withCheckedContinuation { continuation in
            var parts: [AVAudioPCMBuffer] = []
            var finished = false
            synth.write(utterance) { buffer in
                guard !finished else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                    finished = true
                    continuation.resume(returning: parts)
                    return
                }
                parts.append(Self.toFloat(pcm) ?? pcm)
            }
        }
    }

    /// The player node wants float samples; macOS voices often write 16-bit.
    static func toFloat(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.format.commonFormat != .pcmFormatFloat32,
              let target = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate,
                                         channels: buffer.format.channelCount),
              let converter = AVAudioConverter(from: buffer.format, to: target),
              let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: buffer.frameLength) else { return nil }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil ? out : nil
    }

    private func play(_ buffers: [AVAudioPCMBuffer], format: AVAudioFormat, on device: AudioObjectID,
                      leadIn: TimeInterval, volume: Float) async throws {
        let engine = AVAudioEngine()
        guard let unit = engine.outputNode.audioUnit else { throw OnAirError.badReply("no output unit") }
        var id = device
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                          &id, UInt32(MemoryLayout<AudioObjectID>.size))
        guard status == noErr else { throw OnAirError.badReply("can't use that output (\(status))") }
        let player = AVAudioPlayerNode()
        player.volume = min(1, max(0, volume))
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try engine.start()
        defer { engine.stop() }

        // A little silence first: AirPlay drops the first moment of sound while it connects.
        if let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate * leadIn)) {
            silence.frameLength = silence.frameCapacity
            player.scheduleBuffer(silence, completionHandler: nil)
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            for (n, buffer) in buffers.enumerated() {
                if n == buffers.count - 1 {
                    player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in done.resume() }
                } else {
                    player.scheduleBuffer(buffer)
                }
            }
            player.play()
        }
        try? await Task.sleep(nanoseconds: UInt64(leadIn * 1_000_000_000))   // let AirPlay drain
    }
}
