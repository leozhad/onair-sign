import CoreAudio
import CoreMediaIO
import Darwin
import Foundation

/// Who is using the mic, the speakers and the camera right now.
public struct AudioSnapshot: Equatable, Sendable {
    /// Bundle IDs of processes with a running input stream.
    public var mic: [String]
    /// Bundle IDs of processes with a running output stream.
    public var out: [String]
    /// True if any camera is running in any app (device level).
    public var camera: Bool

    public init(mic: [String] = [], out: [String] = [], camera: Bool = false) {
        self.mic = mic
        self.out = out
        self.camera = camera
    }
}

/// Reads Core Audio process objects (macOS 14.2+). No permission prompt is needed.
public enum AudioProbe {
    public static func snapshot() -> AudioSnapshot {
        var mic = Set<String>(), out = Set<String>()
        for process in processObjects() {
            guard let id = bundleID(process) else { continue }
            if flag(process, kAudioProcessPropertyIsRunningInput) { mic.insert(id) }
            if flag(process, kAudioProcessPropertyIsRunningOutput) { out.insert(id) }
        }
        return AudioSnapshot(mic: mic.sorted(), out: out.sorted(), camera: cameraRunning())
    }

    private static func processObjects() -> [AudioObjectID] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func flag(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr && value != 0
    }

    private static func bundleID(_ object: AudioObjectID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var ref: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &ref) == noErr,
              let value = ref?.takeRetainedValue() else { return nil }
        let id = value as String
        return id.isEmpty ? nil : id
    }

    private static func cameraRunning() -> Bool {
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &addr, 0, nil, size, &used, &devices) == noErr else { return false }
        for device in devices {
            var running = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            var value: UInt32 = 0
            var got: UInt32 = 0
            if CMIOObjectGetPropertyData(device, &running, 0, nil, UInt32(MemoryLayout<UInt32>.size), &got, &value) == noErr,
               value != 0 { return true }
        }
        return false
    }
}

/// When a Chrome tab scan is worth an Apple Event. A scan answers "is this a Meet
/// call?", so it is only needed while Chrome is using audio (a meeting, or one
/// that went muted and keeps playing) or the camera is recording.
public enum ChromeTabPoll {
    /// One long-lived osascript scans this often. It used to be a fresh osascript
    /// every 5 s for as long as Chrome was open, which filled WindowServer's Mach
    /// port table and took the GUI session down.
    public static let interval: TimeInterval = 30

    public static func needed(chromeRunning: Bool, audio: AudioSnapshot) -> Bool {
        guard chromeRunning else { return false }
        let chrome = CallStateMachine.chrome
        return audio.camera
            || audio.mic.contains { $0.hasPrefix(chrome) }
            || audio.out.contains { $0.hasPrefix(chrome) }
    }
}

/// Names of running processes, read with libproc (no subprocess).
public enum ProcessList {
    public static func names() -> Set<String> {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var names = Set<String>()
        var buffer = [CChar](repeating: 0, count: 256)
        for pid in pids.prefix(Int(max(filled, 0))) where pid > 0 {
            if proc_name(pid, &buffer, UInt32(buffer.count)) > 0 {
                names.insert(String(cString: buffer))
            }
        }
        return names
    }
}

/// Turns raw signals into "which call am I on", with on and off delays.
public final class CallStateMachine {
    /// (platform, bundle ID prefix). Electron and Chromium apps hold the mic in helper
    /// processes, so a prefix match also catches e.g. com.tinyspeck.slackmacgap.helper.
    public static let apps: [(Platform, String)] = [
        (.zoom, "us.zoom."),
        (.teams, "com.microsoft.teams2"),
        (.slack, "com.tinyspeck.slackmacgap"),
        (.facetime, "com.apple.FaceTime"),
    ]
    public static let chrome = "com.google.Chrome"

    public var onAfter: TimeInterval
    public var offAfter: TimeInterval
    private var seenSince: [Platform: Date] = [:]
    private var lastSeen: [Platform: Date] = [:]
    private var active: [Platform: Date] = [:]
    private var meetLatched = false

    public init(onAfter: TimeInterval = 2, offAfter: TimeInterval = 15) {
        self.onAfter = onAfter
        self.offAfter = offAfter
    }

    /// Platforms the signals point to right now, before any delay.
    /// - zoomMeetingProcess: Zoom's CptHost process is running (also true while joined muted).
    /// - meetTabOpen: Chrome has a meet.google.com/xxx-xxxx-xxx tab (nil if Chrome is not running).
    public func raw(_ snap: AudioSnapshot, zoomMeetingProcess: Bool, meetTabOpen: Bool?) -> Set<Platform> {
        var found = Set<Platform>()
        for (platform, prefix) in Self.apps where snap.mic.contains(where: { $0.hasPrefix(prefix) }) {
            found.insert(platform)
        }
        if zoomMeetingProcess { found.insert(.zoom) }
        if let tab = meetTabOpen {
            let chromeMic = snap.mic.contains { $0.hasPrefix(Self.chrome) }
            let chromeOut = snap.out.contains { $0.hasPrefix(Self.chrome) }
            if tab && (chromeMic || (meetLatched && chromeOut)) {
                found.insert(.meet)
                meetLatched = true
            } else if !tab {
                meetLatched = false
            }
        } else {
            meetLatched = false
        }
        return found
    }

    /// Applies the delays. Returns the current call, or nil when not on a call.
    public func update(_ found: Set<Platform>, at now: Date) -> Platform? {
        for platform in found {
            if seenSince[platform] == nil { seenSince[platform] = now }
            lastSeen[platform] = now
            if active[platform] == nil, now.timeIntervalSince(seenSince[platform]!) >= onAfter {
                active[platform] = now
            }
        }
        for platform in seenSince.keys where !found.contains(platform) {
            seenSince[platform] = nil
        }
        for (platform, _) in active where now.timeIntervalSince(lastSeen[platform] ?? .distantPast) > offAfter {
            active[platform] = nil
        }
        guard let latest = active.values.max() else { return nil }
        let newest = active.filter { $0.value == latest }.map(\.key)
        return newest.min { (Platform.priority.firstIndex(of: $0) ?? 99) < (Platform.priority.firstIndex(of: $1) ?? 99) }
    }
}
