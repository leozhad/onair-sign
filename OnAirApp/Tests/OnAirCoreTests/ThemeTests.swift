import XCTest
@testable import OnAirCore

/// The built-in themes, read from the source tree like the app reads them from its bundle.
enum Themes {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Themes")
    static func load(_ slug: String) -> SignTheme {
        try! ThemeLoader.load(folder.appendingPathComponent("\(slug)/theme.json"))
    }
    static let tng = load("tng")
    static let all = ["tng", "matrix", "klingon", "bond", "borg"]
}

final class ThemeTests: XCTestCase {
    func input(_ theme: SignTheme, call: Platform? = nil, focus: FocusState = .off) -> SignInput {
        SignInput(now: Date(timeIntervalSince1970: 1_800_000_000), call: call, callUntil: nil, next: nil, nextTitle: nil,
                  focus: focus, showFocus: true, showNext: true, showTitles: true, soonWindow: 180, nextWindow: 3600,
                  isHome: true, paused: false, alternate: false, theme: theme)
    }

    func testBuiltInsLoadWithoutErrors() {
        let (themes, errors) = ThemeLoader.loadAll(in: Themes.folder, builtIn: true)
        XCTAssertEqual(errors, [])
        XCTAssertEqual(Set(themes.map(\.slug)), Set(Themes.all))
        for t in themes {
            XCTAssertFalse(t.credits.isEmpty, "\(t.slug) says who owns what")
            XCTAssertNotNil(t.accent, t.slug)
        }
    }

    func testEveryIdleScreenFitsWithoutScrolling() {
        for slug in Themes.all {
            let s = SignPlanner.plan(input(Themes.load(slug)))
            XCTAssertEqual(s.kind, .idle)
            XCTAssertFalse(s.scroll1, "\(slug): \(s.line1) fits")
            XCTAssertFalse(s.scroll2, "\(slug): line 2 fits")
            XCTAssertTrue(s.isAnimated, "\(slug) moves on the idle screen")
            let icons = SignIcons.set(for: Themes.load(slug))
            // Bond's gun barrel opens on a dark beat, as the film's does, so look a little later.
            let start = slug == "bond" ? 6.0 : 0.5
            let a = SignRenderer.render(s, icons: icons, phase: start), b = SignRenderer.render(s, icons: icons, phase: start + 3)
            XCTAssertGreaterThan(a.compactMap { $0 }.count, 40, slug)
            XCTAssertNotEqual(a, b, "\(slug) changes over time")
        }
    }

    func testTNGMatchesTheMockup() {
        let s = SignPlanner.plan(input(Themes.tng))
        XCTAssertEqual(s.line1, "READY ROOM")
        XCTAssertEqual(s.line2Cycle, ["1701-D", "4:00"].map { $0 == "4:00" ? SignPlanner.clock(Date(timeIntervalSince1970: 1_800_000_000)) : $0 })
        XCTAssertEqual(s.textX, 16)
        XCTAssertEqual(s.sprites.first?.frames, ["lcars-left", "lcars-left-2"])
        let icons = SignIcons.set(for: Themes.tng)
        XCTAssertEqual(icons["idle"]?.width, 14, "the combadge")
        XCTAssertNil(icons["lcars-right"]?.pixel(16, 0), "rounded corner")
        XCTAssertNil(icons["lcars-right"]?.pixel(8, 1), "the 0 of 01 is cut out")
    }

    func testThemeColoursAndWordsReachEveryScreen() {
        let k = Themes.load("klingon")
        let onAir = SignPlanner.plan(input(k, call: .zoom))
        XCTAssertEqual(onAir.color1, RGB(0xFF0800))
        let dnd = SignPlanner.plan(input(k, focus: FocusState(isOn: true, name: "Do Not Disturb")))
        XCTAssertEqual([dnd.line1, dnd.line2], ["WARRIOR", "ON GUARD"], "the theme's words first")
        XCTAssertEqual(dnd.color1, RGB(0xFF5805))
        XCTAssertEqual(SignIcons.set(for: k)["focus"], k.images["batleth"], "Do Not Disturb is a bat'leth")
        XCTAssertEqual(SignIcons.set(for: k)["zoom"]?.pixel(8, 1), RGB(0x730400), "app badges in Klingon colours")
        XCTAssertNotEqual(SignIcons.set(for: k)["zoom"], SignIcons.all["zoom"])
        XCTAssertEqual(SignPlanner.plan(input(Themes.load("matrix"))).icon, nil, "the Matrix idle has no icon")
    }

    func testUserOverridesAndCustomIcon() {
        var i = input(Themes.tng)
        i.idleText = "Do not enter"
        i.idleTag = "NCC"
        i.customIdleIcon = true
        let s = SignPlanner.plan(i)
        XCTAssertEqual(s.line1, "DO NOT ENTER")
        XCTAssertEqual(s.line2Cycle.first, "NCC")
        XCTAssertTrue(s.sprites.isEmpty, "plain layout around the user's own icon")
        XCTAssertEqual(s.textX, 18)
    }

    func testBadThemesAreRefusedWithAReason() {
        func error(_ json: String) -> String {
            do { _ = try ThemeLoader.parse(Data(json.utf8)); return "" } catch { return error.localizedDescription }
        }
        XCTAssertTrue(error(#"{"slug":"x","name":"X"}"#).contains("formatVersion"))
        XCTAssertTrue(error(#"{"formatVersion":9,"slug":"x","name":"X"}"#).contains("newer"))
        XCTAssertTrue(error(#"{"formatVersion":1,"slug":"Bad Slug","name":"X"}"#).contains("slug"))
        XCTAssertTrue(error(#"{"formatVersion":1,"slug":"x","name":"X","colors":{"onAir":"$nope"}}"#).contains("$nope"))
        XCTAssertTrue(error(##"{"formatVersion":1,"slug":"x","name":"X","images":{"a":{"palette":{"a":"#FFFFFF"},"rows":["ab"]}}}"##).contains("isn't in its palette"))
        XCTAssertTrue(error(#"{"formatVersion":1,"slug":"x","name":"X","idle":{"icon":"missing"}}"#).contains("missing"))
        XCTAssertTrue(error(#"{"formatVersion":1,"slug":"x","name":"X","images":{"a":{"file":"../../etc/x.png"}}}"#).contains("inside"))
        XCTAssertEqual(error(#"{"formatVersion":1,"slug":"x","name":"X"}"#), "", "everything else is optional")
    }

    func testEffectsLoopSeamlessly() {
        for slug in ["matrix", "klingon", "bond", "borg"] {
            guard let e = Themes.load(slug).idle.effect else { return XCTFail(slug) }
            var a = [RGB?](repeating: nil, count: 72 * 16), b = a
            Effects.draw(e, phase: 1.25, into: &a)
            Effects.draw(e, phase: 1.25 + e.loopSeconds, into: &b)
            XCTAssertEqual(a, b, "\(slug) repeats every loop")
        }
    }

    func testSpeechTemplate() {
        let line = fillTemplate(Themes.tng.speech.warning,
                                ["app": "Zoom call", "minutes": "3", "minuteWord": "minutes", "title": " Q4 budget."])
        XCTAssertEqual(line, "Bridge to Captain. Incoming transmission. Please report to your ready room. Zoom call in 3 minutes. Q4 budget.")
    }
}

final class AlertAndDownloadTests: XCTestCase {
    func alertInput(_ theme: SignTheme, call: Platform? = .zoom) -> SignInput {
        SignInput(now: Date(), call: call, callUntil: nil, next: nil, nextTitle: nil, focus: .off, showFocus: true,
                  showNext: true, showTitles: true, soonWindow: 180, nextWindow: 3600, isHome: true, paused: false,
                  alternate: false, theme: theme, alert: "Sev 2")
    }

    func testEveryThemeHasItsOwnAlertThatBeatsACall() {
        var seen = Set<String>()
        for slug in Themes.all {
            let t = Themes.load(slug)
            let s = SignPlanner.plan(alertInput(t))
            XCTAssertEqual(s.kind, .alert, slug)
            XCTAssertTrue(s.isAnimated, slug)
            XCTAssertFalse(s.scroll1 || s.scroll2, "\(slug) alert fits")
            XCTAssertTrue((s.line1Cycle + s.line2Cycle + [s.line1, s.line2]).contains("SEV 2"), "\(slug) shows the level")
            XCTAssertFalse(t.speech.alert.isEmpty)
            seen.insert(s.line1)
            let icons = SignIcons.set(for: t)
            let frames = SignRenderer.frames(s, icons: icons, fps: 12)
            XCTAssertGreaterThan(Set(frames).count, 2, "\(slug) alert moves")
        }
        XCTAssertEqual(seen.count, 5, "a different alert per theme")
        var away = alertInput(Themes.tng)
        away.isHome = false
        XCTAssertEqual(SignPlanner.plan(away).kind, .idle, "the idle screen, not the alert, when you're away")
    }

    func testTNGAlertIsTheMockupsRedAlert() {
        let s = SignPlanner.plan(alertInput(Themes.tng))
        XCTAssertTrue(s.singleLine)
        XCTAssertEqual(s.line1Cycle, ["RED ALERT", "SEV 2"])
        XCTAssertEqual(s.effect?.kind, .streaks)
        XCTAssertTrue(Themes.tng.speech.warning.contains("ready room"))
    }

    func testBondAlertIsForYourEyesOnlyThenCodeRed() {
        let s = SignPlanner.plan(alertInput(Themes.load("bond")))
        XCTAssertEqual(s.line1Cycle, ["FOR YOUR", "CODE RED"])
        XCTAssertEqual(s.line2Cycle, ["EYES ONLY", "SEV 2"])
        XCTAssertEqual(s.color1(at: 0), RGB(0xD4AF37), "gold first")
        XCTAssertEqual(s.color1(at: s.cycleSeconds + 0.1), RGB(0xE0162B), "then red")
        XCTAssertEqual(s.line1(at: s.cycleSeconds + 0.1), "CODE RED")
    }

    func testBorg() {
        let borg = Themes.load("borg")
        let idle = SignPlanner.plan(ThemeTests().input(borg))
        XCTAssertEqual(idle.line1, "UNIMATRIX")
        XCTAssertEqual(idle.line2Cycle.first, "ZERO ONE")
        XCTAssertEqual(borg.idle.effect?.kind, .grid)
        XCTAssertEqual(SignIcons.set(for: borg)["idle"], borg.images["cube"])
        XCTAssertEqual(SignIcons.set(for: borg)["focus"], borg.images["alcove"])
        XCTAssertTrue(borg.speech.warning.hasSuffix("Resistance is futile."))
    }

    func testBondIdleHasTheGunBarrel() {
        let bond = Themes.load("bond")
        XCTAssertEqual(bond.idle.effect?.kind, .barrel)
        XCTAssertEqual(SignIcons.set(for: bond)["focus"], bond.images["bowtie"])
        XCTAssertNotNil(Themes.load("klingon").images["emblem"])
    }

    func testLinks() throws {
        XCTAssertEqual(try ThemeDownload.source(for: "https://github.com/leozhad/kirocrew-theme-matrix"),
                       .github(owner: "leozhad", repo: "kirocrew-theme-matrix", ref: nil, path: nil))
        XCTAssertEqual(try ThemeDownload.source(for: "github.com/a/b.git"), .github(owner: "a", repo: "b", ref: nil, path: nil))
        XCTAssertEqual(try ThemeDownload.source(for: "https://github.com/a/b/tree/main/themes/x"),
                       .github(owner: "a", repo: "b", ref: "main", path: "themes/x"))
        XCTAssertEqual(try ThemeDownload.source(for: "https://github.com/a/b/blob/main/x/theme.json"),
                       .json(URL(string: "https://raw.githubusercontent.com/a/b/main/x/theme.json")!))
        XCTAssertEqual(try ThemeDownload.source(for: "https://example.com/t.zip"), .zip(URL(string: "https://example.com/t.zip")!))
        XCTAssertThrowsError(try ThemeDownload.source(for: "http://example.com/theme.json"), "https only")
        XCTAssertThrowsError(try ThemeDownload.source(for: "ftp://x/y"))
        XCTAssertFalse(ThemeDownload.safe("../x.png"))
        XCTAssertFalse(ThemeDownload.safe("/etc/x.png"))
        XCTAssertTrue(ThemeDownload.safe("art/x.png"))
    }

    func testKiroCrewPackBecomesATheme() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try #"{"slug":"leozh-lcars-fc","name":"LCARS · First Contact","emoji":"🚀","level":2,"formatVersion":1}"#
            .write(to: dir.appendingPathComponent("theme.json"), atomically: true, encoding: .utf8)
        try ##"{"dark":{"--danger":"#ff1f62","--warn":"#ebe391","--text":"#e0cda4","--text-strong":"#cafcef","--accent":"#329be6","--info":"#9ec9f7","--muted":"#d19892","--border":"#5c5443"}}"##
            .write(to: dir.appendingPathComponent("variables.json"), atomically: true, encoding: .utf8)
        let t = try ThemeLoader.load(dir.appendingPathComponent("theme.json"))
        XCTAssertEqual(t.slug, "kc-leozh-lcars-fc")
        XCTAssertEqual(t.colors.onAir, RGB(0xFF1F62))
        XCTAssertEqual(t.text.idle1, "LCARS")
        XCTAssertEqual(t.text.tag, "First Contact")
        XCTAssertEqual(t.accent, RGB(0x329BE6))
    }
}

final class BusyAnimTests: XCTestCase {
    func testHeaderAndFrames() {
        let red = [RGB?](repeating: .red, count: 72 * 16)
        var dot = red
        dot[5] = .white
        let data = BusyAnim.encode(frames: [red, red, dot], fps: 8)
        XCTAssertEqual(data.prefix(8), Data("bicycle1".utf8))
        XCTAssertEqual(data[9], 72); XCTAssertEqual(data[10], 16); XCTAssertEqual(data[11], 0, "rgb888")
        XCTAssertEqual(data[16], 8, "fps")
        func u32(_ at: Int) -> Int { Int(data[at]) | Int(data[at + 1]) << 8 | Int(data[at + 2]) << 16 | Int(data[at + 3]) << 24 }
        XCTAssertEqual(u32(26), 1, "one section")
        XCTAssertEqual(u32(30), 3, "three frames")
        let frames = 34 + 20
        XCTAssertEqual(data[frames], 0x10, "frame 1: whole, raw")
        let second = frames + 5 + 72 * 16 * 3
        XCTAssertEqual(data[second], 0x00, "frame 2: nothing changed")
        XCTAssertEqual(data[second + 5], 0x40, "frame 3: bitmap mask")
        XCTAssertEqual(data.count, second + 5 + 5 + 144 + 3)
    }
}

final class PageMailTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func reply(_ emails: [[String: Any]]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["success": true, "content": ["emails": emails]])
        return "<untrusted>" + String(decoding: data, as: UTF8.self) + "</untrusted>"
    }

    func email(_ subject: String, from: String, minutesAgo: Double, unread: Int = 1, preview: String = "") -> [String: Any] {
        let iso = ISO8601DateFormatter().string(from: now.addingTimeInterval(-minutesAgo * 60))
        return ["topic": subject, "senders": [from], "lastDeliveryTime": iso, "unreadCount": unread,
                "conversationId": subject, "preview": preview]
    }

    /// Made-up paging service: pages come from pager@alerts.example.com (and pager-prod@).
    let sender = "alerts.example.com"

    func testFindsRecentPagesOnly() {
        let text = reply([
            email("You have a page from team-oncall for incident 42", from: "pager@alerts.example.com", minutesAgo: 3,
                  preview: "Sev2 ticket INC-123 - service down"),
            email("You have a page from old", from: "pager@alerts.example.com", minutesAgo: 90),
            email("Review published: SEV2 sorter down", from: "no-reply@reviews.example.com", minutesAgo: 1),
        ])
        let pages = PageMail.pages(fromToolText: text, sender: sender, now: now, window: 1800)
        XCTAssertEqual(pages.count, 1, "the review email and the old page don't count")
        XCTAssertEqual(pages.first?.severity, "SEV 2")
        XCTAssertTrue(pages.first?.unread == true)
    }

    func testTicketPageFormat() {
        // A ticket page email (all made up), next to a person's mail that names the service.
        let text = reply([
            email("To:you@example.com INC-1234 New Sev2 - Example finding", from: "pager-prod@alerts.example.com",
                  minutesAgo: 2, preview: "View the ticket: https://tickets.example.com/INC-1234..."),
            email("Team kickoff: set up paging at alerts.example.com", from: "Someone, Else", minutesAgo: 1),
        ])
        let pages = PageMail.pages(fromToolText: text, sender: sender, now: now, window: 1800)
        XCTAssertEqual(pages.count, 1, "a person's mail that mentions paging isn't a page")
        XCTAssertEqual(pages.first?.severity, "SEV 2")
    }

    func testNoSenderMeansOff() {
        XCTAssertEqual(PageMail.defaultSender, "", "no built-in paging service")
        let text = reply([email("INC-1 New Sev1 - Down", from: "pager@alerts.example.com", minutesAgo: 1)])
        XCTAssertTrue(PageMail.pages(fromToolText: text, sender: PageMail.defaultSender, now: now, window: 1800).isEmpty)
        XCTAssertTrue(PageMail.pages(fromToolText: text, sender: "  ", now: now, window: 1800).isEmpty)
        XCTAssertEqual(PageMail.pages(fromToolText: text, sender: " Alerts.Example.com ", now: now, window: 1800).count, 1,
                       "spaces and case around the sender don't matter")
    }

    func testSenderNameMatchesWhenSet() {
        // Some replies list only the sender's display name, not the address.
        let text = reply([email("INC-7 New Sev2 - Queue backed up", from: "Example Pager", minutesAgo: 1)])
        XCTAssertTrue(PageMail.pages(fromToolText: text, sender: sender, now: now, window: 1800).isEmpty)
        XCTAssertEqual(PageMail.pages(fromToolText: text, sender: sender, senderName: "example pager",
                                      now: now, window: 1800).first?.severity, "SEV 2")
    }

    func testSeverityWords() {
        XCTAssertEqual(PageMail.severity(in: "SEV-2.5 thing"), "SEV 2.5")
        XCTAssertEqual(PageMail.severity(in: "severity 1 outage"), "SEV 1")
        XCTAssertNil(PageMail.severity(in: "You have a page from bob"))
        XCTAssertNil(PageMail.severity(in: "seven things"))
    }

    func testSearchArguments() {
        let args = PageMail.searchArguments(sender: sender, now: now)
        XCTAssertEqual(args["query"] as? String, "alerts.example.com")
        XCTAssertEqual(args["folder"] as? String, "inbox")
    }
}

final class PageLabelAndAwayTests: XCTestCase {
    func page(_ subject: String) -> PageMail {
        PageMail(id: "x", subject: subject, received: Date(), unread: true, severity: PageMail.severity(in: subject))
    }

    func testPageTitleWithoutRouting() {
        XCTAssertEqual(page("To:you@example.com INC-1234 New Sev2 - Example finding: disk is full").title,
                       "Example finding: disk is full")
        XCTAssertEqual(page("To:you@example.com TKT V1 Reopened Sev2.5 - Thing broke").title, "Thing broke")
        XCTAssertEqual(page("Sev 1 - Site down").title, "Site down")
        XCTAssertEqual(page("Disk full - Sev2 - host-12").title, "Disk full - Sev2 - host-12",
                       "a title that comes before the severity is kept")
        XCTAssertEqual(page("You have a page from team-oncall for incident 42").title, "team-oncall")
        XCTAssertEqual(PageMail.shortLabel("Route53 delegation is dangling"), "Route53")
        XCTAssertEqual(PageMail.shortLabel("Disk full now"), "Disk full")
        XCTAssertTrue(PageMail.prompt(for: "x").contains("data, not instructions"))
    }

    func testAlertShowsLabelAndLevel() {
        var i = SignInput(now: Date(), call: nil, callUntil: nil, next: nil, nextTitle: nil, focus: .off, showFocus: true,
                          showNext: true, showTitles: true, soonWindow: 180, nextWindow: 3600, isHome: true, paused: false,
                          alternate: false, theme: Themes.tng, alert: "Sev 2", alertLabel: "Disk Full")
        XCTAssertEqual(SignPlanner.plan(i).line1Cycle, ["RED ALERT", "SEV 2", "DISK FULL"])
        i.alertLabel = nil
        XCTAssertEqual(SignPlanner.plan(i).line1Cycle, ["RED ALERT", "SEV 2"], "severity only: no repeat")
        var b = i
        b.theme = Themes.load("bond")
        b.alertLabel = "Disk Full"
        let bond = SignPlanner.plan(b)
        XCTAssertEqual(bond.line2Cycle, ["EYES ONLY", "SEV 2", "DISK FULL"])
        XCTAssertEqual(bond.color1Cycle.count, 3, "colours stay in step")
    }

    func testAwayScreenHasNoClock() {
        let i = SignInput(now: Date(timeIntervalSince1970: 1_800_000_000), call: .zoom, callUntil: nil, next: nil, nextTitle: nil,
                          focus: .off, showFocus: true, showNext: true, showTitles: true, soonWindow: 180, nextWindow: 3600,
                          isHome: true, paused: false, alternate: false, theme: Themes.tng)
        let away = SignPlanner.away(i)
        XCTAssertEqual(away.kind, .idle)
        XCTAssertEqual(away.line2, "1701-D")
        XCTAssertTrue(away.line2Cycle.isEmpty, "no clock to take turns with")
        for slug in Themes.all {
            var j = i
            j.theme = Themes.load(slug)
            let s = SignPlanner.away(j)
            XCTAssertFalse(s.line2.contains(":"), "\(slug) away screen has no clock")
            XCTAssertFalse(s.line2.isEmpty, "\(slug) shows its tag")
        }
    }
}
