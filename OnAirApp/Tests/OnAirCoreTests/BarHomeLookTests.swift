import XCTest
@testable import OnAirCore

/// Mac-off mode: the theme's idle screen taken apart for On Air Home (BarHomeLook).
final class BarHomeLookTests: XCTestCase {
    private func input(_ theme: SignTheme, now: TimeInterval = 1_800_000_000) -> SignInput {
        SignInput(now: Date(timeIntervalSince1970: now), call: nil, callUntil: nil, next: nil, nextTitle: nil,
                  focus: .off, showFocus: false, showNext: false, showTitles: false, soonWindow: 0, nextWindow: 0,
                  isHome: true, paused: false, alternate: false, theme: theme)
    }

    private func theme(_ json: String) throws -> SignTheme { try ThemeLoader.parse(Data(json.utf8)) }

    private func file(_ look: BarHomeLook, _ name: String) throws -> Data {
        try XCTUnwrap(look.files.first { $0.name == name }?.data, name)
    }

    /// Reads back what BusyAnim.encode writes: raw pixels behind a whole, empty or bitmap mask.
    /// Each pixel comes out as (RGB, alpha); nil RGB is black.
    private func decode(_ data: Data) throws -> (width: Int, height: Int, mode: UInt8, frames: [[(RGB, UInt8)]]) {
        let b = [UInt8](data)
        XCTAssertEqual(Array(b[0..<8]), Array("bicycle1".utf8))
        func u16(_ at: Int) -> Int { Int(b[at]) | Int(b[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        let w = Int(b[9]), h = Int(b[10]), mode = b[11], size = mode == 2 ? 4 : 3
        var at = 34 + u32(18)
        var px = [(RGB, UInt8)](repeating: (RGB(0), 0), count: w * h)
        var frames: [[(RGB, UInt8)]] = []
        for _ in 0..<u32(30) {
            let mask = b[at] >> 4, bits = u16(at + 1), bytes = u16(at + 3)
            at += 5
            var changed = [Bool](repeating: mask == 1, count: w * h)
            if mask == 4 {
                for i in 0..<(w * h) { changed[i] = b[at + i / 8] & (0x80 >> UInt8(i % 8)) != 0 }
                at += (bits + 7) / 8
            }
            var p = at
            for i in 0..<(w * h) where changed[i] {
                px[i] = (RGB(r: b[p + 2], g: b[p + 1], b: b[p]), size == 4 ? b[p + 3] : 255)
                p += size
            }
            XCTAssertEqual(p - at, bytes)
            at += bytes
            frames.append(px)
        }
        XCTAssertEqual(at, b.count)
        return (w, h, mode, frames)
    }

    /// What the bar shows: the background, then each clock glyph where On Air Home puts it.
    private func composite(_ look: BarHomeLook, time: String) throws -> [[RGB]] {
        let bg = try decode(try file(look, "bg.anim"))
        var out = bg.frames.map { $0.map(\.0) }
        guard let clock = look.clock else { return out }
        let text = clock.template.replacingOccurrences(of: "{clock}", with: time)
        for (ch, x) in BarHomeLook.place(text, in: clock) where ch != " " {
            let g = try decode(try file(look, BarHomeLook.glyphFile(ch)))
            XCTAssertEqual(g.mode, 2, "glyphs are bgra8888")
            XCTAssertEqual(g.frames.count, out.count, "glyphs loop with the background")
            for (n, frame) in g.frames.enumerated() {
                for y in 0..<g.height {
                    for gx in 0..<g.width where frame[y * g.width + gx].1 == 255 {
                        let X = x - BarHomeLook.pad + gx, Y = clock.y - BarHomeLook.pad + y
                        if (0..<72).contains(X), (0..<16).contains(Y) { out[n][Y * 72 + X] = frame[y * g.width + gx].0 }
                    }
                }
            }
        }
        return out
    }

    /// The point of it all: background plus glyphs is, pixel for pixel and frame for frame, the
    /// idle screen On Air itself draws at that time, for every built-in theme.
    func testBackgroundPlusGlyphsIsTheRealIdleScreen() throws {
        for slug in Themes.all {
            let t = Themes.load(slug)
            let icons = SignIcons.set(for: t)
            let look = BarHomeLook.build(input(t), icons: icons)
            XCTAssertEqual(look.kind, .anim, slug)
            XCTAssertNotNil(look.clock, slug)
            for time in ["1:11", "9:41", "10:08", "12:59"] {
                let real = SignRenderer.frames(SignPlanner.idle(input(t), clock: time), icons: icons, fps: BarHomeLook.fps)
                    .map { $0.map { $0 ?? RGB(0) } }
                let built = try composite(look, time: time)
                XCTAssertEqual(built.count, real.count, "\(slug) \(time)")
                for n in real.indices where built[n] != real[n] {
                    XCTFail("\(slug) \(time): frame \(n) differs"); break
                }
            }
        }
    }

    func testTheBackgroundHasNoClock() throws {
        // Built at two different times, the files are the same: nothing in them tells the time.
        let a = BarHomeLook.build(input(Themes.tng, now: 1_800_000_000), icons: SignIcons.set(for: Themes.tng))
        let b = BarHomeLook.build(input(Themes.tng, now: 1_800_000_000 + 3 * 3600 + 17 * 60), icons: SignIcons.set(for: Themes.tng))
        XCTAssertEqual(a.key, b.key)
        XCTAssertEqual(a.files, b.files)
        // TNG's clock turn (the second 3 s of 6): line 2's box between the LCARS blocks stays dark.
        let bg = try decode(try file(a, "bg.anim"))
        XCTAssertEqual(bg.frames.count, 48)
        for n in 24..<48 {
            for y in 9..<16 { for x in 24..<53 { XCTAssertEqual(bg.frames[n][y * 72 + x].0, RGB(0), "frame \(n) x \(x) y \(y)") } }
        }
        // The tag's turn still shows the tag.
        XCTAssertTrue((0..<(72 * 16)).contains { i in i % 72 >= 24 && i % 72 < 53 && i / 72 >= 9 && bg.frames[0][i].0 != RGB(0) })
    }

    func testGlyphsAreSmallTransparentLoops() throws {
        let tng = BarHomeLook.build(input(Themes.tng), icons: SignIcons.set(for: Themes.tng))
        let clock = try XCTUnwrap(tng.clock)
        XCTAssertEqual(clock.template, "{clock}")
        XCTAssertEqual(Set(clock.widths.keys), Set("0123456789:"))
        XCTAssertEqual(clock.widths["1"], 3); XCTAssertEqual(clock.widths[":"], 1); XCTAssertEqual(clock.widths["8"], 5)
        XCTAssertEqual(tng.files.map(\.name).filter { !$0.hasSuffix(".png") },
                       ["bg.anim"] + "0123456789:".sorted().map { BarHomeLook.glyphFile($0) })
        XCTAssertEqual(BarHomeLook.glyphFile(":"), "g58.anim")
        let one = try decode(try file(tng, "g49.anim"))
        XCTAssertEqual([one.width, one.height], [5, 9], "3 x 7 and a one-pixel margin")
        XCTAssertTrue(one.frames[0].allSatisfy { $0.1 == 0 }, "clear during the tag's turn")
        let lit = one.frames[30].filter { $0.1 == 255 }
        XCTAssertEqual(lit.count, 10, "the 1's pixels only: TNG has no effect, so no dark edge")
        XCTAssertTrue(lit.allSatisfy { $0.0 == Themes.tng.colors.idle2 })
        // Over the Matrix rain, the glyph carries its own dark edge.
        let matrix = BarHomeLook.build(input(Themes.load("matrix")), icons: [:])
        let edged = try decode(try file(matrix, "g49.anim")).frames.first { $0.contains { $0.1 == 255 } }!
        XCTAssertTrue(edged.contains { $0.1 == 255 && $0.0 == RGB(0) })
        XCTAssertLessThan(try file(tng, "g56.anim").count, 2000)
    }

    /// The same numbers are in test.js, which checks main.js's own sum.
    func testLayoutMath() throws {
        let clock = try XCTUnwrap(BarHomeLook.build(input(Themes.tng), icons: [:]).clock)
        XCTAssertEqual([clock.x, clock.width, clock.y], [24, 29, 9])
        XCTAssertEqual(BarHomeLook.place("10:41", in: clock).map(\.1), [28, 32, 38, 40, 46])
        XCTAssertEqual(BarHomeLook.place("9:41", in: clock).map(\.1), [30, 36, 38, 44])
        let matrix = try XCTUnwrap(BarHomeLook.build(input(Themes.load("matrix")), icons: [:]).clock)
        XCTAssertEqual([matrix.x, matrix.width], [0, 72], "no icon: the whole width")
        XCTAssertEqual(BarHomeLook.place("12:59", in: matrix).first?.1, 24, "(72 - 23) / 2, rounded down")
    }

    func testStateCarriesTheLookAndStaysSmall() throws {
        for slug in Themes.all {
            let look = BarHomeLook.build(input(Themes.load(slug)), icons: [:])
            let meetings = (0..<12).map { n in
                Meeting(id: "\(n)", start: Date(timeIntervalSince1970: 1_800_000_000 + Double(n) * 1800),
                        end: Date(timeIntervalSince1970: 1_800_000_000 + Double(n) * 1800 + 1500), platform: .teams,
                        title: "A rather long meeting title number \(n)")
            }
            let data = BarHome.state(now: Date(timeIntervalSince1970: 1_800_000_000), online: true, meetings: meetings,
                                     title: { $0.title }, theme: slug, soonWindow: 180, nextWindow: 43_200,
                                     look: look.state(dir: "look-b/"))
            XCTAssertLessThan(data.count, 4096, slug)
            XCTAssertTrue(data.allSatisfy { (0x20...0x7E).contains($0) }, "\(slug): plain ASCII")
            let s = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let l = try XCTUnwrap(s["look"] as? [String: Any])
            XCTAssertEqual(l["dir"] as? String, "look-b/")
            XCTAssertEqual(l["kind"] as? String, "anim")
            XCTAssertEqual(l["key"] as? String, look.key)
            XCTAssertEqual(l["h24"] as? Bool, false)
            XCTAssertEqual((l["colors"] as? [String: String])?["onAir"], Themes.load(slug).colors.onAir.busyHex)
            let c = try XCTUnwrap(l["clock"] as? [String: Any])
            XCTAssertEqual(c["tpl"] as? String, "{clock}")
            XCTAssertEqual((c["g"] as? [String: Int])?[":"], 1)
        }
    }

    /// The meeting and flight screens On Air Home draws, as On Air draws them.
    func testMeetingScreensTravelWithTheLook() throws {
        for slug in Themes.all {
            let t = Themes.load(slug), icons = SignIcons.set(for: t)
            let look = BarHomeLook.build(input(t), icons: icons)
            let screens = look.screens
            XCTAssertEqual(Set(screens.keys), ["next", "soon", "now", "flight", "inFlight", "uber", "live"], slug)
            for (name, s) in screens where name != "live" {
                let words = try XCTUnwrap(s["words"] as? [String], "\(slug) \(name)")
                let x = try XCTUnwrap(s["x"] as? Int)
                for w in words + [s["until"] as? String, s["prefix"] as? String].compactMap({ $0 }) {
                    let shown = w.replacingOccurrences(of: "{time}", with: "12:58")
                    XCTAssertTrue(shown.allSatisfy { $0.isASCII && !$0.isLowercase }, "\(slug) \(name): \(w)")
                    XCTAssertLessThanOrEqual(PixelFont.width(of: shown), 72 - x - 2, "\(slug) \(name): \(w)")
                }
                let icon = try XCTUnwrap(s["icon"] as? String)
                if icon != "app" { XCTAssertTrue(look.files.contains { $0.name == icon }, "\(slug) \(name): \(icon) goes up") }
            }
            XCTAssertEqual(screens["next"]?["words"] as? [String], t.text.next.map { $0.uppercased().replacingOccurrences(of: "{TIME}", with: "{time}") })
            XCTAssertEqual(screens["now"]?["words"] as? [String], t.text.meeting.map { $0.uppercased() })
            let uber = try XCTUnwrap(screens["uber"], slug)
            XCTAssertEqual(uber["words"] as? [String], t.text.uber.map { $0.uppercased() })
            XCTAssertEqual(uber["pickup"] as? [String], t.text.uberPickup.map { $0.uppercased().replacingOccurrences(of: "{TIME}", with: "{time}") })
            XCTAssertEqual(uber["home"] as? [String], t.text.uberHome.map { $0.uppercased().replacingOccurrences(of: "{TIME}", with: "{time}") })
            for w in (uber["pickup"] as? [String] ?? []) + (uber["home"] as? [String] ?? []) {
                let shown = w.replacingOccurrences(of: "{time}", with: "12:58")
                XCTAssertTrue(shown.allSatisfy { $0.isASCII && !$0.isLowercase }, "\(slug) uber: \(w)")
            }
            for p in Platform.allCases { XCTAssertEqual(try file(look, "app-\(p.rawValue).png"), icons[p.rawValue]?.png()) }
        }
        func prefix(_ slug: String) -> String? { BarHomeLook.build(input(Themes.load(slug)), icons: [:]).screens["soon"]?["prefix"] as? String }
        XCTAssertEqual(prefix("tng"), "IN")
        XCTAssertEqual(prefix("klingon"), "BATTLE", "BATTLE IN leaves no room for the countdown: its first word")
        XCTAssertEqual(prefix("matrix"), "CALL")
        let plain = BarHomeLook.build(input(.fallback), icons: SignIcons.set(for: .fallback)).screens
        XCTAssertEqual(plain["soon"]?["words"] as? [String], [], "no theme words: the countdown alone")
        XCTAssertEqual(plain["next"]?["icon"] as? String, "app")
        XCTAssertEqual(plain["flight"]?["icon"] as? String, "flight.png")
        XCTAssertEqual(plain["now"]?["until"] as? String, "TIL {time}")
        XCTAssertEqual(plain["uber"]?["icon"] as? String, "app")
        XCTAssertEqual(plain["uber"]?["words"] as? [String], ["UBER RIDE"])
        XCTAssertEqual(plain["uber"]?["pickup"] as? [String], ["PICKUP {time}"])
        XCTAssertEqual(plain["uber"]?["home"] as? [String], ["HOME {time}"])
    }

    /// The live flight screen's words, craft and alert colours travel with the look.
    func testLiveFlightTravelsWithTheLook() throws {
        for slug in Themes.all {
            let t = Themes.load(slug), icons = SignIcons.set(for: t)
            let look = BarHomeLook.build(input(t), icons: icons)
            let live = try XCTUnwrap(look.screens["live"], slug)
            let craft = try XCTUnwrap(icons["craft"])
            XCTAssertEqual(live["craft"] as? String, "craft.png")
            XCTAssertEqual(try file(look, "craft.png"), craft.png(), slug)
            XCTAssertEqual([live["cw"] as? Int, live["ch"] as? Int], [craft.width, craft.height], slug)
            let x = try XCTUnwrap(look.screens["flight"]?["x"] as? Int)
            for (key, list) in [("landed", t.text.landed), ("cancelled", t.text.cancelled), ("diverted", t.text.diverted)] {
                let words = try XCTUnwrap(live[key] as? [String], "\(slug) \(key)")
                XCTAssertEqual(words, list.map { $0.uppercased() }, "\(slug) \(key)")
                // Beside the flight icon, with 3 pixels kept for the stale mark.
                for w in words { XCTAssertLessThanOrEqual(PixelFont.width(of: w), 72 - x - 3 - 2, "\(slug) \(key): \(w)") }
            }
            let colors = try XCTUnwrap(look.state(dir: "look-a/")["colors"] as? [String: String])
            XCTAssertEqual(colors["alert1"], t.alert.color1.busyHex, slug)
            XCTAssertEqual(colors["alert2"], t.alert.color2.busyHex, slug)
        }
        let plain = try XCTUnwrap(BarHomeLook.build(input(.fallback), icons: SignIcons.set(for: .fallback)).screens["live"])
        XCTAssertEqual(plain["landed"] as? [String], ["LANDED"])
        XCTAssertEqual([plain["cw"] as? Int, plain["ch"] as? Int], [9, 5], "the plain airliner")
        let none = try XCTUnwrap(BarHomeLook.build(input(.fallback), icons: [:]).screens["live"])
        XCTAssertEqual(none["craft"] as? String, "", "no craft: the app draws its own")
    }

    func testKeyFollowsTheLook() {
        let tng = BarHomeLook.build(input(Themes.tng), icons: SignIcons.set(for: Themes.tng))
        XCTAssertEqual(tng.key, BarHomeLook.build(input(Themes.tng), icons: SignIcons.set(for: Themes.tng)).key)
        XCTAssertEqual(tng.key.count, 16)
        var tagged = input(Themes.tng)
        tagged.idleTag = "NCC-74656"
        XCTAssertNotEqual(tng.key, BarHomeLook.build(tagged, icons: SignIcons.set(for: Themes.tng)).key)
        XCTAssertNotEqual(tng.key, BarHomeLook.build(input(Themes.load("borg")), icons: [:]).key)
    }

    func testWordsAroundTheClockComeAsGlyphsToo() throws {
        let t = try theme(#"{"formatVersion":1,"slug":"up","name":"Up","text":{"idle2":["{tag}","Up {clock}"],"tag":"Hi"},"idle":{"icon":null}}"#)
        let look = BarHomeLook.build(input(t), icons: [:])
        let clock = try XCTUnwrap(look.clock)
        XCTAssertEqual(clock.template, "UP {clock}")
        XCTAssertEqual(clock.widths[" "], 2)
        XCTAssertNotNil(look.files.first { $0.name == BarHomeLook.glyphFile("U") })
        XCTAssertNil(look.files.first { $0.name == BarHomeLook.glyphFile(" ") }, "a space has no pixels")
        let real = SignRenderer.frames(SignPlanner.idle(input(t), clock: "10:08"), icons: [:], fps: BarHomeLook.fps)
        XCTAssertEqual(try composite(look, time: "10:08"), real.map { $0.map { $0 ?? RGB(0) } })
    }

    func testLayoutsWithoutALiveClockKeepTheThemeWithoutIt() throws {
        // Two different clock turns, or a tag long enough to scroll line 2: the idle screen as
        // On Air leaves it when the Mac sleeps (no clock), never a wrong one.
        for json in [#"{"formatVersion":1,"slug":"two","name":"Two","text":{"idle2":["{clock}","At {clock}"]},"idle":{"icon":null}}"#,
                     #"{"formatVersion":1,"slug":"long","name":"Long","text":{"idle2":["{tag}","{clock}"],"tag":"A tag far too long to fit"},"idle":{"icon":null}}"#] {
            let t = try theme(json)
            let look = BarHomeLook.build(input(t), icons: [:])
            XCTAssertNil(look.clock, t.slug)
            XCTAssertEqual(look.files.map(\.name), ["bg.anim"])
            let away = SignRenderer.frames(SignPlanner.away(input(t)), icons: [:], fps: BarHomeLook.fps)
            XCTAssertEqual(try decode(try file(look, "bg.anim")).frames.map { $0.map(\.0) }, away.map { $0.map { $0 ?? RGB(0) } })
            XCTAssertNil(look.state(dir: "look-a/")["clock"])
        }
    }

    func testAStillIdleScreenComesAsElements() throws {
        let t = try theme(##"{"formatVersion":1,"slug":"still","name":"Still","text":{"idle1":"Caf\u00e9","idle2":["{clock}"]},"images":{"dot":{"rows":["#"],"palette":{"#":"#FF0000"}}},"idle":{"icon":"dot"}}"##)
        let icons = SignIcons.set(for: t)
        let look = BarHomeLook.build(input(t), icons: icons)
        XCTAssertEqual(look.kind, .elements)
        XCTAssertNil(look.clock)
        XCTAssertEqual(look.files.map(\.name).first, "idle.png")
        XCTAssertEqual(look.files.map(\.name).dropFirst(), Platform.allCases.map { "app-\($0.rawValue).png" } + ["flight.png", "craft.png"],
                       "and the meeting and flight screens' badges and craft")
        let state = look.state(dir: "look-a/")
        let elements = try XCTUnwrap(state["elements"] as? [[String: Any]])
        XCTAssertEqual(elements.map { $0["id"] as? String }, ["icon", "line1", "line2"])
        XCTAssertEqual(elements[0]["path"] as? String, "look-a/idle.png")
        XCTAssertEqual(elements[1]["text"] as? String, "CAFE")
        XCTAssertEqual(elements[2]["text"] as? String, "{clock}")
        XCTAssertNil(elements[2]["scroll_rate"])
        XCTAssertEqual(elements[2]["color"] as? String, t.colors.idle2.busyHex)
    }

    func testTransparentEncoding() throws {
        var frame = [RGB?](repeating: nil, count: 4)
        frame[1] = .red
        frame[2] = RGB(0)
        let data = BusyAnim.encode(frames: [frame, frame], width: 2, height: 2, fps: 8, transparent: true)
        XCTAssertEqual(data[11], 2, "bgra8888")
        let back = try decode(data)
        XCTAssertEqual(back.frames[0].map(\.1), [0, 255, 255, 0])
        XCTAssertEqual(back.frames[0][1].0, .red)
        XCTAssertEqual(back.frames[0][2].0, RGB(0), "opaque black")
        XCTAssertEqual(Array(data[(34 + 20 + 5)..<(34 + 20 + 9)]), [0, 0, 0, 0])
        XCTAssertEqual(Array(data[(34 + 20 + 9)..<(34 + 20 + 13)]), [0x2E, 0x2E, 0xFF, 255], "blue, green, red, alpha")
    }
}

/// BarApp/look-tng.json, which test.js feeds the bar app, is BarHomeLook's own output for TNG.
final class BarHomeLookFixtureTests: XCTestCase {
    func testBarAppFixtureIsCurrent() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("BarApp/look-tng.json")
        let input = SignInput(now: Date(timeIntervalSince1970: 1_800_000_000), call: nil, callUntil: nil, next: nil,
                              nextTitle: nil, focus: .off, showFocus: false, showNext: false, showTitles: false,
                              soonWindow: 0, nextWindow: 0, isHome: true, paused: false, alternate: false, theme: Themes.tng)
        var state = BarHomeLook.build(input, icons: SignIcons.set(for: Themes.tng)).state(dir: "look-a/")
        state["key"] = "tng-fixture"
        var data = try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
        data.append(0x0A)
        if ProcessInfo.processInfo.environment["ONAIR_WRITE_FIXTURES"] != nil { try data.write(to: url) }
        XCTAssertEqual(try Data(contentsOf: url), data, "refresh it: ONAIR_WRITE_FIXTURES=1 swift test --filter BarHomeLookFixtureTests")
        let js = try String(contentsOf: url.deletingLastPathComponent()
            .appendingPathComponent("\(BarHome.appID)/scripts/main.js"), encoding: .utf8)
        XCTAssertTrue(js.contains("var GLYPH_PAD = \(BarHomeLook.pad);"), "main.js places glyphs with the same margin")
        XCTAssertTrue(js.contains("\"g\" + s.charCodeAt(i) + \".anim\""), "and the same file names")
    }
}
