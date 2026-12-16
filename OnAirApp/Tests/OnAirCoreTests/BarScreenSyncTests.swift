import XCTest
@testable import OnAirCore

/// Firmware 1.6.2's priority rules for On Air's live screen (canvas.c, canvas_draw_rejected):
/// another app holding the screen answers 409, and the same app may not step down in priority.
final class BarScreenSyncTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let drawHeld = OnAirError.http(409, #"{"error":"Not drawn due to low priority"}"#)
    let clearHeld = OnAirError.http(409, #"{"error":"not cleared due to low priority"}"#)

    /// Records each call; the next draw or clear can be set to fail.
    actor FakeCanvas: BarCanvas {
        var calls: [String] = []
        var drawErrors: [Error] = []
        var clearErrors: [Error] = []

        func failNextDraw(_ error: Error) { drawErrors.append(error) }
        func failNextClear(_ error: Error) { clearErrors.append(error) }

        func draw(_ payload: [String: Any]) async throws {
            let elements = (payload["elements"] as? [[String: Any]]) ?? []
            let shown = elements.filter { $0["display_until"] == nil }.compactMap { $0["id"] as? String }
            let removed = elements.filter { $0["display_until"] != nil }.compactMap { $0["id"] as? String }
            calls.append("draw \(payload["priority"] as? Int ?? -1) \(shown.joined(separator: ","))"
                + (removed.isEmpty ? "" : " -\(removed.joined(separator: ","))"))
            if !drawErrors.isEmpty { throw drawErrors.removeFirst() }
        }

        func clear() async throws {
            calls.append("clear")
            if !clearErrors.isEmpty { throw clearErrors.removeFirst() }
        }
    }

    func payload(_ kind: SignScreen.Kind, icon: String? = "zoom") throws -> [String: Any] {
        try XCTUnwrap(SignPlanner.drawPayload(
            SignScreen(kind: kind, icon: icon, line1: "\(kind)", color1: .white, line2: "", color2: .white),
            application: "onair"))
    }

    func testCallScreensBeatTheDrawToolAndCalmScreensDont() {
        let draw = 55   // the bar's Draw tool since firmware 1.6.1
        for kind in [SignScreen.Kind.onAir, .soon, .alert] {
            XCTAssertGreaterThan(SignPlanner.priority(for: kind), draw, "\(kind)")
            XCTAssertLessThan(SignPlanner.priority(for: kind), 90, "\(kind) stays under the tour")
        }
        for kind in [SignScreen.Kind.idle, .next, .focus, .guest, .off] {
            XCTAssertEqual(SignPlanner.priority(for: kind), 50, "\(kind)")
        }
        let call = SignPlanner.drawPayload(SignScreen(kind: .onAir, icon: nil, line1: "ON AIR", color1: .red,
                                                      line2: "", color2: .white), application: "onair")
        XCTAssertEqual(call?["priority"] as? Int, 60)
        let look = SignPlanner.drawPayload(SignScreen(kind: .idle, icon: nil, line1: "HI", color1: .white,
                                                      line2: "", color2: .white), application: "x", priority: 20)
        XCTAssertEqual(look?["priority"] as? Int, 20, "an explicit priority still wins")
    }

    func testOnlyLowPriorityConflictsCountAsHeld() {
        XCTAssertTrue(BusyBarClient.isScreenHeld(drawHeld))
        XCTAssertTrue(BusyBarClient.isScreenHeld(clearHeld))
        XCTAssertFalse(BusyBarClient.isScreenHeld(OnAirError.http(409, #"{"error":"A higher-priority application is already running"}"#)),
                       "a launch 409 is not a held screen")
        XCTAssertFalse(BusyBarClient.isScreenHeld(OnAirError.http(400, "low priority")), "the status must be 409")
        XCTAssertFalse(BusyBarClient.isScreenHeld(OnAirError.timeout("bar")))
        XCTAssertFalse(BusyBarClient.isScreenHeld(URLError(.cannotConnectToHost)))
    }

    func testHeldDrawKeepsTheStateAndRedrawsInFullNextTime() async throws {
        let bar = FakeCanvas()
        var sync = BarScreenSync()
        let idle = try payload(.idle)
        let outcome1 = try await sync.push(idle, key: "idle", now: now, to: bar)
        XCTAssertEqual(outcome1, .drew)

        // Another app draws at 70: On Air's next screen is refused with 409.
        await bar.failNextDraw(drawHeld)
        let next = try payload(.next, icon: nil)
        let outcome2 = try await sync.push(next, key: "next", now: now.addingTimeInterval(5), to: bar)
        XCTAssertEqual(outcome2, .held, "held, not thrown: the caller keeps the connection")
        XCTAssertEqual(sync.last?.key, "idle", "the last accepted screen is kept")
        XCTAssertEqual(sync.elements, SignPlanner.drawnElements(idle), "the elements are kept")
        XCTAssertEqual(sync.priority, 50)

        // The other app's screen lapses: the same screen as before is due at once, with the old
        // screen's leftovers (its icon) taken down in the same draw.
        let outcome3 = try await sync.push(idle, key: "idle", now: now.addingTimeInterval(10), to: bar)
        XCTAssertEqual(outcome3, .drew)
        let outcome4 = try await sync.push(next, key: "next", now: now.addingTimeInterval(12), to: bar)
        XCTAssertEqual(outcome4, .drew)
        let calls = await bar.calls
        XCTAssertEqual(calls, ["clear", "draw 50 icon,line1,line2", "draw 50 line1,line2 -icon",
                               "draw 50 icon,line1,line2", "draw 50 line1,line2 -icon"])
        XCTAssertEqual(sync.last?.key, "next")
    }

    func testHeldClearIsNotALostConnection() async throws {
        // During a BUSY or CUSTOM session the bar refuses even the clear (api_display.c:1044).
        let bar = FakeCanvas()
        var sync = BarScreenSync()
        await bar.failNextClear(clearHeld)
        let outcome = try await sync.push(try payload(.idle), key: "idle", now: now, to: bar)
        XCTAssertEqual(outcome, .held)
        XCTAssertNil(sync.last)
        XCTAssertNil(sync.elements, "still unknown, so the next try clears first")
        let calls = await bar.calls
        XCTAssertEqual(calls, ["clear"], "no draw after a refused clear")
    }

    func testOtherErrorsStillThrow() async throws {
        let bar = FakeCanvas()
        var sync = BarScreenSync()
        await bar.failNextClear(URLError(.timedOut))
        do {
            _ = try await sync.push(try payload(.idle), key: "idle", now: now, to: bar)
            XCTFail("should throw")
        } catch {
            XCTAssertFalse(BusyBarClient.isScreenHeld(error))
        }
        XCTAssertNil(sync.last)
    }

    func testStepDownFromACallClearsBeforeTheLowerDraw() async throws {
        let bar = FakeCanvas()
        var sync = BarScreenSync()
        let next = try payload(.next)
        let soon = try payload(.soon)
        let call = try payload(.onAir, icon: nil)
        let idle = try payload(.idle)
        _ = try await sync.push(next, key: "next", now: now, to: bar)
        _ = try await sync.push(soon, key: "soon", now: now.addingTimeInterval(1), to: bar)   // 50 to 60: no clear
        _ = try await sync.push(call, key: "call", now: now.addingTimeInterval(2), to: bar)   // 60 to 60: no clear
        XCTAssertEqual(sync.priority, 60)
        let outcome = try await sync.push(idle, key: "idle", now: now.addingTimeInterval(3), to: bar)   // 60 to 50
        XCTAssertEqual(outcome, .drew)
        XCTAssertEqual(sync.priority, 50)
        let calls = await bar.calls
        XCTAssertEqual(calls, ["clear", "draw 50 icon,line1,line2",
                               "draw 60 icon,line1,line2",
                               "draw 60 line1,line2 -icon",
                               "clear", "draw 50 icon,line1,line2"],
                       "the step down clears first and sends no removals")
        // Back at 50, the next screen goes up without a clear again.
        _ = try await sync.push(next, key: "next2", now: now.addingTimeInterval(4), to: bar)
        let after = await bar.calls
        XCTAssertEqual(after.last, "draw 50 icon,line1,line2")
        XCTAssertEqual(after.filter { $0 == "clear" }.count, 2)
    }

    func testHeldStepDownTriesTheClearAgain() async throws {
        let bar = FakeCanvas()
        var sync = BarScreenSync()
        _ = try await sync.push(try payload(.onAir), key: "call", now: now, to: bar)
        await bar.failNextDraw(drawHeld)   // the clear works, then another app wins the draw
        let idle = try payload(.idle)
        let held = try await sync.push(idle, key: "idle", now: now.addingTimeInterval(1), to: bar)
        XCTAssertEqual(held, .held)
        XCTAssertEqual(sync.priority, 60, "the last accepted priority is kept")
        let drew = try await sync.push(idle, key: "idle", now: now.addingTimeInterval(31), to: bar)
        XCTAssertEqual(drew, .drew)
        let calls = await bar.calls
        XCTAssertEqual(calls, ["clear", "draw 60 icon,line1,line2", "clear", "draw 50 icon,line1,line2",
                               "clear", "draw 50 icon,line1,line2"])
    }

    func testUnchangedScreenSendsNothing() async throws {
        let bar = FakeCanvas()
        var sync = BarScreenSync()
        let idle = try payload(.idle)
        _ = try await sync.push(idle, key: "idle", now: now, to: bar)
        let outcome = try await sync.push(idle, key: "idle", now: now.addingTimeInterval(10), to: bar)
        XCTAssertEqual(outcome, .unchanged)
        let refresh = try await sync.push(idle, key: "idle", now: now.addingTimeInterval(61), to: bar)
        XCTAssertEqual(refresh, .drew, "the minute refresh restarts the bar's timeout")
        let cleared = try await sync.push(nil, key: "off", now: now.addingTimeInterval(62), to: bar)
        XCTAssertEqual(cleared, .drew)
        XCTAssertNil(sync.priority)
        XCTAssertEqual(sync.elements, [:])
        let calls = await bar.calls
        XCTAssertEqual(calls, ["clear", "draw 50 icon,line1,line2", "draw 50 icon,line1,line2", "clear"])
    }

    /// The bar's JSON parser knows no `\/` escape and answers 400 ".text is required", so a
    /// meeting title with a slash never drew (1.8.2, live 2026-12-16).
    func testSlashesStayLiteralInTheDrawBody() throws {
        let call = try XCTUnwrap(SignPlanner.drawPayload(
            SignScreen(kind: .onAir, icon: "zoom", line1: "ON AIR", color1: .red, line2: "Q1/Q2 A/B", color2: .white),
            application: "onair"))
        let body = String(decoding: try BusyBarClient.jsonBody(call), as: UTF8.self)
        XCTAssertTrue(body.contains(#""text":"Q1/Q2 A/B""#), body)
        XCTAssertFalse(body.contains(#"\/"#), body)
        let sound = String(decoding: try BusyBarClient.jsonBody(["application_name": "onair", "path": "a/b.wav"]), as: UTF8.self)
        XCTAssertTrue(sound.contains(#""path":"a/b.wav""#), sound)
        XCTAssertFalse(sound.contains(#"\/"#), sound)
    }
}
