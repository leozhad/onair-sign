import XCTest
@testable import OnAirCore

/// Every screen of every built-in theme: themed, readable, and within the 72 x 16 screen.
final class BuiltInScreenTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func input(_ t: SignTheme, call: Platform? = nil, next: Meeting? = nil, focus: FocusState = .off,
               alternate: Bool = false) -> SignInput {
        SignInput(now: now, call: call, callUntil: now.addingTimeInterval(1800), next: next,
                  nextTitle: CleanTitle(display: "Q4 Budget", spoken: ""), focus: focus, showFocus: true, showNext: true,
                  showTitles: true, soonWindow: 600, nextWindow: 12 * 3600, isHome: true, paused: false,
                  alternate: alternate, theme: t)
    }

    /// Each screen's words with the widest values they can hold, and where they start.
    func words(_ t: SignTheme) -> [(String, String, Int)] {
        let x = { (screen: String) in SignPlanner.textX(t, screen) ?? 18 }
        let fill = ["time": "12:58", "minutes": "10"]
        var out: [(String, String, Int)] = []
        func add(_ name: String, _ list: [String], _ start: Int) {
            for w in list { out.append((name, fillTemplate(w, fill).uppercased(), start)) }
        }
        add("onAir", t.text.onAir, 18); add("until", [t.text.until], 18)
        add("soon", t.text.soon, x("soon")); add("next", t.text.next, x("next")); add("flight", t.text.flight, x("flight"))
        add("dnd1", t.text.dnd1, x("dnd")); add("dnd2", t.text.dnd2, x("dnd")); add("focus", t.text.focus, 18)
        // On Air Home draws these beside the same icons (BarHomeLook).
        add("meeting", t.text.meeting, 18); add("inFlight", t.text.inFlight, x("flight"))
        add("uber", t.text.uber, x("uber"))
        // The live flight screens keep 3 pixels on the right for the stale mark (main.js).
        add("landed", t.text.landed, x("flight") + 3); add("cancelled", t.text.cancelled, x("flight") + 3)
        add("diverted", t.text.diverted, x("flight") + 3); add("inFlight live", t.text.inFlight, 0)
        return out
    }

    func testEveryThemesWordsFitWithRoomToSpare() {
        for slug in Themes.all {
            let t = Themes.load(slug)
            for (name, text, x) in words(t) {
                // 2 pixels spare: the bar draws still screens in its own font, not the preview's.
                XCTAssertLessThanOrEqual(PixelFont.width(of: text), SignGeometry.width - x - 2, "\(slug) \(name): \(text)")
                for ch in text {
                    XCTAssertTrue(ch.isASCII && (0x20...0x7E).contains(ch.asciiValue ?? 0), "\(slug) \(name): printable ASCII")
                    XCTAssertNotNil(PixelFont.glyphs[ch], "\(slug) \(name): the sign font has \(ch)")
                }
            }
        }
    }

    func testEveryScreenOfEveryThemeHoldsStill() {
        let later = Meeting(id: "a", start: now.addingTimeInterval(5400), end: now.addingTimeInterval(7200), platform: .zoom, title: "x")
        let soon = Meeting(id: "b", start: now.addingTimeInterval(500), end: now.addingTimeInterval(2000), platform: .teams, title: "x")
        let trip = Meeting(id: "c", start: now.addingTimeInterval(9000), end: now.addingTimeInterval(16_000), platform: .other,
                           title: "x", flight: Flight(route: "SEA-SFO", number: "AS 1234"))
        for slug in Themes.all {
            let t = Themes.load(slug)
            for alt in [false, true] {
                var screens = [SignPlanner.plan(input(t, next: later, alternate: alt)),
                               SignPlanner.plan(input(t, next: soon, alternate: alt)),
                               SignPlanner.plan(input(t, next: trip, alternate: alt)),
                               SignPlanner.plan(input(t, focus: FocusState(isOn: true, name: "Do Not Disturb"), alternate: alt)),
                               SignPlanner.plan(input(t, focus: FocusState(isOn: true, name: "Work"), alternate: alt))]
                screens += Platform.allCases.map { SignPlanner.plan(input(t, call: $0, alternate: alt)) }
                for s in screens {
                    XCTAssertFalse(s.isAnimated, "\(slug) \(s.kind): still, so the bar draws it and scrolls long titles itself")
                    XCTAssertFalse(s.scroll1 || s.scroll2, "\(slug) \(s.kind): \(s.line1) / \(s.line2)")
                    XCTAssertNotNil(SignIcons.set(for: t)[s.icon ?? ""], "\(slug) \(s.kind): the icon is uploaded")
                }
            }
        }
    }

    /// Each theme flies its own craft along the live flight screen's route, and says its own words.
    func testEveryThemeHasItsOwnLiveFlight() throws {
        let plain = SignTheme.fallback
        for slug in Themes.all {
            let t = Themes.load(slug)
            let craft = try XCTUnwrap(SignIcons.set(for: t)["craft"], slug)
            XCTAssertNotEqual(craft, SignIcons.all["craft"], "\(slug): its own craft")
            XCTAssertLessThanOrEqual(craft.width, 12, slug)
            XCTAssertLessThanOrEqual(craft.height, 7, slug)
            XCTAssertNotEqual(t.text.landed, plain.text.landed, slug)
            XCTAssertNotEqual(t.text.cancelled, plain.text.cancelled, slug)
            XCTAssertNotEqual(t.text.diverted, plain.text.diverted, slug)
            XCTAssertEqual(t.text.landed.last?.uppercased(), "LANDED", "\(slug): the plain word comes second")
        }
    }

    /// Each theme rides home in its own art and words, with the text where the theme's icon puts it.
    func testEveryThemeHasItsOwnUberRide() {
        let plain = SignTheme.fallback
        let ride = UberRide(headline: "Your driver is on the way", driver: "Sam", car: "Prius", plate: "ZZ12",
                            pickup: "4 min", arrival: now.addingTimeInterval(1800), milesToHome: 14)
        for slug in Themes.all {
            let t = Themes.load(slug), icons = SignIcons.set(for: t)
            XCTAssertNotNil(t.icons["uber"], slug)
            XCTAssertNotEqual(t.text.uber, plain.text.uber, slug)
            XCTAssertNotEqual(t.text.uberPickup, plain.text.uberPickup, slug)
            XCTAssertNotEqual(t.text.uberHome, plain.text.uberHome, slug)
            XCTAssertNotNil(icons["uber"], slug)
            // The ride home has its own art, so it never looks like the flight.
            XCTAssertNotEqual(t.icons["uber"], t.icons["flight"], slug)
            XCTAssertNotEqual(icons["uber"], icons["flight"], slug)
            XCTAssertNotEqual(icons["uber"], icons["craft"], slug)
            let s = UberRideScreen.screen(ride, theme: t, phase: 0)
            XCTAssertEqual(s.icon, "uber", slug)
            XCTAssertEqual(s.textX, SignPlanner.textX(t, "uber") ?? 18, slug)
            let look = BarHomeLook.build(input(t), icons: icons).screens["uber"]
            XCTAssertEqual(look?["x"] as? Int, s.textX, slug)
            XCTAssertEqual(look?["icon"] as? String, "uber.png", slug)
        }
    }
    func testTextColoursAreReadable() {
        func luminance(_ c: RGB) -> Double { (0.2126 * Double(c.r) + 0.7152 * Double(c.g) + 0.0722 * Double(c.b)) / 255 }
        for slug in Themes.all {
            let c = Themes.load(slug).colors
            var list = [("onAir", c.onAir), ("onAirUntil", c.onAirUntil), ("soon", c.soon), ("next", c.next),
                        ("title", c.title), ("focus", c.focus), ("focus2", c.focus2 ?? c.focus)]
            list += Platform.allCases.map { ($0.rawValue, c.platform($0)) }
            for (name, color) in list { XCTAssertGreaterThanOrEqual(luminance(color), 0.22, "\(slug) \(name)") }
        }
    }

    /// On a call the app stays recognisable: its own name under the theme's words, and a badge
    /// with the app's glyph that differs from every other app's.
    func testAppsStayRecognisableOnACall() {
        for slug in Themes.all {
            let t = Themes.load(slug), icons = SignIcons.set(for: t)
            var seen = Set<[RGB?]>()
            for p in Platform.allCases {
                let s = SignPlanner.plan(input(t, call: p))
                XCTAssertEqual([s.icon, s.line2], [p.rawValue, p.signLabel], "\(slug) \(p)")
                seen.insert(icons[p.rawValue]?.pixels ?? [])
            }
            // Zoom, Meet and FaceTime share the camera glyph; the app's name below tells them apart.
            // Four glyphs: camera, T (Teams), headphones (Slack), calendar (other meetings).
            XCTAssertGreaterThanOrEqual(seen.count, 4, "\(slug): one badge per glyph at least")
            if let glyph = t.badges.glyph, glyph != RGB(0) {
                for p in Platform.allCases {
                    let bg = t.badges.platforms[p.rawValue] ?? t.badges.background ?? RGB(0)
                    let gap = abs(Int(glyph.r) + Int(glyph.g) + Int(glyph.b) - Int(bg.r) - Int(bg.g) - Int(bg.b))
                    XCTAssertGreaterThan(gap, 200, "\(slug) \(p): the glyph stands out from its badge")
                }
            }
        }
    }

    /// No built-in theme falls back to the plain words or icons on these screens.
    func testNoScreenIsGeneric() {
        let plain = SignTheme.fallback
        let later = Meeting(id: "a", start: now.addingTimeInterval(5400), end: now.addingTimeInterval(7200), platform: .zoom, title: "x")
        let soon = Meeting(id: "b", start: now.addingTimeInterval(150), end: now.addingTimeInterval(2000), platform: .zoom, title: "x")
        let trip = Meeting(id: "c", start: now.addingTimeInterval(9000), end: now.addingTimeInterval(16_000), platform: .other,
                           title: "x", flight: Flight(route: "SEA-SFO"))
        let cases: [(String, (SignTheme) -> SignInput)] = [
            ("next", { self.input($0, next: later) }), ("soon", { self.input($0, next: soon) }),
            ("flight", { self.input($0, next: trip) }), ("onAir", { self.input($0, call: .zoom) }),
            ("dnd", { self.input($0, focus: FocusState(isOn: true, name: "Do Not Disturb")) }),
            ("focus", { self.input($0, focus: FocusState(isOn: true, name: "Work")) }),
        ]
        for slug in Themes.all {
            let t = Themes.load(slug), icons = SignIcons.set(for: t), plainIcons = SignIcons.set(for: plain)
            for (name, make) in cases {
                let s = SignPlanner.plan(make(t)), p = SignPlanner.plan(make(plain))
                XCTAssertNotEqual(s.line1, p.line1, "\(slug) \(name): its own words")
                XCTAssertNotEqual(icons[s.icon ?? ""], plainIcons[p.icon ?? ""], "\(slug) \(name): its own art")
                XCTAssertTrue(s.color1 != p.color1 || s.color2 != p.color2 || name == "onAir", "\(slug) \(name): its own colours")
            }
        }
    }
}
