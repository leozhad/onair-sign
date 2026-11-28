import Foundation

// The live flight screen, drawn on the Mac: what On Air Home (BarApp main.js, flightRoute) shows
// while a flight is in the air. Line 1 is the origin, a one-pixel route line with the theme's
// craft at the flight's progress, and the destination; line 2 takes turns through the stats.
// The tour shows it with a made-up flight. The sums are main.js's, so both draw the same pixels.
// shortcut: only the in-air phase, without the stale mark (the tour's data is never stale); add
// main.js's before-departure, landed, cancelled and diverted cards here if On Air ever previews them.

/// A flight in the air: as much of Home Assistant's flight.json as the live screen shows.
public struct LiveFlight: Equatable, Sendable {
    /// Airport codes ("SEA", "SFO").
    public var from: String
    public var to: String
    /// How far along the route, 0 to 100.
    public var percent: Double
    /// Feet.
    public var altitude: Int?
    /// Ground speed.
    public var mph: Int?
    /// The plane's name ("737-800"), or its type code.
    public var aircraft: String?
    public var milesToGo: Int?
    public var lands: Date?

    public init(from: String, to: String, percent: Double, altitude: Int? = nil, mph: Int? = nil,
                aircraft: String? = nil, milesToGo: Int? = nil, lands: Date? = nil) {
        self.from = from; self.to = to; self.percent = percent; self.altitude = altitude; self.mph = mph
        self.aircraft = aircraft; self.milesToGo = milesToGo; self.lands = lands
    }
}

public enum LiveFlightScreen {
    /// Pixels kept free at the right of line 1 for On Air Home's stale mark (main.js MARK).
    public static let markWidth = 3
    /// Line 2's turns on the bar (main.js STAT_SECONDS).
    public static let statSeconds = 5.0
    /// The route line's row.
    public static let trackY = 3

    /// Where the parts go: the origin at `fromX`, the destination at `toX`, the route from
    /// `trackX` for `trackLength` pixels, flown up to `flownTo`, and the craft's top left corner.
    public struct Layout: Equatable, Sendable {
        public let fromX: Int, toX: Int, trackX: Int, trackLength: Int, flownTo: Int, craftX: Int, craftY: Int
    }

    /// main.js flightRoute's sums, in the preview font's widths (PixelFont, as main.js textWidth).
    public static func layout(_ f: LiveFlight, craftWidth cw: Int, craftHeight ch: Int) -> Layout {
        let x0 = PixelFont.width(of: code(f.from)) + 3
        let toX = SignGeometry.width - markWidth - PixelFont.width(of: code(f.to))
        let length = max(8, toX - 3 - x0)
        let pct = max(0, min(100, f.percent))
        let cx = x0 + Int((pct / 100 * Double(max(0, length - cw))).rounded())
        return Layout(fromX: 0, toX: toX, trackX: x0, trackLength: length, flownTo: cx + cw / 2,
                      craftX: cx, craftY: max(0, trackY - ch / 2))
    }

    /// One of line 2's turns.
    public struct Stat: Equatable, Sendable {
        public let text: String
        public let color: RGB
    }

    /// Line 2's turns in the air: the theme's in-flight words, then the altitude, speed, plane,
    /// miles to go and landing time. A stat with no value is left out (main.js flightScreen).
    public static func stats(_ f: LiveFlight, theme: SignTheme) -> [Stat] {
        let c = theme.colors
        var out = theme.text.inFlight.map { Stat(text: ascii($0), color: c.next) }.filter { !$0.text.isEmpty }
        if let feet = f.altitude, feet > 0 { out.append(Stat(text: "\(commas(feet)) FT", color: c.title)) }
        if let mph = f.mph, mph > 0 { out.append(Stat(text: "\(mph) MPH", color: c.title)) }
        if let plane = f.aircraft.map(ascii), !plane.isEmpty { out.append(Stat(text: plane, color: c.title)) }
        if let miles = f.milesToGo, miles > 0 { out.append(Stat(text: "\(commas(miles)) MI TO GO", color: c.title)) }
        if let lands = f.lands { out.append(Stat(text: "LANDS \(SignPlanner.clock(lands))", color: c.title)) }
        return out
    }

    /// The screen at `phase` seconds: the route in the theme's next colour (the part still to fly
    /// dotted in its title colour at half brightness), the theme's craft over it, and line 2's
    /// turn of the moment, centred as the sign draws a line.
    public static func render(_ f: LiveFlight, theme: SignTheme, icons: [String: PixelIcon], phase: Double,
                              statSeconds: Double = statSeconds) -> [RGB?] {
        let W = SignGeometry.width, c = theme.colors
        let list = stats(f, theme: theme)
        var line2 = SignScreen(kind: .next, icon: nil, line1: "", color1: c.next, line2: "", color2: c.title)
        if !list.isEmpty {
            let n = Int(max(0, phase) / statSeconds)
            line2.line2 = list[n % list.count].text
            line2.color2 = list[n % list.count].color
        }
        // Line 2 by the sign's own renderer, so a stat too wide for the screen scrolls in its turn.
        var px = SignRenderer.render(line2, icons: [:], phase: max(0, phase).truncatingRemainder(dividingBy: statSeconds))

        let craft = icons["craft"] ?? SignIcons.craft
        let l = layout(f, craftWidth: craft.width, craftHeight: craft.height)
        let screen = 0...(W - 1)
        PixelFont.draw(code(f.from), x: l.fromX, y: 0, color: c.next, clip: screen, into: &px)
        PixelFont.draw(code(f.to), x: l.toX, y: 0, color: c.next, clip: screen, into: &px)
        let ahead = c.title.scaled(0.5)
        for i in 0..<l.trackLength where screen.contains(l.trackX + i) {
            let x = l.trackX + i
            if x < l.flownTo { px[trackY * W + x] = c.next } else if i % 2 == 0 { px[trackY * W + x] = ahead }
        }
        for y in 0..<craft.height {
            for x in 0..<craft.width {
                let X = l.craftX + x, Y = l.craftY + y
                guard screen.contains(X), (0..<SignGeometry.height).contains(Y), let p = craft.pixel(x, y) else { continue }
                px[Y * W + X] = p
            }
        }
        return px
    }

    /// Printable ASCII in capitals, at most 40 characters, as main.js `ascii` cleans what it shows.
    static func ascii(_ s: String) -> String {
        let plain = BarHomeLook.asciiText(s).split(separator: " ").joined(separator: " ")
        return String(plain.prefix(40)).uppercased()
    }

    /// An airport code as line 1 shows it, "?" when there's none.
    static func code(_ s: String) -> String {
        let c = ascii(s)
        return c.isEmpty ? "?" : c
    }

    /// 35000 as "35,000" (main.js `commas`).
    static func commas(_ n: Int) -> String {
        var digits = String(n), out = ""
        while digits.count > 3 {
            out = "," + digits.suffix(3) + out
            digits.removeLast(3)
        }
        return digits + out
    }
}
