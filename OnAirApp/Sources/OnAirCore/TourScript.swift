import Foundation

// The tour's script: what the BUSY Bar shows and says, line by line, in the calm style of a
// starship computer. Every line has two versions: one spoken to you, and one spoken to a guest
// on your behalf. Names are filled in when the tour runs; none are written here.

/// Who the tour speaks to.
public enum TourAudience: Equatable, Sendable {
    /// You: "This is your On Air display."
    case me
    /// Someone else, on your behalf: "Welcome, {guest}. This is the On Air display, outside {owner}'s office."
    case guest(name: String, owner: String)

    /// What a guest's narration calls you when no name is set.
    public static let unnamedOwner = "your host"
    /// Names are cut to this many characters.
    public static let maxName = 40

    /// The first word of a full name ("Sam Rivera" gives "Sam"), for the owner's default name.
    public static func firstName(of fullName: String) -> String {
        String(fullName.split(whereSeparator: \.isWhitespace).first ?? "")
    }

    /// A name as the narration says it: on one line, without the braces the script uses, and short.
    public static func clean(_ name: String) -> String {
        let words = name.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        let plain = words.joined(separator: " ").filter { $0 != "{" && $0 != "}" }
        return String(plain.prefix(maxName)).trimmingCharacters(in: .whitespaces)
    }
}

/// What a line puts on the bar. `flight` is the next screen for a flight in the calendar,
/// `inFlight` On Air Home's live flight screen while the flight is in the air, `ride` its
/// Uber ride screen on the way home after the flight lands, and `guest` Guest room mode.
public enum TourScene: Sendable { case idle, next, soon, call, dnd, alert, away, flight, inFlight, ride, guest }

/// One line of the tour.
public struct TourLine: Equatable, Sendable {
    public let label: String
    public let scene: TourScene
    /// The built-in theme the bar shows during the line.
    public let theme: String
    public let text: String
    /// The line holds the screen at least this long (for screens with a longer animation).
    public var minSeconds: Double = 0
    /// A chime plays before the line.
    public var chime = false
    /// Said next on the house speakers, after the bar's line.
    public var house: String?
    /// The theme's alert sound, played just before the line.
    public var effect: TourEffect?
    /// The line introduces its theme: your intro sound for the theme, if you've added one, plays
    /// before it (see TourSoundKit).
    public var intro = false
}

/// One entry in the panel's step list: a line, the house speakers, or the beam-out.
public struct TourStep: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case line(Int), house(Int), energize }
    public let id: Int
    public let kind: Kind
    public let label: String
    public let caption: String
}

public enum TourScript {
    /// The built-in themes the tour shows, in order.
    public static let themes = ["tng", "matrix", "klingon", "bond", "borg"]
    public static let houseLabel = "House speakers"
    public static let energizeLabel = "Energize"
    /// The made-up meeting the tour's screens and house announcement use.
    public static let meetingTitle = CleanTitle(display: "Team Sync", spoken: "team sync")
    /// The made-up guest for Guest mode's tour screen.
    public static let guestName = "Maya"
    /// The made-up flight the tour's flight screens show. It lands at LAX, where the ride home starts.
    public static let flight = Flight(route: "SEA-LAX", number: "ZZ 123")

    /// A line in both versions. `{guest}` and `{owner}` are filled in when the tour runs.
    struct Entry {
        let label: String
        let scene: TourScene
        let theme: String
        let me: String
        let guest: String
        var minSeconds: Double = 0
        var chime = false
        var effect: TourEffect?
        /// The line that presents the theme, where its intro sound plays (for TNG, the Themes line).
        var intro = false
        /// The line that leads into the house speakers, and its words when there are none.
        var house = false
        var meWithoutHouse = ""
        var guestWithoutHouse = ""
    }

    static let entries: [Entry] = [
        Entry(label: "Welcome", scene: .idle, theme: "tng",
              me: "Welcome. This is your On Air display, outside your office. Beginning a tour of its functions. Please watch the display.",
              guest: "Welcome, {guest}. This is the On Air display, outside {owner}'s office. Beginning a tour of its functions. Please watch the display.",
              chime: true),
        Entry(label: "Standby", scene: .idle, theme: "tng",
              me: "This is the standby screen. When you're free, it shows the time, and your ready room is open.",
              guest: "This is the standby screen. When {owner} is free, it shows the time, and the ready room is open."),
        Entry(label: "Next meeting", scene: .next, theme: "tng",
              me: "When a meeting is scheduled, the display shows the time and title of your next meeting.",
              guest: "When a meeting is scheduled, the display shows the time and title of {owner}'s next meeting."),
        Entry(label: "Warning", scene: .soon, theme: "tng",
              me: "Three minutes before your meeting begins, the display gives a warning, and the speakers in the house announce it. Listen.",
              guest: "Three minutes before a meeting begins, the display gives a warning, and the speakers in the house announce it. Listen.",
              house: true,
              meWithoutHouse: "Three minutes before your meeting begins, the display gives a warning.",
              guestWithoutHouse: "Three minutes before a meeting begins, the display gives a warning."),
        Entry(label: "On air", scene: .call, theme: "tng",
              me: "When you're on a call, the display goes on the air. Visitors are asked not to enter, unless it is important.",
              guest: "When {owner} is on a call, the display goes on the air. Please do not enter, unless it is important."),
        Entry(label: "Next flight", scene: .flight, theme: "tng",
              me: "When a flight is in your calendar, the display recognises it, and shows the departure in the theme's style. Here, a shuttlecraft. A flight is never announced as a call.",
              guest: "When a flight is in {owner}'s calendar, the display recognises it, and shows the departure in the theme's style. Here, a shuttlecraft. A flight is never announced as a call."),
        Entry(label: "In flight", scene: .inFlight, theme: "tng",
              me: "While you're travelling, the display follows your flight live, from FlightAware through Home Assistant. The shuttle crosses the route, with altitude, speed, aircraft, miles to go, and landing time.",
              guest: "While {owner} is travelling, the display follows the flight live, from FlightAware through Home Assistant. The shuttle crosses the route, with altitude, speed, aircraft, miles to go, and landing time."),
        Entry(label: "Ride home", scene: .ride, theme: "tng",
              me: "When your flight lands in Los Angeles, the display follows your Uber ride home in the theme's style. The driver, car, and plate, the pickup time, when you'll be home, and how far the car is from home.",
              guest: "When {owner}'s flight lands in Los Angeles, the display follows the Uber ride home in the theme's style. The driver, car, and plate, the pickup time, when {owner} will be home, and how far the car is from home.",
              minSeconds: 18),
        Entry(label: "Do not disturb", scene: .dnd, theme: "tng",
              me: "When you need time without interruptions, the display shows do not disturb.",
              guest: "When {owner} needs time without interruptions, the display shows do not disturb."),
        Entry(label: "Guest room", scene: .guest, theme: "tng",
              me: "When a guest stays, turn on Guest room and type their name. The bar shows it like this, in the theme's style. Page alerts still come through.",
              guest: "When {owner} has a guest, the bar shows the guest's name in the theme's style. Page alerts still come through.",
              minSeconds: 9),
        Entry(label: "Red alert", scene: .alert, theme: "tng",
              me: "If you're paged about an urgent problem at work, the display goes to red alert, and you may need to respond right away.",
              guest: "If {owner} is paged about an urgent problem at work, the display goes to red alert, and {owner} may need to respond right away.",
              minSeconds: 7, effect: .redAlert),
        Entry(label: "Themes", scene: .idle, theme: "tng",
              me: "Your display can also change its appearance. Five themes are built in. You have been viewing the Next Generation theme.",
              guest: "The display can also change its appearance. Five themes are built in. You have been viewing the Next Generation theme.",
              intro: true),
        Entry(label: "The Matrix", scene: .idle, theme: "matrix",
              me: "Theme two. The Matrix. Green code falls like rain.",
              guest: "Theme two. The Matrix. Green code falls like rain.",
              intro: true),
        Entry(label: "Matrix alert", scene: .alert, theme: "matrix",
              me: "Each theme has its own alert. In the Matrix, the code turns red. System failure. Agents are coming.",
              guest: "Each theme has its own alert. In the Matrix, the code turns red. System failure. Agents are coming.",
              effect: .matrix),
        Entry(label: "Klingon", scene: .idle, theme: "klingon",
              me: "Theme three. Klingon. The emblem of the Klingon Empire, in amber and red.",
              guest: "Theme three. Klingon. The emblem of the Klingon Empire, in amber and red.",
              intro: true),
        Entry(label: "Klingon alert", scene: .alert, theme: "klingon",
              me: "The Klingon alert. Battle stations, warrior. Today is a good day to die.",
              guest: "The Klingon alert. Battle stations, warrior. Today is a good day to die.",
              effect: .klingon),
        Entry(label: "James Bond", scene: .idle, theme: "bond",
              me: "Theme four. James Bond. A dot crosses the screen, and opens into a gun barrel. Then, a martini.",
              guest: "Theme four. James Bond. A dot crosses the screen, and opens into a gun barrel. Then, a martini.",
              minSeconds: 13.5, intro: true),
        Entry(label: "Bond alert", scene: .alert, theme: "bond",
              me: "The Bond alert. Code red. This page is for your eyes only.",
              guest: "The Bond alert. Code red. This page is for your eyes only.",
              minSeconds: 6, effect: .bond),
        Entry(label: "Bond jet", scene: .inFlight, theme: "bond",
              me: "And when you travel, the Bond theme sends a private jet.",
              guest: "And when {owner} travels, the Bond theme sends a private jet.",
              minSeconds: 6),
        Entry(label: "Borg", scene: .idle, theme: "borg",
              me: "Theme five. The Borg. This display has been assimilated. Resistance is futile.",
              guest: "Theme five. The Borg. This display has been assimilated. Resistance is futile.",
              intro: true),
        Entry(label: "Borg alert", scene: .alert, theme: "borg",
              me: "The Borg alert. We are the Borg. Your page has been added to the collective.",
              guest: "The Borg alert. We are the Borg. This page has been added to the collective.",
              effect: .borg),
        Entry(label: "Away", scene: .away, theme: "tng",
              me: "When you leave home with no flight to follow, the display rests on a quiet screen until you return.",
              guest: "When {owner} leaves home with no flight to follow, the display rests on a quiet screen until {owner} returns."),
        Entry(label: "Complete", scene: .idle, theme: "tng",
              me: "Tour complete. Returning to normal operation. Energizing.",
              guest: "Tour complete. Thank you, {guest}. Returning to normal operation. Energizing."),
    ]

    /// The tour's lines for an audience. With `houseLine` the warning leads into the house
    /// speakers, which then say it; without one (no house speakers) the warning stands alone.
    public static func lines(for audience: TourAudience, houseLine: String?) -> [TourLine] {
        entries.map { e in
            let template: String
            switch audience {
            case .me: template = e.house && houseLine == nil ? e.meWithoutHouse : e.me
            case .guest: template = e.house && houseLine == nil ? e.guestWithoutHouse : e.guest
            }
            return TourLine(label: e.label, scene: e.scene, theme: e.theme, text: fill(template, audience),
                            minSeconds: e.minSeconds, chime: e.chime, house: e.house ? houseLine : nil, effect: e.effect,
                            intro: e.intro)
        }
    }

    /// Fills in the guest's and the owner's names. A guest with no name is simply not named.
    static func fill(_ template: String, _ audience: TourAudience) -> String {
        guard case .guest(let rawGuest, let rawOwner) = audience else { return template }
        let guest = TourAudience.clean(rawGuest), owner = TourAudience.clean(rawOwner)
        var text = template
        if guest.isEmpty { text = text.replacingOccurrences(of: ", {guest}", with: "") }
        return fillTemplate(text, ["guest": guest, "owner": owner.isEmpty ? TourAudience.unnamedOwner : owner])
    }

    /// The house speakers' line: a theme's own meeting warning, as On Air says it for the tour's meeting.
    public static func houseLine(warningTemplate: String) -> String {
        let text = fillTemplate(warningTemplate, ["app": Platform.zoom.spoken, "minutes": "3", "minuteWord": "minutes",
                                                  "title": " Team sync."])
        return text.replacingOccurrences(of: "..", with: ".").trimmingCharacters(in: .whitespaces)
    }

    /// The panel's list: every line, the house speakers after the line that leads into them, then the beam-out.
    public static func steps(_ lines: [TourLine]) -> [TourStep] {
        var steps: [TourStep] = []
        for (n, line) in lines.enumerated() {
            steps.append(TourStep(id: steps.count, kind: .line(n), label: line.label, caption: line.text))
            if let house = line.house {
                steps.append(TourStep(id: steps.count, kind: .house(n), label: houseLabel, caption: house))
            }
        }
        steps.append(TourStep(id: steps.count, kind: .energize, label: energizeLabel, caption: "Beaming out."))
        return steps
    }

    /// A line holds the screen for its sound and a short pause, or its minimum if that's longer.
    public static func hold(_ line: TourLine, soundSeconds: Double) -> Double {
        max(line.minSeconds, soundSeconds + 0.7)
    }

    /// The house speakers take a moment to start an announcement.
    public static let houseLeadIn = 3.0

    /// The tour's length: each line's hold, the house speakers, and the beam-out. A quarter
    /// second per line covers the bar's draw and play calls.
    public static func runTime(lines: [TourLine], soundSeconds: [Double], houseSeconds: [Int: Double],
                               beamSeconds: Double = TourAudio.beamSeconds) -> Double {
        var total = beamSeconds + 0.4
        for (n, line) in lines.enumerated() where n < soundSeconds.count {
            total += hold(line, soundSeconds: soundSeconds[n]) + 0.25
            if let house = houseSeconds[n] { total += house + houseLeadIn }
        }
        return total
    }
}
