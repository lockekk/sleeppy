import CoreGraphics
import Foundation

/// Age of the last physical mouse movement, in seconds.
public protocol MouseActivityMonitoring {
    func secondsSinceMouseMoved() -> TimeInterval
}

/// Reads mouse-movement age straight from the window server's event source.
///
/// This needs no Accessibility or Input Monitoring permission — it asks *when*
/// the last event of a kind arrived, never *what* it was, so it sees movement
/// in every app without the app becoming an input monitor.
///
/// `.hidSystemState` restricts the answer to hardware events. Software-warped
/// cursors (screen sharing, window managers, `CGWarpMouseCursorPosition`) are
/// deliberately not counted: the question is whether a hand is still on the
/// mouse, not whether the pointer moved.
public struct SystemMouseActivityMonitor: MouseActivityMonitoring {
    /// A drag is a movement with a button held, and the window server reports
    /// it under its own event type rather than as `.mouseMoved`. Leaving these
    /// out would let a slow drag read as a perfectly still mouse.
    private static let movementEvents: [CGEventType] = [
        .mouseMoved,
        .leftMouseDragged,
        .rightMouseDragged,
        .otherMouseDragged,
    ]

    public init() {}

    public func secondsSinceMouseMoved() -> TimeInterval {
        Self.movementEvents
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
            .min() ?? .greatestFiniteMagnitude
    }
}
