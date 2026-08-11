import XCTest
@testable import SleepyCore

/// No real sleeper is constructed and run here: `PowerManagementSleeper` and
/// `PMSetSleeper` would sleep the machine and `AppleScriptSleeper` would raise
/// a consent dialog, none of which belongs in a test suite. What is tested is
/// the part that decides *whether* each gets used.
final class SleepMethodTests: XCTestCase {
    func testAutoIsTheDefault() {
        XCTAssertEqual(SleepMethod.default, .auto)
        XCTAssertEqual(SleepMethod(rawValue: "auto"), .auto)
        XCTAssertEqual(SleepMethod(rawValue: "iokit"), .powerManagement)
        XCTAssertEqual(SleepMethod(rawValue: "pmset"), .pmset)
        XCTAssertEqual(SleepMethod(rawValue: "applescript"), .appleScript)
    }

    /// Each route has to stay addressable by name, since testing one against a
    /// real Mac means forcing it and nothing else.
    func testEveryRouteHasADistinctName() {
        let names = SleepMethod.allCases.map(\.rawValue)
        XCTAssertEqual(Set(names).count, names.count, "\(names)")
        XCTAssertEqual(SleepMethod.allCases.count, 4)
    }

    // MARK: - Fallback

    func testFallbackIsNotUsedWhenThePrimarySucceeds() {
        let primary = RecordingSleeper()
        let fallback = RecordingSleeper()
        let sleeper = FallbackSleeper(primary: primary, fallback: fallback)

        var results: [Result<Void, Error>] = []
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

        var results: [Result<Void, Error>] = []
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

        var results: [Result<Void, Error>] = []
        sleeper.sleepNow { results.append($0) }

        XCTAssertEqual(iokit.callCount, 1)
        XCTAssertEqual(pmset.callCount, 1)
        XCTAssertEqual(appleScript.callCount, 1)
        XCTAssertEqual(results.count, 1)
        XCTAssertNoThrow(try results[0].get())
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
    var result: Result<Void, Error> = .success(())

    func sleepNow(completion: @escaping (Result<Void, Error>) -> Void) {
        callCount += 1
        completion(result)
    }
}
