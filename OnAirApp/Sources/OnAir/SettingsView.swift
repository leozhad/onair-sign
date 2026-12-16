import AppKit
import OnAirCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    /// The last pane people used, so Settings opens where they left off.
    @AppStorage("settingsPane") private var pane = "general"

    var body: some View {
        // Six panes, so the toolbar has room for all of them. Home is Home Assistant and Focus;
        // Sound & Alerts is sound routing, warning times and page alerts.
        TabView(selection: $pane) {
            GeneralSettings(model: model)
                .tabItem { tab("General", "gearshape") }.tag("general")
            BusyBarSettings(model: model)
                .tabItem { tab("BUSY Bar", "rectangle.and.text.magnifyingglass") }.tag("bar")
            HomeSettings(model: model)
                .tabItem { tab("Home", "house") }.tag("home")
            CalendarSettings(model: model)
                .tabItem { tab("Calendar", "calendar") }.tag("calendar")
            SoundAndAlertsSettings(model: model)
                .tabItem { tab("Sound & Alerts", "speaker.wave.2") }.tag("sound")
            ThemeSettings(model: model)
                .tabItem { tab("Theme", "paintpalette") }.tag("theme")
        }
        .frame(width: 760, height: 680)
        .tint(model.theme.accentColor)
        .task { await model.loadHomeAssistantLists() }
    }

    /// The tabs are a stable toolbar, not a place for animation: no symbol effects, and the
    /// system's own tab style with at most six panes.
    private func tab(_ title: String, _ symbol: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).symbolEffectsRemoved()
        }
    }
}

// MARK: General

struct GeneralSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.Key.menuBarStyle) private var menuStyle = Prefs.MenuBarStyle.bar.rawValue

    var body: some View {
        Form {
            Section {
                Toggle("Open On Air at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
                Picker("Menu bar icon", selection: $menuStyle) {
                    ForEach(Prefs.MenuBarStyle.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
            } footer: {
                Footer("Mini BUSY Bar copies the sign and moves the same way. It holds still when Reduce Motion is on. Pause and Resume are in the menu.")
            }
            UpdateSettingsSection(updater: model.updater)
            Section("How calls are detected") {
                Text("On Air checks which app holds your microphone, whether Zoom's meeting process is running, and whether Chrome has a Google Meet tab open. A call shows after 2 seconds and clears 15 seconds after it ends.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Software updates from the GitHub repo's Releases page.
struct UpdateSettingsSection: View {
    @ObservedObject var updater: Updater
    @AppStorage(Prefs.Key.updateAutoCheck) private var auto = true

    var body: some View {
        Section {
            LabeledContent("Version", value: Updater.currentVersion)
            Toggle("Check for updates automatically", isOn: $auto)
            HStack {
                Text(updater.statusText).font(.callout).foregroundStyle(isFailure ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if let release = updater.available {
                    Button("Install…") { updater.confirmInstall(release) }
                } else {
                    Button("Check for Updates…") { Task { await updater.check(userAsked: true) } }
                        .disabled(updater.state == .checking || isInstalling)
                }
            }
        } header: {
            Text("Updates")
        } footer: {
            Footer("On Air checks the Releases page of \(Updates.repo) on GitHub once a day. It only installs an update signed by the same developer as this copy.")
        }
    }

    private var isFailure: Bool { if case .failed = updater.state { return true }; return false }
    private var isInstalling: Bool { if case .installing = updater.state { return true }; return false }
}

// MARK: Calendar

struct CalendarSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.Key.macCalendars) private var macCalendars = false
    @AppStorage(Prefs.Key.macCalendarIDs) private var macCalendarIDs = ""
    @AppStorage(Prefs.Key.calendarEnabled) private var useMCP = false
    @AppStorage(Prefs.Key.calendarCommand) private var command = ""
    @AppStorage(Prefs.Key.calendarTool) private var tool = "calendar_view"
    @AppStorage(Prefs.Key.aiTitles) private var aiTitles = true
    @AppStorage(Prefs.Key.awsSource) private var awsSource = Prefs.AWSSource.cliProfile.rawValue
    @AppStorage(Prefs.Key.awsProfile) private var awsProfile = "default"
    @AppStorage(Prefs.Key.bedrockRegion) private var region = "us-west-2"
    @AppStorage(Prefs.Key.showTitles) private var showTitles = true
    @AppStorage(Prefs.Key.shareTitlesWithHA) private var shareTitles = true
    @AppStorage(Prefs.Key.speakTitles) private var speakTitles = true
    @State private var profiles: [String] = []
    @State private var awsAccounts: [String: String] = [:]

    var body: some View {
        Form {
            Section {
                Toggle("Use calendars from the Calendar app", isOn: $macCalendars)
                    .onChange(of: macCalendars) { _, on in
                        if on { Task { _ = await model.requestCalendarAccess() } } else { model.refreshCalendar() }
                    }
                if macCalendars && EventKitCalendar.wasDenied && !model.isDemo {
                    LabeledContent("Access is off") {
                        Button("Open Privacy Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                        }
                    }
                }
                if macCalendars && (EventKitCalendar.hasAccess || model.isDemo) {
                    ForEach(accounts, id: \.self) { account in
                        LabeledContent(account) {
                            VStack(alignment: .trailing, spacing: 4) {
                                ForEach(model.macCalendarList.filter { $0.account == account }) { cal in
                                    Toggle(cal.title, isOn: calendarBinding(cal.id)).toggleStyle(.checkbox)
                                }
                            }
                        }
                    }
                }
            } header: {
                Text("Calendars on this Mac")
            } footer: {
                Footer("Google, iCloud and Exchange accounts from System Settings > Internet Accounts. On Air only reads them. Microsoft 365 accounts need macOS 27.3 or later, or keep using Outlook below.")
            }
            Section {
                Toggle("Read Outlook with an MCP server", isOn: $useMCP)
                if useMCP {
                    TextField("Server command", text: $command, prompt: Text("/path/to/calendar-mcp-server"))
                    TextField("Tool name", text: $tool)
                }
            } header: {
                Text("Outlook")
            } footer: {
                Footer("Use this when Outlook isn't in the Calendar app. A meeting on both is shown once.")
            }
            Section {
                HStack {
                    Text(status).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Read Now") { model.refreshCalendar() }.disabled(!useMCP && !macCalendars)
                }
            } footer: {
                Footer("Keeps accepted meetings that show as Busy or Tentative. All-day, cancelled and declined items are skipped. The app comes from the join link.")
            }
            Section {
                Toggle("Show on the BUSY Bar", isOn: $showTitles)
                Toggle("Send to Home Assistant", isOn: $shareTitles)
                Toggle("Say in meeting warnings", isOn: $speakTitles)
            } header: {
                Text("Meeting titles")
            } footer: {
                Footer("Choose where titles appear. A place that's off gets only the app and the time.")
            }
            Section {
                Toggle("Shorten titles with Amazon Bedrock", isOn: $aiTitles)
                if aiTitles {
                    Picker("AWS credentials", selection: $awsSource) {
                        ForEach(Prefs.AWSSource.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                    }
                    if awsSource == Prefs.AWSSource.cliProfile.rawValue {
                        Picker("Profile", selection: $awsProfile) {
                            ForEach(profiles.contains(awsProfile) ? profiles : [awsProfile] + profiles, id: \.self) {
                                Text(AWSProfileLabel.text($0, awsAccounts)).tag($0)
                            }
                        }
                        Picker("Region", selection: $region) {
                            ForEach(RolesAnywherePlan.regions.contains(region) ? RolesAnywherePlan.regions : [region] + RolesAnywherePlan.regions,
                                    id: \.self) { Text($0).tag($0) }
                        }
                    } else {
                        RolesAnywhereRows(model: model, profiles: profiles, accounts: awsAccounts)
                    }
                    ModelPicker(model: model)
                    HStack {
                        Text(bedrockStatus).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Test") { Task { await model.testBedrock() } }
                    }
                }
            } header: {
                Text("Amazon Bedrock")
            } footer: {
                Footer(awsSource == Prefs.AWSSource.cliProfile.rawValue
                    ? "Each title goes to Bedrock once, and the short version stays on this Mac. The CLI profile uses the AWS CLI's own sign-in, such as SSO or a credential_process. On Air can use every permission that profile has; IAM Roles Anywhere limits it to Bedrock."
                    : "Each title goes to Bedrock once, and the short version stays on this Mac. Set Up runs once with an AWS CLI profile that can create IAM roles. The role it makes can only call one Bedrock model, and its credentials last an hour.")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            model.loadMacCalendars()
            guard !model.isDemo else { return }   // screenshots: no real profiles or accounts
            profiles = CLIProfileCredentials.profiles()
            awsAccounts = CLIProfileCredentials.accounts()
        }
        .task {
            // The AWS CLI's own list also has profiles from other files and SSO sessions.
            guard !model.isDemo else { return }
            let all = await Task.detached { CLIProfileCredentials.allProfiles() }.value
            if !all.isEmpty { profiles = all }
        }
    }

    private var accounts: [String] {
        var seen: [String] = []
        for cal in model.macCalendarList where !seen.contains(cal.account) { seen.append(cal.account) }
        return seen
    }

    /// No saved list means every calendar. Unticking one saves the rest.
    private func calendarBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { macCalendarIDs.isEmpty || Prefs.lines(Prefs.Key.macCalendarIDs).contains(id) },
            set: { on in
                var ids = macCalendarIDs.isEmpty ? model.macCalendarList.map(\.id) : Prefs.lines(Prefs.Key.macCalendarIDs)
                ids.removeAll { $0 == id }
                if on { ids.append(id) }
                Prefs.setLines(Prefs.Key.macCalendarIDs, ids)
                macCalendarIDs = Prefs.string(Prefs.Key.macCalendarIDs)
                model.refreshCalendar()
            })
    }

    private var status: String {
        switch model.calendarStatus {
        case .ok:
            let time = model.calendarReadAt?.formatted(date: .omitted, time: .shortened) ?? ""
            return "\(model.meetingCount) meetings, read at \(time)"
        case .failing(let why), .held(let why): return "Couldn't read: \(why)"
        case .off: return "Off"
        case .unknown: return "Checking…"
        }
    }

    private var bedrockStatus: String {
        switch model.titleStatus {
        case .ok: return "Bedrock is working"
        case .failing(let why), .held(let why): return "Bedrock failed: \(why)"
        case .unknown: return "Testing…"
        case .off: return "Not tested yet"
        }
    }
}

/// "dnc · 123456789012": a profile with the account it signs in to, when the config says.
enum AWSProfileLabel {
    static func text(_ name: String, _ accounts: [String: String]) -> String {
        accounts[name].map { "\(name) · \($0)" } ?? name
    }
}

/// Text models from Bedrock's own list, by name and provider. Automatic follows the newest
/// Claude Haiku, so a retired model doesn't stop titles.
struct ModelPicker: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.Key.bedrockModel) private var chosen = BedrockCatalog.automatic
    @AppStorage(Prefs.Key.awsSource) private var source = Prefs.AWSSource.cliProfile.rawValue
    @AppStorage(Prefs.Key.awsProfile) private var profile = "default"
    @AppStorage(Prefs.Key.bedrockRegion) private var region = "us-west-2"
    @State private var loading = false

    /// Providers in the list's order (Anthropic, Amazon, then A to Z).
    private var providers: [String] {
        var seen: [String] = []
        for m in model.bedrockModels where !seen.contains(m.provider) { seen.append(m.provider) }
        return seen
    }

    var body: some View {
        Picker("Model", selection: $chosen) {
            Text("Automatic (newest Claude Haiku)").tag(BedrockCatalog.automatic)
            ForEach(providers, id: \.self) { provider in
                Section(provider) {
                    ForEach(model.bedrockModels.filter { $0.provider == provider }) { Text($0.label).tag($0.id) }
                }
            }
            if chosen != BedrockCatalog.automatic, !model.bedrockModels.contains(where: { $0.id == chosen }) {
                Text(chosen).tag(chosen)
            }
        }
        LabeledContent(chosen == BedrockCatalog.automatic ? "Using" : "Model ID") {
            HStack(spacing: 6) {
                Text(chosen == BedrockCatalog.automatic ? model.effectiveModelLabel : chosen)
                    .foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                if loading { ProgressView().controlSize(.small) }
                Button {
                    reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Read the model list from Amazon Bedrock again")
                .accessibilityLabel("Reload the model list")
            }
        }
        if let note = model.modelsNote {
            Text(note).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
        EmptyView()
            .task { await model.refreshModels() }
            .onChange(of: source) { _, _ in reload() }
            .onChange(of: profile) { _, _ in reload() }
            .onChange(of: region) { _, _ in reload() }
    }

    private func reload() {
        loading = true
        Task {
            await model.refreshModels(force: true)
            loading = false
        }
    }
}

// MARK: Sounds

/// Where each kind of sound plays, in one table, with each output's volume and Test button.
/// Below it: when warnings speak, then each output's speakers and voice.
struct SoundSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.Key.announce) private var announce = true
    @AppStorage(Prefs.Key.alertSpeak) private var alertSpeak = true
    @AppStorage(Prefs.Key.alertsEnabled) private var alertsEnabled = true
    @AppStorage(Prefs.Key.announceMinutes) private var minutes = 3
    @AppStorage(Prefs.Key.quietWhenActive) private var quietWhenActive = true
    @AppStorage(Prefs.Key.quietActiveMinutes) private var quietActiveMinutes = 1
    @AppStorage(Prefs.Key.quietStart) private var start = 6
    @AppStorage(Prefs.Key.quietEnd) private var end = 21
    @AppStorage(Prefs.Key.speakers) private var speakers = ""
    @AppStorage(Prefs.Key.ttsEngine) private var engine = "tts.piper"
    @AppStorage(Prefs.Key.haVoice) private var haVoice = ""
    @AppStorage(Prefs.Key.macOutputs) private var macOutputs = ""
    @AppStorage(Prefs.Key.macVoice) private var macVoice = ""
    @AppStorage(Prefs.Key.volume) private var haVolume = 35
    @AppStorage(Prefs.Key.macVolume) private var macVolume = 100
    @AppStorage(Prefs.Key.barVolume) private var barVolume = 40
    @AppStorage(TourPrefs.volume) private var tourVolume = TourPrefs.defaultVolume
    @AppStorage(Prefs.Key.barVoice) private var barVoice = "ha"
    @AppStorage(Prefs.Key.barEnabled) private var barDriven = false
    @AppStorage(Prefs.Key.barHost) private var barHost = ""

    var body: some View {
        Form { sections }
            .formStyle(.grouped)
            .onAppear { model.loadOutputs() }
    }

    @ViewBuilder
    var sections: some View {
            Section {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Text("Plays on").font(.callout).foregroundStyle(.secondary)
                        ForEach(SoundOutput.allCases, id: \.self) { output in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(output.label).font(.callout.weight(.semibold))
                                Text(caption(output)).font(.caption).lineLimit(2)
                                    .foregroundStyle(isSetUp(output) ? Color.secondary : Color.orange)
                            }
                            .frame(minWidth: 96, alignment: .leading)
                        }
                        Text("")
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        Toggle("Meeting warnings", isOn: $announce).toggleStyle(.checkbox)
                        routeBoxes(.warning, rowOn: announce)
                        PlayButton(help: "Play a test meeting warning where this row says") { model.testAnnouncement() }
                    }
                    GridRow {
                        Toggle("Page alerts", isOn: $alertSpeak).toggleStyle(.checkbox)
                            .disabled(!alertsEnabled)
                            .help(alertsEnabled ? "Say page alerts out loud" : "Page alerts are off in Settings > Sound & Alerts > Page alerts")
                        routeBoxes(.alert, rowOn: alertSpeak && alertsEnabled)
                        PlayButton(help: "Test page alert: the theme's alert sound, then its line, where this row says") {
                            model.testPageAlert()
                        }
                    }
                    GridRow {
                        Text("The tour").padding(.leading, 20)
                            .help("The tour's narration plays on the BUSY Bar. This row is for its house-speaker demo.")
                        routeBoxes(.tour, rowOn: true)
                        Text("")
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        Text("Volume")
                        VolumeSlider(value: $haVolume, label: "House speakers volume", width: 60)
                            .disabled(!isSetUp(.homeAssistant))
                        VolumeSlider(value: $macVolume, label: "This Mac's volume", width: 60).disabled(!isSetUp(.mac))
                        VolumeSlider(value: $barVolume, label: "BUSY Bar volume", width: 60).disabled(!isSetUp(.bar))
                        Text("")
                    }
                    GridRow {
                        Text("")
                        ForEach(SoundOutput.allCases, id: \.self) { output in
                            Button("Test") { model.testOutput(output) }
                                .controlSize(.small)
                                .disabled(!isSetUp(output))
                                .help("Play a short test on \(output.label.lowercased()) only")
                                .accessibilityLabel("Test \(output.label)")
                        }
                        Text("")
                    }
                }
            } header: {
                Text("Where sounds play")
            } footer: {
                Footer("Tick where each kind of sound plays. Warnings and page alerts play only when you're home, not on a call, and between the hours below. The tour's narration always plays on the BUSY Bar, at the tour volume below; its row picks where the house-speaker demo plays.")
            }
            Section {
                NumberSetting(title: "Warn before a meeting", value: $minutes, range: 1...15,
                              unit: { $0 == 1 ? "minute" : "minutes" })
                NumberSetting(title: "Speak from", value: $start, range: 0...23,
                              format: { String(format: "%02d:00", $0) }, width: 64,
                              parse: { Int($0.split(separator: ":").first ?? "") })
                NumberSetting(title: "Until", value: $end, range: 1...24,
                              format: { String(format: "%02d:00", $0) }, width: 64,
                              parse: { Int($0.split(separator: ":").first ?? "") })
                Toggle("Quiet at the Mac while I'm using it", isOn: $quietWhenActive)
                NumberSetting(title: "Last used within", value: $quietActiveMinutes, range: 1...15,
                              unit: { $0 == 1 ? "minute" : "minutes" })
                    .padding(.leading, 20)
                    .disabled(!quietWhenActive)
            } header: {
                Text("When sounds play")
            } footer: {
                Footer("Meeting warnings and page alerts speak only during these hours. Outside them the sign still changes, but stays silent. Quiet at the Mac skips spoken meeting warnings; page alerts still speak within those hours, and the screens still show the warning. The bar's countdown and the Home Assistant event start with the warning. Calendar controls whether the meeting title is spoken.")
            }
            Section {
                MultiPicker(title: "Speakers", none: "None", choices: haSpeakerChoices, selected: haSpeakerBinding)
                Picker("Speech engine", selection: $engine) {
                    ForEach(ttsEngines, id: \.id) { Text($0.label).tag($0.id) }
                }
                HStack {
                    Picker("Voice", selection: $haVoice) {
                        Text("Engine default").tag("")
                        ForEach(model.haVoices) { Text(voiceLabel($0)).tag($0.id) }
                        if !haVoice.isEmpty && !model.haVoices.contains(where: { $0.id == haVoice }) { Text(haVoice).tag(haVoice) }
                    }
                    Button("Preview on Mac") { Task { await model.previewHomeAssistantVoice(haVoice) } }
                        .help("Plays a sample on this Mac, so trying voices doesn't play through the house")
                }
            } header: {
                Text("House speakers (Home Assistant)")
            } footer: {
                Footer("Home Assistant's media players, such as Sonos. Preview on Mac tries a voice quietly here. A new Piper voice downloads the first time it's used, which takes a few seconds.")
            }
            Section {
                MultiPicker(title: "Outputs", none: "None", choices: macChoices, selected: macOutputBinding)
                HStack {
                    Picker("Voice", selection: $macVoice) {
                        Text("System voice").tag("")
                        ForEach(model.macVoices) { Text("\($0.name) (\($0.detail))").tag($0.id) }
                    }
                    Button("Preview") { Task { await model.previewMacVoice(macVoice) } }
                        .help("Plays a sample on the outputs above, or the built-in speakers")
                }
            } header: {
                Text("This Mac")
            } footer: {
                Footer("Plays on the outputs you pick without changing your Mac's sound setting. macOS only lists an AirPlay speaker while the Mac is playing to it; for a HomePod, add it to Home Assistant and pick it above. Add voices in System Settings > Accessibility > Spoken Content.")
            }
            Section {
                Picker("Voice", selection: $barVoice) {
                    Text("Home Assistant's voice").tag("ha")
                    Text("This Mac's voice").tag("mac")
                }
                LabeledContent("Tour volume") {
                    VolumeSlider(value: $tourVolume, label: "Tour volume", width: 190)
                }
            } header: {
                Text("BUSY Bar speaker")
            } footer: {
                Footer(barDriven
                    ? "On Air sets the bar's volume for each warning or alert. The tour plays at its own volume and puts the bar's volume back when it ends. The tour's narration uses this voice too."
                    : "Turn on Drive my BUSY Bar in Settings > BUSY Bar first.")
            }
    }

    /// Same as the bar client's own check, without reading the Keychain on every redraw.
    private func isSetUp(_ output: SoundOutput) -> Bool {
        switch output {
        case .homeAssistant: return !Prefs.speakerList.isEmpty
        case .mac: return !Prefs.lines(Prefs.Key.macOutputs).isEmpty
        case .bar: return barDriven && !barHost.isEmpty
        }
    }

    /// Under each output's name: what it plays on, or what's missing.
    private func caption(_ output: SoundOutput) -> String {
        switch output {
        case .homeAssistant: return MultiPicker.summary(Prefs.speakerList, haSpeakerChoices, none: "No speakers chosen")
        case .mac: return MultiPicker.summary(Prefs.lines(Prefs.Key.macOutputs), macChoices, none: "No outputs chosen")
        case .bar: return isSetUp(.bar) ? "Its own speaker" : "Not set up"
        }
    }

    /// One row's boxes: a box per output, greyed when that output isn't set up or the row is off.
    @ViewBuilder
    private func routeBoxes(_ kind: SoundKind, rowOn: Bool) -> some View {
        ForEach(SoundOutput.allCases, id: \.self) { output in
            if SoundRouting.key(kind, output) == nil {
                Text("Always").font(.callout).foregroundStyle(.secondary)
                    .help("The tour's narration always plays on the BUSY Bar")
            } else {
                RouteBox(kind: kind, output: output).disabled(!rowOn || !isSetUp(output))
            }
        }
    }

    private var haSpeakerChoices: [MultiPicker.Choice] {
        var list = model.haEntities.filter { $0.domain == "media_player" }
            .map { MultiPicker.Choice(id: $0.id, label: $0.label, group: "") }
        for id in Prefs.speakerList where !list.contains(where: { $0.id == id }) {
            list.append(.init(id: id, label: HAEntity(id: id, name: "", state: "", deviceClass: "").label, group: ""))
        }
        return list
    }

    private var haSpeakerBinding: Binding<[String]> {
        Binding(get: { Prefs.speakerList }, set: { speakers = $0.joined(separator: ", ") })
    }

    /// "System default" first: it follows the output chosen in System Settings > Sound.
    private var macChoices: [MultiPicker.Choice] {
        let now = AudioOutputs.defaultOutputs(in: model.outputs).map(\.name).joined(separator: ", ")
        let system = MultiPicker.Choice(id: AudioOutputs.systemDefaultID,
                                        label: now.isEmpty ? "System default" : "System default (\(now))", group: "Outputs")
        return [system] + model.outputs.map { .init(id: $0.id, label: $0.name, group: $0.kind == .airPlay ? "AirPlay" : "Outputs") }
    }

    private var macOutputBinding: Binding<[String]> {
        Binding(get: { Prefs.lines(Prefs.Key.macOutputs) },
                set: { Prefs.setLines(Prefs.Key.macOutputs, $0); macOutputs = Prefs.string(Prefs.Key.macOutputs) })
    }

    private var ttsEngines: [HAEntity] {
        var list = model.haEntities.filter { $0.domain == "tts" }
        if !list.contains(where: { $0.id == engine }) { list.append(HAEntity(id: engine, name: "", state: "", deviceClass: "")) }
        return list
    }

    private func voiceLabel(_ v: HAVoice) -> String {
        let accent = v.id.hasPrefix("en_GB") ? "UK" : v.id.hasPrefix("en_US") ? "US" : ""
        return accent.isEmpty ? v.name.capitalized : "\(v.name.capitalized), \(accent)"
    }
}

/// One box in Settings > Sound & Alerts: whether `kind` plays on `output`.
struct RouteBox: View {
    let kind: SoundKind
    let output: SoundOutput
    @AppStorage private var on: Bool

    init(kind: SoundKind, output: SoundOutput) {
        self.kind = kind
        self.output = output
        let key = SoundRouting.key(kind, output) ?? ""
        _on = AppStorage(wrappedValue: SoundRouting.registered[key] as? Bool ?? false, key)
    }

    var body: some View {
        Toggle(isOn: $on) { EmptyView() }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .accessibilityLabel("\(kind.label) on \(output.label)")
    }
}

/// A row of Settings > Sound & Alerts in words, such as "House speakers, BUSY Bar". Redraws when a box changes.
struct RouteSummary: View {
    let kind: SoundKind
    @AppStorage private var ha: Bool
    @AppStorage private var mac: Bool
    @AppStorage private var bar: Bool

    init(kind: SoundKind) {
        self.kind = kind
        func storage(_ output: SoundOutput) -> AppStorage<Bool> {
            let key = SoundRouting.key(kind, output) ?? ""
            return AppStorage(wrappedValue: SoundRouting.registered[key] as? Bool ?? false, key)
        }
        _ha = storage(.homeAssistant)
        _mac = storage(.mac)
        _bar = storage(.bar)
    }

    var body: some View {
        let on = zip(SoundOutput.allCases, [ha, mac, bar]).filter(\.1).map(\.0.label)
        Text(on.isEmpty ? "Nowhere" : on.joined(separator: ", "))
            .foregroundStyle(.secondary)
    }
}

/// A small play button at the end of a row in Settings > Sound & Alerts.
struct PlayButton: View {
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "play.circle") }
            .buttonStyle(.borderless)
            .help(help)
            .accessibilityLabel(help)
    }
}

/// A pop-up menu where you can tick several items, shown with the chosen names.
struct MultiPicker: View {
    struct Choice: Identifiable, Hashable {
        let id: String
        let label: String
        let group: String
    }

    let title: String
    let none: String
    let choices: [Choice]
    @Binding var selected: [String]

    var body: some View {
        LabeledContent(title) {
            Menu(summary) {
                ForEach(groups, id: \.self) { group in
                    Section(group) {
                        ForEach(choices.filter { $0.group == group }) { choice in
                            Toggle(choice.label, isOn: Binding(
                                get: { selected.contains(choice.id) },
                                set: { on in
                                    var next = selected.filter { $0 != choice.id }
                                    if on { next.append(choice.id) }
                                    selected = next
                                }))
                        }
                    }
                }
                if choices.isEmpty { Text("Nothing found yet") }
                if !selected.isEmpty {
                    Divider()
                    Button("Choose None") { selected = [] }
                }
            }
            .menuStyle(.button)
            .fixedSize()
        }
    }

    private var groups: [String] {
        var seen: [String] = []
        for c in choices where !seen.contains(c.group) { seen.append(c.group) }
        return seen
    }

    private var summary: String { Self.summary(selected, choices, none: none) }

    /// "Office, Kitchen", or "Office and 2 more".
    static func summary(_ selected: [String], _ choices: [Choice], none: String) -> String {
        let names = selected.compactMap { id in choices.first { $0.id == id }?.label }
        if names.isEmpty { return none }
        return names.count <= 2 ? names.joined(separator: ", ") : "\(names[0]) and \(names.count - 1) more"
    }
}

/// A pop-up of Home Assistant entities by friendly name. Keeps a saved value that isn't loaded yet.
struct EntityPicker: View {
    let title: String
    let none: String
    let options: [HAEntity]
    @Binding var selection: String

    var body: some View {
        Picker(title, selection: $selection) {
            Text(none).tag("")
            ForEach(options) { Text($0.label).tag($0.id) }
            if !selection.isEmpty && !options.contains(where: { $0.id == selection }) {
                Text(HAEntity(id: selection, name: "", state: "", deviceClass: "").label).tag(selection)
            }
        }
    }
}

// MARK: BUSY Bar

struct BusyBarSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.Key.barEnabled) private var enabled = false
    @AppStorage(Prefs.Key.barHost) private var host = "10.0.4.20"
    @AppStorage(Prefs.Key.barKeyService) private var keyService = "busybar-access-key"
    @AppStorage(Prefs.Key.showNext) private var showNext = true
    @AppStorage(Prefs.Key.nextWindowHours) private var nextHours = 12
    @AppStorage(Prefs.Key.brightness) private var brightness = -1
    @AppStorage(Prefs.Key.awayIdle) private var awayIdle = true
    @AppStorage(Prefs.Key.macOffMode) private var macOff = false
    @AppStorage(Prefs.Key.stayAwakeHome) private var stayAwake = true
    @State private var newKey = ""

    /// What the bar shows once the Mac sleeps or quits: one choice over the two saved switches.
    private enum WhenAsleep: Hashable { case idle, home, nothing }

    var body: some View {
        Form {
            Section {
                Toggle("Drive my BUSY Bar", isOn: $enabled)
                TextField("Address", text: $host, prompt: Text("10.0.4.20 over USB, or its Wi-Fi name or address"))
                    .onSubmit { model.resetBarConnection() }
                LabeledContent("Access key") {
                    SecureField("Access key", text: $newKey, prompt: Text("4 to 32 letters or digits"))
                        .labelsHidden().frame(width: 140)
                    Button("Save") {
                        KeychainCLI.write(keyService, value: newKey, label: "BUSY Bar access key")
                        newKey = ""
                        model.resetBarConnection()
                        model.homeApp.checkNow(model)
                    }
                    .disabled(newKey.isEmpty)
                }
                LabeledContent("Status", value: status)
            } footer: {
                Footer("Over Wi-Fi, a name such as busybar.example.net keeps working when the bar's address changes; On Air only talks to it when the name points to your own network. The access key is kept in your Keychain as \"\(keyService)\". Turn on HTTP API over Wi-Fi on the bar and set this access key, so other devices on your Wi-Fi can't change it.")
            }
            Section("Screens") {
                Toggle("Show the next meeting", isOn: $showNext)
                NumberSetting(title: "Up to", value: $nextHours, range: 1...48,
                              unit: { _ in "hours ahead" })
                    .padding(.leading, 20)
                    .disabled(!showNext)
                Picker("Brightness", selection: $brightness) {
                    Text("Automatic").tag(-1)
                    ForEach([10, 25, 50, 75, 100], id: \.self) { Text("\($0)%").tag($0) }
                }
            }
            GuestRoomSettings(model: model)
            Section {
                Toggle("Keep the sign current when the Mac is locked at home", isOn: $stayAwake)
                Picker("When the Mac sleeps or quits", selection: whenAsleep) {
                    Text("Show the theme's idle screen").tag(WhenAsleep.idle)
                    Text("Hand over to On Air Home (Mac-off mode)").tag(WhenAsleep.home)
                    Text("Leave it to the bar").tag(WhenAsleep.nothing)
                }
            } header: {
                Text("When you're not at the Mac")
            } footer: {
                Footer(asleepFooter)
            }
            OnAirHomeSection(model: model, app: model.homeApp)
            TourSettingsSection()
        }
        .formStyle(.grouped)
        .onAppear { model.homeApp.checkNow(model) }
    }

    private var whenAsleep: Binding<WhenAsleep> {
        Binding(get: { macOff ? .home : awayIdle ? .idle : .nothing },
                set: { choice in
                    macOff = choice == .home
                    if choice != .home { awayIdle = choice == .idle }
                })
    }

    private var asleepFooter: String {
        let locked = stayAwake
            ? "While you're home and the Mac is locked on its power adapter, On Air keeps it awake, so the bar shows the same screens; the display still turns off. On battery or with the lid closed, the Mac sleeps."
            : "A locked Mac sleeps on its own schedule."
        switch whenAsleep.wrappedValue {
        case .idle:
            return locked + " This idle screen shows the theme's tag instead of a live clock."
        case .home:
            return locked + " On Air Home is an app on the bar: leave the bar in APPS mode with it picked. Every minute On Air sends it the next 12 hours of meetings, so it shows the clock and those meetings while Home Assistant says you're home, and the idle screen while you're away."
        case .nothing:
            return locked + " On Air's last screen clears after 3 minutes, and the bar shows its own."
        }
    }

    private var status: String {
        switch model.barStatus {
        case .ok: return "Connected" + (model.barVersion.map { ", API \($0)" } ?? "")
        case .held(let why): return "Connected, screen held: \(why)"
        case .failing(let why): return "Not reachable: \(why)"
        case .off: return "Off"
        case .unknown: return "Checking…"
        }
    }

}

// MARK: Guest room

/// Guest mode belongs with the other screen choices: it replaces meetings, flights and rides
/// while a guest stays, and the name is the only thing to set. The preview uses the current
/// theme's own art, so what's here is what the bar shows.
struct GuestRoomSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.Key.guestMode) private var on = false
    @AppStorage(Prefs.Key.guestName) private var name = ""

    var body: some View {
        Section {
            Toggle("Guest room mode", isOn: $on)
                .onChange(of: on) { _, _ in Task { await model.tick() } }
            TextField("Guest's name", text: $name, prompt: Text("Maya"))
                .onChange(of: name) { _, _ in Task { await model.tick() } }
            GuestRoomPreview(theme: model.theme, icons: model.icons, name: name)
        } header: {
            Text("Guest room")
        } footer: {
            Footer("While a guest stays, the bar shows their name with the theme's guest screen instead of meetings, flights and Uber rides. Page alerts still appear, and meeting warnings stay quiet. Long names scroll. With Mac-off mode, the bar keeps this screen too.")
        }
    }
}

struct GuestRoomPreview: View {
    let theme: SignTheme
    let icons: [String: PixelIcon]
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TimelineView(.animation(minimumInterval: 1.0 / 12)) { timeline in
                LEDGrid(pixels: SignRenderer.render(
                    GuestRoom.screen(theme, name: name), icons: icons,
                    phase: timeline.date.timeIntervalSinceReferenceDate))
            }
            .frame(height: 58)
            Text("Preview in \(theme.name)")
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Guest room preview for \(GuestRoom.name(name)) in \(theme.name)")
    }
}

/// On Air Home, the bar's own app for Mac-off mode: whether it's on the bar, one button to install
/// or update it from the copy inside On Air, and what Home Assistant last told it.
struct OnAirHomeSection: View {
    @ObservedObject var model: AppModel
    @ObservedObject var app: OnAirHomeInstaller
    @AppStorage(Prefs.Key.barAppAutoUpdate) private var autoUpdate = true

    /// Home Assistant's side: the package that writes ha.json, with its setup steps at the top.
    static let packageDoc = URL(string: "https://github.com/\(Updates.repo)/blob/main/OnAirApp/BarApp/home-assistant.yaml")!

    var body: some View {
        Section {
            LabeledContent("Status") {
                Text(statusText).foregroundStyle(.secondary)
                if app.isInstalling { ProgressView().controlSize(.small) }
                if case .unreachable = app.status {
                    Button("Check Again") { app.checkNow(model) }
                } else {
                    Button(buttonTitle) { Task { await app.install(model) } }
                        .disabled(!canInstall)
                        .help(buttonHelp)
                }
            }
            if let jobText {
                Text(jobText).font(.callout).foregroundStyle(jobFailed ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Keep On Air Home up to date", isOn: $autoUpdate)
            LabeledContent("Home/away updates") {
                Text(presenceText).foregroundStyle(.secondary)
                Link("Set Up…", destination: Self.packageDoc)
            }
            Text("Pick On Air Home once in the bar's APPS menu, so it starts again after the bar restarts.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("On Air Home")
        } footer: {
            Footer(footer)
        }
    }

    private var statusText: String {
        switch app.status {
        case .off: return "Turn on Drive my BUSY Bar above"
        case .checking: return "Checking…"
        case .unreachable(let why): return "Couldn't check: \(why)"
        case .notInstalled: return "Not installed"
        case .installed(let v): return v == app.bundled?.version ? "Version \(v), up to date" : "Version \(v)"
        case .updateAvailable(let v, let new): return "Version \(v). \(new) is ready to install"
        }
    }

    private var buttonTitle: String {
        if app.isInstalling { return "Installing…" }
        switch app.status {
        case .updateAvailable: return "Update"
        case .installed(let v):
            if let bundled = app.bundled, bundled.version != v { return "Install \(bundled.version)" }
            return "Reinstall"
        default: return "Install"
        }
    }

    private var canInstall: Bool {
        guard app.bundled != nil, !app.isInstalling, !model.tourActive else { return false }
        switch app.status {
        case .notInstalled, .installed, .updateAvailable: return true
        case .off, .checking, .unreachable: return false
        }
    }

    private var buttonHelp: String {
        guard let bundled = app.bundled else { return "This copy of On Air doesn't carry On Air Home" }
        if model.tourActive { return "Not while the tour runs" }
        return "Installs On Air Home \(bundled.version) on the bar. Other apps on the bar are left alone."
    }

    private var jobText: String? {
        switch app.job {
        case .idle: return nil
        case .running(let text), .done(let text), .failed(let text): return text
        }
    }

    private var jobFailed: Bool { if case .failed = app.job { return true }; return false }

    private var presenceText: String {
        switch app.presence {
        case .unknown: return app.status == .notInstalled ? "Needs On Air Home" : "No update yet"
        case .none: return "No update yet"
        case .unreadable: return "Home Assistant's file on the bar isn't readable"
        case .word(let p):
            let when = p.at.formatted(.relative(presentation: .named))
            guard p.isFresh(now: Date()) else { return "Last update \(when), too old to use" }
            return p.home ? "Home, updated \(when)" : "Away, updated \(when)"
        }
    }

    private var footer: String {
        guard let bundled = app.bundled else {
            return "This copy of On Air doesn't carry On Air Home, so install it by hand: see OnAirApp/BarApp/README.md. A copy built with scripts/build-app.sh carries it."
        }
        return "On Air carries On Air Home \(bundled.version). Installing replaces only On Air Home, then On Air puts the theme's look back. When Keep On Air Home up to date is on, On Air installs a newer version it carries but doesn't start it, so the bar keeps showing what it was. It never installs On Air Home on a bar that doesn't already have it. Home Assistant sends your home/away state every 10 minutes; updates older than 30 minutes are ignored."
    }
}

// MARK: Theme

struct ThemeSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: ThemeStore
    @AppStorage(Prefs.Key.themeSlug) private var slug = ThemeStore.defaultSlug
    @AppStorage(Prefs.Key.idleText) private var idleText = ""
    @AppStorage(Prefs.Key.idleTag) private var idleTag = ""
    @AppStorage(Prefs.Key.idleIconPath) private var idleIcon = ""
    @State private var installError: String?
    @State private var link = ""
    @State private var busy = false

    init(model: AppModel) {
        self.model = model
        self.store = model.themes
    }

    var body: some View {
        Form {
            Section {
                Picker("Theme", selection: Binding(get: { model.theme.slug }, set: { model.setTheme($0) })) {
                    Section("Built In") {
                        ForEach(store.builtIn, id: \.slug) { t in Text(t.label).tag(t.slug) }
                    }
                    if !store.yours.isEmpty {
                        Section("Yours") {
                            ForEach(store.yours, id: \.slug) { t in Text(t.label).tag(t.slug) }
                        }
                    }
                }
                LabeledContent("Kind", value: model.theme.isBuiltIn ? "Built in, kept up to date by On Air" : "Yours")
                ThemeGallery(model: model, theme: model.theme)
                if !model.theme.description.isEmpty {
                    Text(model.theme.description).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } footer: {
                if !model.theme.credits.isEmpty { Footer(model.theme.credits) }
            }
            Section {
                TextField("Words", text: $idleText, prompt: Text(model.theme.text.idle1))
                TextField("Tag", text: $idleTag, prompt: Text(model.theme.text.tag.isEmpty ? "None" : model.theme.text.tag))
                LabeledContent("Icon") {
                    Text(idleIcon.isEmpty ? "The theme's icon" : URL(fileURLWithPath: idleIcon).lastPathComponent)
                        .foregroundStyle(.secondary)
                    Button("Choose…") { chooseIcon() }
                    if !idleIcon.isEmpty { Button("Use the Theme's") { idleIcon = ""; model.resetBarConnection() } }
                }
            } header: {
                Text("Idle screen")
            } footer: {
                Footer("Leave a field empty to use the theme's. Your own icon uses a plain layout, without the theme's blocks.")
            }
            Section {
                HStack {
                    TextField("Link", text: $link, prompt: Text("github.com/owner/repo, a .zip or a theme.json link"))
                        .labelsHidden()
                        .onSubmit { installLink() }
                    Button(busy ? "Installing…" : "Install") { installLink() }
                        .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                }
                if let source = model.theme.sourceURL {
                    LabeledContent("This theme came from") {
                        Text(source.absoluteString).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Button("Update") { link = source.absoluteString; installLink() }.disabled(busy)
                    }
                }
            } header: {
                Text("Get a theme")
            } footer: {
                Footer("A public GitHub repo (or a folder in one), a .zip, or a link to a theme.json. Kiro Crew theme packs work too: On Air takes their colours. Themes are only colours, words and pictures; nothing in them runs.")
            }
            Section {
                HStack {
                    Button("Install Theme…") { install() }
                    Button("Open Themes Folder") {
                        NSWorkspace.shared.open(ThemeStore.userFolder)
                    }
                    Spacer()
                    Button("Reload") { model.reloadThemes() }
                }
                if let installError { Text(installError).font(.callout).foregroundStyle(.orange) }
                ForEach(store.errors, id: \.self) { Text($0).font(.callout).foregroundStyle(.orange) }
            } header: {
                Text("Themes folder")
            } footer: {
                Footer("A theme is a folder with a theme.json file: colours, words, pixel art and the idle screen. The built-in themes are in the folder too, and On Air replaces them when it updates. To make your own, copy one, change its slug, and click Reload. The format is in docs/themes.md.")
            }
        }
        .formStyle(.grouped)
    }

    private func chooseIcon() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif, .heic, .tiff]
        panel.message = "Choose an image. It is shrunk to 16 × 16 pixels."
        if panel.runModal() == .OK, let url = panel.url {
            idleIcon = url.path
            model.resetBarConnection()
        }
    }

    private func installLink() {
        let text = link
        busy = true
        Task {
            do {
                let themes = try await store.install(fromLink: text)
                installError = nil
                link = ""
                if let first = themes.first { model.setTheme(first.slug) }
                model.reloadThemes()
            } catch {
                installError = "Couldn't install: \(error.localizedDescription)"
            }
            busy = false
        }
    }

    private func install() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.json, .folder]
        panel.message = "Choose a theme folder, or its theme.json."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let theme = try store.install(from: url)
            installError = nil
            model.setTheme(theme.slug)
        } catch {
            installError = "Couldn't install: \(error.localizedDescription)"
        }
    }
}

/// The theme's main screens, side by side, moving like the bar.
struct ThemeGallery: View {
    @ObservedObject var model: AppModel
    let theme: SignTheme
    /// When the pane opened: every preview starts at the top of its loop.
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let samples = model.sampleScreens(for: theme)
        TimelineView(.animation(minimumInterval: 0.12, paused: reduceMotion)) { timeline in
            let live = reduceMotion ? 0 : timeline.date.timeIntervalSince(start)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 8) {
                ForEach(Array(samples.enumerated()), id: \.offset) { _, item in
                    VStack(spacing: 3) {
                        LEDGrid(pixels: item.pixels(model.frozenPhase.map { $0 + item.stillOffset } ?? live))
                            .frame(height: 50)
                        Text(item.label).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Preview of the \(theme.name) theme")
    }
}

// MARK: Focus

struct FocusSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.Key.showFocus) private var showFocus = true
    @AppStorage(Prefs.Key.focusFromPhone) private var fromPhone = false
    @AppStorage(Prefs.Key.focusEntity) private var entity = ""
    @AppStorage(Prefs.Key.focusReportedAt) private var reportedAt = 0.0
    @AppStorage(Prefs.Key.focusDirect) private var direct = true
    /// The Shortcuts steps start open until Shortcuts has reported once.
    @State private var showSteps = false

    private let onURL = "onair://focus/on?name=Do%20Not%20Disturb"
    private let offURL = "onair://focus/off"

    var body: some View {
        Form { sections }
            .formStyle(.grouped)
    }

    @ViewBuilder
    var sections: some View {
            Section {
                Toggle("Show Focus on the BUSY Bar", isOn: $showFocus)
                LabeledContent("Now", value: model.focusText)
                LabeledContent("Last update from Shortcuts", value: reportedAt > 0
                    ? Date(timeIntervalSince1970: reportedAt).formatted(date: .abbreviated, time: .shortened) : "Never")
            } header: {
                Text("Focus")
            } footer: {
                Footer("A call or a meeting about to start still takes priority.")
            }
            .onAppear {
                model.refreshFocusAccess()
                showSteps = reportedAt == 0
            }
            if model.focusAccess != .unavailable {
                Section {
                    Toggle("Read Focus from macOS", isOn: $direct)
                    LabeledContent("Access") {
                        switch model.focusAccess {
                        case .allowed: Text("Allowed").foregroundStyle(.secondary)
                        case .notAsked:
                            Button("Allow…") { Task { await model.requestFocusAccess() } }
                        case .denied:
                            Button("Open Focus Settings") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension")!)
                            }
                        case .unavailable: Text("Not in this build").foregroundStyle(.secondary)
                        }
                    }
                    .disabled(!direct)
                } header: {
                    Text("From macOS")
                } footer: {
                    Footer("The bar shows Do Not Disturb because macOS says only that a Focus is on, not which one. Keep \"Share Focus status\" on in System Settings > Focus. If On Air is an allowed app in a Focus, that Focus doesn't count.")
                }
            }
            Section {
                DisclosureGroup("How to set up the automations", isExpanded: $showSteps) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. In Shortcuts, choose Automation, then New Automation.")
                        Text("2. Choose Do Not Disturb, then \"Is Turned On\", then Run Immediately.")
                        Text("3. Add the Open URLs action with this link:")
                        CopyableLink(text: onURL)
                        Text("4. Make a second automation for \"Is Turned Off\" with:")
                        CopyableLink(text: offURL)
                    }
                    .font(.callout)
                    .padding(.top, 4)
                }
                Button("Open Shortcuts") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app"))
                }
            } header: {
                Text("From Shortcuts")
            } footer: {
                Footer("Optional when macOS shares Focus. Shortcuts can also pass the Focus name, so the bar can say FOCUS WORK instead of DO NOT DISTURB. Repeat for other Focus modes, changing the name in the link.")
            }
            Section {
                Toggle("Also use the iPhone's Focus from Home Assistant", isOn: $fromPhone)
                EntityPicker(title: "Focus sensor", none: "None", options: focusSensors, selection: $entity)
                    .disabled(!fromPhone)
            } header: {
                Text("From your iPhone")
            } footer: {
                Footer("Works when Focus is shared across devices. Can lag by a minute or more.")
            }
    }

    private var focusSensors: [HAEntity] {
        model.haEntities.filter { $0.domain == "binary_sensor" && $0.id.localizedCaseInsensitiveContains("focus") }
    }
}

struct CopyableLink: View {
    let text: String

    var body: some View {
        HStack {
            Text(text).font(.callout.monospaced()).textSelection(.enabled)
            Spacer()
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy")
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.1)))
    }
}

// MARK: Home

/// Home Assistant and Focus together: both say where you are and what the sign should do.
struct HomeSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            HomeAssistantSettings(model: model).sections
            FocusSettings(model: model).sections
        }
        .formStyle(.grouped)
    }
}

struct HomeAssistantSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.Key.haURL) private var url = ""
    @AppStorage(Prefs.Key.haTokenService) private var tokenService = "onair-ha-token"
    @AppStorage(Prefs.Key.personEntity) private var person = ""
    @State private var newToken = ""

    var body: some View {
        Form { sections }
            .formStyle(.grouped)
    }

    @ViewBuilder
    var sections: some View {
            Section {
                TextField("Address", text: $url, prompt: Text("http://homeassistant.local:8123"))
                LabeledContent("Token") {
                    SecureField("Token", text: $newToken, prompt: Text("Long-lived access token"))
                        .labelsHidden().frame(width: 220)
                    Button("Save") {
                        KeychainCLI.write(tokenService, value: newToken, label: "Home Assistant token for On Air")
                        newToken = ""
                        Task { await model.loadHomeAssistantLists() }
                    }
                    .disabled(newToken.isEmpty)
                }
                LabeledContent("Keychain item", value: tokenService)
                LabeledContent("Status", value: status)
            } header: {
                Text("Home Assistant")
            } footer: {
                Footer("Make a token in Home Assistant under your profile, Security. Revoke it there if this Mac is lost. Home Assistant's speakers are chosen in Settings > Sound & Alerts.")
            }
            Section {
                EntityPicker(title: "Person", none: "Nobody (always treat as home)",
                             options: model.haEntities.filter { $0.domain == "person" }, selection: $person)
            } footer: {
                Footer("The sign shows the idle screen and nothing is spoken while this person is away.")
            }
            Section("What On Air sends") {
                Text("sensor.onair_call, sensor.onair_next_meeting, sensor.onair_focus and sensor.onair_sign, plus an onair_meeting_soon event before each meeting.")
                    .font(.callout).foregroundStyle(.secondary)
            }
    }

    private var status: String {
        switch model.haStatus {
        case .ok: return "Connected"
        case .failing(let why), .held(let why): return "Not reachable: \(why)"
        case .off, .unknown: return "Checking…"
        }
    }
}

/// Help text under a Settings section, aligned with the section's content.
struct Footer: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: Page Alerts

/// Sound and page alerts: where they play, when they speak, and what raises them.
struct SoundAndAlertsSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            SoundSettings(model: model).sections
            PageAlertSettings(model: model).sections
        }
        .formStyle(.grouped)
        .onAppear { model.loadOutputs() }
    }
}

/// Page alerts (a Sev 2, say): each theme draws and says its own.
struct PageAlertSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.Key.alertsEnabled) private var enabled = true
    @AppStorage(Prefs.Key.alertSpeak) private var speak = true
    @AppStorage(Prefs.Key.alertEntity) private var entity = ""
    @AppStorage(Prefs.Key.alertLabel) private var label = "SEV 2"
    @AppStorage(Prefs.Key.alertMinutes) private var minutes = 30
    @AppStorage(Prefs.Key.pageFromEmail) private var fromEmail = true
    @AppStorage(Prefs.Key.pageSender) private var sender = PageMail.defaultSender
    @AppStorage(Prefs.Key.pageSenderName) private var senderName = ""
    @AppStorage(Prefs.Key.pageLabelMode) private var labelMode = "severity"
    @AppStorage(Prefs.Key.aiPageTitles) private var aiTitles = true
    @AppStorage(Prefs.Key.alertSpeakTitle) private var speakTitle = true
    @AppStorage(Prefs.Key.alertSoundFirst) private var soundFirst = true

    var body: some View {
        Form { sections }
            .formStyle(.grouped)
    }

    @ViewBuilder
    var sections: some View {
            Section {
                Toggle("Show page alerts on the BUSY Bar", isOn: $enabled)
                Group {
                    TextField("Label", text: $label, prompt: Text("SEV 2"))
                    NumberSetting(title: "Clear after", value: $minutes, range: 5...240, step: 5,
                                  unit: { $0 == 1 ? "minute" : "minutes" })
                    HStack {
                        if let text = model.alertText { Text(text).font(.callout).foregroundStyle(.red) }
                        Spacer()
                        if model.alert != nil { Button("Clear Alert") { model.clearAlert() } }
                        Button("Test Alert") { model.testAlert() }
                    }
                }
                .disabled(!enabled)
            } header: {
                Text("Page alerts")
            } footer: {
                Footer("An alert takes over the sign until it's cleared here, from its switch, or after the time above. The label shows when an alert doesn't carry its own severity. Test Alert puts one on the sign, and it's spoken as a real one would be.")
            }
            Section {
                LabeledContent("Spoken on") {
                    if speak { RouteSummary(kind: .alert) } else { Text("Not spoken") }
                }
                Toggle("Play the theme's alert sound first", isOn: $soundFirst).disabled(!speak)
                LabeledContent("Sound", value: AlertClip.describe(theme: model.theme.slug,
                                                                  folder: model.isDemo ? nil : TourPrefs.soundsFolder))
                HStack {
                    Spacer()
                    Button("Test Page Alert") { model.testPageAlert() }
                        .help("Plays the alert sound and line now, where Settings > Sound & Alerts sends page alerts")
                }
            } header: {
                Text("Page alert sound")
            } footer: {
                Footer("The sound plays before the alert line on every output that plays page alerts, whenever the line is spoken. Put Sounds/<theme>/alert.wav (or .mp3, .m4a, .aiff) in the theme's folder to use your own. Test Page Alert plays both now, without putting an alert on the sign.")
            }
            .disabled(!enabled)
            Section {
                Toggle("Watch Outlook for page emails", isOn: $fromEmail)
                if fromEmail {
                    TextField("Sender contains", text: $sender, prompt: Text("alerts.example.com"))
                    TextField("Sender name contains", text: $senderName, prompt: Text("Optional"))
                    HStack {
                        Text(model.pageMailStatus ?? "Not checked yet").font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Check Now") { model.checkPageMail() }
                    }
                }
            } header: {
                Text("From Outlook email")
            } footer: {
                Footer(!fromEmail ? "Uses the Outlook MCP server from Settings > Calendar."
                       : sender.trimmingCharacters(in: .whitespaces).isEmpty
                       ? "Page email is off until you enter your paging service's sender: its address, or a part of it such as its domain."
                       : "On Air checks Outlook every minute, through the MCP server in Settings > Calendar, for mail from a sender that contains the address text or the name above.")
            }
            .disabled(!enabled)
            if fromEmail {
                Section {
                    Picker("Show on the sign", selection: $labelMode) {
                        Text("Severity only (SEV 2)").tag("severity")
                        Text("Severity and the page's title").tag("title")
                    }
                    if labelMode == "title" {
                        Toggle("Shorten page titles with Amazon Bedrock", isOn: $aiTitles)
                    }
                    Toggle("Say the page's title", isOn: $speakTitle).disabled(!speak)
                } header: {
                    Text("Page titles")
                } footer: {
                    Footer(titlesFooter)
                }
                .disabled(!enabled)
            }
            Section {
                EntityPicker(title: "Home Assistant switch", none: "None", options: switches, selection: $entity)
                LabeledContent("Links") {
                    VStack(alignment: .trailing, spacing: 4) {
                        CopyableLink(text: "onair://alert?level=SEV2")
                        CopyableLink(text: "onair://alert/off")
                    }
                }
            } header: {
                Text("From Home Assistant and links")
            } footer: {
                Footer("Turning the switch on raises an alert. Clear Alert turns a helper switch off again. Shortcuts and scripts can open the links.")
            }
            .disabled(!enabled)
    }

    private var switches: [HAEntity] {
        model.haEntities.filter { ["input_boolean", "binary_sensor", "switch"].contains($0.domain) }
    }

    private var titlesFooter: String {
        var parts: [String] = []
        if labelMode == "title" {
            parts.append("A page title can name a security issue, and it will be on your sign. It goes to Bedrock in your AWS account when shortening is on.")
        }
        if speak && speakTitle {
            parts.append("The title is spoken only when you're home: Home Assistant speaks it with its text-to-speech voice (Piper runs on your own server), or the Mac speaks it with its own voice.")
        } else if labelMode != "title" {
            parts.append("Only the severity is shown; Home Assistant only gets on or off.")
        }
        return parts.joined(separator: " ")
    }
}
