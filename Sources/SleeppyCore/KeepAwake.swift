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

    /// Fired whenever the state changes, and only then: the menu bar reflects
    /// it, and a redundant off would flicker the icon.
    public var onChange: ((State) -> Void)?

    public init(
        prevention: SleepPreventing = IOPMSleepPreventer(),
        // Wall clock, unlike the countdowns: see the type's comment.
        now: @escaping () -> Date = { Date() }
    ) {
        self.prevention = prevention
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
        state = .off
        onChange?(.off)
    }

    /// The Indefinitely item, which is a checkbox: off when that is what is on,
    /// and indefinite from anything else — including a timed hold, which it
    /// stretches rather than ends.
    public func toggle() throws {
        if state == .indefinite { turnOff() } else { try turnOn() }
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
            try prevention.prevent(reason: Self.assertionReason)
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
