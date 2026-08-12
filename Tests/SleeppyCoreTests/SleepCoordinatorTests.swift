import XCTest
@testable import SleeppyCore

/// The coordinator takes time and mouse-idle age as arguments, so a whole
/// sleep sequence runs here in microseconds and never touches the real Mac.
final class SleepCoordinatorTests: XCTestCase {
    private let config = SleepCoordinator.Config(countdown: 5, quiet: 2)

    private func makeCoordinator() -> SleepCoordinator {
        SleepCoordinator(config: config)
    }

    /// Mouse that has been still forever — the "user let go immediately" case.
    private let still: TimeInterval = 1_000

    func testStartsIdle() {
        XCTAssertEqual(makeCoordinator().phase, .idle)
        XCTAssertFalse(makeCoordinator().isArmed)
    }

    func testAdvancingWhileIdleDoesNothing() {
        let coordinator = makeCoordinator()
        XCTAssertEqual(coordinator.advance(now: 100, secondsSinceMouseMoved: still), .idle)
    }

    func testArmingStartsFullCountdown() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        XCTAssertEqual(coordinator.phase, .counting(remaining: 5))
        XCTAssertTrue(coordinator.isArmed)
    }

    func testCountdownRunsDown() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        XCTAssertEqual(coordinator.advance(now: 101, secondsSinceMouseMoved: still), .counting(remaining: 4))
        XCTAssertEqual(coordinator.advance(now: 104.5, secondsSinceMouseMoved: still), .counting(remaining: 0.5))
    }

    /// The grace period exists precisely so the user can keep moving. Movement
    /// during it must not push the deadline back.
    func testMouseMovementDuringCountdownDoesNotExtendIt() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        for t in stride(from: 100.5, through: 104.5, by: 0.5) {
            XCTAssertEqual(coordinator.advance(now: t, secondsSinceMouseMoved: 0),
                           .counting(remaining: 105 - t), accuracy: 1e-9)
        }
        // Still moving at the end of the countdown, so it settles rather than sleeps.
        XCTAssertEqual(coordinator.advance(now: 105, secondsSinceMouseMoved: 0),
                       .settling(quietRemaining: 2))
    }

    func testSleepsAtEndOfCountdownWhenMouseIsAlreadyStill() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        XCTAssertEqual(coordinator.advance(now: 105, secondsSinceMouseMoved: still), .sleeping)
    }

    /// The core promise: 5 seconds of grace, then 2 seconds of stillness.
    func testWaitsForFullQuietWindowAfterCountdown() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        // Mouse stops moving exactly when the countdown ends.
        XCTAssertEqual(coordinator.advance(now: 105, secondsSinceMouseMoved: 0),
                       .settling(quietRemaining: 2))
        XCTAssertEqual(coordinator.advance(now: 106, secondsSinceMouseMoved: 1),
                       .settling(quietRemaining: 1))
        XCTAssertEqual(coordinator.advance(now: 106.9, secondsSinceMouseMoved: 1.9),
                       .settling(quietRemaining: 0.1), accuracy: 1e-9)
        XCTAssertEqual(coordinator.advance(now: 107, secondsSinceMouseMoved: 2), .sleeping)
    }

    /// The regression this app exists to prevent: a late twitch has to buy back
    /// the whole quiet window, not just the remainder.
    func testMovementDuringSettlingRestartsQuietWindow() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        XCTAssertEqual(coordinator.advance(now: 106.9, secondsSinceMouseMoved: 1.9),
                       .settling(quietRemaining: 0.1), accuracy: 1e-9)
        // Mouse twitches at t=107.
        XCTAssertEqual(coordinator.advance(now: 107, secondsSinceMouseMoved: 0),
                       .settling(quietRemaining: 2))
        XCTAssertEqual(coordinator.advance(now: 108.9, secondsSinceMouseMoved: 1.9),
                       .settling(quietRemaining: 0.1), accuracy: 1e-9)
        XCTAssertEqual(coordinator.advance(now: 109, secondsSinceMouseMoved: 2), .sleeping)
    }

    /// A mouse that never stops means a Mac that never sleeps. That is the
    /// intended behaviour, not a hang — the user is still working.
    func testNeverSleepsWhileMouseKeepsMoving() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        for t in stride(from: 105.0, through: 605.0, by: 0.5) {
            let phase = coordinator.advance(now: t, secondsSinceMouseMoved: 0.1)
            XCTAssertEqual(phase, .settling(quietRemaining: 1.9), accuracy: 1e-9)
        }
    }

    func testCancelReturnsToIdleAndStopsTheSequence() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        coordinator.cancel()
        XCTAssertEqual(coordinator.phase, .idle)
        XCTAssertFalse(coordinator.isArmed)
        // Advancing past the original deadline must not sleep.
        XCTAssertEqual(coordinator.advance(now: 200, secondsSinceMouseMoved: still), .idle)
    }

    // MARK: - Pause and resume

    func testToggleArmsThenPausesThenContinues() {
        let coordinator = makeCoordinator()
        coordinator.toggle(now: 100)
        XCTAssertEqual(coordinator.phase, .counting(remaining: 5))
        coordinator.toggle(now: 102)
        XCTAssertEqual(coordinator.phase, .paused(remaining: 3))
        coordinator.toggle(now: 110)
        XCTAssertEqual(coordinator.phase, .counting(remaining: 3))
    }

    func testPauseHoldsTheCountdownWhereItStands() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        _ = coordinator.advance(now: 101.5, secondsSinceMouseMoved: still)
        coordinator.pause(now: 101.5)
        XCTAssertEqual(coordinator.phase, .paused(remaining: 3.5))
        XCTAssertTrue(coordinator.isArmed, "paused is still armed — it has somewhere to go back to")
    }

    /// A pause has to stop the clock, not just the display: the whole point is
    /// that a machine left paused never sleeps on its own.
    func testPausedSequenceNeverSleepsHoweverLongItIsTicked() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        coordinator.pause(now: 102)
        for t in stride(from: 102.5, through: 602.5, by: 0.5) {
            XCTAssertEqual(coordinator.advance(now: t, secondsSinceMouseMoved: still),
                           .paused(remaining: 3))
        }
    }

    /// The countdown continues from where it was held rather than starting over.
    func testResumeContinuesTheRemainderInsteadOfRestarting() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        coordinator.pause(now: 102)
        coordinator.resume(now: 500)
        XCTAssertEqual(coordinator.phase, .counting(remaining: 3))
        XCTAssertEqual(coordinator.advance(now: 502, secondsSinceMouseMoved: still),
                       .counting(remaining: 1))
        XCTAssertEqual(coordinator.advance(now: 503, secondsSinceMouseMoved: still), .sleeping)
    }

    /// Nothing is banked during settling — the stillness wait is measured from
    /// the mouse — so a pause there resumes straight back into waiting on it.
    func testPauseDuringSettlingResumesIntoSettling() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        XCTAssertEqual(coordinator.advance(now: 105, secondsSinceMouseMoved: 0),
                       .settling(quietRemaining: 2))

        coordinator.pause(now: 106)
        XCTAssertEqual(coordinator.phase, .paused(remaining: 0))

        coordinator.resume(now: 300)
        XCTAssertEqual(coordinator.phase, .settling(quietRemaining: 2))
        // Still the full quiet window, counted from the resume onwards.
        XCTAssertEqual(coordinator.advance(now: 301, secondsSinceMouseMoved: 1),
                       .settling(quietRemaining: 1))
        XCTAssertEqual(coordinator.advance(now: 302, secondsSinceMouseMoved: 2), .sleeping)
    }

    func testPauseDoesNothingWhenThereIsNoSequenceToHold() {
        let coordinator = makeCoordinator()
        coordinator.pause(now: 100)
        XCTAssertEqual(coordinator.phase, .idle)

        // And once the request is with the system it cannot be held either.
        coordinator.arm(now: 100)
        XCTAssertEqual(coordinator.advance(now: 105, secondsSinceMouseMoved: still), .sleeping)
        coordinator.pause(now: 105.5)
        XCTAssertEqual(coordinator.phase, .sleeping)
    }

    func testResumeDoesNothingWhenNothingIsPaused() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        coordinator.resume(now: 101)
        XCTAssertEqual(coordinator.phase, .counting(remaining: 5), "the deadline must not move")
        XCTAssertEqual(coordinator.advance(now: 105, secondsSinceMouseMoved: still), .sleeping)
    }

    func testCancelWhilePausedReturnsToIdle() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        coordinator.pause(now: 102)
        coordinator.cancel()
        XCTAssertEqual(coordinator.phase, .idle)
        XCTAssertEqual(coordinator.advance(now: 200, secondsSinceMouseMoved: still), .idle)
    }

    func testArmingWhilePausedStartsAFreshCountdown() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        coordinator.pause(now: 102)
        coordinator.arm(now: 110)
        XCTAssertEqual(coordinator.phase, .counting(remaining: 5))
        XCTAssertEqual(coordinator.advance(now: 115, secondsSinceMouseMoved: still), .sleeping)
    }

    func testReArmingRestartsTheCountdownInsteadOfStacking() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        _ = coordinator.advance(now: 104, secondsSinceMouseMoved: still)
        coordinator.arm(now: 104)
        XCTAssertEqual(coordinator.phase, .counting(remaining: 5))
        XCTAssertEqual(coordinator.advance(now: 108, secondsSinceMouseMoved: still),
                       .counting(remaining: 1))
        XCTAssertEqual(coordinator.advance(now: 109, secondsSinceMouseMoved: still), .sleeping)
    }

    /// The driver keeps ticking until it can stop its timer, and a second
    /// `.sleeping` would fire `pmset` twice.
    func testSleepingIsReportedOnlyOnce() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        XCTAssertEqual(coordinator.advance(now: 105, secondsSinceMouseMoved: still), .sleeping)
        XCTAssertEqual(coordinator.advance(now: 105.1, secondsSinceMouseMoved: still), .sleeping)
        XCTAssertEqual(coordinator.advance(now: 106, secondsSinceMouseMoved: still), .sleeping)
    }

    func testConfigChangesApplyOnNextArmNotMidCountdown() {
        let coordinator = makeCoordinator()
        coordinator.arm(now: 100)
        coordinator.update(config: SleepCoordinator.Config(countdown: 30, quiet: 10))
        // The pending sequence keeps the 5s deadline it was armed with.
        XCTAssertEqual(coordinator.advance(now: 105, secondsSinceMouseMoved: still), .sleeping)

        coordinator.arm(now: 200)
        XCTAssertEqual(coordinator.phase, .counting(remaining: 30))
        XCTAssertEqual(coordinator.advance(now: 230, secondsSinceMouseMoved: 5),
                       .settling(quietRemaining: 5))
    }

    func testZeroCountdownGoesStraightToTheQuietCheck() {
        let coordinator = SleepCoordinator(config: SleepCoordinator.Config(countdown: 0, quiet: 2))
        coordinator.arm(now: 100)
        XCTAssertEqual(coordinator.advance(now: 100, secondsSinceMouseMoved: 0),
                       .settling(quietRemaining: 2))
        XCTAssertEqual(coordinator.advance(now: 102, secondsSinceMouseMoved: 2), .sleeping)
    }
}

// MARK: - Floating point comparison

/// `SleepPhase` carries `TimeInterval` payloads, so exact equality is only safe
/// when the arithmetic happens to land clean. These overloads compare the
/// payloads with a tolerance while still requiring the same case.
private func XCTAssertEqual(
    _ actual: SleepPhase,
    _ expected: SleepPhase,
    accuracy: TimeInterval,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    switch (actual, expected) {
    case let (.counting(a), .counting(b)),
         let (.settling(a), .settling(b)),
         let (.paused(a), .paused(b)):
        XCTAssertEqual(a, b, accuracy: accuracy, file: file, line: line)
    default:
        XCTAssertEqual(actual, expected, file: file, line: line)
    }
}
