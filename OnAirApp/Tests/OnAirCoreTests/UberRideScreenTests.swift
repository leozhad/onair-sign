import XCTest
@testable import OnAirCore

/// The Uber ride screen drawn on the Mac (UberRideScreen), against On Air Home's own words and
/// colours (BarApp main.js uberScreen, and what test.js checks). A made-up ride; no network.
final class UberRideScreenTests: XCTestCase {
    private let home = Date(timeIntervalSince1970: 1_800_001_200)
    /// test.js's made-up ride (uberFile), with the distance its coordinates give.
    private func ride(pickup: String? = "4 min", headline: String? = "Your driver is on the way") -> UberRide {
        UberRide(headline: headline, detail: "Heading to pickup", driver: "Sam Lee", car: "White Toyota Prius",
                 plate: "ABC123", pickup: pickup, arrival: home, milesToHome: 11.2, pin: "1234", fare: "$24.50")
    }

    /// The turns test.js expects for the same ride, in main.js's colours.
    func testTheTurnsAreOnAirHomes() {
        let theme = Themes.tng, c = theme.colors
        let stats = UberRideScreen.stats(ride(), theme: theme)
        XCTAssertEqual(stats.map(\.text), ["BEAMING", "YOUR DRIVER IS ON THE WAY", "HEADING TO PICKUP", "DRIVER SAM LEE",
                                           "WHITE TOYOTA PRIUS ABC123", "TRANSPORT 4 MIN", "HOME \(SignPlanner.clock(home))",
                                           "CAR 11 MI TO HOME", "PIN 1234", "$24.50"])
        XCTAssertEqual(stats.map(\.color), [c.next, c.next, c.next, c.title, c.title, c.soon, c.title, c.title, c.soon, c.title])
    }

    /// Line 1: the theme's pickup words, its home words once you're in the car, Uber's headline,
    /// or the theme's ride word.
    func testLineOne() {
        let theme = Themes.tng
        XCTAssertEqual(UberRideScreen.title(ride(), theme: theme), "TRANSPORT 4 MIN")
        XCTAssertEqual(UberRideScreen.title(ride(pickup: nil), theme: theme), "HOME \(SignPlanner.clock(home))")
        XCTAssertEqual(UberRideScreen.title(UberRide(headline: "Finding your driver"), theme: theme), "FINDING YOUR DRIVER")
        XCTAssertEqual(UberRideScreen.title(UberRide(), theme: theme), "BEAMING")
    }

    func testDistancesAndGaps() {
        func miles(_ d: Double?) -> [String] {
            UberRideScreen.stats(UberRide(milesToHome: d), theme: Themes.tng).map(\.text)
        }
        XCTAssertEqual(miles(4.24), ["BEAMING", "CAR 4.2 MI TO HOME"])
        XCTAssertEqual(miles(9.96), ["BEAMING", "CAR 10.0 MI TO HOME"], "main.js's toFixed(1) below 10")
        XCTAssertEqual(miles(12.5), ["BEAMING", "CAR 13 MI TO HOME"])
        XCTAssertEqual(miles(1200), ["BEAMING"], "a distance that can't be the ride home is left out")
        XCTAssertEqual(miles(nil), ["BEAMING"], "nothing to show: the theme's ride word")
        let plateOnly = UberRide(driver: "", car: nil, plate: "zz1\u{200B}")
        XCTAssertEqual(UberRideScreen.stats(plateOnly, theme: Themes.tng).map(\.text), ["BEAMING", "ZZ1"])
    }

    func testOnlyPrintableASCIIReachesTheScreen() {
        let odd = UberRide(headline: "Votre chauffeur arrive \u{1F697}", driver: "Jos\u{E9}", car: "Prius\u{200B}", pickup: "4 min")
        for text in UberRideScreen.stats(odd, theme: Themes.tng).map(\.text) + [UberRideScreen.title(odd, theme: Themes.tng)] {
            XCTAssertTrue(text.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) }, text)
            XCTAssertEqual(text, text.uppercased())
        }
    }

    /// Every theme: its own ride art at the left, line 1 in its next colour, and line 2's turns
    /// in their own colours, with the text where the theme's icon puts it.
    func testEveryThemeDrawsItWithItsOwnBadgeAndColours() throws {
        for slug in Themes.all {
            let theme = Themes.load(slug), icons = SignIcons.set(for: theme)
            let badge = try XCTUnwrap(icons[UberRideScreen.icon], slug)
            let x = SignPlanner.textX(theme, "uber") ?? 18
            let px = UberRideScreen.render(ride(), theme: theme, icons: icons, phase: 0.2)
            for y in 0..<badge.height { for x in 0..<badge.width where badge.pixel(x, y) != nil {
                XCTAssertEqual(px[y * 72 + x], badge.pixel(x, y), "\(slug): the ride icon")
            } }
            let words = (0..<16).flatMap { y in (x..<72).compactMap { px[y * 72 + $0] } }
            XCTAssertTrue(words.contains(theme.colors.next), "\(slug): line 1 and the theme's words in the next colour")
            XCTAssertTrue((0..<16).allSatisfy { y in (x - 2..<x).allSatisfy { px[y * 72 + $0] == nil } },
                          "\(slug): a gap after the icon")
            let stats = UberRideScreen.stats(ride(), theme: theme)
            let pickupTurn = try XCTUnwrap(stats.firstIndex { $0.color == theme.colors.soon }, slug)
            let riding = UberRideScreen.render(ride(), theme: theme, icons: icons, phase: Double(pickupTurn) * 5 + 0.2)
            XCTAssertTrue((9..<16).contains { y in (x..<72).contains { riding[y * 72 + $0] == theme.colors.soon } },
                          "\(slug): the pickup in the soon colour")
        }
    }

    /// Line 2 starts each turn afresh; line 1 keeps scrolling across the turns.
    func testLineTwoTakesTurnsAndLineOneScrollsOn() {
        let theme = Themes.tng, icons = SignIcons.set(for: theme), r = ride()
        func rows(_ px: [RGB?], _ range: Range<Int>) -> [RGB?] { Array(px[(range.lowerBound * 72)..<(range.upperBound * 72)]) }
        let a = UberRideScreen.render(r, theme: theme, icons: icons, phase: 0.5)
        let b = UberRideScreen.render(r, theme: theme, icons: icons, phase: 5.5)
        XCTAssertNotEqual(rows(a, 9..<16), rows(b, 9..<16), "the next turn")
        let count = UberRideScreen.stats(r, theme: theme).count
        let again = UberRideScreen.render(r, theme: theme, icons: icons, phase: Double(count) * 5 + 0.5)
        XCTAssertEqual(rows(a, 9..<16), rows(again, 9..<16), "then round again")
        XCTAssertNotEqual(rows(a, 0..<7), rows(b, 0..<7), "the pickup words are wider than line 1, and scroll on")
        let s = UberRideScreen.screen(r, theme: theme, phase: 0)
        XCTAssertEqual([s.icon, s.line1, s.line2], [UberRideScreen.icon, "TRANSPORT 4 MIN", "BEAMING"])
        XCTAssertEqual([s.textX, s.textWidth, s.line2Span], [18, 54, 54], "the same widths as the theme's other screens")
    }

    /// The bar app's ride screen uses the same words, colours, icon and turns.
    func testTheBarAppAgrees() throws {
        let js = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("BarApp/\(BarHome.appID)/scripts/main.js"), encoding: .utf8)
        for line in ["var c = palette(), spec = screens().uber || SCREENS.uber, x = spec.x, items = [], i;",
                     "if (arrival > 0 && !pickup) title = fill(turn(spec.home, now), arrival);",
                     "if (pickup) title = turn(spec.pickup, now).replace(\"{time}\", pickup);",
                     "if (u.driver) items.push(item(\"DRIVER \" + u.driver, c.title));",
                     "if (pickup) items.push(item(turn(spec.pickup, now).replace(\"{time}\", pickup), c.soon));",
                     "if (arrival > 0) items.push(item(fill(turn(spec.home, now), arrival), c.title));",
                     "if (d >= 0) items.push(item(\"CAR \" + (d < 10 ? d.toFixed(1) : Math.round(d)) + \" MI TO HOME\", c.title));",
                     "if (u.pin) items.push(item(\"PIN \" + u.pin, c.soon));",
                     "if (!items.length) items.push(item(\"UBER RIDE\", c.title));",
                     "return d >= 0 && d < 1000 ? d : -1;",
                     "return picture(\"icon\", look.dir + spec.icon, 0, 0);"] {
            XCTAssertTrue(js.contains(line), "main.js's ride screen moved: change UberRideScreen to match: \(line)")
        }
    }
}
