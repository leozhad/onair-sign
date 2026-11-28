import AppKit
import OnAirCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        TabView {
            GeneralSettings(model: model).tabItem { Label("General", systemImage: "gearshape") }
            CalendarSettings(model: model).tabItem { Label("Calendar", systemImage: "calendar") }
            AnnouncementSettings(model: model).tabItem { Label("Announcements", systemImage: "speaker.wave.2") }
            BusyBarSettings(model: model).tabItem { Label("BUSY Bar", systemImage: "rectangle.and.text.magnifyingglass") }
            ThemeSettings(model: model).tabItem { Label("Theme", systemImage: "paintpalette") }
            FocusSettings(model: model).tabItem { Label("Focus", systemImage: "moon") }
            HomeAssistantSettings(model: model).tabItem { Label("Home Assistant", systemImage: "house") }
        }
        .frame(width: 620, height: 560)
        .tint(model.theme.accentColor)
        .task { await model.loadHomeAssistantLists() }
    }
}

// MARK: General

struct GeneralSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.Key.menuBarStyle) private var menuStyle = Prefs.MenuBarStyle.bar.rawValue
    @AppStorage(Prefs.Key.stayAwakeHome) private var stayAwake = true

    var body: some View {
        Form {
            Section {
                Toggle("Open On Air at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
                Picker("Menu bar icon", selection: $menuStyle) {
                    ForEach(Prefs.MenuBarStyle.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
            } footer: {
                Footer("Mini BUSY Bar copies the sign and moves the same way. It holds still when Reduce Motion is on.")
            }
            Section {
                LabeledContent("Status", value: model.pausedUntil.map { "Paused until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Running")
                HStack {
                    Button("Pause for 1 Hour") { model.pause(for: 3600) }
                    Button("Resume") { model.pause(for: nil) }.disabled(model.pausedUntil == nil)
                }
                Toggle("Keep the sign current when the Mac is locked at home", isOn: $stayAwake)
            } header: {
                Text("Sign")
            } footer: {
                Footer("When you're home and the Mac is on its power adapter, On Air keeps it from sleeping on its own, so a locked Mac shows the same screens as an unlocked one. The display still turns off. On battery, or with the lid closed, the Mac sleeps and the bar shows the theme's idle screen.")
            }
            AlertSettingsSection(model: model)
            Section("How calls are detected") {
                Text("On Air checks which app holds your microphone, whether Zoom's meeting process is running, and whether Chrome has a Google Meet tab open. A call shows after 2 seconds and clears 15 seconds after it ends.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            UpdateSettingsSection(updater: model.updater)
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
                Toggle("Show meeting titles on the BUSY Bar", isOn: $showTitles)
                Toggle("Send titles to Home Assistant", isOn: $shareTitles)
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
                Text("Titles")
            } footer: {
                Footer(awsSource == Prefs.AWSSource.cliProfile.rawValue
                    ? "Each title goes to Bedrock once, and the short version stays on this Mac. The CLI profile uses the AWS CLI's own sign-in, such as SSO or a credential_process. A broad profile can do more than call Bedrock; IAM Roles Anywhere gives On Air a role that can only call Bedrock."
                    : "Each title goes to Bedrock once, and the short version stays on this Mac. Set Up needs an AWS CLI profile that can create IAM roles, once. The role it makes can only call one Bedrock model, and its credentials last an hour.")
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
        case .failing(let why): return "Couldn't read: \(why)"
        case .off: return "Off"
        case .unknown: return "Checking…"
        }
    }

    private var bedrockStatus: String {
        switch model.titleStatus {
        case .ok: return "Bedrock is working"
        case .failing(let why): return "Bedrock failed: \(why)"
        case .unknown: return "Testing…"
        case .off: return "Not used yet"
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

// MARK: Announcements

struct AnnouncementSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.Key.announce) private var announce = true
    @AppStorage(Prefs.Key.announceMinutes) private var minutes = 3
    @AppStorage(Prefs.Key.speakers) private var speakers = ""
    @AppStorage(Prefs.Key.ttsEngine) private var engine = "tts.piper"
    @AppStorage(Prefs.Key.haVoice) private var haVoice = ""
    @AppStorage(Prefs.Key.macOutputs) private var macOutputs = ""
    @AppStorage(Prefs.Key.macVoice) private var macVoice = ""
    @AppStorage(Prefs.Key.volume) private var volume = 35
    @AppStorage(Prefs.Key.quietStart) private var start = 6
    @AppStorage(Prefs.Key.quietEnd) private var end = 21
    @AppStorage(Prefs.Key.speakTitles) private var speakTitles = true
    @AppStorage(Prefs.Key.barSpeaker) private var barSpeaker = false
    @AppStorage(Prefs.Key.barVoice) private var barVoice = "ha"
    @AppStorage(Prefs.Key.barVolume) private var barVolume = 40
    @AppStorage(Prefs.Key.barEnabled) private var barDriven = false

    var body: some View {
        Form {
            Section {
                Toggle("Speak a warning before meetings", isOn: $announce)
                Stepper("\(minutes) minute\(minutes == 1 ? "" : "s") before", value: $minutes, in: 1...15)
                Toggle("Include the meeting title", isOn: $speakTitles)
            } footer: {
                Footer("Only when you're home and not already on a call.")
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
                LabeledContent("Volume") {
                    Slider(value: Binding(get: { Double(volume) }, set: { volume = Int($0) }), in: 5...100, step: 5)
                    Text("\(volume)").monospacedDigit().frame(width: 30, alignment: .trailing)
                }
            } header: {
                Text("Home Assistant speakers")
            } footer: {
                Footer("Preview on Mac tries a voice quietly here. Play Test Announcement, below, plays on every speaker you chose. A new Piper voice downloads the first time it's used, which takes a few seconds.")
            }
            Section {
                MultiPicker(title: "Speakers", none: "None", choices: macChoices, selected: macOutputBinding)
                HStack {
                    Picker("Voice", selection: $macVoice) {
                        Text("System voice").tag("")
                        ForEach(model.macVoices) { Text("\($0.name) (\($0.detail))").tag($0.id) }
                    }
                    Button("Preview") { Task { await model.previewMacVoice(macVoice) } }
                }
            } header: {
                Text("This Mac")
            } footer: {
                Footer("Plays on the outputs you pick without changing your Mac's sound setting. macOS only lists an AirPlay speaker while the Mac is playing to it; for a HomePod, add it to Home Assistant and pick it above. Add voices in System Settings > Accessibility > Spoken Content.")
            }
            Section {
                Toggle("Play on the BUSY Bar's speaker", isOn: $barSpeaker)
                Group {
                    Picker("Voice", selection: $barVoice) {
                        Text("Home Assistant's voice").tag("ha")
                        Text("This Mac's voice").tag("mac")
                    }
                    LabeledContent("Volume") {
                        Slider(value: Binding(get: { Double(barVolume) }, set: { barVolume = Int($0) }), in: 5...100, step: 5)
                        Text("\(barVolume)").monospacedDigit().frame(width: 30, alignment: .trailing)
                    }
                    HStack {
                        Spacer()
                        Button("Test on BUSY Bar") { model.testBarSpeaker() }
                    }
                }
                .disabled(!barSpeaker)
            } header: {
                Text("BUSY Bar")
            } footer: {
                Footer(barDriven
                    ? "Plays with your other speakers. On Air sets the bar's volume for each announcement."
                    : "Turn on Drive my BUSY Bar in Settings > BUSY Bar first.")
            }
            Section("Hours") {
                Stepper("From \(start):00", value: $start, in: 0...23)
                Stepper("Until \(end):00", value: $end, in: 1...24)
            }
            Section {
                HStack {
                    Spacer()
                    Button("Play Test Announcement") { model.testAnnouncement() }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.loadOutputs() }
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

    private var macChoices: [MultiPicker.Choice] {
        model.outputs.map { .init(id: $0.id, label: $0.name, group: $0.kind == .airPlay ? "AirPlay" : "Outputs") }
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

    private var summary: String {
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
    @State private var newKey = ""

    var body: some View {
        Form {
            Section {
                Toggle("Drive my BUSY Bar", isOn: $enabled)
                TextField("Address", text: $host, prompt: Text("10.0.4.20 over USB, or its Wi-Fi name or address"))
                    .onSubmit { model.resetBarConnection() }
                LabeledContent("Status", value: status)
            } footer: {
                Footer("Over Wi-Fi, a name such as busybar.example.net keeps working when the bar's address changes. On Air only talks to it when the name points to your own network.")
            }
            Section {
                LabeledContent("Access key") {
                    SecureField("Access key", text: $newKey, prompt: Text("4 to 10 digits"))
                        .labelsHidden().frame(width: 140)
                    Button("Save") {
                        KeychainCLI.write(keyService, value: newKey, label: "BUSY Bar access key")
                        newKey = ""
                        model.resetBarConnection()
                    }
                    .disabled(newKey.isEmpty)
                }
            } footer: {
                Footer("Stored in your Keychain as \"\(keyService)\". Turn on the access key on the bar so other devices on your Wi-Fi can't change it.")
            }
            Section {
                Toggle("Leave the theme's idle screen when the Mac sleeps or quits", isOn: $awayIdle)
                    .disabled(macOff)
            } footer: {
                Footer(macOff
                       ? "Mac-off mode is on, so the bar's own app takes over instead."
                       : "Without the Mac, the bar can't keep a clock, so this idle screen shows the theme's tag instead. When you're away and the Mac is home, the bar shows the full idle screen.")
            }
            Section {
                Toggle("Mac-off mode", isOn: $macOff)
            } footer: {
                Footer("For the On Air Home app on the bar: leave the bar in APPS mode with On Air Home picked. Every minute On Air sends it the next 12 hours of meetings. When the Mac sleeps or is off and Home Assistant tells the bar you're home, the app shows the clock and those meetings; when you're away, the idle screen.")
            }
            Section("Screens") {
                Toggle("Show the next meeting", isOn: $showNext)
                Stepper("Up to \(nextHours) hours ahead", value: $nextHours, in: 1...48).disabled(!showNext)
                Picker("Brightness", selection: $brightness) {
                    Text("Automatic").tag(-1)
                    ForEach([10, 25, 50, 75, 100], id: \.self) { Text("\($0)%").tag($0) }
                }
            }
            TourSettingsSection()
        }
        .formStyle(.grouped)
    }

    private var status: String {
        switch model.barStatus {
        case .ok: return "Connected" + (model.barVersion.map { ", API \($0)" } ?? "")
        case .failing(let why): return "Not reachable: \(why)"
        case .off: return "Off"
        case .unknown: return "Checking…"
        }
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
                    Text(idleIcon.isEmpty ? "The theme's" : URL(fileURLWithPath: idleIcon).lastPathComponent)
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

    var body: some View {
        let screens = model.sampleScreens(for: theme)
        let icons = SignIcons.set(for: theme, customIdle: nil)
        TimelineView(.animation(minimumInterval: 0.12)) { timeline in
            let phase = model.frozenPhase ?? timeline.date.timeIntervalSinceReferenceDate
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 8) {
                ForEach(Array(screens.enumerated()), id: \.offset) { _, item in
                    VStack(spacing: 3) {
                        LEDGrid(pixels: SignRenderer.render(item.1, icons: icons, phase: phase))
                            .frame(height: 50)
                        Text(item.0).font(.caption2).foregroundStyle(.secondary)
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

    private let onURL = "onair://focus/on?name=Do%20Not%20Disturb"
    private let offURL = "onair://focus/off"

    var body: some View {
        Form {
            Section {
                Toggle("Show Focus on the BUSY Bar", isOn: $showFocus)
                LabeledContent("Now", value: model.focusText)
                LabeledContent("Last word from Shortcuts", value: reportedAt > 0
                    ? Date(timeIntervalSince1970: reportedAt).formatted(date: .abbreviated, time: .shortened) : "Never")
            } footer: {
                Footer("A call or a meeting about to start still takes priority.")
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
                    Footer("Shows on the bar as Do Not Disturb, because macOS only says a Focus is on, not which one. Keep \"Share Focus status\" on in System Settings > Focus. If On Air is an allowed app in a Focus, that Focus doesn't count.")
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. In Shortcuts, choose Automation, then New Automation.")
                    Text("2. Choose Do Not Disturb, then \"Is Turned On\", then Run Immediately.")
                    Text("3. Add the Open URLs action with this link:")
                    CopyableLink(text: onURL)
                    Text("4. Make a second automation for \"Is Turned Off\" with:")
                    CopyableLink(text: offURL)
                }
                .font(.callout)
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
        .formStyle(.grouped)
        .onAppear { model.refreshFocusAccess() }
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

// MARK: Home Assistant

struct HomeAssistantSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.Key.haURL) private var url = ""
    @AppStorage(Prefs.Key.haTokenService) private var tokenService = "onair-ha-token"
    @AppStorage(Prefs.Key.personEntity) private var person = ""
    @State private var newToken = ""

    var body: some View {
        Form {
            Section {
                TextField("Address", text: $url, prompt: Text("http://homeassistant.local:8123"))
                LabeledContent("Status", value: status)
            }
            Section {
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
            } footer: {
                Footer("Make a token in Home Assistant under your profile, Security. Revoke it there if this Mac is lost.")
            }
            Section {
                EntityPicker(title: "Person", none: "Nobody (always treat as home)",
                             options: model.haEntities.filter { $0.domain == "person" }, selection: $person)
            } footer: {
                Footer("The sign goes blank and warnings stop when this person is away.")
            }
            Section("What On Air sends") {
                Text("sensor.onair_call, sensor.onair_next_meeting, sensor.onair_focus and sensor.onair_sign, plus an onair_meeting_soon event before each meeting.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var status: String {
        switch model.haStatus {
        case .ok: return "Connected"
        case .failing(let why): return "Not reachable: \(why)"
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

/// Page alerts (a Sev 2, say): each theme draws and says its own.
struct AlertSettingsSection: View {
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

    var body: some View {
        Section {
            Toggle("Show page alerts on the BUSY Bar", isOn: $enabled)
            Group {
                Toggle("Say them on the speakers", isOn: $speak)
                Toggle("Say the page's title", isOn: $speakTitle).disabled(!speak || !fromEmail)
                Toggle("Watch Outlook for page emails", isOn: $fromEmail)
                if fromEmail {
                    TextField("Page email sender contains", text: $sender, prompt: Text("alerts.example.com"))
                    TextField("Sender name contains", text: $senderName, prompt: Text("Optional"))
                    Picker("Show on the sign", selection: $labelMode) {
                        Text("Severity only (SEV 2)").tag("severity")
                        Text("Severity and the page's title").tag("title")
                    }
                    if labelMode == "title" {
                        Toggle("Shorten page titles with Amazon Bedrock", isOn: $aiTitles)
                    }
                    HStack {
                        Text(model.pageMailStatus ?? "Not checked yet").font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Check Now") { model.checkPageMail() }
                    }
                }
                EntityPicker(title: "Home Assistant switch", none: "None", options: switches, selection: $entity)
                TextField("Label", text: $label, prompt: Text("SEV 2"))
                Stepper("Clear after \(minutes) minutes", value: $minutes, in: 5...240, step: 5)
                LabeledContent("Links") {
                    VStack(alignment: .trailing, spacing: 4) {
                        CopyableLink(text: "onair://alert?level=SEV2")
                        CopyableLink(text: "onair://alert/off")
                    }
                }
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
            Footer(alertFooter)
        }
    }

    private var switches: [HAEntity] {
        model.haEntities.filter { ["input_boolean", "binary_sensor", "switch"].contains($0.domain) }
    }

    private var alertFooter: String {
        var parts = ["An alert takes over the sign until it's cleared here, from the switch, or after the time above."]
        if fromEmail {
            parts.append(sender.trimmingCharacters(in: .whitespaces).isEmpty
                ? "Page email is off until you enter your paging service's sender: its address, or a part of it such as its domain."
                : "On Air checks Outlook every minute for your paging service's alert emails: mail from a sender that contains the address text or the name above.")
        }
        if labelMode == "title" {
            parts.append("A page title can name a security issue, and it will be on your sign. It goes to Bedrock in your AWS account when shortening is on.")
        }
        if speak && speakTitle && fromEmail {
            parts.append("The title is spoken only when you're home: Home Assistant's text-to-speech gets the sentence (Piper runs on your own server), or the Mac says it itself.")
        } else if labelMode != "title" {
            parts.append("Only the severity leaves this Mac; Home Assistant gets on or off.")
        }
        return parts.joined(separator: " ")
    }
}
