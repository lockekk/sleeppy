import XCTest
@testable import SleeppyCore

/// Drives `SleepDriver.tick()` by hand against a fake clock, a fake mouse and a
/// sleeper that records instead of sleeping — so the full arm → count → settle
/// → sleep path is exercised without the machine ever going dark.
final class SleepDriverTests: XCTestCase {
    private var clock: TimeInterval = 100
    private var mouse: FakeMouse!
    private var sleeper: RecordingSleeper!
    private var config = SleepCoordinator.Config(countdown: 5, quiet: 2)

    override func setUp() {
        super.setUp()
        clock = 100
        mouse = FakeMouse()
        sleeper = RecordingSleeper()
    }

    private func makeDriver() -> SleepDriver {
        SleepDriver(
            configProvider: { [unowned self] in self.config },
            mouse: mouse,
            sleeper: sleeper,
            scheduler: ImmediateScheduler(),
            tickInterval: 0.1,
            now: { [unowned self] in self.clock }
        )
    }

    func testSleepsOnceAfterCountdownAndQuietWindow() {
        let driver = makeDriver()
        mouse.secondsSinceMoved = 0
        driver.arm()

        // Countdown: mouse still moving, nothing happens.
        for _ in 0..<50 {
            clock += 0.1
            driver.tick()
        }
        XCTAssertEqual(sleeper.callCount, 0)

        // Land on the deadline exactly. Fifty additions of 0.1 fall a
        // sub-picosecond short, which a real 0.1s timer would simply cover on
        // its next tick, but the assertion below should not depend on that.
        clock = 105
        driver.tick()
        XCTAssertEqual(driver.phase, .settling(quietRemaining: 2))
        XCTAssertEqual(sleeper.callCount, 0)

        // Hand comes off the mouse; stillness accumulates.
        for _ in 0..<25 {
            clock += 0.1
            mouse.secondsSinceMoved += 0.1
            driver.tick()
        }
        XCTAssertEqual(sleeper.callCount, 1)
    }

    /// Ticks keep arriving until the timer is torn down; `pmset` must not fire
    /// again on any of them.
    func testKeepsTickingWithoutSleepingTwice() {
        let driver = makeDriver()
        mouse.secondsSinceMoved = 60
        driver.arm()

        clock += 5
        driver.tick()
        XCTAssertEqual(sleeper.callCount, 1)

        for _ in 0..<20 {
            clock += 0.1
            driver.tick()
        }
        XCTAssertEqual(sleeper.callCount, 1, "pmset must be invoked exactly once per arm")
    }

    func testCancelBeforeDeadlinePreventsSleepEntirely() {
        let driver = makeDriver()
        mouse.secondsSinceMoved = 60
        driver.arm()

        clock += 3
        driver.tick()
        driver.cancel()
        XCTAssertEqual(driver.phase, .idle)

        clock += 60
        driver.tick()
        XCTAssertEqual(sleeper.callCount, 0)
    }

    /// The status item is only as correct as this callback.
    func testPublishesEveryPhaseTransition() {
        let driver = makeDriver()
        var phases: [SleepPhase] = []
        driver.onPhaseChange = { phases.append($0) }

        mouse.secondsSinceMoved = 0
        driver.arm()
        XCTAssertEqual(phases.first, .counting(remaining: 5))

        clock += 5
        driver.tick()
        XCTAssertEqual(phases.last, .settling(quietRemaining: 2))

        clock += 2
        mouse.secondsSinceMoved = 2
        driver.tick()
        // .sleeping, then .idle once the sleeper reports back.
        XCTAssertEqual(phases.dropLast().last, .sleeping)
        XCTAssertEqual(phases.last, .idle)
    }

    func testReturnsToIdleAfterSleepingSoTheNextClickArmsAgain() {
        let driver = makeDriver()
        mouse.secondsSinceMoved = 60
        driver.arm()
        clock += 5
        driver.tick()

        XCTAssertFalse(driver.isArmed)
        XCTAssertEqual(driver.phase, .idle)

        driver.arm()
        XCTAssertEqual(driver.phase, .counting(remaining: 5))
        clock += 5
        driver.tick()
        XCTAssertEqual(sleeper.callCount, 2)
    }

    func testReportsSleepFailureAndStillReturnsToIdle() {
        sleeper.result = .failure(SleepError.powerManagementFailed(code: kIOReturnError))
        let driver = makeDriver()
        var failures: [Error] = []
        driver.onSleepFailure = { failures.append($0) }

        mouse.secondsSinceMoved = 60
        driver.arm()
        clock += 5
        driver.tick()

        XCTAssertEqual(failures.count, 1)
        XCTAssertEqual(driver.phase, .idle)
    }

    func testPicksUpPreferenceChangesOnTheNextArm() {
        let driver = makeDriver()
        mouse.secondsSinceMoved = 60

        config = SleepCoordinator.Config(countdown: 20, quiet: 3)
        driver.arm()
        XCTAssertEqual(driver.phase, .counting(remaining: 20))

        clock += 19
        driver.tick()
        XCTAssertEqual(sleeper.callCount, 0)
        clock += 1
        driver.tick()
        XCTAssertEqual(sleeper.callCount, 1)
    }

    // MARK: - Pause and resume

    /// Click, click, click: start, hold, continue.
    func testToggleArmsPausesAndContinues() {
        let driver = makeDriver()
        mouse.secondsSinceMoved = 60

        driver.toggle()
        XCTAssertEqual(driver.phase, .counting(remaining: 5))

        clock += 2
        driver.tick()
        driver.toggle()
        XCTAssertTrue(driver.isPaused)
        XCTAssertEqual(driver.phase, .paused(remaining: 3))

        clock += 100
        driver.toggle()
        XCTAssertEqual(driver.phase, .counting(remaining: 3))

        clock += 3
        driver.tick()
        XCTAssertEqual(sleeper.callCount, 1)
    }

    /// The pause has to survive the ticks that a still-running timer would
    /// deliver, since the driver's own timer is not what the tests drive.
    func testPausedDriverDoesNotSleepHoweverLongItIsTicked() {
        let driver = makeDriver()
        mouse.secondsSinceMoved = 60
        driver.arm()

        clock += 2
        driver.pause()

        for _ in 0..<600 {
            clock += 1
            driver.tick()
        }
        XCTAssertEqual(sleeper.callCount, 0)
        XCTAssertEqual(driver.phase, .paused(remaining: 3))
    }

    func testPausingDuringSettlingResumesIntoSettling() {
        let driver = makeDriver()
        mouse.secondsSinceMoved = 0
        driver.arm()

        clock = 105
        driver.tick()
        XCTAssertEqual(driver.phase, .settling(quietRemaining: 2))

        driver.pause()
        XCTAssertEqual(driver.phase, .paused(remaining: 0))

        // Mouse moves while paused; that is what a pause is for.
        clock = 200
        mouse.secondsSinceMoved = 0
        driver.resume()
        XCTAssertEqual(driver.phase, .settling(quietRemaining: 2))

        clock = 202
        mouse.secondsSinceMoved = 2
        driver.tick()
        XCTAssertEqual(sleeper.callCount, 1)
    }

    func testCancelWhilePausedEndsTheSequence() {
        let driver = makeDriver()
        mouse.secondsSinceMoved = 60
        driver.arm()

        clock += 2
        driver.pause()
        driver.cancel()
        XCTAssertEqual(driver.phase, .idle)
        XCTAssertFalse(driver.isPaused)

        clock += 600
        driver.tick()
        XCTAssertEqual(sleeper.callCount, 0)
    }

    func testPublishesPauseAndResume() {
        let driver = makeDriver()
        var phases: [SleepPhase] = []
        mouse.secondsSinceMoved = 60
        driver.arm()
        driver.onPhaseChange = { phases.append($0) }

        clock += 2
        driver.pause()
        XCTAssertEqual(phases.last, .paused(remaining: 3))

        clock += 10
        driver.resume()
        XCTAssertEqual(phases.last, .counting(remaining: 3))
    }
}

// MARK: - Fakes

private final class FakeMouse: MouseActivityMonitoring {
    var secondsSinceMoved: TimeInterval = 0
    func secondsSinceMouseMoved() -> TimeInterval { secondsSinceMoved }
}

private final class RecordingSleeper: SystemSleeping {
    private(set) var callCount = 0
    var result: Result<SleepRoute, Error> = .success(.powerManagement)

    func sleepNow(completion: @escaping (Result<SleepRoute, Error>) -> Void) {
        callCount += 1
        completion(result)
    }
}

/// Runs the callback inline so a test doesn't have to pump the main run loop.
private struct ImmediateScheduler: CallbackScheduler {
    func schedule(_ work: @escaping () -> Void) { work() }
}
