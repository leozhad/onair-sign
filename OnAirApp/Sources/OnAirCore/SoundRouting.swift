import Foundation

/// The kinds of sound On Air plays by itself. The tour panel's button clicks aren't one: they
/// are the panel's own, on the Mac's default output.
public enum SoundKind: String, CaseIterable, Sendable {
    /// The spoken warning before a meeting, and Test Announcement.
    case warning
    /// The theme's spoken page alert.
    case alert
    /// The tour's house-speaker demo. The tour's narration always plays on the BUSY Bar.
    case tour
}

/// Where a sound can play.
public enum SoundOutput: String, CaseIterable, Sendable {
    /// Home Assistant's media players (the house speakers).
    case homeAssistant
    /// The outputs chosen on this Mac.
    case mac
    /// The BUSY Bar's own speaker.
    case bar
}

/// Where the switches are kept: UserDefaults in the app, a dictionary in tests (so tests never
/// write to ~/Library/Preferences).
public protocol SoundSettingsStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: SoundSettingsStore {}

/// Where each kind of sound plays (Settings > Sound & Alerts): one switch per kind and output, in
/// UserDefaults. Which speakers an output means (the Home Assistant players, the Mac's outputs)
/// is set once per output, not per kind.
public struct SoundRouting {
    public let defaults: SoundSettingsStore

    public init(_ defaults: SoundSettingsStore = UserDefaults.standard) {
        self.defaults = defaults
    }

    /// "soundWarningHomeAssistant" and so on. Nil for the tour on the bar: its narration is the
    /// bar's, so there's nothing to choose.
    public static func key(_ kind: SoundKind, _ output: SoundOutput) -> String? {
        if kind == .tour && output == .bar { return nil }
        return "sound" + kind.rawValue.capitalized + output.rawValue.prefix(1).uppercased() + output.rawValue.dropFirst()
    }

    /// Before these switches, every kind played on every output that was set up, and on the bar
    /// only when its one switch was on. The defaults keep that: house speakers and the Mac on, the
    /// bar off (a user who had the bar on gets it from `migrate`).
    public static let registered: [String: Any] = {
        var all: [String: Any] = [:]
        for kind in SoundKind.allCases {
            for output in SoundOutput.allCases {
                if let key = key(kind, output) { all[key] = output != .bar }
            }
        }
        return all
    }()

    public func isOn(_ kind: SoundKind, _ output: SoundOutput) -> Bool {
        guard let key = Self.key(kind, output) else { return false }
        return Self.bool(defaults.object(forKey: key)) ?? Self.registered[key] as? Bool ?? false
    }

    /// A saved switch: a Bool, or the text that `defaults write` and launch arguments give ("YES", "1").
    static func bool(_ value: Any?) -> Bool? {
        switch value {
        case let b as Bool: return b
        case let s as String: return ["yes", "true", "1"].contains(s.lowercased()) ? true
            : ["no", "false", "0"].contains(s.lowercased()) ? false : nil
        default: return nil
        }
    }

    public func set(_ kind: SoundKind, _ output: SoundOutput, _ on: Bool) {
        guard let key = Self.key(kind, output) else { return }
        defaults.set(on, forKey: key)
    }

    /// The outputs `kind` plays on: the ones switched on for it that are set up (`available`).
    public func outputs(for kind: SoundKind, available: Set<SoundOutput>) -> Set<SoundOutput> {
        available.filter { isOn(kind, $0) }
    }

    public static let migratedKey = "migratedSoundRoutes"

    /// Once, on the first run with these switches: the old "Play on the BUSY Bar's speaker"
    /// switch (`barSpeakerKey`) covered meeting warnings and page alerts, so both get its value.
    /// The old switch is left as it was, so an older On Air still finds it.
    public static func migrate(_ defaults: SoundSettingsStore, barSpeakerKey: String) {
        guard bool(defaults.object(forKey: migratedKey)) != true else { return }
        let bar = bool(defaults.object(forKey: barSpeakerKey)) ?? false
        let routing = SoundRouting(defaults)
        routing.set(.warning, .bar, bar)
        routing.set(.alert, .bar, bar)
        defaults.set(true, forKey: migratedKey)
    }
}
