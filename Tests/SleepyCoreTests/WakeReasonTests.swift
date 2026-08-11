import XCTest
@testable import SleepyCore

/// The strings come from `ioreg -n IOPMrootDomain`, are undocumented, and vary
/// by Mac and by macOS version. These are the wordings seen in the wild; the
/// point of the tests is that the *policy* holds for each of them, and that
/// anything unfamiliar lands in `.unknown` rather than being mistaken for a
/// deliberate wake and ignored.
final class WakeReasonTests: XCTestCase {
    func testHIDActivityIsTheAccidentalCase() {
        XCTAssertEqual(WakeReason.classify(wakeType: "HID Activity", wakeReason: ""), .hid)
        XCTAssertEqual(WakeReason.classify(wakeType: "HID Activity", wakeReason: "XHC1"), .hid)
        XCTAssertTrue(WakeReason.hid.mayBeAccidental)
    }

    /// Opening the lid is HID activity too, but nobody does it by accident, so
    /// the reason has to outrank the type.
    func testLidAndPowerButtonAreDeliberateEvenWhenTypedAsHID() {
        XCTAssertEqual(WakeReason.classify(wakeType: "HID Activity", wakeReason: "EC.LidOpen"),
                       .deliberate)
        XCTAssertEqual(WakeReason.classify(wakeType: "User", wakeReason: "LID0"), .deliberate)
        XCTAssertEqual(WakeReason.classify(wakeType: "HID Activity", wakeReason: "EC.PowerButton"),
                       .deliberate)
        XCTAssertEqual(WakeReason.classify(wakeType: "", wakeReason: "PWRB"), .deliberate)
        XCTAssertEqual(WakeReason.classify(wakeType: "", wakeReason: "EC.ACAttach"), .deliberate)
    }

    func testScheduledAndMaintenanceWakesAreLeftAlone() {
        XCTAssertEqual(WakeReason.classify(wakeType: "Alarm", wakeReason: "RTC"), .scheduled)
        XCTAssertEqual(WakeReason.classify(wakeType: "Maintenance", wakeReason: ""), .scheduled)
        XCTAssertEqual(WakeReason.classify(wakeType: "Sleep Timer", wakeReason: ""), .scheduled)
        XCTAssertEqual(WakeReason.classify(wakeType: "", wakeReason: "RTC"), .scheduled)
    }

    func testNetworkWakes() {
        XCTAssertEqual(WakeReason.classify(wakeType: "Network", wakeReason: ""), .network)
        XCTAssertEqual(WakeReason.classify(wakeType: "", wakeReason: "GIGE"), .network)
        XCTAssertEqual(WakeReason.classify(wakeType: "", wakeReason: "ARPT"), .network)
    }

    func testUnfamiliarWordingIsUnknownAndStillWatched() {
        // A bare USB port name, a Mac that reports nothing at all, and a string
        // from some future macOS.
        for (type, reason) in [("", "XHC1"), ("", ""), ("Something New", "PMGR.Whatever")] {
            let classified = WakeReason.classify(wakeType: type, wakeReason: reason)
            XCTAssertEqual(classified, .unknown, "\(type)/\(reason)")
            XCTAssertTrue(classified.mayBeAccidental, "\(type)/\(reason)")
        }
    }

    func testDeliberateAndSelfWakesAreNotWatched() {
        XCTAssertFalse(WakeReason.deliberate.mayBeAccidental)
        XCTAssertFalse(WakeReason.scheduled.mayBeAccidental)
        XCTAssertFalse(WakeReason.network.mayBeAccidental)
    }

    func testMatchingIgnoresCase() {
        XCTAssertEqual(WakeReason.classify(wakeType: "hid activity", wakeReason: ""), .hid)
        XCTAssertEqual(WakeReason.classify(wakeType: "", wakeReason: "ec.lidopen"), .deliberate)
    }
}
