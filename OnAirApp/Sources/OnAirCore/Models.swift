import Foundation

/// A call or meeting app On Air knows how to recognize.
public enum Platform: String, Codable, CaseIterable, Sendable {
    case zoom, teams, meet, slack, facetime, other

    /// A value saved by an older On Air for an app it no longer knows (Amazon Chime, retired)
    /// reads as a plain meeting.
    public init(from decoder: Decoder) throws {
        self = Platform(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }

    /// Name shown in the menu and Settings.
    public var displayName: String {
        switch self {
        case .zoom: return "Zoom"
        case .teams: return "Microsoft Teams"
        case .meet: return "Google Meet"
        case .slack: return "Slack Huddle"
        case .facetime: return "FaceTime"
        case .other: return "Meeting"
        }
    }

    /// Short upper-case label for the 72 x 16 LED screen.
    public var signLabel: String {
        switch self {
        case .zoom: return "ZOOM"
        case .teams: return "TEAMS"
        case .meet: return "MEET"
        case .slack: return "HUDDLE"
        case .facetime: return "FACETIME"
        case .other: return "MEETING"
        }
    }

    /// How the warning names it: "Zoom call in 3 minutes".
    public var spoken: String {
        switch self {
        case .zoom: return "Zoom call"
        case .teams: return "Teams call"
        case .meet: return "Google Meet"
        case .slack: return "Slack huddle"
        case .facetime: return "FaceTime call"
        case .other: return "Meeting"
        }
    }

    /// When two calls are live at once and started together, the first one here wins.
    public static let priority: [Platform] = [.zoom, .teams, .meet, .slack, .facetime]

    /// Apps On Air no longer supports. Themes that still name them load, and the name is ignored.
    public static let retired: Set<String> = ["chime"]
}

/// One calendar meeting, after filtering.
public struct Meeting: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let start: Date
    public let end: Date
    public let platform: Platform
    /// The raw calendar title. Never logged.
    public let title: String
    /// Set when the entry is a flight (FlightDetector): the sign shows the theme's flight screen,
    /// and there's no spoken warning.
    public let flight: Flight?

    public init(id: String, start: Date, end: Date, platform: Platform, title: String, flight: Flight? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.platform = platform
        self.title = title
        self.flight = flight
    }

    /// Spoken warnings and Home Assistant's meeting-soon event are for meetings, not flights.
    public var announces: Bool { flight == nil }
}

/// A meeting title rewritten for the sign and for speech.
public struct CleanTitle: Codable, Equatable, Sendable {
    public let display: String
    public let spoken: String

    public init(display: String, spoken: String) {
        self.display = display
        self.spoken = spoken
    }
}

/// The macOS Focus state, as reported by a Shortcuts automation or the iPhone.
public struct FocusState: Equatable, Sendable {
    public var isOn: Bool
    public var name: String
    public var source: String
    public var since: Date

    public init(isOn: Bool, name: String = "", source: String = "", since: Date = Date()) {
        self.isOn = isOn
        self.name = name
        self.source = source
        self.since = since
    }

    public static let off = FocusState(isOn: false)

    public var isDoNotDisturb: Bool {
        name.isEmpty || name.localizedCaseInsensitiveContains("disturb")
    }
}
