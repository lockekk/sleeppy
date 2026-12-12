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
    /// Hold idle sleep off until `allow()`, and the display's idle sleep with it
    /// when `keepsDisplayOn`.
    ///
    /// With `blocksSystemSleep` a DarkWake is held too, on AC power, which
    /// holding off idle sleep alone is not relied on to do.
    ///
    /// Asked again while holding, only the optional halves move: the machine is
    /// never left unheld in between. Throws if power management refuses, and
    /// then whatever was held before the call is all that is held.
    func prevent(reason: String, keepsDisplayOn: Bool, blocksSystemSleep: Bool) throws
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
/// With `letsDisplaySleep` it holds only the second, and the reason it is there
/// becomes the whole point: the screen goes dark on its own schedule and the
/// Mac carries on under it.
///
/// Neither holds a *forced* sleep off. `IOPMSleepSystem` goes straight past
/// both, which is the whole reason this app can sleep a Mac that macOS thinks
/// is busy. So the switch is honoured in the app's own decisions as well as in
/// the assertion: arming a sleep turns it off, rather than sleeping through
/// something the user asked to stay awake for.
///
/// It can be on for a set length as well as indefinitely: the evening's film is
/// two hours, and the switch left on after it is a Mac that never sleeps again.
/// The end is a wall-clock moment rather than a span of uptime, because "until
/// 18:30" is what the menu promises — a lid closed at five and opened at seven
/// finds the hold already over, not with an hour and a half still to run.
public final class KeepAwake {
    /// What this shows up as in `pmset -g assertions`, which is where somebody
    /// wondering why their Mac will not sleep is going to look.
    public static let assertionReason = "Sleeppy — Keep Awake"

    public enum State: Equatable {
        case off
        /// Until somebody turns it off: the switch as it always was.
        case indefinite
        /// Until this moment, and then off by itself.
        case until(Date)
    }

    private let prevention: SleepPreventing
    private let now: () -> Date

    /// Set for a timed hold only, at its end.
    private var timer: Timer?

    public private(set) var state: State = .off

    public var isOn: Bool { state != .off }

    /// Whether the screen is left to its own idle timer while this is on:
    /// `caffeinate -i` rather than `-di`. For the overnight download or render
    /// that needs the machine and not the light — the screen dims, turns off
    /// and locks as Lock Screen settings say, and nothing else stops.
    ///
    /// Not a part of `State`: it is how a hold is held, not whether or until
    /// when, and it goes with both kinds. Kept while off, as the way the next
    /// hold will be held.
    public private(set) var letsDisplaySleep: Bool

    /// Whether this hold also keeps a DarkWake up. Only after a Wake on LAN.
    public private(set) var blocksSystemSleep = false

    /// Set while a hold that a Wake on LAN started is running: the display
    /// choice to go back to when it ends.
    private var displayChoiceBeforeRemoteWake: Bool?

    /// Fired whenever the state or `letsDisplaySleep` changes, and only then:
    /// the menu bar reflects both, and a redundant off would flicker the icon.
    public var onChange: ((State) -> Void)?

    public init(
        prevention: SleepPreventing = IOPMSleepPreventer(),
        letsDisplaySleep: Bool = false,
        // Wall clock, unlike the countdowns: see the type's comment.
        now: @escaping () -> Date = { Date() }
    ) {
        self.prevention = prevention
        self.letsDisplaySleep = letsDisplaySleep
        self.now = now
    }

    deinit {
        timer?.invalidate()
    }

    /// On until turned off.
    public func turnOn() throws {
        try hold(.indefinite)
    }

    /// On for `duration` from now, replacing whatever end there was. Asked for
    /// again while it runs, that is the way to give it more time.
    public func turnOn(for duration: KeepAwakeDuration) throws {
        try hold(.until(now().addingTimeInterval(duration.seconds)))
    }

    public func turnOff() {
        guard isOn else { return }
        cancelTimer()
        prevention.allow()
        blocksSystemSleep = false
        if let choice = displayChoiceBeforeRemoteWake {
            letsDisplaySleep = choice
            displayChoiceBeforeRemoteWake = nil
        }
        state = .off
        onChange?(.off)
    }

    /// A magic packet selects Indefinitely, preserving any active display choice.
    public func turnOnAfterRemoteWake() throws {
        let startsHold = !isOn
        try prevention.prevent(reason: Self.assertionReason,
                               keepsDisplayOn: !startsHold && !letsDisplaySleep,
                               blocksSystemSleep: true)
        blocksSystemSleep = true
        if startsHold {
            displayChoiceBeforeRemoteWake = letsDisplaySleep
            letsDisplaySleep = true
        }
        cancelTimer()
        state = .indefinite
        onChange?(state)
    }

    /// Call when somebody sends the machine to sleep. The stronger hold would
    /// leave it running behind a dark screen instead.
    public func systemWillSleep() {
        guard blocksSystemSleep else { return }
        if displayChoiceBeforeRemoteWake != nil {
            turnOff()
        } else {
            // Releasing is never refused, and the display is not being retaken.
            try? prevention.prevent(reason: Self.assertionReason,
                                    keepsDisplayOn: !letsDisplaySleep,
                                    blocksSystemSleep: false)
            blocksSystemSleep = false
        }
    }

    /// The Indefinitely item, which is a checkbox: off when that is what is on,
    /// and indefinite from anything else — including a timed hold, which it
    /// stretches rather than ends.
    public func toggle() throws {
        if state == .indefinite { turnOff() } else { try turnOn() }
    }

    /// Lets the screen go dark, or keeps it lit, from now on — straight away
    /// if a hold is running. Only the display's assertion moves; the machine's
    /// stays held throughout, so there is no gap for an idle sleep to land in.
    ///
    /// A refusal leaves both the setting and the hold as they were. The only
    /// call that can be refused is taking the display assertion back, and the
    /// Mac is still being kept awake when it is.
    public func setLetsDisplaySleep(_ lets: Bool) throws {
        guard lets != letsDisplaySleep else { return }
        if isOn {
            try prevention.prevent(reason: Self.assertionReason, keepsDisplayOn: !lets,
                                   blocksSystemSleep: blocksSystemSleep)
        }
        letsDisplaySleep = lets
        // A choice made by hand outlasts the hold it was made during.
        displayChoiceBeforeRemoteWake = displayChoiceBeforeRemoteWake.map { _ in lets }
        onChange?(state)
    }

    /// Ends a timed hold whose end has passed, and otherwise sets the timer
    /// again for what is left.
    ///
    /// Call when the machine wakes. A timer does not count time the machine
    /// spent asleep, so one set for 18:30 before a lid closed at five would
    /// otherwise go off well after half past six.
    public func checkExpiry() {
        guard case let .until(end) = state else { return }
        if now() >= end {
            turnOff()
        } else {
            scheduleExpiry(at: end)
        }
    }

    private func hold(_ newState: State) throws {
        guard newState != state else { return }
        // Before the state moves, so a refusal leaves the switch reading off —
        // which is what it is. A switch that says on while nothing is held is
        // worse than one that would not go on.
        //
        // Only from off. Going from one kind of on to the other keeps the
        // assertion it already has: letting go to take it again would leave a
        // gap that the very idle sleep this is holding off could land in.
        if !isOn {
            try prevention.prevent(reason: Self.assertionReason,
                                   keepsDisplayOn: !letsDisplaySleep,
                                   blocksSystemSleep: false)
        }
        state = newState
        if case let .until(end) = newState {
            scheduleExpiry(at: end)
        } else {
            cancelTimer()
        }
        onChange?(newState)
    }

    private func scheduleExpiry(at end: Date) {
        cancelTimer()
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
            self?.checkExpiry()
        }
        // A hold measured in hours can end a few seconds late for the sake of
        // letting the system batch the wake-up with others.
        timer.tolerance = 5
        // .common so an open menu cannot hold the end back.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func cancelTimer() {
        timer?.invalidate()
        timer = nil
    }
}

/// The real thing: assertions on `IOPMrootDomain`, held until released or until
/// the process goes away.
///
/// No privilege and no subprocess, like every other reading in here. `caffeinate
/// -di` is the same pair of assertions, and `caffeinate -i` the system one on its
/// own, in a command the app would have to keep a child process alive to use.
public final class IOPMSleepPreventer: SleepPreventing {
    /// Held whenever anything is.
    private var system: IOPMAssertionID?
    /// Held beside it unless the display is being let sleep.
    private var display: IOPMAssertionID?
    /// Held after a Wake on LAN, to keep a DarkWake up.
    private var darkWake: IOPMAssertionID?

    public init() {}

    deinit {
        allow()
    }

    public func prevent(reason: String, keepsDisplayOn: Bool, blocksSystemSleep: Bool) throws {
        // The machine's first, so the display's is never held alone: a screen
        // kept lit over a Mac allowed to sleep under it.
        let tookSystem = system == nil
        if tookSystem {
            system = try Self.take(kIOPMAssertionTypePreventUserIdleSystemSleep, reason: reason)
        }

        // Taken before the display moves, so a refusal changes nothing else.
        if blocksSystemSleep, darkWake == nil {
            do {
                darkWake = try Self.take(kIOPMAssertionTypePreventSystemSleep as String, reason: reason)
            } catch {
                if tookSystem, let system {
                    IOPMAssertionRelease(system)
                    self.system = nil
                }
                throw error
            }
        } else if !blocksSystemSleep, let darkWake {
            IOPMAssertionRelease(darkWake)
            self.darkWake = nil
        }

        if keepsDisplayOn, display == nil {
            do {
                display = try Self.take(kIOPMAssertionTypePreventUserIdleDisplaySleep,
                                        reason: reason)
            } catch {
                // All or nothing for the call. A hold that was already running
                // keeps what it had; one that was starting is let go, so the
                // switch reads off rather than half on.
                if tookSystem, let system {
                    IOPMAssertionRelease(system)
                    self.system = nil
                }
                throw error
            }
        } else if !keepsDisplayOn, let display {
            IOPMAssertionRelease(display)
            self.display = nil
        }
    }

    public func allow() {
        // The display's first, for the same reason it is taken second.
        [display, darkWake, system].compactMap { $0 }.forEach { IOPMAssertionRelease($0) }
        display = nil
        darkWake = nil
        system = nil
    }

    private static func take(_ type: String, reason: String) throws -> IOPMAssertionID {
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            type as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &id
        )
        guard result == kIOReturnSuccess else { throw KeepAwakeError.refused(result) }
        return id
    }
}
