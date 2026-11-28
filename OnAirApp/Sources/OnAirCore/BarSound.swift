import AVFoundation
import Foundation

/// Sound for the BUSY Bar's own speaker. The bar plays raw 16-bit little-endian mono PCM at
/// 44.1 kHz with no header, uploaded with a .wav name (the same as busylib's converter).
public enum BarSound {
    public static let sampleRate = 44_100.0

    static let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true)!

    /// Converts speech buffers (any rate, channels or sample type, all in one format) to the bar's PCM.
    public static func pcm(from buffers: [AVAudioPCMBuffer]) -> Data {
        guard let first = buffers.first, let converter = AVAudioConverter(from: first.format, to: target) else { return Data() }
        var queue = buffers[...]
        var out = Data()
        let ratio = sampleRate / first.format.sampleRate
        while true {
            let capacity = AVAudioFrameCount(Double(max(4096, Int(first.frameLength))) * ratio + 1024)
            guard let chunk = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { break }
            var error: NSError?
            let status = converter.convert(to: chunk, error: &error) { _, input in
                if let next = queue.popFirst() {
                    input.pointee = .haveData
                    return next
                }
                input.pointee = .endOfStream
                return nil
            }
            if chunk.frameLength > 0, let samples = chunk.int16ChannelData {
                out.append(UnsafeBufferPointer(start: samples[0], count: Int(chunk.frameLength)))
            }
            if status == .endOfStream || status == .error || chunk.frameLength == 0 { break }
        }
        return out
    }

    /// Decodes an audio file (MP3, WAV, AIFF, M4A) to the bar's PCM.
    public static func pcm(fromFile url: URL) throws -> Data {
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw OnAirError.badReply("couldn't read \(url.lastPathComponent)")
        }
        try file.read(into: buffer)
        return pcm(from: [buffer])
    }

    /// How long a PCM clip plays, in seconds.
    public static func seconds(_ pcm: Data) -> Double { Double(pcm.count / 2) / sampleRate }
}
