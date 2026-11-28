import XCTest
@testable import OnAirCore

/// The live flight screen drawn on the Mac (LiveFlightScreen), against On Air Home's own layout
/// (BarApp main.js, and the positions test.js checks). A made-up flight; no network.
final class LiveFlightScreenTests: XCTestCase {
    private let lands = Date(timeIntervalSince1970: 1_800_000_000)
    private func flight(_ percent: Double) -> LiveFlight {
        LiveFlight(from: "SEA", to: "SFO", percent: percent, altitude: 35_000, mph: 512, aircraft: "737-800",
                   milesToGo: 339, lands: lands)
    }

    /// The numbers test.js checks for the bar app's in-air screen, with the plain 9 x 5 craft.
    func testTheLayoutIsOnAirHomes() {
        let half = LiveFlightScreen.layout(flight(50), craftWidth: 9, craftHeight: 5)
        XCTAssertEqual(half, .init(fromX: 0, toX: 52, trackX: 20, trackLength: 29, flownTo: 34, craftX: 30, craftY: 1))
        XCTAssertEqual(LiveFlightScreen.layout(flight(0), craftWidth: 9, craftHeight: 5).craftX, 20)
        XCTAssertEqual(LiveFlightScreen.layout(flight(100), craftWidth: 9, craftHeight: 5).craftX, 40, "20 + 29 - 9")
        XCTAssertEqual(LiveFlightScreen.layout(flight(140), craftWidth: 9, craftHeight: 5).craftX, 40, "held to the route")
        // A theme's craft: test.js's 20 + round(0.5 * (29 - cw)) and 3 - floor(ch / 2).
        let shuttle = LiveFlightScreen.layout(flight(50), craftWidth: 8, craftHeight: 4)
        XCTAssertEqual([shuttle.craftX, shuttle.craftY], [20 + Int((0.5 * 21).rounded()), 1])
        XCTAssertEqual(LiveFlightScreen.layout(flight(50), craftWidth: 12, craftHeight: 7).craftY, 0)
    }

    func testTheRouteCodesSitAtTheEnds() {
        let theme = Themes.tng
        let icons = SignIcons.set(for: theme)
        let px = LiveFlightScreen.render(flight(50), theme: theme, icons: icons, phase: 0)
        let craft = LiveFlightScreen.layout(flight(50), craftWidth: icons["craft"]!.width, craftHeight: icons["craft"]!.height)
        let words = (0..<72).filter { $0 < craft.craftX || $0 >= craft.craftX + icons["craft"]!.width }
        let lit = (0..<7).flatMap { y in words.filter { px[y * 72 + $0] == theme.colors.next && y != LiveFlightScreen.trackY } }
        XCTAssertEqual(lit.min(), 0, "the origin starts at the left edge")
        XCTAssertEqual(lit.max(), 52 + PixelFont.width(of: "SFO") - 1, "the destination ends 3 px short of the right edge")
        for y in 0..<7 { for x in 69..<72 { XCTAssertNil(px[y * 72 + x], "the stale mark's room stays dark") } }
        // The route: flown up to the craft's middle, then dotted at half the title colour's brightness.
        let row = (20..<49).map { px[LiveFlightScreen.trackY * 72 + $0] }
        XCTAssertEqual(row.first!, theme.colors.next)
        XCTAssertEqual(row.last!, theme.colors.title.scaled(0.5))
        XCTAssertNil(px[LiveFlightScreen.trackY * 72 + 19], "3 px of gap after SEA")
        XCTAssertNil(px[LiveFlightScreen.trackY * 72 + 49], "and before SFO")
    }

    func testTheCraftMovesWithTheFlight() throws {
        for slug in Themes.all {
            let theme = Themes.load(slug), icons = SignIcons.set(for: theme)
            let craft = try XCTUnwrap(icons["craft"])
            var xs: [Int] = []
            for pct in [10.0, 50, 90] {
                let px = LiveFlightScreen.render(flight(pct), theme: theme, icons: icons, phase: 0)
                let l = LiveFlightScreen.layout(flight(pct), craftWidth: craft.width, craftHeight: craft.height)
                for y in 0..<craft.height {
                    for x in 0..<craft.width where craft.pixel(x, y) != nil {
                        XCTAssertEqual(px[(l.craftY + y) * 72 + l.craftX + x], craft.pixel(x, y), "\(slug) \(pct)%: the craft on top")
                    }
                }
                xs.append(l.craftX)
            }
            XCTAssertTrue(xs[0] < xs[1] && xs[1] < xs[2], "\(slug): \(xs)")
        }
    }

    func testTheStatsTakeTurns() {
        let theme = Themes.tng, icons = SignIcons.set(for: theme)
        let stats = LiveFlightScreen.stats(flight(50), theme: theme)
        XCTAssertEqual(stats.map(\.text), ["AT WARP", "35,000 FT", "512 MPH", "737-800", "339 MI TO GO",
                                           "LANDS \(SignPlanner.clock(lands))"])
        XCTAssertEqual(stats.map(\.color), [theme.colors.next] + Array(repeating: theme.colors.title, count: 5))
        func line2(_ phase: Double, every: Double = LiveFlightScreen.statSeconds) -> [RGB?] {
            Array(LiveFlightScreen.render(flight(50), theme: theme, icons: icons, phase: phase, statSeconds: every)[(9 * 72)...])
        }
        let turns = (0..<stats.count).map { line2(Double($0) * 5 + 0.5) }
        XCTAssertEqual(Set(turns.map { $0.map { $0 == nil } }).count, stats.count, "each turn shows a different stat")
        XCTAssertEqual(line2(0.5), line2(Double(stats.count) * 5 + 0.5), "then they start again")
        XCTAssertEqual(line2(2.5, every: 2), turns[1], "the tour's quicker turns")
        // Nothing to show is skipped; Bond's in-flight words come first.
        let sparse = LiveFlight(from: "SEA", to: "SFO", percent: 5, altitude: 0, mph: nil, aircraft: "", milesToGo: 0)
        XCTAssertEqual(LiveFlightScreen.stats(sparse, theme: Themes.load("bond")).map(\.text), ["AIRBORNE"])
    }

    func testOnlyPrintableASCIIReachesTheScreen() {
        let odd = LiveFlight(from: "sea\u{200B}", to: "", percent: 50, altitude: 1_234_567, aircraft: "Airbus A321neo ✈")
        let stats = LiveFlightScreen.stats(odd, theme: Themes.tng)
        XCTAssertEqual(stats.map(\.text), ["AT WARP", "1,234,567 FT", "AIRBUS A321NEO"])
        for text in stats.map(\.text) + [LiveFlightScreen.code(odd.from), LiveFlightScreen.code(odd.to)] {
            XCTAssertTrue(text.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) }, text)
            XCTAssertEqual(text, text.uppercased())
        }
        XCTAssertEqual(LiveFlightScreen.code(odd.to), "?", "no code: a question mark, as on the bar")
        let layout = LiveFlightScreen.layout(odd, craftWidth: 9, craftHeight: 5)
        XCTAssertEqual(layout.trackX, PixelFont.width(of: "SEA") + 3, "the invisible character takes no room")
    }

    /// The bar app's live flight screen uses the same sums and constants.
    func testTheBarAppAgrees() throws {
        let js = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("BarApp/\(BarHome.appID)/scripts/main.js"), encoding: .utf8)
        XCTAssertTrue(js.contains("var MARK = \(LiveFlightScreen.markWidth);"))
        XCTAssertTrue(js.contains("var STAT_SECONDS = \(Int(LiveFlightScreen.statSeconds));"))
        XCTAssertTrue(js.contains("var x0 = textWidth(from) + 3, toX = 72 - MARK - textWidth(to), len = Math.max(8, toX - 3 - x0);"),
                      "main.js's route moved: change LiveFlightScreen.layout to match")
        XCTAssertTrue(js.contains("var cx = x0 + Math.round(pct / 100 * Math.max(0, len - cw)), row = \"\";"))
        XCTAssertTrue(js.contains("Math.max(0, 3 - Math.floor(ch / 2))"))
    }
}
