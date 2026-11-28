import AppKit
import OnAirCore
import SwiftUI

@main
struct OnAirApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(model: model)
        } label: {
            MenuBarLabel(icon: model.menuIcon, model: model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--focus-status") || args.contains("--focus-request") {   // setup checks
                if args.contains("--focus-request") { _ = await FocusReader.requestAccess() }
                let focused = FocusReader.isFocused().map { $0 ? "on" : "off" } ?? "unknown"
                let line = "profile: \(FocusReader.isAvailable), access: \(FocusReader.access), focus: \(focused)\n"
                print(line, terminator: "")
                // Also written to a file, for runs started with `open` (macOS asks on behalf of the
                // app that opened it, so run it with `open -n` to test the app's own permission).
                try? line.write(to: AppModel.supportDir.appendingPathComponent("focus-status.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            if args.contains("--roles-anywhere-setup") {   // the Set Up button, from Terminal
                await Self.runRolesAnywhereSetup(args)
                exit(0)
            }
            if args.contains("--update-now") {   // Install and Relaunch, from Terminal (quit On Air first)
                setvbuf(stdout, nil, _IOLBF, 0)
                Prefs.register()
                let updater = AppModel.shared.updater
                await updater.check(userAsked: false)
                guard let release = updater.available else { print(updater.statusText); exit(0) }
                print("Installing On Air \(release.version)")
                await updater.install(release)   // starts the swap, which waits for this process to end
                print(updater.statusText)
                if case .failed = updater.state { exit(1) }
                exit(0)
            }
            if let i = args.firstIndex(of: "--tour-snapshot"), i + 1 < args.count {   // the tour panel, no network
                Prefs.register()
                await TourController.writeSnapshot(to: URL(fileURLWithPath: args[i + 1]), arguments: args)
                exit(0)
            }
            AppModel.shared.start()
            if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
                await Snapshot.write(to: URL(fileURLWithPath: args[i + 1]), model: AppModel.shared)
                NSApp.terminate(nil)
                return
            }
            guard !args.contains("--demo") else { return }
            // Before sleep, leave the theme's idle screen on the bar; after wake, take over again.
            self.sleepWatcher = SleepWatcher(willSleep: { done in
                Task { @MainActor in
                    await TourController.haltIfRunning()
                    await AppModel.shared.leaveIdleOnBar()
                    done()
                }
            }, didWake: {
                Task { @MainActor in
                    AppModel.shared.resetBarConnection()
                    await AppModel.shared.tick()
                }
            })
        }
    }

    private var sleepWatcher: SleepWatcher?
    private var quitting = false

    /// `OnAir --roles-anywhere-setup --profile NAME [--region R] [--stack S] [--name CN]` runs
    /// the same steps as Settings > Calendar > Set Up…, prints each one, and saves the settings.
    @MainActor
    static func runRolesAnywhereSetup(_ args: [String]) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        Prefs.register()
        func value(_ flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        let plan = RolesAnywhereSetupSheet.plan(
            profile: value("--profile") ?? "", region: value("--region") ?? Prefs.string(Prefs.Key.bedrockRegion),
            modelId: Prefs.string(Prefs.Key.bedrockModel), stackName: value("--stack") ?? RolesAnywherePlan.defaultStack,
            commonName: value("--name") ?? RolesAnywherePlan.defaultCommonName())
        print("Setting up IAM Roles Anywhere: stack \(plan.stackName) in \(plan.region), profile \(plan.adminProfile)")
        do {
            try await AppModel.shared.setUpRolesAnywhere(plan) { step in print("- \(step.label)") }
            print("Done. Titles now use the role. Model: \(Prefs.string(Prefs.Key.bedrockModel))")
        } catch {
            print("Failed: \(error.localizedDescription)")
            exit(1)
        }
    }

    /// On quit, the same: leave the idle screen, then quit (at most a few seconds later).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let args = ProcessInfo.processInfo.arguments
        guard !quitting, !args.contains("--demo"), !args.contains("--snapshot") else { return .terminateNow }
        quitting = true
        Task { @MainActor in
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    await TourController.haltIfRunning()   // a tour puts the bar's screen and volume back first
                    await AppModel.shared.leaveIdleOnBar()
                }
                group.addTask { try? await Task.sleep(nanoseconds: 4_000_000_000) }
                await group.next()
                group.cancelAll()
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// onair:// links from Shortcuts automations and elsewhere.
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            AppModel.shared.start()
            urls.forEach { AppModel.shared.handle($0) }
            // A link from a Focus automation shouldn't pull you out of what you were doing.
            if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { NSApp.hide(nil) }
        }
    }
}
