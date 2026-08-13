import XCTest
@testable import SleeppyCore

/// The watch used to be invisible, which meant the first thing anyone saw of an
/// automatic sleep was the last five seconds of it. These pin down the readout
/// that replaced the silence.
final class WakeWatchReadoutTests: XCTestCase {
    func testMinutesAndSeconds() {
        XCTAssertEqual(WakeWatchReadout.title(remaining: 900), "15:00")
        XCTAssertEqual(WakeWatchReadout.title(remaining: 61), "1:01")
        XCTAssertEqual(WakeWatchReadout.title(remaining: 60), "1:00")
    }

    /// The last minute keeps the same shape as the rest of the watch: dropping
    /// to a bare "59" would read as a different thing having started.
    func testTheLastMinuteIsStillWritten0ss() {
        XCTAssertEqual(WakeWatchReadout.title(remaining: 59), "0:59")
        XCTAssertEqual(WakeWatchReadout.title(remaining: 15), "0:15")
    }

    /// Rounded up, so a watch reads its full length the instant it starts and
    /// never shows a second it has not actually got left.
    func testRoundsUpLikeTheSleepCountdown() {
        XCTAssertEqual(WakeWatchReadout.title(remaining: 29.4), "0:30")
        XCTAssertEqual(WakeWatchReadout.title(remaining: 0.2), "0:01")
    }

    /// `remaining` is already clamped at zero by the watcher, but the readout is
    /// public and a negative would otherwise format as "0:-1".
    func testZeroAndBelowReadAsZero() {
        XCTAssertEqual(WakeWatchReadout.title(remaining: 0), "0:00")
        XCTAssertEqual(WakeWatchReadout.title(remaining: -5), "0:00")
    }
}
