import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct RGB: Equatable, Hashable, Sendable {
    public let r: UInt8, g: UInt8, b: UInt8
    public init(_ hex: UInt32) {
        r = UInt8((hex >> 16) & 0xFF); g = UInt8((hex >> 8) & 0xFF); b = UInt8(hex & 0xFF)
    }
    public init(r: UInt8, g: UInt8, b: UInt8) { self.r = r; self.g = g; self.b = b }
    /// BUSY Bar colour format: #RRGGBBAA.
    public var busyHex: String { String(format: "#%02X%02X%02XFF", r, g, b) }

    public static let red = RGB(0xFF2E2E), white = RGB(0xF4F4F4), amber = RGB(0xFFB020)
    public static let titleBlue = RGB(0x8DBBFF), grey = RGB(0xCFCFCF), indigo = RGB(0x8E8CFF)
    public static let lcarsOrange = RGB(0xFF9933), lcarsLilac = RGB(0xCC99CC), lcarsBlue = RGB(0x9999FF)
}

/// What the 72 x 16 front screen should show.
public struct SignScreen: Equatable, Sendable {
    public enum Kind: String, Sendable { case off, alert, onAir, soon, focus, next, idle, guest }
    public var kind: Kind
    public var icon: String?
    public var line1: String
    public var color1: RGB
    public var line2: String
    public var color2: RGB
    public var blink1: Bool = false
    /// Where the text starts, when the icon is narrower than 16 pixels.
    public var textXOverride: Int? = nil
    /// A narrower box for line 2, for screens that draw blocks beside it.
    public var line2X: Int? = nil
    public var line2Width: Int? = nil
    /// Extra images (uploaded with the icons), drawn after the icon.
    public var sprites: [SignSprite] = []
    /// Texts that take turns on line 2, `cycleSeconds` each (idle screen). Empty: line2 stays.
    public var line2Cycle: [String] = []
    /// The same for line 1 (alert screen).
    public var line1Cycle: [String] = []
    /// Colours that take turns with the lines. Empty: color1 and color2 stay.
    public var color1Cycle: [RGB] = []
    public var color2Cycle: [RGB] = []
    /// One line, centred top to bottom; line 2 is not drawn.
    public var singleLine = false
    public var cycleSeconds: Double = 3
    /// Frames per second for `sprites`; nil uses `cycleSeconds`, as theme idle art does.
    public var spriteFPS: Double? = nil
    /// The frame rate the bar should use for this screen's loop; nil picks the usual rate.
    public var animationFPS: Int? = nil
    /// A moving background (idle screen).
    public var effect: SignEffect? = nil

    public static let off = SignScreen(kind: .off, icon: nil, line1: "", color1: .white, line2: "", color2: .white)

    public var textX: Int { textXOverride ?? (icon == nil ? 0 : 18) }
    public var textWidth: Int { SignGeometry.width - textX }
    public var line2Left: Int { line2X ?? textX }
    public var line2Span: Int { line2Width ?? (SignGeometry.width - line2Left) }
    public var scroll1: Bool { (line1Cycle.isEmpty ? [line1] : line1Cycle).contains { PixelFont.width(of: $0) > textWidth } }
    public var scroll2: Bool { (line2Cycle.isEmpty ? [line2] : line2Cycle).contains { PixelFont.width(of: $0) > line2Span } }

    /// Moves by itself, so the bar gets it as an .anim rather than as images and text.
    public var isAnimated: Bool {
        effect != nil || line1Cycle.count > 1 || line2Cycle.count > 1 || sprites.contains { $0.frames.count > 1 }
    }

    /// Seconds before an animated screen repeats exactly.
    public var loopSeconds: Double {
        var loop = effect?.loopSeconds ?? 0
        let textTurns = max(line1Cycle.count, line2Cycle.count, color1Cycle.count, color2Cycle.count)
        let spriteTurns = spriteFPS == nil ? (sprites.map(\.frames.count).max() ?? 1) : 1
        loop = max(loop, cycleSeconds * Double(max(textTurns, spriteTurns)))
        if let spriteFPS, let frames = sprites.map(\.frames.count).max(), frames > 1 {
            loop = max(loop, Double(frames) / spriteFPS)
        }
        return min(20, max(1, loop))
    }

    /// A line's colour at a moment.
    public func color1(at phase: TimeInterval) -> RGB {
        color1Cycle.isEmpty ? color1 : color1Cycle[Int(max(0, phase) / cycleSeconds) % color1Cycle.count]
    }
    public func color2(at phase: TimeInterval) -> RGB {
        color2Cycle.isEmpty ? color2 : color2Cycle[Int(max(0, phase) / cycleSeconds) % color2Cycle.count]
    }

    /// Line 1's text at a moment.
    public func line1(at phase: TimeInterval) -> String {
        guard line1Cycle.count > 1 else { return line1Cycle.first ?? line1 }
        return line1Cycle[Int(max(0, phase) / cycleSeconds) % line1Cycle.count]
    }

    /// Line 2's text at a moment.
    public func line2(at phase: TimeInterval) -> String {
        guard line2Cycle.count > 1 else { return line2Cycle.first ?? line2 }
        return line2Cycle[Int(max(0, phase) / cycleSeconds) % line2Cycle.count]
    }
}

/// An image placed on the screen at a pixel position. Several frames take turns.
public struct SignSprite: Equatable, Sendable {
    public let frames: [String]
    public let x: Int
    public let y: Int
    public init(name: String, x: Int, y: Int) { self.frames = [name]; self.x = x; self.y = y }
    public init(frames: [String], x: Int, y: Int) { self.frames = frames; self.x = x; self.y = y }
    public var name: String { frames.first ?? "" }
}

public enum SignGeometry {
    public static let width = 72, height = 16
    public static let line1Y = 0, line2Y = 9, singleLineY = 4
}

/// Everything the planner needs to pick a screen.
public struct SignInput: Sendable {
    public var now: Date
    public var call: Platform?
    public var callUntil: Date?
    public var next: Meeting?
    public var nextTitle: CleanTitle?
    public var focus: FocusState
    public var showFocus: Bool
    public var showNext: Bool
    public var showTitles: Bool
    public var soonWindow: TimeInterval
    public var nextWindow: TimeInterval
    public var isHome: Bool?
    public var paused: Bool
    /// Flips every few seconds, for screens that alternate their second line.
    public var alternate: Bool
    public var theme: SignTheme
    /// The user's own idle words; empty means the theme's.
    public var idleText: String
    public var idleTag: String
    /// The user picked their own idle icon: use a plain layout instead of the theme's.
    public var customIdleIcon: Bool
    /// A page alert's severity ("SEV 2"); nil when there's no alert.
    public var alert: String?
    /// What the alert calls the page: its shortened title, or the severity again.
    public var alertLabel: String?

    public init(now: Date, call: Platform?, callUntil: Date?, next: Meeting?, nextTitle: CleanTitle?,
                focus: FocusState, showFocus: Bool, showNext: Bool, showTitles: Bool, soonWindow: TimeInterval,
                nextWindow: TimeInterval, isHome: Bool?, paused: Bool, alternate: Bool, theme: SignTheme,
                idleText: String = "", idleTag: String = "", customIdleIcon: Bool = false, alert: String? = nil,
                alertLabel: String? = nil) {
        self.now = now; self.call = call; self.callUntil = callUntil; self.next = next; self.nextTitle = nextTitle
        self.focus = focus; self.showFocus = showFocus; self.showNext = showNext; self.showTitles = showTitles
        self.soonWindow = soonWindow; self.nextWindow = nextWindow; self.isHome = isHome; self.paused = paused
        self.alternate = alternate; self.theme = theme; self.idleText = idleText; self.idleTag = idleTag
        self.customIdleIcon = customIdleIcon
        self.alert = alert
        self.alertLabel = alertLabel
    }
}

public enum SignPlanner {
    public static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm"
        return f.string(from: date)
    }

    /// Priority: paused (blank) > away (the theme's idle screen) > page alert > on a call >
    /// meeting soon > Focus > next meeting > idle. Colours, words and the idle layout come from the theme.
    public static func plan(_ i: SignInput) -> SignScreen {
        if i.paused { return .off }
        if i.isHome == false { return idle(i) }
        let t = i.theme, c = t.colors
        if let level = i.alert { return alert(t, level: level.uppercased(), label: (i.alertLabel ?? level).uppercased()) }
        if let call = i.call {
            let second: String
            if let until = i.callUntil, i.alternate { second = fillTemplate(t.text.until, ["time": clock(until)]) }
            else { second = call.signLabel }
            return SignScreen(kind: .onAir, icon: call.rawValue, line1: turn(t.text.onAir, i).uppercased(), color1: c.onAir,
                              line2: second.uppercased(), color2: i.alternate && i.callUntil != nil ? c.onAirUntil : c.platform(call))
        }
        let title = (i.showTitles ? i.nextTitle?.display : nil)
        // A flight never gets the meeting-soon screen: it keeps its own next screen to the end.
        if let next = i.next, next.flight == nil {
            let left = next.start.timeIntervalSince(i.now)
            if left > 0 && left <= i.soonWindow {
                let minutes = max(1, Int((left / 60).rounded(.up)))
                let icon = t.icons["soon"] != nil ? "soon" : next.platform.rawValue
                return SignScreen(kind: .soon, icon: icon,
                                  line1: fillTemplate(turn(t.text.soon, i), ["minutes": "\(minutes)"]).uppercased(), color1: c.soon,
                                  line2: (title ?? next.platform.signLabel).uppercased(), color2: c.title, blink1: true,
                                  textXOverride: textX(t, "soon"))
            }
        }
        if i.focus.isOn && i.showFocus {
            if i.focus.isDoNotDisturb {
                return SignScreen(kind: .focus, icon: t.icons["dnd"] != nil ? "dnd" : "focus", line1: turn(t.text.dnd1, i).uppercased(),
                                  color1: c.focus, line2: turn(t.text.dnd2, i).uppercased(), color2: c.focus2 ?? c.focus,
                                  textXOverride: textX(t, "dnd"))
            }
            return SignScreen(kind: .focus, icon: "focus", line1: turn(t.text.focus, i).uppercased(), color1: c.focus,
                              line2: i.focus.name.uppercased(), color2: c.focus2 ?? c.focus)
        }
        if let next = i.next, i.showNext, next.start.timeIntervalSince(i.now) <= i.nextWindow {
            if let flight = next.flight { return self.flight(i, next, flight) }
            return SignScreen(kind: .next, icon: t.icons["next"] != nil ? "next" : next.platform.rawValue,
                              line1: fillTemplate(turn(t.text.next, i), ["time": clock(next.start)]).uppercased(), color1: c.next,
                              line2: (title ?? next.platform.signLabel).uppercased(), color2: c.title,
                              textXOverride: textX(t, "next"))
        }
        return idle(i)
    }

    /// The next screen for a flight: the theme's words with the time it leaves, then the route
    /// and flight number taking turns (with titles on; "FLIGHT" with them off).
    static func flight(_ i: SignInput, _ m: Meeting, _ f: Flight) -> SignScreen {
        let t = i.theme, c = t.colors
        let labels = i.showTitles ? [f.route, f.number].compactMap { $0 } : []
        let line2 = labels.isEmpty ? (i.showTitles ? i.nextTitle?.display ?? "" : "") : turn(labels, i)
        return SignScreen(kind: .next, icon: "flight",
                          line1: fillTemplate(turn(t.text.flight, i), ["time": clock(m.start)]).uppercased(), color1: c.next,
                          line2: (line2.isEmpty ? "FLIGHT" : line2).uppercased(), color2: c.title, textXOverride: textX(t, "flight"))
    }

    /// The turn of a screen's words showing now: the second of two every other beat.
    static func turn(_ words: [String], _ i: SignInput) -> String {
        words.isEmpty ? "" : words[(i.alternate ? 1 : 0) % words.count]
    }

    /// Where the words start beside a theme's own icon for `screen` (next, soon, dnd, flight):
    /// 2 pixels right of an icon narrower than 16 pixels, so it leaves the words more room.
    /// Nil keeps the usual place (18).
    public static func textX(_ t: SignTheme, _ screen: String) -> Int? {
        guard SignTheme.narrowIconScreens.contains(screen), let name = t.icons[screen],
              let width = t.images[name]?.width, width < 16 else { return nil }
        return width + 2
    }

    static func alert(_ t: SignTheme, level: String, label: String) -> SignScreen {
        var a = t.alert
        // With no page title, a "{label}" turn would only repeat the severity: drop it, and the
        // matching turn of any list that moves in step with it.
        if label == level {
            let lists = [a.line1.count, a.line2.count, a.colors1.count, a.colors2.count].filter { $0 > 1 }
            let lockstep = Set(lists).count == 1
            let drop = Set((a.line1.enumerated().filter { $0.element == "{label}" } + a.line2.enumerated().filter { $0.element == "{label}" })
                .map(\.offset))
            func cut<T>(_ list: [T], _ isLabel: (T) -> Bool) -> [T] {
                lockstep && list.count == lists.first
                    ? list.enumerated().filter { !drop.contains($0.offset) }.map(\.element)
                    : list.filter { !isLabel($0) }
            }
            a.line1 = cut(a.line1) { $0 == "{label}" }
            a.line2 = cut(a.line2) { $0 == "{label}" }
            a.colors1 = cut(a.colors1) { _ in false }
            a.colors2 = cut(a.colors2) { _ in false }
            if a.line1.isEmpty { a.line1 = ["{level}"] }
        }
        let values = ["level": level, "label": label]
        let l1 = a.line1.map { fillTemplate($0, values).uppercased() }
        let l2 = a.line2.map { fillTemplate($0, values).uppercased() }
        var s = SignScreen(kind: .alert, icon: a.icon == nil ? nil : "alert", line1: l1.first ?? "", color1: a.color1,
                           line2: l2.first ?? "", color2: a.color2)
        s.line1Cycle = l1.count > 1 ? l1 : []
        s.line2Cycle = l2.count > 1 ? l2 : []
        s.color1Cycle = a.colors1.count > 1 ? a.colors1 : []
        s.color2Cycle = a.colors2.count > 1 ? a.colors2 : []
        s.singleLine = l2.isEmpty
        s.cycleSeconds = a.cycleSeconds
        s.effect = a.effect
        return s
    }

    /// What to leave on the bar when the Mac goes to sleep or quits: the theme's idle screen
    /// without the clock, which would stop.
    public static func away(_ i: SignInput) -> SignScreen {
        var s = idle(i)
        let tag = (i.idleTag.isEmpty ? i.theme.text.tag : i.idleTag).uppercased()
        var cycle = i.theme.text.idle2.filter { !$0.contains("{clock}") }
            .map { fillTemplate($0, ["tag": tag, "clock": ""]).uppercased() }.filter { !$0.isEmpty }
        if cycle.isEmpty, !tag.isEmpty { cycle = [tag] }
        s.line2 = cycle.first ?? ""
        s.line2Cycle = cycle.count > 1 ? cycle : []
        return s
    }

    /// `clockText` stands in for the time (On Air Home's look marks where the live clock goes).
    static func idle(_ i: SignInput, clock clockText: String? = nil) -> SignScreen {
        let t = i.theme
        let tag = (i.idleTag.isEmpty ? t.text.tag : i.idleTag).uppercased()
        let words = (i.idleText.isEmpty ? t.text.idle1 : i.idleText).uppercased()
        let time = clockText ?? clock(i.now)
        let values = ["clock": time, "tag": tag]
        var cycle = t.text.idle2.map { fillTemplate($0, values).uppercased() }.filter { !$0.isEmpty }
        if cycle.isEmpty { cycle = [time] }
        let icon: String? = i.customIdleIcon ? "idle" : (t.idle.icon == nil ? nil : "idle")
        var s = SignScreen(kind: .idle, icon: icon, line1: words, color1: t.colors.idle1,
                           line2: cycle[0], color2: t.colors.idle2)
        s.line2Cycle = cycle.count > 1 ? cycle : []
        s.cycleSeconds = t.idle.cycleSeconds
        s.effect = t.idle.effect
        if !i.customIdleIcon {   // the theme's layout fits the theme's own art
            s.textXOverride = t.idle.textX
            s.line2X = t.idle.line2X
            s.line2Width = t.idle.line2Width
            s.sprites = t.idle.sprites.map { SignSprite(frames: $0.frames, x: $0.x, y: $0.y) }
        }
        return s
    }

    /// The bar's draw priority for each screen. A call, the 3-minute warning and a page beat a
    /// status set with the bar's Draw tool (55 since firmware 1.6.1); the calmer screens stay
    /// under it, so a status set by hand wins when you're not on a call. All stay below the
    /// tour's 90. On Air Home draws at 20.
    public static func priority(for kind: SignScreen.Kind) -> Int {
        switch kind {
        case .onAir, .soon, .alert: return 60
        case .off, .focus, .next, .idle, .guest: return 50
        }
    }

    /// The JSON body for POST /api/display/draw. Nil means "clear the screen".
    /// The priority defaults to the screen's own (`priority(for:)`).
    public static func drawPayload(_ s: SignScreen, application: String, priority: Int? = nil) -> [String: Any]? {
        let priority = priority ?? Self.priority(for: s.kind)
        guard s.kind != .off else { return nil }
        var elements: [[String: Any]] = []
        if let icon = s.icon {
            elements.append(["id": "icon", "type": "image", "path": "\(icon).png", "x": 0, "y": 0, "display": "front"])
        }
        for (n, sprite) in s.sprites.enumerated() {
            elements.append(["id": "sprite\(n)", "type": "image", "path": "\(sprite.name).png",
                             "x": sprite.x, "y": sprite.y, "display": "front"])
        }
        func line(_ id: String, _ text: String, _ color: RGB, _ x: Int, _ y: Int, _ width: Int, _ scroll: Bool) -> [String: Any] {
            var element: [String: Any] = ["id": id, "type": "text", "text": text, "font": "small", "color": color.busyHex,
                                          "x": x, "y": y, "width": width, "display": "front"]
            if scroll { element["scroll_rate"] = 20; element["scroll_start_delay"] = 1200; element["scroll_repeat_delay"] = 800 }
            return element
        }
        elements.append(line("line1", s.line1, s.color1, s.textX, s.singleLine ? SignGeometry.singleLineY : SignGeometry.line1Y,
                             s.textWidth, s.scroll1))
        if !s.singleLine {
            elements.append(line("line2", s.line2, s.color2, s.line2Left, SignGeometry.line2Y, s.line2Span, s.scroll2))
        }
        return ["application_name": application, "priority": priority, "elements": elements]
    }

    /// Live screens expire on the bar this long after the Mac's last redraw, so a Mac that dies
    /// leaves no stale ON AIR, and On Air Home (Mac-off mode) gets the screen as it takes over.
    public static let liveTimeout = Int(BarHome.offlineAfter)
    /// On Air redraws an unchanged screen this often, which restarts its timeout.
    public static let refreshSeconds: TimeInterval = 60

    /// Sets `timeout` on every element; nil removes it (the screen stays until replaced).
    public static func withTimeout(_ payload: [String: Any], seconds: Int?) -> [String: Any] {
        var p = payload
        if let elements = p["elements"] as? [[String: Any]] {
            p["elements"] = elements.map { e in
                var e = e
                if let seconds { e["timeout"] = seconds } else { e.removeValue(forKey: "timeout") }
                return e
            }
        }
        return p
    }

    /// What a draw put on the bar under one element id: its type, and its file for an image or
    /// an animation.
    public struct DrawnElement: Equatable {
        public var type: String
        public var path: String?
        public init(type: String, path: String? = nil) { self.type = type; self.path = path }
    }

    /// Each element's id, type and file, to take down later what a new draw drops.
    public static func drawnElements(_ payload: [String: Any]) -> [String: DrawnElement] {
        var out: [String: DrawnElement] = [:]
        for e in (payload["elements"] as? [[String: Any]]) ?? [] {
            if let id = e["id"] as? String, let type = e["type"] as? String {
                out[id] = DrawnElement(type: type, path: e["path"] as? String)
            }
        }
        return out
    }

    /// Adds the earlier draw's elements (`previous`) that this one drops, each with a
    /// `display_until` in the past: the bar deletes those in the same draw (canvas.c,
    /// canvas_element_update), so On Air needs no clear first and the screen is never empty
    /// between two of its screens. Apply after `withTimeout`: an element can't have both.
    /// A dropped image names the file it was drawn with: firmware 1.6.2 decodes an image
    /// element's file even to delete it, and rejects the whole draw (400) for a missing one.
    public static func withRemovals(_ payload: [String: Any], previous: [String: DrawnElement]) -> [String: Any] {
        var p = payload
        var elements = (payload["elements"] as? [[String: Any]]) ?? []
        let kept = drawnElements(payload)
        for (id, was) in previous.sorted(by: { $0.key < $1.key }) where kept[id] == nil {
            var e: [String: Any] = ["id": id, "type": was.type, "display_until": "1", "display": "front"]
            switch was.type {   // the fields the bar's parser needs for each type
            case "text": e["text"] = " "; e["font"] = "small"
            case "image":
                guard let path = was.path else { continue }   // never drawn without one
                e["path"] = path
            case "animation": e["path"] = "gone.anim"   // 1.6.2 lets this through its checks (probe, 2026-12-16)
            default: continue   // On Air draws no other types
            }
            elements.append(e)
        }
        p["elements"] = elements
        return p
    }

    /// Whether to send the screen again: it changed, or `refreshSeconds` have passed.
    public static func redrawDue(last: (key: String, at: Date)?, key: String, now: Date) -> Bool {
        guard let last, last.key == key else { return true }
        return now.timeIntervalSince(last.at) >= refreshSeconds
    }
}

public enum Theme {
    public static func color(for platform: Platform) -> RGB {
        switch platform {
        case .zoom: return RGB(0x6FA8FF)
        case .teams: return RGB(0x9B9DF5)
        case .meet: return RGB(0x34D058)
        case .slack: return RGB(0xE8B4E8)
        case .facetime: return RGB(0x34C759)
        case .other: return .grey
        }
    }
}

/// A small image with transparency: 16 x 16 for icons, other sizes for screen blocks.
public struct PixelIcon: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let pixels: [RGB?]   // row by row, width * height entries

    public init(rows: [String], palette: [Character: RGB], width: Int = 16, height: Int = 16) {
        var out: [RGB?] = []
        for row in rows.prefix(height) {
            let chars = Array(row.padding(toLength: width, withPad: ".", startingAt: 0).prefix(width))
            out += chars.map { palette[$0] }
        }
        while out.count < width * height { out.append(nil) }
        self.width = width
        self.height = height
        pixels = out
    }

    public init(pixels: [RGB?], width: Int = 16, height: Int = 16) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public func pixel(_ x: Int, _ y: Int) -> RGB? {
        guard (0..<width).contains(x), (0..<height).contains(y) else { return nil }
        return pixels[y * width + x]
    }

    public func png() -> Data? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for (i, px) in pixels.enumerated() {
            guard let px else { continue }
            bytes[i * 4] = px.r; bytes[i * 4 + 1] = px.g; bytes[i * 4 + 2] = px.b; bytes[i * 4 + 3] = 255
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// Loads any image file and shrinks it to 16 x 16 (for a custom idle icon).
    public static func load(from url: URL) -> PixelIcon? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        var bytes = [UInt8](repeating: 0, count: 16 * 16 * 4)
        guard let ctx = CGContext(data: &bytes, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        var pixels: [RGB?] = []
        for i in 0..<256 {
            let a = bytes[i * 4 + 3]
            pixels.append(a < 64 ? nil : RGB(r: bytes[i * 4], g: bytes[i * 4 + 1], b: bytes[i * 4 + 2]))
        }
        return PixelIcon(pixels: pixels)
    }
}

/// Original 16 x 16 icons drawn for this project (generic glyphs in each app's colour).
public enum SignIcons {
    /// A rounded square in the app's colour with the glyph on it. With a `shape` (a theme's), the
    /// shape's white pixels take the colour, its other colours stay, and the glyph is cut to it.
    /// A black glyph is cut out of the badge.
    static func badge(_ background: RGB, glyph: [String], glyphColor: RGB = .white, shape: PixelIcon? = nil) -> PixelIcon {
        let black = RGB(0), white = RGB(0xFFFFFF)
        let ink: RGB? = glyphColor == black ? nil : glyphColor
        guard let shape else {
            let frame = ["..xxxxxxxxxxxx..", ".xxxxxxxxxxxxxx."] + Array(repeating: "xxxxxxxxxxxxxxxx", count: 12)
                + [".xxxxxxxxxxxxxx.", "..xxxxxxxxxxxx.."]
            var pixels: [RGB?] = []
            for (y, row) in frame.enumerated() {
                let g = Array(glyph[y].padding(toLength: 16, withPad: ".", startingAt: 0))
                for (x, c) in row.enumerated() { pixels.append(g[x] == "#" ? ink : c == "x" ? background : nil) }
            }
            return PixelIcon(pixels: pixels)
        }
        var pixels: [RGB?] = []
        for y in 0..<16 {
            let g = Array(glyph[y].padding(toLength: 16, withPad: ".", startingAt: 0))
            for x in 0..<16 {
                guard let p = shape.pixel(x, y) else { pixels.append(nil); continue }
                pixels.append(g[x] == "#" ? ink : p == white ? background : p)
            }
        }
        return PixelIcon(pixels: pixels)
    }

    static let camera = [
        "", "", "", "",
        "..########....#.",
        "..########...##.",
        "..########..###.",
        "..##########.##.",
        "..##########.##.",
        "..########..###.",
        "..########...##.",
        "..########....#.",
        "", "", "", "",
    ]
    static let letterT = [
        "", "", "", "",
        "...##########...",
        "...##########...",
        "......####......",
        "......####......",
        "......####......",
        "......####......",
        "......####......",
        "......####......",
        "", "", "", "",
    ]
    static let headphones = [
        "", "",
        ".....######.....",
        "...##......##...",
        "..##........##..",
        "..#..........#..",
        "..#..........#..",
        ".###........###.",
        ".###........###.",
        ".###........###.",
        ".###........###.",
        "..##........##..",
        "", "", "", "",
    ]
    static let calendar = [
        "", "",
        "....#......#....",
        "..############..",
        "..############..",
        "..#..........#..",
        "..#.##.##.##.#..",
        "..#..........#..",
        "..#.##.##.##.#..",
        "..#..........#..",
        "..#.##.##....#..",
        "..############..",
        "", "", "", "",
    ]

    /// An airliner seen from above, nose up.
    static let plane = [
        "", "",
        ".......##.......",
        "......####......",
        "......####......",
        ".....######.....",
        "...##########...",
        ".##############.",
        ".###..####..###.",
        "......####......",
        "......####......",
        ".....######.....",
        "....###..###....",
        "", "", "",
    ]

    /// A car, nose right, for the Uber ride screen.
    static let car = [
        "",
        "",
        "",
        "",
        ".....######.....",
        "...##########...",
        "..##..####..##..",
        ".###..####..###.",
        "################",
        "################",
        ".##..........##.",
        "..##........##..",
        "...########.....",
        "",
        "",
        "",
    ]

    /// Each badge's colour and glyph: the apps, and "flight" and "uber" for their screens.
    static let apps: [(String, RGB, [String])] = [
        ("zoom", RGB(0x2D7CFF), camera), ("teams", RGB(0x6264D9), letterT), ("slack", RGB(0x611F69), headphones),
        ("meet", RGB(0x00897B), camera), ("facetime", RGB(0x34C759), camera),
        ("other", RGB(0x6E6E73), calendar), ("flight", RGB(0x1C6FB8), plane), ("uber", RGB(0x292929), car),
    ]

    public static let all: [String: PixelIcon] = {
        var out = Dictionary(uniqueKeysWithValues: apps.map { ($0.0, badge($0.1, glyph: $0.2)) })
        out["focus"] = moon
        out["craft"] = craft
        return out
    }()

    /// An airliner from the side, nose right: what moves along the route while a flight is in the
    /// air (On Air Home's live flight screen). main.js has the same rows for when there's no look.
    static let craft = PixelIcon(rows: [
            "#........",
            "##.......",
            "#########",
            ".#######.",
            "...##....",
        ], palette: ["#": RGB(0xF4F4F4)], width: 9, height: 5)

    static let moon = PixelIcon(rows: [
            "", "",
            ".......####.....",
            ".....###........",
            "....###.........",
            "...###..........",
            "...###..........",
            "...###..........",
            "...####.........",
            "....####.....#..",
            ".....#########..",
            ".......#####....",
            "", "", "", "",
        ], palette: ["#": RGB(0x8E8CFF)])

    /// The icons for a theme: the app badges, the theme's art, the theme's idle icon as "idle",
    /// and the theme's tints. `customIdle` (the user's own image) wins over the theme's.
    public static func set(for theme: SignTheme, customIdle: PixelIcon? = nil) -> [String: PixelIcon] {
        var out = all
        let b = theme.badges
        if b.isSet {
            let shape = b.shape.flatMap { theme.images[$0] }
            for (name, color, glyph) in apps {
                out[name] = badge(b.platforms[name] ?? b.background ?? color, glyph: glyph, glyphColor: b.glyph ?? .white, shape: shape)
            }
        }
        for (name, color) in theme.tints { if let icon = out[name] { out[name] = icon.tinted(color) } }
        for (name, image) in theme.images { out[name] = image }
        for (screen, name) in theme.icons { if let image = theme.images[name] { out[screen] = image } }
        if let name = theme.alert.icon, let image = theme.images[name] { out["alert"] = image }
        if let customIdle { out["idle"] = customIdle }
        else if let name = theme.idle.icon, let image = theme.images[name] { out["idle"] = image }
        return out
    }
}

/// A 5 x 7 LED font, used for the on-screen preview (the device draws text with its own fonts).
public enum PixelFont {
    static let glyphs: [Character: [String]] = [
        "A": [".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
        "B": ["####.", "#...#", "#...#", "####.", "#...#", "#...#", "####."],
        "C": [".###.", "#...#", "#....", "#....", "#....", "#...#", ".###."],
        "D": ["####.", "#...#", "#...#", "#...#", "#...#", "#...#", "####."],
        "E": ["#####", "#....", "#....", "####.", "#....", "#....", "#####"],
        "F": ["#####", "#....", "#....", "####.", "#....", "#....", "#...."],
        "G": [".###.", "#...#", "#....", "#.###", "#...#", "#...#", ".###."],
        "H": ["#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
        "I": ["###", ".#.", ".#.", ".#.", ".#.", ".#.", "###"],
        "J": ["..###", "...#.", "...#.", "...#.", "...#.", "#..#.", ".##.."],
        "K": ["#...#", "#..#.", "#.#..", "##...", "#.#..", "#..#.", "#...#"],
        "L": ["#....", "#....", "#....", "#....", "#....", "#....", "#####"],
        "M": ["#...#", "##.##", "#.#.#", "#.#.#", "#...#", "#...#", "#...#"],
        "N": ["#...#", "#...#", "##..#", "#.#.#", "#..##", "#...#", "#...#"],
        "O": [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
        "P": ["####.", "#...#", "#...#", "####.", "#....", "#....", "#...."],
        "Q": [".###.", "#...#", "#...#", "#...#", "#.#.#", "#..#.", ".##.#"],
        "R": ["####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"],
        "S": [".####", "#....", "#....", ".###.", "....#", "....#", "####."],
        "T": ["#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."],
        "U": ["#...#", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
        "V": ["#...#", "#...#", "#...#", "#...#", "#...#", ".#.#.", "..#.."],
        "W": ["#...#", "#...#", "#...#", "#.#.#", "#.#.#", "#.#.#", ".#.#."],
        "X": ["#...#", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", "#...#"],
        "Y": ["#...#", "#...#", ".#.#.", "..#..", "..#..", "..#..", "..#.."],
        "Z": ["#####", "....#", "...#.", "..#..", ".#...", "#....", "#####"],
        "0": [".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."],
        "1": [".#.", "##.", ".#.", ".#.", ".#.", ".#.", "###"],
        "2": [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"],
        "3": ["#####", "...#.", "..#..", "...#.", "....#", "#...#", ".###."],
        "4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
        "5": ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
        "6": ["..##.", ".#...", "#....", "####.", "#...#", "#...#", ".###."],
        "7": ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."],
        "8": [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
        "9": [".###.", "#...#", "#...#", ".####", "....#", "...#.", ".##.."],
        ":": [".", ".", "#", ".", "#", ".", "."],
        "-": ["...", "...", "...", "###", "...", "...", "..."],
        "&": [".##..", "#..#.", "#.#..", ".#...", "#.#.#", "#..#.", ".##.#"],
        ".": [".", ".", ".", ".", ".", ".", "#"],
        ",": ["..", "..", "..", "..", "..", ".#", "#."],
        "'": ["#", "#", ".", ".", ".", ".", "."],
        "/": ["....#", "...#.", "...#.", "..#..", ".#...", ".#...", "#...."],
        "+": [".....", "..#..", "..#..", "#####", "..#..", "..#..", "....."],
        " ": ["..", "..", "..", "..", "..", "..", ".."],
        "?": [".###.", "#...#", "....#", "...#.", "..#..", ".....", "..#.."],
    ]

    static func glyph(_ c: Character) -> [String] {
        glyphs[Character(c.uppercased())] ?? glyphs["?"]!
    }

    public static func width(of text: String) -> Int {
        var w = 0
        for (i, c) in text.enumerated() { w += glyph(c)[0].count + (i > 0 ? 1 : 0) }
        return w
    }

    static func draw(_ text: String, x: Int, y: Int, color: RGB, clip: ClosedRange<Int>, into px: inout [RGB?]) {
        var cx = x
        for c in text {
            let g = glyph(c)
            for (row, line) in g.enumerated() {
                for (col, ch) in line.enumerated() where ch == "#" {
                    let X = cx + col, Y = y + row
                    if clip.contains(X), (0..<SignGeometry.height).contains(Y) { px[Y * SignGeometry.width + X] = color }
                }
            }
            cx += g[0].count + 1
        }
    }
}

/// Draws a SignScreen into 72 x 16 pixels for the app's preview.
public enum SignRenderer {
    /// `phase` is seconds since the screen appeared; it drives scrolling and blinking.
    public static func render(_ s: SignScreen, icons: [String: PixelIcon], phase: TimeInterval) -> [RGB?] {
        var px = [RGB?](repeating: nil, count: SignGeometry.width * SignGeometry.height)
        guard s.kind != .off else { return px }
        guard s.effect == nil else { return renderOverEffect(s, icons: icons, phase: phase) }
        func paste(_ image: PixelIcon, at ox: Int, _ oy: Int) {
            for y in 0..<image.height {
                for x in 0..<image.width {
                    let X = ox + x, Y = oy + y
                    guard (0..<SignGeometry.width).contains(X), (0..<SignGeometry.height).contains(Y),
                          let c = image.pixel(x, y) else { continue }
                    px[Y * SignGeometry.width + X] = c
                }
            }
        }
        if let name = s.icon, let icon = icons[name] { paste(icon, at: 0, 0) }
        let step = Int(max(0, phase) / s.cycleSeconds)
        for sprite in s.sprites where !sprite.frames.isEmpty {
            let frame = s.spriteFPS.map { Int(max(0, phase) * $0) } ?? step
            if let image = icons[sprite.frames[frame % sprite.frames.count]] { paste(image, at: sprite.x, sprite.y) }
        }
        func drawLine(_ text: String, x left: Int, width: Int, y: Int, color: RGB, scroll: Bool) {
            let clip = left...(left + width - 1)
            guard scroll else {
                let x = left + max(0, (width - PixelFont.width(of: text)) / 2)
                PixelFont.draw(text, x: x, y: y, color: color, clip: clip, into: &px)
                return
            }
            let w = PixelFont.width(of: text), gap = 18, hold = 1.2, speed = 18.0
            let period = Double(w + gap) / speed + hold
            let p = phase.truncatingRemainder(dividingBy: period)
            let offset = p < hold ? 0 : Int((p - hold) * speed)
            PixelFont.draw(text, x: left - offset, y: y, color: color, clip: clip, into: &px)
            PixelFont.draw(text, x: left - offset + w + gap, y: y, color: color, clip: clip, into: &px)
        }
        if !(s.blink1 && Int(phase * 2) % 2 == 1) {
            drawLine(s.line1(at: phase), x: s.textX, width: s.textWidth,
                     y: s.singleLine ? SignGeometry.singleLineY : SignGeometry.line1Y, color: s.color1(at: phase), scroll: s.scroll1)
        }
        if !s.singleLine {
            drawLine(s.line2(at: phase), x: s.line2Left, width: s.line2Span, y: SignGeometry.line2Y, color: s.color2(at: phase), scroll: s.scroll2)
        }
        return px
    }

    /// The effect first, then a one-pixel dark edge around the art and the words, so they stay
    /// readable over the motion.
    static func renderOverEffect(_ s: SignScreen, icons: [String: PixelIcon], phase: TimeInterval) -> [RGB?] {
        let W = SignGeometry.width, H = SignGeometry.height
        if let e = s.effect, Effects.ownsScreen(e, phase: phase) {
            var px = [RGB?](repeating: nil, count: W * H)
            Effects.draw(e, phase: phase, into: &px)
            return px
        }
        var top = s
        top.effect = nil
        // Effects with a flare (alerts) dim the words between flares.
        let level = s.effect.map { Effects.textLevel($0, phase: phase) } ?? 1
        if level < 1 {
            top.color1 = top.color1.scaled(level); top.color2 = top.color2.scaled(level)
            top.color1Cycle = top.color1Cycle.map { $0.scaled(level) }; top.color2Cycle = top.color2Cycle.map { $0.scaled(level) }
        }
        let fore = render(top, icons: icons, phase: phase)
        var px = [RGB?](repeating: nil, count: W * H)
        if let e = s.effect { Effects.draw(e, phase: phase, into: &px) }
        for y in 0..<H {
            for x in 0..<W where fore[y * W + x] != nil {
                for dy in -1...1 { for dx in -1...1 {
                    let X = x + dx, Y = y + dy
                    if (0..<W).contains(X), (0..<H).contains(Y) { px[Y * W + X] = nil }
                } }
            }
        }
        for i in 0..<(W * H) where fore[i] != nil { px[i] = fore[i] }
        return px
    }

    /// One loop of an animated screen, for the bar's .anim player.
    public static func frames(_ s: SignScreen, icons: [String: PixelIcon], fps: Int) -> [[RGB?]] {
        let count = max(1, Int((s.loopSeconds * Double(fps)).rounded()))
        return (0..<count).map { render(s, icons: icons, phase: Double($0) / Double(fps)) }
    }
}
