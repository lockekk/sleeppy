import Foundation

/// A single display request. Motion buys quiet time, up to ten extra seconds.
public struct ScreenOffCountdown {
    private var deadline: TimeInterval?
    private var quiet: TimeInterval = 0

    public init() {}

    public mutating func start(now: TimeInterval, config: SleepCoordinator.Config) {
        deadline = now + config.countdown
        quiet = config.quiet
    }

    public mutating func cancel() {
        deadline = nil
    }

    /// Zero requests display sleep once. Nil means there is no pending request.
    public mutating func tick(now: TimeInterval, mouseIdle: TimeInterval) -> TimeInterval? {
        guard let deadline else { return nil }
        let remaining = min(deadline + 10 - now, max(deadline - now, quiet - mouseIdle))
        if remaining > 0 { return remaining }
        cancel()
        return 0
    }
}
