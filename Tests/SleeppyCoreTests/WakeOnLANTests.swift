import XCTest
import notify
@testable import SleeppyCore

final class WakeOnLANTests: XCTestCase {
    private let packet = "smc.sysState.Wake(0x70070000) enet SMC.OutboxNotEmpty "
        + "nub-spmi-a0.0x0B Enet.MagicPacket"
    private let traffic = "smc.sysState.Wake(0x70070000) enet SMC.OutboxNotEmpty "
        + "nub-spmi-a0.0x0B Enet.TCPData"

    private final class Reader: WakeStringReading {
        var strings: [String] = []
        func wakeStrings() -> [String] { strings }
    }

    private var holds = 0
    private let reader = Reader()

    private func watcher(enabled: Bool = true) -> WakeOnLANWatcher {
        let watcher = WakeOnLANWatcher(isEnabled: { enabled }, reader: reader,
                                       retryInterval: 3600)
        watcher.onMagicPacket = { self.holds += 1 }
        return watcher
    }

    func testMagicPacketHolds() {
        reader.strings = [packet]
        let watcher = watcher()
        watcher.systemDidWake()
        watcher.check()
        XCTAssertEqual(holds, 1)
    }

    func testOrdinaryNetworkTrafficDoesNot() {
        reader.strings = [traffic]
        let watcher = watcher()
        watcher.systemDidWake()
        for _ in 0..<20 { watcher.check() }
        XCTAssertEqual(holds, 0)
    }

    func testPacketNamedAfterTheWakeIsStillCaught() {
        let watcher = watcher()
        watcher.systemDidWake()
        reader.strings = [packet]
        watcher.check()
        XCTAssertEqual(holds, 1)
    }

    func testDisabledDoesNothing() {
        reader.strings = [packet]
        watcher(enabled: false).systemDidWake()
        XCTAssertEqual(holds, 0)
    }

    func testPowerNotificationsDetectSuccessiveDarkWakesWithoutAFullWake() {
        // Exercise the real Darwin delivery path on a process-local name.
        // Never post a system notification or touch the machine's power state.
        let name = "self.Sleeppy.tests.\(UUID().uuidString)"
        var stamp: Int64? = 100
        var delivered: XCTestExpectation?
        let watcher = watcher()
        let observer = SystemPowerObserver(notification: name, wakeTime: {
            delivered?.fulfill()
            return stamp
        }, onWake: watcher.systemDidWake)

        func post(_ time: Int64?) {
            stamp = time
            let event = expectation(description: "Power state delivered")
            delivered = event
            XCTAssertEqual(notify_post(name), UInt32(NOTIFY_STATUS_OK))
            wait(for: [event], timeout: 2)
        }

        withExtendedLifetime(observer) {
            reader.strings = [packet]
            post(100) // going to sleep with a previous wake reason
            XCTAssertEqual(holds, 0)
            post(101) // Ethernet DarkWake
            XCTAssertEqual(holds, 1)
            post(nil) // transient read failure
            post(101) // capability change during the same wake
            XCTAssertEqual(holds, 1)
            reader.strings = [traffic]
            post(102)
            XCTAssertEqual(holds, 1)
            reader.strings = [packet]
            post(103) // another packet without any display wake
            XCTAssertEqual(holds, 2)
        }
    }

    func testSleepOrDisablingStopsPendingChecks() {
        var enabled = true
        let watcher = WakeOnLANWatcher(isEnabled: { enabled }, reader: reader)
        watcher.onMagicPacket = { self.holds += 1 }
        watcher.systemDidWake()
        watcher.stop()
        reader.strings = [packet]
        watcher.check()
        XCTAssertEqual(holds, 0)

        reader.strings = []
        watcher.systemDidWake()
        enabled = false
        reader.strings = [packet]
        watcher.check()
        XCTAssertEqual(holds, 0)
    }
}
