import XCTest
@testable import OnAirCore

/// The tour (Take the Tour… in the menu): its script, steps, timing and sounds. No network.
final class TourTests: XCTestCase {
    private let houseLine = TourScript.houseLine(warningTemplate: Themes.tng.speech.warning)

    // MARK: Narration

    func testForMeSpeaksToYouAndNamesNobody() {
        let lines = TourScript.lines(for: .me, houseLine: houseLine)
        XCTAssertEqual(lines.count, TourScript.entries.count)
        XCTAssertTrue(lines[0].text.hasPrefix("Welcome. This is your On Air display"), lines[0].text)
        XCTAssertTrue(lines[1].text.contains("When you're free, it shows the time"), lines[1].text)
        for line in lines {
            XCTAssertFalse(line.text.contains("{"), "unfilled placeholder: \(line.text)")
            XCTAssertFalse(line.text.contains(TourAudience.unnamedOwner), line.text)
        }
    }

    func testForAGuestFillsInBothNames() {
        let lines = TourScript.lines(for: .guest(name: "Sam", owner: "Alex"), houseLine: houseLine)
        XCTAssertEqual(lines[0].text, "Welcome, Sam. This is the On Air display, outside Alex's office. Beginning a tour of its functions. Please watch the display.")
        XCTAssertTrue(lines[1].text.contains("When Alex is free"), lines[1].text)
        XCTAssertEqual(lines.last?.text, "Tour complete. Thank you, Sam. Returning to normal operation. Energizing.")
        XCTAssertTrue(lines.allSatisfy { !$0.text.contains("{") })
        XCTAssertTrue(lines.contains { $0.text.contains("Alex") } && lines.contains { $0.text.contains("Sam") })
    }

    func testAGuestWithoutANameIsWelcomedPlainly() {
        let lines = TourScript.lines(for: .guest(name: "  ", owner: ""), houseLine: nil)
        XCTAssertTrue(lines[0].text.hasPrefix("Welcome. This is the On Air display, outside your host's office."), lines[0].text)
        XCTAssertEqual(lines.last?.text, "Tour complete. Thank you. Returning to normal operation. Energizing.")
    }

    func testNamesAreCleanedAndTheOwnerDefaultsToAFirstName() {
        XCTAssertEqual(TourAudience.firstName(of: "Sam Q. Rivera"), "Sam")
        XCTAssertEqual(TourAudience.firstName(of: ""), "")
        XCTAssertEqual(TourAudience.clean("  {Sam}\n  Rivera "), "Sam Rivera")
        XCTAssertEqual(TourAudience.clean(String(repeating: "x", count: 99)).count, TourAudience.maxName)
        let lines = TourScript.lines(for: .guest(name: "{owner}", owner: "Alex"), houseLine: nil)
        XCTAssertTrue(lines[0].text.hasPrefix("Welcome, owner. "), "a name can't become a placeholder: \(lines[0].text)")
    }

    /// Every capitalized word mid-sentence is one of the show's or the product's own words, so
    /// no person's name is written into the script. Both versions, unfilled.
    func testTheScriptHoldsNoNames() {
        let allowed: Set<String> = ["On", "Air", "Next", "Generation", "Matrix", "Klingon", "Empire", "James", "Bond",
                                    "Borg", "Five", "System", "Agents", "Battle", "Today", "Code", "This", "Your",
                                    "Green", "Theme", "Then", "Resistance", "We", "Each", "In", "The", "Listen",
                                    "Please", "Beginning", "Tour", "Returning", "Energizing", "Thank", "When", "Three",
                                    "If", "Welcome", "You", "Visitors", "A", "Here", "While", "FlightAware", "Home",
                                    "Assistant", "And", "Los", "Angeles", "Uber", "Guest", "Page"]
        for e in TourScript.entries {
            for text in [e.me, e.guest, e.meWithoutHouse, e.guestWithoutHouse] {
                let words = text.split(whereSeparator: { " ,.'".contains($0) }).map(String.init)
                for word in words where word.first?.isUppercase == true {
                    XCTAssertTrue(allowed.contains(word), "\(e.label): \"\(word)\" in \(text)")
                }
            }
            XCTAssertFalse(e.me.contains("{guest}") || e.me.contains("{owner}"), "the For me version names nobody: \(e.me)")
        }
    }

    func testTheTourKeepsItsSetPieces() {
        let lines = TourScript.lines(for: .me, houseLine: houseLine)
        XCTAssertTrue(lines.contains { $0.text.contains("This display has been assimilated. Resistance is futile.") })
        XCTAssertTrue(lines.last?.text.hasSuffix("Returning to normal operation. Energizing.") == true)
        XCTAssertEqual(lines.compactMap(\.effect), [.redAlert, .matrix, .klingon, .bond, .borg])
        XCTAssertEqual(Set(lines.map(\.theme)), Set(TourScript.themes))
        XCTAssertEqual(lines.filter(\.intro).map(\.theme), TourScript.themes, "one intro line per theme, in order")
    }

    // MARK: Flights

    private func line(_ label: String, _ lines: [TourLine]) throws -> TourLine {
        try XCTUnwrap(lines.first { $0.label == label }, label)
    }

    func testTheFlightLinesForMe() throws {
        let lines = TourScript.lines(for: .me, houseLine: houseLine)
        let next = try line("Next flight", lines), live = try line("In flight", lines), bond = try line("Bond jet", lines)
        XCTAssertEqual(next.text, "When a flight is in your calendar, the display recognises it, and shows the departure in the theme's style. Here, a shuttlecraft. A flight is never announced as a call.")
        XCTAssertEqual(live.text, "While you're travelling, the display follows your flight live, from FlightAware through Home Assistant. The shuttle crosses the route, with altitude, speed, aircraft, miles to go, and landing time.")
        XCTAssertEqual(bond.text, "And when you travel, the Bond theme sends a private jet.")
        XCTAssertEqual(try line("Away", lines).text, "When you leave home with no flight to follow, the display rests on a quiet screen until you return.")
        XCTAssertEqual([next.scene, live.scene, bond.scene], [.flight, .inFlight, .inFlight])
        XCTAssertEqual([next.theme, live.theme, bond.theme], ["tng", "tng", "bond"])
        XCTAssertTrue([next, live, bond].allSatisfy { $0.effect == nil && !$0.intro && $0.house == nil && !$0.chime })
        XCTAssertGreaterThanOrEqual(bond.minSeconds, 6, "long enough to see the jet move")
    }

    func testTheFlightLinesForAGuestNameTheOwner() throws {
        let lines = TourScript.lines(for: .guest(name: "Sam", owner: "Alex"), houseLine: nil)
        XCTAssertEqual(try line("Next flight", lines).text, "When a flight is in Alex's calendar, the display recognises it, and shows the departure in the theme's style. Here, a shuttlecraft. A flight is never announced as a call.")
        XCTAssertEqual(try line("In flight", lines).text, "While Alex is travelling, the display follows the flight live, from FlightAware through Home Assistant. The shuttle crosses the route, with altitude, speed, aircraft, miles to go, and landing time.")
        XCTAssertEqual(try line("Bond jet", lines).text, "And when Alex travels, the Bond theme sends a private jet.")
        XCTAssertEqual(try line("Away", lines).text, "When Alex leaves home with no flight to follow, the display rests on a quiet screen until Alex returns.")
        let unnamed = TourScript.lines(for: .guest(name: "", owner: ""), houseLine: nil)
        XCTAssertTrue(try line("In flight", unnamed).text.hasPrefix("While your host is travelling"))
        XCTAssertTrue(try line("Bond jet", unnamed).text.contains("when your host travels"))
        for e in TourScript.entries where [.flight, .inFlight, .ride].contains(e.scene) {
            XCTAssertTrue(e.guest.contains("{owner}") && !e.guest.contains("{guest}"), "the guest hears of the owner: \(e.guest)")
            XCTAssertFalse(e.me.contains("{"), e.me)
        }
    }

    /// The flight comes after the meeting screens, the live flight right after it, then the ride
    /// home, Bond's jet after Bond's alert, and the away screen still near the end.
    func testTheStepList() {
        let steps = TourScript.steps(TourScript.lines(for: .me, houseLine: houseLine))
        XCTAssertEqual(steps.map(\.label), [
            "Welcome", "Standby", "Next meeting", "Warning", TourScript.houseLabel, "On air", "Next flight", "In flight",
            "Ride home", "Do not disturb", "Guest room", "Red alert", "Themes", "The Matrix", "Matrix alert", "Klingon", "Klingon alert",
            "James Bond", "Bond alert", "Bond jet", "Borg", "Borg alert", "Away", "Complete", TourScript.energizeLabel,
        ])
        XCTAssertEqual(TourScript.steps(TourScript.lines(for: .me, houseLine: nil)).count, steps.count - 1)
    }

    func testTheNextFlightScreen() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), tng = Themes.tng
        let first = TourScreens.screen(.flight, tng, now: now), second = TourScreens.screen(.flight, tng, now: now, alternate: true)
        XCTAssertEqual(first.icon, "flight")
        XCTAssertEqual([first.line1, first.line2], ["SHUTTLE", "SEA-LAX"])
        XCTAssertTrue(second.line1.hasPrefix("DEP "), second.line1)
        XCTAssertEqual(second.line2, "ZZ 123")
        XCTAssertEqual(TourScreens.clip(.flight, theme: tng, now: now).frames.count, 2 * Int(TourScreens.turnSeconds) * 8)
        XCTAssertNotEqual(TourScreens.screen(.next, tng, now: now).icon, "flight", "the meeting keeps its own screen")
    }

    func testTheLiveFlightClip() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for slug in ["tng", "bond"] {
            let theme = Themes.load(slug), icons = SignIcons.set(for: theme)
            let clip = TourScreens.clip(.inFlight, theme: theme, now: now)
            let stats = LiveFlightScreen.stats(TourScreens.liveFlight(percent: 50, now: now), theme: theme)
            XCTAssertEqual(stats.count, 6, "\(slug): the words, altitude, speed, plane, miles to go, landing")
            XCTAssertEqual(stats.first?.text, Themes.load(slug).text.inFlight.first?.uppercased())
            let turn = Int(TourScreens.flightStatSeconds) * clip.fps
            XCTAssertEqual(clip.frames.count, stats.count * turn, "\(slug): every stat once a loop")
            XCTAssertTrue(clip.loops)
            XCTAssertEqual(clip.frames[0], LiveFlightScreen.render(TourScreens.liveFlight(percent: 25, now: now), theme: theme,
                                                                   icons: icons, phase: 0, statSeconds: TourScreens.flightStatSeconds))
            // The craft flies on: less of the route is left to fly (dotted) by the end of the loop.
            func ahead(_ frame: [RGB?]) -> Int {
                (0..<72).filter { frame[LiveFlightScreen.trackY * 72 + $0] == theme.colors.title.scaled(0.5) }.count
            }
            XCTAssertGreaterThan(ahead(clip.frames[0]), ahead(clip.frames.last!) + 3, slug)
            // Line 2 changes with each turn, and holds still inside one.
            let line2 = { (n: Int) in Array(clip.frames[n][(9 * 72)...]) }
            XCTAssertNotEqual(line2(0), line2(turn))
            XCTAssertEqual(line2(turn * 4), line2(turn * 5 - 1), "\(slug): miles to go holds still while it shows")
            XCTAssertTrue(clip.frames.allSatisfy { $0.count == 72 * 16 })
        }
        let lands = TourScreens.liveFlight(percent: 50, now: now)
        XCTAssertEqual([lands.from, lands.to, lands.aircraft], ["SEA", "LAX", "737-800"])
        XCTAssertEqual(lands.milesToGo, 477)
        XCTAssertEqual(try XCTUnwrap(lands.lands).timeIntervalSince(now), 3900, accuracy: 300)
    }

    // MARK: The ride home

    func testTheRideHomeLines() throws {
        let lines = TourScript.lines(for: .me, houseLine: houseLine)
        let ride = try line("Ride home", lines)
        XCTAssertEqual(ride.text, "When your flight lands in Los Angeles, the display follows your Uber ride home in the theme's style. The driver, car, and plate, the pickup time, when you'll be home, and how far the car is from home.")
        XCTAssertEqual([ride.scene], [.ride])
        XCTAssertEqual(ride.theme, "tng")
        XCTAssertTrue(ride.effect == nil && !ride.intro && ride.house == nil && !ride.chime)
        let n = try XCTUnwrap(lines.firstIndex { $0.label == "Ride home" })
        XCTAssertEqual(lines[n - 1].label, "In flight", "the ride follows the flight it lands")
        XCTAssertTrue(TourScript.flight.route?.hasSuffix("-LAX") == true, "the tour's flight lands where the ride starts")
        let guest = try line("Ride home", TourScript.lines(for: .guest(name: "Sam", owner: "Alex"), houseLine: nil))
        XCTAssertEqual(guest.text, "When Alex's flight lands in Los Angeles, the display follows the Uber ride home in the theme's style. The driver, car, and plate, the pickup time, when Alex will be home, and how far the car is from home.")
        let unnamed = TourScript.lines(for: .guest(name: "", owner: ""), houseLine: nil)
        XCTAssertTrue(try line("Ride home", unnamed).text.hasPrefix("When your host's flight lands"))
        // The line holds the screen for one whole loop, so every turn shows once.
        let clip = TourScreens.clip(.ride, theme: Themes.tng, now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(ride.minSeconds, Double(clip.frames.count) / Double(clip.fps), accuracy: 1e-9)
    }

    func testTheRideClip() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let ride = TourScreens.ride(now: now)
        XCTAssertEqual(try XCTUnwrap(ride.arrival).timeIntervalSince(now), 1800, accuracy: 300)
        for slug in Themes.all {
            let theme = Themes.load(slug), icons = SignIcons.set(for: theme)
            let stats = UberRideScreen.stats(ride, theme: theme)
            let themeWords = theme.text.uber.map { $0.uppercased() }
            let pickupWord = theme.text.uberPickup.first!.uppercased().replacingOccurrences(of: "{TIME}", with: "4 MIN")
            let homeWord = theme.text.uberHome.first!.uppercased().replacingOccurrences(of: "{TIME}", with: SignPlanner.clock(ride.arrival!))
            XCTAssertEqual(stats.map(\.text), themeWords + ["DRIVER SAM", "PRIUS ZZ12", pickupWord,
                                               homeWord, "CAR 14 MI TO HOME"],
                           "\(slug): the theme's word, the driver, car and plate, pickup, arrival home and distance")
            XCTAssertEqual(stats.map(\.color), Array(repeating: theme.colors.next, count: themeWords.count) + [theme.colors.title, theme.colors.title,
                                                theme.colors.soon, theme.colors.title, theme.colors.title], slug)
            let clip = TourScreens.clip(.ride, theme: theme, now: now)
            let turn = Int(TourScreens.rideStatSeconds) * clip.fps
            XCTAssertEqual(clip.fps, 8)
            XCTAssertEqual(clip.frames.count, stats.count * turn, "\(slug): every turn once a loop")
            XCTAssertTrue(clip.loops)
            XCTAssertTrue(clip.frames.allSatisfy { $0.count == 72 * 16 })
            XCTAssertEqual(clip.frames[0], UberRideScreen.render(ride, theme: theme, icons: icons, phase: 0,
                                                                 statSeconds: TourScreens.rideStatSeconds))
            let line2 = { (n: Int) in Array(clip.frames[n][(9 * 72)...]) }
            XCTAssertEqual(Set((0..<stats.count).map { line2($0 * turn) }).count, stats.count, "\(slug): a new turn each 3 s")
            XCTAssertNotEqual(clip.frames[0], TourScreens.clip(.idle, theme: theme, now: now).frames[0], "\(slug): not the idle screen")
        }
        // Only the pickup and the distance are wider than line 2, and each scrolls fully into view
        // within its turn (SignRenderer holds 1.2 s, then scrolls 18 px a second).
        let wide = UberRideScreen.stats(ride, theme: Themes.tng).filter { PixelFont.width(of: $0.text) > 54 }.map(\.text)
        XCTAssertEqual(wide, ["TRANSPORT 4 MIN", "CAR 14 MI TO HOME"])
        for text in wide {
            XCTAssertLessThanOrEqual(1.2 + Double(PixelFont.width(of: text) - 54) / 18, TourScreens.rideStatSeconds, text)
        }
        XCTAssertTrue(UberRideScreen.stats(ride, theme: Themes.tng).allSatisfy { $0.text.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) } })
    }

    func testTheHouseLineIsTheThemesOwnWarning() {
        XCTAssertEqual(houseLine, "Bridge to Captain. Incoming transmission. Please report to your ready room. Zoom call in 3 minutes. Team sync.")
        XCTAssertEqual(TourScript.houseLine(warningTemplate: "{app} in {minutes} {minuteWord}.{title}"), "Zoom call in 3 minutes. Team sync.")
    }

    // MARK: Steps and timing

    func testStepsAreTheLinesTheHouseSpeakersAndTheBeamOut() {
        let lines = TourScript.lines(for: .me, houseLine: houseLine)
        let steps = TourScript.steps(lines)
        XCTAssertEqual(steps.count, lines.count + 2)
        XCTAssertEqual(steps.map(\.id), Array(0..<steps.count))
        let warning = lines.firstIndex { $0.label == "Warning" }!
        XCTAssertEqual(steps[warning].kind, .line(warning))
        XCTAssertEqual(steps[warning + 1].kind, .house(warning))
        XCTAssertEqual(steps[warning + 1].label, TourScript.houseLabel)
        XCTAssertEqual(steps[warning + 1].caption, houseLine)
        XCTAssertEqual(steps.last?.kind, .energize)
        XCTAssertEqual(steps.last?.label, TourScript.energizeLabel)
        XCTAssertTrue(lines[warning].text.hasSuffix("Listen."))
    }

    func testWithoutHouseSpeakersTheWarningStandsAlone() {
        let lines = TourScript.lines(for: .guest(name: "Sam", owner: "Alex"), houseLine: nil)
        XCTAssertTrue(lines.allSatisfy { $0.house == nil })
        XCTAssertEqual(TourScript.steps(lines).count, lines.count + 1)
        XCTAssertFalse(lines.contains { $0.text.contains("Listen") || $0.text.contains("house") })
    }

    /// The whole tour, flights included, stays under about four minutes with the built-in sounds and
    /// the narration a little slower than Piper's measured 2.9 words a second, for you and a guest.
    func testTheWholeTourStaysUnderThreeAndAHalfMinutes() {
        let kit = TourSoundKit.builtIn, pace = 2.6
        func spoken(_ text: String) -> Double { Double(text.split(separator: " ").count) / pace }
        for audience in [TourAudience.me, .guest(name: "Samantha", owner: "Alexandra")] {
            let lines = TourScript.lines(for: audience, houseLine: houseLine)
            let warning = lines.firstIndex { $0.house != nil }!
            let total = TourScript.runTime(lines: lines, soundSeconds: lines.map { kit.seconds(for: $0, voiceSeconds: spoken($0.text)) },
                                           houseSeconds: [warning: spoken(houseLine)], beamSeconds: kit.beamSeconds)
            XCTAssertLessThan(total, 220, "\(audience): \(total) s")
            XCTAssertGreaterThan(total, 170, "\(audience): \(total) s, more than the tour before flights")
        }
    }

    func testRunTime() {
        let lines = [TourLine(label: "A", scene: .idle, theme: "tng", text: "a"),
                     TourLine(label: "B", scene: .idle, theme: "tng", text: "b", minSeconds: 10),
                     TourLine(label: "C", scene: .soon, theme: "tng", text: "c", house: "h")]
        // Holds: 2 + 0.7, max(10, 1.7), 3 + 0.7; plus 0.25 a line; the house line and its lead-in; the beam-out.
        let expected = 2.7 + 10 + 3.7 + 3 * 0.25 + (4 + TourScript.houseLeadIn) + TourAudio.beamSeconds + 0.4
        XCTAssertEqual(TourScript.runTime(lines: lines, soundSeconds: [2, 1, 3], houseSeconds: [2: 4]), expected, accuracy: 1e-9)
        XCTAssertEqual(TourScript.runTime(lines: lines, soundSeconds: [2, 1, 3], houseSeconds: [2: 4], beamSeconds: 5.5),
                       expected - TourAudio.beamSeconds + 5.5, accuracy: 1e-9)
        XCTAssertEqual(TourScript.runTime(lines: [], soundSeconds: [], houseSeconds: [:]), TourAudio.beamSeconds + 0.4)
    }

    // MARK: Sounds

    func testEffectLengthsMatchTheirSounds() {
        for effect in TourEffect.allCases {
            XCTAssertEqual(Double(effect.samples.count) / BarSound.sampleRate, effect.seconds, accuracy: 0.01, "\(effect)")
            XCTAssertLessThanOrEqual(effect.samples.map(abs).max() ?? 0, 4, "\(effect) stays in range before mixing")
        }
        XCTAssertEqual(BarSound.seconds(TourAudio.chime()), TourAudio.chimeSeconds, accuracy: 0.001)
        XCTAssertEqual(BarSound.seconds(TourAudio.shimmer()), TourAudio.beamSeconds, accuracy: 0.001)
    }

    func testMixingLengths() {
        let voice = TourAudio.pcm([Double](repeating: 0.1, count: 44_100))   // 1 s
        let kit = TourSoundKit.builtIn
        for effect in TourEffect.allCases {
            let mixed = TourAudio.withEffect(effect, voice: voice)
            XCTAssertEqual(mixed.count % 2, 0)
            XCTAssertEqual(BarSound.seconds(mixed), effect.seconds + 1 - 0.2, accuracy: 0.001, "\(effect)")
            let line = TourLine(label: "", scene: .alert, theme: effect.themeSlug, text: "", effect: effect)
            XCTAssertEqual(kit.seconds(for: line, voiceSeconds: 1), BarSound.seconds(kit.sound(for: line, voice: voice)), accuracy: 0.001)
        }
        XCTAssertEqual(BarSound.seconds(TourAudio.withEffect(.bond, voice: Data())), TourEffect.bond.seconds, accuracy: 0.001)
        let chimed = TourLine(label: "", scene: .idle, theme: "tng", text: "", chime: true, intro: true)
        XCTAssertEqual(kit.sound(for: chimed, voice: voice).count, TourAudio.chime().count + voice.count, "no intro: today's chime")
        XCTAssertEqual(kit.seconds(for: chimed, voiceSeconds: 1), 1 + TourAudio.chimeSeconds, accuracy: 0.001)
    }

    func testPolishKeepsTheLengthAndEvensTheLoudness() throws {
        let quiet = (0..<44_100).map { 0.02 * sin(2 * .pi * 440 * Double($0) / 44_100) }
        let loud = quiet.map { $0 * 30 }
        let a = TourAudio.polish(TourAudio.pcm(quiet)), b = TourAudio.polish(TourAudio.pcm(loud))
        XCTAssertEqual(a.count, quiet.count * 2)
        XCTAssertEqual(b.count, loud.count * 2)
        let la = try XCTUnwrap(TourAudio.loudness(TourAudio.samples(from: a)))
        let lb = try XCTUnwrap(TourAudio.loudness(TourAudio.samples(from: b)))
        XCTAssertEqual(la, TourAudio.targetLoudness, accuracy: 1.5)
        XCTAssertEqual(lb, TourAudio.targetLoudness, accuracy: 1.5)
        XCTAssertLessThanOrEqual(TourAudio.samples(from: b).map(abs).max() ?? 1, TourAudio.peakCeiling + 0.001)
        XCTAssertEqual(TourAudio.polish(TourAudio.pcm([Double](repeating: 0, count: 1000))).count, 2000, "silence stays")
    }

    /// Words that take turns on the sign take them in the tour too, 3 s each; other screens loop as before.
    func testScreensTakeTheirTurns() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), tng = Themes.tng
        let first = TourScreens.screen(.next, tng, now: now), second = TourScreens.screen(.next, tng, now: now, alternate: true)
        XCTAssertEqual(first.line1, "BRIEFING")
        XCTAssertTrue(second.line1.hasPrefix("NEXT "), second.line1)
        let clip = TourScreens.clip(.next, theme: tng, now: now)
        let turn = Int(TourScreens.turnSeconds) * clip.fps
        XCTAssertEqual(clip.frames.count, 2 * turn)
        let icons = SignIcons.set(for: tng)
        XCTAssertEqual(clip.frame(at: 0), SignRenderer.render(first, icons: icons, phase: 0))
        XCTAssertEqual(clip.frame(at: TourScreens.turnSeconds), SignRenderer.render(second, icons: icons, phase: 0))
        XCTAssertEqual(clip.frame(at: 2 * TourScreens.turnSeconds), clip.frame(at: 0), "and round again")
        for scene in [TourScene.idle, .alert, .away] {
            let s = TourScreens.screen(scene, tng, now: now)
            XCTAssertEqual(TourScreens.clip(scene, theme: tng, now: now).frames.count,
                           SignRenderer.frames(s, icons: icons, fps: s.kind == .alert ? 12 : 8).count, "\(scene) has no turns")
        }
    }

    func testBeamFramesFollowTheSoundsLength() {
        let base = [RGB?](repeating: RGB.white, count: 72 * 16)
        XCTAssertEqual(TourScreens.beamFrames(from: base, fps: 12).count, Int(TourAudio.beamSeconds * 12))
        XCTAssertEqual(TourScreens.beamFrames(from: base, fps: 12, seconds: 5.5).count, 66)
        let clip = TourClip(frames: TourScreens.beamFrames(from: base, fps: 12, seconds: 1), fps: 12, loops: false)
        XCTAssertEqual(clip.frame(at: 99), clip.frames.last!, "the beam-out holds its last frame")
    }

    // MARK: Your own sounds

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tour-sounds-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// A tone as a 16-bit mono 44.1 kHz WAV file.
    private func writeWAV(_ url: URL, seconds: Double) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let pcm = TourAudio.pcm((0..<Int(seconds * 44_100)).map { 0.3 * sin(2 * .pi * 330 * Double($0) / 44_100) })
        var wav = Data("RIFF".utf8)
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; wav.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; wav.append(Data(bytes: &x, count: 2)) }
        u32(36 + pcm.count); wav.append(Data("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(44_100); u32(88_200); u16(2); u16(16)
        wav.append(Data("data".utf8)); u32(pcm.count); wav.append(pcm)
        try wav.write(to: url)
    }

    func testNoFilesMeansTheBuiltInSounds() throws {
        let dir = try folder()
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("tng"), withIntermediateDirectories: true)
        try Data("not audio".utf8).write(to: dir.appendingPathComponent("tng/alert.wav"))   // won't decode: built in
        for kit in [TourSoundKit.load(from: nil), TourSoundKit.load(from: dir), TourSoundKit.load(from: dir.appendingPathComponent("missing"))] {
            XCTAssertTrue(kit.alerts.isEmpty)
            XCTAssertTrue(kit.intros.isEmpty)
            XCTAssertNil(kit.beam)
            XCTAssertTrue(kit.custom.isEmpty)
            XCTAssertEqual(kit.beamSeconds, TourAudio.beamSeconds)
            XCTAssertEqual(kit.alertSeconds(.redAlert), TourEffect.redAlert.seconds)
        }
        XCTAssertNil(TourSoundKit.file(in: dir, theme: "bond", name: "alert"))
    }

    func testYourAlertAndTransporterSoundsAreFoundAndCut() throws {
        let dir = try folder()
        try writeWAV(dir.appendingPathComponent("bond/alert.wav"), seconds: 2)
        try writeWAV(dir.appendingPathComponent("borg/alert.wav"), seconds: 9)          // cut to 6 s
        try writeWAV(dir.appendingPathComponent("tng/transporter.wav"), seconds: 8)     // cut to 6 s
        try Data().write(to: dir.appendingPathComponent("bond/alert.mp3"))               // WAV wins
        XCTAssertEqual(TourSoundKit.file(in: dir, theme: "bond", name: "alert")?.lastPathComponent, "alert.wav")
        let kit = TourSoundKit.load(from: dir)
        XCTAssertEqual(kit.alertSeconds(.bond), 2, accuracy: 0.01)
        XCTAssertEqual(kit.alertSeconds(.borg), TourSoundKit.maxAlertSeconds, accuracy: 0.01)
        XCTAssertEqual(kit.alertSeconds(.matrix), TourEffect.matrix.seconds, "no file: the synthesized alert")
        XCTAssertEqual(kit.beamSeconds, TourSoundKit.maxBeamSeconds, accuracy: 0.01)
        XCTAssertEqual(BarSound.seconds(kit.beamSound()), kit.beamSeconds, accuracy: 0.001)
        XCTAssertEqual(Set(kit.custom), ["bond/alert.wav", "borg/alert.wav", "tng/transporter.wav"])
        let cut = try XCTUnwrap(kit.alerts[.borg])
        XCTAssertLessThan(abs(cut.last!), 0.001, "a cut sound fades out")
        let voice = TourAudio.pcm([Double](repeating: 0.1, count: 44_100))
        let line = TourLine(label: "", scene: .alert, theme: "bond", text: "", effect: .bond)
        XCTAssertEqual(BarSound.seconds(kit.sound(for: line, voice: voice)), 2 + 1 - 0.2, accuracy: 0.001)
        XCTAssertEqual(kit.seconds(for: line, voiceSeconds: 1), 2 + 1 - 0.2, accuracy: 0.001)
    }

    func testYourIntroPlaysBeforeTheThemesLineWithItsLeadIn() throws {
        let dir = try folder()
        try writeWAV(dir.appendingPathComponent("bond/intro.wav"), seconds: 3)
        try Data(#"{"leadIn": 0.45}"#.utf8).write(to: dir.appendingPathComponent("bond/intro.json"))
        try writeWAV(dir.appendingPathComponent("tng/intro.wav"), seconds: 20)          // cut to 14 s
        try writeWAV(dir.appendingPathComponent("matrix/intro.wav"), seconds: 1)
        try Data(#"{"leadIn": "soon", "voiceAt": true, "duck": 3}"#.utf8).write(to: dir.appendingPathComponent("matrix/intro.json"))
        XCTAssertEqual(TourSoundKit.introOptions(in: dir, theme: "bond"), TourIntro.Options(leadIn: 0.45))
        XCTAssertEqual(TourSoundKit.introOptions(in: dir, theme: "matrix"), TourIntro.Options(duck: 1), "bad values are ignored or clamped")
        XCTAssertEqual(TourSoundKit.introOptions(in: dir, theme: "klingon"), TourIntro.Options())
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("klingon"), withIntermediateDirectories: true)
        try Data(#"{"leadIn": 60, "voiceAt": -2, "duck": -1}"#.utf8).write(to: dir.appendingPathComponent("klingon/intro.json"))
        XCTAssertEqual(TourSoundKit.introOptions(in: dir, theme: "klingon"), TourIntro.Options(leadIn: TourSoundKit.maxLeadIn, voiceAt: 0, duck: 0))

        let kit = TourSoundKit.load(from: dir)
        let lines = TourScript.lines(for: .me, houseLine: nil)
        let bond = try XCTUnwrap(lines.first { $0.intro && $0.theme == "bond" })
        let gap = TourSoundKit.introGap
        XCTAssertEqual(kit.introSeconds(bond), 0.45 + 3 + gap, accuracy: 0.01)
        let voice = TourAudio.pcm([Double](repeating: 0.1, count: 44_100))
        let sound = kit.sound(for: bond, voice: voice)
        XCTAssertEqual(BarSound.seconds(sound), 0.45 + 3 + gap + 1, accuracy: 0.01)
        XCTAssertEqual(kit.seconds(for: bond, voiceSeconds: 1), BarSound.seconds(sound), accuracy: 0.01)
        let start = TourAudio.samples(from: sound)
        XCTAssertTrue(start.prefix(Int(0.44 * 44_100)).allSatisfy { $0 == 0 }, "the lead-in is silence")

        // TNG's intro plays at the Themes line; the Welcome keeps its chime.
        let welcome = lines[0]
        XCTAssertFalse(welcome.intro)
        XCTAssertEqual(kit.sound(for: welcome, voice: voice).count, TourAudio.chime().count + voice.count)
        let themes = try XCTUnwrap(lines.first { $0.label == "Themes" })
        XCTAssertTrue(themes.intro)
        XCTAssertEqual(kit.introSeconds(themes), TourSoundKit.maxIntroSeconds + gap, accuracy: 0.01, "cut to 14 s")
        let matrix = try XCTUnwrap(lines.first { $0.intro && $0.theme == "matrix" })
        XCTAssertEqual(kit.introSeconds(matrix), 1 + gap, accuracy: 0.01)
        let borg = try XCTUnwrap(lines.first { $0.intro && $0.theme == "borg" })
        XCTAssertEqual(kit.introSeconds(borg), 0, "no file: no intro")
        XCTAssertEqual(kit.sound(for: borg, voice: voice), voice)
        let bondAlert = try XCTUnwrap(lines.first { $0.effect == .bond })
        XCTAssertEqual(kit.introSeconds(bondAlert), 0, "only the theme's own intro line")
        XCTAssertTrue(kit.custom.contains("bond/intro.wav (lead-in 0.45 s)"), "\(kit.custom)")
    }

    func testTheVoiceCanStartOverTheIntro() throws {
        let tone = Self.tone(seconds: 3)
        let intro = TourIntro(samples: tone, options: .init(leadIn: 0.5, voiceAt: 1))
        // Short voice: the intro's end decides. Long voice: the voice's end does.
        for (voiceSeconds, expected) in [(1.0, 3.5), (4.0, 5.5)] {
            let voice = TourAudio.pcm([Double](repeating: 0.05, count: Int(voiceSeconds * 44_100)))
            XCTAssertEqual(intro.seconds(voiceSeconds: voiceSeconds), expected, accuracy: 0.001)
            XCTAssertEqual(BarSound.seconds(intro.mixed(with: voice)), expected, accuracy: 0.001)
        }
        XCTAssertEqual(intro.voiceStart, 1.5, accuracy: 0.001)
        let mixed = TourAudio.samples(from: intro.mixed(with: TourAudio.pcm([Double](repeating: 0.05, count: 44_100))))
        XCTAssertEqual(mixed[Int(2.0 * 44_100)] - tone[Int(1.5 * 44_100)], 0.05, accuracy: 0.001, "the voice adds over the intro")
        // The same with the sidecar: the line's wait covers whichever ends later.
        let dir = try folder()
        try writeWAV(dir.appendingPathComponent("bond/intro.wav"), seconds: 12.8)
        try Data(#"{"leadIn": 0, "voiceAt": 5.8, "duck": 0.35}"#.utf8).write(to: dir.appendingPathComponent("bond/intro.json"))
        let kit = TourSoundKit.load(from: dir)
        let bond = try XCTUnwrap(TourScript.lines(for: .me, houseLine: nil).first { $0.intro && $0.theme == "bond" })
        XCTAssertEqual(kit.seconds(for: bond, voiceSeconds: 5), 12.8, accuracy: 0.01)
        XCTAssertEqual(kit.seconds(for: bond, voiceSeconds: 9), 14.8, accuracy: 0.01)
        let sound = kit.sound(for: bond, voice: TourAudio.pcm([Double](repeating: 0, count: 9 * 44_100)))
        XCTAssertEqual(BarSound.seconds(sound), 14.8, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(TourScript.hold(bond, soundSeconds: BarSound.seconds(sound)), 14.8)
        XCTAssertTrue(kit.custom.contains("bond/intro.wav (voice at 5.80 s, duck 0.35)"), "\(kit.custom)")
    }

    func testTheIntroIsDuckedUnderTheVoice() {
        let tone = Self.tone(seconds: 4)
        let silentVoice = TourAudio.pcm([Double](repeating: 0, count: 44_100))   // 1 s, at 1.0 to 2.0
        let plain = TourAudio.samples(from: TourIntro(samples: tone, options: .init(voiceAt: 1)).mixed(with: silentVoice))
        let ducked = TourAudio.samples(from: TourIntro(samples: tone, options: .init(voiceAt: 1, duck: 0.35)).mixed(with: silentVoice))
        func rms(_ x: [Double], _ from: Double, _ to: Double) -> Double {
            let part = x[Int(from * 44_100)..<Int(to * 44_100)]
            return (part.reduce(0) { $0 + $1 * $1 } / Double(part.count)).squareRoot()
        }
        XCTAssertEqual(plain.count, ducked.count)
        XCTAssertEqual(rms(ducked, 0.1, 0.8) / rms(plain, 0.1, 0.8), 1, accuracy: 0.01, "full level before the voice")
        XCTAssertEqual(rms(ducked, 1.05, 1.95) / rms(plain, 1.05, 1.95), 0.35, accuracy: 0.01, "ducked while it speaks")
        XCTAssertEqual(rms(ducked, 2.2, 3.9) / rms(plain, 2.2, 3.9), 1, accuracy: 0.01, "back up after")
        let ramp = rms(ducked, 0.86, 0.99) / rms(plain, 0.86, 0.99)
        XCTAssertTrue(ramp > 0.4 && ramp < 0.95, "a ramp, not a step: \(ramp)")
        let noDuck = TourIntro(samples: tone, options: .init(voiceAt: 1, duck: 1)).mixed(with: silentVoice)
        XCTAssertEqual(TourAudio.samples(from: noDuck), plain, "duck 1 leaves it alone")
    }

    /// A 330 Hz sine at 0.2, as samples.
    private static func tone(seconds: Double) -> [Double] {
        let step: Double = 2 * Double.pi * 330 / 44_100
        return (0..<Int(seconds * 44_100)).map { (i: Int) -> Double in 0.2 * sin(step * Double(i)) }
    }

    // MARK: The narration cache

    func testTheNarrationIsMadeOncePerVoiceAndLine() async throws {
        let cache = TourAudioCache(folder: try folder())
        var made = 0
        let tone = TourAudio.pcm((0..<4410).map { 0.2 * sin(Double($0) / 7) })
        let first = try await cache.narration("Hello.", voice: "v1") { made += 1; return tone }
        let again = try await cache.narration("Hello.", voice: "v1") { made += 1; return tone }
        _ = try await cache.narration("Hello.", voice: "v2") { made += 1; return tone }
        XCTAssertEqual(made, 2)
        XCTAssertEqual(first, again)
        XCTAssertEqual(first.count, tone.count, "polished, same length")
        XCTAssertEqual(try XCTUnwrap(cache.cachedNarrationSeconds("Hello.", voice: "v1")), 0.1, accuracy: 0.001)
        XCTAssertNil(cache.cachedNarration("Bye.", voice: "v1"))
        let seconds = try await cache.seconds("House.", voice: "v1") { 4.25 }
        let cached = try await cache.seconds("House.", voice: "v1") { XCTFail("measured twice"); return 0 }
        XCTAssertEqual(seconds, 4.25)
        XCTAssertEqual(cached, 4.25)
    }
}
