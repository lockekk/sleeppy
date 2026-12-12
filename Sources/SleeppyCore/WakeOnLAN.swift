import Foundation
import IOKit
import notify
import os

private let wakeLog = Logger(subsystem: "Sleeppy", category: "wake-on-lan")

/// Notices a Wake on LAN, so the Mac can be held up for whoever sent it.
///
/// A magic packet only gets a DarkWake: screen off, and back to sleep some
/// fifteen to twenty seconds later, which is rarely long enough to log in.
/// Only a magic packet counts. The same Ethernet port wakes the machine for
/// ordinary TCP traffic all night, and holding on those would mean a Mac that
/// never stays asleep.
public final class WakeOnLANWatcher {
    private let isEnabled: () -> Bool
    private let reader: WakeStringReading
    private let retryInterval: TimeInterval
    private var timer: Timer?
    private var attemptsLeft = 0

    /// The driver that took the packet may name it a moment after the wake is
    /// announced, so the strings are asked for more than once. All of it has to
    /// fit well inside the DarkWake.
    static let attempts = 8

    public var onMagicPacket: (() -> Void)?

    public init(
        isEnabled: @escaping () -> Bool,
        reader: WakeStringReading = SystemWakeStringReader(),
        retryInterval: TimeInterval = 1
    ) {
        self.isEnabled = isEnabled
        self.reader = reader
        self.retryInterval = retryInterval
    }

    deinit {
        timer?.invalidate()
    }

    public static func namesMagicPacket(_ text: String) -> Bool {
        text.lowercased().contains("magicpacket")
    }

    public func systemDidWake() {
        stop()
        attemptsLeft = Self.attempts
        check()
        guard attemptsLeft > 0 else { return }
        let timer = Timer(timeInterval: retryInterval, repeats: true) { [weak self] _ in
            self?.check()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Internal so the tests can drive the retries without waiting them out.
    func check() {
        guard attemptsLeft > 0 else { return }
        guard isEnabled() else {
            stop()
            return
        }
        attemptsLeft -= 1
        let strings = reader.wakeStrings()
        // Written down every time: these strings are undocumented, and this is
        // the only way to find out afterwards why a wake was not recognised.
        wakeLog.notice("wake strings: \(strings.joined(separator: " | "), privacy: .public)")
        if strings.contains(where: Self.namesMagicPacket) {
            stop()
            wakeLog.notice("magic packet detected")
            onMagicPacket?()
        } else if attemptsLeft == 0 {
            stop()
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        attemptsLeft = 0
    }
}

public protocol WakeStringReading {
    /// Everything the system currently says about what caused the last wake.
    func wakeStrings() -> [String]
}

/// Three places, because which of them carries the driver's own wording is not
/// documented.
public struct SystemWakeStringReader: WakeStringReading {
    public init() {}

    public func wakeStrings() -> [String] {
        var strings: [String] = []

        let root = IOServiceGetMatchingService(kIOMainPortDefault,
                                               IOServiceMatching("IOPMrootDomain"))
        if root != 0 {
            defer { IOObjectRelease(root) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(root, key as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue()
            }
            if let reason = property("Wake Reason") as? String { strings.append(reason) }
            if let events = property("IOPMDriverWakeEvents") as? [[String: Any]] {
                strings += events.compactMap { $0["Reason"] as? String }
            }
        }

        var size = 0
        if sysctlbyname("kern.wakereason", nil, &size, nil, 0) == 0, size > 0 {
            var buffer = [CChar](repeating: 0, count: size)
            if sysctlbyname("kern.wakereason", &buffer, &size, nil, 0) == 0 {
                strings.append(String(cString: buffer))
            }
        }
        return strings
    }
}

/// IORegisterForSystemPower can skip every DarkWake until the display wakes.
/// powerd also posts a Darwin notification when power capabilities change,
/// including during a maintenance wake. No sleep acknowledgement is required.
public final class SystemPowerObserver {
    private static let notification = "com.apple.powermanagement.systempowerstate"
    private var token: Int32?
    private var lastWake: Int64?

    public convenience init(onWake: @escaping () -> Void) {
        self.init(notification: Self.notification, wakeTime: Self.kernelWakeTime, onWake: onWake)
    }

    /// The notification also fires on the way to sleep and when a DarkWake
    /// becomes a full wake. Only a new kernel wake time warrants another read
    /// of the wake reason, which can still contain the previous magic packet.
    init(notification: String, wakeTime: @escaping () -> Int64?, onWake: @escaping () -> Void) {
        lastWake = wakeTime()
        var registration: Int32 = 0
        let result = notify_register_dispatch(notification, &registration, .main) { [weak self] _ in
            guard let self else { return }
            guard let stamp = wakeTime() else {
                wakeLog.error("Could not read kern.waketime")
                return
            }
            guard stamp != self.lastWake else { return }
            self.lastWake = stamp
            onWake()
        }
        guard result == NOTIFY_STATUS_OK else {
            wakeLog.error("Power notification registration failed (status \(result))")
            return
        }
        token = registration
        wakeLog.notice("Listening for power state changes")
    }

    deinit {
        if let token { notify_cancel(token) }
    }

    private static func kernelWakeTime() -> Int64? {
        var stamp = timeval()
        var size = MemoryLayout.size(ofValue: stamp)
        guard sysctlbyname("kern.waketime", &stamp, &size, nil, 0) == 0,
              size == MemoryLayout.size(ofValue: stamp) else { return nil }
        return Int64(stamp.tv_sec) * 1_000_000 + Int64(stamp.tv_usec)
    }
}
