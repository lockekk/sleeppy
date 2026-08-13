import Foundation

/// The menu bar readout for a running wake watch.
///
/// Pure, and in the core rather than beside the status item, because the
/// rounding is a decision worth pinning down and `StatusItemController` is
/// AppKit — it never runs in the test suite.
public enum WakeWatchReadout {
    /// `m:ss`, for the whole watch including its last minute.
    ///
    /// A cooldown runs from 15 seconds to 15 minutes, so a bare number would
    /// read as seconds when it meant minutes; and switching format partway
    /// would drop the readout from `1:00` to `59`, which looks like a fault
    /// rather than a tick.
    ///
    /// Rounded up, like the sleep countdown it hands over to: a watch that has
    /// just started shows its full length rather than a second less, and the
    /// last fraction of a second still reads `0:01`.
    public static func title(remaining: TimeInterval) -> String {
        let seconds = max(0, Int(remaining.rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
