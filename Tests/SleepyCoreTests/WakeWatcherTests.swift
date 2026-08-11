import XCTest
@testable import SleepyCore

/// Drives `WakeWatcher.tick()` by hand against a fake clock, so a two-minute
/// cooldown runs in microseconds and the Mac never actually goes anywhere.
final class WakeWatcherTests: XCTestCase {
    private var clock: TimeInterval = 100
    private var input: FakeInput!
    private var reader: FakeWakeReasonReader!
    private var config = WakeWatcher.Config(isEnabled: true, cooldown: 120)
    private var sleepRequests = 0

    override func setUp() {
        super.setUp()
        clock = 100
        sleepRequests = 0
        config = WakeWatcher.Config(isEnabled: true, cooldown: 120)
        input = FakeInput()
        input.clock = { [unowned self] in self.clock }
        // The wake itself: something was touched at the moment the Mac woke.
        input.lastInputAt = 100
        reader = FakeWakeReasonReader()
    }

    private func makeWatcher() -> WakeWatcher {
        let watcher = WakeWatcher(
            configProvider: { [unowned self] in self.config },
            reasonReader: reader,
            input: input,
            tickInterval: 1,
            now: { [unowned self] in self.clock }
        )
        watcher.onSleepRequested = { [unowned self] in self.sleepRequests += 1 }
        return watcher
    }

    /// Ticks once a second, the way the real timer does.
    private func run(_ watcher: WakeWatcher, seconds: TimeInterval) {
        for _ in 0..<Int(seconds) {
            clock += 1
            watcher.tick()
        }
    }

    // MARK: - The point of the thing

    func testSleepsAgainWhenNothingIsTouchedForTheWholeCooldown() {
        let watcher = makeWatcher()
        watcher.systemDidWake()
        XCTAssertTrue(watcher.isWatching)

        run(watcher, seconds: 119)
        XCTAssertEqual(sleepRequests, 0, "still inside the cooldown")

        run(watcher, seconds: 1)
        XCTAssertEqual(sleepRequests, 1)
        XCTAssertFalse(watcher.isWatching)
    }

    func testAnyInputAtAllCallsItOff() {
        let watcher = makeWatcher()
        watcher.systemDidWake()

        run(watcher, seconds: 30)
        input.touch()
        run(watcher, seconds: 1)
        XCTAssertFalse(watcher.isWatching, "somebody is here")

        run(watcher, seconds: 600)
        XCTAssertEqual(sleepRequests, 0)
    }

    /// The knock that did the waking is still arriving as the watch starts, and
    /// a mouse it nudged keeps rolling for a moment. Counting that as a person
    /// would mean the watch never survived its own first second.
    func testTheWakeEventItselfIsNotMistakenForAPerson() {
        let watcher = makeWatcher()
        watcher.systemDidWake()

        // The tail of the knock: events at +0.5s and +1s, then nothing.
        clock += 0.5
        input.touch()
        watcher.tick()
        clock += 0.5
        input.touch()
        watcher.tick()
        XCTAssertTrue(watcher.isWatching)

        run(watcher, seconds: 200)
        XCTAssertEqual(sleepRequests, 1)
    }

    /// A touch just past the grace is a person, not the knock.
    func testInputAfterTheGraceIsAPerson() {
        let watcher = makeWatcher()
        watcher.systemDidWake()

        clock += 3
        input.touch()
        run(watcher, seconds: 5)
        XCTAssertFalse(watcher.isWatching)
        XCTAssertEqual(sleepRequests, 0)
    }

    // MARK: - Which wakes are watched

    func testDeliberateWakesAreLeftAlone() {
        for reason in [WakeReason.deliberate, .scheduled, .network] {
            sleepRequests = 0
            clock = 100
            reader.reason = reason
            let watcher = makeWatcher()
            watcher.systemDidWake()

            XCTAssertFalse(watcher.isWatching, "\(reason)")
            run(watcher, seconds: 600)
            XCTAssertEqual(sleepRequests, 0, "\(reason)")
        }
    }

    func testHIDAndUnknownWakesAreWatched() {
        for reason in [WakeReason.hid, .unknown] {
            sleepRequests = 0
            clock = 100
            input.lastInputAt = clock
            reader.reason = reason
            let watcher = makeWatcher()
            watcher.systemDidWake()

            run(watcher, seconds: 121)
            XCTAssertEqual(sleepRequests, 1, "\(reason)")
        }
    }

    func testRecordsTheReasonEvenWhenItDoesNotWatch() {
        reader.reason = .network
        let watcher = makeWatcher()
        watcher.systemDidWake()
        XCTAssertEqual(watcher.lastWakeReason, .network)
    }

    func testDoesNothingWhenTurnedOff() {
        config.isEnabled = false
        let watcher = makeWatcher()
        watcher.systemDidWake()

        XCTAssertFalse(watcher.isWatching)
        run(watcher, seconds: 600)
        XCTAssertEqual(sleepRequests, 0)
    }

    // MARK: - Ending the watch some other way

    /// Whoever put the machine to sleep, that was the goal. The watch just ends.
    func testASleepFromAnywhereElseEndsTheWatch() {
        let watcher = makeWatcher()
        watcher.systemDidWake()
        run(watcher, seconds: 30)

        watcher.systemWillSleep()
        XCTAssertFalse(watcher.isWatching)

        run(watcher, seconds: 600)
        XCTAssertEqual(sleepRequests, 0, "the Mac is already asleep")
    }

    func testCancelEndsTheWatch() {
        let watcher = makeWatcher()
        watcher.systemDidWake()
        watcher.cancel()

        XCTAssertFalse(watcher.isWatching)
        run(watcher, seconds: 600)
        XCTAssertEqual(sleepRequests, 0)
    }

    func testSleepIsRequestedOnlyOncePerWake() {
        let watcher = makeWatcher()
        watcher.systemDidWake()

        run(watcher, seconds: 600)
        XCTAssertEqual(sleepRequests, 1)
    }

    /// Wake, sleep, wake again: the second wake gets its own full cooldown.
    func testASecondWakeStartsAFreshCooldown() {
        let watcher = makeWatcher()
        watcher.systemDidWake()
        run(watcher, seconds: 60)

        watcher.systemWillSleep()
        clock += 3_600
        input.lastInputAt = clock
        watcher.systemDidWake()

        run(watcher, seconds: 119)
        XCTAssertEqual(sleepRequests, 0, "the first watch's 60 seconds do not carry over")
        run(watcher, seconds: 1)
        XCTAssertEqual(sleepRequests, 1)
    }

    func testSettingsAreReadAtWakeTime() {
        let watcher = makeWatcher()
        config.cooldown = 30
        watcher.systemDidWake()

        run(watcher, seconds: 31)
        XCTAssertEqual(sleepRequests, 1)
    }

    // MARK: - Reporting

    func testReportsRemainingWhileWatchingAndNilOnceDone() {
        let watcher = makeWatcher()
        var reported: [TimeInterval?] = []
        watcher.onWatchChange = { reported.append($0) }

        watcher.systemDidWake()
        XCTAssertEqual(reported.last ?? nil, 120)

        run(watcher, seconds: 20)
        XCTAssertEqual(reported.last ?? nil, 100)

        input.touch()
        run(watcher, seconds: 1)
        XCTAssertEqual(reported.count, 22)
        XCTAssertNil(reported.last ?? nil, "nil means nothing is being watched")
    }

    func testRemainingIsNilWhenIdle() {
        let watcher = makeWatcher()
        XCTAssertNil(watcher.remaining)
    }
}

// MARK: - Fakes

/// Reports the age of the last input against the same fake clock the watcher
/// reads, so "nobody touched it" needs no bookkeeping in the tests.
private final class FakeInput: InputActivityMonitoring {
    var clock: () -> TimeInterval = { 0 }
    var lastInputAt: TimeInterval = 0

    func secondsSinceAnyInput() -> TimeInterval { clock() - lastInputAt }

    /// Somebody touches something, right now.
    func touch() { lastInputAt = clock() }
}

private final class FakeWakeReasonReader: WakeReasonReading {
    var reason: WakeReason = .hid
    func wakeReason() -> WakeReason { reason }
}
