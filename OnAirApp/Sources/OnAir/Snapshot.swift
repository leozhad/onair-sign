import AppKit
import SwiftUI

/// `OnAir --snapshot DIR` renders the menu bar window and each Settings tab to PNG files
/// without showing anything on screen. Used to check the layout after changes.
@MainActor
enum Snapshot {
    static func write(to dir: URL, model: AppModel) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if ProcessInfo.processInfo.arguments.contains("--demo") {
            let scenes: [(String, AppModel.DemoScene)] = [("next-meeting", .nextMeeting), ("on-call", .onCall),
                                                           ("do-not-disturb", .doNotDisturb), ("meeting-soon", .meetingSoon),
                                                           ("idle", .idle), ("alert", .alert)]
            for (name, scene) in scenes {
                model.applyDemo(scene)
                render(MenuBarView(model: model), size: NSSize(width: 344, height: 440), to: dir.appendingPathComponent("menu-bar-\(name).png"))
                // The menu bar icon in both styles, at 4x so it reads in a README.
                for style in [Prefs.MenuBarStyle.bar, .icon] {
                    model.menuIcon.refresh(model: model, now: Date(), style: style)
                    writePNG(model.menuIcon.image, scale: 4,
                             to: dir.appendingPathComponent("menubar-\(style.rawValue)-\(name).png"))
                }
            }
            model.applyDemo(.nextMeeting)
        } else {
            try? await Task.sleep(nanoseconds: 8_000_000_000)   // let a few ticks and a calendar read land
            render(MenuBarView(model: model), size: NSSize(width: 344, height: 440), to: dir.appendingPathComponent("menu-bar.png"))
        }
        // In the window's tab order. Each is tall enough to show the whole pane without scrolling.
        let tabs: [(String, AnyView, CGFloat)] = [
            ("general", AnyView(GeneralSettings(model: model)), 640),
            ("busybar", AnyView(BusyBarSettings(model: model)), 1160),
            ("homeassistant", AnyView(HomeAssistantSettings(model: model)), 640),
            ("calendar", AnyView(CalendarSettings(model: model)), 1240),
            ("focus", AnyView(FocusSettings(model: model)), 820),
            ("pagealerts", AnyView(PageAlertSettings(model: model)), 1400),
            ("sounds", AnyView(SoundSettings(model: model)), 1240),
            ("theme", AnyView(ThemeSettings(model: model)), 1000),
        ]
        for (name, view, height) in tabs {
            render(view.frame(width: 680, height: height), size: NSSize(width: 680, height: height),
                   to: dir.appendingPathComponent("settings-\(name).png"))
        }
        // The IAM Roles Anywhere sheets (Settings > Calendar > Amazon Bedrock).
        let plan = RolesAnywhereSetupSheet.plan(profile: "ADMIN-PROFILE", region: "us-west-2",
                                                modelId: Prefs.string(Prefs.Key.bedrockModel))
        render(RolesAnywhereSetupSheet(model: model, profiles: ["admin", "default"]), size: NSSize(width: 540, height: 760),
               to: dir.appendingPathComponent("roles-anywhere-setup.png"))
        render(RolesAnywhereManualSheet(plan: plan), size: NSSize(width: 620, height: 560),
               to: dir.appendingPathComponent("roles-anywhere-manual.png"))
        await TourController.writeSnapshot(to: dir.appendingPathComponent("tour-panel.png"), arguments: [])
    }

    /// Draws an NSImage into a bitmap at a fixed scale.
    private static func writePNG(_ image: NSImage, scale: CGFloat, to url: URL) {
        let w = Int(image.size.width * scale), h = Int(image.size.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .none
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        if let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: url) }
    }

    private static func render<V: View>(_ view: V, size: NSSize, to url: URL) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.appearance = NSApp.effectiveAppearance
        host.layoutSubtreeIfNeeded()
        let fitting = host.fittingSize
        if fitting.height > 0, fitting.height < size.height {
            host.frame.size.height = fitting.height
            window.setContentSize(host.frame.size)
        }
        host.wantsLayer = true
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let scale: CGFloat = 2
        let w = Int(host.bounds.width * scale), h = Int(host.bounds.height * scale)
        guard let layer = host.layer,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        // CALayer.render draws top-down; CGContext is bottom-up.
        ctx.translateBy(x: 0, y: host.bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        layer.render(in: ctx)
        guard let image = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        if let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: url) }
    }
}
