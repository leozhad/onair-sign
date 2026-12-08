import Foundation
import OnAirCore

/// UserDefaults keys and defaults. Views bind to these with @AppStorage.
enum Prefs {
    enum Key {
        static let haURL = "haURL", haTokenService = "haTokenService", personEntity = "personEntity"
        static let speakers = "speakers", ttsEngine = "ttsEngine", volume = "volume"
        static let quietStart = "quietStart", quietEnd = "quietEnd", announceMinutes = "announceMinutes"
        static let announce = "announce", speakTitles = "speakTitles", shareTitlesWithHA = "shareTitlesWithHA"
        /// At home, don't speak meeting warnings while someone is using this Mac.
        static let quietWhenActive = "quietWhenActive"
        /// Minutes after the last input that still count as using this Mac (1 to 15).
        static let quietActiveMinutes = "quietActiveMinutes"
        static let calendarEnabled = "calendarEnabled", calendarCommand = "calendarCommand", calendarTool = "calendarTool"
        static let aiTitles = "aiTitles", awsConfigDir = "awsConfigDir", signingHelper = "signingHelper"
        static let barEnabled = "barEnabled", barHost = "barHost", barKeyService = "barKeyService"
        static let showFocus = "showFocus", showNext = "showNext", showTitles = "showTitles", nextWindowHours = "nextWindowHours"
        static let idleText = "idleText", idleIconPath = "idleIconPath", brightness = "brightness"
        /// Guest mode: a temporary sign for the guest room, with the guest's name.
        static let guestMode = "guestMode", guestName = "guestName"
        static let focusFromPhone = "focusFromPhone", focusEntity = "focusEntity"
        static let pausedUntil = "pausedUntil"
        static let macCalendars = "macCalendars", macCalendarIDs = "macCalendarIDs"
        static let awsSource = "awsSource", awsProfile = "awsProfile", bedrockRegion = "bedrockRegion", bedrockModel = "bedrockModel"
        static let haVoice = "haVoice", macOutputs = "macOutputs", macVoice = "macVoice"
        static let menuBarStyle = "menuBarStyle", idleTag = "idleTag", focusReportedAt = "focusReportedAt"
        static let focusDirect = "focusDirect", themeSlug = "themeSlug"
        static let alertsEnabled = "alertsEnabled", alertSpeak = "alertSpeak", alertEntity = "alertEntity"
        static let alertLabel = "alertLabel", alertMinutes = "alertMinutes"
        /// Page email: part of the paging service's sender address (empty = off), and optionally of its name.
        static let pageFromEmail = "pageFromEmail", pageSender = "pageSender", pageSenderName = "pageSenderName"
        static let pageLabelMode = "pageLabelMode", aiPageTitles = "aiPageTitles", awayIdle = "awayIdle"
        static let alertSpeakTitle = "alertSpeakTitle", stayAwakeHome = "stayAwakeHome"
        /// Mac-off mode: keep the bar's On Air Home app fed with a heartbeat and the next meetings.
        static let macOffMode = "macOffMode"
        /// Update On Air Home on the bar when this On Air carries a newer version (default on).
        static let barAppAutoUpdate = "barAppAutoUpdate"
        /// Announcements on the BUSY Bar's own speaker: on or off, whose voice ("ha" or "mac"), volume.
        /// `barSpeaker` is the old single switch; since Settings > Sound & Alerts, SoundRouting's switches
        /// decide (it's kept so an older On Air still finds it).
        static let barSpeaker = "barSpeaker", barVoice = "barVoice", barVolume = "barVolume"
        /// Announcements on this Mac's outputs: 5 to 100, where 100 is the voice's full level.
        static let macVolume = "macVolume"
        /// Page alerts: play the theme's alert sound before the spoken line (default on).
        static let alertSoundFirst = AlertClip.settingKey
        static let updateAutoCheck = "updateAutoCheck", updateCheckedAt = "updateCheckedAt", updateSkipped = "updateSkipped"
        /// Set when On Air's own Set Up made the Roles Anywhere stack, so it can offer Remove.
        static let raStack = "rolesAnywhereStack", raRegion = "rolesAnywhereRegion", raAdminProfile = "rolesAnywhereAdminProfile"
    }

    /// Where Set Up puts the Roles Anywhere files and the signing helper.
    static let rolesAnywhereFolder = "~/Library/Application Support/On Air/AWS"

    /// Where Bedrock credentials come from.
    enum AWSSource: String, CaseIterable {
        case cliProfile, rolesAnywhere
        var label: String { self == .cliProfile ? "AWS CLI profile" : "IAM Roles Anywhere" }
    }

    enum MenuBarStyle: String, CaseIterable {
        case bar, icon, symbol
        var label: String {
            switch self {
            case .bar: return "Mini BUSY Bar"
            case .icon: return "Sign icon"
            case .symbol: return "Simple symbol"
            }
        }
    }

    static let defaults: [String: Any] = [
        Key.haURL: "http://homeassistant.local:8123",
        Key.haTokenService: "onair-ha-token",
        Key.personEntity: "",
        Key.speakers: "",
        Key.ttsEngine: "tts.piper",
        Key.volume: 35,
        Key.quietStart: 6,
        Key.quietEnd: 21,
        Key.announceMinutes: 3,
        Key.announce: true,
        Key.quietWhenActive: true,
        Key.quietActiveMinutes: 1,
        Key.speakTitles: true,
        Key.shareTitlesWithHA: true,
        Key.calendarEnabled: false,
        Key.calendarCommand: "",
        Key.calendarTool: "calendar_view",
        Key.aiTitles: true,
        Key.awsConfigDir: rolesAnywhereFolder,
        Key.signingHelper: "",
        Key.barEnabled: false,
        Key.barHost: "10.0.4.20",
        Key.barKeyService: "busybar-access-key",
        Key.showFocus: true,
        Key.showNext: true,
        Key.showTitles: true,
        Key.nextWindowHours: 12,
        Key.idleText: "",
        Key.idleIconPath: "",
        Key.brightness: -1,
        Key.guestMode: false,
        Key.guestName: "",
        Key.focusFromPhone: false,
        Key.focusEntity: "",
        Key.pausedUntil: 0.0,
        Key.macCalendars: false,
        Key.macCalendarIDs: "",
        Key.awsSource: AWSSource.cliProfile.rawValue,
        Key.awsProfile: "default",
        Key.bedrockRegion: "us-west-2",
        Key.bedrockModel: "auto",   // BedrockCatalog.automatic: the newest Claude Haiku
        Key.haVoice: "",
        Key.macOutputs: "",
        Key.macVoice: "",
        Key.menuBarStyle: MenuBarStyle.bar.rawValue,
        Key.idleTag: "",
        Key.focusReportedAt: 0.0,
        Key.focusDirect: true,
        Key.themeSlug: "tng",
        Key.alertsEnabled: true,
        Key.alertSpeak: true,
        Key.alertEntity: "",
        Key.alertLabel: "SEV 2",
        Key.alertMinutes: 30,
        Key.pageFromEmail: true,
        Key.pageSender: "",
        Key.pageSenderName: "",
        Key.pageLabelMode: "severity",
        Key.aiPageTitles: true,
        Key.awayIdle: true,
        Key.alertSpeakTitle: true,
        Key.stayAwakeHome: true,
        Key.macOffMode: false,
        Key.barAppAutoUpdate: true,
        Key.barSpeaker: false,
        Key.barVoice: "ha",
        Key.barVolume: 40,
        Key.macVolume: 100,
        Key.updateAutoCheck: true,
        Key.updateCheckedAt: 0.0,
        Key.updateSkipped: "",
        Key.raStack: "",
        Key.raRegion: "",
        Key.raAdminProfile: "",
    ]

    static func date(_ key: String) -> Date? {
        let t = d.double(forKey: key)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    static func set(_ key: String, _ value: Any?) {
        if let date = value as? Date { d.set(date.timeIntervalSince1970, forKey: key) } else { d.set(value, forKey: key) }
    }

    /// A list kept as one line per item (calendar IDs, output IDs).
    static func lines(_ key: String) -> [String] {
        string(key).split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    static func setLines(_ key: String, _ items: [String]) {
        d.set(items.joined(separator: "\n"), forKey: key)
    }

    static func register() {
        let all = defaults.merging(SoundRouting.registered) { mine, _ in mine }.merging(AlertClip.registered) { mine, _ in mine }
        UserDefaults.standard.register(defaults: all)
    }

    /// Where each kind of sound plays (Settings > Sound & Alerts).
    static var routing: SoundRouting { SoundRouting(d) }

    /// Once: the old BUSY Bar speaker switch becomes the bar's switch for warnings and page alerts.
    static func migrateSoundRoutes() {
        SoundRouting.migrate(d, barSpeakerKey: Key.barSpeaker)
    }

    static var d: UserDefaults { .standard }
    static func string(_ key: String) -> String { d.string(forKey: key) ?? "" }
    static func int(_ key: String) -> Int { d.integer(forKey: key) }
    static func bool(_ key: String) -> Bool { d.bool(forKey: key) }

    static func expand(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    static var speakerList: [String] {
        string(Key.speakers).split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" }).map(String.init)
    }

    static var calendarCommandArgs: [String] {
        string(Key.calendarCommand).split(separator: " ").map(String.init)
    }

    static var pausedUntil: Date? {
        let t = d.double(forKey: Key.pausedUntil)
        return t > Date().timeIntervalSince1970 ? Date(timeIntervalSince1970: t) : nil
    }

    static func pause(until date: Date?) {
        d.set(date?.timeIntervalSince1970 ?? 0, forKey: Key.pausedUntil)
    }

    /// Before themes, the idle words were saved settings. Saved copies of the old defaults would
    /// pin every theme to TNG's words, so they are cleared once.
    static func migrateToThemes() {
        guard !d.bool(forKey: "migratedThemes") else { return }
        d.set(true, forKey: "migratedThemes")
        if d.string(forKey: Key.idleText) == "Ready Room" { d.removeObject(forKey: Key.idleText) }
        if d.string(forKey: Key.idleTag) == "1701-D" { d.removeObject(forKey: Key.idleTag) }
    }

    /// One-time import from the earlier Python helper's config, if it exists.
    static func importLegacyConfig() {
        guard !d.bool(forKey: "importedLegacy") else { return }
        d.set(true, forKey: "importedLegacy")
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/onair/config.json")
        guard let data = try? Data(contentsOf: url),
              let cfg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let ha = cfg["ha_url"] as? String { d.set(ha, forKey: Key.haURL) }
        if let svc = cfg["ha_token_keychain"] as? String { d.set(svc, forKey: Key.haTokenService) }
        if let minutes = cfg["announce_minutes"] as? Int { d.set(minutes, forKey: Key.announceMinutes) }
        if let cal = cfg["calendar"] as? [String: Any] {
            if let on = cal["enabled"] as? Bool { d.set(on, forKey: Key.calendarEnabled) }
            if let cmd = cal["command"] as? [String] { d.set(cmd.joined(separator: " "), forKey: Key.calendarCommand) }
            if let tool = cal["tool"] as? String { d.set(tool, forKey: Key.calendarTool) }
        }
    }
}

/// Names for Settings > Sound & Alerts and its messages.
extension SoundKind {
    var label: String {
        switch self {
        case .warning: return "Meeting warnings"
        case .alert: return "Page alerts"
        case .tour: return "The tour"
        }
    }
}

extension SoundOutput {
    var label: String {
        switch self {
        case .homeAssistant: return "House speakers"
        case .mac: return "This Mac"
        case .bar: return "BUSY Bar"
        }
    }
}
