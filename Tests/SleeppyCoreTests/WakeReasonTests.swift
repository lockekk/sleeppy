import XCTest
@testable import SleeppyCore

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

    /// Recorded verbatim from `IOPMrootDomain` on the Apple Silicon Mac this is
    /// developed on, after a key press woke it from a USB keyboard. The same
    /// machine's power log types that identical wake reason `HID Activity` at
    /// some times and `UserActivity Assertion` at others — the second wording
    /// twice as often as the first — so a wake type carrying "user" is the
    /// accidental case, not a statement of intent. While it read as
    /// `.deliberate`, no watch was ever started for a keyboard wake and the Mac
    /// never went back to sleep on its own.
    func testUserActivityAssertionIsAKeyboardWakeNotAnIntentionalOne() {
        let reason = "smc.sysState.Wake(0x70070000) USB2_wake SMC.OutboxNotEmpty "
            + "nub-spmi-a0.0x0B nub-spmi-a0.0x3F"
        let classified = WakeReason.classify(
            wakeType: "UserActivity Assertion", wakeReason: reason)
        XCTAssertEqual(classified, .hid)
        XCTAssertTrue(classified.mayBeAccidental)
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

    /// Recorded verbatim from `IOPMrootDomain` on the Apple Silicon Mac this is
    /// developed on, after a Wake on LAN magic packet. Note the empty wake type:
    /// the reason string is the only thing there is to go on, and until `enet`
    /// was matched this landed in `.unknown` and got watched — so a Mac woken
    /// remotely to be worked on was a candidate for being slept again.
    func testEthernetMagicPacketWakeIsNetworkNotUnknown() {
        let reason = "smc.sysState.Wake(0x70070000) enet SMC.OutboxNotEmpty "
            + "nub-spmi-a0.0x0B Enet.MagicPacket"
        let classified = WakeReason.classify(wakeType: "", wakeReason: reason)
        XCTAssertEqual(classified, .network)
        XCTAssertFalse(classified.mayBeAccidental)
    }

    /// The deliberate reasons are checked before the network ones, so a string
    /// carrying both still reads as the person.
    func testALidOpenOutranksANetworkReasonInTheSameString() {
        XCTAssertEqual(WakeReason.classify(wakeType: "", wakeReason: "EC.LidOpen enet"),
                       .deliberate)
    }

    /// A wake nobody can name is not acted on. The feature is for one thing, a
    /// knocked desk, and a string this cannot read is not evidence of one — the
    /// Wi-Fi wakes below are what lands here in practice.
    func testUnfamiliarWordingIsUnknownAndLeftAlone() {
        // A bare USB port name, a Mac that reports nothing at all, and a string
        // from some future macOS.
        for (type, reason) in [("", "XHC1"), ("", ""), ("Something New", "PMGR.Whatever")] {
            let classified = WakeReason.classify(wakeType: type, wakeReason: reason)
            XCTAssertEqual(classified, .unknown, "\(type)/\(reason)")
            XCTAssertFalse(classified.mayBeAccidental, "\(type)/\(reason)")
        }
    }

    /// Recorded verbatim from `pmset -g log` on this Mac, where it is the
    /// commonest wake there is: a Wi-Fi packet, hundreds of them, all dark
    /// wakes. Nothing in the string says "wifi" — it is `ARPT`, the Wi-Fi
    /// chip's own name, that carries it, and the trailing slash is part of what
    /// the log prints. Pinned here because the whole string is undocumented and
    /// one word of it is doing all the work.
    func testWiFiPacketWakeIsNetwork() {
        let reason = "smc.sysState.Wake(0x70070000) wifibt SMC.OutboxNotEmpty "
            + "E_RX_IP_PACKET ARPT/"
        let classified = WakeReason.classify(wakeType: "", wakeReason: reason)
        XCTAssertEqual(classified, .network)
        XCTAssertFalse(classified.mayBeAccidental)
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
