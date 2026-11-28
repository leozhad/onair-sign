import Foundation
import IOKit.pwr_mgt

/// Tells On Air just before the Mac sleeps, and holds the sleep (up to a few seconds) until the
/// bar has its idle screen. NSWorkspace's willSleep doesn't wait; IOKit's power messages do.
final class SleepWatcher {
    // IOKit's iokit_common_msg() macros don't reach Swift; these are their values (IOMessage.h).
    static let canSystemSleep: natural_t = 0xE000_0270
    static let systemWillSleep: natural_t = 0xE000_0280
    static let systemHasPoweredOn: natural_t = 0xE000_0300

    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var root: io_connect_t = 0
    private let willSleep: (@escaping () -> Void) -> Void
    private let didWake: () -> Void

    /// `willSleep` gets a callback to call when it's done; sleep waits for it (or 8 seconds).
    init(willSleep: @escaping (@escaping () -> Void) -> Void, didWake: @escaping () -> Void) {
        self.willSleep = willSleep
        self.didWake = didWake
        let context = Unmanaged.passUnretained(self).toOpaque()
        root = IORegisterForSystemPower(context, &port, { context, _, message, argument in
            guard let context else { return }
            Unmanaged<SleepWatcher>.fromOpaque(context).takeUnretainedValue().handle(message, argument)
        }, &notifier)
        if root != 0, let port {
            CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        }
    }

    private func handle(_ message: natural_t, _ argument: UnsafeMutableRawPointer?) {
        let id = Int(bitPattern: argument)
        switch message {
        case Self.canSystemSleep:
            IOAllowPowerChange(root, id)
        case Self.systemWillSleep:
            var answered = false
            let answer = { [weak self] in
                guard let self, !answered else { return }
                answered = true
                IOAllowPowerChange(self.root, id)
            }
            willSleep { DispatchQueue.main.async(execute: answer) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: answer)   // never hold sleep for long
        case Self.systemHasPoweredOn:
            didWake()
        default:
            break
        }
    }

    deinit {
        if let port { IODeregisterForSystemPower(&notifier); IOServiceClose(root); IONotificationPortDestroy(port) }
    }
}
