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

    private func makeDriver(history: SleepHistory? = nil) -> SleepDriver {
        SleepDriver(
            configProvider: { [unowned self] in self.config },
            mouse: mouse,
            sleeper: sleeper,
            scheduler: ImmediateScheduler(),
            history: history,
            tickInterval: 0.1,
            now: { [unowned self] in self.clock },
            // Wall clock tracks the fake monotonic clock so recorded dates are
            // predictable.
            date: { [unowned self] in Date(timeIntervalSince1970: self.clock) }
        )
    }

    private func makeHistory() -> SleepHistory {
        let suite = "sleeppy.driver.tests.\(UUID().uuidString)"
        historySuites.append(suite)
        return SleepHistory(defaults: UserDefaults(suiteName: suite)!)
    }

    private var historySuites: [String] = []

    override func tearDown() {
        for suite in historySuites {
            UserDefaults().removePersistentDomain(forName: suite)
        }
        historySuites = []
        super.tearDown()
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

    /// Time spent paused is not time the sleep took, so it must not inflate the
    /// number the history menu reports.
    func testPausedTimeIsLeftOutOfTheRecordedDuration() {
        let history = makeHistory()
        let driver = makeDriver(history: history)

        mouse.secondsSinceMoved = 60
        driver.arm()

        clock = 102
        driver.tick()
        driver.pause()
        // Held for a minute.
        clock = 162
        driver.resume()
        // Three seconds of countdown left.
        clock = 165
        driver.tick()

        XCTAssertEqual(sleeper.callCount, 1)
        let record = try! XCTUnwrap(history.last)
        XCTAssertEqual(record.total, 5, accuracy: 0.001, "5s of countdown, not 65s of wall clock")
        XCTAssertEqual(record.settling, 0)
    }

    /// The whole reason the route is carried back through the completion: a
    /// record has to say which rung slept the Mac, not which setting was
    /// configured. `auto` is the case where those differ.
    func testTheRecordKeepsTheRouteThatActuallySlept() {
        let history = makeHistory()
        let driver = makeDriver(history: history)
        sleeper.result = .success(.pmset)

        mouse.secondsSinceMoved = 60
        driver.arm()
        clock = 105
        driver.tick()

        XCTAssertEqual(history.last?.route, .pmset)
    }

    /// A record that predates the route being tracked still has to load. Its
    /// route reads as nil — "not recorded" — rather than defaulting to a route
    /// it may never have taken.
    func testAnOlderRecordWithNoRouteStillDecodes() throws {
        let json = Data("""
        [{"date":808205900.989331,"total":10.0,"settling":0,"restarts":0}]
        """.utf8)

        let records = try JSONDecoder().decode([SleepRecord].self, from: json)

        XCTAssertEqual(records.count, 1)
        XCTAssertNil(records[0].route)
        XCTAssertEqual(records[0].total, 10, accuracy: 0.001)
    }

    func testSettlingTimeExcludesAPauseTakenDuringIt() {
        let history = makeHistory()
        let driver = makeDriver(history: history)

        mouse.secondsSinceMoved = 0
        driver.arm()
        clock = 105
        driver.tick()

        // One second of settling, then a long hold, then one more second.
        clock = 106
        mouse.secondsSinceMoved = 1
        driver.tick()
        driver.pause()
        clock = 306
        driver.resume()
        clock = 308
        mouse.secondsSinceMoved = 2
        driver.tick()

        let record = try! XCTUnwrap(history.last)
        XCTAssertEqual(record.settling, 3, accuracy: 0.001, "1s before the hold, 2s after it")
        XCTAssertEqual(record.total, 8, accuracy: 0.001)
    }

    /// Resuming reports the full quiet window again. That is a resume, not a
    /// twitch, and counting it as a restart would libel the mouse.
    func testResumingIsNotCountedAsAMouseRestart() {
        let history = makeHistory()
        let driver = makeDriver(history: history)

        mouse.secondsSinceMoved = 0
        driver.arm()
        clock = 105
        driver.tick()
        clock = 106
        mouse.secondsSinceMoved = 1
        driver.tick()

        driver.pause()
        clock = 200
        driver.resume()
        clock = 202
        mouse.secondsSinceMoved = 2
        driver.tick()

        XCTAssertEqual(history.last?.restarts, 0)
    }

    func testCancelWhilePausedEndsTheSequence() {
        let history = makeHistory()
        let driver = makeDriver(history: history)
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
        XCTAssertTrue(history.records.isEmpty)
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

    // MARK: - History

    func testRecordsTotalAndSettlingTimeForASleepThatHadToWait() {
        let history = makeHistory()
        let driver = makeDriver(history: history)

        mouse.secondsSinceMoved = 0
        driver.arm()

        // Countdown ends at 105 with the mouse still moving.
        clock = 105
        driver.tick()
        // Two more seconds of stillness before it sleeps at 107.
        clock = 107
        mouse.secondsSinceMoved = 2
        driver.tick()

        XCTAssertEqual(history.records.count, 1)
        let record = try! XCTUnwrap(history.last)
        XCTAssertEqual(record.total, 7, accuracy: 0.001, "5s countdown + 2s settling")
        XCTAssertEqual(record.settling, 2, accuracy: 0.001)
        XCTAssertEqual(record.restarts, 0)
    }

    func testRecordsZeroSettlingWhenTheMouseWasAlreadyStill() {
        let history = makeHistory()
        let driver = makeDriver(history: history)

        mouse.secondsSinceMoved = 60
        driver.arm()
        clock = 105
        driver.tick()

        let record = try! XCTUnwrap(history.last)
        XCTAssertEqual(record.total, 5, accuracy: 0.001)
        XCTAssertEqual(record.settling, 0)
    }

    /// The count is what makes the log interesting: it says how many times a
    /// twitch cost you the whole stillness window.
    func testCountsEveryRestartOfTheQuietWindow() {
        let history = makeHistory()
        let driver = makeDriver(history: history)

        mouse.secondsSinceMoved = 0
        driver.arm()
        clock = 105
        driver.tick()

        // Two twitches, each resetting the window, then a clean run to sleep.
        for _ in 0..<2 {
            clock += 1
            mouse.secondsSinceMoved = 1
            driver.tick()
            clock += 0.1
            mouse.secondsSinceMoved = 0
            driver.tick()
        }
        clock += 2
        mouse.secondsSinceMoved = 2
        driver.tick()

        XCTAssertEqual(history.last?.restarts, 2)
    }

    func testFailedSleepIsNotRecorded() {
        let history = makeHistory()
        sleeper.result = .failure(SleepError.powerManagementFailed(code: kIOReturnError))
        let driver = makeDriver(history: history)

        mouse.secondsSinceMoved = 60
        driver.arm()
        clock = 105
        driver.tick()

        XCTAssertTrue(history.records.isEmpty, "a sleep that never happened is not history")
    }

    func testCancelledSequenceIsNotRecorded() {
        let history = makeHistory()
        let driver = makeDriver(history: history)

        mouse.secondsSinceMoved = 60
        driver.arm()
        clock = 103
        driver.tick()
        driver.cancel()
        clock = 200
        driver.tick()

        XCTAssertTrue(history.records.isEmpty)
    }

    /// Measurements must not leak from one sequence into the next.
    func testConsecutiveSleepsAreMeasuredIndependently() {
        let history = makeHistory()
        let driver = makeDriver(history: history)

        mouse.secondsSinceMoved = 0
        driver.arm()
        clock = 105
        driver.tick()
        clock = 109
        mouse.secondsSinceMoved = 2
        driver.tick()
        XCTAssertEqual(history.last?.total ?? 0, 9, accuracy: 0.001)

        // Second sleep: mouse already still, so no settling at all.
        clock = 200
        mouse.secondsSinceMoved = 60
        driver.arm()
        clock = 205
        driver.tick()

        XCTAssertEqual(history.records.count, 2)
        XCTAssertEqual(history.last?.total ?? 0, 5, accuracy: 0.001)
        XCTAssertEqual(history.last?.settling, 0)
        XCTAssertEqual(history.last?.restarts, 0)
    }

    func testNotifiesWhenHistoryChanges() {
        let history = makeHistory()
        let driver = makeDriver(history: history)
        var notifications = 0
        driver.onHistoryChange = { notifications += 1 }

        mouse.secondsSinceMoved = 60
        driver.arm()
        clock = 105
        driver.tick()

        XCTAssertEqual(notifications, 1)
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
