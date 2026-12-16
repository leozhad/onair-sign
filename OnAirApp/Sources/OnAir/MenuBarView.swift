import AppKit
import OnAirCore
import SwiftUI

/// The window that opens from the menu bar icon: a live view of the BUSY Bar, then status
/// and the few controls people reach for often. Everything else lives in Settings.
struct MenuBarView: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.Key.showFocus) private var showFocus = true
    @AppStorage(Prefs.Key.alertsEnabled) private var alertsOn = true
    @AppStorage(Prefs.Key.guestMode) private var guestMode = false
    @AppStorage(Prefs.Key.guestName) private var guestName = ""
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SignPreview(model: model)

            VStack(alignment: .leading, spacing: 8) {
                if let text = model.alertText {
                    HStack {
                        StatusRow(symbol: "exclamationmark.triangle.fill", tint: .red, text: text)
                        Spacer()
                        Button("Clear") { model.clearAlert() }.controlSize(.small)
                    }
                }
                StatusRow(symbol: model.call == nil ? "phone.down" : "phone.fill",
                          tint: model.call == nil ? .secondary : .red, text: model.callText)
                StatusRow(symbol: "calendar", tint: .secondary, text: model.nextText)
                StatusRow(symbol: model.focus.isOn ? "moon.fill" : "moon", tint: model.focus.isOn ? .indigo : .secondary,
                          text: model.focusText)
                StatusRow(symbol: model.isHome == false ? "house" : "house.fill", tint: .secondary, text: model.homeText)
            }

            if let notice = model.notice {
                Text(notice).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            UpdateRow(updater: model.updater)

            Divider()

            HStack {
                Text("Show Focus on the BUSY Bar")
                Spacer()
                Toggle("Show Focus on BUSY Bar", isOn: $showFocus)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            HStack {
                Text("Page alerts")
                Spacer()
                Toggle("Page alerts", isOn: Binding(get: { alertsOn }, set: { on in
                    alertsOn = on
                    if !on { model.clearAlert() }   // turning alerts off also ends one that's showing
                }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .help("Shows the theme's page screen and speaks the page")

            HStack {
                Text(guestMode && !guestName.isEmpty ? "Guest room: \(guestName)" : "Guest room")
                    .lineLimit(1).truncationMode(.tail)
                Spacer()
                Toggle("Guest room", isOn: $guestMode)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: guestMode) { _, _ in Task { await model.tick() } }
            }
            .help("Shows the guest's name and the theme's room screen. Set the name in Settings > BUSY Bar.")

            HStack(spacing: 8) {
                Menu {
                    Button("For 1 Hour") { model.pause(for: 3600) }
                    Button("Until Tomorrow Morning") { model.pauseUntilTomorrow() }
                    if model.pausedUntil != nil {
                        Divider()
                        Button("Resume") { model.pause(for: nil) }
                    }
                } label: {
                    Text(model.pausedUntil == nil ? "Pause sign" : "Paused")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Spacer()

                Button("Test Announcement") { model.testAnnouncement() }
                    .help("Plays the meeting warning now where Sound & Alerts sends it")
                Button {
                    model.refreshCalendar()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Read the calendar again")
            }
            .controlSize(.small)

            Divider()

            // What On Air is connected to, with words, not just a colour.
            HStack(spacing: 14) {
                HealthItem(label: "Home Assistant", health: model.haStatus)
                HealthItem(label: "Calendar", health: model.calendarStatus)
                HealthItem(label: "BUSY Bar", health: model.barStatus)
            }

            HStack(spacing: 10) {
                Button("Take the Tour…") { TourController.shared.show() }
                    .help("A narrated tour of the BUSY Bar's screens, played on the bar")
                Spacer()
                Button("Settings…") {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q", modifiers: .command)
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 344)
        .tint(model.theme.accentColor)
        .onAppear { model.setLiveView(true) }
        .onDisappear { model.setLiveView(false) }
    }
}

/// The 72 x 16 screen, drawn as LEDs. Shows the device's own pixels when it answers,
/// otherwise On Air's preview of what it would show.
struct SignPreview: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TimelineView(.animation(minimumInterval: 0.1)) { timeline in
                let pixels = model.livePixels ?? SignRenderer.render(
                    model.screen, icons: model.icons,
                    phase: model.frozenPhase ?? timeline.date.timeIntervalSince(model.screenSince))
                LEDGrid(pixels: pixels)
            }
            .frame(width: 316, height: 70)
            .padding(.horizontal, 0)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(white: 0.93))
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .frame(width: 316, height: 80)
            )
            .frame(maxWidth: .infinity)
            .accessibilityElement()
            .accessibilityLabel("BUSY Bar screen: \(model.screen.line1) \(model.screen.line2)")

            Label(model.livePixels == nil ? "Preview, not connected to your BUSY Bar" : "Live from your BUSY Bar",
                  systemImage: model.livePixels == nil ? "eye" : "dot.radiowaves.left.and.right")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
        }
    }
}

struct LEDGrid: View {
    let pixels: [RGB?]

    var body: some View {
        Canvas { context, size in
            let cell = min(size.width / CGFloat(SignGeometry.width), size.height / CGFloat(SignGeometry.height))
            let origin = CGPoint(x: (size.width - cell * 72) / 2, y: (size.height - cell * 16) / 2)
            context.fill(Path(roundedRect: CGRect(origin: origin, size: CGSize(width: cell * 72, height: cell * 16)),
                              cornerRadius: 4), with: .color(.black))
            for y in 0..<SignGeometry.height {
                for x in 0..<SignGeometry.width {
                    let i = y * SignGeometry.width + x
                    let rect = CGRect(x: origin.x + CGFloat(x) * cell + cell * 0.1, y: origin.y + CGFloat(y) * cell + cell * 0.1,
                                      width: cell * 0.8, height: cell * 0.8)
                    let color: Color
                    if i < pixels.count, let px = pixels[i] {
                        color = Color(red: Double(px.r) / 255, green: Double(px.g) / 255, blue: Double(px.b) / 255)
                    } else {
                        color = Color(white: 0.09)
                    }
                    context.fill(Path(roundedRect: rect, cornerRadius: cell * 0.2), with: .color(color))
                }
            }
        }
    }
}

/// Shows only when a new version is waiting.
struct UpdateRow: View {
    @ObservedObject var updater: Updater

    var body: some View {
        if let release = updater.available {
            HStack {
                StatusRow(symbol: "arrow.down.circle.fill", tint: .accentColor, text: "On Air \(release.version) is available")
                Spacer()
                Button("Install…") { updater.confirmInstall(release) }.controlSize(.small)
            }
        } else if case .installing(let step) = updater.state {
            StatusRow(symbol: "arrow.down.circle", tint: .secondary, text: step)
        }
    }
}

struct StatusRow: View {
    let symbol: String
    let tint: Color
    let text: String

    var body: some View {
        Label {
            Text(text).lineLimit(2)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 18)
        }
        .font(.callout)
    }
}

/// One connection: a symbol whose shape and colour both show the state, then its name.
/// Hover for the reason when it's off or broken.
struct HealthItem: View {
    let label: String
    let health: AppModel.Health

    var body: some View {
        Label {
            Text(label)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .font(.caption)
        .foregroundStyle(health == .ok ? .primary : .secondary)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(help)
    }

    private var symbol: String {
        switch health {
        case .ok: return "checkmark.circle.fill"
        case .failing: return "exclamationmark.triangle.fill"
        case .held: return "pause.circle.fill"
        case .off: return "minus.circle"
        case .unknown: return "circle.dotted"
        }
    }

    private var color: Color {
        switch health {
        case .ok: return .green
        case .failing: return .orange
        case .held: return .yellow
        case .off, .unknown: return .secondary
        }
    }

    private var help: String {
        switch health {
        case .ok: return "\(label): connected"
        case .failing(let why): return "\(label): \(why)"
        case .held(let why): return "\(label): screen held. \(why)"
        case .off: return "\(label): off"
        case .unknown: return "\(label): checking"
        }
    }
}
