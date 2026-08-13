import XCTest
@testable import SleeppyCore

/// Driven on a fake clock with made-up quiet windows: no mouse, no menu bar,
/// and nothing that has to be moved by hand to make the case.
final class SettlingBlinkTests: XCTestCase {
    /// One frame every 100ms, the rate `SleepDriver` renders at.
    private let tick: TimeInterval = 0.1

    /// A still mouse spends the window one second per second.
    private func still(from start: TimeInterval, frames: Int, window: TimeInterval = 2)
        -> [(quiet: TimeInterval, now: TimeInterval)] {
        (0..<frames).map { step in
            let now = start + Double(step) * tick
            return (window - (now - start), now)
        }
    }

    func testAStillMouseNeverPulses() {
        var blink = SettlingBlink()
        for frame in still(from: 0, frames: 30) {
            XCTAssertFalse(blink.shouldDim(quietRemaining: frame.quiet, now: frame.now),
                           "dimmed at \(frame.now) with the window draining normally")
        }
    }

    /// The case the feature exists for: a hand that never comes off pins the
    /// window at its full width, so nothing about the number changes and the
    /// readout would otherwise sit there looking stopped.
    func testAPinnedWindowPulses() {
        // Explicit rather than default, so the shipped rate is free to change
        // without rewriting the pattern that proves the mechanism.
        var blink = SettlingBlink(halfPeriod: 0.2)
        var dimmed: [Bool] = []
        for step in 0..<12 {
            dimmed.append(blink.shouldDim(quietRemaining: 2, now: Double(step) * tick))
        }
        // First frame has no history to judge, then halves of 0.2s each.
        XCTAssertEqual(dimmed, [false, false, true, true, false, false,
                                true, true, false, false, true, true])
    }

    /// The first move after a still stretch buys the window back outright.
    func testWindowBoughtBackCountsAsMovement() {
        var blink = SettlingBlink(halfPeriod: 0.2)
        XCTAssertFalse(blink.shouldDim(quietRemaining: 1.0, now: 0.2))
        // Straight back up to the full window: unmistakably a hand.
        XCTAssertTrue(blink.shouldDim(quietRemaining: 2.0, now: 0.3))
    }

    func testPulsingStopsShortlyAfterTheMouseDoes() {
        var blink = SettlingBlink(halfPeriod: 0.2)
        // Half a second of a pinned window, then it starts draining again.
        for step in 0..<5 {
            _ = blink.shouldDim(quietRemaining: 2, now: Double(step) * tick)
        }
        // Still inside the hold, so it keeps pulsing on the dim half.
        XCTAssertTrue(blink.shouldDim(quietRemaining: 1.9, now: 0.6))
        // Past the hold: solid again, whichever half of the pulse it lands in.
        for step in 9..<20 {
            let now = Double(step) * tick
            XCTAssertFalse(blink.shouldDim(quietRemaining: 2 - (now - 0.4), now: now),
                           "still pulsing at \(now), well after the mouse stopped")
        }
    }

    /// A tick that arrives late covers more ground, and both sides of the
    /// comparison grow with it — otherwise a stalled run loop would read as a
    /// hand on the mouse.
    func testACoalescedTickIsNotMistakenForMovement() {
        var blink = SettlingBlink()
        _ = blink.shouldDim(quietRemaining: 3.0, now: 1.0)
        // 900ms later, and the window is 900ms shorter: still still.
        XCTAssertFalse(blink.shouldDim(quietRemaining: 2.1, now: 1.9))
    }

    /// The shipped rate, as against the mechanism the tests above pin down:
    /// one pulse every 0.8 seconds. Fast enough to read as alive, slow enough
    /// not to nag from the corner of an eye.
    func testTheDefaultPulseIsALittleOverOneASecond() {
        var blink = SettlingBlink()
        var dimmed: [Bool] = []
        for step in 0..<16 {
            dimmed.append(blink.shouldDim(quietRemaining: 2, now: Double(step) * tick))
        }
        XCTAssertEqual(dimmed, [false, false, false, false,
                                true, true, true, true,
                                false, false, false, false,
                                true, true, true, true])
    }

    func testResetClearsTheHistory() {
        var blink = SettlingBlink()
        _ = blink.shouldDim(quietRemaining: 2, now: 0.0)
        _ = blink.shouldDim(quietRemaining: 2, now: 0.2)
        blink.reset()
        // A fresh wait opens solid even on a half that was dimmed a moment ago.
        XCTAssertFalse(blink.shouldDim(quietRemaining: 2, now: 0.3))
    }
}
