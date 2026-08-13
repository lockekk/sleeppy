import Foundation

/// Whether the stillness readout should be pulsing, and which half of the pulse
/// it is in.
///
/// While a hand stays on the mouse the quiet window is bought back on every
/// tick, so the readout sits on its bottom rung and never moves. Held still
/// like that it reads as the app having stopped, when in fact it is working
/// exactly as intended and the user is the reason it cannot progress. A pulse
/// says the input is being heard.
///
/// The catch is what continuous movement actually looks like from here. It does
/// not make the window *grow* — it pins it at its full width, where it neither
/// rises nor falls — so a jump upward only happens on the first move after a
/// still moment, and watching for one would leave the readout frozen through
/// exactly the stretch this is for. Movement is therefore read as the window
/// failing to drain: stillness spends it one second per second, and anything
/// much slower than that is a hand buying it back.
public struct SettlingBlink {
    /// How much of the elapsed time has to show up as spent window for the
    /// mouse to count as still. Half, so a late or coalesced tick cannot read
    /// as movement on its own — both sides of the comparison scale with it.
    private static let drainThreshold: TimeInterval = 0.5

    private let halfPeriod: TimeInterval
    private let holdAfterMovement: TimeInterval

    private var lastQuietRemaining: TimeInterval?
    private var lastSeenAt: TimeInterval?
    private var lastMovementAt: TimeInterval?

    /// - Parameters:
    ///   - halfPeriod: how long each half of the pulse lasts — so the default
    ///     is a pulse every 0.8s, a little over one a second. It is a multiple
    ///     of the driver's tick, so the two halves come out even rather than
    ///     one being a frame longer than the other.
    ///   - holdAfterMovement: how long movement keeps pulsing after the last
    ///     sign of it. Covers the gap between one nudge and the next, so a hand
    ///     resting on a mouse doesn't make the readout stutter.
    public init(halfPeriod: TimeInterval = 0.4, holdAfterMovement: TimeInterval = 0.4) {
        self.halfPeriod = halfPeriod
        self.holdAfterMovement = holdAfterMovement
    }

    /// Call when the sequence leaves the stillness wait. Without this the next
    /// wait inherits the last one's history and could open mid-pulse.
    public mutating func reset() {
        lastQuietRemaining = nil
        lastSeenAt = nil
        lastMovementAt = nil
    }

    /// Feed every render of the stillness wait.
    ///
    /// - Parameter now: monotonic seconds, and never negative — the halves are
    ///   picked by dividing it.
    /// - Returns: whether the readout should be drawn dimmed on this frame.
    ///   Always false while the mouse is still, so a settling wait that is
    ///   actually progressing is drawn solid.
    public mutating func shouldDim(quietRemaining: TimeInterval, now: TimeInterval) -> Bool {
        defer {
            lastQuietRemaining = quietRemaining
            lastSeenAt = now
        }

        // The first frame has nothing to compare against, and a wait that opens
        // with a pulse would blame the user for a hand they may have already
        // taken off.
        if let lastQuietRemaining, let lastSeenAt, now > lastSeenAt {
            let elapsed = now - lastSeenAt
            let drained = lastQuietRemaining - quietRemaining
            // Negative when the window was bought back outright, which is the
            // first move after a still moment and counts too.
            if drained < elapsed * Self.drainThreshold {
                lastMovementAt = now
            }
        }

        guard let lastMovementAt, now - lastMovementAt <= holdAfterMovement else { return false }
        // Nudged before flooring: 0.6 / 0.2 is 2.9999999999999996 in binary, so
        // a frame landing exactly on a boundary would otherwise be sorted into
        // the half it just left. The epsilon is far below any real tick and far
        // above the error being corrected for.
        return Int((now / halfPeriod + 1e-9).rounded(.down)) % 2 == 1
    }
}
