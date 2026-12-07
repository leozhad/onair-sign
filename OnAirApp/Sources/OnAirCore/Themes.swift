import CoreGraphics
import Foundation
import ImageIO

/// A moving background for the idle screen. Every motion repeats exactly once per `loopSeconds`,
/// so the same frames loop seamlessly on the BUSY Bar.
public struct SignEffect: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable { case rain, scan, spotlight, streaks, pulse, barrel, grid }
    public var kind: Kind
    /// Brightest first.
    public var colors: [RGB]
    public var loopSeconds: Double = 6
    /// Rain: share of columns with a drop (0 to 1).
    public var density: Double = 0.5
    /// Spotlight: radius. Scan: trail length.
    public var size: Int = 3
    public var seed: UInt32 = 1

    public init(kind: Kind, colors: [RGB], loopSeconds: Double = 6, density: Double = 0.5, size: Int = 3, seed: UInt32 = 1) {
        self.kind = kind; self.colors = colors; self.loopSeconds = loopSeconds; self.density = density
        self.size = size; self.seed = seed
    }
}

/// A theme for the sign: colours, words, pixel art and the idle screen. Loaded from an open
/// JSON format (see docs/themes.md and Themes/theme.schema.json).
public struct SignTheme: Equatable, Sendable {
    public struct Colors: Equatable, Sendable {
        public var onAir = RGB.red, onAirUntil = RGB.grey, soon = RGB.amber, next = RGB.white
        public var title = RGB.titleBlue, focus = RGB.indigo, idle1 = RGB.lcarsOrange, idle2 = RGB.lcarsLilac
        /// Line 2 of Do Not Disturb and Focus; nil: the same as `focus`.
        public var focus2: RGB?
        public var platforms: [Platform: RGB] = [:]
        public init() {}
        public func platform(_ p: Platform) -> RGB { platforms[p] ?? Theme.color(for: p) }
    }

    /// The words. A screen's words are one or two turns: two take turns every few seconds (the
    /// same beat as ON AIR's TIL 9:30), the first turn first.
    public struct Text: Equatable, Sendable {
        public var onAir = ["ON AIR"], until = "TIL {time}", soon = ["IN {minutes} MIN"], next = ["NEXT {time}"]
        public var dnd1 = ["DO NOT"], dnd2 = ["DISTURB"], focus = ["FOCUS"]
        /// On Air Home's line 1 while a meeting is on and the Mac is off.
        public var meeting = ["IN MEETING"]
        /// The next screen for a flight ({time} is when it leaves), and On Air Home's screen during one.
        public var flight = ["DEP {time}"], inFlight = ["IN FLIGHT"]
        /// On Air Home's live flight screen (Home Assistant's flight.json): line 1 after landing,
        /// and when the flight is cancelled or diverted.
        public var landed = ["LANDED"], cancelled = ["CANCELED"], diverted = ["DIVERTED"]
        /// On Air Home's Uber ride screen after a LAX landing: line 2's theme word, and line 1
        /// while the driver comes ({time} is the pickup ETA) and once you're in the car ({time}
        /// is when you get home).
        public var uber = ["UBER RIDE"], uberPickup = ["PICKUP {time}"], uberHome = ["HOME {time}"]
        public var idle1 = "READY", idle2 = ["{clock}"], tag = ""
        public init() {}
    }

    public struct Sprite: Equatable, Sendable {
        public var frames: [String]
        public var x: Int
        public var y: Int
        public init(frames: [String], x: Int, y: Int) { self.frames = frames; self.x = x; self.y = y }
    }

    public struct Idle: Equatable, Sendable {
        /// Image name for the idle icon; nil for none.
        public var icon: String?
        public var textX: Int?
        public var line2X: Int?
        public var line2Width: Int?
        public var sprites: [Sprite] = []
        public var effect: SignEffect?
        /// How long each line-2 text and sprite frame stays up.
        public var cycleSeconds: Double = 3
        public init() {}
    }

    public struct Speech: Equatable, Sendable {
        /// {app}, {minutes}, {minuteWord}, {title} (which becomes " The title." or nothing).
        public var warning = "{app} in {minutes} {minuteWord}.{title}"
        /// Spoken once when a page alert starts. {level} is the alert's label, such as "Sev 2".
        public var alert = "Alert. You have a {level} page."
        public init() {}
    }

    /// The screen for a page alert (a Sev 2, say).
    public struct Alert: Equatable, Sendable {
        /// Line 1; a list takes turns. {level} fills in.
        public var line1 = ["ALERT"]
        /// Line 2; a list takes turns. Empty: one line in the middle of the screen.
        public var line2 = ["{level}"]
        public var color1 = RGB.red
        public var color2 = RGB.white
        /// Colours that take turns with the lines, when the theme gives lists.
        public var colors1: [RGB] = []
        public var colors2: [RGB] = []
        public var icon: String?
        public var cycleSeconds: Double = 1.5
        public var effect: SignEffect? = SignEffect(kind: .pulse, colors: [RGB(0x3A0000)], loopSeconds: 3)
        public init() {}
    }

    /// Recolours and reshapes the built-in app badges (Zoom, Teams and the rest, and the flight's).
    public struct Badges: Equatable, Sendable {
        public var background: RGB?
        public var glyph: RGB?
        /// One badge colour per app ("zoom", "flight", "uber"), over `background`.
        public var platforms: [String: RGB] = [:]
        /// An image for the badge's outline: its white pixels take the badge's colour, other
        /// colours stay, see-through stays see-through, and the glyph is cut to it.
        public var shape: String?
        public init() {}
        public var isSet: Bool { background != nil || glyph != nil || !platforms.isEmpty || shape != nil }
    }

    public var slug: String
    public var name: String
    public var emoji = ""
    public var description = ""
    public var credits = ""
    public var colors = Colors()
    public var text = Text()
    public var images: [String: PixelIcon] = [:]
    /// Recolours a single-colour built-in icon, by name ("focus").
    public var tints: [String: RGB] = [:]
    public var idle = Idle()
    public var alert = Alert()
    public var speech = Speech()
    /// Swaps a screen's icon for one of the theme's images: "focus", "dnd", "alert", "next",
    /// "soon", "flight", "uber", or an app ("zoom", "teams", "meet", "slack", "facetime", "other").
    /// "craft" is the small sprite that moves along the route on the live in-flight screen.
    public var icons: [String: String] = [:]
    /// Screens whose words start beside a narrow icon (see SignPlanner.textX).
    public static let narrowIconScreens: Set<String> = ["dnd", "next", "soon", "flight", "uber"]
    public var badges = Badges()
    /// Where it was installed from, for Update.
    public var sourceURL: URL?
    public var accent: RGB?
    public var isBuiltIn = false
    public var folder: URL?

    public init(slug: String, name: String) { self.slug = slug; self.name = name }

    /// Used when no theme file loads: plain colours, no art.
    public static let fallback = SignTheme(slug: "plain", name: "Plain")

    public var label: String { emoji.isEmpty ? name : "\(emoji) \(name)" }
}

public enum ThemeError: LocalizedError {
    case invalid(String)
    public var errorDescription: String? { if case .invalid(let s) = self { return s }; return nil }
}

/// Reads theme.json files.
public enum ThemeLoader {
    public static let formatVersion = 1
    /// In a theme folder: this copy is one of the app's own, and the app keeps it up to date.
    public static let builtInMarker = ".builtin.json"

    /// Copies the app's themes into the Themes folder, so they sit beside yours. A copy is
    /// refreshed when the app's build changes. A folder of yours with the same slug (no marker)
    /// is left alone, and wins.
    @discardableResult
    public static func syncBuiltIns(from bundled: URL, to folder: URL, build: String) -> [String] {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var copied: [String] = []
        let schema = bundled.appendingPathComponent("theme.schema.json")
        if fm.fileExists(atPath: schema.path) {
            let dest = folder.appendingPathComponent("theme.schema.json")
            if (try? Data(contentsOf: dest)) != (try? Data(contentsOf: schema)) {
                try? fm.removeItem(at: dest)
                try? fm.copyItem(at: schema, to: dest)
            }
        }
        guard let items = try? fm.contentsOfDirectory(at: bundled, includingPropertiesForKeys: nil) else { return [] }
        for item in items where fm.fileExists(atPath: item.appendingPathComponent("theme.json").path) {
            let dest = folder.appendingPathComponent(item.lastPathComponent, isDirectory: true)
            let marker = dest.appendingPathComponent(builtInMarker)
            if fm.fileExists(atPath: dest.path) {
                guard let data = try? Data(contentsOf: marker) else { continue }   // yours: leave it
                let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let same = (try? Data(contentsOf: dest.appendingPathComponent("theme.json")))
                    == (try? Data(contentsOf: item.appendingPathComponent("theme.json")))
                if info?["build"] as? String == build, same { continue }
                try? fm.removeItem(at: dest)
            }
            guard (try? fm.copyItem(at: item, to: dest)) != nil else { continue }
            let info: [String: Any] = [
                "builtIn": true, "build": build,
                "note": "A copy of one of On Air's built-in themes. On Air replaces it when it updates. To change it, copy the folder and give the copy its own slug.",
            ]
            try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]).write(to: marker)
            copied.append(item.lastPathComponent)
        }
        return copied
    }

    /// Loads every `<folder>/theme.json` (and loose `*.json` files) in a directory.
    public static func loadAll(in dir: URL, builtIn: Bool) -> (themes: [SignTheme], errors: [String]) {
        var themes: [SignTheme] = [], errors: [String] = []
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return ([], [])
        }
        for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            var isDir: ObjCBool = false
            fm.fileExists(atPath: item.path, isDirectory: &isDir)
            let file: URL
            if isDir.boolValue { file = item.appendingPathComponent("theme.json") }
            else if item.pathExtension == "json", item.lastPathComponent != "theme.schema.json" { file = item }
            else { continue }
            guard fm.fileExists(atPath: file.path) else { continue }
            do {
                var theme = try load(file)
                // A built-in theme's copy in the Themes folder carries a marker file.
                theme.isBuiltIn = builtIn || fm.fileExists(atPath: file.deletingLastPathComponent()
                    .appendingPathComponent(ThemeLoader.builtInMarker).path)
                let source = file.deletingLastPathComponent().appendingPathComponent(".source.json")
                if let data = try? Data(contentsOf: source),
                   let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let link = info["url"] as? String {
                    theme.sourceURL = URL(string: link)
                }
                themes.append(theme)
            } catch {
                errors.append("\(item.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return (themes, errors)
    }

    public static func load(_ file: URL) throws -> SignTheme {
        try parse(Data(contentsOf: file), folder: file.deletingLastPathComponent())
    }

    public static func parse(_ data: Data, folder: URL? = nil) throws -> SignTheme {
        guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ThemeError.invalid("not a JSON object")
        }
        // A Kiro Crew theme pack (theme.json beside variables.json): borrow its colours.
        if let folder, root["colors"] == nil, root["text"] == nil, root["idle"] == nil,
           let vars = try? Data(contentsOf: folder.appendingPathComponent("variables.json")),
           let mapped = kiroCrewPack(root, variables: vars) {
            root = mapped
        }
        guard let version = root["formatVersion"] as? Int else { throw ThemeError.invalid("formatVersion is missing") }
        guard version <= formatVersion else {
            throw ThemeError.invalid("formatVersion \(version) needs a newer On Air (this one reads \(formatVersion))")
        }
        guard let slug = root["slug"] as? String, !slug.isEmpty,
              slug.range(of: #"^[a-z0-9][a-z0-9-]*$"#, options: .regularExpression) != nil else {
            throw ThemeError.invalid("slug must be lower-case letters, digits and dashes")
        }
        guard let name = root["name"] as? String, !name.isEmpty else { throw ThemeError.invalid("name is missing") }

        var t = SignTheme(slug: slug, name: name)
        t.folder = folder
        t.emoji = root["emoji"] as? String ?? ""
        t.description = root["description"] as? String ?? ""
        t.credits = root["credits"] as? String ?? ""

        let palette = (root["palette"] as? [String: String]) ?? [:]
        func color(_ value: Any?, _ path: String) throws -> RGB? {
            guard let raw = value as? String else { return nil }
            var text = raw
            if text.hasPrefix("$") {
                guard let named = palette[String(text.dropFirst())] else { throw ThemeError.invalid("\(path): no palette colour \(text)") }
                text = named
            }
            guard let rgb = RGB(hex: text) else { throw ThemeError.invalid("\(path): \(raw) is not #RRGGBB") }
            return rgb
        }

        if let c = root["colors"] as? [String: Any] {
            func set(_ key: String, _ keyPath: WritableKeyPath<SignTheme.Colors, RGB>) throws {
                if let v = try color(c[key], "colors.\(key)") { t.colors[keyPath: keyPath] = v }
            }
            try set("onAir", \.onAir); try set("onAirUntil", \.onAirUntil); try set("soon", \.soon)
            try set("next", \.next); try set("title", \.title); try set("focus", \.focus)
            try set("idle1", \.idle1); try set("idle2", \.idle2)
            t.colors.focus2 = try color(c["focus2"], "colors.focus2")
            for (key, value) in (c["platforms"] as? [String: Any]) ?? [:] {
                if Platform.retired.contains(key) { continue }   // an older theme's colour for a retired app
                guard let p = Platform(rawValue: key) else { throw ThemeError.invalid("colors.platforms: unknown app \(key)") }
                t.colors.platforms[p] = try color(value, "colors.platforms.\(key)")
            }
        }

        if let x = root["text"] as? [String: Any] {
            func set(_ key: String, _ keyPath: WritableKeyPath<SignTheme.Text, String>) {
                if let v = x[key] as? String { t.text[keyPath: keyPath] = v }
            }
            // A screen's words: a string, or a list of one or two turns.
            func turns(_ key: String, _ keyPath: WritableKeyPath<SignTheme.Text, [String]>) throws {
                guard let v = x[key] else { return }
                if let one = v as? String { t.text[keyPath: keyPath] = [one]; return }
                guard let list = v as? [String], (1...2).contains(list.count) else {
                    throw ThemeError.invalid("text.\(key) must be a string, or a list of one or two")
                }
                t.text[keyPath: keyPath] = list
            }
            try turns("onAir", \.onAir); try turns("soon", \.soon); try turns("next", \.next)
            try turns("dnd1", \.dnd1); try turns("dnd2", \.dnd2); try turns("focus", \.focus)
            try turns("meeting", \.meeting); try turns("flight", \.flight); try turns("inFlight", \.inFlight)
            try turns("landed", \.landed); try turns("cancelled", \.cancelled); try turns("diverted", \.diverted)
            try turns("uber", \.uber); try turns("uberPickup", \.uberPickup); try turns("uberHome", \.uberHome)
            set("until", \.until); set("idle1", \.idle1); set("tag", \.tag)
            if let v = x["idle2"] as? String { t.text.idle2 = [v] }
            if let v = x["idle2"] as? [String], !v.isEmpty { t.text.idle2 = v }
        }

        for (key, value) in (root["images"] as? [String: Any]) ?? [:] {
            guard let spec = value as? [String: Any] else { throw ThemeError.invalid("images.\(key) must be an object") }
            t.images[key] = try image(spec, path: "images.\(key)", folder: folder, color: color)
        }
        for (key, value) in (root["tints"] as? [String: Any]) ?? [:] {
            t.tints[key] = try color(value, "tints.\(key)")
        }

        if let i = root["idle"] as? [String: Any] {
            if i.keys.contains("icon") {
                let name = i["icon"] as? String
                if let name, t.images[name] == nil { throw ThemeError.invalid("idle.icon: no image \(name)") }
                t.idle.icon = name
            }
            t.idle.textX = i["textX"] as? Int
            if let l2 = i["line2"] as? [String: Any] {
                t.idle.line2X = l2["x"] as? Int
                t.idle.line2Width = l2["width"] as? Int
            }
            if let s = i["cycleSeconds"] as? Double, s >= 0.5 { t.idle.cycleSeconds = s }
            for (n, value) in ((i["sprites"] as? [[String: Any]]) ?? []).enumerated() {
                var frames = (value["frames"] as? [String]) ?? []
                if let one = value["image"] as? String { frames = [one] }
                guard !frames.isEmpty, let x = value["x"] as? Int, let y = value["y"] as? Int else {
                    throw ThemeError.invalid("idle.sprites[\(n)] needs image (or frames), x and y")
                }
                for f in frames where t.images[f] == nil { throw ThemeError.invalid("idle.sprites[\(n)]: no image \(f)") }
                t.idle.sprites.append(.init(frames: frames, x: x, y: y))
            }
            if let e = i["effect"] as? [String: Any] { t.idle.effect = try effect(e, path: "idle.effect", color: color) }
        }

        if let s = root["speech"] as? [String: Any] {
            if let w = s["warning"] as? String, !w.isEmpty { t.speech.warning = w }
            if let w = s["alert"] as? String, !w.isEmpty { t.speech.alert = w }
        }
        if let app = root["app"] as? [String: Any] { t.accent = try color(app["accent"], "app.accent") }

        let screens = ["focus", "dnd", "alert", "next", "soon", "flight", "uber", "craft"] + Platform.allCases.map(\.rawValue)
        for (key, value) in (root["icons"] as? [String: Any]) ?? [:] {
            guard screens.contains(key) else { throw ThemeError.invalid("icons: \(key) isn't one of \(screens)") }
            guard let name = value as? String, let image = t.images[name] else { throw ThemeError.invalid("icons.\(key): no such image") }
            if key == "craft", image.width > 12 || image.height > 7 {
                throw ThemeError.invalid("icons.craft: \(name) is \(image.width) x \(image.height); the route has room for 12 x 7")
            }
            t.icons[key] = name
        }
        if let b = root["badges"] as? [String: Any] {
            t.badges.background = try color(b["background"], "badges.background")
            t.badges.glyph = try color(b["glyph"], "badges.glyph")
            let apps = Platform.allCases.map(\.rawValue) + ["flight", "uber"]
            for (key, value) in (b["platforms"] as? [String: Any]) ?? [:] {
                guard apps.contains(key) else { throw ThemeError.invalid("badges.platforms: \(key) isn't one of \(apps)") }
                t.badges.platforms[key] = try color(value, "badges.platforms.\(key)")
            }
            if let name = b["shape"] as? String {
                guard t.images[name] != nil else { throw ThemeError.invalid("badges.shape: no image \(name)") }
                t.badges.shape = name
            }
        }

        if let a = root["alert"] as? [String: Any] {
            func lines(_ key: String) -> [String]? {
                if let one = a[key] as? String { return one.isEmpty ? [] : [one] }
                return a[key] as? [String]
            }
            if let v = lines("line1"), !v.isEmpty { t.alert.line1 = v }
            if let v = lines("line2") { t.alert.line2 = v }
            for (key, n) in [("color1", 1), ("color2", 2)] {
                if let list = a[key] as? [Any] {
                    let colors = try list.enumerated().compactMap { i, v in try color(v, "alert.\(key)[\(i)]") }
                    guard let first = colors.first else { throw ThemeError.invalid("alert.\(key) is an empty list") }
                    if n == 1 { t.alert.color1 = first; t.alert.colors1 = colors } else { t.alert.color2 = first; t.alert.colors2 = colors }
                } else if let v = try color(a[key], "alert.\(key)") {
                    if n == 1 { t.alert.color1 = v } else { t.alert.color2 = v }
                }
            }
            if let v = a["cycleSeconds"] as? Double, v >= 0.3 { t.alert.cycleSeconds = v }
            if a.keys.contains("icon") {
                let name = a["icon"] as? String
                if let name, t.images[name] == nil { throw ThemeError.invalid("alert.icon: no image \(name)") }
                t.alert.icon = name
            }
            if a.keys.contains("effect") {
                t.alert.effect = try (a["effect"] as? [String: Any]).map { try effect($0, path: "alert.effect", color: color) }
            }
        }
        return t
    }

    /// Turns a Kiro Crew theme pack's manifest and dark colours into an On Air theme.
    static func kiroCrewPack(_ manifest: [String: Any], variables: Data) -> [String: Any]? {
        guard let vars = try? JSONSerialization.jsonObject(with: variables) as? [String: Any],
              let dark = vars["dark"] as? [String: String],
              let rawSlug = manifest["slug"] as? String, let name = manifest["name"] as? String else { return nil }
        func hex(_ key: String) -> String? {
            guard let v = dark[key], v.hasPrefix("#"), v.count == 7 else { return nil }
            return v
        }
        var colors: [String: String] = [:]
        let map = ["onAir": "--danger", "onAirUntil": "--text-strong", "soon": "--warn", "next": "--text",
                   "title": "--accent", "focus": "--info", "idle1": "--text-strong", "idle2": "--accent"]
        for (ours, theirs) in map { if let v = hex(theirs) { colors[ours] = v } }
        let parts = name.components(separatedBy: " · ")
        var slug = "kc-" + rawSlug.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        while slug.contains("--") { slug = slug.replacingOccurrences(of: "--", with: "-") }
        var out: [String: Any] = [
            "formatVersion": 1, "slug": slug, "name": name, "emoji": manifest["emoji"] as? String ?? "",
            "description": "Colours from the Kiro Crew theme pack \(name).",
            "credits": "Colours from a Kiro Crew theme pack; see its own README and LICENSE for credits.",
            "colors": colors,
            "text": ["idle1": parts[0], "idle2": parts.count > 1 ? ["{tag}", "{clock}"] : ["{clock}"],
                     "tag": parts.count > 1 ? parts[1] : ""],
            "idle": ["icon": NSNull()],
        ]
        if let accent = hex("--accent") { out["app"] = ["accent": accent] }
        if let ok = hex("--muted"), let dim = hex("--border") {
            out["idle"] = ["icon": NSNull(), "effect": ["type": "scan", "colors": [ok, dim], "size": 4, "loopSeconds": 6]]
        }
        return out
    }

    private static func effect(_ e: [String: Any], path: String, color: (Any?, String) throws -> RGB?) throws -> SignEffect {
        guard let kindName = e["type"] as? String, let kind = SignEffect.Kind(rawValue: kindName) else {
            throw ThemeError.invalid("\(path).type must be one of \(SignEffect.Kind.allCases.map(\.rawValue))")
        }
        let colors = try ((e["colors"] as? [Any]) ?? []).enumerated().compactMap { n, v in try color(v, "\(path).colors[\(n)]") }
        guard !colors.isEmpty else { throw ThemeError.invalid("\(path).colors needs at least one colour") }
        var effect = SignEffect(kind: kind, colors: colors)
        if let v = e["loopSeconds"] as? Double { effect.loopSeconds = min(20, max(1, v)) }
        if let v = e["density"] as? Double { effect.density = min(1, max(0, v)) }
        if let v = e["size"] as? Int { effect.size = min(12, max(1, v)) }
        if let v = e["seed"] as? Int { effect.seed = UInt32(truncatingIfNeeded: v) }
        return effect
    }

    private static func image(_ spec: [String: Any], path: String, folder: URL?,
                              color: (Any?, String) throws -> RGB?) throws -> PixelIcon {
        if let file = spec["file"] as? String {
            guard let folder, !file.contains(".."), !file.hasPrefix("/") else { throw ThemeError.invalid("\(path).file must be inside the theme folder") }
            guard let icon = PixelIcon.loadNative(from: folder.appendingPathComponent(file)) else {
                throw ThemeError.invalid("\(path): can't read \(file)")
            }
            return icon
        }
        guard let rows = spec["rows"] as? [String], !rows.isEmpty else { throw ThemeError.invalid("\(path) needs rows or file") }
        var pal: [Character: RGB] = [:]
        for (key, value) in (spec["palette"] as? [String: Any]) ?? [:] {
            guard key.count == 1, key != "." else { throw ThemeError.invalid("\(path).palette keys are single characters other than .") }
            pal[Character(key)] = try color(value, "\(path).palette.\(key)")
        }
        let width = rows.map(\.count).max() ?? 0
        guard width <= SignGeometry.width, rows.count <= SignGeometry.height else {
            throw ThemeError.invalid("\(path) is bigger than the 72 x 16 screen")
        }
        for row in rows { for ch in row where ch != "." && pal[ch] == nil { throw ThemeError.invalid("\(path): \(ch) isn't in its palette") } }
        return PixelIcon(rows: rows, palette: pal, width: width, height: rows.count)
    }
}

/// Fills {name} placeholders.
public func fillTemplate(_ template: String, _ values: [String: String]) -> String {
    var out = template
    for (key, value) in values { out = out.replacingOccurrences(of: "{\(key)}", with: value) }
    return out
}

extension RGB {
    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(v)
    }

    public func scaled(_ f: Double) -> RGB {
        let k = max(0, min(1, f))
        return RGB(r: UInt8(Double(r) * k), g: UInt8(Double(g) * k), b: UInt8(Double(b) * k))
    }

    /// Part of the way to another colour (0 is this one, 1 is the other).
    public func mixed(with other: RGB, _ f: Double) -> RGB {
        let k = max(0, min(1, f))
        func mix(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Double(a) * (1 - k) + Double(b) * k).rounded()) }
        return RGB(r: mix(r, other.r), g: mix(g, other.g), b: mix(b, other.b))
    }
}

extension PixelIcon {
    /// Loads a small PNG at its own size, shrinking it to fit the screen if needed.
    public static func loadNative(from url: URL) -> PixelIcon? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let scale = min(1, Double(SignGeometry.width) / Double(image.width), Double(SignGeometry.height) / Double(image.height))
        let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = scale < 1 ? .high : .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var pixels: [RGB?] = []
        for i in 0..<(w * h) {
            pixels.append(bytes[i * 4 + 3] < 64 ? nil : RGB(r: bytes[i * 4], g: bytes[i * 4 + 1], b: bytes[i * 4 + 2]))
        }
        return PixelIcon(pixels: pixels, width: w, height: h)
    }

    /// Every lit pixel in one colour.
    public func tinted(_ color: RGB) -> PixelIcon {
        PixelIcon(pixels: pixels.map { $0 == nil ? nil : color }, width: width, height: height)
    }
}

// MARK: Effects

enum Effects {
    /// A small, stable hash, so every column keeps its own drop speed and length.
    static func hash(_ x: Int, _ seed: UInt32) -> UInt32 {
        var h = UInt32(truncatingIfNeeded: x) &* 0x9E37_79B1 ^ seed &* 0x85EB_CA77
        h ^= h >> 15; h = h &* 0x2C1B_3C6D; h ^= h >> 12; h = h &* 0x297A_2D39; h ^= h >> 15
        return h
    }

    static func color(_ colors: [RGB], _ step: Int, of steps: Int) -> RGB {
        colors[min(colors.count - 1, step * colors.count / max(1, steps))]
    }

    static func draw(_ e: SignEffect, phase: Double, into px: inout [RGB?]) {
        let W = SignGeometry.width, H = SignGeometry.height
        let loop = e.loopSeconds
        let q = (phase.truncatingRemainder(dividingBy: loop) + loop).truncatingRemainder(dividingBy: loop) / loop   // 0..<1
        func put(_ x: Int, _ y: Int, _ c: RGB) { if (0..<W).contains(x), (0..<H).contains(y) { px[y * W + x] = c } }
        switch e.kind {
        case .rain:
            for x in 0..<W {
                let h = hash(x, e.seed)
                guard Double(h % 1000) < e.density * 1000 else { continue }
                let length = 3 + Int((h >> 10) % 5)
                let cycle = H + length + Int((h >> 14) % 10)
                let laps = 1 + Int((h >> 20) % 2)            // whole laps per loop keep it seamless
                let offset = Int((h >> 24) % UInt32(cycle))
                let head = (Int(q * Double(laps * cycle)) + offset) % cycle
                for j in 0..<length { put(x, head - j, color(e.colors, j, of: length)) }
            }
        case .scan:
            let trail = max(1, e.size)
            let x = Int(q * Double(W + trail * 2)) - trail
            for t in 0..<trail {
                let c = color(e.colors, t, of: trail)
                for y in 0..<H where (y + t) % 2 == 0 || t == 0 { put(x - t, y, c) }
            }
        case .spotlight:
            let r = Double(max(1, e.size))
            let walk = 0.7                                   // walks across, then the screen rests
            guard q < walk else { return }
            let cx = -r + (q / walk) * (Double(W) + 2 * r), cy = Double(H - 1) / 2
            disc(cx, cy, r, e.colors[0], e.colors.count > 1 ? e.colors[1] : nil, put)
        case .streaks:
            // Light streaks race in from both edges above and below the words, meet in the middle,
            // the words flare, then it all fades (the mockup's red alert).
            let rails = e.colors.count > 3 ? e.colors[3] : e.colors.last!.scaled(0.2)
            if q >= 0.5 && q < 0.75, e.colors.count > 4 { for i in 0..<(W * H) { px[i] = e.colors[4] } }
            for (rows, _) in [([0, 1, 2], 0), ([15, 14, 13], 1)] {
                for (i, y) in rows.enumerated() {
                    let grow = min(1, max(0, (q - Double(i) * 0.067) / 0.417))
                    let len = q < 0.75 ? Int((grow * Double(W / 2)).rounded()) : 0
                    let c = e.colors[min(i, e.colors.count - 1)]
                    if len > 0 {
                        for x in 0..<len { put(x, y, c); put(W - 1 - x, y, c) }
                    } else {
                        for x in 0..<W { put(x, y, rails) }
                    }
                }
            }
        case .pulse:
            // The whole screen glows and fades, twice per loop.
            let level = 0.5 - 0.5 * cos(q * 4 * .pi)
            let c = e.colors[0].scaled(level)
            for i in 0..<(W * H) { px[i] = c }
        case .barrel:
            barrel(e, q: q, put: put)
        case .grid:
            // A tactical grid that drifts left, with a bright line sweeping across.
            let cell = max(3, e.size)
            let drift = Int(q * Double(cell * 2)) % cell
            let lines = e.colors.count > 1 ? e.colors[1] : e.colors[0].scaled(0.3)
            for y in 0..<H {
                for x in 0..<W where (x + drift) % cell == 0 || y % cell == cell / 2 { put(x, y, lines) }
            }
            let sweep = Int(q * Double(W + 4)) - 2
            for y in 0..<H {
                put(sweep, y, e.colors[0])
                if e.colors.count > 2 { put(sweep - 1, y, e.colors[2]) }
            }
        }
    }

    static func disc(_ cx: Double, _ cy: Double, _ r: Double, _ fill: RGB, _ edge: RGB?, _ put: (Int, Int, RGB) -> Void) {
        let W = SignGeometry.width, H = SignGeometry.height
        for y in 0..<H {
            for x in 0..<W {
                let d = ((Double(x) - cx) * (Double(x) - cx) + (Double(y) - cy) * (Double(y) - cy)).squareRoot()
                if d <= r { put(x, y, fill) } else if d <= r + 1, let edge { put(x, y, edge) }
            }
        }
    }

    /// A pixel nod to a spy film's opening, timed like the film's own gun barrel sequence: a dark
    /// beat, a white dot crosses the screen left to right, it opens into a rifled barrel with a
    /// figure in black tie walking inside it, the barrel follows him to the left, he turns to face
    /// you and fires a small pistol, the barrel darkens, red runs down over it unevenly (the
    /// figure still showing through), and everything dims to black. The figure is a generic
    /// original drawing, not a likeness, and nothing comes from film frames.
    /// colors: [opening, rifling light, rifling dark, red, figure, flash, pistol].
    static func barrel(_ e: SignEffect, q loopQ: Double, put: (Int, Int, RGB) -> Void) {
        // The sequence takes the first part of the loop; the idle words have the rest. Its
        // timeline is written in seconds of a 12 s sequence and stretches with the loop.
        let q = loopQ / barrelShare
        guard q < 1 else { return }
        let t = q * barrelSeconds
        let W = SignGeometry.width, H = SignGeometry.height
        let opening = e.colors[0]
        let light = e.colors.count > 1 ? e.colors[1] : opening.scaled(0.7)
        let dark = e.colors.count > 2 ? e.colors[2] : opening.scaled(0.25)
        let red = e.colors.count > 3 ? e.colors[3] : RGB.red
        let figure = e.colors.count > 4 ? e.colors[4] : RGB(r: 0, g: 0, b: 0)
        let flash = e.colors.count > 5 ? e.colors[5] : RGB(r: 255, g: 230, b: 150)
        let pistol = e.colors.count > 6 ? e.colors[6] : RGB(r: 70, g: 70, b: 76)
        let inner = Double(max(4, e.size)), outer = inner + 2
        let cy = Double(H - 1) / 2
        func ease(_ x: Double) -> Double { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }
        var px = [RGB?](repeating: nil, count: W * H)
        func set(_ x: Int, _ y: Int, _ c: RGB) { if x >= 0, x < W, y >= 0, y < H { px[y * W + x] = c } }

        // The timeline (seconds).
        let dotStart = 1.5, dotEnd = 4.5, openEnd = 5.3, walkEnd = 7.9, turnEnd = 8.3, shotAt = 8.54
        let darkenEnd = 9.5, bloodEnd = 11.1, end = barrelSeconds
        let rest = Double(W) - 9, stop = 41.0   // where the dot opens, and where the walk ends

        if t < dotStart { return }   // a dark beat, as the music starts
        if t < dotEnd {
            // The dot: a soft white disc crossing left to right, a fainter one trailing it.
            let p = (t - dotStart) / (dotEnd - dotStart)
            let head = -2 + p * (rest + 2)
            for (cx, level) in [(head, 1.0), (head - 4.5, p > 0.15 && p < 0.9 ? 0.45 : 0)] where level > 0 {
                for y in 0..<H {
                    for x in 0..<W {
                        let d = ((Double(x) - cx) * (Double(x) - cx) + (Double(y) - cy) * (Double(y) - cy)).squareRoot()
                        if d <= 1.3 { set(x, y, opening.scaled(level)) }
                        else if d <= 2.0 { set(x, y, opening.scaled(level * 0.45)) }
                    }
                }
            }
            for (i, c) in px.enumerated() { if let c { put(i % W, i / W, c) } }
            return
        }

        // The barrel: it opens where the dot stopped, then follows the walk to the left.
        let grow = ease((t - dotEnd) / (openEnd - dotEnd))
        let cx = t < openEnd ? rest : rest + ease((t - openEnd) / (walkEnd - openEnd)) * (stop - rest)
        let radius = 1.3 + grow * (inner - 1.3)
        let shot = t >= shotAt && t < shotAt + 0.3
        let dim = t < shotAt + 0.3 ? 1 : 1 - 0.45 * ease((t - shotAt - 0.3) / (darkenEnd - shotAt - 0.3))
        let spin = -(min(t, walkEnd) - dotEnd) * 2.2 - max(0, t - walkEnd) * 0.4
        for y in 0..<H {
            for x in 0..<W {
                let dx = Double(x) - cx, dy = Double(y) - cy
                let d = (dx * dx + dy * dy).squareRoot()
                if d <= radius {
                    set(x, y, (shot ? opening.mixed(with: flash, 0.35) : opening).scaled(max(0.55, dim)))
                } else if d <= radius + (outer - inner) * grow + 0.01, grow > 0 {
                    let band = (atan2(dy, dx) * 3 - spin).truncatingRemainder(dividingBy: 2 * .pi)
                    let c = (band + 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi) < .pi ? light : dark
                    set(x, y, c.scaled(grow * dim))
                } else if grow > 0, d <= outer + 16 {
                    // The rifling beyond the ring: spiral grooves that sweep out and fade.
                    let spiral = atan2(dy, dx) * 4 + log(d) * 7 - spin * 1.3
                    let wave = (spiral.truncatingRemainder(dividingBy: 2 * .pi) + 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi)
                    let falloff = 1 - (d - outer) / 16
                    if wave < 2.2 { set(x, y, light.scaled(grow * dim * 0.75 * falloff * falloff)) }
                }
            }
        }

        // The figure, in silhouette: walking left (two strides), turned to face you, then aiming.
        if grow > 0.6 {
            let pose: [String]
            if t < walkEnd { pose = Int(t * 4) % 2 == 0 ? figureStrideLeft : figureStepLeft }
            else { pose = t < turnEnd ? figureFront : figureFrontAim }
            let width = pose.map(\.count).max() ?? 0
            let left = Int((cx - Double(width - 1) / 2).rounded()), top = (H - pose.count) / 2
            var muzzle: (Int, Int)?
            for (row, line) in pose.enumerated() {
                for (col, ch) in line.enumerated() where ch != "." {
                    let x = left + col, y = top + row
                    let dx = Double(x) - cx, dy = Double(y) - cy
                    guard (dx * dx + dy * dy).squareRoot() <= radius + 0.5 else { continue }   // inside the opening
                    switch ch {
                    case "t": set(x, y, opening.scaled(dim))
                    case "g":
                        set(x, y, pistol)
                        if muzzle == nil { muzzle = (x, y) }
                    default: set(x, y, figure)
                    }
                }
            }
            if shot, let (mx, my) = muzzle {
                // The flash comes straight at you, from the muzzle out.
                for (x, y) in [(mx, my), (mx + 1, my), (mx, my - 1), (mx + 1, my - 1), (mx - 1, my), (mx + 2, my),
                               (mx, my + 1), (mx + 1, my + 1), (mx - 1, my - 2), (mx + 2, my - 2)] { set(x, y, flash) }
            }
        }

        // Red runs down from the top, unevenly and from the left first: neighbouring columns run
        // together in streams, some race ahead as thin drips, others hang back. The opening and
        // the figure still show through, tinted red.
        if t > darkenEnd {
            let p = min(1, (t - darkenEnd) / (bloodEnd - darkenEnd))
            for x in 0..<W {
                let own = Double(hash(x, e.seed) % 100) / 100
                let stream = Double(hash(x / 5, e.seed &+ 7) % 100) / 100
                let pace = Double(hash(x, e.seed &+ 13) % 100) / 100
                let fromLeft = Double(x) / Double(W)
                let delay = 0.38 * (0.45 * stream + 0.25 * own + 0.3 * fromLeft)
                let shape = 0.45 + 2.1 * (0.55 * stream + 0.45 * pace)
                let local = max(0, (p - delay) / (1 - delay))
                let wobble = sin(Double(x) * 1.7 + p * 9) * 0.7 * (1 - p)
                let depth = min(H, Int((pow(local, shape) * Double(H) + wobble).rounded()))
                for y in 0..<max(0, depth) {
                    let under = px[y * W + x]
                    let glossy = y == depth - 1 && depth < H
                    let base = glossy ? red.mixed(with: RGB(r: 255, g: 255, b: 255), 0.12) : y < 2 ? red.scaled(0.8) : red
                    px[y * W + x] = under.map { base.mixed(with: $0, 0.28) } ?? base
                }
            }
        }

        // Then everything dims to black.
        let fade = t < bloodEnd ? 1 : max(0, 1 - (t - bloodEnd) / (end - bloodEnd))
        for (i, c) in px.enumerated() { if let c { put(i % W, i / W, c.scaled(fade)) } }
    }

    // 10 rows each: head, shoulders in a dinner jacket (t is the white shirt front and bow tie),
    // legs. Side views face left, the way the figure walks.
    static let figureStrideLeft = [
        "....##.",
        "....##.",
        "...##t#",
        "....###",
        "....###",
        "....##.",
        "...#.#.",
        "..#..#.",
        "..#...#",
        ".#....#",
    ]
    static let figureStepLeft = [
        "....##.",
        "....##.",
        "...##t#",
        "....###",
        "....###",
        "....##.",
        "....##.",
        "....##.",
        "...#.#.",
        "...#.#.",
    ]
    // Turned to face you, arms down.
    static let figureFront = [
        "..##..",
        "..##..",
        "##tt##",
        "#.tt.#",
        "#.##.#",
        ".####.",
        ".#..#.",
        ".#..#.",
        ".#..#.",
        "##..##",
    ]
    // Facing you, both hands at the chest holding a small pistol (g) pointed straight at you.
    static let figureFrontAim = [
        "..##..",
        "..##..",
        "##tt##",
        "##gg##",
        ".#tt#.",
        ".####.",
        ".#..#.",
        ".#..#.",
        ".#..#.",
        "##..##",
    ]

    /// Share of a barrel loop that the sequence plays for, with the screen to itself, and the
    /// sequence's length in seconds when the loop is 19 s (the Bond theme's), as in the film.
    static let barrelShare = 0.632
    static let barrelSeconds = 12.0

    /// True while an effect needs the whole screen, so the words and art step aside.
    static func ownsScreen(_ e: SignEffect, phase: Double) -> Bool {
        guard e.kind == .barrel else { return false }
        let loop = e.loopSeconds
        let q = (phase.truncatingRemainder(dividingBy: loop) + loop).truncatingRemainder(dividingBy: loop) / loop
        return q < barrelShare
    }

    /// How bright the words are at this moment: 1 most of the time; flare effects dim them
    /// between flares.
    static func textLevel(_ e: SignEffect, phase: Double) -> Double {
        guard e.kind == .streaks else { return 1 }
        let loop = e.loopSeconds
        let q = (phase.truncatingRemainder(dividingBy: loop) + loop).truncatingRemainder(dividingBy: loop) / loop
        return q >= 0.5 && q < 0.75 ? 1 : 0.45
    }
}

// MARK: BUSY .anim

/// Writes BUSY's .anim container (signature "bicycle1"), the same layout as the firmware's own
/// encoder (busybar-push/vendor/seq2anim.py). Frame 1 is whole; later frames store only the
/// pixels that changed, behind a bitmap mask. Colours are bgr888, where nil is black; with
/// `transparent`, bgra8888, where nil lets whatever is underneath show through.
public enum BusyAnim {
    public static func encode(frames: [[RGB?]], width: Int = SignGeometry.width, height: Int = SignGeometry.height,
                              fps: Int, transparent: Bool = false) -> Data {
        precondition(!frames.isEmpty)
        let count = width * height
        let size = transparent ? 4 : 3
        func bytes(_ f: [RGB?]) -> [UInt8] {
            var out = [UInt8](); out.reserveCapacity(count * size)
            for i in 0..<count {
                let p = i < f.count ? f[i] : nil
                out += [p?.b ?? 0, p?.g ?? 0, p?.r ?? 0]   // stored blue first
                if transparent { out.append(p == nil ? 0 : 255) }
            }
            return out
        }
        var encoded: [Data] = []
        var maxMask = 0, maxPixels = 0
        var last: [UInt8]?
        for frame in frames {
            let now = bytes(frame)
            var maskBits = 0, maskBytes = Data(), maskEncoding: UInt8, pixels = Data()
            if let last {
                var changed = [Bool](repeating: false, count: count)
                for i in 0..<count where now[(i * size)..<(i * size + size)] != last[(i * size)..<(i * size + size)] {
                    changed[i] = true
                }
                if !changed.contains(true) {
                    maskEncoding = 0                         // fully black: nothing changed
                } else if !changed.contains(false) {
                    maskEncoding = 1                         // fully white: every pixel follows
                } else {
                    maskEncoding = 4                         // bitmap, first pixel in the top bit
                    maskBits = count
                    var byte: UInt8 = 0
                    for i in 0..<count {
                        if changed[i] { byte |= 0x80 >> UInt8(i % 8) }
                        if i % 8 == 7 || i == count - 1 { maskBytes.append(byte); byte = 0 }
                    }
                }
                for i in 0..<count where changed[i] { pixels += now[(i * size)..<(i * size + size)] }
            } else {
                maskEncoding = 1
                pixels = Data(now)
            }
            var f = Data([0 | (maskEncoding << 4)])           // pixel encoding 0 = raw
            f.appendLE(UInt16(maskBits)); f.appendLE(UInt16(pixels.count))
            f += maskBytes; f += pixels
            encoded.append(f)
            maxMask = max(maxMask, maskBits); maxPixels = max(maxPixels, pixels.count)
            last = now
        }
        let headerLength = 34
        var section = Data()
        section.appendLE(UInt32(0)); section.appendLE(UInt32(frames.count - 1))
        section.appendLE(UInt32(headerLength + 20))           // first frame's offset: header + this section
        section += Data("default".utf8) + Data([0])
        let framesLength = encoded.reduce(0) { $0 + $1.count }
        var out = Data("bicycle1".utf8)
        out += [0, UInt8(width), UInt8(height), transparent ? 2 : 0]   // flags, size, colour mode bgr888 or bgra8888
        out.appendLE(UInt16(maxMask)); out.appendLE(UInt16(maxPixels))
        out += [UInt8(min(255, fps)), 0]
        out.appendLE(UInt32(section.count)); out.appendLE(UInt32(framesLength))
        out.appendLE(UInt32(1)); out.appendLE(UInt32(frames.count))
        out += section
        for f in encoded { out += f }
        return out
    }
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
