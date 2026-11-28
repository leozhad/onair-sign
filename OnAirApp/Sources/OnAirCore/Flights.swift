import Foundation

/// A calendar entry that is a flight, and what the sign can show of it.
public struct Flight: Codable, Equatable, Sendable {
    /// "SEA-SFO", when the entry names two airports.
    public var route: String?
    /// "AS 1234", when it names a flight number from a known airline.
    public var number: String?

    public init(route: String? = nil, number: String? = nil) { self.route = route; self.number = number }
}

/// Tells flights from meetings, from the RAW calendar title (before TitleCleaner.forSign, which
/// drops the plane emoji), with the location and notes as supporting evidence.
///
/// A flight is: a plane emoji; two airport codes joined by an arrow ("SEA→SFO", "SEA -> SFO");
/// or two weaker signals together: a flight number from a known airline ("AS 330", "UA123"),
/// two codes joined by a dash, slash or "to" ("SEA-SFO", "SEA to SFO"), a travel word ("Flight",
/// "Flying", "Depart", "Airlines"), an airport or terminal in the location, or a TripIt link in
/// the notes. Codes or a flight number with nothing else in the title ("SEA-SFO • 12A") count
/// alone, so "AWS-SFO offsite planning" and "DL 2026 review" stay meetings.
public enum FlightDetector {
    public static func detect(title: String, location: String = "", notes: String = "") -> Flight? {
        let t = normalized(title)
        let place = normalized(location)
        let emoji = hasPlane(title) || hasPlane(location)
        let arrow = firstPair(arrowPair, in: t)
        let loose = arrow ?? firstPair(loosePair, in: t)
        let number = flightNumber(in: t)
        let word = matches(travelWord, t)
        let toPlace = matches(wordToPlace, t)
        let airportHere = matches(airportPlace, place)
        let tripIt = [title, location, notes].joined(separator: " ").range(of: "tripit", options: .caseInsensitive) != nil
        let onlyTravel = (loose != nil || number != nil) && leftover(t).isEmpty

        let isFlight = emoji || arrow != nil || onlyTravel
            || (number != nil && (loose != nil || word || airportHere))
            || (word && (loose != nil || toPlace))
            || ((tripIt || airportHere) && (loose != nil || number != nil || word))
        guard isFlight else { return nil }
        return Flight(route: loose, number: number)
    }

    // MARK: Signals

    /// ✈ (U+2708), 🛫, 🛬 and 🛩.
    static func hasPlane(_ s: String) -> Bool {
        s.unicodeScalars.contains { [0x2708, 0x1F6EB, 0x1F6EC, 0x1F6E9].contains($0.value) }
    }

    /// Invisible characters go, arrows become ">", bullets "|", dashes "-".
    static func normalized(_ s: String) -> String {
        var out = String(String.UnicodeScalarView(s.unicodeScalars.filter { scalar in
            !(scalar.properties.generalCategory == .format || (0xFE00...0xFE0F).contains(scalar.value))
        }))
        for a in ["→", "⇒", "➔", "➜", "➝", "➞", "➡", "⟶", "⟹", "↦", "✈", "\u{1F6EB}", "\u{1F6EC}", "\u{1F6E9}"] {
            out = out.replacingOccurrences(of: a, with: " > ")
        }
        for b in ["•", "·", "‧", "∙", "●", "|"] { out = out.replacingOccurrences(of: b, with: " | ") }
        for d in ["–", "—", "‒", "−"] { out = out.replacingOccurrences(of: d, with: "-") }
        out = out.replacingOccurrences(of: #"[-=]+>"#, with: " > ", options: .regularExpression)
        return out
    }

    static let arrowPair = rx(#"\b([A-Z]{3})\s*>\s*(?:>\s*)*([A-Z]{3})\b"#)
    static let loosePair = rx(#"\b([A-Z]{3})\s*(?:-|/|\s(?i:to)\s)\s*([A-Z]{3})\b"#)
    static let travelWord = rx(#"(?i)\b(flights?|flying|fly|depart(?:s|ure|ing)?|boarding|layover|nonstop|airlines?|airways)\b"#)
    static let wordToPlace = rx(#"(?i)\b(?:flights?|flying|fly)\s+(?:to|from)\s+\p{Lu}"#)
    static let airportPlace = rx(#"(?i)\b(airport|terminal|aeropuerto|a[eé]roport)\b"#)
    static let seat = rx(#"(?i)\bseat\s*\d{1,2}[A-K]?\b|\b\d{1,2}[A-K]\b"#)

    /// IATA codes of the larger airlines, so "Q4 2026" or "PR 12" is no flight number.
    static let airlines: Set<String> = [
        "AA", "AS", "B6", "DL", "F9", "G4", "HA", "NK", "UA", "WN", "SY", "MX", "XE", "QX", "OO", "YX", "9E", "MQ",
        "AC", "WS", "PD", "TS", "AM", "Y4", "VB", "CM", "AV", "LA", "JJ", "AR", "G3", "AD",
        "BA", "VS", "AF", "KL", "LH", "LX", "OS", "SN", "EI", "IB", "VY", "AZ", "TP", "SK", "AY", "LO", "U2", "FR", "W6", "DY",
        "TK", "EK", "QR", "EY", "SV", "MS", "ET", "LY", "RJ", "GF", "WY",
        "QF", "VA", "NZ", "JQ", "JL", "NH", "CX", "SQ", "TG", "MH", "GA", "PR", "CI", "BR", "KE", "OZ", "CA", "MU", "CZ", "HU",
        "AI", "6E", "UK", "VN",
    ]
    static let number = rx(#"\b([A-Z0-9]{2})\s?(\d{1,4})\b"#)

    static func rx(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants, so a failure here is a programming error.
        try! NSRegularExpression(pattern: pattern)
    }

    static func matches(_ regex: NSRegularExpression, _ s: String) -> Bool {
        regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    static func firstPair(_ regex: NSRegularExpression, in s: String) -> String? {
        guard let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let a = Range(m.range(at: 1), in: s), let b = Range(m.range(at: 2), in: s), s[a] != s[b] else { return nil }
        return "\(s[a])-\(s[b])"
    }

    static func flightNumber(in s: String) -> String? {
        for m in number.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let code = Range(m.range(at: 1), in: s), let digits = Range(m.range(at: 2), in: s),
                  airlines.contains(String(s[code])) else { continue }
            return "\(s[code]) \(s[digits])"
        }
        return nil
    }

    /// The title's words that aren't airports, a flight number, a seat, a travel word or punctuation.
    static func leftover(_ s: String) -> [String] {
        var rest = s
        for regex in [arrowPair, loosePair, seat, travelWord] {
            rest = regex.stringByReplacingMatches(in: rest, range: NSRange(rest.startIndex..., in: rest), withTemplate: " ")
        }
        let ns = NSMutableString(string: rest)
        for m in number.matches(in: rest, range: NSRange(location: 0, length: ns.length)).reversed()
        where airlines.contains(ns.substring(with: m.range(at: 1))) {
            ns.replaceCharacters(in: m.range, with: " ")
        }
        return (ns as String).split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }
}
