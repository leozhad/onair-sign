import Foundation
import XCTest
@testable import OnAirCore

final class GuestRoomTests: XCTestCase {
    func testNameIsPrintableAndNeverEmpty() {
        XCTAssertEqual(GuestRoom.name("Maya"), "MAYA")
        XCTAssertEqual(GuestRoom.name("  José  "), "JOSÉ".applyingTransform(StringTransform("Latin-ASCII"), reverse: false)!.uppercased())
        XCTAssertEqual(GuestRoom.name(""), "GUEST")
        XCTAssertEqual(GuestRoom.name("🎉"), "GUEST")
        XCTAssertEqual(GuestRoom.name(String(repeating: "a", count: 40)).count, 24)
    }

    func testEveryThemeHasItsOwnArtAndWordsThatFit() {
        for slug in Themes.all {
            let theme = Themes.load(slug)
            var icons = SignIcons.set(for: theme)
            GuestRoom.addIcons(theme, to: &icons)
            let screen = GuestRoom.screen(theme, name: "Maya")
            XCTAssertEqual(screen.kind, .guest, slug)
            XCTAssertEqual(screen.line1, "MAYA", slug)
            XCTAssertEqual(screen.line2Cycle, GuestRoom.words(theme), slug)
            XCTAssertEqual(screen.line2Span, 56, slug)
            for turn in screen.line2Cycle {
                XCTAssertLessThanOrEqual(PixelFont.width(of: turn), screen.line2Span, "\(slug): \(turn)")
            }
            XCTAssertFalse(screen.sprites.isEmpty, slug)
            for name in screen.sprites[0].frames {
                XCTAssertNotNil(icons[name], "\(slug): \(name)")
            }
            XCTAssertTrue(SignRenderer.render(screen, icons: icons, phase: 0).contains { $0 != nil }, slug)
        }
    }

    func testMatrixSpoonBends() throws {
        let theme = Themes.load("matrix")
        var icons = SignIcons.set(for: theme)
        GuestRoom.addIcons(theme, to: &icons)
        let straight = try XCTUnwrap(icons[GuestRoom.frameName(theme, 0)])
        let bent = try XCTUnwrap(icons[GuestRoom.frameName(theme, 3)])
        XCTAssertNotEqual(straight.pixels, bent.pixels)
        // The handle stays put while the bowl moves.
        XCTAssertEqual(straight.pixel(9, 10), bent.pixel(9, 10))
        XCTAssertNotNil(straight.pixel(9, 10))
    }

    func testBorgAlcoveHasMovingGreenArcs() throws {
        let theme = Themes.load("borg")
        var icons = SignIcons.set(for: theme)
        GuestRoom.addIcons(theme, to: &icons)
        let first = try XCTUnwrap(icons[GuestRoom.frameName(theme, 0)])
        let next = try XCTUnwrap(icons[GuestRoom.frameName(theme, 1)])
        XCTAssertNotEqual(first.pixels, next.pixels)
        XCTAssertTrue(first.pixels.contains { $0 == RGB(0x54FF5C) || $0 == RGB(0xE4FFE5) })
        XCTAssertTrue(next.pixels.contains { $0 == RGB(0x54FF5C) || $0 == RGB(0xE4FFE5) })
    }

    func testGuestScreenLoopsWithItsTextTurns() {
        let theme = Themes.load("matrix")
        var icons = SignIcons.set(for: theme)
        GuestRoom.addIcons(theme, to: &icons)
        let screen = GuestRoom.screen(theme, name: "Maya")
        XCTAssertEqual(screen.loopSeconds, 6, "line 2 turns every 3 seconds")
        XCTAssertEqual(screen.spriteFPS, 8)
        XCTAssertEqual(SignRenderer.frames(screen, icons: icons, fps: 12).count, 72)
    }

    func testTheGuestScreenTravelsWithTheLook() throws {
        let theme = Themes.load("tng")
        let input = SignInput(now: Date(), call: nil, callUntil: nil, next: nil, nextTitle: nil, focus: .off,
                              showFocus: false, showNext: false, showTitles: false, soonWindow: 0, nextWindow: 0,
                              isHome: true, paused: false, alternate: false, theme: theme)
        let plain = BarHomeLook.build(input, icons: SignIcons.set(for: theme))
        let guest = BarHomeLook.build(input, icons: SignIcons.set(for: theme), guestName: "Maya")
        XCTAssertNil(plain.guest)
        XCTAssertEqual(guest.guest, "guest.anim")
        XCTAssertTrue(guest.files.contains { $0.name == "guest.anim" && !$0.data.isEmpty })
        XCTAssertNotEqual(plain.key, guest.key)
        let state = guest.state(dir: "look-a/")
        XCTAssertEqual(state["guest"] as? [String: String], ["anim": "look-a/guest.anim"])
    }

    func testGuestScreenYieldsToPauseAndPages() {
        let normal = SignScreen(kind: .off, icon: nil, line1: "", color1: .white, line2: "", color2: .white)
        let theme = Themes.tng
        XCTAssertEqual(GuestRoom.activeScreen(normal: normal, theme: theme, name: "Maya",
                                              guestOn: false, paused: false, pageShowing: false), normal)
        XCTAssertEqual(GuestRoom.activeScreen(normal: normal, theme: theme, name: "Maya",
                                              guestOn: true, paused: true, pageShowing: false), normal)
        XCTAssertEqual(GuestRoom.activeScreen(normal: normal, theme: theme, name: "Maya",
                                              guestOn: true, paused: false, pageShowing: true), normal)
        let guest = GuestRoom.activeScreen(normal: normal, theme: theme, name: "Maya",
                                           guestOn: true, paused: false, pageShowing: false)
        XCTAssertEqual(guest.kind, .guest)
        XCTAssertEqual(guest.line1, "MAYA")
    }

    func testTourHasTheGuestRoom() throws {
        let line = try XCTUnwrap(TourScript.lines(for: .me, houseLine: nil).first { $0.label == "Guest room" })
        XCTAssertEqual(line.scene, .guest)
        XCTAssertEqual(line.theme, "tng")
        let screen = TourScreens.screen(.guest, Themes.tng, now: Date())
        XCTAssertEqual(screen.line1, "MAYA")
        let clip = TourScreens.clip(.guest, theme: Themes.tng, now: Date())
        XCTAssertEqual(clip.fps, 12)
        XCTAssertEqual(clip.frames.count, 72)
    }
}
