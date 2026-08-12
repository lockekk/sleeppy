import CoreGraphics
import Foundation

/// Age of the last physical input of any kind, in seconds.
public protocol InputActivityMonitoring {
    func secondsSinceAnyInput() -> TimeInterval
}

/// Answers "has anybody touched this machine", where `MouseActivityMonitoring`
/// answers the narrower "is a hand still on the mouse".
///
/// Same event source and the same absence of permissions: it asks *when* the
/// last event of a kind arrived, never *what* it was. Watching the keyboard
/// here does not make the app an input monitor — no keystroke, modifier or
/// character is ever visible to it, only the fact that the keyboard was touched
/// at some point in the past.
public struct SystemInputActivityMonitor: InputActivityMonitoring {
    /// Every way a person can touch a Mac. `kCGAnyInputEventType` would ask the
    /// same question in one call, but it is a sentinel value that Swift's
    /// imported `CGEventType` has no case for, so the types are listed instead.
    private static let inputEvents: [CGEventType] = [
        .mouseMoved,
        .leftMouseDown, .leftMouseUp, .leftMouseDragged,
        .rightMouseDown, .rightMouseUp, .rightMouseDragged,
        .otherMouseDown, .otherMouseUp, .otherMouseDragged,
        .keyDown, .keyUp, .flagsChanged,
        .scrollWheel,
        .tabletPointer, .tabletProximity,
    ]

    public init() {}

    public func secondsSinceAnyInput() -> TimeInterval {
        // `.hidSystemState` restricts this to hardware, matching the mouse
        // monitor: a screen-sharing session moving the cursor is not somebody
        // in the room deciding the Mac should stay awake.
        Self.inputEvents
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
            .min() ?? .greatestFiniteMagnitude
    }
}
