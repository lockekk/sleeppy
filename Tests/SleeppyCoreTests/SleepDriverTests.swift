import XCTest
@testable import SleeppyCore

/// Drives `SleepDriver.tick()` by hand against a fake clock, a fake mouse and a
/// sleeper that records instead of sleeping — so the full arm → count → settle
/// → sleep path is exercised without the machine ever going dark.
final class SleepDriverTests: XCTestCase {
    private var clock: TimeInterval = 100
    private var mouse: FakeMouse!
    private var sleeper: RecordingSleeper!
    private var remote: FakeRemoteSessions!
    private var protects = true
    private var config = SleepCoordinator.Config(countdown: 5, quiet: 2)

    override func setUp() {
        super.setUp()
        clock = 100
        mouse = FakeMouse()
        sleeper = RecordingSleeper()
        remote = FakeRemoteSessions()
        protects = true
    }

    private func makeDriver() -> SleepDriver {
        SleepDriver(
            configProvider: { [unowned self] in self.config },
            mouse: mouse,
            sleeper: sleeper,
            remote: remote,
            protectsRemoteSessions: { [unowned self] in self.protects },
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

// MARK: - Remote sessions

/// Every route to a sleep comes through the driver, so this is where a session
/// that connects mid-sequence has to be caught — the click path asking once at
/// the start was not enough.
final class SleepDriverRemoteSessionTests: XCTestCase {
    private var clock: TimeInterval = 100
    private var mouse: FakeMouse!
    private var sleeper: RecordingSleeper!
    private var remote: FakeRemoteSessions!
    private var protects = true
    /// What the dialog would answer, and everybody it was asked about.
    private var answer = false
    private var asked: [[RemoteSession]] = []

    override func setUp() {
        super.setUp()
        clock = 100
        mouse = FakeMouse()
        mouse.secondsSinceMoved = 60
        sleeper = RecordingSleeper()
        remote = FakeRemoteSessions()
        protects = true
        answer = false
        asked = []
    }

    private func makeDriver(confirming: Bool = true) -> SleepDriver {
        let driver = SleepDriver(
            configProvider: { SleepCoordinator.Config(countdown: 5, quiet: 2) },
            mouse: mouse,
            sleeper: sleeper,
            remote: remote,
            protectsRemoteSessions: { [unowned self] in self.protects },
            scheduler: ImmediateScheduler(),
            now: { [unowned self] in self.clock }
        )
        if confirming {
            driver.confirmSleepWithRemoteSessions = { [unowned self] sessions in
                self.asked.append(sessions)
                return self.answer
            }
        }
        return driver
    }

    /// Runs the countdown out with the mouse long still, which reaches the
    /// last-moment check on a single tick.
    private func runOut(_ driver: SleepDriver) {
        clock += 5
        driver.tick()
    }

    func testNobodyRemoteMeansNobodyIsAsked() {
        let driver = makeDriver()
        XCTAssertTrue(driver.arm())
        runOut(driver)
        XCTAssertEqual(sleeper.callCount, 1)
        XCTAssertTrue(asked.isEmpty)
    }

    func testDecliningOnArmingArmsNothing() {
        remote.connect()
        let driver = makeDriver()
        XCTAssertFalse(driver.arm())
        XCTAssertEqual(driver.phase, .idle)
        XCTAssertEqual(asked, [[RemoteSession(host: "100.101.102.103")]])

        runOut(driver)
        XCTAssertEqual(sleeper.callCount, 0)
    }

    func testAgreeingOnArmingIsNotAskedAgainAtTheEnd() {
        remote.connect()
        answer = true
        let driver = makeDriver()
        XCTAssertTrue(driver.arm())
        runOut(driver)
        XCTAssertEqual(sleeper.callCount, 1)
        XCTAssertEqual(asked.count, 1)
    }

    /// The gap this closes: a clean arm, then somebody logs in while the
    /// countdown runs.
    func testASessionThatConnectsDuringTheCountdownIsAskedAboutBeforeSleeping() {
        let driver = makeDriver()
        var phases: [SleepPhase] = []
        driver.onPhaseChange = { phases.append($0) }
        XCTAssertTrue(driver.arm())

        clock += 3
        driver.tick()
        remote.connect()
        runOut(driver)

        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(sleeper.callCount, 0)
        XCTAssertEqual(driver.phase, .idle)
        XCTAssertFalse(phases.contains(.sleeping),
                       "the menu bar must not say it is going to sleep over an open question")
    }

    func testASessionThatConnectsDuringSettlingIsAskedAbout() {
        mouse.secondsSinceMoved = 0
        let driver = makeDriver()
        driver.arm()
        clock += 5
        driver.tick()
        XCTAssertEqual(driver.phase, .settling(quietRemaining: 2))

        remote.connect()
        clock += 2
        mouse.secondsSinceMoved = 2
        driver.tick()
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(sleeper.callCount, 0)
    }

    /// The answer was a click, and sleeping on it would be the hand-on-the-mouse
    /// wake the countdown exists to wait out.
    func testAgreeingAtTheLastMomentStartsTheCountdownOver() {
        let driver = makeDriver()
        driver.arm()
        remote.connect()
        answer = true
        runOut(driver)

        XCTAssertEqual(sleeper.callCount, 0)
        XCTAssertEqual(driver.phase, .counting(remaining: 5))

        runOut(driver)
        XCTAssertEqual(sleeper.callCount, 1)
        XCTAssertEqual(asked.count, 1, "already agreed to; not asked again")
    }

    func testSomebodyNewAfterAgreeingIsAskedAboutAgain() {
        remote.connect(from: "hostA")
        answer = true
        let driver = makeDriver()
        driver.arm()

        remote.sessions.append(RemoteSession(host: "hostB"))
        answer = false
        runOut(driver)

        XCTAssertEqual(asked.last, [RemoteSession(host: "hostA"), RemoteSession(host: "hostB")])
        XCTAssertEqual(sleeper.callCount, 0)
        XCTAssertEqual(driver.phase, .idle)
    }

    /// A pause can last all afternoon.
    func testResumingAsksAboutSomebodyWhoConnectedWhilePaused() {
        let driver = makeDriver()
        driver.arm()
        clock += 2
        driver.pause()

        remote.connect()
        clock += 3600
        driver.resume()

        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(driver.phase, .idle, "declining a resume ends the sequence")
        runOut(driver)
        XCTAssertEqual(sleeper.callCount, 0)
    }

    func testAgreeingOnResumeCarriesOnWhereItLeftOff() {
        let driver = makeDriver()
        driver.arm()
        clock += 2
        driver.pause()

        remote.connect()
        answer = true
        driver.resume()
        XCTAssertEqual(driver.phase, .counting(remaining: 3))

        clock += 3
        driver.tick()
        XCTAssertEqual(sleeper.callCount, 1)
        XCTAssertEqual(asked.count, 1)
    }

    /// No dialog to show means the safe answer.
    func testWithNobodyToAskItNeverSleepsOverASession() {
        let driver = makeDriver(confirming: false)
        driver.arm()
        remote.connect()
        runOut(driver)
        XCTAssertEqual(sleeper.callCount, 0)
        XCTAssertEqual(driver.phase, .idle)
    }

    /// `Sleeppy sleep --yes`: the sessions open now were answered for, but
    /// somebody arriving later was not.
    func testAcknowledgingOnArmCoversOnlyTheSessionsOpenThen() {
        remote.connect(from: "hostA")
        let driver = makeDriver()
        XCTAssertTrue(driver.arm(acknowledgingRemoteSessions: true))
        XCTAssertTrue(asked.isEmpty)

        remote.sessions.append(RemoteSession(host: "hostB"))
        runOut(driver)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(sleeper.callCount, 0)
    }

    func testAnAgreementDoesNotOutliveItsSequence() {
        remote.connect()
        answer = true
        let driver = makeDriver()
        driver.arm()
        driver.cancel()

        answer = false
        XCTAssertFalse(driver.arm())
        XCTAssertEqual(asked.count, 2)
    }

    func testWithProtectionOffNobodyIsAsked() {
        protects = false
        remote.connect()
        let driver = makeDriver()
        XCTAssertTrue(driver.arm())
        runOut(driver)
        XCTAssertEqual(sleeper.callCount, 1)
        XCTAssertTrue(asked.isEmpty)
    }

    /// A cancel from the menu can land while the dialog is up; agreeing
    /// afterwards must not bring the sequence back.
    func testACancelWhileTheQuestionIsUpWins() {
        let driver = makeDriver()
        driver.arm()
        remote.connect()
        driver.confirmSleepWithRemoteSessions = { _ in
            driver.cancel()
            return true
        }
        runOut(driver)
        XCTAssertEqual(driver.phase, .idle)
        runOut(driver)
        XCTAssertEqual(sleeper.callCount, 0)

        // Nor does the agreement carry into the next sequence.
        answer = false
        driver.confirmSleepWithRemoteSessions = { [unowned self] sessions in
            self.asked.append(sessions)
            return self.answer
        }
        XCTAssertFalse(driver.arm())
        XCTAssertEqual(asked.count, 1)
    }

    func testACancelWhileTheResumeQuestionIsUpWins() {
        let driver = makeDriver()
        driver.arm()
        driver.pause()
        remote.connect()
        driver.confirmSleepWithRemoteSessions = { _ in
            driver.cancel()
            return true
        }
        driver.resume()
        XCTAssertEqual(driver.phase, .idle)

        driver.confirmSleepWithRemoteSessions = { [unowned self] sessions in
            self.asked.append(sessions)
            return false
        }
        XCTAssertFalse(driver.arm(), "a cancelled agreement must not carry over")
    }

    /// The dialog's modal loop still delivers timers and clicks.
    func testNothingArmsOrTicksPastAnOpenQuestion() {
        let driver = makeDriver()
        driver.arm()
        remote.connect()
        var reentered: [Bool] = []
        driver.confirmSleepWithRemoteSessions = { _ in
            reentered.append(driver.arm())
            driver.tick()
            return false
        }
        runOut(driver)
        XCTAssertEqual(reentered, [false])
        XCTAssertEqual(sleeper.callCount, 0)
    }

    // MARK: Counting sessions

    func testUnacknowledgedCountsSessionsOneForOne() {
        let a = RemoteSession(host: "a")
        let blank = RemoteSession(host: "")
        XCTAssertEqual(SleepDriver.unacknowledged([a], given: [a]), [])
        XCTAssertEqual(SleepDriver.unacknowledged([a, a], given: [a]), [a])
        XCTAssertEqual(SleepDriver.unacknowledged([blank], given: []), [blank])
        XCTAssertEqual(SleepDriver.unacknowledged([], given: [a]), [])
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

private final class FakeRemoteSessions: RemoteSessionDetecting {
    var sessions: [RemoteSession] = []

    func activeRemoteSessions() -> [RemoteSession] { sessions }

    func connect(from host: String = "100.101.102.103") {
        sessions = [RemoteSession(host: host)]
    }
}

/// Runs the callback inline so a test doesn't have to pump the main run loop.
private struct ImmediateScheduler: CallbackScheduler {
    func schedule(_ work: @escaping () -> Void) { work() }
}
