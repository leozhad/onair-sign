import EventKit
import Foundation

/// A calendar event as plain values, so the rules can be tested without EventKit.
public struct CalendarEventInfo: Sendable {
    public enum Response: Sendable { case accepted, tentative, declined, pending, organizer }

    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var isFree: Bool
    public var isCanceled: Bool
    /// Your reply. Nil when the event has no attendees (your own event).
    public var myResponse: Response?
    public var location: String
    public var url: String
    public var notes: String

    public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool = false, isFree: Bool = false,
                isCanceled: Bool = false, myResponse: Response? = nil, location: String = "", url: String = "",
                notes: String = "") {
        self.id = id; self.title = title; self.start = start; self.end = end; self.isAllDay = isAllDay
        self.isFree = isFree; self.isCanceled = isCanceled; self.myResponse = myResponse
        self.location = location; self.url = url; self.notes = notes
    }
}

/// The same filter as the Outlook source: busy or tentative, accepted (or yours), not all-day, not cancelled.
public enum EventKitRules {
    public static func meeting(from e: CalendarEventInfo) -> Meeting? {
        guard !e.isAllDay, !e.isFree, !e.isCanceled, e.end > e.start else { return nil }
        if let reply = e.myResponse, ![.accepted, .tentative, .organizer].contains(reply) { return nil }
        // Location first, so a link there wins over one buried in the notes.
        let platform = CalendarRules.platform(location: [e.location, e.url, e.notes].joined(separator: "\n"))
        return Meeting(id: "ek:\(e.id):\(Int(e.start.timeIntervalSince1970))", start: e.start, end: e.end,
                       platform: platform, title: e.title.trimmingCharacters(in: .whitespacesAndNewlines),
                       flight: FlightDetector.detect(title: e.title, location: e.location, notes: e.url + "\n" + e.notes))
    }

    /// Joins two sources. A meeting on both (same start and end, and the same title or app) is kept once,
    /// preferring the copy that knows its app.
    public static func merge(_ a: [Meeting], _ b: [Meeting]) -> [Meeting] {
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        var out = a
        for m in b {
            if let i = out.firstIndex(where: { o in
                abs(o.start.timeIntervalSince(m.start)) < 60 && abs(o.end.timeIntervalSince(m.end)) < 60
                    && (key(o.title) == key(m.title) || (o.platform == m.platform && o.platform != .other))
            }) {
                if out[i].platform == .other && m.platform != .other { out[i] = m }
            } else {
                out.append(m)
            }
        }
        return out.sorted { $0.start < $1.start }
    }
}

/// One calendar in the Calendar app, for the picker in Settings.
public struct CalendarInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let account: String

    public init(id: String, title: String, account: String) { self.id = id; self.title = title; self.account = account }
}

/// Calendars the Mac already syncs (System Settings > Internet Accounts: Google, iCloud, Exchange).
public final class EventKitCalendar: @unchecked Sendable {
    public let store = EKEventStore()

    public init() {}

    public static var hasAccess: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    public static var wasDenied: Bool {
        let s = EKEventStore.authorizationStatus(for: .event)
        return s == .denied || s == .restricted
    }

    /// Shows the macOS permission prompt the first time.
    public func requestAccess() async -> Bool {
        (try? await store.requestFullAccessToEvents()) ?? false
    }

    public func calendars() -> [CalendarInfo] {
        store.calendars(for: .event)
            .map { CalendarInfo(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "Other") }
            .sorted { ($0.account, $0.title) < ($1.account, $1.title) }
    }

    /// Meetings in the window from the chosen calendars (all calendars when the list is empty).
    public func meetings(from start: Date, to end: Date, calendarIDs: [String]) -> [Meeting] {
        guard Self.hasAccess else { return [] }
        let all = store.calendars(for: .event)
        let chosen = calendarIDs.isEmpty ? all : all.filter { calendarIDs.contains($0.calendarIdentifier) }
        guard !chosen.isEmpty else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: chosen)
        return store.events(matching: predicate).compactMap { EventKitRules.meeting(from: Self.info($0)) }
            .sorted { $0.start < $1.start }
    }

    static func info(_ e: EKEvent) -> CalendarEventInfo {
        var reply: CalendarEventInfo.Response?
        if e.organizer?.isCurrentUser == true {
            reply = .organizer
        } else if let me = e.attendees?.first(where: { $0.isCurrentUser }) {
            switch me.participantStatus {
            case .accepted, .delegated, .completed: reply = .accepted
            case .tentative: reply = .tentative
            case .declined: reply = .declined
            default: reply = .pending
            }
        }
        return CalendarEventInfo(
            id: e.calendarItemIdentifier, title: e.title ?? "", start: e.startDate, end: e.endDate,
            isAllDay: e.isAllDay, isFree: e.availability == .free, isCanceled: e.status == .canceled,
            myResponse: reply, location: e.location ?? "", url: e.url?.absoluteString ?? "", notes: e.notes ?? "")
    }
}
