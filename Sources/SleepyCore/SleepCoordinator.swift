import Foundation

/// What the app is currently doing. The status item renders this directly.
public enum SleepPhase: Equatable {
    /// Nothing armed. Clicking the status item arms it.
    case idle
    /// The grace period is running; `remaining` counts down to zero.
    case counting(remaining: TimeInterval)
    /// Grace period over, now waiting for the mouse to hold still.
    /// `quietRemaining` is how much more stillness is needed, and it goes back
    /// up to the full quiet window every time the mouse moves.
    case settling(quietRemaining: TimeInterval)
    /// Held by a click. `remaining` is what was left of the grace period, and
    /// nothing advances until it is picked back up. Zero means the countdown
    /// had already finished, so resuming goes straight back to the mouse.
    case paused(remaining: TimeInterval)
    /// Terminal: the sleep command has been handed to the system.
    case sleeping
}

/// The whole point of the app, as a pure state machine.
///
/// macOS puts the machine to sleep the instant you pick Sleep from the Apple
/// menu, which is too early — a hand still travelling across the mouse lands a
/// movement event into the sleep transition and wakes the Mac right back up.
/// This waits out a grace period *and then* requires a stretch of genuine
/// stillness before sleeping.
///
/// Time is passed in rather than read, so the tests can run a whole sequence
/// without waiting for real seconds to pass.
public final class SleepCoordinator {
    public struct Config: Equatable {
        /// Grace period after the click, during which mouse movement is
        /// expected and ignored — this is the user letting go of the mouse.
        public var countdown: TimeInterval
        /// How long the mouse must then hold still before sleeping.
        public var quiet: TimeInterval

        public init(countdown: TimeInterval, quiet: TimeInterval) {
            self.countdown = countdown
            self.quiet = quiet
        }

        public static let `default` = Config(countdown: 5, quiet: 2)
    }

    public private(set) var phase: SleepPhase = .idle

    private var config: Config
    /// Absolute time the grace period ends; nil whenever nothing is running —
    /// idle, paused, or already asleep. It stays set through `.settling`, where
    /// it reads as "the countdown is behind us".
    private var countdownEnd: TimeInterval?

    public init(config: Config = .default) {
        self.config = config
    }

    public var isArmed: Bool { phase != .idle }

    /// Config changes take effect on the next arm, never mid-countdown — a
    /// preference edit while a sleep is pending would otherwise silently move
    /// the deadline the user is already watching.
    public func update(config: Config) {
        self.config = config
    }

    /// Arms the sequence. Re-arming while already armed restarts the grace
    /// period rather than stacking a second countdown.
    public func arm(now: TimeInterval) {
        countdownEnd = now + config.countdown
        phase = .counting(remaining: config.countdown)
    }

    public func cancel() {
        countdownEnd = nil
        phase = .idle
    }

    /// Holds the sequence where it stands. What is left of the grace period is
    /// kept, so resuming continues the countdown rather than restarting it.
    ///
    /// Only a running sequence can be held: idle has nothing to hold, and by
    /// `.sleeping` the request is already with the system.
    public func pause(now: TimeInterval) {
        guard let countdownEnd else { return }
        // Past the countdown there is nothing to carry: the stillness wait is
        // measured from the mouse itself, not accumulated here, so zero
        // remaining means "resume straight back into settling".
        phase = .paused(remaining: max(0, countdownEnd - now))
        self.countdownEnd = nil
    }

    /// Picks a held sequence back up from exactly where it was.
    public func resume(now: TimeInterval) {
        guard case let .paused(remaining) = phase else { return }
        countdownEnd = now + remaining
        // Resuming into settling shows the full quiet window rather than
        // guessing at the mouse; the next `advance` replaces it with the truth.
        phase = remaining > 0
            ? .counting(remaining: remaining)
            : .settling(quietRemaining: config.quiet)
    }

    /// Arms when idle, pauses what is running, resumes what is held. This is
    /// what a status item click does.
    public func toggle(now: TimeInterval) {
        switch phase {
        case .idle: arm(now: now)
        case .counting, .settling: pause(now: now)
        case .paused: resume(now: now)
        // The system already has the request; a click cannot call it back.
        case .sleeping: break
        }
    }

    /// Advances the machine. Call this on a timer while `isArmed`.
    ///
    /// - Parameter secondsSinceMouseMoved: age of the most recent physical
    ///   mouse movement, in seconds.
    /// - Returns: the new phase. `.sleeping` is returned exactly once per arm,
    ///   and it is the caller's cue to actually put the machine to sleep.
    @discardableResult
    public func advance(now: TimeInterval, secondsSinceMouseMoved: TimeInterval) -> SleepPhase {
        // No deadline means nothing to advance: idle, paused, or already asleep
        // all hold their phase however long the caller keeps ticking.
        guard let countdownEnd else { return phase }

        if now < countdownEnd {
            // Movement here is not just tolerated but expected, so the deadline
            // is fixed at arm time and nothing during the countdown moves it.
            phase = .counting(remaining: countdownEnd - now)
            return phase
        }

        let quietRemaining = config.quiet - secondsSinceMouseMoved
        if quietRemaining > 0 {
            phase = .settling(quietRemaining: quietRemaining)
            return phase
        }

        // Clear the deadline first: `.sleeping` must be reported once, even if
        // the driver keeps ticking while the system takes its time going down.
        self.countdownEnd = nil
        phase = .sleeping
        return phase
    }
}
