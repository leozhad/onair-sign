import XCTest
@testable import OnAirCore

/// Settings > Sound & Alerts: which outputs each kind of sound plays on, and the one-time move from the
/// old single BUSY Bar switch.
final class SoundRoutingTests: XCTestCase {
    /// Saved settings in memory, with UserDefaults' registered-defaults layer.
    private final class Store: SoundSettingsStore {
        var saved: [String: Any] = [:]
        var registered: [String: Any] = [:]
        func object(forKey key: String) -> Any? { saved[key] ?? registered[key] }
        func set(_ value: Any?, forKey key: String) { saved[key] = value }
        func register(defaults: [String: Any]) { registered.merge(defaults) { _, new in new } }
    }

    private var d = Store()
    private let all = Set(SoundOutput.allCases)

    func testTheKeysAreTheSavedNames() {
        XCTAssertEqual(SoundRouting.key(.warning, .homeAssistant), "soundWarningHomeAssistant")
        XCTAssertEqual(SoundRouting.key(.warning, .mac), "soundWarningMac")
        XCTAssertEqual(SoundRouting.key(.warning, .bar), "soundWarningBar")
        XCTAssertEqual(SoundRouting.key(.alert, .homeAssistant), "soundAlertHomeAssistant")
        XCTAssertEqual(SoundRouting.key(.alert, .mac), "soundAlertMac")
        XCTAssertEqual(SoundRouting.key(.alert, .bar), "soundAlertBar")
        XCTAssertEqual(SoundRouting.key(.tour, .homeAssistant), "soundTourHomeAssistant")
        XCTAssertEqual(SoundRouting.key(.tour, .mac), "soundTourMac")
        XCTAssertNil(SoundRouting.key(.tour, .bar), "the tour's narration is always the bar's")
        XCTAssertEqual(SoundRouting.registered.count, 8)
    }

    func testUntouchedSettingsPlayEverywhereSetUpExceptTheBar() {
        let routing = SoundRouting(d)
        XCTAssertEqual(routing.outputs(for: .warning, available: all), [.homeAssistant, .mac])
        XCTAssertEqual(routing.outputs(for: .alert, available: all), [.homeAssistant, .mac])
        XCTAssertEqual(routing.outputs(for: .tour, available: all), [.homeAssistant, .mac])
    }

    func testOnlyOutputsThatAreSetUpPlay() {
        let routing = SoundRouting(d)
        routing.set(.warning, .bar, true)
        XCTAssertEqual(routing.outputs(for: .warning, available: [.mac]), [.mac])
        XCTAssertEqual(routing.outputs(for: .warning, available: [.bar]), [.bar])
        XCTAssertEqual(routing.outputs(for: .warning, available: []), [])
    }

    func testEachKindKeepsItsOwnOutputs() {
        let routing = SoundRouting(d)
        routing.set(.alert, .homeAssistant, false)
        routing.set(.alert, .bar, true)
        routing.set(.tour, .mac, false)
        XCTAssertEqual(routing.outputs(for: .warning, available: all), [.homeAssistant, .mac])
        XCTAssertEqual(routing.outputs(for: .alert, available: all), [.mac, .bar])
        XCTAssertEqual(routing.outputs(for: .tour, available: all), [.homeAssistant])
        XCTAssertEqual(d.object(forKey: "soundAlertHomeAssistant") as? Bool, false)
    }

    func testTheTourNeverPicksTheBar() {
        let routing = SoundRouting(d)
        routing.set(.tour, .bar, true)
        XCTAssertFalse(routing.isOn(.tour, .bar))
        XCTAssertFalse(routing.outputs(for: .tour, available: all).contains(.bar))
    }

    func testTheOldBarSwitchMovesToWarningsAndAlertsOnce() {
        d.set(true, forKey: "barSpeaker")
        SoundRouting.migrate(d, barSpeakerKey: "barSpeaker")
        let routing = SoundRouting(d)
        XCTAssertEqual(routing.outputs(for: .warning, available: all), [.homeAssistant, .mac, .bar])
        XCTAssertEqual(routing.outputs(for: .alert, available: all), [.homeAssistant, .mac, .bar])
        XCTAssertEqual(routing.outputs(for: .tour, available: all), [.homeAssistant, .mac])
        XCTAssertEqual(d.object(forKey: SoundRouting.migratedKey) as? Bool, true)
        XCTAssertEqual(d.object(forKey: "barSpeaker") as? Bool, true, "the old switch is kept for older versions")

        // A later change sticks: the move doesn't run again.
        routing.set(.alert, .bar, false)
        SoundRouting.migrate(d, barSpeakerKey: "barSpeaker")
        XCTAssertFalse(routing.isOn(.alert, .bar))
        XCTAssertTrue(routing.isOn(.warning, .bar))
    }

    func testTheBarStaysOffForAUserWhoNeverTurnedItOn() {
        SoundRouting.migrate(d, barSpeakerKey: "barSpeaker")
        let routing = SoundRouting(d)
        XCTAssertFalse(routing.isOn(.warning, .bar))
        XCTAssertFalse(routing.isOn(.alert, .bar))
        XCTAssertEqual(d.object(forKey: SoundRouting.migratedKey) as? Bool, true)
    }

    func testTheMoveLeavesOtherSwitchesAlone() {
        d.set(false, forKey: "soundWarningMac")
        d.set(true, forKey: "barSpeaker")
        SoundRouting.migrate(d, barSpeakerKey: "barSpeaker")
        XCTAssertFalse(SoundRouting(d).isOn(.warning, .mac))
        XCTAssertTrue(SoundRouting(d).isOn(.warning, .homeAssistant))
    }

    func testRegisteredDefaultsAgreeWithUnregisteredReads() {
        let plain = SoundRouting(d)
        let before = SoundKind.allCases.flatMap { k in SoundOutput.allCases.map { plain.isOn(k, $0) } }
        d.register(defaults: SoundRouting.registered)
        let after = SoundKind.allCases.flatMap { k in SoundOutput.allCases.map { plain.isOn(k, $0) } }
        XCTAssertEqual(before, after)
    }

    func testTextFromLaunchArgumentsCounts() {
        d.set("NO", forKey: "soundWarningMac")
        d.set("YES", forKey: "soundWarningBar")
        d.set("YES", forKey: "barSpeaker")
        let routing = SoundRouting(d)
        XCTAssertEqual(routing.outputs(for: .warning, available: all), [.homeAssistant, .bar])
        SoundRouting.migrate(d, barSpeakerKey: "barSpeaker")
        XCTAssertTrue(routing.isOn(.alert, .bar))
    }
}
