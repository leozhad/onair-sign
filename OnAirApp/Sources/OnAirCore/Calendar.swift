import Foundation

/// Turns raw calendar events into meetings On Air cares about.
public enum CalendarRules {
    private static let links: [(Platform, NSRegularExpression)] = [
        (.zoom, rx(#"https?://(?:[a-z0-9-]+\.)*zoom\.us/(?:j|my|wc)/"#)),
        (.meet, rx(#"https?://meet\.google\.com/[a-z]{3,}-[a-z]{4,}-[a-z]{3,}"#)),
        (.teams, rx(#"https?://teams\.(?:microsoft\.com|live\.com)/"#)),
        (.slack, rx(#"https?://app\.slack\.com/huddle/"#)),
        (.chime, rx(#"https?://(?:app\.)?chime\.aws/"#)),
    ]

    private static func rx(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants, so a failure here is a programming error.
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    /// The app a meeting uses, from the join link in its location. The earliest link wins.
    public static func platform(location: String) -> Platform {
        let range = NSRange(location.startIndex..., in: location)
        let hits = links.compactMap { platform, regex -> (Int, Platform)? in
            guard let match = regex.firstMatch(in: location, range: range) else { return nil }
            return (match.range.location, platform)
        }
        if let first = hits.min(by: { $0.0 < $1.0 }) { return first.1 }
        if location.localizedCaseInsensitiveContains("microsoft teams meeting") { return .teams }
        return .other
    }

    /// Busy or Tentative, accepted (or organizer), not all-day, not cancelled.
    public static func isUsable(_ event: [String: Any], accept: [String]) -> Bool {
        if event["isAllDay"] as? Bool == true || event["isCanceled"] as? Bool == true { return false }
        guard let status = event["status"] as? String, ["Busy", "Tentative"].contains(status) else { return false }
        guard let response = event["response"] as? String, accept.contains(response) else { return false }
        return true
    }

    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let isoFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    public static func parseDate(_ value: String) -> Date? {
        iso.date(from: value) ?? isoFraction.date(from: value)
    }

    /// Filters and sorts raw events.
    public static func meetings(from events: [[String: Any]], accept: [String]) -> [Meeting] {
        events.compactMap { event -> Meeting? in
            guard isUsable(event, accept: accept),
                  let startText = event["start"] as? String, let start = parseDate(startText),
                  let endText = event["end"] as? String, let end = parseDate(endText) else { return nil }
            let id = (event["meetingId"] as? String ?? "") + startText
            let title = (event["subject"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let location = event["location"] as? String ?? ""
            return Meeting(id: id, start: start, end: end, platform: platform(location: location), title: title,
                           flight: FlightDetector.detect(title: title, location: location))
        }
        .sorted { $0.start < $1.start }
    }

    /// The meeting happening now, and the next one to start.
    public static func current(in meetings: [Meeting], at now: Date) -> Meeting? {
        meetings.first { $0.start <= now && now < $0.end }
    }

    public static func next(in meetings: [Meeting], at now: Date) -> Meeting? {
        meetings.first { $0.start > now }
    }

    /// Pulls the JSON array out of a tool's text reply (the reply may wrap it in other text).
    public static func eventsJSON(fromToolText text: String) throws -> [[String: Any]] {
        guard let open = text.firstIndex(of: "["), let close = text.lastIndex(of: "]"), open < close else {
            throw OnAirError.badReply("calendar tool returned no list")
        }
        let data = Data(text[open...close].utf8)
        guard let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw OnAirError.badReply("calendar list was not a list of events")
        }
        return list
    }
}

public enum OnAirError: LocalizedError {
    case badReply(String)
    case timeout(String)
    case notConfigured(String)
    case http(Int, String)

    public var errorDescription: String? {
        switch self {
        case .badReply(let text): return text
        case .timeout(let text): return "Timed out: \(text)"
        case .notConfigured(let text): return text
        case .http(let code, let text): return "HTTP \(code): \(text)"
        }
    }
}
