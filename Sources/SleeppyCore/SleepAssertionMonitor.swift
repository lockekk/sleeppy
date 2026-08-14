import Foundation
import IOKit.pwr_mgt

/// One process telling power management not to let the machine sleep.
public struct SleepAssertion: Equatable {
    /// `PreventUserIdleSystemSleep` or `PreventSystemSleep`. Kept as the raw
    /// string rather than an enum: these are the only two asked for, but the
    /// value is printed, and printing what the system actually said is worth
    /// more than a tidier type.
    public let type: String
    /// What the holder called it — "Handoff", "Time Machine backup in
    /// progress", "Powerd - Prevent sleep while display is on".
    public let name: String
    /// The holding process, as power management reports it.
    public let owner: String

    public init(type: String, name: String, owner: String) {
        self.type = type
        self.name = name
        self.owner = owner
    }

    /// Whether this is somebody's bookkeeping rather than work in progress.
    ///
    /// `powerd` holds `PreventUserIdleSystemSleep` named "Powerd - Prevent
    /// sleep while display is on" for as long as the screen is lit. That is not
    /// a process doing work — it is power management restating that the display
    /// is on, which after a wake it always is. Counting it would mean standing
    /// down every single time, so it is excluded by owner.
    ///
    /// Nothing else is excluded yet, on purpose. This exists to be *reported*
    /// first: what else holds one of these on an ordinary desktop is a question
    /// about real machines, and `probe` is how it gets answered before any
    /// behaviour is hung off it.
    public var isSystemBookkeeping: Bool {
        Self.systemOwners.contains(owner.lowercased())
    }

    static let systemOwners: Set<String> = ["powerd"]
}

public protocol SleepAssertionReading {
    /// Every assertion currently holding system sleep off, bookkeeping
    /// included — the caller decides what to make of them.
    func sleepPreventingAssertions() -> [SleepAssertion]
}

/// Reads what the rest of the machine has asked power management for.
///
/// The gap this is here to measure: `WakeWatcher` knows whether a *person* is
/// present and nothing about whether the *machine* is busy. A backup, an
/// export, a download and a screen-sharing session all hold one of these, and
/// none of them touches a keyboard. macOS honours them for its own idle sleep;
/// a forced sleep goes straight past, exactly as it does past the remote-login
/// assertion, so the check has to be made here or not at all.
///
/// Same call `SystemRemoteSessionMonitor` already makes, and proven to survive
/// the App Sandbox by the same measurement (`docs/APP_STORE.md`). No privilege,
/// no subprocess.
public struct SystemSleepAssertionMonitor: SleepAssertionReading {
    public init() {}

    /// Undocumented, and read off a live machine rather than a header: the
    /// per-assertion dictionaries carry `AssertType`, `AssertName` and
    /// `Process Name`. Only the first two appear in `IOPMLib.h`; the owner does
    /// not, so a missing one degrades to the PID rather than being an error.
    private static let typeKey = kIOPMAssertionTypeKey as String
    private static let nameKey = kIOPMAssertionNameKey as String
    private static let ownerKey = "Process Name"

    private static let preventingTypes: Set<String> = [
        kIOPMAssertionTypePreventUserIdleSystemSleep as String,
        kIOPMAssertionTypePreventSystemSleep as String,
    ]

    public func sleepPreventingAssertions() -> [SleepAssertion] {
        var assertionsByPID: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertionsByPID) == kIOReturnSuccess,
              let byProcess = assertionsByPID?.takeRetainedValue() as? [AnyHashable: Any]
        else { return [] }

        var found: [SleepAssertion] = []
        for (pid, held) in byProcess {
            guard let assertions = held as? [[String: Any]] else { continue }
            for assertion in assertions {
                guard let type = assertion[Self.typeKey] as? String,
                      Self.preventingTypes.contains(type)
                else { continue }
                found.append(SleepAssertion(
                    type: type,
                    name: assertion[Self.nameKey] as? String ?? "",
                    owner: assertion[Self.ownerKey] as? String ?? "pid \(pid)"
                ))
            }
        }
        // Stable order, so two probes a second apart are diffable and a change
        // in the list is a change in the machine rather than in dictionary
        // iteration.
        return found.sorted { ($0.owner, $0.name) < ($1.owner, $1.name) }
    }
}
