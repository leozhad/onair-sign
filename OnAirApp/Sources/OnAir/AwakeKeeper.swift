import Foundation
import IOKit.ps
import os

/// Keeps the Mac from idle sleep while you're home, so locking the screen doesn't change what the
/// BUSY Bar shows. Only on the power adapter; the display still sleeps, and closing the lid (or
/// running on battery) still sleeps the Mac, which leaves the theme's idle screen on the bar.
@MainActor
final class AwakeKeeper {
    private var activity: NSObjectProtocol?
    private let log = Logger(subsystem: "net.leozh.OnAir", category: "power")

    var isHolding: Bool { activity != nil }

    static var onPowerAdapter: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return true }
        return (type as String) == kIOPSACPowerValue
    }

    func update(wanted: Bool) {
        let hold = wanted && Self.onPowerAdapter
        if hold, activity == nil {
            // userInitiated also keeps App Nap from slowing the 2-second loop while the screen is locked.
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled],
                reason: "On Air keeps the BUSY Bar current while you're home")
            log.info("holding off idle sleep while home")
        } else if !hold, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
            log.info("idle sleep allowed again")
        }
    }
}
