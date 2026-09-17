import XCTest
@testable import SleeppyCore

/// Drives the switch against a fake assertion holder, so the machine running
/// the tests is never actually kept awake by one of them.
final class KeepAwakeTests: XCTestCase {
    private var prevention: FakePrevention!
    private var changes: [Bool] = []

    override func setUp() {
        super.setUp()
        prevention = FakePrevention()
        changes = []
    }

    private func makeSwitch() -> KeepAwake {
        let keepAwake = KeepAwake(prevention: prevention)
        keepAwake.onChange = { [unowned self] on in self.changes.append(on) }
        return keepAwake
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
}

/// Power management saying yes, or saying no on request.
private final class FakePrevention: SleepPreventing {
    var holds = 0
    var releases = 0
    var lastReason: String?
    var refuse = false

    func prevent(reason: String) throws {
        lastReason = reason
        if refuse { throw KeepAwakeError.refused(IOReturn(-536870212)) }
        holds += 1
    }

    func allow() {
        releases += 1
    }
}
