import XCTest
@testable import OnAirCore

/// "Quiet at the Mac while I'm using it": who counts as using it, and when a warning is spoken.
final class MacActivityTests: XCTestCase {
    func testInputWithinOneMinuteWithTheScreenUnlockedIsInUse() {
        XCTAssertTrue(MacActivity.inUse(idle: 0, locked: false))
        XCTAssertTrue(MacActivity.inUse(idle: 59, locked: false))
        XCTAssertFalse(MacActivity.inUse(idle: 60, locked: false))
        XCTAssertFalse(MacActivity.inUse(idle: 119, locked: false))
        XCTAssertFalse(MacActivity.inUse(idle: 3600, locked: false))
    }

    func testTheWindowIsAdjustable() {
        XCTAssertTrue(MacActivity.inUse(idle: 299, locked: false, window: 5 * 60))
        XCTAssertFalse(MacActivity.inUse(idle: 300, locked: false, window: 5 * 60))
        XCTAssertFalse(MacActivity.inUse(idle: 60, locked: false, window: 1 * 60))
    }

    func testALockedScreenIsNeverInUse() {
        XCTAssertFalse(MacActivity.inUse(idle: 0, locked: true))
    }

    func testABadIdleReadingIsNotInUse() {
        XCTAssertFalse(MacActivity.inUse(idle: -1, locked: false))
    }

    func testWarningIsSkippedOnlyWhenQuietIsOnAndTheMacIsInUse() {
        XCTAssertFalse(MacActivity.speaksWarning(quietWhenActive: true, inUse: true))
        XCTAssertTrue(MacActivity.speaksWarning(quietWhenActive: true, inUse: false))
        XCTAssertTrue(MacActivity.speaksWarning(quietWhenActive: false, inUse: true))
        XCTAssertTrue(MacActivity.speaksWarning(quietWhenActive: false, inUse: false))
    }

    func testTheLiveReadingsWork() {
        XCTAssertGreaterThanOrEqual(MacActivity.idleSeconds(), 0)
        _ = MacActivity.screenLocked()
    }
}
