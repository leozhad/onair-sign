// Draws the On Air app icon (an original design: a red rounded square with a white
// "broadcast" mark) and writes an .iconset folder. Usage: swift make-icon.swift OUT.iconset
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    // macOS icon grid: the shape sits inside about 80% of the canvas.
    let inset = s * 0.1, box = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let shape = NSBezierPath(roundedRect: box, xRadius: box.width * 0.225, yRadius: box.width * 0.225)
    NSGradient(starting: NSColor(red: 1.0, green: 0.30, blue: 0.27, alpha: 1),
               ending: NSColor(red: 0.80, green: 0.08, blue: 0.10, alpha: 1))!.draw(in: shape, angle: -90)
    NSColor.white.setFill()
    NSColor.white.setStroke()
    let c = NSPoint(x: s / 2, y: s / 2)
    let dot = s * 0.07
    NSBezierPath(ovalIn: NSRect(x: c.x - dot, y: c.y - dot, width: dot * 2, height: dot * 2)).fill()
    for (i, r) in [s * 0.17, s * 0.27].enumerated() {
        for (start, end) in [(-40.0, 40.0), (140.0, 220.0)] {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: c, radius: r, startAngle: start, endAngle: end)
            arc.lineWidth = s * (i == 0 ? 0.045 : 0.04)
            arc.lineCapStyle = .round
            arc.stroke()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try draw(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try draw(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
print("wrote \(out.path)")
