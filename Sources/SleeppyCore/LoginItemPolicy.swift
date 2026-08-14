import Foundation

/// Where the system's login item actually stands.
///
/// `SMAppService.Status` has four values and the checkbox has two, so something
/// has to decide the mapping. It lives here rather than in the AppKit shell
/// because getting it wrong is invisible — the failure is a checkbox that
/// silently returns to where it was — and because a state nobody can reach in a
/// test is a state nobody checks.
public enum LoginItemState: Equatable {
    /// Registered and running at login.
    case on
    /// Not registered. The ordinary "off".
    case off
    /// Registered, but macOS wants the user to allow it in System Settings
    /// before it will run. `register()` does **not** throw in this case, so
    /// nothing tells the app about it except this status.
    case needsApproval
    /// No login item to register: an unsigned build, or a bundle macOS cannot
    /// find. Nothing the user can do from inside the app.
    case unavailable
}

/// What the Preferences checkbox should show, and what to say about it.
public enum LoginItemPolicy {
    public struct Presentation: Equatable {
        /// Where the checkbox belongs after reading the system.
        public let isChecked: Bool
        /// Title of the explanation to raise, or nil to stay quiet.
        public let alertTitle: String?
        /// The body, which never names a cause this cannot know.
        public let alertBody: String?
        /// Whether to offer a button into System Settings ▸ Login Items.
        public let offersSettings: Bool

        public init(
            isChecked: Bool,
            alertTitle: String? = nil,
            alertBody: String? = nil,
            offersSettings: Bool = false
        ) {
            self.isChecked = isChecked
            self.alertTitle = alertTitle
            self.alertBody = alertBody
            self.offersSettings = offersSettings
        }
    }

    /// Reading the box on launch, or after the system changed underneath us.
    /// Says nothing — a window opening is not the moment to raise an alert
    /// about a setting the user has not touched.
    public static func onDisplay(_ state: LoginItemState) -> Presentation {
        Presentation(isChecked: state == .on || state == .needsApproval)
    }

    /// Reading it straight after the user ticked or unticked it.
    ///
    /// - Parameters:
    ///   - wanted: what the user asked for by clicking.
    ///   - state: what the system says afterwards.
    ///   - failure: the error `register()`/`unregister()` threw, if it did.
    ///     Its own wording is used as-is; the app has no way to know why
    ///     ServiceManagement refused and should not invent one.
    public static func afterToggle(
        wanted: Bool,
        state: LoginItemState,
        failure: String? = nil
    ) -> Presentation {
        if let failure {
            // The checkbox goes wherever the system actually is, which is the
            // only honest place for it after a refusal.
            return Presentation(
                isChecked: state == .on || state == .needsApproval,
                alertTitle: "Couldn’t change the login item.",
                alertBody: failure
            )
        }

        switch (wanted, state) {
        case (true, .needsApproval):
            // The silent failure this whole type exists for: registration
            // succeeded, nothing threw, and the box would otherwise spring back
            // to off with no word about why.
            return Presentation(
                isChecked: true,
                alertTitle: "macOS needs to approve this.",
                alertBody: "Sleeppy is set to open at login, but it won’t start "
                    + "until you allow it in System Settings ▸ General ▸ Login Items.",
                offersSettings: true
            )
        case (true, .unavailable):
            return Presentation(
                isChecked: false,
                alertTitle: "Couldn’t change the login item.",
                alertBody: "macOS has no login item registered for this copy of "
                    + "Sleeppy."
            )
        case (true, .on), (false, .off):
            // Asked for and granted.
            return Presentation(isChecked: state == .on)
        default:
            // Anything else — asked to turn it off and it is still on, or a
            // state that arrived from somewhere else — shows the truth without
            // commentary. The system is the record, not our intent.
            return Presentation(isChecked: state == .on || state == .needsApproval)
        }
    }
}
