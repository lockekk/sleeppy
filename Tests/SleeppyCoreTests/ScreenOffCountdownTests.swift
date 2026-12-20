import XCTest
@testable import SleeppyCore

final class ScreenOffCountdownTests: XCTestCase {
    func testQuietMouseHonorsCountdown() {
        var timer = ScreenOffCountdown()
        timer.start(now: 10, config: .default)
        XCTAssertEqual(timer.tick(now: 11, mouseIdle: 20), 4)
        XCTAssertEqual(timer.tick(now: 15, mouseIdle: 20), 0)
        XCTAssertNil(timer.tick(now: 16, mouseIdle: 0))
    }

    func testRecentMotionDelaysUntilQuiet() {
        var timer = ScreenOffCountdown()
        timer.start(now: 0, config: .default)
        XCTAssertEqual(timer.tick(now: 5, mouseIdle: 1), 1)
        XCTAssertEqual(timer.tick(now: 6, mouseIdle: 0), 2)
        XCTAssertEqual(timer.tick(now: 8, mouseIdle: 2), 0)
    }

    func testContinuousMotionCannotExtendDeadlineForever() {
        var timer = ScreenOffCountdown()
        timer.start(now: 0, config: .default)
        XCTAssertEqual(timer.tick(now: 14, mouseIdle: 0), 1)
        XCTAssertEqual(timer.tick(now: 15, mouseIdle: 0), 0)
        XCTAssertNil(timer.tick(now: 16, mouseIdle: 0))
    }

    func testCancelAndRestart() {
        var timer = ScreenOffCountdown()
        timer.start(now: 0, config: .default)
        timer.cancel()
        XCTAssertNil(timer.tick(now: 20, mouseIdle: 10))
        timer.start(now: 21, config: .init(countdown: 0, quiet: 1))
        XCTAssertEqual(timer.tick(now: 21, mouseIdle: 0), 1)
    }
}
