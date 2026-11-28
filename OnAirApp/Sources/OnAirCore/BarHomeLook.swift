import CryptoKit
import Foundation

/// Mac-off mode: the current theme's idle screen, for On Air Home to show while the Mac is off.
///
/// On Air uploads the files into the app's own folder on the bar (`/ext/user_assets/<app id>/`,
/// where the app's draws find them by relative path) and describes them in state.json's `look`.
/// The idle screen and the away screen are the same screen in On Air (SignPlanner.plan), so one
/// look serves both.
///
/// - `anim`: an idle screen that moves (an effect, turns on line 2, or art with frames). `bg.anim`
///   is that screen with the clock's turns left blank. Each clock character has its own small
///   transparent `.anim` (`g<char code>.anim`), the same length as `bg.anim`: it shows the glyph
///   in the theme's font and colour (with the dark edge effects get) whenever the clock is on
///   screen in the real idle screen, and nothing otherwise. The app draws them all in one request,
///   so they play in step, and places the glyphs for the live time from `clock`.
/// - `elements`: an idle screen that doesn't move. On Air draws those as images and text, so the
///   app gets the same elements, with `{clock}` where the time goes, and the images beside them.
///
/// A clock that can't be placed this way (its turns differ, or line 2 scrolls) leaves the theme's
/// idle screen without the clock: what On Air leaves on the bar when the Mac sleeps.
public struct BarHomeLook {
    public enum Kind: String, Sendable { case anim, elements }

    public struct File: Equatable, Sendable {
        /// Inside a slot folder, such as "bg.anim".
        public let name: String
        public let data: Data
    }

    /// Where On Air's clock goes on line 2, and how wide each character is.
    public struct Clock: Equatable, Sendable {
        /// The clock's turn on line 2, upper case printable ASCII, with "{clock}" for the time.
        public let template: String
        /// Line 2's box: the text is centred in it, then each character follows the last with a
        /// one-pixel gap (SignRenderer, drawLine).
        public let x: Int, width: Int, y: Int
        /// Pixel width of every character the clock can show.
        public let widths: [Character: Int]
    }

    public let kind: Kind
    public let files: [File]
    public let clock: Clock?
    /// For `elements`: the draw elements, image paths relative to the slot folder.
    public let elements: [[String: Any]]
    /// Colours for the meeting screens (BUSY's #RRGGBBAA).
    public let colors: [String: String]
    /// Changes whenever anything the bar gets changes.
    public let key: String

    public static let fps = 8
    /// On Air's clock is "h:mm", 12-hour, without AM or PM (SignPlanner.clock).
    public static let h24 = false
    /// Two folders in turn, so a new look never overwrites the one the app may be playing.
    public static let slots = ["look-a/", "look-b/"]
    /// Written last in a slot: `{"key": ...}`, so On Air can tell what a slot holds.
    public static let marker = "look.json"
    /// Glyph files have this margin all round, for the dark edge.
    public static let pad = 1
    static let mark = "\u{1}"

    public static func glyphFile(_ c: Character) -> String { "g\(c.unicodeScalars.first!.value).anim" }

    /// state.json's `look` for the files in `dir` (one of `slots`).
    public func state(dir: String) -> [String: Any] {
        var out: [String: Any] = ["v": 1, "key": key, "dir": dir, "kind": kind.rawValue, "colors": colors,
                                  "h24": Self.h24]
        if let clock {
            out["clock"] = ["tpl": clock.template, "x": clock.x, "w": clock.width, "y": clock.y,
                            "g": Dictionary(uniqueKeysWithValues: clock.widths.map { (String($0.key), $0.value) })]
        }
        if kind == .elements {
            out["elements"] = elements.map { e -> [String: Any] in
                var e = e
                if let path = e["path"] as? String { e["path"] = dir + path }
                return e
            }
        }
        return out
    }

    /// The idle screen On Air would show for `input` (its theme, idle words, tag and icon), taken apart.
    public static func build(_ input: SignInput, icons: [String: PixelIcon]) -> BarHomeLook {
        let marked = SignPlanner.idle(input, clock: mark)
        let turns = marked.line2Cycle.isEmpty ? [marked.line2] : marked.line2Cycle
        let clockTurns = Set(turns.filter { $0.contains(mark) })
        let c = input.theme.colors
        let colors = ["onAir": c.onAir, "onAirUntil": c.onAirUntil, "soon": c.soon, "next": c.next, "title": c.title]
            .mapValues(\.busyHex)
        var files: [File] = []
        var elements: [[String: Any]] = []
        var clock: Clock?
        let kind: Kind = marked.isAnimated ? .anim : .elements

        if kind == .anim {
            var screen = marked
            if let turn = clockTurns.first, clockTurns.count == 1, case let widths = fits(marked, turn), !widths.isEmpty {
                clock = Clock(template: asciiTemplate(turn), x: marked.line2Left, width: marked.line2Span,
                              y: SignGeometry.line2Y, widths: widths)
                if marked.line2Cycle.isEmpty { screen.line2 = "" }
                else { screen.line2Cycle = marked.line2Cycle.map { $0.contains(mark) ? "" : $0 }; screen.line2 = screen.line2Cycle[0] }
            } else if !clockTurns.isEmpty {
                // shortcut: turns that differ, or a line 2 that scrolls, get no live clock; no built-in theme has either
                screen = SignPlanner.away(input)
            }
            let frames = SignRenderer.frames(screen, icons: icons, fps: fps)
            files.append(File(name: "bg.anim", data: BusyAnim.encode(frames: frames, fps: fps)))
            for ch in (clock?.widths.keys.sorted() ?? []) where ch != " " {
                files.append(File(name: glyphFile(ch), data: glyph(ch, on: marked, frames: frames.count)))
            }
        } else {
            // Still: the bar draws the words in its own font, so the app gets On Air's own elements.
            let payload = SignPlanner.drawPayload(marked, application: BarHome.appID, priority: 20)
            for var e in (payload?["elements"] as? [[String: Any]]) ?? [] {
                if let text = e["text"] as? String {
                    e["text"] = text.components(separatedBy: mark).map(asciiText).joined(separator: "{clock}")
                    if text.contains(mark) {   // the app decides whether the real time scrolls
                        for k in ["scroll_rate", "scroll_start_delay", "scroll_repeat_delay"] { e.removeValue(forKey: k) }
                    }
                }
                if let path = e["path"] as? String, let png = icons[String(path.dropLast(4))]?.png(),
                   !files.contains(where: { $0.name == path }) {
                    files.append(File(name: path, data: png))
                }
                elements.append(e)
            }
        }

        var hash = SHA256()
        let layout = BarHomeLook(kind: kind, files: [], clock: clock, elements: elements, colors: colors, key: "")
            .state(dir: "")
        hash.update(data: (try? JSONSerialization.data(withJSONObject: layout, options: [.sortedKeys])) ?? Data())
        for f in files { hash.update(data: Data(f.name.utf8)); hash.update(data: f.data) }
        let key = hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
        return BarHomeLook(kind: kind, files: files, clock: clock, elements: elements, colors: colors, key: key)
    }

    /// Every 12-hour time On Air shows, "1:00" to "12:59".
    static let allTimes: [String] = (1...12).flatMap { h in (0..<60).map { String(format: "%d:%02d", h, $0) } }

    /// The widths of the clock turn's characters, or none when some time would make line 2 scroll
    /// (scrolling text moves inside its turn, which glyphs at fixed places can't follow).
    static func fits(_ marked: SignScreen, _ turn: String) -> [Character: Int] {
        var probe = marked
        for time in allTimes {
            let text = turn.replacingOccurrences(of: mark, with: time)
            if marked.line2Cycle.isEmpty { probe.line2 = text } else { probe.line2Cycle = marked.line2Cycle.map { $0 == turn ? text : $0 } }
            if probe.scroll2 { return [:] }
        }
        var widths: [Character: Int] = [:]
        for ch in asciiTemplate(turn).replacingOccurrences(of: "{clock}", with: "") + "0123456789:" {
            widths[ch] = PixelFont.glyph(ch)[0].count
        }
        return widths
    }

    /// The clock turn with "{clock}" for the mark. A character the font lacks draws as "?" there
    /// too (PixelFont.glyph), so this changes no pixels and keeps state.json ASCII.
    static func asciiTemplate(_ turn: String) -> String {
        turn.components(separatedBy: mark)
            .map { part in String(part.map { ch -> Character in ch.isASCII && PixelFont.glyphs[ch] != nil ? ch : "?" }) }
            .joined(separator: "{clock}")
    }

    /// Words for the bar's own font: accents spelled in Latin letters, then printable ASCII only
    /// (a glyph the font lacks can reboot the bar, busybar-firmware #1130). Spaces are kept.
    static func asciiText(_ text: String) -> String {
        let latin = text.applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? text
        return String(String.UnicodeScalarView(latin.unicodeScalars.filter { (0x20...0x7E).contains($0.value) }))
    }

    /// One clock character over the whole loop: lit, in line 2's colour of the moment, while the
    /// real idle screen shows the clock; with the dark edge an effect gets (SignRenderer,
    /// renderOverEffect); clear everywhere else.
    static func glyph(_ ch: Character, on s: SignScreen, frames count: Int) -> Data {
        let rows = PixelFont.glyph(ch)
        let w = rows[0].count + 2 * pad, h = rows.count + 2 * pad
        var lit = [Bool](repeating: false, count: w * h)
        for (y, row) in rows.enumerated() { for (x, c) in row.enumerated() where c == "#" { lit[(y + pad) * w + x + pad] = true } }
        let frames: [[RGB?]] = (0..<count).map { n in
            let phase = Double(n) / Double(fps)
            var px = [RGB?](repeating: nil, count: w * h)
            guard s.line2(at: phase).contains(mark), !(s.effect.map { Effects.ownsScreen($0, phase: phase) } ?? false) else { return px }
            var color = s.color2(at: phase)
            if let e = s.effect { let level = Effects.textLevel(e, phase: phase); if level < 1 { color = color.scaled(level) } }
            for y in 0..<h {
                for x in 0..<w {
                    if lit[y * w + x] { px[y * w + x] = color; continue }
                    guard s.effect != nil else { continue }
                    let edge = (-1...1).contains { dy in (-1...1).contains { dx in
                        let X = x + dx, Y = y + dy
                        return (0..<w).contains(X) && (0..<h).contains(Y) && lit[Y * w + X]
                    } }
                    if edge { px[y * w + x] = RGB(r: 0, g: 0, b: 0) }
                }
            }
            return px
        }
        return BusyAnim.encode(frames: frames, width: w, height: h, fps: fps, transparent: true)
    }

    /// Where each character of `text` goes: the left edge of its glyph (without the margin).
    /// On Air Home does the same sum in main.js (`placeClock`).
    public static func place(_ text: String, in clock: Clock) -> [(Character, Int)] {
        let total = text.enumerated().reduce(0) { $0 + (clock.widths[$1.element] ?? 0) + ($1.offset > 0 ? 1 : 0) }
        var x = clock.x + max(0, (clock.width - total) / 2)
        var out: [(Character, Int)] = []
        for ch in text { out.append((ch, x)); x += (clock.widths[ch] ?? 0) + 1 }
        return out
    }
}
