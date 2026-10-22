import XCTest
@testable import SleeppyCore

/// The two string rules the monitor turns on. The readers themselves talk to
/// `utmpx` and IOKit, which cannot be faked out from here — what is pinned down
/// instead is how their answers are classified, the same way `WakeReasonTests`
/// pins down the wake strings without needing a machine to sleep.
final class RemoteSessionMonitorTests: XCTestCase {
    private typealias Monitor = SystemRemoteSessionMonitor

    // MARK: - Which logins count as remote

    func testALoginWithAHostIsRemote() {
        XCTAssertTrue(Monitor.isRemote(host: "100.101.102.103"))
        XCTAssertTrue(Monitor.isRemote(host: "laptop.local"))
        XCTAssertTrue(Monitor.isRemote(host: "2001:db8::1"))
    }

    /// The console and local ttys record no host at all — that absence is the
    /// only thing separating them from an SSH session.
    func testALoginWithNoHostIsLocal() {
        XCTAssertFalse(Monitor.isRemote(host: ""))
        XCTAssertFalse(Monitor.isRemote(host: "   "))
    }

    /// `:0` is a display, not a place on the network.
    func testADisplayNameIsLocal() {
        XCTAssertFalse(Monitor.isRemote(host: ":0"))
        XCTAssertFalse(Monitor.isRemote(host: ":0.0"))
    }

    func testSurroundingWhitespaceIsIgnored() {
        XCTAssertTrue(Monitor.isRemote(host: "  10.0.0.4  "))
    }

    // MARK: - The power assertion

    /// The exact string macOS uses, as read from `pmset -g assertions` on a Mac
    /// with an SSH session open.
    func testRecognisesTheTTYAssertion() {
        XCTAssertTrue(Monitor.namesRemoteLogin("com.apple.powermanagement.ttyassertion"))
    }

    func testMatchesRegardlessOfCase() {
        XCTAssertTrue(Monitor.namesRemoteLogin("COM.APPLE.POWERMANAGEMENT.TTYAssertion"))
    }

    /// Every other assertion is somebody else's business. Matching them would
    /// mean refusing to sleep whenever a download or a backup was running.
    func testIgnoresUnrelatedAssertions() {
        XCTAssertFalse(Monitor.namesRemoteLogin("caffeinate command-line tool"))
        XCTAssertFalse(Monitor.namesRemoteLogin("com.apple.powermanagement.externalmediamounted"))
        XCTAssertFalse(Monitor.namesRemoteLogin(""))
    }
}
