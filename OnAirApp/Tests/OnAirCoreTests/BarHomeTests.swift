import XCTest
@testable import OnAirCore

/// Mac-off mode: the heartbeat file for the bar's On Air Home app, and the screen timeout it relies on.
final class BarHomeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func meeting(_ from: TimeInterval, _ to: TimeInterval, _ title: String = "Q4 Budget Review",
                         _ platform: Platform = .zoom) -> Meeting {
        Meeting(id: title + "\(from)", start: now.addingTimeInterval(from), end: now.addingTimeInterval(to),
                platform: platform, title: title)
    }

    private func state(_ meetings: [Meeting], titles: Bool = true, online: Bool = true) throws -> [String: Any] {
        let data = BarHome.state(now: now, online: online, meetings: meetings, title: { titles ? $0.title : nil },
                                 theme: "tng", soonWindow: 180, nextWindow: 43_200)
        XCTAssertTrue(data.allSatisfy { (0x20...0x7E).contains($0) }, "the file is plain ASCII")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testStateCarriesTheHeartbeatSettingsAndTheme() throws {
        let s = try state([])
        XCTAssertEqual(s["v"] as? Int, 1)
        XCTAssertEqual(s["hb"] as? Int, 1_800_000_000)
        XCTAssertEqual(s["online"] as? Bool, true)
        XCTAssertEqual(s["theme"] as? String, "tng")
        XCTAssertEqual(s["soon"] as? Int, 180)
        XCTAssertEqual(s["next"] as? Int, 43_200)
        XCTAssertEqual((s["meetings"] as? [Any])?.count, 0)
        XCTAssertEqual(try state([], online: false)["online"] as? Bool, false)
    }

    func testStateSendsTheNextTwelveHoursInOrder() throws {
        let list = [meeting(7200, 9000, "Later"), meeting(-600, 1200, "Now"), meeting(-7200, -3600, "Over"),
                    meeting(13 * 3600, 14 * 3600, "Tomorrow")]
        let sent = try XCTUnwrap(try state(list)["meetings"] as? [[String: Any]])
        XCTAssertEqual(sent.map { $0["label"] as? String }, ["NOW", "LATER"])
        XCTAssertEqual(sent[0]["start"] as? Int, 1_800_000_000 - 600)
        XCTAssertEqual(sent[0]["end"] as? Int, 1_800_000_000 + 1200)
        XCTAssertEqual(sent[0]["platform"] as? String, "zoom")
    }

    func testStateCapsTheList() throws {
        let many = (0..<30).map { meeting(Double($0) * 600 + 60, Double($0) * 600 + 400, "M\($0)") }
        XCTAssertEqual((try state(many)["meetings"] as? [Any])?.count, BarHome.maxMeetings)
    }

    func testLabelsAreASCIIOrThePlatform() throws {
        let list = [meeting(60, 600, "Café — “Plan” 🚀 Zoë’s", .teams), meeting(700, 900, "日本", .slack)]
        let sent = try XCTUnwrap(try state(list)["meetings"] as? [[String: Any]])
        XCTAssertEqual(sent[0]["label"] as? String, "CAFE - \"PLAN\" ZOE'S")
        XCTAssertEqual(sent[1]["label"] as? String, "RI BEN")
        let untitled = try XCTUnwrap(try state(list, titles: false)["meetings"] as? [[String: Any]])
        XCTAssertEqual(untitled.map { $0["label"] as? String }, ["TEAMS", "HUDDLE"], "titles off: the app's name")
    }

    func testFlightsCarryTheirKindAndRoute() throws {
        let trip = Meeting(id: "f", start: now.addingTimeInterval(3600), end: now.addingTimeInterval(9000), platform: .other,
                           title: "\u{2708} SEA\u{2192}SFO", flight: Flight(route: "SEA-SFO", number: "AS 330"))
        let numbered = Meeting(id: "g", start: now.addingTimeInterval(9600), end: now.addingTimeInterval(12_000), platform: .other,
                               title: "UA123", flight: Flight(number: "UA 123"))
        let sent = try XCTUnwrap(try state([trip, numbered, meeting(13_000, 14_000)])["meetings"] as? [[String: Any]])
        XCTAssertEqual(sent.map { $0["kind"] as? String }, ["flight", "flight", nil])
        XCTAssertEqual(sent.map { $0["label"] as? String }, ["SEA-SFO", "UA 123", "Q4 BUDGET REVIEW"])
        let untitled = try XCTUnwrap(try state([trip], titles: false)["meetings"] as? [[String: Any]])
        XCTAssertEqual(untitled.first?["label"] as? String, "FLIGHT", "titles off: no route")
    }

    func testASCIIFolding() {
        XCTAssertEqual(SignText.ascii("  Straße   über\tall  "), "STRASSE UBERALL")
        XCTAssertEqual(SignText.ascii("🚀"), "")
        XCTAssertEqual(SignText.ascii(String(repeating: "a", count: 40)).count, 24)
    }

    func testLiveScreensExpireAndRefreshInTime() throws {
        let payload = try XCTUnwrap(SignPlanner.drawPayload(
            SignScreen(kind: .next, icon: "zoom", line1: "NEXT 2:00", color1: .white, line2: "Q4", color2: .titleBlue),
            application: "onair"))
        let timed = SignPlanner.withTimeout(payload, seconds: SignPlanner.liveTimeout)
        let elements = try XCTUnwrap(timed["elements"] as? [[String: Any]])
        XCTAssertEqual(elements.map { $0["timeout"] as? Int }, [180, 180, 180])
        XCTAssertEqual(timed["priority"] as? Int, 50)
        let untimed = try XCTUnwrap(SignPlanner.withTimeout(timed, seconds: nil)["elements"] as? [[String: Any]])
        XCTAssertTrue(untimed.allSatisfy { $0["timeout"] == nil })
        // Two missed refreshes still leave the screen up; the third lets it lapse.
        XCTAssertGreaterThanOrEqual(Double(SignPlanner.liveTimeout), 3 * SignPlanner.refreshSeconds)
    }

    func testRedrawDue() {
        XCTAssertTrue(SignPlanner.redrawDue(last: nil, key: "a", now: now))
        XCTAssertTrue(SignPlanner.redrawDue(last: ("b", now), key: "a", now: now), "a changed screen goes now")
        XCTAssertFalse(SignPlanner.redrawDue(last: ("a", now), key: "a", now: now.addingTimeInterval(59)))
        XCTAssertTrue(SignPlanner.redrawDue(last: ("a", now), key: "a", now: now.addingTimeInterval(60)))
    }

    /// On Air no longer clears before a redraw: the last screen's leftovers go in the same draw.
    func testRedrawTakesDownWhatTheLastScreenLeft() throws {
        var still = SignScreen(kind: .idle, icon: "idle", line1: "READY", color1: .white, line2: "9:41", color2: .white)
        still.sprites = [SignSprite(name: "lcars", x: 16, y: 9)]
        let before = try XCTUnwrap(SignPlanner.drawPayload(still, application: "onair"))
        XCTAssertEqual(SignPlanner.drawnElements(before), [
            "icon": .init(type: "image", path: "idle.png"), "sprite0": .init(type: "image", path: "lcars.png"),
            "line1": .init(type: "text"), "line2": .init(type: "text")])
        let moving: [String: Any] = ["application_name": "onair", "priority": 50, "elements": [
            ["id": "screen", "type": "animation", "path": "screen-a.anim", "loop": true, "x": 0, "y": 0, "display": "front"]]]
        let timed = SignPlanner.withTimeout(moving, seconds: SignPlanner.liveTimeout)
        let sent = SignPlanner.withRemovals(timed, previous: SignPlanner.drawnElements(before))
        let elements = try XCTUnwrap(sent["elements"] as? [[String: Any]])
        XCTAssertEqual(elements.map { $0["id"] as? String }, ["screen", "icon", "line1", "line2", "sprite0"])
        XCTAssertEqual(elements[0]["timeout"] as? Int, 180, "the new screen keeps its timeout")
        for e in elements.dropFirst() {
            XCTAssertEqual(e["display_until"] as? String, "1")
            XCTAssertNil(e["timeout"], "never both")
        }
        XCTAssertEqual(elements[2]["text"] as? String, " ")
        XCTAssertEqual(elements[2]["font"] as? String, "small")
        // Firmware 1.6.2 rejects the whole draw for an image file that isn't there.
        XCTAssertEqual(elements[1]["path"] as? String, "idle.png")
        XCTAssertEqual(elements[4]["path"] as? String, "lcars.png")
        XCTAssertFalse(elements.contains { $0["path"] as? String == "gone.png" })
        // Back again: only the animation goes; the same screen twice sends nothing extra.
        let back = try XCTUnwrap(SignPlanner.withRemovals(before, previous: SignPlanner.drawnElements(moving))["elements"]
            as? [[String: Any]])
        XCTAssertEqual(back.count, 5)
        XCTAssertEqual(back.last?["id"] as? String, "screen")
        XCTAssertEqual(back.last?["path"] as? String, "gone.anim")
        XCTAssertEqual((SignPlanner.withRemovals(before, previous: SignPlanner.drawnElements(before))["elements"] as? [Any])?.count, 4)
    }

    /// The same image id drawn from one file, then another: the removal names the last one drawn.
    func testRemovedImageUsesItsLastFile() throws {
        func screen(_ icon: String?) throws -> [String: Any] {
            try XCTUnwrap(SignPlanner.drawPayload(
                SignScreen(kind: .idle, icon: icon, line1: "READY", color1: .white, line2: "9:41", color2: .white),
                application: "onair"))
        }
        let first = try screen("idle"), second = try screen("app-zoom"), bare = try screen(nil)
        // Same id, new file: kept and redrawn, nothing removed.
        let redrawn = try XCTUnwrap(SignPlanner.withRemovals(second, previous: SignPlanner.drawnElements(first))["elements"]
            as? [[String: Any]])
        XCTAssertEqual(redrawn.count, 3)
        XCTAssertEqual(redrawn[0]["path"] as? String, "app-zoom.png")
        XCTAssertTrue(redrawn.allSatisfy { $0["display_until"] == nil })
        // Then dropped: it goes with the file it last had.
        let dropped = try XCTUnwrap(SignPlanner.withRemovals(bare, previous: SignPlanner.drawnElements(second))["elements"]
            as? [[String: Any]])
        let gone = try XCTUnwrap(dropped.first { $0["id"] as? String == "icon" })
        XCTAssertEqual(gone["path"] as? String, "app-zoom.png")
        XCTAssertEqual(gone["type"] as? String, "image")
        XCTAssertEqual(gone["display_until"] as? String, "1")
        // An image with no file on record isn't sent at all: a bad one would sink the draw.
        let noFile = SignPlanner.withRemovals(bare, previous: ["icon": .init(type: "image")])
        XCTAssertEqual((noFile["elements"] as? [Any])?.count, 2)
    }

    func testClearToleratesAnotherAppOnScreen() {
        XCTAssertTrue(BusyBarClient.isNothingToClear(#"{"error":"this application_name is currently not displaying anything"}"#))
        XCTAssertFalse(BusyBarClient.isNothingToClear(#"{"error":"body contains malformed JSON"}"#))
    }

    /// The bar app (BarApp/) and On Air must agree on its id, the heartbeat limit and the TNG colours.
    func testBarAppAgrees() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("BarApp/\(BarHome.appID)")
        let js = try String(contentsOf: folder.appendingPathComponent("scripts/main.js"), encoding: .utf8)
        XCTAssertTrue(js.contains("var APP = \"\(BarHome.appID)\";"))
        XCTAssertTrue(js.contains("var OFFLINE_AFTER = \(Int(BarHome.offlineAfter));"))
        let c = Themes.tng.colors
        for (name, color) in [("onAir", c.onAir), ("onAirUntil", c.onAirUntil), ("soon", c.soon), ("next", c.next),
                              ("title", c.title), ("idle1", c.idle1), ("idle2", c.idle2)] {
            XCTAssertTrue(js.contains("\(name): \"\(color.busyHex)\""), name)
        }
        let a = Themes.tng.alert
        for (name, color) in [("alert1", a.color1), ("alert2", a.color2)] {
            XCTAssertTrue(js.contains("\(name): \"\(color.busyHex)\""), name)
        }
        // The live flight screen's plain craft is On Air's.
        let craft = SignIcons.craft
        let rows = (0..<craft.height).map { y in String((0..<craft.width).map { craft.pixel($0, y) == nil ? "." : "#" }) }
        XCTAssertTrue(js.contains("var CRAFT_ROWS = [" + rows.map { "\"\($0)\"" }.joined(separator: ", ") + "];"), "\(rows)")
        let plain = SignTheme.fallback.text
        func list(_ words: [String]) -> String { "[" + words.map { "\"\($0)\"" }.joined(separator: ", ") + "]" }
        XCTAssertTrue(js.contains("landed: \(list(plain.landed)), cancelled: \(list(plain.cancelled)), diverted: \(list(plain.diverted))"),
                      "the live flight screen's plain words are On Air's")
        let manifest = try Data(contentsOf: folder.appendingPathComponent("appmeta/manifest.json"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: manifest) as? [String: Any])
        XCTAssertEqual(object["id"] as? String, BarHome.appID)
        XCTAssertLessThanOrEqual(manifest.count, 512)
    }
}
