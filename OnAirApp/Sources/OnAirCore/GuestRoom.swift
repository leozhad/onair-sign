import Foundation

/// Guest mode: a temporary sign for the guest bedroom. The guest's name stays on line 1, and
/// line 2 takes turns between the theme's own words for the room. The Matrix spoon bends and
/// the Borg alcove crackles; the other themes use their own still art.
public enum GuestRoom {
    public static let defaultName = "GUEST"
    /// Built-in art for the guest screen, by theme.
    static let art = [
        "tng": "combadge",
        "matrix": "spoon",
        "klingon": "emblem",
        "bond": "bowtie",
        "borg": "alcove",
    ]
    /// Two turns of line 2, short enough to fit beside the 16-pixel art.
    static let words = [
        "tng": ["QUARTERS", "READY ROOM"],
        "matrix": ["SAFEHOUSE", "ZION"],
        "klingon": ["WARRIOR", "QAPLA'"],
        "bond": ["SUITE", "SAFEHOUSE"],
        "borg": ["ALCOVE", "UNIMATRIX"],
    ]
    public static let spriteFPS = 8.0
    public static let animationFPS = 12

    /// The guest's name for the bar: printable ASCII, upper case, never empty.
    public static func name(_ raw: String) -> String {
        let cleaned = SignText.ascii(raw, max: 24)
        return cleaned.isEmpty ? defaultName : cleaned
    }

    public static func artName(_ theme: SignTheme) -> String {
        art[theme.slug] ?? theme.icons["next"] ?? theme.icons["focus"] ?? "other"
    }

    public static func words(_ theme: SignTheme) -> [String] {
        words[theme.slug] ?? ["GUEST ROOM"]
    }

    static func frameCount(_ theme: SignTheme) -> Int {
        switch theme.slug {
        case "matrix": return 12
        case "borg": return 16
        default: return 1
        }
    }

    static func frameName(_ theme: SignTheme, _ n: Int) -> String { "guest-\(theme.slug)-\(n)" }

    /// Adds the guest art to an icon set. The Matrix spoon is drawn in a 16-pixel canvas so its
    /// bowl has room to bend; the Borg alcove keeps its own 16-pixel canvas.
    public static func addIcons(_ theme: SignTheme, to icons: inout [String: PixelIcon]) {
        guard let base = icons[artName(theme)] else { return }
        switch theme.slug {
        case "matrix":
            let bends = [0, 1, 2, 3, 4, 3, 2, 1, 0, -1, -2, -1]
            for (n, bend) in bends.enumerated() {
                var pixels = [RGB?](repeating: nil, count: 16 * 16)
                for y in 0..<base.height {
                    for x in 0..<base.width {
                        guard let color = base.pixel(x, y) else { continue }
                        var dx = 0
                        if y <= 5 { dx = Int((Double(bend) * Double(6 - y) / 5).rounded()) }
                        else if y == 6 { dx = Int((Double(bend) / 3).rounded()) }
                        let nx = x + 4 + dx
                        if (0..<16).contains(nx) { pixels[y * 16 + nx] = color }
                    }
                }
                icons[frameName(theme, n)] = PixelIcon(pixels: pixels)
            }
        case "borg":
            guard base.width == 16, base.height == 16 else {
                for n in 0..<frameCount(theme) { icons[frameName(theme, n)] = base }
                return
            }
            let arcs: [[(Int, Int)]] = [
                [(7,3),(8,4),(7,5),(8,6),(7,7),(8,8),(7,9),(8,10),(7,11),(8,12)],
                [(8,3),(7,4),(9,5),(8,6),(9,7),(7,8),(8,9),(9,10),(8,11),(7,12)],
                [(6,4),(7,5),(6,6),(7,7),(6,8),(7,9),(6,10),(7,11)],
                [(9,4),(8,5),(9,6),(8,7),(9,8),(8,9),(9,10),(8,11)],
            ]
            for n in 0..<frameCount(theme) {
                let pulse = [0.55, 0.8, 1.0, 0.75][n % 4]
                var pixels = base.pixels
                // The green disc behind the drone's head brightens and dims.
                for y in 3...12 {
                    for x in 6...9 {
                        let i = y * 16 + x
                        if let color = pixels[i], color.g > color.r, color.g > color.b {
                            pixels[i] = color.scaled(0.7 + 0.3 * pulse)
                        } else if pixels[i] == nil {
                            pixels[i] = RGB(r: UInt8(8 + 10 * pulse), g: UInt8(45 + 55 * pulse),
                                            b: UInt8(16 + 18 * pulse))
                        }
                    }
                }
                // Green-white lightning crawls through the alcove.
                let active = n % arcs.count
                for (a, arc) in arcs.enumerated() where a == active || a == (active + 1) % arcs.count {
                    for (j, point) in arc.enumerated() {
                        let bright = (j + n) % 4 == 0
                        pixels[point.1 * 16 + point.0] = bright ? RGB(0xE4FFE5) : RGB(0x54FF5C)
                    }
                }
                icons[frameName(theme, n)] = PixelIcon(pixels: pixels)
            }
        default:
            icons[frameName(theme, 0)] = base
        }
    }

    /// The guest screen takes over the normal sign, except when paused or showing an urgent page.
    public static func activeScreen(normal: SignScreen, theme: SignTheme, name: String,
                                    guestOn: Bool, paused: Bool, pageShowing: Bool) -> SignScreen {
        guard guestOn, !paused, !pageShowing else { return normal }
        return screen(theme, name: name)
    }

    /// The guest screen, ready for SignRenderer and the bar.
    public static func screen(_ theme: SignTheme, name raw: String) -> SignScreen {
        let turns = words(theme)
        var screen = SignScreen(kind: .guest, icon: nil, line1: name(raw), color1: theme.colors.title,
                                line2: turns.first ?? defaultName, color2: theme.colors.next,
                                textXOverride: 16)
        screen.line2Cycle = turns
        screen.cycleSeconds = 3
        screen.sprites = [SignSprite(frames: (0..<frameCount(theme)).map { frameName(theme, $0) }, x: 0, y: 0)]
        screen.spriteFPS = spriteFPS
        screen.animationFPS = animationFPS
        return screen
    }

    /// One loop of the guest screen for the bar or a tour.
    public static func frames(_ theme: SignTheme, name: String, icons: [String: PixelIcon], fps: Int) -> [[RGB?]] {
        var icons = icons
        addIcons(theme, to: &icons)
        return SignRenderer.frames(screen(theme, name: name), icons: icons, fps: fps)
    }
}
