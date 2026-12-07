import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import OnAirCore

/// Every screen of every built-in theme, with made-up meetings, as one PNG per theme.
/// Off unless asked: `ONAIR_CONTACT_SHEETS=/tmp/sheets swift test --filter ContactSheetTests`.
final class ContactSheetTests: XCTestCase {
    func testWriteContactSheets() throws {
        guard let out = ProcessInfo.processInfo.environment["ONAIR_CONTACT_SHEETS"], !out.isEmpty else {
            throw XCTSkip("set ONAIR_CONTACT_SHEETS to a folder to write the sheets")
        }
        let dir = URL(fileURLWithPath: out)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for slug in Themes.all {
            let theme = Themes.load(slug)
            let rows = ContactSheet.rows(theme)
            let png = try XCTUnwrap(ContactSheet.png(title: theme.name, rows: rows, icons: SignIcons.set(for: theme)))
            try png.write(to: dir.appendingPathComponent("\(slug).png"))
        }
    }

    /// The BUSY Bar pictures in README.md and docs/themes.md, drawn as the bar's LEDs with made-up
    /// meetings and a made-up flight. Off unless asked:
    /// `ONAIR_README_PICTURES=../docs/screenshots swift test --filter ContactSheetTests`.
    func testWriteReadmePictures() throws {
        guard let out = ProcessInfo.processInfo.environment["ONAIR_README_PICTURES"], !out.isEmpty else {
            throw XCTSkip("set ONAIR_README_PICTURES to a folder to write the README's pictures")
        }
        let dir = URL(fileURLWithPath: out)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var overview: [[[RGB?]]] = []
        for slug in Themes.all {
            let theme = Themes.load(slug), icons = SignIcons.set(for: theme)
            let rows = ReadmePictures.rows(theme, icons: icons)
            overview.append(rows.filter { ReadmePictures.overview.contains($0.label) }.map { $0.cells[0] })
            try XCTUnwrap(ReadmePictures.sheet(title: theme.name, rows: rows))
                .write(to: dir.appendingPathComponent("theme-\(slug)-screens.png"))
            let idle = SignPlanner.plan(ContactSheet.input(theme))
            let alert = SignPlanner.plan(ContactSheet.input(theme, alert: "Sev 2"))
            try XCTUnwrap(ReadmePictures.gif(SignRenderer.frames(idle, icons: icons, fps: 8), fps: 8))
                .write(to: dir.appendingPathComponent("theme-\(slug)-idle.gif"))
            try XCTUnwrap(ReadmePictures.gif(SignRenderer.frames(alert, icons: icons, fps: 12), fps: 12))
                .write(to: dir.appendingPathComponent("theme-\(slug)-alert.gif"))
        }
        try XCTUnwrap(ReadmePictures.grid(overview)).write(to: dir.appendingPathComponent("themes.png"))
        let clip = TourScreens.inFlightClip(Themes.load("tng"), now: ContactSheet.now)
        try XCTUnwrap(ReadmePictures.gif(clip.frames, fps: clip.fps)).write(to: dir.appendingPathComponent("live-flight.gif"))
        let ride = TourScreens.rideClip(Themes.load("tng"), now: ContactSheet.now)
        try XCTUnwrap(ReadmePictures.gif(ride.frames, fps: ride.fps)).write(to: dir.appendingPathComponent("uber-ride.gif"))
    }
}

/// The README's pictures: screens as LEDs, a sheet per theme, an overview grid and loops.
enum ReadmePictures {
    struct Row {
        let label: String
        /// Two moments of the screen: both turns of its words, or two points in its motion.
        let cells: [[RGB?]]
    }

    /// The rows themes.png shows, one column each.
    static let overview = ["Idle", "Next meeting", "On a call", "Do Not Disturb", "Page alert"]

    static func rows(_ t: SignTheme, icons: [String: PixelIcon]) -> [Row] {
        let now = ContactSheet.now
        func input(_ alternate: Bool, call: Platform? = nil, next: Meeting? = nil, title: CleanTitle? = nil,
                   focus: FocusState = .off) -> SignInput {
            ContactSheet.input(t, call: call, until: call == nil ? nil : now.addingTimeInterval(1800), next: next,
                               title: title, focus: focus, alternate: alternate)
        }
        func turns(_ label: String, _ make: (Bool) -> SignInput) -> Row {
            Row(label: label, cells: [false, true].map { SignRenderer.render(SignPlanner.plan(make($0)), icons: icons, phase: 0.2) })
        }
        func moving(_ label: String, _ s: SignScreen, at start: Double) -> Row {
            Row(label: label, cells: [start, start + s.cycleSeconds].map { SignRenderer.render(s, icons: icons, phase: $0) })
        }
        let later = Meeting(id: "a", start: now.addingTimeInterval(5400), end: now.addingTimeInterval(7200),
                            platform: .zoom, title: "Q4 Budget Review")
        let soon = Meeting(id: "b", start: now.addingTimeInterval(150), end: now.addingTimeInterval(1950),
                           platform: .zoom, title: "Q4 Budget Review")
        let trip = Meeting(id: "c", start: now.addingTimeInterval(9000), end: now.addingTimeInterval(16200), platform: .other,
                           title: "SEA to LAX ZZ 123", flight: Flight(route: "SEA-LAX", number: "ZZ 123"))
        let q4 = CleanTitle(display: "Q4 Budget", spoken: "Q4 budget")
        let idle = SignPlanner.plan(ContactSheet.input(t))
        let alert = SignPlanner.plan(ContactSheet.input(t, alert: "Sev 2"))
        // The second moment is a turn later and further along the route.
        let flying = [40.0, 62.0].enumerated().map { n, pct in
            LiveFlightScreen.render(TourScreens.liveFlight(percent: pct, now: now), theme: t, icons: icons,
                                    phase: 0.5 + Double(n) * LiveFlightScreen.statSeconds)
        }
        // The ride home: the driver, then the time home three turns later, while line 1's
        // scroll is back at its start.
        let riding = [0.5, 3 * UberRideScreen.statSeconds + 2].map {
            UberRideScreen.render(TourScreens.ride(now: now), theme: t, icons: icons, phase: $0)
        }
        return [
            moving("Idle", idle, at: idle.effect?.kind == .barrel ? idle.loopSeconds * 0.66 : 0.4),
            turns("Next meeting") { input($0, next: later, title: q4) },
            turns("3 minutes before") { input($0, next: soon, title: q4) },
            turns("On a call") { input($0, call: .zoom) },
            turns("Do Not Disturb") { input($0, focus: FocusState(isOn: true, name: "Do Not Disturb")) },
            turns("Next flight") { input($0, next: trip, title: q4) },
            Row(label: "In flight", cells: flying),
            Row(label: "Uber ride home", cells: riding),
            moving("Page alert", alert, at: 0.75),
        ]
    }

    // MARK: Drawing

    static let gap = 12

    /// One screen's LEDs, top left at (x, y) in a context whose origin is the top left.
    static func draw(_ px: [RGB?], in ctx: CGContext, x: Int, y: Int, scale: Int) {
        let w = SignGeometry.width, h = SignGeometry.height
        ctx.setFillColor(CGColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1))
        ctx.fill(CGRect(x: x, y: y, width: w * scale, height: h * scale))
        let dot = CGFloat(scale) * 0.8, inset = CGFloat(scale) * 0.1
        for row in 0..<h {
            for col in 0..<w {
                let p = row * w + col < px.count ? px[row * w + col] : nil
                ctx.setFillColor(p.map { CGColor(red: CGFloat($0.r) / 255, green: CGFloat($0.g) / 255, blue: CGFloat($0.b) / 255, alpha: 1) }
                    ?? CGColor(red: 0.13, green: 0.13, blue: 0.14, alpha: 1))
                ctx.fillEllipse(in: CGRect(x: CGFloat(x + col * scale) + inset, y: CGFloat(y + row * scale) + inset, width: dot, height: dot))
            }
        }
    }

    /// A context the size asked for, origin at the top left, filled with the sheet's grey.
    static func canvas(width: Int, height: Int) -> CGContext? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(CGColor(red: 0.16, green: 0.16, blue: 0.17, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx
    }

    static func text(_ s: String, in ctx: CGContext, x: Int, baseline: Int, size: CGFloat, bold: Bool = false) {
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
        let attrs = [kCTFontAttributeName: font,
                     kCTForegroundColorAttributeName: CGColor(red: 0.92, green: 0.92, blue: 0.92, alpha: 1)] as CFDictionary
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, s as CFString, attrs))
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(line, ctx)
    }

    static func png(_ ctx: CGContext) -> Data? {
        guard let image = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// A theme's screens, labelled, two moments a row, at 4 pixels an LED.
    static func sheet(title: String, rows: [Row]) -> Data? {
        let scale = 4, label = 190, top = 54
        let screenW = SignGeometry.width * scale, screenH = SignGeometry.height * scale
        let width = label + 2 * (screenW + gap) + gap, height = top + rows.count * (screenH + gap) + gap
        guard let ctx = canvas(width: width, height: height) else { return nil }
        text(title, in: ctx, x: gap + 4, baseline: 36, size: 24, bold: true)
        for (n, row) in rows.enumerated() {
            let y = top + gap + n * (screenH + gap)
            text(row.label, in: ctx, x: gap + 4, baseline: y + screenH / 2 + 6, size: 17)
            for (c, px) in row.cells.enumerated() { draw(px, in: ctx, x: label + c * (screenW + gap), y: y, scale: scale) }
        }
        return png(ctx)
    }

    /// Screens in rows and columns, no labels, at 4 pixels an LED.
    static func grid(_ rows: [[[RGB?]]]) -> Data? {
        let scale = 4, gap = 8, screenW = SignGeometry.width * scale, screenH = SignGeometry.height * scale
        let columns = rows.map(\.count).max() ?? 1
        guard let ctx = canvas(width: gap + columns * (screenW + gap), height: gap + rows.count * (screenH + gap)) else { return nil }
        for (r, row) in rows.enumerated() {
            for (c, px) in row.enumerated() { draw(px, in: ctx, x: gap + c * (screenW + gap), y: gap + r * (screenH + gap), scale: scale) }
        }
        return png(ctx)
    }

    /// A looping GIF of the frames, at 6 pixels an LED (432 x 96).
    static func gif(_ frames: [[RGB?]], fps: Int) -> Data? {
        let scale = 6, data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames.count, nil) else { return nil }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let delay = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / Double(fps)]] as CFDictionary
        for px in frames {
            guard let ctx = canvas(width: SignGeometry.width * scale, height: SignGeometry.height * scale) else { return nil }
            draw(px, in: ctx, x: 0, y: 0, scale: scale)
            guard let image = ctx.makeImage() else { return nil }
            CGImageDestinationAddImage(dest, image, delay)
        }
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

/// The screens, and a picture of them.
enum ContactSheet {
    struct Row {
        let label: String
        /// One picture per column: a screen at a moment, in seconds since it appeared.
        let cells: [(SignScreen, Double)]
    }

    static let now = Date(timeIntervalSince1970: 1_800_000_000)   // made up: a Friday morning

    static func input(_ theme: SignTheme, call: Platform? = nil, until: Date? = nil, next: Meeting? = nil,
                      title: CleanTitle? = nil, focus: FocusState = .off, home: Bool? = true, alternate: Bool = false,
                      alert: String? = nil, titles: Bool = true) -> SignInput {
        SignInput(now: now, call: call, callUntil: until, next: next, nextTitle: title, focus: focus, showFocus: true,
                  showNext: true, showTitles: titles, soonWindow: 180, nextWindow: 12 * 3600, isHome: home,
                  paused: false, alternate: alternate, theme: theme, alert: alert, alertLabel: alert == nil ? nil : "Disk Full")
    }

    static func rows(_ t: SignTheme) -> [Row] {
        let later = Meeting(id: "a", start: now.addingTimeInterval(5400), end: now.addingTimeInterval(7200),
                            platform: .zoom, title: "Q4 Budget Review")
        let soon = Meeting(id: "b", start: now.addingTimeInterval(150), end: now.addingTimeInterval(1950),
                           platform: .teams, title: "Roadmap Sync")
        let trip = Meeting(id: "c", start: now.addingTimeInterval(9000), end: now.addingTimeInterval(16200), platform: .other,
                           title: "SEA to SFO AS 330", flight: Flight(route: "SEA-SFO", number: "AS 330"))
        let q4 = CleanTitle(display: "Q4 Budget", spoken: "Q4 budget")
        let long = CleanTitle(display: "Quarterly Planning Offsite", spoken: "")
        /// Both turns of a screen that alternates (the same screen twice when it doesn't).
        func turns(_ label: String, _ make: (Bool) -> SignInput) -> Row {
            Row(label: label, cells: [(SignPlanner.plan(make(false)), 0.2), (SignPlanner.plan(make(true)), 0.2)])
        }
        func moving(_ label: String, _ s: SignScreen) -> Row {
            let step = max(s.cycleSeconds, 0.6)
            let start = s.effect?.kind == .barrel ? s.loopSeconds * 0.66 : 0.4
            return Row(label: label, cells: [(s, start), (s, start + step), (s, start + 2 * step)])
        }
        var rows = [
            moving("Idle", SignPlanner.plan(input(t))),
            moving("Away (Home Assistant)", SignPlanner.plan(input(t, home: false))),
            moving("Away (Mac asleep)", SignPlanner.away(input(t))),
            turns("Next, with title") { input(t, next: later, title: q4, alternate: $0) },
            turns("Next, titles off") { input(t, next: later, alternate: $0, titles: false) },
            turns("Next, long title") { input(t, next: later, title: long, alternate: $0) },
            turns("Soon") { input(t, next: soon, title: CleanTitle(display: "Roadmap", spoken: ""), alternate: $0) },
            turns("Next: flight") { input(t, next: trip, title: q4, alternate: $0) },
            turns("Flight, titles off") { input(t, next: trip, alternate: $0, titles: false) },
        ]
        for p in Platform.allCases {
            rows.append(turns("On a call: \(p.rawValue)") { input(t, call: p, until: now.addingTimeInterval(1800), alternate: $0) })
        }
        rows.append(turns("Do Not Disturb") { input(t, focus: FocusState(isOn: true, name: "Do Not Disturb"), alternate: $0) })
        rows.append(turns("Focus: Work") { input(t, focus: FocusState(isOn: true, name: "Work"), alternate: $0) })
        rows.append(moving("Page alert", SignPlanner.plan(input(t, alert: "Sev 2"))))
        return rows
    }

    // MARK: Drawing

    static let scale = 8, gap = 24, labelWidth = 260, top = 56

    static func png(title: String, rows: [Row], icons: [String: PixelIcon]) -> Data? {
        let screenW = SignGeometry.width * scale, screenH = SignGeometry.height * scale
        let columns = rows.map(\.cells.count).max() ?? 1
        let width = labelWidth + columns * (screenW + gap)
        let height = top + rows.count * (screenH + gap)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        func text(_ s: String, x: Int, yFromTop: Int, size: CGFloat) {
            let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let attrs = [kCTFontAttributeName: font,
                         kCTForegroundColorAttributeName: CGColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1)] as CFDictionary
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, s as CFString, attrs))
            ctx.textPosition = CGPoint(x: x, y: height - yFromTop)
            CTLineDraw(line, ctx)
        }
        text(title, x: 16, yFromTop: 36, size: 26)
        for (n, row) in rows.enumerated() {
            let y0 = top + n * (screenH + gap)
            text(row.label, x: 16, yFromTop: y0 + screenH / 2 + 7, size: 18)
            for (c, cell) in row.cells.enumerated() {
                let px = SignRenderer.render(cell.0, icons: icons, phase: cell.1)
                let x0 = labelWidth + c * (screenW + gap)
                for y in 0..<SignGeometry.height {
                    for x in 0..<SignGeometry.width {
                        let p = px[y * SignGeometry.width + x]
                        let color = p.map { CGColor(red: CGFloat($0.r) / 255, green: CGFloat($0.g) / 255, blue: CGFloat($0.b) / 255, alpha: 1) }
                            ?? CGColor(red: 0.13, green: 0.13, blue: 0.14, alpha: 1)
                        ctx.setFillColor(color)
                        ctx.fill(CGRect(x: x0 + x * scale, y: height - y0 - (y + 1) * scale, width: scale - 1, height: scale - 1))
                    }
                }
            }
        }
        guard let image = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
