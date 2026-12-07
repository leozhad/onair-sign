import XCTest
@testable import OnAirCore

/// "Stay quiet while I'm using this Mac": who counts as using it, and when a warning is spoken.
final class MacActivityTests: XCTestCase {
    func testInputInTheLastTwoMinutesWithTheScreenUnlockedIsInUse() {
        XCTAssertTrue(MacActivity.inUse(idle: 0, locked: false))
        XCTAssertTrue(MacActivity.inUse(idle: 119, locked: false))
        XCTAssertFalse(MacActivity.inUse(idle: 120, locked: false))
        XCTAssertFalse(MacActivity.inUse(idle: 3600, locked: false))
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
