import XCTest
@testable import OnAirCore

/// The theme format's screen words, icons and badges, and the flight screen, on made-up themes.
final class ThemeFormatTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func theme(_ json: String) throws -> SignTheme { try ThemeLoader.parse(Data(json.utf8)) }

    func input(_ t: SignTheme, call: Platform? = nil, next: Meeting? = nil, focus: FocusState = .off,
               alternate: Bool = false, titles: Bool = true, showNext: Bool = true) -> SignInput {
        SignInput(now: now, call: call, callUntil: nil, next: next, nextTitle: next.map { CleanTitle(display: $0.title, spoken: "") },
                  focus: focus, showFocus: true, showNext: showNext, showTitles: titles, soonWindow: 180,
                  nextWindow: 12 * 3600, isHome: true, paused: false, alternate: alternate, theme: t)
    }

    func meeting(in seconds: TimeInterval, _ title: String = "Budget Review", flight: Flight? = nil) -> Meeting {
        Meeting(id: "m", start: now.addingTimeInterval(seconds), end: now.addingTimeInterval(seconds + 1800),
                platform: .zoom, title: title, flight: flight)
    }

    /// A theme written before these fields: its screens are what they were.
    func testOldThemesLookAsToday() throws {
        let old = try theme(##"""
        {"formatVersion":1,"slug":"old","name":"Old",
         "text":{"onAir":"LIVE","soon":"SOON {minutes}","next":"AT {time}","dnd1":"GO","dnd2":"AWAY","focus":"BUSY"},
         "colors":{"focus":"#00FF00"},
         "images":{"dot":{"rows":["#####"],"palette":{"#":"#FF0000"}}},
         "icons":{"focus":"dot"}}
        """##)
        let onAir = SignPlanner.plan(input(old, call: .teams))
        XCTAssertEqual([onAir.line1, onAir.line2, onAir.icon], ["LIVE", "TEAMS", "teams"])
        let soon = SignPlanner.plan(input(old, next: meeting(in: 150)))
        XCTAssertEqual([soon.line1, soon.icon, "\(soon.textX)"], ["SOON 3", "zoom", "18"])
        let next = SignPlanner.plan(input(old, next: meeting(in: 3600), alternate: true))
        XCTAssertEqual([next.line1, next.icon, "\(next.textX)"], ["AT \(SignPlanner.clock(now.addingTimeInterval(3600)))", "zoom", "18"])
        let dnd = SignPlanner.plan(input(old, focus: FocusState(isOn: true, name: "Do Not Disturb"), alternate: true))
        XCTAssertEqual([dnd.line1, dnd.line2, dnd.icon, "\(dnd.textX)"], ["GO", "AWAY", "focus", "18"],
                       "a narrow focus icon keeps its old layout")
        XCTAssertEqual(dnd.color2, RGB(0x00FF00), "line 2 takes focus's colour without focus2")
        XCTAssertEqual(SignPlanner.plan(input(old, focus: FocusState(isOn: true, name: "Work"))).line1, "BUSY")
        let icons = SignIcons.set(for: old)
        for p in Platform.allCases { XCTAssertEqual(icons[p.rawValue], SignIcons.all[p.rawValue], p.rawValue) }
        XCTAssertEqual(SignPlanner.plan(input(.fallback, call: .zoom)).line1, "ON AIR")
    }

    func testTwoTurnsTakeTurns() throws {
        let t = try theme(#"{"formatVersion":1,"slug":"t","name":"T","text":{"next":["Hail","Next {time}"],"dnd1":["Shields","Do not"],"dnd2":["Up","Disturb"],"onAir":["On screen"]}}"#)
        let time = SignPlanner.clock(now.addingTimeInterval(3600))
        XCTAssertEqual(SignPlanner.plan(input(t, next: meeting(in: 3600))).line1, "HAIL")
        XCTAssertEqual(SignPlanner.plan(input(t, next: meeting(in: 3600), alternate: true)).line1, "NEXT \(time)")
        let dnd = { (alt: Bool) in SignPlanner.plan(self.input(t, focus: FocusState(isOn: true, name: "Do Not Disturb"), alternate: alt)) }
        XCTAssertEqual([dnd(false).line1, dnd(false).line2], ["SHIELDS", "UP"])
        XCTAssertEqual([dnd(true).line1, dnd(true).line2], ["DO NOT", "DISTURB"], "both lines turn together")
        XCTAssertEqual(SignPlanner.plan(input(t, call: .zoom, alternate: true)).line1, "ON SCREEN", "one turn stays")
        XCTAssertFalse(SignPlanner.plan(input(t, next: meeting(in: 3600))).isAnimated, "turns don't make it an .anim")
    }

    /// The live flight screen's words and craft: themed when given, plain otherwise.
    func testLiveFlightWordsAndCraft() throws {
        let t = try theme(#"""
        {"formatVersion":1,"slug":"live","name":"Live",
         "text":{"landed":["Docked","Landed"],"cancelled":"Scrubbed","diverted":["Rerouted"]},
         "images":{"pod":{"rows":["##.","###"],"palette":{"#":"#FF0000"}}},
         "icons":{"craft":"pod"}}
        """#)
        XCTAssertEqual(t.text.landed, ["Docked", "Landed"])
        XCTAssertEqual(t.text.cancelled, ["Scrubbed"])
        XCTAssertEqual(t.text.diverted, ["Rerouted"])
        XCTAssertEqual(SignIcons.set(for: t)["craft"]?.width, 3)
        let plain = SignTheme.fallback
        XCTAssertEqual([plain.text.landed, plain.text.cancelled, plain.text.diverted], [["LANDED"], ["CANCELED"], ["DIVERTED"]])
        let craft = try XCTUnwrap(SignIcons.set(for: plain)["craft"], "a plane when the theme has no craft")
        XCTAssertEqual([craft.width, craft.height], [9, 5])
        XCTAssertThrowsError(try theme(#"""
        {"formatVersion":1,"slug":"big","name":"Big","images":{"ship":{"rows":["#############"],"palette":{"#":"#FF0000"}}},
         "icons":{"craft":"ship"}}
        """#)) { XCTAssertTrue("\($0)".contains("12 x 7"), "\($0)") }
        XCTAssertThrowsError(try theme(#"{"formatVersion":1,"slug":"x","name":"X","text":{"landed":["A","B","C"]}}"#))
    }

    func testBadFieldsAreRefusedWithAReason() {
        func error(_ json: String) -> String {
            do { _ = try ThemeLoader.parse(Data(json.utf8)); return "" } catch { return error.localizedDescription }
        }
        let head = #""formatVersion":1,"slug":"x","name":"X""#
        XCTAssertTrue(error("{\(head),\"text\":{\"next\":[\"a\",\"b\",\"c\"]}}").contains("one or two"))
        XCTAssertTrue(error("{\(head),\"text\":{\"soon\":[]}}").contains("one or two"))
        XCTAssertTrue(error("{\(head),\"icons\":{\"next\":\"nope\"}}").contains("no such image"))
        XCTAssertTrue(error("{\(head),\"icons\":{\"away\":\"nope\"}}").contains("isn't one of"))
        XCTAssertTrue(error("{\(head),\"badges\":{\"shape\":\"nope\"}}").contains("no image nope"))
        XCTAssertTrue(error("{\(head),\"badges\":{\"platforms\":{\"fax\":\"#FFFFFF\"}}}").contains("fax"))
        XCTAssertTrue(error("{\(head),\"colors\":{\"focus2\":\"blue\"}}").contains("focus2"))
    }

    func testANarrowIconGivesTheWordsRoom() throws {
        let t = try theme(##"""
        {"formatVersion":1,"slug":"n","name":"N",
         "images":{"thin":{"rows":["##","##"],"palette":{"#":"#FFFFFF"}},"wide":{"rows":["################"],"palette":{"#":"#FFFFFF"}}},
         "icons":{"next":"thin","soon":"wide","dnd":"thin","flight":"thin","uber":"thin"}}
        """##)
        let next = SignPlanner.plan(input(t, next: meeting(in: 3600)))
        XCTAssertEqual([next.icon, "\(next.textX)", "\(next.line2Left)"], ["next", "4", "4"])
        XCTAssertEqual(SignPlanner.plan(input(t, next: meeting(in: 150))).textX, 18, "16 wide: the usual place")
        XCTAssertEqual(SignPlanner.plan(input(t, focus: FocusState(isOn: true, name: "Do Not Disturb"))).icon, "dnd")
        XCTAssertEqual(SignPlanner.plan(input(t, focus: FocusState(isOn: true, name: "Work"))).icon, "focus",
                       "a named Focus keeps the focus icon")
        XCTAssertEqual(SignPlanner.textX(t, "uber"), 4)
        XCTAssertEqual(SignIcons.set(for: t)["next"], t.images["thin"])
        XCTAssertEqual(SignIcons.set(for: t)["uber"], t.images["thin"])
    }

    func testUberWords() throws {
        let t = try theme(#"{"formatVersion":1,"slug":"u","name":"U","text":{"uber":["Transporting"],"uberPickup":["Transport {time}"],"uberHome":["Home {time}"]}}"#)
        XCTAssertEqual(t.text.uber, ["Transporting"])
        XCTAssertEqual(t.text.uberPickup, ["Transport {time}"])
        XCTAssertEqual(t.text.uberHome, ["Home {time}"])
        let plain = SignTheme.fallback
        XCTAssertEqual([plain.text.uber, plain.text.uberPickup, plain.text.uberHome],
                       [["UBER RIDE"], ["PICKUP {time}"], ["HOME {time}"]])
        XCTAssertThrowsError(try theme(#"{"formatVersion":1,"slug":"x","name":"X","text":{"uber":["A","B","C"]}}"#))
    }

    func testBadgeShapeAndColours() throws {
        let t = try theme(##"""
        {"formatVersion":1,"slug":"b","name":"B",
         "images":{"pill":{"rows":[".WWWWWWWWWWWWWWr","WWWWWWWWWWWWWWWW","WWWWWWWWWWWWWWWW","WWWWWWWWWWWWWWWW","WWWWWWWWWWWWWWWW","WWWWWWWWWWWWWWWW","WWWWWWWWWWWWWWWW","WWWWWWWWWWWWWWWW"],
                   "palette":{"W":"#FFFFFF","r":"#FF0000"}}},
         "badges":{"shape":"pill","glyph":"#000000","platforms":{"teams":"#9999FF"},"background":"#336633"}}
        """##)
        let icons = SignIcons.set(for: t)
        let teams = try XCTUnwrap(icons["teams"]), zoom = try XCTUnwrap(icons["zoom"])
        XCTAssertEqual(teams.pixel(1, 1), RGB(0x9999FF), "white takes the app's colour")
        XCTAssertEqual(zoom.pixel(1, 1), RGB(0x336633), "or the background")
        XCTAssertEqual(teams.pixel(15, 0), RGB(0xFF0000), "other colours stay")
        XCTAssertNil(teams.pixel(0, 0), "see-through stays")
        XCTAssertNil(teams.pixel(5, 4), "a black glyph is cut out (the T's bar)")
        XCTAssertNil(zoom.pixel(3, 9), "and the glyph is cut to the shape (the shape ends at row 7)")
        XCTAssertNotNil(icons["flight"], "the flight badge is reshaped too")
        XCTAssertNotEqual(icons["flight"], SignIcons.all["flight"])
    }

    func testFlightNextScreen() {
        let t = SignTheme.fallback
        let trip = meeting(in: 7200, "SEA to SFO", flight: Flight(route: "SEA-SFO", number: "AS 330"))
        let time = SignPlanner.clock(trip.start)
        let a = SignPlanner.plan(input(t, next: trip)), b = SignPlanner.plan(input(t, next: trip, alternate: true))
        XCTAssertEqual([a.kind.rawValue, a.icon, a.line1, a.line2], ["next", "flight", "DEP \(time)", "SEA-SFO"])
        XCTAssertEqual(b.line2, "AS 330", "the route and the number take turns")
        XCTAssertFalse(a.scroll1 || a.scroll2)
        XCTAssertEqual(SignPlanner.plan(input(t, next: trip, titles: false)).line2, "FLIGHT", "titles off: no route")
        let numberOnly = meeting(in: 7200, "UA123", flight: Flight(number: "UA 123"))
        XCTAssertEqual(SignPlanner.plan(input(t, next: numberOnly, alternate: true)).line2, "UA 123")
        XCTAssertEqual(SignPlanner.plan(input(t, next: meeting(in: 7200, "Flight to Denver", flight: Flight()))).line2,
                       "FLIGHT TO DENVER", "neither: the title")
        // Never the meeting-soon screen, so never "IN 3 MIN" (and AppModel never speaks it).
        let boarding = SignPlanner.plan(input(t, next: meeting(in: 120, "SEA to SFO", flight: Flight(route: "SEA-SFO"))))
        XCTAssertEqual([boarding.kind.rawValue, boarding.line1], ["next", "DEP \(SignPlanner.clock(now.addingTimeInterval(120)))"])
        XCTAssertFalse(trip.announces)
        XCTAssertEqual(SignPlanner.plan(input(t, next: trip, showNext: false)).kind, .idle)
        XCTAssertEqual(SignPlanner.plan(input(t, next: meeting(in: 13 * 3600, "x", flight: Flight()))).kind, .idle)
        XCTAssertEqual(SignPlanner.plan(input(t, call: .zoom, next: trip)).kind, .onAir, "a real call still wins")
        XCTAssertEqual(SignPlanner.plan(input(t, next: trip, focus: FocusState(isOn: true))).kind, .focus)
    }
}
