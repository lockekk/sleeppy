import XCTest
@testable import SleeppyCore

/// Drives the switch against a fake assertion holder, so the machine running
/// the tests is never actually kept awake by one of them.
final class KeepAwakeTests: XCTestCase {
    private var prevention: FakePrevention!
    private var changes: [Bool] = []
    private var states: [KeepAwake.State] = []
    /// Years ahead of the real clock, so the expiry timer a timed hold sets
    /// can never come due while the suite runs.
    private var clock = Date(timeIntervalSince1970: 4_000_000_000)

    override func setUp() {
        super.setUp()
        prevention = FakePrevention()
        changes = []
        states = []
    }

    private func makeSwitch(letsDisplaySleep: Bool = false) -> KeepAwake {
        let keepAwake = KeepAwake(prevention: prevention,
                                  letsDisplaySleep: letsDisplaySleep,
                                  now: { [unowned self] in self.clock })
        keepAwake.onChange = { [unowned self] state in
            self.changes.append(state != .off)
            self.states.append(state)
        }
        return keepAwake
    }

    private func advance(_ seconds: TimeInterval) {
        clock = clock.addingTimeInterval(seconds)
    }

    func testOffUntilSomebodyAsks() {
        let keepAwake = makeSwitch()
        XCTAssertFalse(keepAwake.isOn)
        XCTAssertEqual(prevention.holds, 0, "nothing is held by merely existing")
    }

    func testTurningItOnHoldsSleepOff() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn()

        XCTAssertTrue(keepAwake.isOn)
        XCTAssertEqual(prevention.holds, 1)
        XCTAssertEqual(changes, [true])
    }

    func testTurningItOffLetsGoAgain() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn()
        keepAwake.turnOff()

        XCTAssertFalse(keepAwake.isOn)
        XCTAssertEqual(prevention.releases, 1)
        XCTAssertEqual(changes, [true, false])
    }

    /// The menu item is a checkbox, and a checkbox gets clicked twice.
    func testTogglingTwiceLeavesNothingHeld() throws {
        let keepAwake = makeSwitch()
        try keepAwake.toggle()
        try keepAwake.toggle()

        XCTAssertFalse(keepAwake.isOn)
        XCTAssertEqual(prevention.holds, 1)
        XCTAssertEqual(prevention.releases, 1)
    }

    /// Every path that ends in a sleep calls this, whether or not the switch
    /// was ever on, so a redundant one must not report a change the menu bar
    /// would redraw for.
    func testTurningOffSomethingAlreadyOffDoesNothingAtAll() {
        let keepAwake = makeSwitch()
        keepAwake.turnOff()

        XCTAssertEqual(prevention.releases, 0)
        XCTAssertEqual(changes, [], "nothing changed, so nothing is published")
    }

    func testAskingTwiceHoldsOnlyOnce() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn()
        try keepAwake.turnOn()

        XCTAssertEqual(prevention.holds, 1)
        XCTAssertEqual(changes, [true])
    }

    /// A switch that reads on while nothing is held is worse than one that
    /// refused to go on: the Mac would sleep under a menu item saying it can't.
    func testARefusedAssertionLeavesTheSwitchOff() {
        prevention.refuse = true
        let keepAwake = makeSwitch()

        XCTAssertThrowsError(try keepAwake.turnOn())
        XCTAssertFalse(keepAwake.isOn)
        XCTAssertEqual(changes, [], "nothing to publish — it never went on")
    }

    /// The name is what somebody wondering why their Mac will not sleep reads
    /// in `pmset -g assertions`, so it names the app rather than the API.
    func testTheAssertionSaysWhoIsHoldingIt() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn()

        XCTAssertEqual(prevention.lastReason, "Sleeppy — Keep Awake")
    }

    // MARK: - For a set length

    func testATimedHoldEndsAtItsEnd() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn(for: .default)

        XCTAssertEqual(keepAwake.state, .until(clock.addingTimeInterval(7_200)))
        XCTAssertEqual(prevention.holds, 1)

        advance(7_200)
        keepAwake.checkExpiry()

        XCTAssertFalse(keepAwake.isOn)
        XCTAssertEqual(prevention.releases, 1)
        XCTAssertEqual(changes, [true, false])
    }

    /// The timer is asked early whenever the machine wakes, so asking before
    /// the end has to leave the hold exactly as it was.
    func testATimedHoldIsLeftAloneBeforeItsEnd() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn(for: .default)

        advance(7_199)
        keepAwake.checkExpiry()

        XCTAssertTrue(keepAwake.isOn)
        XCTAssertEqual(prevention.releases, 0)
        XCTAssertEqual(changes, [true], "nothing changed, so nothing is published")
    }

    /// A lid closed for longer than the hold had left. The end is a moment on
    /// the clock, so the first look after the wake finds it already passed.
    func testAHoldThatEndedDuringASleepIsOverOnWaking() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn(for: KeepAwakeDuration(minutes: 30))

        advance(3 * 3_600)
        keepAwake.checkExpiry()

        XCTAssertFalse(keepAwake.isOn)
    }

    /// Asking again is how a running hold gets more time: the new length counts
    /// from now, and the assertion it already has is kept rather than retaken.
    func testAskingAgainRestartsTheLengthFromNow() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn(for: .default)
        advance(3_600)
        try keepAwake.turnOn(for: .default)

        XCTAssertEqual(keepAwake.state, .until(clock.addingTimeInterval(7_200)))
        XCTAssertEqual(prevention.holds, 1)
        XCTAssertEqual(prevention.releases, 0)

        advance(3_600)
        keepAwake.checkExpiry()
        XCTAssertTrue(keepAwake.isOn, "an hour into the new two, not the end of the old")
    }

    /// Letting go to take the assertion again would leave a gap the idle sleep
    /// it is holding off could fall into.
    func testSwitchingBetweenKindsKeepsTheSameAssertion() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn()
        try keepAwake.turnOn(for: .default)
        try keepAwake.turnOn()

        XCTAssertEqual(prevention.holds, 1)
        XCTAssertEqual(prevention.releases, 0)
        XCTAssertEqual(states, [.indefinite, .until(clock.addingTimeInterval(7_200)), .indefinite])
    }

    /// Indefinitely means indefinitely: a timed hold switched over must not
    /// still end at the time it used to.
    func testGoingIndefiniteForgetsTheEnd() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn(for: .default)
        try keepAwake.turnOn()

        advance(3 * 3_600)
        keepAwake.checkExpiry()

        XCTAssertEqual(keepAwake.state, .indefinite)
    }

    /// The Indefinitely item is a checkbox for its own kind of hold. Ticking it
    /// during a timed one stretches that hold; it does not end it.
    func testTogglingDuringATimedHoldGoesIndefinite() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn(for: .default)
        try keepAwake.toggle()

        XCTAssertEqual(keepAwake.state, .indefinite)
        XCTAssertEqual(prevention.releases, 0)

        try keepAwake.toggle()
        XCTAssertFalse(keepAwake.isOn)
    }

    func testTurningOffEndsATimedHoldEarly() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn(for: .default)
        keepAwake.turnOff()

        XCTAssertFalse(keepAwake.isOn)
        XCTAssertEqual(prevention.releases, 1)

        // The end it no longer has passes without a second release.
        advance(7_200)
        keepAwake.checkExpiry()
        XCTAssertEqual(prevention.releases, 1)
        XCTAssertEqual(changes, [true, false])
    }

    func testARefusedTimedHoldLeavesTheSwitchOff() {
        prevention.refuse = true
        let keepAwake = makeSwitch()

        XCTAssertThrowsError(try keepAwake.turnOn(for: .default))
        XCTAssertEqual(keepAwake.state, .off)
        XCTAssertEqual(changes, [])
    }

    // MARK: - Letting the display sleep

    /// The switch as it always was, for everybody who never touches the new
    /// item.
    func testTheDisplayIsKeptOnUnlessAskedOtherwise() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn()

        XCTAssertFalse(keepAwake.letsDisplaySleep)
        XCTAssertEqual(prevention.displayRequests, [true])
    }

    func testLettingTheDisplaySleepHoldsOnlyTheMachine() throws {
        let keepAwake = makeSwitch(letsDisplaySleep: true)
        try keepAwake.turnOn()

        XCTAssertEqual(prevention.displayRequests, [false])
    }

    /// Ticked and unticked during a hold, the display's half moves and the
    /// machine's is never let go — and a timed hold keeps its end.
    func testChangingItDuringAHoldNeverLetsGo() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn(for: .default)
        let end = clock.addingTimeInterval(7_200)

        try keepAwake.setLetsDisplaySleep(true)
        try keepAwake.setLetsDisplaySleep(false)

        XCTAssertEqual(prevention.displayRequests, [true, false, true])
        XCTAssertEqual(prevention.releases, 0)
        XCTAssertEqual(states, [.until(end), .until(end), .until(end)],
                       "published each time, so the menu ticks")
    }

    /// While off it is only the setting for next time.
    func testChangingItWhileOffHoldsNothing() throws {
        let keepAwake = makeSwitch()
        try keepAwake.setLetsDisplaySleep(true)

        XCTAssertTrue(keepAwake.letsDisplaySleep)
        XCTAssertEqual(prevention.holds, 0)
        XCTAssertEqual(states, [.off], "published, so the menu ticks")

        try keepAwake.turnOn()
        XCTAssertEqual(prevention.displayRequests, [false])
    }

    /// Taking the display assertion back can be refused. The Mac is still kept
    /// awake then, and the item must not claim a lit screen it cannot hold.
    func testARefusedChangeLeavesEverythingAsItWas() throws {
        let keepAwake = makeSwitch(letsDisplaySleep: true)
        try keepAwake.turnOn()
        prevention.refuse = true

        XCTAssertThrowsError(try keepAwake.setLetsDisplaySleep(false))
        XCTAssertTrue(keepAwake.letsDisplaySleep)
        XCTAssertTrue(keepAwake.isOn)
        XCTAssertEqual(prevention.releases, 0)
        XCTAssertEqual(changes, [true], "nothing changed, so nothing is published")
    }

    func testSettingItToWhatItIsDoesNothing() throws {
        let keepAwake = makeSwitch()
        try keepAwake.turnOn()
        try keepAwake.setLetsDisplaySleep(false)

        XCTAssertEqual(prevention.holds, 1)
        XCTAssertEqual(changes, [true])
    }

    /// Cancel Awake ends the hold, not the preference: the next hold is held the
    /// same way.
    func testItOutlivesTurningOff() throws {
        let keepAwake = makeSwitch(letsDisplaySleep: true)
        try keepAwake.turnOn()
        keepAwake.turnOff()
        try keepAwake.turnOn(for: .default)

        XCTAssertTrue(keepAwake.letsDisplaySleep)
        XCTAssertEqual(prevention.displayRequests, [false, false])
    }
}

/// Power management saying yes, or saying no on request.
final class KeepAwakeRemoteWakeTests: XCTestCase {
    private let prevention = FakePrevention()
    private let hour = KeepAwakeDuration(minutes: 60)
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func keepAwake() -> KeepAwake {
        KeepAwake(prevention: prevention, now: { self.start })
    }

    func testHoldsADarkWakeWithTheScreenOffThenRestoresTheChoice() throws {
        let subject = keepAwake()
        try subject.turnOnAfterRemoteWake()
        XCTAssertEqual(subject.state, .indefinite)
        XCTAssertTrue(prevention.blocksSystemSleep)
        XCTAssertEqual(prevention.displayRequests, [false])
        XCTAssertTrue(subject.letsDisplaySleep)

        subject.turnOff()
        XCTAssertFalse(subject.letsDisplaySleep)
        XCTAssertFalse(subject.blocksSystemSleep)
    }

    func testMagicPacketReplacesAnExistingTimerWithIndefinitely() throws {
        var now = Date()
        let subject = KeepAwake(prevention: prevention, now: { now })
        try subject.turnOn(for: hour)
        try subject.turnOnAfterRemoteWake()
        now = now.addingTimeInterval(hour.seconds + 1)
        subject.checkExpiry()
        XCTAssertEqual(subject.state, .indefinite)
        XCTAssertTrue(subject.blocksSystemSleep)
        XCTAssertEqual(prevention.releases, 0)
    }

    func testAnIndefiniteHoldStaysIndefiniteAndKeepsItsDisplay() throws {
        let subject = keepAwake()
        try subject.turnOn()
        try subject.turnOnAfterRemoteWake()
        XCTAssertEqual(subject.state, .indefinite)
        XCTAssertEqual(prevention.displayRequests.last, true)

        subject.systemWillSleep()
        XCTAssertTrue(subject.isOn)
        XCTAssertFalse(prevention.blocksSystemSleep)
    }

    func testSleepingByHandEndsARemoteWakeHold() throws {
        let subject = keepAwake()
        try subject.turnOnAfterRemoteWake()
        subject.systemWillSleep()
        XCTAssertEqual(subject.state, .off)
    }
}

private final class FakePrevention: SleepPreventing {
    var holds = 0
    var releases = 0
    var lastReason: String?
    /// What each granted call asked of the display, in order.
    var displayRequests: [Bool] = []
    var refuse = false

    /// Whether the last granted call asked to hold a DarkWake.
    var blocksSystemSleep = false

    func prevent(reason: String, keepsDisplayOn: Bool, blocksSystemSleep: Bool) throws {
        lastReason = reason
        if refuse { throw KeepAwakeError.refused(IOReturn(-536870212)) }
        holds += 1
        self.blocksSystemSleep = blocksSystemSleep
        displayRequests.append(keepsDisplayOn)
    }

    func allow() {
        releases += 1
    }
}
