import AppKit
import AVFoundation
import Combine
import OnAirCore
import SwiftUI

// The tour's control panel (Take the Tour… in the menu): an original layout in the style of a
// starship control screen (curved elbows, colour bars, condensed capitals), with the tour's
// button, who it speaks to, its progress and a live copy of what's on the BUSY Bar. Everything
// here is drawn in code.

// MARK: Colours and type

enum Panel {
    static let orange = Color(red: 1.00, green: 0.60, blue: 0.00)
    static let peach = Color(red: 1.00, green: 0.80, blue: 0.60)
    static let lilac = Color(red: 0.80, green: 0.60, blue: 0.80)
    static let blue = Color(red: 0.60, green: 0.60, blue: 1.00)
    static let periwinkle = Color(red: 0.60, green: 0.60, blue: 0.80)
    static let red = Color(red: 0.80, green: 0.40, blue: 0.40)
    static let gold = Color(red: 1.00, green: 0.80, blue: 0.40)
    static let salmon = Color(red: 1.00, green: 0.60, blue: 0.40)
    static let dim = Color(red: 0.20, green: 0.20, blue: 0.30)
    static let cascade: [Color] = [orange, peach, lilac, blue, gold, periwinkle, salmon]

    static func font(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight).width(.condensed)
    }

    static let side: CGFloat = 150     // the left frame's width
    static let bar: CGFloat = 26       // the frame's horizontal bars
    static let gap: CGFloat = 6

    /// A small, stable hash, so the panel's numbers change in a steady, machine-like way.
    static func hash(_ a: Int, _ b: Int = 0, _ c: Int = 0) -> Int {
        var h = UInt64(truncatingIfNeeded: a &* 73_856_093 ^ b &* 19_349_663 ^ c &* 83_492_791)
        h ^= h >> 33; h = h &* 0xff51afd7ed558ccd; h ^= h >> 33
        return Int(h % 1_000_000_007)
    }
}

// MARK: Shapes

/// The frame's curved corner: a vertical bar on the left that sweeps into a horizontal bar.
struct Elbow: Shape {
    enum Corner { case top, bottom }
    var corner: Corner
    var side = Panel.side
    var bar = Panel.bar
    var outer: CGFloat = 54
    var inner: CGFloat = 22

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        p.move(to: CGPoint(x: 0, y: h))
        p.addLine(to: CGPoint(x: 0, y: outer))
        p.addQuadCurve(to: CGPoint(x: outer, y: 0), control: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: w, y: 0))
        p.addLine(to: CGPoint(x: w, y: bar))
        p.addLine(to: CGPoint(x: side + inner, y: bar))
        p.addQuadCurve(to: CGPoint(x: side, y: bar + inner), control: CGPoint(x: side, y: bar))
        p.addLine(to: CGPoint(x: side, y: h))
        p.closeSubpath()
        if corner == .bottom {
            return p.applying(CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -h))
        }
        return p
    }
}

/// A bar that ends in a half-round cap on the right.
struct EndCap: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = rect.height / 2
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: rect.width - r, y: 0))
        p.addArc(center: CGPoint(x: rect.width - r, y: r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: 0, y: rect.height))
        p.closeSubpath()
        return p
    }
}

// MARK: Sounds

/// Short panel tones, synthesized here.
@MainActor
enum PanelSound {
    private static var players: [AVAudioPlayer] = []

    static func play(_ notes: [(Double, Double)], level: Double = 0.18) {
        let rate = 44_100.0
        var pcm = Data()
        for (hz, seconds) in notes {
            let n = Int(seconds * rate), fade = Int(0.004 * rate)
            for i in 0..<n {
                let env = min(1, Double(i) / Double(fade), Double(n - i) / Double(fade))
                var s = Int16(sin(Double(i) * 2 * .pi * hz / rate) * level * env * 32767)
                pcm.append(Data(bytes: &s, count: 2))
            }
        }
        var wav = Data("RIFF".utf8)
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; wav.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; wav.append(Data(bytes: &x, count: 2)) }
        u32(36 + pcm.count); wav.append(Data("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(44_100); u32(88_200); u16(2); u16(16)
        wav.append(Data("data".utf8)); u32(pcm.count); wav.append(pcm)
        guard let player = try? AVAudioPlayer(data: wav) else { return }
        players.removeAll { !$0.isPlaying }
        players.append(player)
        player.play()
    }

    static func press() { play([(1318.5, 0.045), (1760, 0.06)]) }
    static func denied() { play([(660, 0.08), (520, 0.12)]) }
    static func complete() { play([(1046.5, 0.07), (1318.5, 0.07), (1568, 0.12)]) }
}

// MARK: Pieces

/// A frame block with a small number in its lower right corner.
struct FrameBlock: View {
    let color: Color
    let label: String
    var bright = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Rectangle().fill(color.opacity(bright ? 1 : 0.92))
            Text(label).font(Panel.font(13, .bold)).foregroundStyle(.black).padding(.trailing, 8).padding(.bottom, 4)
        }
        .brightness(bright ? 0.12 : 0)
    }
}

struct PanelButton: View {
    let title: String
    let color: Color
    var height: CGFloat = 44
    var pulsing = false
    var disabled = false
    let action: () -> Void
    @State private var pressed = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !pulsing)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let glow = pulsing ? 0.75 + 0.25 * sin(t * 5) : 1
            Button {
                if disabled { PanelSound.denied(); return }
                PanelSound.press()
                action()
            } label: {
                Text(title.uppercased())
                    .font(Panel.font(height * 0.42, .bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, height * 0.45)
                    .frame(height: height)
                    .background(Capsule().fill(color.opacity(disabled ? 0.45 : glow)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
        }
    }
}

/// The BUSY Bar's 72 x 16 screen, as LEDs.
struct LEDScreen: View {
    let pixels: [RGB?]

    var body: some View {
        Canvas { context, size in
            let cell = min(size.width / 72, size.height / 16)
            let origin = CGPoint(x: (size.width - cell * 72) / 2, y: (size.height - cell * 16) / 2)
            for y in 0..<16 {
                for x in 0..<72 {
                    let i = y * 72 + x
                    let rect = CGRect(x: origin.x + CGFloat(x) * cell + cell * 0.12, y: origin.y + CGFloat(y) * cell + cell * 0.12,
                                      width: cell * 0.76, height: cell * 0.76)
                    let color: Color
                    if i < pixels.count, let p = pixels[i] {
                        color = Color(red: Double(p.r) / 255, green: Double(p.g) / 255, blue: Double(p.b) / 255)
                    } else {
                        color = Color(white: 0.08)
                    }
                    context.fill(Path(roundedRect: rect, cornerRadius: cell * 0.2), with: .color(color))
                }
            }
        }
    }
}

/// Columns of numbers that change at their own pace, with one row lit as a scan passes.
struct DataCascade: View {
    let tick: Int
    var columns = 9
    var rows = 6
    var busy = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(0..<columns, id: \.self) { c in
                let speed = 2 + Panel.hash(c, 7) % (busy ? 4 : 9)
                let phase = tick / speed
                VStack(alignment: .trailing, spacing: 3) {
                    ForEach(0..<rows, id: \.self) { r in
                        let digits = 2 + Panel.hash(c, r, 3) % 5
                        let value = Panel.hash(c, r, phase) % Int(pow(10, Double(digits)))
                        let lit = (tick / 3) % (rows + 4) == r && c % 2 == (tick / 40) % 2
                        Text(String(format: "%0\(digits)d", value))
                            .font(Panel.font(13, .medium).monospacedDigit())
                            .foregroundStyle(lit ? .white : Panel.cascade[(c + Panel.hash(r, c, 1) % 3) % Panel.cascade.count])
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The tour volume: a readout, then − and + keys around a ten-step meter you can click.
struct VolumeControl: View {
    let value: Int
    let set: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Readout(label: "Tour volume", value: "\(value)", color: Panel.gold)
            HStack(spacing: 4) {
                key("−") { set(value - 10) }
                ForEach(1...10, id: \.self) { step in
                    Rectangle()
                        .fill(step * 10 <= value + 4 ? (step > 8 ? Panel.salmon : Panel.gold) : Panel.dim)
                        .frame(width: 12, height: 20)
                        .contentShape(Rectangle())
                        .onTapGesture { PanelSound.press(); set(step * 10) }
                }
                key("+") { set(value + 10) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tour volume \(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(value + 10)
            case .decrement: set(value - 10)
            @unknown default: break
            }
        }
    }

    private func key(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            PanelSound.press()
            action()
        } label: {
            Text(title).font(Panel.font(18, .bold)).foregroundStyle(.black)
                .frame(width: 40, height: 20)
                .background(Capsule().fill(Panel.peach))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A row of readouts in rounded bars: a label on the left, a value on the right.
struct Readout: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        HStack(spacing: Panel.gap) {
            Text(label.uppercased())
                .font(Panel.font(14, .bold)).foregroundStyle(.black)
                .frame(width: 128, alignment: .trailing).padding(.trailing, 8)
                .frame(height: 22).background(Capsule().fill(color))
            Text(value.uppercased())
                .font(Panel.font(16, .semibold).monospacedDigit()).foregroundStyle(color)
                .frame(minWidth: 70, alignment: .leading)
        }
    }
}

// MARK: The panel

struct TourPanel: View {
    @ObservedObject var runner: TourRunner
    var toggleFullScreen: () -> Void = {}
    @AppStorage(TourPrefs.guestName) private var guestName = ""
    @State private var standbyTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
    @State private var volumeTimer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15)) { context in
            let now = context.date
            let tick = Int(now.timeIntervalSinceReferenceDate * 12)
            VStack(spacing: 8) {
                top(now: now, tick: tick).frame(height: 196)
                bottom(now: now, tick: tick)
            }
            .padding(14)
        }
        .background(Color.black)
        .onReceive(standbyTimer) { _ in runner.refreshStandby() }
        .onReceive(volumeTimer) { _ in Task { await runner.pollVolume() } }
        .task {
            await runner.checkBar()
            await runner.pollVolume()
        }
        .onChange(of: runner.phase) { _, phase in if phase == .done { PanelSound.complete() } }
        .onChange(of: guestName) { _, _ in runner.refresh(rereadSetup: false) }
        .background {   // ⌃⌘F, as in other apps' View menus
            Button("Enter or Leave Full Screen", action: toggleFullScreen)
                .keyboardShortcut("f", modifiers: [.control, .command])
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    // MARK: Top section

    private func top(now: Date, tick: Int) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            VStack(spacing: Panel.gap) {
                FrameBlock(color: Panel.lilac, label: number(1, tick / 36)).frame(height: 62)
                FrameBlock(color: Panel.peach, label: number(2, tick / 50), bright: runner.isBusy && (tick / 6) % 2 == 0)
                    .frame(height: 38)
                Elbow(corner: .bottom).fill(Panel.orange).frame(width: Panel.side, height: 76)
                    .overlay(alignment: .bottomLeading) {
                        Text(number(3, tick / 80)).font(Panel.font(13, .bold)).foregroundStyle(.black).padding(.leading, 10).padding(.bottom, 32)
                    }
            }
            .frame(width: Panel.side)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    DataCascade(tick: tick, busy: runner.isBusy).padding(.top, 6)
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 6) {
                        Text("ON AIR TOUR").font(Panel.font(40, .bold)).foregroundStyle(Panel.orange)
                        Text(clock(now)).font(Panel.font(18).monospacedDigit()).foregroundStyle(Panel.peach)
                        Readout(label: "BUSY Bar", value: runner.barVersion.map { "Online \($0)" } ?? "Searching", color: runner.barVersion == nil ? Panel.red : Panel.blue)
                        Readout(label: "House speakers", value: "\(runner.houseSpeakerCount) linked", color: Panel.lilac)
                        fullScreenKey
                    }
                }
                .padding(.leading, 22)
                Spacer(minLength: 0)
                frameBars(tick: tick, colors: [Panel.orange, Panel.peach, Panel.blue, Panel.orange, Panel.lilac], seed: 10)
            }
        }
    }

    // MARK: Bottom section

    private func bottom(now: Date, tick: Int) -> some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: Panel.gap) {
                Elbow(corner: .top).fill(Panel.lilac).frame(width: Panel.side, height: 76)
                    .overlay(alignment: .topLeading) {
                        Text(number(4, tick / 60)).font(Panel.font(13, .bold)).foregroundStyle(.black).padding(.leading, 10).padding(.top, 32)
                    }
                FrameBlock(color: Panel.periwinkle, label: number(5, tick / 45)).frame(height: 70)
                FrameBlock(color: runner.phase == .running && (tick / 8) % 2 == 0 ? Panel.orange : Panel.red,
                           label: runner.isBusy ? "ACTIVE" : number(6, tick / 70)).frame(height: 52)
                FrameBlock(color: Panel.peach, label: number(7, tick / 90))
                Elbow(corner: .bottom).fill(Panel.blue).frame(width: Panel.side, height: 76)
            }
            .frame(width: Panel.side)
            VStack(alignment: .leading, spacing: 0) {
                frameBars(tick: tick, colors: [Panel.lilac, Panel.blue, Panel.orange, Panel.peach, Panel.lilac], seed: 20)
                content(now: now, tick: tick).padding(.leading, 22).padding(.vertical, 16)
                Spacer(minLength: 0)
                frameBars(tick: tick, colors: [Panel.blue, Panel.periwinkle, Panel.orange, Panel.lilac, Panel.blue], seed: 30, alignBottom: true)
            }
        }
    }

    private func content(now: Date, tick: Int) -> some View {
        HStack(alignment: .top, spacing: 26) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Capsule().fill(Panel.orange).frame(width: 34, height: 14)
                    Text("BUSY BAR · FRONT DISPLAY").font(Panel.font(15, .bold)).foregroundStyle(Panel.orange)
                }
                display(now: now)
                    .frame(width: 512, height: 116)
                    .padding(8)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Panel.periwinkle.opacity(0.7), lineWidth: 2))
                status(now: now, tick: tick)
                progress(tick: tick)
                timeGauge(now: now, tick: tick)
            }
            VStack(alignment: .leading, spacing: 12) {
                Spacer().frame(height: 12)
                PanelButton(title: runner.isBusy ? (runner.phase == .halting ? "Halting" : "Engaged") : "Begin tour",
                            color: Panel.orange, height: 64, pulsing: runner.isBusy, disabled: runner.isBusy) {
                    runner.start()
                }
                .keyboardShortcut(.defaultAction)
                PanelButton(title: "Halt", color: Panel.red, height: 44, disabled: !runner.isBusy || runner.phase == .halting) {
                    runner.halt()
                }
                .keyboardShortcut(.cancelAction)
                audienceControl
                VolumeControl(value: runner.tourVolume) { runner.setTourVolume($0) }
                Readout(label: "Bar volume", value: runner.barVolume.map(String.init) ?? "--", color: Panel.blue)
                Readout(label: "Sequence", value: sequenceText, color: Panel.peach)
                voiceTrace(now: now).padding(.top, 6)
            }
            .frame(width: 260)
        }
    }

    /// Who the tour speaks to, and the keys to switch before it begins: you, or a guest by name.
    private var audienceControl: some View {
        let forGuest = runner.audience != .me
        return VStack(alignment: .leading, spacing: 6) {
            if forGuest {   // the readout, with the guest's name typed in place of its value
                HStack(spacing: Panel.gap) {
                    Text("NARRATING FOR")
                        .font(Panel.font(14, .bold)).foregroundStyle(.black)
                        .frame(width: 128, alignment: .trailing).padding(.trailing, 8)
                        .frame(height: 22).background(Capsule().fill(Panel.lilac))
                    TextField("Guest's name", text: $guestName, prompt: Text("NAME").foregroundColor(Panel.periwinkle))
                        .textFieldStyle(.plain)
                        .font(Panel.font(16, .semibold))
                        .foregroundStyle(Panel.lilac)
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background(Capsule().stroke(Panel.lilac, lineWidth: 1.5))
                        .disabled(runner.isBusy)
                        .accessibilityLabel("Guest's name")
                }
            } else {
                Readout(label: "Narrating for", value: runner.audienceText, color: Panel.lilac)
            }
            HStack(spacing: 6) {
                audienceKey("For me", lit: !forGuest) { runner.setAudience(guest: false) }
                audienceKey("For a guest", lit: forGuest) { runner.setAudience(guest: true) }
            }
        }
    }

    private func audienceKey(_ title: String, lit: Bool, action: @escaping () -> Void) -> some View {
        Button {
            if runner.isBusy { PanelSound.denied(); return }
            PanelSound.press()
            action()
        } label: {
            Text(title.uppercased()).font(Panel.font(14, .bold)).foregroundStyle(lit ? Color.black : Panel.periwinkle)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 12)
                .frame(height: 22)
                .background(Capsule().fill(lit ? Panel.orange : Panel.dim.opacity(runner.isBusy ? 0.5 : 1)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Narrate \(title.lowercased())")
        .accessibilityAddTraits(lit ? .isSelected : [])
    }

    // MARK: Live parts

    private func display(now: Date) -> some View {
        let elapsed = now.timeIntervalSince(runner.stepStarted)
        let since = runner.current == nil ? now.timeIntervalSinceReferenceDate : elapsed
        return LEDScreen(pixels: runner.preview?.frame(at: since) ?? [])
            .accessibilityLabel(runner.current.map { "BUSY Bar showing \(runner.steps[$0].label)" } ?? "BUSY Bar standby screen")
    }

    private func status(now: Date, tick: Int) -> some View {
        let (title, color): (String, Color) = {
            switch runner.phase {
            case .standby: return ("Standing by", Panel.lilac)
            case .preparing: return ("Preparing", Panel.gold)
            case .running: return ("Tour in progress", Panel.orange)
            case .halting: return ("Halting", Panel.red)
            case .done: return ("Tour complete", Panel.blue)
            case .halted: return ("Tour halted", Panel.red)
            case .failed: return ("Unable to comply", Panel.red)
            }
        }()
        let blink = runner.isBusy && (tick / 7) % 2 == 0
        let caption: String = {
            if let i = runner.current { return runner.steps[i].caption }
            if case .failed(let why) = runner.phase { return why }
            if !runner.detail.isEmpty { return runner.detail }
            switch runner.phase {
            case .done: return "All functions demonstrated. On Air has resumed control of the display."
            case .halted: return "The display has been returned to On Air."
            default:
                return runner.houseSpeakerCount > 0
                    ? "Press Begin Tour. The tour plays on the BUSY Bar's speaker and the house speakers."
                    : "Press Begin Tour. The tour plays on the BUSY Bar's speaker."
            }
        }()
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Circle().fill(color).frame(width: 14, height: 14).opacity(blink ? 0.25 : 1)
                Text(title.uppercased()).font(Panel.font(34, .bold)).foregroundStyle(color)
                if let i = runner.current {
                    Text("· \(runner.steps[i].label.uppercased())").font(Panel.font(24, .semibold)).foregroundStyle(Panel.peach)
                }
            }
            Text(caption)
                .font(Panel.font(17, .regular)).foregroundStyle(Panel.peach.opacity(0.9))
                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                .frame(width: 528, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// One labelled chip per step: done ones lit, the current one flashing, the rest dark.
    private func progress(tick: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(101.6), spacing: 5), count: 5), alignment: .leading, spacing: 5) {
            ForEach(runner.steps) { step in
                let state: Int = {
                    guard let i = runner.current else { return runner.phase == .done ? 0 : 2 }
                    return step.id < i ? 0 : step.id == i ? 1 : 2
                }()
                let flash = state == 1 && (tick / 5) % 2 == 0
                Text(step.label.uppercased())
                    .font(Panel.font(12, .bold))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(state == 2 ? Panel.periwinkle.opacity(0.8) : .black)
                    .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 6)
                    .frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 5)
                        .fill(state == 0 ? Panel.lilac : state == 1 ? Panel.orange : Panel.dim)
                        .opacity(flash ? 0.55 : 1))
            }
        }
        .frame(width: 528, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(sequenceText)")
    }

    /// Time through the tour: elapsed on the left, remaining on the right, and a bar between.
    private func timeGauge(now: Date, tick: Int) -> some View {
        let total = runner.plannedSeconds ?? runner.estimate
        let elapsed = runner.startedAt.map { now.timeIntervalSince($0) }
        let (left, right, fill, color): (String, String, Double, Color) = {
            switch runner.phase {
            case .running, .halting:
                let e = elapsed ?? 0, t = total ?? e
                return ("Elapsed \(clockTime(e))", "Remaining \(clockTime(max(0, t - e)))", t > 0 ? min(1, e / t) : 0, Panel.orange)
            case .preparing:
                return ("Loading the display", "Run time ≈ \(total.map(clockTime) ?? "3 min")", runner.loadProgress, Panel.gold)
            case .done:
                return ("Complete in \(runner.lastRunSeconds.map(clockTime) ?? "--")", "Remaining 0:00", 1, Panel.lilac)
            case .halted:
                return ("Halted at \(runner.lastRunSeconds.map(clockTime) ?? "0:00")", "Run time \(total.map(clockTime) ?? "--")",
                        total.flatMap { t in runner.lastRunSeconds.map { min(1, $0 / t) } } ?? 0, Panel.red)
            case .standby, .failed:
                return ("Run time", total.map { "≈ \(clockTime($0))" } ?? "≈ 3 min", 0, Panel.lilac)
            }
        }()
        let edgeLit = runner.phase == .running && (tick / 4) % 2 == 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(left.uppercased()).foregroundStyle(color)
                Spacer()
                Text(right.uppercased()).foregroundStyle(Panel.peach)
            }
            .font(Panel.font(14, .bold).monospacedDigit())
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Panel.dim)
                    Capsule().fill(color).frame(width: max(fill > 0 ? 14 : 0, geo.size.width * fill))
                        .brightness(edgeLit ? 0.15 : 0)
                    HStack(spacing: 0) {   // tick marks, every tenth
                        ForEach(1..<10, id: \.self) { _ in
                            Spacer()
                            Rectangle().fill(Color.black.opacity(0.6)).frame(width: 2)
                        }
                        Spacer()
                    }
                }
            }
            .frame(height: 14)
        }
        .frame(width: 528)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(left), \(right)")
    }

    /// Full screen on and off, as a panel key.
    private var fullScreenKey: some View {
        Button {
            PanelSound.press()
            toggleFullScreen()
        } label: {
            Text("FULL SCREEN").font(Panel.font(14, .bold)).foregroundStyle(.black)
                .padding(.horizontal, 12).frame(height: 22)
                .background(Capsule().fill(Panel.orange))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Enter or leave full screen (⌃⌘F)")
    }

    /// A trace that moves while the tour is speaking and lies flat on standby.
    private func voiceTrace(now: Date) -> some View {
        let live = runner.phase == .running
        return VStack(alignment: .trailing, spacing: 4) {
            Canvas { context, size in
                let t = now.timeIntervalSinceReferenceDate
                let mid = size.height / 2
                for y in stride(from: 0, through: size.height, by: size.height / 4) {
                    context.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) },
                                   with: .color(Panel.dim), lineWidth: 1)
                }
                var path = Path()
                for x in stride(from: 0, through: size.width, by: 2) {
                    let u = Double(x / size.width)
                    let swell = live ? 0.55 + 0.45 * sin(t * 1.7 + u * 3) : 0.06
                    let wave = sin(u * 26 + t * 9) * 0.6 + sin(u * 61 - t * 13) * 0.3 + sin(u * 7 + t * 3) * 0.1
                    let y = mid - CGFloat(wave * swell * sin(.pi * u)) * mid * 0.9
                    x == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
                }
                context.stroke(path, with: .color(live ? Panel.orange : Panel.periwinkle), lineWidth: 2)
            }
            .frame(height: 54)
            Text(live ? "VOICE CHANNEL OPEN" : "VOICE CHANNEL IDLE")
                .font(Panel.font(12, .bold)).foregroundStyle(live ? Panel.orange : Panel.periwinkle)
        }
        .accessibilityHidden(true)
    }

    // MARK: Helpers

    private var sequenceText: String {
        let total = runner.steps.count
        guard let i = runner.current else { return String(format: "00 / %02d", total) }
        return String(format: "%02d / %02d", i + 1, total)
    }

    /// The horizontal frame bars, in segments with numbers, one segment lit now and then.
    private func frameBars(tick: Int, colors: [Color], seed: Int, alignBottom: Bool = false) -> some View {
        let widths: [CGFloat] = [70, 210, 46, 120, 0]
        return HStack(spacing: Panel.gap) {
            Spacer().frame(width: Panel.gap)
            ForEach(0..<widths.count, id: \.self) { i in
                let lit = runner.isBusy && (tick / 9 + seed) % widths.count == i
                let shape = i == widths.count - 1 ? AnyShape(EndCap()) : AnyShape(Rectangle())
                ZStack(alignment: .trailing) {
                    shape.fill(colors[i % colors.count]).brightness(lit ? 0.18 : 0)
                    if widths[i] >= 100 {
                        Text(number(seed + i, tick / (40 + i * 7))).font(Panel.font(12, .bold)).foregroundStyle(.black).padding(.trailing, 8)
                    }
                }
                .frame(width: widths[i] == 0 ? nil : widths[i], height: Panel.bar)
                .frame(maxWidth: widths[i] == 0 ? .infinity : nil)
            }
        }
    }

    private func number(_ slot: Int, _ phase: Int) -> String {
        let h = Panel.hash(slot, phase, 11)
        return String(format: "%02d-%04d", h % 90 + 10, (h / 97) % 9000 + 1000)
    }

    private func clockTime(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func clock(_ now: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy.DDD · HH:mm:ss"
        return f.string(from: now)
    }
}

// MARK: The window's content

/// The panel at its design size, scaled to fill the window or the screen, on black.
struct PanelRoot: View {
    @ObservedObject var runner: TourRunner
    var toggleFullScreen: () -> Void = {}
    static let design = CGSize(width: 1060, height: 760)

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / Self.design.width, geo.size.height / Self.design.height)
            TourPanel(runner: runner, toggleFullScreen: toggleFullScreen)
                .padding(.top, 14)
                .frame(width: Self.design.width, height: Self.design.height)
                .scaleEffect(scale)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.black)
        .ignoresSafeArea()
    }
}
