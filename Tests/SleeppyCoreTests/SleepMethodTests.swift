import XCTest
@testable import SleeppyCore

/// No real sleeper is constructed and run here: `PowerManagementSleeper` and
/// `PMSetSleeper` would sleep the machine and `AppleScriptSleeper` would raise
/// a consent dialog, none of which belongs in a test suite. What is tested is
/// the part that decides *whether* each gets used.
final class SleepMethodTests: XCTestCase {
    func testAutoIsTheDefault() {
        XCTAssertEqual(SleepMethod.default, .auto)
        XCTAssertEqual(SleepMethod(rawValue: "auto"), .auto)
        XCTAssertEqual(SleepMethod(rawValue: "iokit"), .powerManagement)
        #if !SLEEPPY_STORE
        XCTAssertEqual(SleepMethod(rawValue: "pmset"), .pmset)
        XCTAssertEqual(SleepMethod(rawValue: "applescript"), .appleScript)
        #endif
    }

    /// Each route has to stay addressable by name, since testing one against a
    /// real Mac means forcing it and nothing else.
    func testEveryRouteHasADistinctName() {
        let names = SleepMethod.allCases.map(\.rawValue)
        XCTAssertEqual(Set(names).count, names.count, "\(names)")
        #if SLEEPPY_STORE
        XCTAssertEqual(SleepMethod.allCases.count, 2)
        #else
        XCTAssertEqual(SleepMethod.allCases.count, 4)
        #endif
    }

    // MARK: - The store shape

    /// A store build has one route, and `auto` is it. The two rungs below were
    /// unreachable under the sandbox, so `auto` there is not a chain that never
    /// falls through — it is a single sleeper, with nothing compiled in behind
    /// it. docs/SHIPPING.md §3.4 and §3.5.
    func testAutoIsASingleRouteInAStoreBuild() {
        let sleeper = SleepMethod.auto.makeSleeper()
        #if SLEEPPY_STORE
        XCTAssertTrue(sleeper is PowerManagementSleeper, "\(type(of: sleeper))")
        XCTAssertFalse(sleeper is FallbackSleeper)
        #else
        XCTAssertTrue(sleeper is FallbackSleeper, "\(type(of: sleeper))")
        #endif
    }

    /// A history written by a direct build has to stay readable by a store one,
    /// which is why `SleepRoute` keeps every case in both shapes even where the
    /// route that produced it no longer exists.
    func testEveryRouteStillDecodesInBothShapes() {
        XCTAssertEqual(SleepRoute(rawValue: "iokit"), .powerManagement)
        XCTAssertEqual(SleepRoute(rawValue: "pmset"), .pmset)
        XCTAssertEqual(SleepRoute(rawValue: "applescript"), .appleScript)
    }

    /// `defaults write sleepMethod pmset` left behind by a direct build must not
    /// leave a store build with no route at all. Unknown wording falls back to
    /// the default, which is the one route it has.
    func testAnUnknownStoredMethodFallsBackToAuto() {
        XCTAssertEqual(SleepMethod(rawValue: "nonsense") ?? .default, .auto)
    }

    // MARK: - Fallback

    #if !SLEEPPY_STORE

    func testFallbackIsNotUsedWhenThePrimarySucceeds() {
        let primary = RecordingSleeper()
        let fallback = RecordingSleeper()
        let sleeper = FallbackSleeper(primary: primary, fallback: fallback)

        var results: [Result<SleepRoute, Error>] = []
        sleeper.sleepNow { results.append($0) }

        XCTAssertEqual(primary.callCount, 1)
        XCTAssertEqual(fallback.callCount, 0, "a working pmset must never raise a consent prompt")
        XCTAssertEqual(results.count, 1)
        XCTAssertNoThrow(try results[0].get())
    }

    /// The sandboxed case: `pmset` is unreachable, so the Apple event route
    /// picks it up and the sleep still happens.
    func testFallbackTakesOverWhenThePrimaryFails() {
        let primary = RecordingSleeper()
        primary.result = .failure(SleepError.commandFailed(status: 1, message: "not permitted"))
        let fallback = RecordingSleeper()
        let sleeper = FallbackSleeper(primary: primary, fallback: fallback)

        var results: [Result<SleepRoute, Error>] = []
        sleeper.sleepNow { results.append($0) }

        XCTAssertEqual(fallback.callCount, 1)
        XCTAssertEqual(results.count, 1)
        XCTAssertNoThrow(try results[0].get())
    }

    /// When both fail it is the second error that reaches the user, because it
    /// is the one with something they can do about it.
    func testBothFailingReportsTheFallbacksError() {
        let primary = RecordingSleeper()
        primary.result = .failure(SleepError.commandFailed(status: 1, message: "unreachable"))
        let fallback = RecordingSleeper()
        fallback.result = .failure(SleepError.appleEventFailed(code: -1743, message: "not authorised"))
        let sleeper = FallbackSleeper(primary: primary, fallback: fallback)

        var reported: Error?
        sleeper.sleepNow { if case let .failure(error) = $0 { reported = error } }

        guard case let .appleEventFailed(code, _)? = reported as? SleepError else {
            return XCTFail("expected the Apple event failure, got \(String(describing: reported))")
        }
        XCTAssertEqual(code, -1743)
    }

    /// What `auto` is built from: three rungs, and the two that cost something
    /// are untouched as long as the first works.
    func testNestingChainsThreeRoutesAndStopsAtTheFirstThatWorks() {
        let iokit = RecordingSleeper()
        let pmset = RecordingSleeper()
        let appleScript = RecordingSleeper()
        let sleeper = FallbackSleeper(
            primary: iokit,
            fallback: FallbackSleeper(primary: pmset, fallback: appleScript)
        )

        sleeper.sleepNow { _ in }

        XCTAssertEqual(iokit.callCount, 1)
        XCTAssertEqual(pmset.callCount, 0, "a working IOKit route must never spawn pmset")
        XCTAssertEqual(appleScript.callCount, 0, "and must never raise a consent prompt")
    }

    func testTheChainFallsThroughOneRungAtATime() {
        let iokit = RecordingSleeper()
        iokit.result = .failure(SleepError.powerManagementFailed(code: kIOReturnNotPrivileged))
        let pmset = RecordingSleeper()
        pmset.result = .failure(SleepError.commandFailed(status: 1, message: "unreachable"))
        let appleScript = RecordingSleeper()
        let sleeper = FallbackSleeper(
            primary: iokit,
            fallback: FallbackSleeper(primary: pmset, fallback: appleScript)
        )

        var results: [Result<SleepRoute, Error>] = []
        sleeper.sleepNow { results.append($0) }

        XCTAssertEqual(iokit.callCount, 1)
        XCTAssertEqual(pmset.callCount, 1)
        XCTAssertEqual(appleScript.callCount, 1)
        XCTAssertEqual(results.count, 1)
        XCTAssertNoThrow(try results[0].get())
    }

    /// A chain reports the rung that worked, not the one wrapping it. Without
    /// this the history of an `auto` build would be unable to tell the sandbox
    /// result apart from a silent fall through to pmset.
    func testTheChainReportsTheRouteOfTheRungThatSucceeded() {
        let iokit = RecordingSleeper()
        iokit.result = .failure(SleepError.powerManagementFailed(code: kIOReturnNotPrivileged))
        let pmset = RecordingSleeper()
        pmset.result = .success(.pmset)
        let appleScript = RecordingSleeper()
        appleScript.result = .success(.appleScript)
        let sleeper = FallbackSleeper(
            primary: iokit,
            fallback: FallbackSleeper(primary: pmset, fallback: appleScript)
        )

        var route: SleepRoute?
        sleeper.sleepNow { if case let .success(value) = $0 { route = value } }

        XCTAssertEqual(route, .pmset)
        XCTAssertEqual(appleScript.callCount, 0)
    }

    /// Real sleepers each report their own route, so the names in a history row
    /// mean what the preference of the same name means.
    func testRouteNamesMatchTheMethodNamesTheyCorrespondTo() {
        XCTAssertEqual(SleepRoute.powerManagement.rawValue, SleepMethod.powerManagement.rawValue)
        XCTAssertEqual(SleepRoute.pmset.rawValue, SleepMethod.pmset.rawValue)
        XCTAssertEqual(SleepRoute.appleScript.rawValue, SleepMethod.appleScript.rawValue)
    }

    func testEachMethodIsCalledExactlyOnce() {
        let primary = RecordingSleeper()
        primary.result = .failure(SleepError.commandFailed(status: 1, message: ""))
        let fallback = RecordingSleeper()
        let sleeper = FallbackSleeper(primary: primary, fallback: fallback)

        sleeper.sleepNow { _ in }

        XCTAssertEqual(primary.callCount, 1)
        XCTAssertEqual(fallback.callCount, 1)
    }

    // MARK: - Messages

    /// A revoked Automation permission is the one failure a user can fix, so it
    /// has to say where the setting is rather than quoting AppleScript at them.
    func testTheNotPermittedErrorPointsAtTheSetting() {
        let message = SleepError.appleEventFailed(code: -1743, message: "Not authorised.")
            .errorDescription ?? ""
        XCTAssertTrue(message.contains("Automation"), message)
        XCTAssertTrue(message.contains("Privacy"), message)
    }

    func testOtherAppleEventErrorsQuoteWhatHappened() {
        let message = SleepError.appleEventFailed(code: -600, message: "Application isn’t running.")
            .errorDescription ?? ""
        XCTAssertTrue(message.contains("isn’t running"), message)
    }

    func testAnAppleEventErrorWithNoMessageStillSaysSomething() {
        let message = SleepError.appleEventFailed(code: -42, message: "   ")
            .errorDescription ?? ""
        XCTAssertTrue(message.contains("-42"), message)
    }

    #endif

    /// The kernel wants root or the console user. Saying so beats printing a
    /// bare IOReturn at somebody who has fast-user-switched away.
    func testTheNotPrivilegedErrorSaysWhatTheKernelWanted() {
        let message = SleepError.powerManagementFailed(code: kIOReturnNotPrivileged)
            .errorDescription ?? ""
        XCTAssertTrue(message.contains("console user"), message)
    }

    func testOtherPowerManagementErrorsQuoteTheCode() {
        let message = SleepError.powerManagementFailed(code: kIOReturnNoDevice)
            .errorDescription ?? ""
        XCTAssertTrue(message.contains(String(format: "%08x", UInt32(bitPattern: kIOReturnNoDevice))),
                      message)
    }
}

// MARK: - Fakes

private final class RecordingSleeper: SystemSleeping {
    private(set) var callCount = 0
    var result: Result<SleepRoute, Error> = .success(.powerManagement)

    func sleepNow(completion: @escaping (Result<SleepRoute, Error>) -> Void) {
        callCount += 1
        completion(result)
    }
}
