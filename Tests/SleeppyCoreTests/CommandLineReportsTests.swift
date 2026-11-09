import XCTest
@testable import SleeppyCore

/// The reports take their readings as values, so the verdict a live machine
/// would produce can be checked without putting the machine into that state.
final class CommandLineReportsTests: XCTestCase {
    private func report(
        remoteSessions: [RemoteSession] = [],
        protectRemoteSessions: Bool = true,
        wakeReason: WakeReason = .hid,
        secondsSinceInput: TimeInterval = 42,
        sleepAssertions: [SleepAssertion] = []
    ) -> ProbeReport {
        ProbeReport(
            wakeReason: wakeReason,
            secondsSinceInput: secondsSinceInput,
            remoteSessions: remoteSessions,
            protectRemoteSessions: protectRemoteSessions,
            method: .auto,
            countdown: 5,
            quiet: 2,
            sleepAssertions: sleepAssertions
        )
    }

    /// Both read verbatim off a live Mac.
    private static let backup = SleepAssertion(
        type: "PreventUserIdleSystemSleep",
        name: "Time Machine backup in progress",
        owner: "backupd")
    private static let displayOn = SleepAssertion(
        type: "PreventUserIdleSystemSleep",
        name: "Powerd - Prevent sleep while display is on",
        owner: "powerd")

    private func json(_ text: String) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: Data(text.utf8))
        return try XCTUnwrap(object as? [String: Any])
    }

    // MARK: - The verdict

    func testNobodyRemoteMeansItWouldSleep() {
        XCTAssertEqual(report().verdict, .wouldSleep)
    }

    // MARK: - What the machine is busy with

    /// Bookkeeping alone is not work, and the count is still shown — reporting
    /// a bare "no" on a Mac holding two assertions would be a lie of the kind
    /// that costs an hour next time somebody reads this output.
    func testDisplayBookkeepingAloneIsNotBusy() {
        let text = report(sleepAssertions: [Self.displayOn]).text
        XCTAssertTrue(text.contains("machine busy:     no (1 ignored as bookkeeping)"), text)
    }

    func testABackupNamesItselfAndSaysWhatItStops() {
        let text = report(sleepAssertions: [Self.backup, Self.displayOn]).text
        XCTAssertTrue(text.contains("backupd: Time Machine backup in progress"), text)
        XCTAssertTrue(text.contains("no automatic sleep"), text)
        XCTAssertTrue(text.contains("1 ignored as bookkeeping"), text)
    }

    /// A busy machine does not change what a *click* does. The verdict is about
    /// the manual path, where the user has said what they want.
    func testBusyDoesNotChangeTheClickVerdict() {
        XCTAssertEqual(report(sleepAssertions: [Self.backup]).verdict, .wouldSleep)
    }

    func testJSONSeparatesWorkFromBookkeeping() throws {
        let payload = try json(report(sleepAssertions: [Self.backup, Self.displayOn]).json)
        XCTAssertEqual(payload["machineIsBusy"] as? Bool, true)
        let held = try XCTUnwrap(payload["sleepAssertions"] as? [[String: Any]])
        XCTAssertEqual(held.count, 2)
        XCTAssertEqual(held.filter { $0["countsAsWork"] as? Bool == true }.count, 1)
    }

    func testARemoteSessionRefuses() {
        let session = RemoteSession(host: "192.168.1.44")
        XCTAssertEqual(report(remoteSessions: [session]).verdict,
                       .refusedRemoteSessions([session]))
    }

    /// Turning the preference off is the user saying they know. The CLI does not
    /// second-guess that any more than the status item does.
    func testProtectionOffMeansItWouldSleepAnyway() {
        let subject = report(remoteSessions: [RemoteSession(host: "elsewhere")],
                            protectRemoteSessions: false)
        XCTAssertEqual(subject.verdict, .wouldSleep)
    }

    // MARK: - Wording

    func testRefusalNamesTheHostAndTheWayPast() {
        let text = report(remoteSessions: [RemoteSession(host: "192.168.1.44")]).text
        XCTAssertTrue(text.contains("192.168.1.44"), text)
        XCTAssertTrue(text.contains("--yes"), text)
        XCTAssertTrue(text.contains("NO"), text)
    }

    /// The power-assertion fallback knows a session exists without knowing
    /// where from. An empty host must not be dressed up as one.
    func testUnreadableOriginIsSaidPlainly() {
        let text = report(remoteSessions: [RemoteSession(host: "")]).text
        XCTAssertTrue(text.contains("origin unreadable"), text)
    }

    func testWouldSleepSaysSo() {
        XCTAssertTrue(report().text.contains("would sleep now:  YES"))
    }

    // MARK: - JSON

    func testProbeJSONCarriesTheVerdictAndTheReadings() throws {
        let payload = try json(report(wakeReason: .network, secondsSinceInput: 12.5).json)
        XCTAssertEqual(payload["wakeReason"] as? String, "network")
        XCTAssertEqual(payload["mayBeAccidental"] as? Bool, false)
        XCTAssertEqual(payload["wouldSleepNow"] as? Bool, true)
        XCTAssertEqual(payload["secondsSinceInput"] as? Double, 12.5)
        XCTAssertEqual(payload["sleepMethod"] as? String, "auto")
    }

    func testProbeJSONNamesRemoteHosts() throws {
        let payload = try json(report(remoteSessions: [RemoteSession(host: "hostA")]).json)
        XCTAssertEqual(payload["wouldSleepNow"] as? Bool, false)
        let sessions = try XCTUnwrap(payload["remoteSessions"] as? [[String: String]])
        XCTAssertEqual(sessions, [["host": "hostA"]])
    }

    /// An unreadable idle time is null, not absent and not a huge number: a
    /// consumer should not have to tell "no reading" from "key I forgot".
    func testUnreadableIdleTimeIsNull() throws {
        let payload = try json(report(secondsSinceInput: .infinity).json)
        XCTAssertTrue(payload["secondsSinceInput"] is NSNull)
    }

    /// A host with a quote in it would break hand-rolled JSON. It does not
    /// break this, which is the reason the encoding is not hand-rolled.
    func testAwkwardHostIsEscaped() throws {
        let payload = try json(report(remoteSessions: [RemoteSession(host: #"a"b\c"#)]).json)
        let sessions = try XCTUnwrap(payload["remoteSessions"] as? [[String: String]])
        XCTAssertEqual(sessions, [["host": #"a"b\c"#]])
    }

    // MARK: - Dry runs

    func testDryRunExitCodes() {
        XCTAssertEqual(dryRun(.wouldSleep).exitCode, 0)
        XCTAssertEqual(dryRun(.timedOut).exitCode, 4)
        XCTAssertEqual(dryRun(.refusedRemoteSessions).exitCode, 3)
    }

    func testDryRunSaysNothingWasSlept() {
        XCTAssertTrue(dryRun(.wouldSleep).text.contains("nothing was slept"))
    }

    func testTimedOutDryRunBlamesTheMouse() {
        XCTAssertTrue(dryRun(.timedOut).text.contains("never held still"))
    }

    /// A timeout that fired before the countdown finished is not the mouse's
    /// fault, and saying it was would send someone hunting a still hand.
    func testTimeoutDuringTheCountdownDoesNotBlameTheMouse() {
        let report = dryRun(.timedOut, reachedSettling: false)
        XCTAssertFalse(report.text.contains("never held still"), report.text)
        XCTAssertTrue(report.text.contains("countdown"), report.text)
    }

    func testDryRunJSONMarksItselfAsARehearsal() throws {
        let payload = try json(dryRun(.wouldSleep).json)
        XCTAssertEqual(payload["dryRun"] as? Bool, true)
        XCTAssertEqual(payload["outcome"] as? String, "wouldSleep")
        XCTAssertEqual(payload["mouseRestarts"] as? Int, 3)
    }

    func testDryRunStoppedByARemoteLoginSaysSo() throws {
        let report = dryRun(.refusedRemoteSessions)
        XCTAssertTrue(report.text.contains("logged in remotely"), report.text)
        XCTAssertEqual(try json(report.json)["outcome"] as? String, "refusedRemoteSessions")
    }

    private func dryRun(
        _ outcome: DryRunReport.Outcome,
        reachedSettling: Bool = true
    ) -> DryRunReport {
        DryRunReport(outcome: outcome, total: 8.4, settling: 3.4, restarts: 3,
                     reachedSettling: reachedSettling, countdown: 5, quiet: 2)
    }

    // MARK: - Status

    func testStatusPointsAtTheDryRunWhenNothingIsRunning() {
        XCTAssertTrue(status(isRunning: false).text.contains("--dry-run"))
        XCTAssertFalse(status(isRunning: true).text.contains("--dry-run"))
    }

    func testStatusJSONReportsAnUnbundledBuildAsNull() throws {
        let payload = try json(status(isRunning: true, version: nil).json)
        XCTAssertTrue(payload["version"] is NSNull)
        XCTAssertEqual(payload["running"] as? Bool, true)
    }

    private func status(isRunning: Bool, version: String? = "1.1.0") -> StatusReport {
        StatusReport(isRunning: isRunning, countdown: 5, quiet: 2, method: .auto,
                     protectRemoteSessions: true, autoSleepAfterWake: true,
                     wakeCooldown: 60, version: version)
    }
}
