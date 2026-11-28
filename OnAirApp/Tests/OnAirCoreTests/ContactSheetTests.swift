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
}

/// The screens, and a picture of them.
enum ContactSheet {
    struct Row {
        let label: String
        let screen: SignScreen
        /// Moments to draw, in seconds since the screen appeared.
        let phases: [Double]
    }

    static let now = Date(timeIntervalSince1970: 1_800_000_000)   // made up: a Friday morning

    static func input(_ theme: SignTheme, call: Platform? = nil, until: Date? = nil, next: Meeting? = nil,
                      title: CleanTitle? = nil, focus: FocusState = .off, home: Bool? = true, alternate: Bool = false,
                      alert: String? = nil) -> SignInput {
        SignInput(now: now, call: call, callUntil: until, next: next, nextTitle: title, focus: focus, showFocus: true,
                  showNext: true, showTitles: title != nil, soonWindow: 180, nextWindow: 12 * 3600, isHome: home,
                  paused: false, alternate: alternate, theme: theme, alert: alert, alertLabel: alert == nil ? nil : "Disk Full")
    }

    static func rows(_ t: SignTheme) -> [Row] {
        let later = Meeting(id: "a", start: now.addingTimeInterval(5400), end: now.addingTimeInterval(7200),
                            platform: .zoom, title: "Q4 Budget Review")
        let soon = Meeting(id: "b", start: now.addingTimeInterval(150), end: now.addingTimeInterval(1950),
                           platform: .teams, title: "Roadmap Sync")
        let q4 = CleanTitle(display: "Q4 Budget", spoken: "Q4 budget")
        let long = CleanTitle(display: "Quarterly Planning Offsite", spoken: "")
        func still(_ label: String, _ s: SignScreen) -> Row { Row(label: label, screen: s, phases: [0.2]) }
        func moving(_ label: String, _ s: SignScreen) -> Row {
            let step = max(s.cycleSeconds, 0.6)
            let start = s.effect?.kind == .barrel ? s.loopSeconds * 0.66 : 0.4
            return Row(label: label, screen: s, phases: [start, start + step, start + 2 * step])
        }
        var rows = [
            moving("Idle", SignPlanner.plan(input(t))),
            moving("Away (Home Assistant)", SignPlanner.plan(input(t, home: false))),
            moving("Away (Mac asleep)", SignPlanner.away(input(t))),
            still("Next, with title", SignPlanner.plan(input(t, next: later, title: q4))),
            still("Next, titles off", SignPlanner.plan(input(t, next: later))),
            still("Next, long title", SignPlanner.plan(input(t, next: later, title: long))),
            Row(label: "Soon (blinks)", screen: SignPlanner.plan(input(t, next: soon, title: CleanTitle(display: "Roadmap", spoken: ""))),
                phases: [0.2, 0.7]),
        ]
        for p in Platform.allCases {
            rows.append(still("On a call: \(p.rawValue)", SignPlanner.plan(input(t, call: p, until: now.addingTimeInterval(1800)))))
        }
        rows.append(still("On a call: until", SignPlanner.plan(input(t, call: .zoom, until: now.addingTimeInterval(1800), alternate: true))))
        rows.append(still("Do Not Disturb", SignPlanner.plan(input(t, focus: FocusState(isOn: true, name: "Do Not Disturb")))))
        rows.append(still("Focus: Work", SignPlanner.plan(input(t, focus: FocusState(isOn: true, name: "Work")))))
        rows.append(moving("Page alert", SignPlanner.plan(input(t, alert: "Sev 2"))))
        // Animated screens may have moved on: draw the still ones as still and the rest as planned.
        return rows.map { r in r.screen.isAnimated || r.label.hasPrefix("Soon") ? r : Row(label: r.label, screen: r.screen, phases: [0.2]) }
    }

    // MARK: Drawing

    static let scale = 8, gap = 24, labelWidth = 260, top = 56

    static func png(title: String, rows: [Row], icons: [String: PixelIcon]) -> Data? {
        let screenW = SignGeometry.width * scale, screenH = SignGeometry.height * scale
        let columns = rows.map(\.phases.count).max() ?? 1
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
            for (c, phase) in row.phases.enumerated() {
                let px = SignRenderer.render(row.screen, icons: icons, phase: phase)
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
