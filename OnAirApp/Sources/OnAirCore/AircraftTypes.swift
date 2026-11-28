import Foundation

/// Short names for ICAO aircraft type designators ("B738" is a 737-800), for the sign's in-flight
/// screen. Upper-case printable ASCII, short enough for one line of the BUSY Bar.
///
/// Home Assistant's live flight package (BarApp/home-assistant-flight.yaml) carries the same
/// table, because it writes the name into flight.json; AircraftTypeTests keeps the two the same.
public enum AircraftTypes {
    public static let names: [String: String] = [
        // Airbus
        "A19N": "A319NEO", "A20N": "A320NEO", "A21N": "A321NEO", "A318": "A318", "A319": "A319", "A320": "A320",
        "A321": "A321", "A306": "A300", "A310": "A310", "A332": "A330-200", "A333": "A330-300", "A338": "A330-800",
        "A339": "A330-900", "A343": "A340-300", "A346": "A340-600", "A359": "A350-900", "A35K": "A350-1000",
        "A388": "A380", "BCS1": "A220-100", "BCS3": "A220-300",
        // Boeing
        "B712": "717", "B733": "737-300", "B734": "737-400", "B735": "737-500", "B736": "737-600", "B737": "737-700",
        "B738": "737-800", "B739": "737-900", "B37M": "737 MAX 7", "B38M": "737 MAX 8", "B39M": "737 MAX 9",
        "B3XM": "737 MAX 10", "B744": "747-400", "B748": "747-8", "B752": "757-200", "B753": "757-300",
        "B762": "767-200", "B763": "767-300", "B764": "767-400", "B772": "777-200", "B77L": "777-200LR",
        "B77W": "777-300ER", "B778": "777-8", "B779": "777-9", "B788": "787-8", "B789": "787-9", "B78X": "787-10",
        "MD11": "MD-11", "MD88": "MD-88", "MD90": "MD-90",
        // Embraer
        "E135": "EMBRAER 135", "E145": "EMBRAER 145", "E170": "EMBRAER 170", "E75L": "EMBRAER 175",
        "E75S": "EMBRAER 175", "E190": "EMBRAER 190", "E195": "EMBRAER 195", "E290": "E190-E2", "E295": "E195-E2",
        // Bombardier, ATR, De Havilland and other regional aircraft
        "CRJ2": "CRJ-200", "CRJ7": "CRJ-700", "CRJ9": "CRJ-900", "CRJX": "CRJ-1000", "DH8A": "DASH 8-100",
        "DH8B": "DASH 8-200", "DH8C": "DASH 8-300", "DH8D": "DASH 8-400", "AT43": "ATR 42-300", "AT45": "ATR 42-500",
        "AT46": "ATR 42-600", "AT72": "ATR 72", "AT75": "ATR 72-500", "AT76": "ATR 72-600", "SF34": "SAAB 340",
        "B190": "BEECH 1900", "C208": "CARAVAN", "PC12": "PILATUS PC-12",
        // Business jets
        "GLF5": "GULFSTREAM V", "GLF6": "G650", "GL7T": "GLOBAL 7500", "CL35": "CHALLENGER", "C68A": "LATITUDE",
    ]

    /// The short name, or the designator itself when the table doesn't have it.
    public static func name(_ code: String) -> String {
        let key = code.trimmingCharacters(in: .whitespaces).uppercased()
        return names[key] ?? key
    }
}
