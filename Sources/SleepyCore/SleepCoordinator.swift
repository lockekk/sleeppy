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
    /// Absolute time the grace period ends; nil whenever the coordinator is idle.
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

    /// Arms when idle, cancels otherwise. This is what a status item click does.
    public func toggle(now: TimeInterval) {
        if isArmed { cancel() } else { arm(now: now) }
    }

    /// Advances the machine. Call this on a timer while `isArmed`.
    ///
    /// - Parameter secondsSinceMouseMoved: age of the most recent physical
    ///   mouse movement, in seconds.
    /// - Returns: the new phase. `.sleeping` is returned exactly once per arm,
    ///   and it is the caller's cue to actually put the machine to sleep.
    @discardableResult
    public func advance(now: TimeInterval, secondsSinceMouseMoved: TimeInterval) -> SleepPhase {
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
