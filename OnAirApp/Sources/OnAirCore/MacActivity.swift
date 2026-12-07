import CoreGraphics
import Foundation

/// Whether someone is using this Mac right now: a key, the mouse or the trackpad touched within
/// `activeWindow`, with the screen unlocked. At home, a meeting warning then stays on the screens
/// and isn't spoken (Settings > Sounds > "Stay quiet while I'm using this Mac").
public enum MacActivity {
    /// Input this recent counts as using the Mac.
    public static let activeWindow: TimeInterval = 120

    /// Seconds since the last key, click, mouse move or scroll in this login session. Needs no
    /// permission (unlike reading the events themselves).
    public static func idleSeconds() -> TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// The login screen or screen lock is showing.
    public static func screenLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    public static func inUse(idle: TimeInterval, locked: Bool) -> Bool {
        !locked && idle >= 0 && idle < activeWindow
    }

    public static func inUse() -> Bool { inUse(idle: idleSeconds(), locked: screenLocked()) }

    /// A meeting warning is spoken at home unless "stay quiet" is on and the Mac is in use.
    public static func speaksWarning(quietWhenActive: Bool, inUse: Bool) -> Bool {
        !(quietWhenActive && inUse)
    }
}
