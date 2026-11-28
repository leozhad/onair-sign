import AppKit
import Intents
import UserNotifications

/// Reads macOS Focus with INFocusStatusCenter. Needs the Communication Notifications entitlement
/// and the embedded Developer ID provisioning profile (see scripts/build-app.sh).
/// It only says on or off: macOS never tells apps which Focus is on.
@MainActor
enum FocusReader {
    /// True when this copy of the app was built with the provisioning profile.
    static var isAvailable: Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundleURL
            .appendingPathComponent("Contents/embedded.provisionprofile").path)
    }

    enum Access { case unavailable, notAsked, allowed, denied }

    static var access: Access {
        guard isAvailable else { return .unavailable }
        switch INFocusStatusCenter.default.authorizationStatus {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    /// Shows macOS's questions: share Focus status, then notifications (Apple's sample asks for both).
    static func requestAccess() async -> Access {
        guard isAvailable else { return .unavailable }
        NSApp.activate(ignoringOtherApps: true)
        _ = await INFocusStatusCenter.default.requestAuthorization()
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
        return access
    }

    /// Nil when it can't tell (not allowed, or no entitlement).
    static func isFocused() -> Bool? {
        guard access == .allowed else { return nil }
        return INFocusStatusCenter.default.focusStatus.isFocused
    }
}
