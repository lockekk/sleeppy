import XCTest
@testable import SleeppyCore

/// The click is the whole interface, so what each one means is worth writing
/// down twice: once in `ClickPolicy` and once here. Nothing in this file needs
/// a status item, and nothing in it synthesises a click.
final class ClickPolicyTests: XCTestCase {
    private func action(
        _ phase: SleepPhase,
        _ clickCount: Int,
        doubleClick: Bool = false,
        keepingAwake: Bool = false
    ) -> ClickAction {
        ClickPolicy.action(phase: phase, clickCount: clickCount,
                           requiresDoubleClick: doubleClick, keepingAwake: keepingAwake)
    }

    // MARK: - Off, which is the default

    func testASingleClickRunsTheWholeSequence() {
        XCTAssertEqual(action(.idle, 1), .arm)
        XCTAssertEqual(action(.counting(remaining: 3), 1), .pause)
        XCTAssertEqual(action(.settling(quietRemaining: 1), 1), .pause)
        XCTAssertEqual(action(.paused(remaining: 3), 1), .resume)
    }

    /// Only the first click of a gesture counts. A double click used to arm and
    /// then immediately pause, which looked like the app starting a sleep and
    /// silently changing its mind.
    func testTheSecondClickOfADoubleClickDoesNothing() {
        XCTAssertEqual(action(.idle, 2), .ignore)
        XCTAssertEqual(action(.paused(remaining: 3), 2), .ignore)
        XCTAssertEqual(action(.counting(remaining: 3), 2), .ignore)
        XCTAssertEqual(action(.idle, 3), .ignore)
    }

    // MARK: - On

    func testStartingTakesTwoClicks() {
        XCTAssertEqual(action(.idle, 1, doubleClick: true), .ignore)
        XCTAssertEqual(action(.idle, 2, doubleClick: true), .arm)
    }

    /// Continuing a held sequence is starting the sleep again, so it asks for
    /// the same gesture.
    func testContinuingAfterAPauseTakesTwoClicksAsWell() {
        XCTAssertEqual(action(.paused(remaining: 3), 1, doubleClick: true), .ignore)
        XCTAssertEqual(action(.paused(remaining: 3), 2, doubleClick: true), .resume)
        // A pause taken after the countdown holds zero seconds, and resuming it
        // goes straight back to waiting on the mouse. Same gesture.
        XCTAssertEqual(action(.paused(remaining: 0), 2, doubleClick: true), .resume)
    }

    /// The asymmetry is the point of the setting: it guards the sleep, never
    /// the escape from one.
    func testPausingIsAlwaysOneClick() {
        XCTAssertEqual(action(.counting(remaining: 3), 1, doubleClick: true), .pause)
        XCTAssertEqual(action(.settling(quietRemaining: 1), 1, doubleClick: true), .pause)
    }

    /// A double click on a sequence already counting pauses on the first click
    /// and resumes on the second — the second lands in `.paused` — so it goes
    /// on counting. The gesture means "sleep", and it is already sleeping.
    func testADoubleClickWhileCountingLeavesTheSequenceRunning() {
        XCTAssertEqual(action(.counting(remaining: 3), 1, doubleClick: true), .pause)
        XCTAssertEqual(action(.paused(remaining: 3), 2, doubleClick: true), .resume)
    }

    /// A third click has no meaning either way: with the setting on the sleep
    /// is already armed by then, and with it off it is already paused.
    func testATripleClickAddsNothing() {
        XCTAssertEqual(action(.counting(remaining: 3), 3, doubleClick: true), .ignore)
        XCTAssertEqual(action(.counting(remaining: 3), 3), .ignore)
    }

    // MARK: - Keep Awake

    /// A click on the cup lets go of Keep Awake and stops there. Sleeping is
    /// the next click's job, on the moon.
    func testAClickOnTheCupCancelsKeepAwakeAndNothingMore() {
        XCTAssertEqual(action(.idle, 1, keepingAwake: true), .cancelKeepAwake)
        XCTAssertEqual(action(.idle, 1), .arm)
    }

    /// A double click on the cup must not cancel and then sleep: the second
    /// click reaches the moon as a count of 2, which starts nothing.
    func testADoubleClickOnTheCupDoesNotGoOnToSleep() {
        XCTAssertEqual(action(.idle, 1, keepingAwake: true), .cancelKeepAwake)
        XCTAssertEqual(action(.idle, 2), .ignore)
    }

    /// With the setting on, cancelling takes the double click a sleep does,
    /// and the sleep after it takes another.
    func testWithTheSettingOnCancellingTakesTheSameDoubleClick() {
        XCTAssertEqual(action(.idle, 1, doubleClick: true, keepingAwake: true), .ignore)
        XCTAssertEqual(action(.idle, 2, doubleClick: true, keepingAwake: true), .cancelKeepAwake)
        XCTAssertEqual(action(.idle, 3, doubleClick: true), .ignore)
    }

    /// Only an idle item reads differently over the cup. A sequence already
    /// under way, as one the command line starts can be, pauses as ever.
    func testASequenceUnderWayIgnoresKeepAwake() {
        XCTAssertEqual(action(.counting(remaining: 3), 1, keepingAwake: true), .pause)
        XCTAssertEqual(action(.paused(remaining: 3), 1, keepingAwake: true), .resume)
    }

    // MARK: - Both

    /// The request is with the system by then; there is nothing left to click.
    func testNothingReachesASleepAlreadyRequested() {
        for count in 1...3 {
            XCTAssertEqual(action(.sleeping, count), .ignore)
            XCTAssertEqual(action(.sleeping, count, doubleClick: true), .ignore)
        }
    }
}
