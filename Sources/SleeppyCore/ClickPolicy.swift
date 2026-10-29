import Foundation

/// What a click on the status item turns into.
public enum ClickAction: Equatable {
    case arm
    case pause
    case resume
    /// Lets go of Keep Awake and stops there. The cup goes back to being the
    /// moon, and sleeping the Mac is the next click's business.
    case cancelKeepAwake
    /// The gesture means nothing where it landed: the first click of a double
    /// click when a double click is what starts a sleep, or the second click of
    /// one when a single click already did.
    case ignore
}

/// Reads a click as an action, from the phase it lands in and how far the
/// gesture has got.
///
/// A click on the moon is the whole interface and means something different at
/// every point of a sequence, so the rule lives here rather than in the AppKit
/// shell, where nothing can drive it without a synthesised click.
public enum ClickPolicy {
    /// - Parameters:
    ///   - clickCount: `NSEvent.clickCount` — 1 for the first click of a
    ///     gesture, 2 for the second, and up from there.
    ///   - requiresDoubleClick: the user's "Double-click to sleep" setting.
    ///   - keepingAwake: whether Keep Awake is on, which is whether the item is
    ///     showing the cup.
    public static func action(
        phase: SleepPhase,
        clickCount: Int,
        requiresDoubleClick: Bool,
        keepingAwake: Bool
    ) -> ClickAction {
        // Starting a sleep is the only thing the setting governs, and the only
        // thing a slip of the finger has any business being unable to do.
        let starts = requiresDoubleClick ? clickCount == 2 : clickCount == 1

        switch phase {
        case .idle:
            // A click on the cup used to go straight past it to a sleep, which
            // read as the click ignoring what the item was showing. It lets go
            // of Keep Awake instead, and a sleep is one more click on the moon.
            //
            // It takes the same gesture a sleep does, so the second click of a
            // double click can never be the sleep: with the setting off it
            // reaches the moon as a count of 2, which starts nothing, and with
            // it on the first click does nothing and the second cancels.
            if keepingAwake { return starts ? .cancelKeepAwake : .ignore }
            return starts ? .arm : .ignore

        case .paused:
            // Picking a held sequence back up is starting the sleep again, so
            // it asks the same gesture of the user rather than being a way back
            // in that one stray click still opens.
            return starts ? .resume : .ignore

        case .counting, .settling:
            // Pausing is one click always, whatever the setting says. It is the
            // way out of a sleep already coming, and asking for a second click
            // to stop one is exactly the wrong way round.
            //
            // With the setting on, a double click here therefore pauses on the
            // first click and resumes on the second — it lands in `.paused`
            // above — so the sequence carries on. That is the right answer for
            // a gesture that means "sleep" to a machine already going to sleep.
            return clickCount == 1 ? .pause : .ignore

        // The request is already with the system; no click can call it back.
        case .sleeping:
            return .ignore
        }
    }
}
