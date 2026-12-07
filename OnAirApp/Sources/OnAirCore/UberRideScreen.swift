import Foundation

// The Uber ride screen, drawn on the Mac: what On Air Home (BarApp main.js, uberScreen) shows
// while an Uber ride home is active after a LAX landing. Beside the app badge, line 1 is the
// pickup ETA, or the time home once you're in the car; line 2 takes turns through Uber's words,
// the driver, the car and plate, the pickup, the arrival home, the car's distance from home, the
// PIN and the fare. The tour and Settings > Theme show it with a made-up ride. The words and
// colours are main.js's, so both show the same screen.
// shortcut: no stale mark (the tour's ride is never stale), and line 1 gets the full width where
// the bar keeps 3 px for that mark; add both if On Air ever previews old ride data.

/// An Uber ride: as much of Home Assistant's uber.json as the ride screen shows.
public struct UberRide: Equatable, Sendable {
    /// Uber's own words ("Your driver is on the way", "Heading to pickup").
    public var headline: String?
    public var detail: String?
    /// The driver's name, as Uber gives it.
    public var driver: String?
    /// The car ("White Toyota Prius") and its plate.
    public var car: String?
    public var plate: String?
    /// Uber's short pickup ETA ("4 min"); nil once you're in the car.
    public var pickup: String?
    /// When the ride reaches home.
    public var arrival: Date?
    /// How far the car is from home, in statute miles (main.js uberDistance).
    public var milesToHome: Double?
    public var pin: String?
    public var fare: String?

    public init(headline: String? = nil, detail: String? = nil, driver: String? = nil, car: String? = nil,
                plate: String? = nil, pickup: String? = nil, arrival: Date? = nil, milesToHome: Double? = nil,
                pin: String? = nil, fare: String? = nil) {
        self.headline = headline; self.detail = detail; self.driver = driver; self.car = car; self.plate = plate
        self.pickup = pickup; self.arrival = arrival; self.milesToHome = milesToHome; self.pin = pin; self.fare = fare
    }
}

public enum UberRideScreen {
    /// The icon key in SignIcons: the theme's own ride art, or a car badge.
    public static let icon = "uber"
    /// Line 2's turns on the bar (main.js STAT_SECONDS, shared with the live flight screen).
    public static let statSeconds = LiveFlightScreen.statSeconds

    /// Line 1: the theme's pickup words while the driver comes, its home words once you're in the
    /// car, else Uber's own words. {time} fills with the pickup ETA or the arrival time.
    public static func title(_ r: UberRide, theme: SignTheme, alternate: Bool = false) -> String {
        func turn(_ list: [String]) -> String { list.isEmpty ? "" : list[(alternate ? 1 : 0) % list.count] }
        let pickup = LiveFlightScreen.ascii(r.pickup ?? "")
        if !pickup.isEmpty { return LiveFlightScreen.ascii(fill(turn(theme.text.uberPickup), pickup)) }
        if let arrival = r.arrival { return LiveFlightScreen.ascii(fill(turn(theme.text.uberHome), SignPlanner.clock(arrival))) }
        if let headline = given(r.headline) { return LiveFlightScreen.ascii(headline) }
        return LiveFlightScreen.ascii(turn(theme.text.uber))
    }

    /// Line 2's turns: the theme's own ride words first, then Uber's words in the theme's colours,
    /// the driver, car and plate, the pickup, the arrival home, the car's distance, PIN and fare.
    public static func stats(_ r: UberRide, theme: SignTheme) -> [LiveFlightScreen.Stat] {
        let c = theme.colors
        var out: [LiveFlightScreen.Stat] = []
        func add(_ text: String, _ color: RGB) { out.append(.init(text: LiveFlightScreen.ascii(text), color: color)) }
        for word in theme.text.uber { add(word, c.next) }
        if let headline = given(r.headline) { add(headline, c.next) }
        if let detail = given(r.detail) { add(detail, c.next) }
        if let driver = given(r.driver) { add("DRIVER \(driver)", c.title) }
        let car = [r.car, r.plate].compactMap(given).joined(separator: " ")
        if !LiveFlightScreen.ascii(car).isEmpty { add(car, c.title) }
        let pickup = LiveFlightScreen.ascii(r.pickup ?? "")
        if !pickup.isEmpty { add(fill(theme.text.uberPickup.first ?? "PICKUP {time}", pickup), c.soon) }
        if let arrival = r.arrival { add(fill(theme.text.uberHome.first ?? "HOME {time}", SignPlanner.clock(arrival)), c.title) }
        if let d = r.milesToHome, d >= 0, d < 1000 {
            add("CAR \(d < 10 ? String(format: "%.1f", d) : String(Int(d.rounded()))) MI TO HOME", c.title)
        }
        if let pin = given(r.pin) { add("PIN \(pin)", c.soon) }
        if let fare = given(r.fare) { add(fare, c.title) }
        if out.isEmpty { add("UBER RIDE", c.title) }
        return out
    }

    /// The screen at `phase` seconds, with line 2 on its turn of the moment. Line 1 uses the same
    /// full width as the theme's other screens; the stale mark only appears on old data.
    public static func screen(_ r: UberRide, theme: SignTheme, phase: Double, statSeconds: Double = statSeconds) -> SignScreen {
        let list = stats(r, theme: theme), turn = list[Int(max(0, phase) / statSeconds) % list.count]
        let alternate = Int(max(0, phase) / 10) % 2 == 1
        return SignScreen(kind: .next, icon: icon, line1: title(r, theme: theme, alternate: alternate),
                          color1: theme.colors.next, line2: turn.text, color2: turn.color,
                          textXOverride: SignPlanner.textX(theme, "uber"))
    }

    /// The screen's pixels at `phase` seconds. Line 1 stays up across line 2's turns, so it
    /// scrolls on; line 2 starts each turn afresh, as on the live flight screen.
    public static func render(_ r: UberRide, theme: SignTheme, icons: [String: PixelIcon], phase: Double,
                              statSeconds: Double = statSeconds) -> [RGB?] {
        let s = screen(r, theme: theme, phase: phase, statSeconds: statSeconds)
        let whole = SignRenderer.render(s, icons: icons, phase: max(0, phase))
        let turn = SignRenderer.render(s, icons: icons, phase: max(0, phase).truncatingRemainder(dividingBy: statSeconds))
        let split = SignGeometry.line2Y * SignGeometry.width
        return Array(whole[..<split] + turn[split...])
    }

    /// A value main.js would show: there and not empty.
    static func given(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s
    }

    static func fill(_ words: String, _ value: String) -> String {
        words.replacingOccurrences(of: "{time}", with: value)
    }
}
