import Foundation
import IOKit

/// Why the machine woke up, as far as the power manager will say.
///
/// macOS reports this as two undocumented strings on `IOPMrootDomain`. The
/// vocabulary differs between Intel and Apple Silicon and between OS versions,
/// so the strings are matched loosely and anything unrecognised is left
/// `.unknown` rather than forced into a bucket it may not belong in.
public enum WakeReason: Equatable {
    /// Somebody touched a key, a mouse or a trackpad — which is also exactly
    /// what a knocked desk looks like. The case this whole feature is about.
    case hid
    /// Unambiguously a person: the lid, the power button, the power adapter.
    case deliberate
    /// The machine woke itself: a scheduled wake, maintenance, a timer.
    case scheduled
    /// The network woke it — Wake on LAN, Bonjour, a TCP keepalive.
    case network
    /// Nothing readable: empty on some Macs, unrecognised wording on others.
    case unknown

    /// Classifies the pair of strings macOS exposes.
    ///
    /// `wakeType` is the power manager's own classification and is the more
    /// stable of the two; `wakeReason` is the hardware-level cause. The lid and
    /// the power button are read first regardless, because they are the
    /// clearest statements of intent there are and they routinely arrive with a
    /// type of `HID Activity` — opening the lid *is* HID activity, but nobody
    /// does it by accident.
    public static func classify(wakeType: String, wakeReason: String) -> WakeReason {
        let type = wakeType.lowercased()
        let reason = wakeReason.lowercased()

        let deliberateReasons = ["lid", "powerbutton", "power button", "pwrb", "acattach", "ac attach"]
        if deliberateReasons.contains(where: reason.contains) { return .deliberate }

        // `HID Activity` and `UserActivity Assertion` are one event in two
        // vocabularies: an input device was touched. The same Mac reports both
        // for the same USB wake — `smc.sysState.Wake(…) USB2_wake …` arrives
        // typed either way, and on this one the second wording is the commoner
        // of the two. Reading a wake type of `user` as intent therefore filed
        // the exact case this feature exists for — a keyboard nudged awake — as
        // deliberate, started no watch, and left the Mac awake until somebody
        // came back to it. Intent is established by the reason strings above,
        // which are checked first and still outrank this.
        if type.contains("hid") || type.contains("user") { return .hid }
        if type.contains("network") { return .network }

        let scheduledTypes = ["alarm", "maintenance", "sleep timer", "sleepservice", "notification"]
        if scheduledTypes.contains(where: type.contains) { return .scheduled }

        if reason.contains("rtc") || reason.contains("alarm") { return .scheduled }

        // `enet` and `magicpacket` are what an Apple Silicon Mac woken over
        // Ethernet reports, in a reason string that carries no wake type at all
        // to go with it. Without them such a wake reads as `.unknown`, gets
        // watched, and — since Wake on LAN is somebody arriving, not a knocked
        // desk — the Mac is put back to sleep underneath the person who just
        // woke it to use it.
        let networkReasons = ["gige", "arpt", "enet", "magicpacket", "wakeonlan"]
        if networkReasons.contains(where: reason.contains) { return .network }

        // Everything else — a bare USB port name like "XHC1", a blank string, a
        // word this was never taught — stays unknown on purpose.
        return .unknown
    }

    /// How this reads in `Sleeppy probe` output and in JSON. Stable strings: a
    /// script matching on them should not have to be rewritten because the
    /// prose around them changed.
    public var label: String {
        switch self {
        case .hid: return "hid"
        case .deliberate: return "deliberate"
        case .scheduled: return "scheduled"
        case .network: return "network"
        case .unknown: return "unknown"
        }
    }

    /// Whether an accidental wake is plausible enough to be worth watching for.
    ///
    /// `.unknown` counts. On a Mac whose wording this doesn't recognise the
    /// feature would otherwise silently never fire, and watching costs nothing
    /// when the user really is there: the first thing they touch calls it off.
    public var mayBeAccidental: Bool {
        switch self {
        case .hid, .unknown: return true
        case .deliberate, .scheduled, .network: return false
        }
    }
}

public protocol WakeReasonReading {
    func wakeReason() -> WakeReason
}

/// Reads the two strings straight off `IOPMrootDomain`.
///
/// No privileges and no subprocess: the registry entry is world-readable, so
/// this keeps the app's "asks for nothing" promise. `pmset -g log` reports the
/// same thing with timestamps, but it costs a process launch and a parse of the
/// entire power log to learn what one registry key already says.
public struct IOKitWakeReasonReader: WakeReasonReading {
    private static let wakeTypeKey = "Wake Type"
    private static let wakeReasonKey = "Wake Reason"

    public init() {}

    public func wakeReason() -> WakeReason {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )
        guard service != 0 else { return .unknown }
        defer { IOObjectRelease(service) }

        return WakeReason.classify(
            wakeType: string(from: service, key: Self.wakeTypeKey),
            wakeReason: string(from: service, key: Self.wakeReasonKey)
        )
    }

    private func string(from service: io_service_t, key: String) -> String {
        guard let property = IORegistryEntryCreateCFProperty(
            service, key as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue() as? String else { return "" }
        return property.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
