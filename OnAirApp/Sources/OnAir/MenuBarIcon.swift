import AppKit
import OnAirCore
import SwiftUI

/// The menu bar icon: a tiny copy of what the BUSY Bar shows, animated the same way
/// (scrolling titles, the blinking "IN 3 MIN", the idle screen taking turns).
@MainActor
final class MenuBarIcon: ObservableObject {
    @Published private(set) var image: NSImage = MenuBarIcon.draw(pixels: [], columns: 72, lit: false)
    @Published private(set) var style: Prefs.MenuBarStyle = .bar

    private var lastKey: Int?
    private var task: Task<Void, Never>?

    /// Redraws about 12 times a second while something moves; otherwise only on change.
    func run(model: AppModel) {
        task?.cancel()
        task = Task { [weak self, weak model] in
            while !Task.isCancelled {
                guard let self, let model else { return }
                self.refresh(model: model, now: Date())
                try? await Task.sleep(nanoseconds: 83_000_000)
            }
        }
    }

    func refresh(model: AppModel, now: Date, style forced: Prefs.MenuBarStyle? = nil) {
        let style = forced ?? Prefs.MenuBarStyle(rawValue: Prefs.string(Prefs.Key.menuBarStyle)) ?? .bar
        if style != self.style { self.style = style; lastKey = nil }
        guard style != .symbol else { return }
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let phase = model.frozenPhase ?? (still ? 0.2 : now.timeIntervalSince(model.screenSince))
        let frame = SignRenderer.render(model.screen, icons: model.icons, phase: phase)
        let columns = style == .icon ? 16 : SignGeometry.width
        let crop: [RGB?] = style == .icon
            ? (0..<SignGeometry.height).flatMap { y in (0..<16).map { frame[y * SignGeometry.width + $0] } }
            : frame
        var hasher = Hasher()
        hasher.combine(columns)
        for px in crop { hasher.combine(px) }
        // The icon alone can't say "on air", so its rim does: red on a call, blinking amber just before one.
        var rim: RGB?
        if style == .icon {
            switch model.screen.kind {
            case .onAir: rim = .red
            case .soon where Int(phase * 2) % 2 == 0: rim = .amber
            default: rim = nil
            }
        }
        hasher.combine(rim)
        let key = hasher.finalize()
        guard key != lastKey else { return }
        lastKey = key
        image = Self.draw(pixels: crop, columns: columns, lit: model.screen.kind != .off, rim: rim)
    }

    /// One point per LED on a black, rounded face, like the real bar. Unlit LEDs stay faintly visible.
    static func draw(pixels: [RGB?], columns: Int, lit: Bool, rim: RGB? = nil) -> NSImage {
        let rows = SignGeometry.height
        let pad: CGFloat = 1.5
        let size = NSSize(width: CGFloat(columns) + pad * 2, height: CGFloat(rows) + pad * 2)
        let image = NSImage(size: size, flipped: true) { _ in
            let face = NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 3.5, yRadius: 3.5)
            if let rim {
                NSColor(srgbRed: CGFloat(rim.r) / 255, green: CGFloat(rim.g) / 255, blue: CGFloat(rim.b) / 255, alpha: 1).setFill()
                face.fill()
                NSColor.black.setFill()
                NSBezierPath(roundedRect: NSRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1), xRadius: 2.5, yRadius: 2.5).fill()
            } else {
                NSColor.black.setFill()
                face.fill()
            }
            for y in 0..<rows {
                for x in 0..<columns {
                    let i = y * columns + x
                    let color: NSColor
                    if i < pixels.count, let px = pixels[i] {
                        color = NSColor(srgbRed: CGFloat(px.r) / 255, green: CGFloat(px.g) / 255, blue: CGFloat(px.b) / 255, alpha: 1)
                    } else {
                        color = NSColor(white: lit ? 0.11 : 0.16, alpha: 1)
                    }
                    color.setFill()
                    NSRect(x: pad + CGFloat(x), y: pad + CGFloat(y), width: 1, height: 1).fill()
                }
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "On Air"
        return image
    }
}

/// What sits in the menu bar.
struct MenuBarLabel: View {
    @ObservedObject var icon: MenuBarIcon
    @ObservedObject var model: AppModel

    var body: some View {
        Group {
            if icon.style == .symbol {
                Image(systemName: model.menuSymbol)
            } else {
                Image(nsImage: icon.image)
            }
        }
        .accessibilityLabel("On Air: \(model.callText)")
    }
}
