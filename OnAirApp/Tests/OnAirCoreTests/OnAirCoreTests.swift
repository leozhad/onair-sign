import XCTest
@testable import OnAirCore

final class CallStateTests: XCTestCase {
    private func run(_ m: CallStateMachine, _ steps: [(AudioSnapshot, Bool, Bool?)]) -> Platform? {
        var result: Platform?
        var t = Date(timeIntervalSince1970: 0)
        for (snap, cpt, tab) in steps {
            result = m.update(m.raw(snap, zoomMeetingProcess: cpt, meetTabOpen: tab), at: t)
            t = t.addingTimeInterval(2)
        }
        return result
    }

    func testZoomMic() {
        let snap = AudioSnapshot(mic: ["us.zoom.xos"])
        XCTAssertEqual(run(CallStateMachine(), Array(repeating: (snap, false, nil), count: 3)), .zoom)
    }

    func testZoomMutedByCptHost() {
        XCTAssertEqual(run(CallStateMachine(), Array(repeating: (AudioSnapshot(), true, nil), count: 3)), .zoom)
    }

    func testHelperPrefixes() {
        XCTAssertEqual(run(CallStateMachine(), Array(repeating: (AudioSnapshot(mic: ["com.tinyspeck.slackmacgap.helper"]), false, nil), count: 3)), .slack)
        XCTAssertEqual(run(CallStateMachine(), Array(repeating: (AudioSnapshot(mic: ["com.microsoft.teams2.helper"]), false, nil), count: 3)), .teams)
    }

    func testChromeMicWithoutMeetTab() {
        let snap = AudioSnapshot(mic: ["com.google.Chrome.helper"])
        XCTAssertNil(run(CallStateMachine(), Array(repeating: (snap, false, false), count: 3)))
    }

    func testMeetStaysOnWhenMuted() {
        let live = AudioSnapshot(mic: ["com.google.Chrome.helper"], out: ["com.google.Chrome.helper"])
        let muted = AudioSnapshot(out: ["com.google.Chrome.helper"])
        let steps = Array(repeating: (live, false, Optional(true)), count: 3) + Array(repeating: (muted, false, Optional(true)), count: 10)
        XCTAssertEqual(run(CallStateMachine(), steps), .meet)
    }

    func testSiriIgnored() {
        let snap = AudioSnapshot(mic: ["com.apple.SiriNCService", "com.apple.dictation"])
        XCTAssertNil(run(CallStateMachine(), Array(repeating: (snap, false, nil), count: 3)))
    }

    func testBlipIgnoredAndOffDelay() {
        let on = AudioSnapshot(mic: ["us.zoom.xos"])
        XCTAssertNil(run(CallStateMachine(), [(on, false, nil)]))
        XCTAssertEqual(run(CallStateMachine(), Array(repeating: (on, false, nil), count: 3) + Array(repeating: (AudioSnapshot(), false, nil), count: 5)), .zoom)
        XCTAssertNil(run(CallStateMachine(), Array(repeating: (on, false, nil), count: 3) + Array(repeating: (AudioSnapshot(), false, nil), count: 10)))
    }

    func testNewestCallWins() {
        let zoom = AudioSnapshot(mic: ["us.zoom.xos"])
        let both = AudioSnapshot(mic: ["us.zoom.xos", "com.tinyspeck.slackmacgap.helper"])
        XCTAssertEqual(run(CallStateMachine(), Array(repeating: (zoom, false, nil), count: 3) + Array(repeating: (both, false, nil), count: 3)), .slack)
    }
}

final class ChromeTabPollTests: XCTestCase {
    func testOnlyWhenChromeIsAudibleOrCameraIsRecording() {
        let quiet = AudioSnapshot()
        let zoomMic = AudioSnapshot(mic: ["us.zoom.xos"])
        let chromeMic = AudioSnapshot(mic: ["com.google.Chrome.helper"])
        let chromeOut = AudioSnapshot(out: ["com.google.Chrome.helper.renderer"])
        let camera = AudioSnapshot(camera: true)

        XCTAssertFalse(ChromeTabPoll.needed(chromeRunning: false, audio: chromeMic))
        XCTAssertFalse(ChromeTabPoll.needed(chromeRunning: true, audio: quiet))
        XCTAssertFalse(ChromeTabPoll.needed(chromeRunning: true, audio: zoomMic))
        XCTAssertTrue(ChromeTabPoll.needed(chromeRunning: true, audio: chromeMic))
        XCTAssertTrue(ChromeTabPoll.needed(chromeRunning: true, audio: chromeOut))
        XCTAssertTrue(ChromeTabPoll.needed(chromeRunning: true, audio: camera))
        XCTAssertGreaterThanOrEqual(ChromeTabPoll.interval, 30)
    }
}

final class CalendarTests: XCTestCase {
    func testPlatforms() {
        let cases: [String: Platform] = [
            "Zoom; https://example.zoom.us/j/12345678901?pwd=x": .zoom,
            "https://zoom.us/my/someone": .zoom,
            "Microsoft Teams Meeting": .teams,
            "https://teams.microsoft.com/l/meetup-join/19%3ameeting": .teams,
            "https://meet.google.com/abc-defg-hij": .meet,
            "https://app.slack.com/huddle/T0/C0": .slack,
            "https://chime.aws/1234567890": .other,   // Amazon Chime is retired: a plain meeting
            "Conference room 5": .other,
            "https://meet.google.com/abc-defg-hij then https://example.zoom.us/j/1": .meet,
        ]
        for (location, want) in cases { XCTAssertEqual(CalendarRules.platform(location: location), want, location) }
    }

    func testFilter() {
        let accept = ["Accept", "Organizer", "Tentative"]
        func ev(_ changes: [String: Any]) -> [String: Any] {
            var base: [String: Any] = ["isAllDay": false, "isCanceled": false, "status": "Busy", "response": "Accept"]
            changes.forEach { base[$0.key] = $0.value }
            return base
        }
        XCTAssertTrue(CalendarRules.isUsable(ev([:]), accept: accept))
        XCTAssertFalse(CalendarRules.isUsable(ev(["isAllDay": true]), accept: accept))
        XCTAssertFalse(CalendarRules.isUsable(ev(["isCanceled": true]), accept: accept))
        for status in ["Free", "OOF", "WorkingElsewhere", "NoData"] {
            XCTAssertFalse(CalendarRules.isUsable(ev(["status": status]), accept: accept), status)
        }
        XCTAssertFalse(CalendarRules.isUsable(ev(["response": "Decline"]), accept: accept))
        XCTAssertFalse(CalendarRules.isUsable(ev(["response": "NoResponseReceived"]), accept: accept))
    }

    func testParseAndSort() throws {
        let text = """
        <wrapper>[{"meetingId":"b","subject":"Later","start":"2026-11-26T12:00:00-08:00","end":"2026-11-26T12:30:00-08:00",
        "location":"https://example.zoom.us/j/1","status":"Busy","response":"Accept","isAllDay":false,"isCanceled":false},
        {"meetingId":"a","subject":"Sooner","start":"2026-11-26T09:00:00-08:00","end":"2026-11-26T09:30:00-08:00",
        "location":"Microsoft Teams Meeting","status":"Tentative","response":"Accept","isAllDay":false,"isCanceled":false}]</wrapper>
        """
        let meetings = CalendarRules.meetings(from: try CalendarRules.eventsJSON(fromToolText: text), accept: ["Accept"])
        XCTAssertEqual(meetings.map(\.title), ["Sooner", "Later"])
        XCTAssertEqual(meetings.map(\.platform), [.teams, .zoom])
    }
}

final class TitleTests: XCTestCase {
    func testBasicRules() {
        XCTAssertEqual(TitleCleaner.basic("[EXTERNAL] Canceled: Weekly Pulse Status").display, "Weekly Pulse Status")
        XCTAssertEqual(TitleCleaner.basic("Scarv <-> Leo").display, "Scarv & Leo")
        XCTAssertEqual(TitleCleaner.basic("Scarv <-> Leo").spoken, "Scarv and Leo")
        XCTAssertEqual(TitleCleaner.basic("   ").display, "Meeting")
    }

    /// A flight from a travel app: an emoji, zero-width spaces round an arrow, and a bullet.
    /// The sign gets only characters its font has (no "?" boxes), and the voice reads it.
    func testSymbolsFoldForTheSignAndTheVoice() {
        let flight = "\u{2708}\u{FE0F} SFO\u{200B}\u{2192}\u{200B}JFK \u{2022} Seat 12A"
        XCTAssertEqual(TitleCleaner.forSign(flight), "SFO-JFK Seat 12A")
        XCTAssertEqual(TitleCleaner.forSpeech(flight), "SFO to JFK, Seat 12A")
        XCTAssertEqual(TitleCleaner.basic(flight), CleanTitle(display: "SFO-JFK Seat 12A", spoken: "SFO to JFK, Seat 12A"))
        // A model that hands the symbols back unchanged is folded too.
        let reply = #"{"display": "\#(flight)", "spoken": "\#(flight)"}"#
        XCTAssertEqual(TitleCleaner.parseModelReply(reply)?.display, "SFO-JFK Seat 12A")
        // Accents are spelled out; marks the font lacks go; emoji alone leave a usable title.
        XCTAssertEqual(TitleCleaner.forSign("Café (Team) #3 ☕️ — Q&A!"), "Cafe Team 3 - Q&A")
        XCTAssertEqual(TitleCleaner.basic("\u{1F382}\u{1F389}").display, "Meeting")
        // A title cached before folding came in is fixed when it's read.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cleaner = TitleCleaner(cacheURL: dir.appendingPathComponent("titles.json"))
        cleaner.store(flight, CleanTitle(display: flight, spoken: flight))
        XCTAssertEqual(cleaner.best(flight), CleanTitle(display: "SFO-JFK Seat 12A", spoken: "SFO to JFK, Seat 12A"))
        for ch in TitleCleaner.forSign(flight + " Café ☕️ — #!") {
            XCTAssertTrue(ch.isLetter || ch.isNumber || ch == " " || TitleCleaner.signMarks.contains(ch), "\(ch)")
            XCTAssertTrue(ch.isASCII)
        }
    }

    func testModelReplyParsing() {
        XCTAssertEqual(TitleCleaner.parseModelReply(#"Sure: {"display": "Budget Review", "spoken": "budget review"}"#),
                       CleanTitle(display: "Budget Review", spoken: "budget review"))
        XCTAssertNil(TitleCleaner.parseModelReply("no json here"))
        XCTAssertEqual(TitleCleaner.parseModelReply(#"{"display": "\#(String(repeating: "x", count: 40))", "spoken": "x"}"#)?.display.count, 24)
    }

    func testCache() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let a = TitleCleaner(cacheURL: url)
        a.store("Long Title", CleanTitle(display: "Short", spoken: "short"))
        XCTAssertEqual(TitleCleaner(cacheURL: url).cached("Long Title")?.display, "Short")
    }
}

final class SignTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func input(call: Platform? = nil, next: Meeting? = nil, focus: FocusState = .off, home: Bool? = true,
                       paused: Bool = false) -> SignInput {
        SignInput(now: now, call: call, callUntil: nil, next: next, nextTitle: next.map { CleanTitle(display: $0.title, spoken: $0.title) },
                  focus: focus, showFocus: true, showNext: true, showTitles: true, soonWindow: 180, nextWindow: 12 * 3600,
                  isHome: home, paused: paused, alternate: false, theme: .fallback)
    }

    private func meeting(in seconds: TimeInterval, _ platform: Platform = .zoom) -> Meeting {
        Meeting(id: "m", start: now.addingTimeInterval(seconds), end: now.addingTimeInterval(seconds + 1800),
                platform: platform, title: "Budget Review")
    }

    func testPriorities() {
        XCTAssertEqual(SignPlanner.plan(input(home: false)).kind, .idle, "away: the theme's idle screen")
        XCTAssertEqual(SignPlanner.plan(input(paused: true)).kind, .off)
        XCTAssertEqual(SignPlanner.plan(input(call: .teams, next: meeting(in: 60))).kind, .onAir)
        XCTAssertEqual(SignPlanner.plan(input(next: meeting(in: 120), focus: FocusState(isOn: true))).kind, .soon)
        XCTAssertEqual(SignPlanner.plan(input(next: meeting(in: 3600), focus: FocusState(isOn: true))).kind, .focus)
        XCTAssertEqual(SignPlanner.plan(input(next: meeting(in: 3600))).kind, .next)
        XCTAssertEqual(SignPlanner.plan(input(next: meeting(in: 20 * 3600))).kind, .idle)
        XCTAssertEqual(SignPlanner.plan(input(home: nil)).kind, .idle)
    }

    func testScreens() {
        let onAir = SignPlanner.plan(input(call: .zoom))
        XCTAssertEqual([onAir.line1, onAir.line2, onAir.icon], ["ON AIR", "ZOOM", "zoom"])
        let soon = SignPlanner.plan(input(next: meeting(in: 150)))
        XCTAssertEqual([soon.line1, soon.line2], ["IN 3 MIN", "BUDGET REVIEW"])
        let dnd = SignPlanner.plan(input(focus: FocusState(isOn: true, name: "Do Not Disturb")))
        XCTAssertEqual([dnd.line1, dnd.line2], ["DO NOT", "DISTURB"])
        let work = SignPlanner.plan(input(focus: FocusState(isOn: true, name: "Work")))
        XCTAssertEqual([work.line1, work.line2], ["FOCUS", "WORK"])
    }

    func testPayload() throws {
        XCTAssertNil(SignPlanner.drawPayload(.off, application: "onair"))
        let payload = try XCTUnwrap(SignPlanner.drawPayload(SignPlanner.plan(input(call: .zoom)), application: "onair"))
        let elements = try XCTUnwrap(payload["elements"] as? [[String: Any]])
        XCTAssertEqual(elements.map { $0["id"] as? String }, ["icon", "line1", "line2"])
        XCTAssertEqual(elements[1]["color"] as? String, "#FF2E2EFF")
        XCTAssertEqual(elements[1]["x"] as? Int, 18)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(payload))
    }

    func testIconsArePNG() {
        for (name, icon) in SignIcons.all {
            let png = icon.png()
            XCTAssertNotNil(png, name)
            XCTAssertEqual(png?.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]), name)
        }
    }

    func testRenderDrawsSomething() {
        let pixels = SignRenderer.render(SignPlanner.plan(input(call: .zoom)), icons: SignIcons.all, phase: 0)
        XCTAssertEqual(pixels.count, 72 * 16)
        XCTAssertGreaterThan(pixels.compactMap { $0 }.count, 100)
    }
}

final class SigV4Tests: XCTestCase {
    func testPathSegmentsAreEncodedTwice() {
        // A model ID with a colon is sent as %3A, and signed as %253A (non-S3 rule).
        let sent = "/model/\(SigV4.encodeSegment("us.anthropic.claude-haiku-4-5-20251001-v1:0"))/converse"
        XCTAssertEqual(sent, "/model/us.anthropic.claude-haiku-4-5-20251001-v1%3A0/converse")
        XCTAssertEqual(SigV4.encodeSegment("v1%3A0"), "v1%253A0")
    }
}

final class TTSLinkTests: XCTestCase {
    func testMediaSourceLink() {
        XCTAssertEqual(HomeAssistantClient.ttsMediaID(engine: "tts.piper", message: "Zoom call in 3 minutes."),
                       "media-source://tts/tts.piper?message=Zoom%20call%20in%203%20minutes.")
    }
}

final class EventKitRulesTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func event(_ title: String = "Sync", reply: CalendarEventInfo.Response? = .accepted, free: Bool = false,
               allDay: Bool = false, location: String = "", notes: String = "") -> CalendarEventInfo {
        CalendarEventInfo(id: title, title: title, start: start, end: start.addingTimeInterval(1800), isAllDay: allDay,
                          isFree: free, myResponse: reply, location: location, notes: notes)
    }

    func testFilters() {
        XCTAssertNotNil(EventKitRules.meeting(from: event()))
        XCTAssertNotNil(EventKitRules.meeting(from: event(reply: nil)))          // your own event
        XCTAssertNotNil(EventKitRules.meeting(from: event(reply: .tentative)))
        XCTAssertNil(EventKitRules.meeting(from: event(reply: .declined)))
        XCTAssertNil(EventKitRules.meeting(from: event(reply: .pending)))
        XCTAssertNil(EventKitRules.meeting(from: event(free: true)))
        XCTAssertNil(EventKitRules.meeting(from: event(allDay: true)))
    }

    func testPlatformFromNotesWhenLocationIsPlain() {
        let m = EventKitRules.meeting(from: event(location: "Room 4", notes: "Join: https://meet.google.com/abc-defg-hij"))
        XCTAssertEqual(m?.platform, .meet)
        let z = EventKitRules.meeting(from: event(location: "https://us02web.zoom.us/j/123",
                                                  notes: "https://teams.microsoft.com/l/x"))
        XCTAssertEqual(z?.platform, .zoom)
    }

    func testMergeKeepsOneCopyAndPrefersKnownApp() {
        let a = Meeting(id: "o1", start: start, end: start.addingTimeInterval(1800), platform: .other, title: "Q4 Budget Review")
        let b = Meeting(id: "ek:1", start: start, end: start.addingTimeInterval(1800), platform: .zoom, title: "Q4 budget review")
        let c = Meeting(id: "ek:2", start: start.addingTimeInterval(3600), end: start.addingTimeInterval(5400), platform: .meet, title: "1:1")
        let merged = EventKitRules.merge([a], [b, c])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.first?.platform, .zoom)
    }
}

final class SmallHelpersTests: XCTestCase {
    func testProfilesFromAWSFiles() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".aws"), withIntermediateDirectories: true)
        try "[default]\nregion=us-east-1\n[profile work]\n[sso-session corp]\n[plugins]\n"
            .write(to: home.appendingPathComponent(".aws/config"), atomically: true, encoding: .utf8)
        try "[lab]\naws_access_key_id=x\n".write(to: home.appendingPathComponent(".aws/credentials"), atomically: true, encoding: .utf8)
        XCTAssertEqual(CLIProfileCredentials.profiles(home: home), ["default", "lab", "work"])
    }

    func testCredentialProcessJSON() {
        let json = #"{"Version":1,"AccessKeyId":"A","SecretAccessKey":"S","SessionToken":"T","Expiration":"2030-01-01T00:00:00Z"}"#
        let c = AWSCredentials.fromProcessJSON(Data(json.utf8))
        XCTAssertEqual(c?.accessKey, "A")
        XCTAssertEqual(c?.sessionToken, "T")
        XCTAssertNil(AWSCredentials.fromProcessJSON(Data("{}".utf8)))
    }

    func testEntityLabelsAndVoiceLink() {
        XCTAssertEqual(HAEntity(id: "person.leo_z", name: "", state: "", deviceClass: "").label, "Leo Z")
        XCTAssertEqual(HAEntity(id: "media_player.office", name: "Office", state: "", deviceClass: "").label, "Office")
        XCTAssertEqual(HomeAssistantClient.ttsMediaID(engine: "tts.piper", message: "Hi there", voice: "en_US-amy-medium"),
                       "media-source://tts/tts.piper?message=Hi%20there&voice=en_US-amy-medium")
    }
}
