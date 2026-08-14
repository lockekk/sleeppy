import XCTest
@testable import SleeppyCore

/// The login item is the one setting that has to survive a reboot, and the one
/// whose failures are silent. These pin down what the checkbox does in each of
/// the four states `SMAppService` can report, none of which can be reached from
/// a test that drives the real thing.
final class LoginItemPolicyTests: XCTestCase {

    // MARK: - Opening the window

    func testDisplayFollowsTheSystem() {
        XCTAssertTrue(LoginItemPolicy.onDisplay(.on).isChecked)
        XCTAssertFalse(LoginItemPolicy.onDisplay(.off).isChecked)
        XCTAssertFalse(LoginItemPolicy.onDisplay(.unavailable).isChecked)
    }

    /// Registered but unapproved reads as ticked. The user asked for it and
    /// macOS has it; the only thing missing is their say-so in System Settings.
    func testDisplayShowsAwaitingApprovalAsOn() {
        XCTAssertTrue(LoginItemPolicy.onDisplay(.needsApproval).isChecked)
    }

    /// Opening a window is not an occasion to complain about a setting nobody
    /// touched.
    func testDisplayNeverRaisesAnything() {
        for state in [LoginItemState.on, .off, .needsApproval, .unavailable] {
            XCTAssertNil(LoginItemPolicy.onDisplay(state).alertTitle, "\(state)")
        }
    }

    // MARK: - The silent failure

    /// The bug this was written for. `register()` returns without throwing, the
    /// status stays `requiresApproval`, and the old code — which asked only
    /// "is it enabled" — put the box straight back to off. The user ticks it,
    /// it unticks itself, and nothing is said.
    func testTickingWhenApprovalIsNeededStaysTickedAndExplains() {
        let result = LoginItemPolicy.afterToggle(wanted: true, state: .needsApproval)

        XCTAssertTrue(result.isChecked)
        XCTAssertNotNil(result.alertTitle)
        XCTAssertTrue(result.offersSettings, "there is a pane to send them to")
        XCTAssertEqual(result.alertBody?.contains("System Settings"), true)
    }

    // MARK: - Ordinary success

    func testTickingSuccessfullySaysNothing() {
        let result = LoginItemPolicy.afterToggle(wanted: true, state: .on)
        XCTAssertTrue(result.isChecked)
        XCTAssertNil(result.alertTitle)
    }

    func testUntickingSuccessfullySaysNothing() {
        let result = LoginItemPolicy.afterToggle(wanted: false, state: .off)
        XCTAssertFalse(result.isChecked)
        XCTAssertNil(result.alertTitle)
    }

    // MARK: - Failure

    /// The system's own wording and nothing else. The old text asserted "an
    /// unsigned build, or somewhere other than the Applications folder", which
    /// is false for every App Store install and sends people looking for a
    /// problem they do not have.
    func testAFailureRepeatsTheSystemAndInventsNoCause() {
        let result = LoginItemPolicy.afterToggle(
            wanted: true, state: .off, failure: "Operation not permitted")

        XCTAssertEqual(result.alertBody, "Operation not permitted")
        XCTAssertFalse(result.isChecked, "the box goes where the system is")
        XCTAssertFalse(result.offersSettings, "no pane fixes an unknown refusal")
        XCTAssertEqual(result.alertBody?.contains("unsigned"), false)
        XCTAssertEqual(result.alertBody?.contains("Applications"), false)
    }

    func testNoLoginItemAtAllIsSaidPlainly() {
        let result = LoginItemPolicy.afterToggle(wanted: true, state: .unavailable)

        XCTAssertFalse(result.isChecked)
        XCTAssertNotNil(result.alertTitle)
        XCTAssertFalse(result.offersSettings)
    }

    /// Turning it off and finding it still on: report the truth, say nothing.
    /// The system is the record of this setting, not the click that just
    /// happened.
    func testAnUnexpectedStateShowsTheSystemWithoutCommentary() {
        let result = LoginItemPolicy.afterToggle(wanted: false, state: .on)

        XCTAssertTrue(result.isChecked)
        XCTAssertNil(result.alertTitle)
    }
}
