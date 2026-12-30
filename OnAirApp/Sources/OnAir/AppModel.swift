import AppKit
import OnAirCore
import os
import ServiceManagement

/// The app's brain: watches calls, calendar, Focus and presence, then drives the
/// BUSY Bar, Home Assistant and spoken warnings. New features hang off `tick()`.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    enum Health: Equatable {
        case unknown, off, ok, failing(String)
        /// Working, but another app has the screen for now (the bar's priority rules).
        case held(String)
        var isOK: Bool { self == .ok }
    }

    // What the user sees.
    @Published private(set) var call: Platform?
    @Published private(set) var current: Meeting?
    @Published private(set) var next: Meeting?
    @Published private(set) var nextTitle: CleanTitle?
    @Published private(set) var focus: FocusState = .off
    @Published private(set) var isHome: Bool?
    @Published private(set) var screen: SignScreen = .off
    @Published private(set) var screenSince = Date()
    /// Screenshots only: draw every animation at this point in time.
    @Published private(set) var frozenPhase: TimeInterval?
    @Published private(set) var livePixels: [RGB?]?
    @Published private(set) var haStatus: Health = .unknown
    @Published private(set) var barStatus: Health = .off
    @Published private(set) var barVersion: String?
    @Published private(set) var calendarStatus: Health = .off
    @Published private(set) var calendarReadAt: Date?
    @Published private(set) var meetingCount = 0
    @Published private(set) var pausedUntil: Date?
    @Published var notice: String?
    @Published private(set) var titleStatus: Health = .off
    /// The tour (Take the Tour…) has the bar: On Air doesn't draw or announce, but Mac-off mode's
    /// heartbeat keeps going, so the bar's own app stays out of the way.
    @Published private(set) var tourActive = false

    /// A page (a Sev 2, say), from a link, Home Assistant or the Test button.
    struct PageAlert: Equatable {
        var level: String
        var since: Date
        var source: String
        /// The page's shortened title, when Settings shows titles.
        var label: String?
        /// The page's whole title, for the spoken line.
        var title: String?
    }
    @Published private(set) var alert: PageAlert?
    private var alertDue = Date.distantPast
    private var alertSpoken = false
    /// Cleared in the app while the Home Assistant switch was still on: wait for it to go off.
    private var alertDismissedWhileOn = false
    /// Page emails already turned into alerts (or older than the app), so clearing one sticks.
    private var handledPages = Set<String>()
    private var pageMailDue = Date.distantPast
    private var pageMailBusy = false
    @Published private(set) var pageMailStatus: String?

    // Lists for the pickers in Settings.
    @Published private(set) var haEntities: [HAEntity] = []
    @Published private(set) var haVoices: [HAVoice] = []
    @Published private(set) var macCalendarList: [CalendarInfo] = []
    @Published private(set) var outputs: [AudioOutput] = []
    @Published private(set) var macVoices: [MacVoice] = []

    let menuIcon = MenuBarIcon()
    let themes = ThemeStore()
    let updater = Updater()
    let awake = AwakeKeeper()
    private var iconCache: (key: String, icons: [String: PixelIcon])?
    private var lastAnim: (key: Int, name: String)?
    private let eventKit = EventKitCalendar()
    private let macSpeaker = MacSpeaker()

    private let log = Logger(subsystem: "net.leozh.OnAir", category: "app")
    private let machine = CallStateMachine()
    private let chrome = ChromeMeetChecker()
    private var meetings: [Meeting] = []
    private var urlFocus = FocusState.off
    private var phoneFocus = FocusState.off
    private var macFocus = FocusState.off
    private var announced = Set<String>()
    private var lastHA: [String: (String, Date)] = [:]
    /// What On Air last put on the bar: its key, elements and priority.
    private var barScreen = BarScreenSync()
    /// After a failed try, wait before the next one, so being away from home doesn't slow every tick.
    private var barRetryAt = Date.distantPast
    private var haRetryAt = Date.distantPast
    private var assetsUploaded = false
    private var brightnessSent: Int?
    /// Mac-off mode: when the next heartbeat for the bar's On Air Home app is due.
    private var homeStateDue = Date.distantPast
    /// Mac-off mode: the theme's idle screen in On Air Home's folder (HomeLookSync.swift).
    let homeLook = HomeLookSync()
    /// On Air Home on the bar: found, installed and kept up to date (OnAirCore/OnAirHomeInstaller.swift).
    let homeApp = OnAirHomeInstaller(bundled: AppModel.bundledOnAirHome())
    private var calendarDue = Date.distantPast
    private var presenceDue = Date.distantPast
    private var cleaning = false
    private var liveTask: Task<Void, Never>?
    private var previewSound: NSSound?
    private var started = false
    private(set) lazy var titles = TitleCleaner(cacheURL: Self.supportDir.appendingPathComponent("titles.json"))

    static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("On Air")
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        Prefs.register()
        if ProcessInfo.processInfo.arguments.contains("--demo") { return }   // screenshots: no network, no loop
        Prefs.importLegacyConfig()
        Prefs.migrateToThemes()
        Prefs.migrateSoundRoutes()
        pausedUntil = Prefs.pausedUntil
        menuIcon.run(model: self)
        refreshFocusAccess()
        if focusAccess == .notAsked, Prefs.bool(Prefs.Key.focusDirect) {
            Task { await self.requestFocusAccess() }   // once: macOS remembers the answer
        }
        // Calendar app edits (and syncs from Google or Exchange) show up without waiting 5 minutes.
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: eventKit.store, queue: .main) { _ in
            Task { @MainActor in
                if Prefs.bool(Prefs.Key.macCalendars) { self.refreshCalendar() }
            }
        }
        Task { await self.runLoop() }
    }

    // MARK: Demo data for screenshots

    enum DemoScene { case nextMeeting, onCall, doNotDisturb, meetingSoon, idle, alert }

    /// Fills the model with made-up data, so screenshots carry no real meetings or addresses.
    func applyDemo(_ scene: DemoScene) {
        let now = Date()
        let start: Date
        switch scene {
        case .meetingSoon: start = now.addingTimeInterval(150)
        case .onCall: start = now.addingTimeInterval(-600)
        case .idle: start = now.addingTimeInterval(-7200)
        default:   // about an hour and a half away, on a quarter hour
            let t = now.addingTimeInterval(5400).timeIntervalSince1970
            start = Date(timeIntervalSince1970: (t / 900).rounded(.down) * 900)
        }
        let meeting = Meeting(id: "demo", start: start, end: start.addingTimeInterval(1800), platform: .zoom,
                              title: "Q4 Budget Review with Finance")
        frozenPhase = scene == .alert ? 0.75 : 0.2   // blinking text shows; an alert at its flare
        alert = scene == .alert ? PageAlert(level: "SEV 2", since: now, source: "Test") : nil
        applyDemoLists()
        meetings = scene == .idle ? [] : [meeting]
        meetingCount = 3
        calendarReadAt = now
        calendarStatus = .ok
        haStatus = .ok
        barStatus = .ok
        barVersion = "4.2.0"
        homeApp.applyDemo(now: now)
        isHome = true
        call = scene == .onCall ? .zoom : nil
        current = scene == .onCall ? meeting : nil
        next = (scene == .onCall || scene == .idle) ? nil : meeting
        // Set directly, not through the title cache, so demo data never lands on disk.
        nextTitle = next.map { _ in CleanTitle(display: "Q4 Budget", spoken: "Q4 budget review") }
        focus = scene == .doNotDisturb ? FocusState(isOn: true, name: "Do Not Disturb", source: "Shortcuts") : .off
        if Prefs.bool(Prefs.Key.guestMode) {
            screen = GuestRoom.screen(theme, name: Prefs.string(Prefs.Key.guestName))
        } else {
            screen = SignPlanner.plan(SignInput(
                now: now, call: call, callUntil: current?.end, next: next, nextTitle: nextTitle, focus: focus,
                showFocus: true, showNext: true, showTitles: true, soonWindow: 180, nextWindow: 12 * 3600,
                isHome: true, paused: false, alternate: false, theme: theme,
                idleText: Prefs.string(Prefs.Key.idleText), idleTag: Prefs.string(Prefs.Key.idleTag),
                customIdleIcon: !Prefs.string(Prefs.Key.idleIconPath).isEmpty, alert: scene == .alert ? "SEV 2" : nil))
        }
        screenSince = now
    }

    private func runLoop() async {
        while !Task.isCancelled {
            await tick()
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    // MARK: The loop

    func tick() async {
        let now = Date()
        if let until = pausedUntil, until <= now { pausedUntil = nil; Prefs.pause(until: nil) }

        // 1. Calls
        let snap = AudioProbe.snapshot()
        let processes = ProcessList.names()
        let chromeRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == CallStateMachine.chrome }
        let tab: Bool?
        if ChromeTabPoll.needed(chromeRunning: chromeRunning, audio: snap) {
            tab = await chrome.meetTabOpen()
        } else {
            await chrome.stop()
            tab = nil
        }
        let found = machine.raw(snap, zoomMeetingProcess: processes.contains("CptHost"), meetTabOpen: tab)
        call = machine.update(found, at: now)

        // 1b. Page alerts
        if now >= alertDue { alertDue = now.addingTimeInterval(4); await refreshAlert(now) }
        if now >= pageMailDue { pageMailDue = now.addingTimeInterval(60); checkPageMail(now) }

        // 2. Calendar, presence and the iPhone's Focus (slower schedules)
        if now >= calendarDue { refreshCalendar() }
        if now >= presenceDue { presenceDue = now.addingTimeInterval(20); await refreshPresence() }
        current = CalendarRules.current(in: meetings, at: now)
        next = CalendarRules.next(in: meetings, at: now)
        nextTitle = next.map { titles.best($0.title) }
        // Shortcuts carries the Focus name, so it wins; macOS itself only says on or off.
        if Prefs.bool(Prefs.Key.focusDirect), let on = FocusReader.isFocused() {
            if on != macFocus.isOn {
                macFocus = on ? FocusState(isOn: true, name: "", source: "macOS") : .off
                log.info("focus \(on ? "on" : "off", privacy: .public) from macOS")
            }
        } else if macFocus.isOn {
            macFocus = .off
        }
        focus = urlFocus.isOn ? urlFocus : macFocus.isOn ? macFocus : phoneFocus

        // 3. Pick the screen
        let normal = SignPlanner.plan(SignInput(
            now: now, call: call, callUntil: current?.end, next: next, nextTitle: nextTitle, focus: focus,
            showFocus: Prefs.bool(Prefs.Key.showFocus), showNext: Prefs.bool(Prefs.Key.showNext),
            showTitles: Prefs.bool(Prefs.Key.showTitles),
            soonWindow: TimeInterval(Prefs.int(Prefs.Key.announceMinutes) * 60),
            nextWindow: TimeInterval(Prefs.int(Prefs.Key.nextWindowHours) * 3600),
            isHome: isHome, paused: pausedUntil != nil,
            alternate: Int(now.timeIntervalSince1970 / 3) % 2 == 1, theme: theme,
            idleText: Prefs.string(Prefs.Key.idleText), idleTag: Prefs.string(Prefs.Key.idleTag),
            customIdleIcon: !Prefs.string(Prefs.Key.idleIconPath).isEmpty,
            alert: Prefs.bool(Prefs.Key.alertsEnabled) ? alert?.level : nil, alertLabel: alert?.label))
        // Guest mode is a room sign, not a work display: it replaces meetings, flights and rides,
        // but an urgent page still comes through and Pause still blanks the bar.
        let planned = GuestRoom.activeScreen(
            normal: normal, theme: theme, name: Prefs.string(Prefs.Key.guestName),
            guestOn: Prefs.bool(Prefs.Key.guestMode), paused: pausedUntil != nil,
            pageShowing: Prefs.bool(Prefs.Key.alertsEnabled) && alert != nil)
        if planned != screen {
            if planned.kind != screen.kind { screenSince = now }
            screen = planned
        }

        // Locked at home: keep the Mac awake (on the power adapter), so the bar keeps showing
        // the same screens it would if you were at the keyboard.
        awake.update(wanted: Prefs.bool(Prefs.Key.stayAwakeHome) && isHome == true && pausedUntil == nil
                     && (Prefs.bool(Prefs.Key.barEnabled) || haStatus == .ok))
        updater.checkIfDue()
        homeApp.checkIfDue(self)

        // 4. Outputs
        await pushToBar(now)
        await pushToHomeAssistant(now)
        await maybeAnnounce(now)
        await maybeSpeakAlert()
    }

    // MARK: Calendar

    /// Reads every calendar source that is on (Outlook through the MCP server, and the Calendar
    /// app's accounts such as Google), then merges them.
    func refreshCalendar() {
        let hour = Calendar.current.component(.hour, from: Date())
        calendarDue = Date().addingTimeInterval((6..<20).contains(hour) ? 300 : 1800)
        let useMCP = Prefs.bool(Prefs.Key.calendarEnabled) && !Prefs.calendarCommandArgs.isEmpty
        let useMac = Prefs.bool(Prefs.Key.macCalendars) && EventKitCalendar.hasAccess
        guard useMCP || useMac else {
            calendarStatus = .off
            meetings = []
            meetingCount = 0
            return
        }
        let today = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: 2, to: today)!
        let mac = useMac ? eventKit.meetings(from: today, to: end, calendarIDs: Prefs.lines(Prefs.Key.macCalendarIDs)) : []
        guard useMCP else {
            apply(meetings: mac, failure: nil)
            return
        }
        let client = MCPStdioClient(command: Prefs.calendarCommandArgs)
        let tool = Prefs.string(Prefs.Key.calendarTool)
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd-yyyy"
        let args: [String: Any] = ["view": "day", "start_date": fmt.string(from: today), "end_date": fmt.string(from: end)]
        Task.detached(priority: .utility) {
            do {
                let text = try client.callTool(tool, arguments: args)
                let events = try CalendarRules.eventsJSON(fromToolText: text)
                let kept = CalendarRules.meetings(from: events, accept: ["Accept", "Organizer", "Tentative"])
                await MainActor.run { self.apply(meetings: EventKitRules.merge(kept, mac), failure: nil) }
            } catch {
                await MainActor.run {
                    // Keep the last good Outlook meetings, with fresh ones from the Calendar app.
                    let lastOutlook = self.meetings.filter { !$0.id.hasPrefix("ek:") }
                    self.apply(meetings: EventKitRules.merge(lastOutlook, mac), failure: error, keepMac: useMac)
                }
            }
        }
    }

    private func apply(meetings list: [Meeting], failure: Error?, keepMac: Bool = false) {
        if let failure {
            log.error("calendar failed: \(failure.localizedDescription, privacy: .public)")
            calendarDue = Date().addingTimeInterval(120)
            calendarStatus = .failing("Outlook: \(failure.localizedDescription)")
            guard keepMac else { return }   // keep the last good list rather than going empty
        } else {
            calendarStatus = .ok
        }
        meetings = list
        meetingCount = list.count
        calendarReadAt = Date()
        log.info("calendar: \(list.count) meetings")
        Task { await self.cleanTitles() }
    }

    // MARK: Lists for Settings

    func requestCalendarAccess() async -> Bool {
        let ok = await eventKit.requestAccess()
        loadMacCalendars()
        if ok { refreshCalendar() }
        return ok
    }

    var isDemo: Bool { ProcessInfo.processInfo.arguments.contains("--demo") }

    func loadMacCalendars() {
        guard !isDemo else { return }
        macCalendarList = EventKitCalendar.hasAccess ? eventKit.calendars() : []
    }

    func loadOutputs() {
        guard !isDemo else { return }
        outputs = AudioOutputs.list()
        macVoices = MacSpeaker.voices()
    }

    /// Made-up lists for screenshots, so no real names show.
    private func applyDemoLists() {
        func entity(_ id: String, _ name: String) -> HAEntity { HAEntity(id: id, name: name, state: "", deviceClass: "") }
        haEntities = [entity("person.you", "You"), entity("media_player.office", "Office"),
                      entity("media_player.kitchen", "Kitchen"), entity("media_player.living_room", "Living Room"),
                      entity("tts.piper", "Piper"), entity("binary_sensor.iphone_focus", "iPhone Focus")]
        haVoices = [HAVoice(id: "en_US-lessac-medium", name: "lessac (medium)"), HAVoice(id: "en_US-amy-medium", name: "amy (medium)"),
                    HAVoice(id: "en_US-ryan-high", name: "ryan (high)"), HAVoice(id: "en_GB-alan-medium", name: "alan (medium)")]
        outputs = [AudioOutput(id: "builtin", name: "MacBook Pro Speakers", kind: .builtIn, deviceUID: "builtin", dataSource: nil),
                   AudioOutput(id: "airplay#1", name: "Office", kind: .airPlay, deviceUID: "airplay", dataSource: 1),
                   AudioOutput(id: "airplay#2", name: "Kitchen", kind: .airPlay, deviceUID: "airplay", dataSource: 2)]
        macVoices = MacSpeaker.voices()
        macCalendarList = [CalendarInfo(id: "c1", title: "Work", account: "Google"),
                           CalendarInfo(id: "c2", title: "Family", account: "Google"),
                           CalendarInfo(id: "c3", title: "Calendar", account: "Exchange")]
    }

    func loadHomeAssistantLists() async {
        guard !isDemo else { return }
        guard let ha = homeAssistant() else { return }
        if let list = try? await ha.entities() { haEntities = list }
        let engine = Prefs.string(Prefs.Key.ttsEngine)
        var voices: [HAVoice] = []
        for language in ["en_US", "en_GB"] {
            voices += (try? await ha.ttsVoices(engine: engine, language: language)) ?? []
        }
        haVoices = voices
    }

    /// Plays a voice sample on this Mac, so trying voices doesn't wake the house.
    func previewHomeAssistantVoice(_ voice: String) async {
        guard let ha = homeAssistant() else { notice = "Connect Home Assistant first."; return }
        do {
            let url = try await ha.ttsAudioURL(engine: Prefs.string(Prefs.Key.ttsEngine),
                                               message: "Zoom call in 3 minutes. Q4 budget review.", voice: voice)
            let (file, _) = try await URLSession.shared.download(from: url)
            let target = FileManager.default.temporaryDirectory.appendingPathComponent("onair-voice-preview.mp3")
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: file, to: target)
            previewSound = NSSound(contentsOf: target, byReference: false)
            previewSound?.play()
        } catch {
            notice = "Voice preview failed: \(error.localizedDescription)"
        }
    }

    func previewMacVoice(_ voice: String) async {
        let builtIn = AudioOutputs.list().first { $0.kind == .builtIn }.map { [$0] } ?? []
        let chosen = AudioOutputs.resolve(Prefs.lines(Prefs.Key.macOutputs))
        do {
            try await macSpeaker.speak("Zoom call in 3 minutes. Q4 budget review.", voiceID: voice,
                                       outputs: chosen.isEmpty ? builtIn : chosen,
                                       volume: Float(Prefs.int(Prefs.Key.macVolume)) / 100)
        } catch {
            notice = "Voice preview failed: \(error.localizedDescription)"
        }
    }

    /// Asks the model to shorten titles of meetings in the next day, once per title.
    private func cleanTitles() async {
        guard Prefs.bool(Prefs.Key.aiTitles), !cleaning else { return }
        cleaning = true
        defer { cleaning = false }
        await refreshModels()   // at most daily: keeps Automatic on a model that still exists
        let soon = meetings.filter { $0.start.timeIntervalSinceNow < 86_400 && !$0.title.isEmpty }
        let todo = soon.filter { titles.cached($0.title) == nil }
        guard !todo.isEmpty else { return }
        guard let bedrock = bedrock() else { titleStatus = .failing("AWS credentials not set up"); return }
        for meeting in todo {
            do {
                let reply = try await askBedrock(TitleCleaner.prompt(for: meeting.title), client: bedrock)
                if let clean = TitleCleaner.parseModelReply(reply) {
                    titles.store(meeting.title, clean)
                } else {
                    titles.store(meeting.title, TitleCleaner.basic(meeting.title))
                }
                titleStatus = .ok
            } catch {
                titleStatus = .failing(modelAdvice(error))
                log.error("title cleanup failed: \(error.localizedDescription, privacy: .public)")
                return
            }
        }
    }

    /// Tries the chosen credentials with one tiny request, for the Test button in Settings.
    func testBedrock() async {
        if bedrockModels.isEmpty { await refreshModels() }
        guard let bedrock = bedrock() else { titleStatus = .failing("AWS credentials not set up"); return }
        titleStatus = .unknown
        do {
            _ = try await askBedrock("Reply with the single word OK.", maxTokens: 5, client: bedrock)
            titleStatus = .ok
        } catch {
            titleStatus = .failing(modelAdvice(error))
        }
    }

    // MARK: Bedrock models

    /// Claude models in the chosen Region, read from Bedrock, for the Model picker.
    @Published private(set) var bedrockModels: [BedrockModel] = []
    @Published private(set) var modelsNote: String?
    private var modelsReadAt = Date.distantPast
    private var modelsKey = ""

    private var cliCredentials: CLIProfileCredentials?

    /// The credentials and Region Bedrock calls use now. Roles Anywhere uses its stack's Region.
    private func bedrockAccess() -> (AWSCredentialSource, String, RolesAnywhereCredentials?)? {
        switch Prefs.AWSSource(rawValue: Prefs.string(Prefs.Key.awsSource)) ?? .cliProfile {
        case .cliProfile:
            let profile = Prefs.string(Prefs.Key.awsProfile).isEmpty ? "default" : Prefs.string(Prefs.Key.awsProfile)
            if cliCredentials?.profile != profile { cliCredentials = CLIProfileCredentials(profile: profile) }
            return cliCredentials.map { ($0, Prefs.string(Prefs.Key.bedrockRegion), nil) }
        case .rolesAnywhere:
            let dir = Prefs.expand(Prefs.string(Prefs.Key.awsConfigDir))
            let helperPath = Prefs.string(Prefs.Key.signingHelper)
            guard !helperPath.isEmpty else { return nil }
            let helper = Prefs.expand(helperPath)
            guard FileManager.default.isExecutableFile(atPath: helper.path) else { return nil }
            let ra = RolesAnywhereCredentials(configDir: dir, helper: helper)
            guard let cfg = try? ra.config() else { return nil }
            if rolesAnywhere?.configDir != dir || rolesAnywhere?.helper != helper { rolesAnywhere = ra }
            return (rolesAnywhere ?? ra, cfg.Region, rolesAnywhere ?? ra)
        }
    }
    private var rolesAnywhere: RolesAnywhereCredentials?

    /// The model to call: the one picked in Settings, or for Automatic, the newest Claude Haiku
    /// in the list. Without a list (an older role that can't read it), the role's own model.
    var effectiveModel: String {
        let chosen = Prefs.string(Prefs.Key.bedrockModel)
        guard chosen == BedrockCatalog.automatic || chosen.isEmpty else { return chosen }
        let region = bedrockAccess()?.1 ?? Prefs.string(Prefs.Key.bedrockRegion)
        if let best = BedrockCatalog.pickAutomatic(bedrockModels, region: region) { return best.id }
        if let ra = bedrockAccess()?.2, let cfg = try? ra.config(), cfg.ModelId != BedrockCatalog.automatic { return cfg.ModelId }
        return BedrockCatalog.fallbackModel
    }

    /// The picked model's name, for Settings.
    var effectiveModelLabel: String {
        let id = effectiveModel
        return bedrockModels.first { $0.id == id }?.label ?? id
    }

    private func bedrock() -> BedrockClient? {
        guard let (source, region, _) = bedrockAccess() else { return nil }
        return BedrockClient(credentials: source, region: region, modelId: effectiveModel)
    }

    /// Reads the model list again (at most daily unless asked, or when the source changes).
    func refreshModels(force: Bool = false) async {
        guard !isDemo else { return }   // screenshots: no AWS calls
        guard let (source, region, ra) = bedrockAccess() else {
            bedrockModels = []
            modelsNote = nil
            return
        }
        let key = "\(Prefs.string(Prefs.Key.awsSource))|\(Prefs.string(Prefs.Key.awsProfile))|\(region)"
        guard force || key != modelsKey || Date().timeIntervalSince(modelsReadAt) > 86_400 else { return }
        modelsKey = key
        modelsReadAt = Date()
        do {
            bedrockModels = try await BedrockCatalog.fetch(credentials: source, region: region)
            modelsNote = bedrockModels.isEmpty ? "No Claude models in \(region)." : nil
            let chosen = Prefs.string(Prefs.Key.bedrockModel)
            if let m = bedrockModels.first(where: { $0.id == chosen }), m.legacy {
                modelsNote = "\(m.name) is being retired. Choose a newer model, or Automatic."
            } else if chosen != BedrockCatalog.automatic, !chosen.isEmpty, !bedrockModels.contains(where: { $0.id == chosen }) {
                modelsNote = "\(chosen) isn't offered in \(region) any more. Choose another model, or Automatic."
            }
        } catch {
            bedrockModels = []
            modelsNote = ra != nil
                ? "This role can't list models, so On Air uses the model it was set up with. Click Set Up Again to let it pick and switch models."
                : "Couldn't read the model list: \(error.localizedDescription)"
            log.error("model list failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// One prompt. If the model is gone (retired, or not allowed), reads the list again and, on
    /// Automatic, tries once more with the newest model.
    private func askBedrock(_ prompt: String, maxTokens: Int = 150, client: BedrockClient) async throws -> String {
        do {
            return try await client.ask(prompt, maxTokens: maxTokens)
        } catch where BedrockCatalog.isModelProblem(error) {
            await refreshModels(force: true)
            guard let again = bedrock(), again.modelId != client.modelId else { throw error }
            log.info("model changed after an error, retrying")
            return try await again.ask(prompt, maxTokens: maxTokens)
        }
    }

    private func modelAdvice(_ error: Error) -> String {
        if case OnAirError.http(403, _) = error, Prefs.string(Prefs.Key.awsSource) == Prefs.AWSSource.rolesAnywhere.rawValue {
            return "This role isn't allowed to call \(effectiveModelLabel). Choose its own model, or click Set Up Again to allow every Claude model."
        }
        return error.localizedDescription
    }

    // MARK: IAM Roles Anywhere setup

    /// The CloudFormation template that Set Up deploys (and "Save Template…" hands out).
    static var rolesAnywhereTemplate: URL? {
        if let url = Bundle.main.url(forResource: "roles-anywhere", withExtension: "yaml") { return url }
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/roles-anywhere.yaml")
        return FileManager.default.fileExists(atPath: source.path) ? source : nil
    }

    static func tildePath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    /// Runs the whole setup with an admin profile, then switches Bedrock to the new role.
    func setUpRolesAnywhere(_ plan: RolesAnywherePlan,
                            progress: @escaping @Sendable (RolesAnywhereSetup.Step) -> Void) async throws {
        guard let template = Self.rolesAnywhereTemplate else {
            throw OnAirError.notConfigured("The CloudFormation template is missing from the app.")
        }
        let helperDir = Prefs.expand(Prefs.rolesAnywhereFolder)
        let result = try await Task.detached(priority: .userInitiated) {
            try await RolesAnywhereSetup.run(plan, template: template, helperDir: helperDir, progress: progress)
        }.value
        Prefs.set(Prefs.Key.awsConfigDir, Self.tildePath(result.configDir))
        Prefs.set(Prefs.Key.signingHelper, Self.tildePath(result.helper))
        Prefs.set(Prefs.Key.raStack, result.stackName)
        Prefs.set(Prefs.Key.raRegion, result.region)
        Prefs.set(Prefs.Key.raAdminProfile, plan.adminProfile)
        Prefs.set(Prefs.Key.awsSource, Prefs.AWSSource.rolesAnywhere.rawValue)
        titleStatus = .ok
        log.info("roles anywhere set up")
    }

    /// Deletes the stack Set Up made and the files on this Mac, and goes back to the CLI profile.
    func removeRolesAnywhere() async throws {
        let plan = RolesAnywherePlan(adminProfile: Prefs.string(Prefs.Key.raAdminProfile), region: Prefs.string(Prefs.Key.raRegion),
                                     stackName: Prefs.string(Prefs.Key.raStack), commonName: "unused",
                                     modelId: Prefs.string(Prefs.Key.bedrockModel),
                                     configDir: Prefs.expand(Prefs.string(Prefs.Key.awsConfigDir)))
        try await Task.detached(priority: .userInitiated) { try RolesAnywhereSetup.remove(plan) }.value
        for key in [Prefs.Key.raStack, Prefs.Key.raRegion, Prefs.Key.raAdminProfile] { Prefs.d.removeObject(forKey: key) }
        Prefs.set(Prefs.Key.awsSource, Prefs.AWSSource.cliProfile.rawValue)
        titleStatus = .off
        log.info("roles anywhere removed")
    }

    // MARK: Home Assistant

    func homeAssistant() -> HomeAssistantClient? {
        guard let url = URL(string: Prefs.string(Prefs.Key.haURL)),
              let token = KeychainCLI.read(Prefs.string(Prefs.Key.haTokenService)) else { return nil }
        return HomeAssistantClient(baseURL: url, token: token)
    }

    private func refreshPresence() async {
        guard let ha = homeAssistant() else { haStatus = .failing("No URL or token"); return }
        do {
            let person = Prefs.string(Prefs.Key.personEntity)
            if person.isEmpty {
                try await ha.ping()
                isHome = nil
            } else {
                isHome = try await ha.state(of: person).map { $0 == "home" }
            }
            let entity = Prefs.string(Prefs.Key.focusEntity)
            if Prefs.bool(Prefs.Key.focusFromPhone), !entity.isEmpty {
                let on = try await ha.state(of: entity) == "on"
                if on != phoneFocus.isOn { phoneFocus = FocusState(isOn: on, name: "", source: "iPhone") }
            } else if phoneFocus.isOn {
                phoneFocus = .off
            }
            haStatus = .ok
        } catch {
            haStatus = .failing(error.localizedDescription)
            isHome = nil   // unknown: the sign keeps working rather than going blank
        }
    }

    private func pushToHomeAssistant(_ now: Date) async {
        guard haStatus == .ok, now >= haRetryAt, let ha = homeAssistant() else { return }
        let share = Prefs.bool(Prefs.Key.shareTitlesWithHA)
        var nextAttrs: [String: Any] = ["friendly_name": "On-air next meeting", "device_class": "timestamp",
                                        "icon": "mdi:calendar-clock"]
        if let next {
            nextAttrs["platform"] = next.platform.rawValue
            nextAttrs["minutes_until"] = Int((next.start.timeIntervalSince(now) / 60).rounded())
            nextAttrs["end"] = ISO8601DateFormatter().string(from: next.end)
            if share, let nextTitle { nextAttrs["title"] = nextTitle.display }
        }
        let states: [(String, String, [String: Any])] = [
            ("sensor.onair_call", call?.rawValue ?? "off",
             ["friendly_name": "On-air call", "icon": call == nil ? "mdi:broadcast-off" : "mdi:broadcast",
              "platform_name": call?.displayName ?? ""]),
            ("sensor.onair_next_meeting", next.map { ISO8601DateFormatter().string(from: $0.start) } ?? "none", nextAttrs),
            ("sensor.onair_focus", focus.isOn ? "on" : "off",
             ["friendly_name": "On-air Focus", "icon": "mdi:moon-waning-crescent", "focus_name": focus.name,
              "source": focus.source]),
            ("sensor.onair_sign", screen.kind.rawValue, ["friendly_name": "On-air sign screen", "icon": "mdi:led-strip"]),
        ]
        for (entity, state, attrs) in states {
            let key = state + String(describing: attrs.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })
            if let last = lastHA[entity], last.0 == key, now.timeIntervalSince(last.1) < 60 { continue }
            do {
                try await ha.setState(entity, state: state, attributes: attrs)
                lastHA[entity] = (key, now)
                haStatus = .ok
            } catch {
                haStatus = .failing(error.localizedDescription)
                lastHA.removeAll()
                haRetryAt = now.addingTimeInterval(30)
                return
            }
        }
    }

    // MARK: Spoken warnings

    private func withinHours(_ date: Date) -> Bool {
        let hour = Calendar.current.component(.hour, from: date)
        return hour >= Prefs.int(Prefs.Key.quietStart) && hour < Prefs.int(Prefs.Key.quietEnd)
    }

    /// The theme's spoken line, such as "Bridge to ready room. Zoom call in 3 minutes. Q4 budget review."
    private func phrase(for meeting: Meeting?, minutes: Int) -> String {
        let app = meeting?.platform.spoken ?? "Zoom call"
        var title = ""
        if let meeting, Prefs.bool(Prefs.Key.speakTitles), !meeting.title.isEmpty { title = " \(titles.best(meeting.title).spoken)." }
        if meeting == nil { title = " Q4 budget review." }
        let text = fillTemplate(theme.speech.warning, ["app": app, "minutes": "\(minutes)",
                                                       "minuteWord": minutes == 1 ? "minute" : "minutes", "title": title])
        return text.replacingOccurrences(of: "..", with: ".").trimmingCharacters(in: .whitespaces)
    }

    private func maybeAnnounce(_ now: Date) async {
        guard !tourActive, !Prefs.bool(Prefs.Key.guestMode), Prefs.bool(Prefs.Key.announce),
              let next, next.announces, !announced.contains(next.id) else { return }
        let left = next.start.timeIntervalSince(now)
        guard left > 0, left <= TimeInterval(Prefs.int(Prefs.Key.announceMinutes) * 60) else { return }
        announced.insert(next.id)
        guard call == nil else { log.info("meeting soon, already on a call: not announcing"); return }
        guard atHome, withinHours(now), pausedUntil == nil else { return }
        let minutes = max(1, Int((left / 60).rounded(.up)))
        if MacActivity.speaksWarning(quietWhenActive: Prefs.bool(Prefs.Key.quietWhenActive),
                                     inUse: MacActivity.inUse(activeMinutes: Prefs.int(Prefs.Key.quietActiveMinutes))) {
            await speak(phrase(for: next, minutes: minutes), as: .warning)
        } else {
            log.info("meeting soon, Mac in use: warning on the screens only")
        }
        if let ha = homeAssistant() {
            var data: [String: Any] = ["platform": next.platform.rawValue, "minutes": minutes]
            if Prefs.bool(Prefs.Key.shareTitlesWithHA) { data["title"] = titles.best(next.title).display }
            try? await ha.fireEvent("onair_meeting_soon", data: data)
        }
    }

    // MARK: Page alerts

    func raiseAlert(level: String, source: String, label: String? = nil, title: String? = nil) {
        let severity = level.trimmingCharacters(in: .whitespaces).isEmpty ? "SEV 2" : level
        if alert?.level != severity || (title != nil && title != alert?.title) { alertSpoken = false }
        alert = PageAlert(level: severity, since: alert?.since ?? Date(), source: source, label: label ?? alert?.label,
                          title: title ?? alert?.title)
        log.info("alert on from \(source, privacy: .public)")
        Task { await self.tick() }
    }

    /// Clears the alert here, and turns the Home Assistant switch off too when it's a helper.
    func clearAlert() {
        let wasFromHA = alert?.source == "Home Assistant"
        alert = nil
        alertSpoken = false
        let entity = Prefs.string(Prefs.Key.alertEntity)
        if !entity.isEmpty, let ha = homeAssistant() {
            if entity.hasPrefix("input_boolean.") {
                Task { try? await ha.callService("input_boolean", "turn_off", data: ["entity_id": entity]) }
            } else if wasFromHA {
                alertDismissedWhileOn = true
            }
        }
        Task { await self.tick() }
    }

    func testAlert() {
        raiseAlert(level: Prefs.string(Prefs.Key.alertLabel), source: "Test")
    }

    private func refreshAlert(_ now: Date) async {
        if let a = alert, now.timeIntervalSince(a.since) > Double(max(1, Prefs.int(Prefs.Key.alertMinutes))) * 60 {
            log.info("alert cleared after the time limit")
            clearAlert()
        }
        let entity = Prefs.string(Prefs.Key.alertEntity)
        guard !entity.isEmpty, let ha = homeAssistant(), let state = try? await ha.state(of: entity) else { return }
        let on = !["off", "unavailable", "unknown", "", "0", "false", "none"].contains(state.lowercased())
        if on, alert == nil, !alertDismissedWhileOn {
            raiseAlert(level: Prefs.string(Prefs.Key.alertLabel), source: "Home Assistant")
        } else if !on {
            alertDismissedWhileOn = false
            if alert?.source == "Home Assistant" { alert = nil; alertSpoken = false }
        }
    }

    /// Looks in Outlook for your paging service's page emails, from the sender set in Settings,
    /// through the same MCP server as the calendar. Only the severity is used; the subject stays on this Mac.
    func checkPageMail(_ now: Date = Date()) {
        guard Prefs.bool(Prefs.Key.alertsEnabled), Prefs.bool(Prefs.Key.pageFromEmail), !pageMailBusy else { return }
        guard !Prefs.calendarCommandArgs.isEmpty else {
            pageMailStatus = "Needs the Outlook MCP server (Settings > Calendar)"
            return
        }
        let sender = Prefs.string(Prefs.Key.pageSender).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sender.isEmpty else {
            pageMailStatus = "Off until you enter the sender"
            return
        }
        let senderName = Prefs.string(Prefs.Key.pageSenderName)
        pageMailBusy = true
        let client = MCPStdioClient(command: Prefs.calendarCommandArgs)
        let window = Double(max(1, Prefs.int(Prefs.Key.alertMinutes))) * 60
        let firstLook = handledPages.isEmpty && pageMailStatus == nil
        Task.detached(priority: .utility) {
            let result = Result { try client.callTool("email_search", arguments: PageMail.searchArguments(sender: sender, now: now)) }
            await MainActor.run {
                self.pageMailBusy = false
                switch result {
                case .failure(let error):
                    self.pageMailStatus = "Couldn't check Outlook: \(error.localizedDescription)"
                case .success(let text):
                    let pages = PageMail.pages(fromToolText: text, sender: sender, senderName: senderName, now: now, window: window)
                    let time = now.formatted(date: .omitted, time: .shortened)
                    self.pageMailStatus = pages.isEmpty ? "No pages (checked \(time))" : "\(pages.count) recent page email (checked \(time))"
                    for page in pages where !self.handledPages.contains(page.id) {
                        self.handledPages.insert(page.id)
                        // On the first look, only a page that's still unread counts.
                        if firstLook && !page.unread { continue }
                        self.log.info("page email found")
                        let level = page.severity ?? Prefs.string(Prefs.Key.alertLabel)
                        let wantTitle = Prefs.string(Prefs.Key.pageLabelMode) == "title" && !page.title.isEmpty
                        self.raiseAlert(level: level, source: "Outlook",
                                        label: wantTitle ? PageMail.shortLabel(page.title) : nil,
                                        title: page.title.isEmpty ? nil : page.title)
                        if wantTitle { Task { await self.cleanPageTitle(page.title) } }
                    }
                }
            }
        }
    }

    /// Shortens the page's title with Bedrock (once per title, cached like meeting titles), then
    /// updates the alert. The title stays in your AWS account and on this Mac.
    private func cleanPageTitle(_ title: String) async {
        guard Prefs.bool(Prefs.Key.aiPageTitles) else { return }
        let key = "page: " + title
        if let cached = titles.cached(key) { return setAlertLabel(cached.display, for: title) }
        guard let bedrock = bedrock() else { return }
        do {
            let reply = try await askBedrock(PageMail.prompt(for: title), maxTokens: 80, client: bedrock)
            guard let clean = TitleCleaner.parseModelReply(reply) else { return }
            let display = PageMail.shortLabel(clean.display, max: 14)
            titles.store(key, CleanTitle(display: display, spoken: clean.spoken))
            setAlertLabel(display, for: title)
        } catch {
            log.error("page title cleanup failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func setAlertLabel(_ label: String, for title: String) {
        guard var a = alert, a.source == "Outlook" else { return }
        a.label = label
        alert = a
    }

    /// The theme's alert line, once per alert, when you're home and not on a call.
    private func maybeSpeakAlert() async {
        guard !tourActive, let a = alert, !alertSpoken, Prefs.bool(Prefs.Key.alertsEnabled), Prefs.bool(Prefs.Key.alertSpeak) else { return }
        alertSpoken = true
        guard call == nil, atHome, pausedUntil == nil, withinHours(Date()) else { return }
        await speak(alertLine(level: a.level, title: a.title), as: .alert, alert: await alertClip())
    }

    /// The theme's page-alert sound, when Settings plays it before the line: your file in
    /// Sounds/<theme>/alert.*, else a built-in theme's own. Nil: the line alone.
    private func alertClip() async -> AlertClip? {
        guard Prefs.bool(Prefs.Key.alertSoundFirst) else { return nil }
        let slug = theme.slug, folder = TourPrefs.soundsFolder
        let clip = await Task.detached(priority: .userInitiated) { AlertClip.load(theme: slug, folder: folder) }.value
        if let clip { log.info("alert sound: \(clip.source, privacy: .public), \(String(format: "%.1f", clip.seconds), privacy: .public) s") }
        return clip
    }

    /// The theme's alert line, such as "Red alert. Sev 2.", then the page's title when Settings says so.
    private func alertLine(level: String, title: String?) -> String {
        let spokenLevel = level.capitalized.replacingOccurrences(of: "Sev", with: "Sev ").replacingOccurrences(of: "  ", with: " ")
        var line = fillTemplate(theme.speech.alert, ["level": spokenLevel])
        if Prefs.bool(Prefs.Key.alertSpeakTitle), let title { line += " " + PageMail.spokenTitle(title) }
        return line
    }

    var alertText: String? {
        guard let a = alert else { return nil }
        return "\(a.level) alert (\(a.source)), since \(a.since.formatted(date: .omitted, time: .shortened))"
    }

    func testAnnouncement() {
        Task {
            let minutes = Prefs.int(Prefs.Key.announceMinutes)
            await speak("Test. " + phrase(for: next, minutes: minutes), as: .warning)
        }
    }

    /// Test Page Alert (Settings > Sound & Alerts > Page alerts, and the Page alerts row in Settings > Sound & Alerts): the
    /// theme's alert sound when that's on, then its line, where the row says, without putting an
    /// alert on the sign (Test Alert does that).
    func testPageAlert() {
        Task {
            await speak("Test. " + alertLine(level: Prefs.string(Prefs.Key.alertLabel), title: nil), as: .alert,
                        alert: await alertClip())
        }
    }

    /// The Test buttons in Settings > Sound & Alerts, one per output.
    func testOutput(_ output: SoundOutput) {
        let place: String
        switch output {
        case .homeAssistant: place = "your house speakers"
        case .mac: place = "this Mac"
        case .bar: place = "your BUSY Bar's speaker"
        }
        Task { await speak("Test. This is On Air, on \(place).", on: [output]) }
    }

    /// The outputs that are set up: Home Assistant speakers chosen, Mac outputs chosen, the bar driven.
    var soundOutputsSetUp: Set<SoundOutput> {
        var set: Set<SoundOutput> = []
        if !Prefs.speakerList.isEmpty { set.insert(.homeAssistant) }
        if !Prefs.lines(Prefs.Key.macOutputs).isEmpty { set.insert(.mac) }
        // barClient()'s own check, without reading the Keychain.
        if Prefs.bool(Prefs.Key.barEnabled), !Prefs.string(Prefs.Key.barHost).isEmpty { set.insert(.bar) }
        return set
    }

    /// Speaks `text` where Settings > Sound & Alerts sends this kind of sound, after `alert`'s sound when given.
    func speak(_ text: String, as kind: SoundKind, alert: AlertClip? = nil) async {
        let outputs = Prefs.routing.outputs(for: kind, available: soundOutputsSetUp)
        guard !outputs.isEmpty else {
            notice = "No output is set to play \(kind.label.lowercased()). Choose where in Settings > Sound & Alerts."
            return
        }
        await speak(text, on: outputs, alert: alert)
    }

    /// Speaks on the given outputs at the same time: Home Assistant's speakers (Piper), this Mac's
    /// outputs, and the BUSY Bar's own speaker, each at its own volume. With `alert`, each output
    /// plays its sound first (AlertSoundTiming): this Mac and the bar as one clip, the house
    /// speakers as the sound, then the line.
    func speak(_ text: String, on outputs: Set<SoundOutput>, alert: AlertClip? = nil) async {
        let speakers = outputs.contains(.homeAssistant) ? Prefs.speakerList : []
        let macIDs = outputs.contains(.mac) ? Prefs.lines(Prefs.Key.macOutputs) : []
        let onBar = outputs.contains(.bar)
        async let viaBar: String? = onBar ? speakOnBar(text, alert: alert) : nil
        var problems: [String] = []
        if outputs.contains(.homeAssistant), speakers.isEmpty { problems.append("No Home Assistant speakers are chosen") }
        if outputs.contains(.mac), macIDs.isEmpty { problems.append("No Mac outputs are chosen") }
        let ha = speakers.isEmpty ? nil : homeAssistant()
        if !speakers.isEmpty, ha == nil { problems.append("Home Assistant isn't set up") }
        async let viaHA = speakOnHomeAssistant(ha, speakers: speakers, text: text, alert: alert)
        if !macIDs.isEmpty {
            let targets = AudioOutputs.resolve(macIDs)
            if targets.isEmpty {
                problems.append("The Mac speakers you chose aren't available")
            } else {
                let voice = Prefs.string(Prefs.Key.macVoice), volume = Float(Prefs.int(Prefs.Key.macVolume)) / 100
                do {
                    if let alert {
                        let speech = await macSpeaker.renderForBar(text, voiceID: voice)
                        try await macSpeaker.play(pcm: alert.then(speech), outputs: targets, volume: volume)
                    } else {
                        try await macSpeaker.speak(text, voiceID: voice, outputs: targets, volume: volume)
                    }
                } catch { problems.append("Mac: \(error.localizedDescription)") }
            }
        }
        let (haProblem, haNote) = await viaHA
        if let haProblem { problems.append(haProblem) }
        if let barProblem = await viaBar { problems.append(barProblem) }
        notice = problems.isEmpty ? haNote : "Announcement failed. " + problems.joined(separator: ". ")
    }

    /// Media links of alert sounds already in Home Assistant's media, by its address and the
    /// sound's file name, so a sound is uploaded once (per run of On Air).
    private var alertSoundsInHA: [String: String] = [:]

    /// The house speakers: the alert's sound first, when given, then the line through Home
    /// Assistant's TTS. If the sound can't be uploaded or played, the line is still spoken, at once.
    /// Returns a problem (the line failed) and a note (only the sound failed).
    private func speakOnHomeAssistant(_ ha: HomeAssistantClient?, speakers: [String], text: String,
                                      alert: AlertClip?) async -> (String?, String?) {
        guard let ha, !speakers.isEmpty else { return (nil, nil) }
        let volume = Prefs.int(Prefs.Key.volume)
        var note: String?
        if let alert {
            let key = "\(ha.baseURL.absoluteString)|\(alert.uploadName)"
            do {
                let id: String
                if let known = alertSoundsInHA[key] {
                    id = known
                } else {
                    id = try await Self.uploadAlertSound(alert, to: ha)
                    alertSoundsInHA[key] = id
                    log.info("home assistant: uploaded \(alert.uploadName, privacy: .public)")
                }
                if let problem = await Self.playOnHomeAssistant(ha, speakers: speakers, link: id, volume: volume) {
                    alertSoundsInHA[key] = nil   // gone from Home Assistant's media, say: upload again next time
                    throw OnAirError.badReply(problem)
                }
                let wait = AlertSoundTiming(.homeAssistant, soundSeconds: alert.seconds).voiceAt
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            } catch {
                log.error("home assistant alert sound: \(error.localizedDescription, privacy: .public)")
                note = "The house speakers didn't play the alert sound (\(error.localizedDescription)). Uploading it to Home Assistant's media needs an administrator's token. The line was still spoken."
            }
        }
        let link = HomeAssistantClient.ttsMediaID(engine: Prefs.string(Prefs.Key.ttsEngine), message: text,
                                                  voice: Prefs.string(Prefs.Key.haVoice))
        return (await Self.playOnHomeAssistant(ha, speakers: speakers, link: link, volume: volume), note)
    }

    /// Puts the sound in Home Assistant's media, in its onair folder if you've made one, else at the top.
    nonisolated private static func uploadAlertSound(_ alert: AlertClip, to ha: HomeAssistantClient) async throws -> String {
        let wav = BarSound.wav(alert.pcm), name = alert.uploadName
        do {
            return try await ha.uploadMedia(wav, filename: name, contentType: "audio/wav", folder: HomeAssistantClient.mediaFolder)
        } catch {
            return try await ha.uploadMedia(wav, filename: name, contentType: "audio/wav", folder: HomeAssistantClient.mediaRoot)
        }
    }

    /// Its own synthesizer, so the bar's copy renders while the Mac's outputs play.
    private let barSynth = MacSpeaker()
    private var barSoundName = "speech-b.wav"

    /// Says `text` on the BUSY Bar's speaker, in Home Assistant's voice (Piper) or this Mac's,
    /// after `alert`'s sound in the same clip when given. Two file names in turn, so a new clip
    /// never overwrites one that's playing.
    func speakOnBar(_ text: String, alert: AlertClip? = nil) async -> String? {
        guard let bar = barClient() else { return "BUSY Bar: turn on Drive my BUSY Bar in Settings > BUSY Bar" }
        do {
            var pcm: Data
            if Prefs.string(Prefs.Key.barVoice) != "mac", let ha = homeAssistant() {
                let url = try await ha.ttsAudioURL(engine: Prefs.string(Prefs.Key.ttsEngine), message: text,
                                                   voice: Prefs.string(Prefs.Key.haVoice))
                let (file, _) = try await URLSession.shared.download(from: url)
                let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension
                let local = FileManager.default.temporaryDirectory.appendingPathComponent("onair-bar-speech.\(ext)")
                try? FileManager.default.removeItem(at: local)
                try FileManager.default.moveItem(at: file, to: local)
                defer { try? FileManager.default.removeItem(at: local) }
                pcm = try BarSound.pcm(fromFile: local)
            } else {
                pcm = await barSynth.renderForBar(text, voiceID: Prefs.string(Prefs.Key.macVoice))
            }
            guard !pcm.isEmpty else { return "BUSY Bar: no speech audio" }
            if let alert { pcm = alert.then(pcm) }
            barSoundName = barSoundName == "speech-a.wav" ? "speech-b.wav" : "speech-a.wav"
            try await bar.uploadAsset(barSoundName, data: pcm)
            try await bar.setVolume(Prefs.int(Prefs.Key.barVolume))
            try await bar.play(sound: barSoundName)
            log.info("bar: speaking \(String(format: "%.1f", BarSound.seconds(pcm)), privacy: .public) s")
            return nil
        } catch {
            log.error("bar sound: \(error.localizedDescription, privacy: .public)")
            return "BUSY Bar: \(error.localizedDescription)"
        }
    }

    nonisolated private static func playOnHomeAssistant(_ ha: HomeAssistantClient?, speakers: [String], link: String,
                                                        volume: Int) async -> String? {
        guard let ha, !speakers.isEmpty else { return nil }
        do {
            try await ha.callService("media_player", "play_media", data: [
                "entity_id": speakers, "announce": true, "media_content_type": "music",
                "media_content_id": link, "extra": ["volume": volume]])
            return nil
        } catch {
            return "Home Assistant: \(error.localizedDescription)"
        }
    }

    // MARK: BUSY Bar

    func barClient() -> BusyBarClient? {
        guard Prefs.bool(Prefs.Key.barEnabled), !Prefs.string(Prefs.Key.barHost).isEmpty else { return nil }
        return BusyBarClient(host: Prefs.string(Prefs.Key.barHost),
                             accessKey: KeychainCLI.read(Prefs.string(Prefs.Key.barKeyService)))
    }

    var icons: [String: PixelIcon] {
        let key = "\(theme.slug)|\(Prefs.string(Prefs.Key.idleIconPath))|\(themes.themes.count)"
        if let cached = iconCache, cached.key == key { return cached.icons }
        let custom = Prefs.string(Prefs.Key.idleIconPath)
        let customIcon = custom.isEmpty ? nil : PixelIcon.load(from: Prefs.expand(custom))
        var set = SignIcons.set(for: theme, customIdle: customIcon)
        GuestRoom.addIcons(theme, to: &set)
        iconCache = (key, set)
        return set
    }

    // MARK: Themes

    var theme: SignTheme { themes.current }

    func setTheme(_ slug: String) {
        UserDefaults.standard.set(slug, forKey: Prefs.Key.themeSlug)
        iconCache = nil
        resetBarConnection()
        objectWillChange.send()
        Task { await self.tick() }
    }

    /// One preview in Settings > Theme: its label, its pixels at a moment (seconds), and where a
    /// still picture of it (a snapshot) should look, past any opening such as Bond's dark beat.
    struct ThemeSample {
        let label: String
        let stillOffset: Double
        let pixels: (Double) -> [RGB?]
    }

    /// Made-up screens that show a theme in Settings, moving and taking turns like the bar: idle,
    /// the next meeting, 3 minutes before, on a call, Do Not Disturb, a page, a flight next, the
    /// live flight screen On Air Home shows while you travel, and its Uber ride home after landing.
    func sampleScreens(for theme: SignTheme) -> [ThemeSample] {
        let now = Date()
        let soon = Meeting(id: "sample", start: now.addingTimeInterval(150), end: now.addingTimeInterval(1950),
                           platform: .zoom, title: "Q4 Budget Review")
        let later = Meeting(id: "later", start: now.addingTimeInterval(5400), end: now.addingTimeInterval(7200),
                            platform: .zoom, title: "Q4 Budget Review")
        let flight = Meeting(id: "flight", start: now.addingTimeInterval(9000), end: now.addingTimeInterval(16_200),
                             platform: .other, title: "SEA-LAX ZZ 123", flight: TourScript.flight)
        let title = CleanTitle(display: "Q4 Budget", spoken: "Q4 budget review")
        let flightTitle = CleanTitle(display: "SEA-LAX ZZ 123", spoken: "flight")
        let icons = SignIcons.set(for: theme, customIdle: nil)
        var guestIcons = icons
        GuestRoom.addIcons(theme, to: &guestIcons)
        func sample(_ label: String, still: Double = 0, call: Platform? = nil, next: Meeting? = nil,
                    nextTitle: CleanTitle? = nil, focus: FocusState = .off, alert: String? = nil) -> ThemeSample {
            ThemeSample(label: label, stillOffset: still) { phase in
                let screen = SignPlanner.plan(SignInput(
                    now: now, call: call, callUntil: call == nil ? nil : soon.end, next: next, nextTitle: nextTitle ?? title,
                    focus: focus, showFocus: true, showNext: true, showTitles: true, soonWindow: 180, nextWindow: 43_200,
                    isHome: true, paused: false, alternate: Int(max(0, phase) / 3) % 2 == 1, theme: theme, alert: alert))
                return SignRenderer.render(screen, icons: icons, phase: phase)
            }
        }
        let live = ThemeSample(label: "In flight (Mac off, you're away)", stillOffset: 0) { phase in
            let percent = 25 + 50 * max(0, phase).truncatingRemainder(dividingBy: 30) / 30
            return LiveFlightScreen.render(TourScreens.liveFlight(percent: percent, now: now), theme: theme,
                                           icons: icons, phase: phase)
        }
        let ride = ThemeSample(label: "Uber ride home (Mac off, after landing)", stillOffset: 0) { phase in
            UberRideScreen.render(TourScreens.ride(now: now), theme: theme, icons: icons, phase: phase)
        }
        let guest = ThemeSample(label: "Guest room", stillOffset: 0) { phase in
            SignRenderer.render(GuestRoom.screen(theme, name: "Maya"), icons: guestIcons, phase: phase)
        }
        return [sample("Idle", still: 13.5), sample("Next meeting", next: later), sample("3 minutes before", next: soon),
                sample("On a call", call: .zoom),
                sample("Do Not Disturb", focus: FocusState(isOn: true, name: "Do Not Disturb", source: "")),
                sample("Page alert", alert: Prefs.string(Prefs.Key.alertLabel)),
                sample("Next flight", next: flight, nextTitle: flightTitle), live, ride, guest]
    }

    func reloadThemes() {
        themes.reload()
        iconCache = nil
        resetBarConnection()
        objectWillChange.send()
        Task { await self.tick() }
    }

    /// The tour takes the bar, then gives it back: On Air redraws its own screen at once.
    func setTourActive(_ on: Bool) {
        guard on != tourActive else { return }
        tourActive = on
        guard !on else { return }
        resetBarConnection()
        Task { await self.tick() }
    }

    func resetBarConnection() {
        barRetryAt = .distantPast
        assetsUploaded = false
        brightnessSent = nil
        barScreen.reset()
        lastAnim = nil
        homeStateDue = .distantPast
        homeLook.reset()
    }

    /// On Air Home was just installed or updated, which wiped its folder: state.json goes out
    /// again at once (naming no look), and the theme's look goes back on a tick that runs now.
    func onAirHomeInstalled() {
        homeLook.forget()
        homeStateDue = .distantPast
        barRetryAt = .distantPast
        Task { await tick() }
    }

    /// Mac-off mode's state.json for the bar's On Air Home app, with Settings' own windows and titles.
    private func homeState(_ now: Date, online: Bool) -> Data {
        BarHome.state(now: now, online: online, meetings: meetings,
                      title: { Prefs.bool(Prefs.Key.showTitles) ? self.titles.best($0.title).display : nil },
                      theme: theme.slug, soonWindow: TimeInterval(Prefs.int(Prefs.Key.announceMinutes) * 60),
                      nextWindow: Prefs.bool(Prefs.Key.showNext) ? TimeInterval(Prefs.int(Prefs.Key.nextWindowHours) * 3600) : 0,
                      look: homeLook.stateField)
    }

    private func pushToBar(_ now: Date) async {
        guard let bar = barClient() else { barStatus = .off; return }
        guard now >= barRetryAt else { return }
        do {
            if !assetsUploaded {
                barVersion = try await bar.version()
                for (name, icon) in icons { if let png = icon.png() { try await Self.upload("\(name).png", png, to: bar) } }
                assetsUploaded = true
            }
            let brightness = Prefs.int(Prefs.Key.brightness)
            if brightness >= 0, brightness != brightnessSent {
                try await bar.setBrightness(brightness)
                brightnessSent = brightness
            }
            // Mac-off mode: the heartbeat. If the bar won't take it, this counts as a bar failure,
            // so On Air backs off and its screen lapses, the same as a Mac that's gone.
            if Prefs.bool(Prefs.Key.macOffMode), now >= homeStateDue {
                try await bar.writeFile(BarHome.statePath, data: homeState(now, online: true))
                homeStateDue = now.addingTimeInterval(BarHome.heartbeat)
            }
            if tourActive { barStatus = .ok; return }   // the tour has the screen; the heartbeat above keeps going
            // Not while On Air Home is being installed: the install empties the folder the look goes in.
            if Prefs.bool(Prefs.Key.macOffMode), !homeApp.isInstalling, await syncHomeLook(bar, now) {
                homeStateDue = .distantPast
            }
            var payload = SignPlanner.drawPayload(screen, application: bar.application)
            if screen.isAnimated {
                // Moving screens go to the bar as one looping .anim of exactly what the preview draws.
                let fps = screen.animationFPS ?? (screen.kind == .alert ? 12 : 8)
                let frames = SignRenderer.frames(screen, icons: icons, fps: fps)
                var hasher = Hasher()
                for f in frames { for p in f { hasher.combine(p) } }
                let key = hasher.finalize()
                if lastAnim?.key != key {
                    // Two names in turn: the new loop never overwrites the one that's playing,
                    // and old loops don't pile up on the bar.
                    let name = lastAnim?.name == "screen-a.anim" ? "screen-b.anim" : "screen-a.anim"
                    try await Self.upload(name, BusyAnim.encode(frames: frames, fps: fps), to: bar)
                    lastAnim = (key, name)
                }
                payload = ["application_name": bar.application, "priority": SignPlanner.priority(for: screen.kind), "elements": [
                    ["id": "screen", "type": "animation", "path": lastAnim!.name, "loop": true, "x": 0, "y": 0, "display": "front"],
                ]]
            }
            // Live screens expire if the Mac stops refreshing them (it redraws every minute).
            payload = payload.map { SignPlanner.withTimeout($0, seconds: SignPlanner.liveTimeout) }
            let key = payload.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
                .map { String(decoding: $0, as: UTF8.self) } ?? "off"
            let changed = barScreen.last?.key != key
            // A copy, so a reset while the draw is out doesn't overlap this write.
            var sync = barScreen
            let outcome = try await sync.push(payload, key: key, now: now, to: bar)
            barScreen = sync
            if outcome == .held {
                // Not a lost connection: keep what On Air knows about the bar and try again soon.
                if case .held = barStatus {} else { log.info("bar: screen held by a higher-priority app") }
                barStatus = .held("Another app has the screen. On Air tries again every 30 seconds.")
                barRetryAt = now.addingTimeInterval(30)
                return
            }
            if outcome == .drew, changed { log.info("bar: drew \(String(describing: self.screen.kind), privacy: .public)") }
            barStatus = .ok
        } catch {
            log.error("bar: \(error.localizedDescription, privacy: .public)")
            barStatus = .failing(error.localizedDescription)
            resetBarConnection()
            barRetryAt = now.addingTimeInterval(30)
        }
    }

    /// The bar can't overwrite a file it is playing (HTTP 508, "Failed to open file for writing"),
    /// which happens after a restart, when On Air no longer knows which loop is on screen. Then
    /// it clears On Air's screen and tries once more.
    static func upload(_ name: String, _ data: Data, to bar: BusyBarClient) async throws {
        do {
            try await bar.uploadAsset(name, data: data)
        } catch OnAirError.http(508, _) {
            try await bar.clear()
            try await bar.uploadAsset(name, data: data)
        }
    }

    /// Before the Mac sleeps or On Air quits: leave the theme's idle screen on the bar, without the
    /// clock (which would stop) and with no time limit, so the bar never keeps a stale ON AIR.
    /// In Mac-off mode, hand the screen to the bar's On Air Home app instead.
    func leaveIdleOnBar() async {
        if Prefs.bool(Prefs.Key.macOffMode), let bar = barClient() {
            do {
                try await bar.writeFile(BarHome.statePath, data: homeState(Date(), online: false))
                try await bar.clear()
                barScreen.reset()
                log.info("handed the bar to On Air Home")
            } catch {
                log.error("couldn't hand the bar to On Air Home: \(error.localizedDescription, privacy: .public)")
            }
            return
        }
        guard let bar = barClient() else { return }
        let input = SignInput(
            now: Date(), call: nil, callUntil: nil, next: nil, nextTitle: nil, focus: .off, showFocus: false,
            showNext: false, showTitles: false, soonWindow: 0, nextWindow: 0, isHome: true, paused: false,
            alternate: false, theme: theme, idleText: Prefs.string(Prefs.Key.idleText), idleTag: Prefs.string(Prefs.Key.idleTag),
            customIdleIcon: !Prefs.string(Prefs.Key.idleIconPath).isEmpty)
        let guestOn = Prefs.bool(Prefs.Key.guestMode) && pausedUntil == nil
        guard guestOn || Prefs.bool(Prefs.Key.awayIdle) else { return }
        let away = guestOn ? GuestRoom.screen(theme, name: Prefs.string(Prefs.Key.guestName)) : SignPlanner.away(input)
        do {
            if !assetsUploaded {
                for (name, icon) in icons { if let png = icon.png() { try await Self.upload("\(name).png", png, to: bar) } }
                assetsUploaded = true
            }
            var payload = SignPlanner.drawPayload(away, application: bar.application)
            if away.isAnimated {
                let fps = away.animationFPS ?? 8
                let frames = SignRenderer.frames(away, icons: icons, fps: fps)
                let name = lastAnim?.name == "screen-a.anim" ? "screen-b.anim" : "screen-a.anim"
                try await Self.upload(name, BusyAnim.encode(frames: frames, fps: fps), to: bar)
                lastAnim = nil
                payload = ["application_name": bar.application, "priority": SignPlanner.priority(for: away.kind), "elements": [
                    ["id": "screen", "type": "animation", "path": name, "loop": true, "x": 0, "y": 0, "display": "front"],
                ]]
            }
            try await bar.clear()
            if let payload { try await bar.draw(SignPlanner.withTimeout(payload, seconds: nil)) }
            barScreen.reset()
            if guestOn { log.info("left the guest room screen on the bar") }
            else { log.info("left the idle screen on the bar") }
        } catch {
            log.error("couldn't leave the idle screen: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// While the menu bar window is open, mirror the device's own screen.
    func setLiveView(_ on: Bool) {
        liveTask?.cancel()
        liveTask = nil
        livePixels = nil
        guard on else { return }
        liveTask = Task {
            while !Task.isCancelled {
                if let bar = self.barClient(), let pixels = try? await bar.frontScreen() {
                    self.livePixels = pixels
                } else {
                    self.livePixels = nil
                }
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
        }
    }

    // MARK: Focus and URLs

    /// onair://focus/on?name=Do%20Not%20Disturb, onair://focus/off, onair://refresh, onair://test-announcement,
    /// onair://test-page-alert
    func handle(_ url: URL) {
        guard url.scheme == "onair" else { return }
        let parts = ([url.host ?? ""] + url.pathComponents.filter { $0 != "/" }).filter { !$0.isEmpty }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch parts.first {
        case "focus":
            let on = parts.dropFirst().first != "off"
            let name = query.first { $0.name == "name" }?.value ?? ""
            urlFocus = on ? FocusState(isOn: true, name: name, source: "Shortcuts") : .off
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Prefs.Key.focusReportedAt)
            log.info("focus \(on ? "on" : "off", privacy: .public) from Shortcuts")
            Task { await self.tick() }
        case "alert":
            if parts.dropFirst().first == "off" { clearAlert() }
            else {
                let level = query.first { $0.name == "level" }?.value ?? Prefs.string(Prefs.Key.alertLabel)
                raiseAlert(level: level, source: "link")
            }
        case "refresh":
            refreshCalendar()
        case "test-announcement":
            testAnnouncement()
        case "test-page-alert":
            testPageAlert()
        default:
            log.info("unknown URL \(url.absoluteString, privacy: .public)")
        }
    }

    // MARK: Pause

    func pause(for interval: TimeInterval?) {
        let until = interval.map { Date().addingTimeInterval($0) }
        pausedUntil = until
        Prefs.pause(until: until)
        Task { await self.tick() }
    }

    func pauseUntilTomorrow() {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))!
        let morning = Calendar.current.date(byAdding: .hour, value: Prefs.int(Prefs.Key.quietStart), to: tomorrow)!
        pause(for: morning.timeIntervalSinceNow)
    }

    // MARK: Text for the UI

    var menuSymbol: String {
        if alert != nil { return "exclamationmark.triangle.fill" }
        if pausedUntil != nil { return "pause.circle" }
        if call != nil { return "dot.radiowaves.left.and.right" }
        if focus.isOn { return "moon.fill" }
        return "antenna.radiowaves.left.and.right"
    }

    var callText: String { call.map { "On a \($0.displayName) call" } ?? "Not on a call" }

    var nextText: String {
        guard let next else { return calendarStatus == .off ? "Calendar is off" : "No more meetings today" }
        let clock = next.start.formatted(date: .omitted, time: .shortened)
        let time: String
        if Calendar.current.isDateInToday(next.start) { time = clock }
        else if Calendar.current.isDateInTomorrow(next.start) { time = "Tomorrow \(clock)" }
        else { time = next.start.formatted(.dateTime.weekday(.abbreviated).hour().minute()) }
        let title = nextTitle?.display ?? next.platform.displayName
        return "\(time) · \(next.platform.displayName) · \(title)"
    }

    var focusText: String {
        guard focus.isOn else { return focusLinked ? "Focus is off" : "Focus is off · Mac not linked yet" }
        let name = focus.name.isEmpty ? "Focus" : focus.name
        return "\(name) is on (\(focus.source))"
    }

    /// True once Focus can reach the app: macOS shares it, or a Shortcuts automation has reported it.
    var focusLinked: Bool {
        (Prefs.bool(Prefs.Key.focusDirect) && FocusReader.access == .allowed)
            || UserDefaults.standard.double(forKey: Prefs.Key.focusReportedAt) > 0
    }

    @Published private(set) var focusAccess: FocusReader.Access = .unavailable

    func refreshFocusAccess() { focusAccess = isDemo ? .allowed : FocusReader.access }

    func requestFocusAccess() async {
        log.info("asking macOS for Focus access")
        focusAccess = await FocusReader.requestAccess()
        log.info("Focus access: \(String(describing: self.focusAccess), privacy: .public)")
        await tick()
    }

    var homeText: String {
        switch isHome {
        case .some(true): return "You're home"
        case .some(false): return "You're away, so the sign is idle"
        case .none:
            if case .failing = haStatus { return "Can't reach Home Assistant, so nothing is spoken" }
            return "Home status unknown"
        }
    }

    /// Speaking is only for home: with a person set, they must be home; without one, Home
    /// Assistant must answer (so the Mac is on the home network). No Home Assistant at all: allowed.
    var atHome: Bool {
        guard homeAssistant() != nil else { return true }
        if !Prefs.string(Prefs.Key.personEntity).isEmpty { return isHome == true }
        return haStatus == .ok
    }

    // MARK: Login item

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                notice = "Couldn't change the login item: \(error.localizedDescription)"
            }
            objectWillChange.send()
        }
    }
}

/// Looks for an open Google Meet tab. Never launches Chrome: the script checks it is running.
/// One osascript stays alive and scans every `ChromeTabPoll.interval`; a fresh osascript per
/// query filled WindowServer's Mach port table. The app stops it when Chrome is quiet.
actor ChromeMeetChecker {
    private var last = false
    private var blockedUntil = Date.distantPast
    private var process: Process?
    private var errorPipe: Pipe?
    private var generation = 0
    private var incoming = Data()
    private var frame: [String] = []
    private var inFrame = false

    private static let token = "9f3c7a"
    private static let begin = "ONAIR-BEGIN-" + token
    private static let end = "ONAIR-END-" + token
    private static let failed = "ONAIR-FAILED-" + token
    private static let meetURL = try! NSRegularExpression(pattern: #"https?://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}"#,
                                                          options: [.caseInsensitive])
    private static let meetTitle = try! NSRegularExpression(pattern: #"^meet\s*[-\u2013]\s*[a-z]{3}-[a-z]{4}-[a-z]{3}"#,
                                                            options: [.caseInsensitive])
    /// The loop runs inside one osascript, so a scan costs an Apple Event, not a new process.
    private static let script = """
    on scan()
      log "\(begin)"
      try
        if application "Google Chrome" is running then
          tell application "Google Chrome"
            repeat with w in windows
              repeat with t in tabs of w
                try
                  log (URL of t) & (character id 9) & (title of t)
                end try
              end repeat
            end repeat
          end tell
        end if
      on error
        log "\(failed)"
      end try
      log "\(end)"
    end scan
    on run argv
      repeat
        scan()
        delay \(Int(ChromeTabPoll.interval))
        -- On Air quit or crashed: don't keep polling Chrome on our own.
        try
          do shell script "kill -0 " & (item 1 of argv)
        on error
          exit repeat
        end try
      end repeat
    end run
    """

    func meetTabOpen() async -> Bool {
        let now = Date()
        if now < blockedUntil { return false }
        if let process, !process.isRunning { stop() }
        if process == nil { start() }
        return last
    }

    /// Chrome has gone quiet: no Apple Events until the next meeting or recording.
    func stop() {
        generation += 1
        errorPipe?.fileHandleForReading.readabilityHandler = nil
        if let process {
            process.terminationHandler = nil
            if process.isRunning { process.terminate() }
        }
        process = nil
        errorPipe = nil
        last = false
        inFrame = false
        incoming.removeAll(keepingCapacity: true)
        frame.removeAll(keepingCapacity: true)
    }

    private func start() {
        stop()
        let myGeneration = generation
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", Self.script, String(ProcessInfo.processInfo.processIdentifier)]
        let errorPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        process.terminationHandler = { [weak self] process in
            Task { await self?.processEnded(myGeneration, status: process.terminationStatus) }
        }
        errorPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            Task { await self?.consume(data, generation: myGeneration) }
        }
        do {
            try process.run()
            self.process = process
            self.errorPipe = errorPipe
        } catch {
            errorPipe.fileHandleForReading.readabilityHandler = nil
            blockedUntil = Date().addingTimeInterval(60)
        }
    }

    private func processEnded(_ ended: Int, status: Int32) {
        guard ended == generation else { return }
        errorPipe?.fileHandleForReading.readabilityHandler = nil
        process = nil
        errorPipe = nil
        last = false
        inFrame = false
        // A failed start is usually the Automation prompt. Don't respawn on every tick.
        blockedUntil = Date().addingTimeInterval(status == 0 ? 5 : 60)
    }

    private func consume(_ data: Data, generation incomingGeneration: Int) {
        guard incomingGeneration == generation else { return }
        incoming.append(data)
        while let newline = incoming.firstIndex(of: 0x0A) {
            let line = incoming.subdata(in: incoming.startIndex..<newline)
            incoming.removeSubrange(incoming.startIndex...newline)
            handle(String(decoding: line, as: UTF8.self))
        }
    }

    private func handle(_ line: String) {
        if line == Self.begin {
            inFrame = true
            frame.removeAll(keepingCapacity: true)
        } else if line == Self.end {
            guard inFrame else { return }
            inFrame = false
            last = frame.contains(where: Self.isMeet)
            frame.removeAll(keepingCapacity: true)
        } else if line == Self.failed {
            // Not allowed yet, or the Automation prompt is waiting for a click.
            blockedUntil = Date().addingTimeInterval(60)
            stop()
        } else if inFrame {
            frame.append(line)
        }
    }

    private static func isMeet(_ line: String) -> Bool {
        let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
        let url = parts.first ?? "", title = parts.count > 1 ? parts[1] : ""
        return meetURL.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
            || meetTitle.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) != nil
    }
}
