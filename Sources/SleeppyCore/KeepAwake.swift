import Foundation
import IOKit.pwr_mgt

/// Holding the machine awake — the one thing in here that is not about sleeping
/// it, and the exact power assertion `SleepAssertionReading` spends its time
/// looking for in everybody else.
///
/// A protocol for the same reason the rest of them are: a test that took a real
/// assertion out would keep the machine running the tests awake, and one that
/// failed partway would leave it that way.
public protocol SleepPreventing {
    /// Hold sleep off until `allow()`. Throws if power management refuses, and
    /// then nothing is held.
    func prevent(reason: String) throws
    /// Let go. Called on something holding nothing it does nothing, so it is
    /// safe on any path that is not sure.
    func allow()
}

public enum KeepAwakeError: LocalizedError {
    /// Power management said no. Undocumented in practice — the call is not
    /// privileged and has never been seen to fail here — so the code is carried
    /// through to whoever has to make sense of it rather than swallowed.
    case refused(IOReturn)

    public var errorDescription: String? {
        switch self {
        case let .refused(code):
            return "macOS would not let Sleeppy hold sleep off "
                + "(IOKit error \(String(format: "0x%08x", UInt32(bitPattern: code))))."
        }
    }
}

/// The Caffeine switch: while it is on, this Mac does not doze off.
///
/// Two assertions rather than one. `PreventUserIdleDisplaySleep` is what keeps
/// the screen lit and, because a lit screen stops an idle system sleep, most of
/// what people mean by "keep awake". `PreventUserIdleSystemSleep` is taken out
/// beside it so that a display that goes dark for some other reason — a screen
/// locked by hand, a lid — does not quietly take the machine down with it.
///
/// Neither holds a *forced* sleep off. `IOPMSleepSystem` goes straight past
/// both, which is the whole reason this app can sleep a Mac that macOS thinks
/// is busy. So the switch is honoured in the app's own decisions as well as in
/// the assertion: arming a sleep turns it off, rather than sleeping through
/// something the user asked to stay awake for.
public final class KeepAwake {
    /// What this shows up as in `pmset -g assertions`, which is where somebody
    /// wondering why their Mac will not sleep is going to look.
    public static let assertionReason = "Sleeppy — Keep Awake"

    private let prevention: SleepPreventing

    public private(set) var isOn = false

    /// Fired whenever the switch changes, and only then: the menu bar reflects
    /// it, and a redundant off would flicker the icon.
    public var onChange: ((Bool) -> Void)?

    public init(prevention: SleepPreventing = IOPMSleepPreventer()) {
        self.prevention = prevention
    }

    public func turnOn() throws {
        guard !isOn else { return }
        // Before the flag moves, so a refusal leaves the switch reading off —
        // which is what it is. A switch that says on while nothing is held is
        // worse than one that would not go on.
        try prevention.prevent(reason: Self.assertionReason)
        isOn = true
        onChange?(true)
    }

    public func turnOff() {
        guard isOn else { return }
        prevention.allow()
        isOn = false
        onChange?(false)
    }

    public func toggle() throws {
        if isOn { turnOff() } else { try turnOn() }
    }
}

/// The real thing: two assertions on `IOPMrootDomain`, held until released or
/// until the process goes away.
///
/// No privilege and no subprocess, like every other reading in here. `caffeinate
/// -di` is the same pair of assertions in a command the app would have to keep a
/// child process alive to use.
public final class IOPMSleepPreventer: SleepPreventing {
    private static let types = [
        kIOPMAssertionTypePreventUserIdleDisplaySleep,
        kIOPMAssertionTypePreventUserIdleSystemSleep,
    ]

    private var held: [IOPMAssertionID] = []

    public init() {}

    deinit {
        allow()
    }

    public func prevent(reason: String) throws {
        guard held.isEmpty else { return }

        var taken: [IOPMAssertionID] = []
        for type in Self.types {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                type as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason as CFString,
                &id
            )
            guard result == kIOReturnSuccess else {
                // All or nothing: half the pair held is a machine whose screen
                // stays lit while it sleeps under it, or the reverse.
                taken.forEach { IOPMAssertionRelease($0) }
                throw KeepAwakeError.refused(result)
            }
            taken.append(id)
        }
        held = taken
    }

    public func allow() {
        held.forEach { IOPMAssertionRelease($0) }
        held = []
    }
}
