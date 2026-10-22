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

    /// Whether this is the window server or power management describing the
    /// display, rather than a process doing work.
    ///
    /// Two owners, both established by reading a live machine rather than by
    /// reasoning about one:
    ///
    /// - `powerd` holds `PreventUserIdleSystemSleep` named "Powerd - Prevent
    ///   sleep while display is on" for as long as the screen is lit, which
    ///   after a wake it always is.
    /// - `WindowServer` holds `PreventSystemSleep` named
    ///   `com.apple.WindowServer.PUIDS` for about a second at every full wake,
    ///   and again on any display tickle afterwards. `PUIDS` is prevent-user-
    ///   idle-*display*-sleep; the type it is filed under says system.
    ///
    /// Both are the display being on, restated. Counting either one means the
    /// watch stands down at the moment of every wake — which is exactly what it
    /// did, on this Mac, until this was found in `pmset -g log`.
    ///
    /// A third holder is excused by *name* rather than by owner: see
    /// `bookkeepingNames`.
    public var isSystemBookkeeping: Bool {
        let owner = self.owner.lowercased()
        if Self.systemOwners.contains(owner) { return true }
        return Self.bookkeepingNames[owner]?.contains(name.lowercased()) ?? false
    }

    /// Owners whose every assertion is bookkeeping.
    static let systemOwners: Set<String> = ["powerd", "windowserver"]

    /// Owners only *some* of whose assertions are bookkeeping, named exactly.
    ///
    /// `sharingd` holds `PreventUserIdleSystemSleep` named `Handoff` while
    /// Continuity advertises itself — not work anybody asked for, and nothing
    /// a sleep would interrupt. An earlier review saw it during development,
    /// called it real work, and guessed it mattered only on a Mac where it
    /// "sat on permanently". Both halves were wrong. It is not work, and it
    /// does not need to sit on permanently: 135 holds in this Mac's log, 116
    /// of them longer than two minutes, median 2m12s, longest 14m57s. Any
    /// cooldown short enough to be useful expires inside one. Every hold reads
    /// `Released` rather than `TimedOut`, so it ends on sharingd's own timer
    /// rather than because a job finished.
    ///
    /// It does *not* fire at every wake — 3 of the last 22 full wakes, with no
    /// relation to how long the Mac slept (13- and 14-minute sleeps produced
    /// none). Most holds land during ordinary use instead, presumably when a
    /// Continuity device is nearby. That is what made this so hard to see: the
    /// feature worked most of the time and failed for minutes at a stretch
    /// whenever the two coincided. Both wakes reported on 2026-08-15 were
    /// coincidences of exactly that kind, read from `pmset -g log`:
    ///
    ///     10:33:08  Wake — USB2_wake … /HID Activity
    ///     10:33:09  sharingd Created  PreventUserIdleSystemSleep "Handoff"
    ///     10:33:38  ← cooldown would have expired here
    ///     10:36:01  sharingd Released PreventUserIdleSystemSleep "Handoff"
    ///     10:54:35  Sleep — 'Idle Sleep', macOS getting there 21 minutes late
    ///
    /// Named rather than excusing `sharingd` outright, because that process
    /// also runs AirDrop and a transfer in flight is real work. Only `Handoff`
    /// has ever appeared from it here, so what AirDrop calls its assertion is
    /// unknown — matching the one name that has been read off a live machine
    /// leaves anything else counting as work, which is the safe direction.
    static let bookkeepingNames: [String: Set<String>] = [
        "sharingd": ["handoff"],
    ]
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
/// the App Sandbox by the same measurement: a bundle signed with
/// `SleeppyMAS.entitlements` that reads it and prints. No privilege, no
/// subprocess.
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
