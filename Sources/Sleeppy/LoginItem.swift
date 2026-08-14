import Foundation
import ServiceManagement
import SleeppyCore

/// Launch-at-login, backed by `SMAppService`.
///
/// The registration lives in the system's Login Items, not in a preference of
/// ours, so `state` always reads the real thing — including the user switching
/// it off in System Settings behind our back.
///
/// This type does the two things that need a live `SMAppService`: read the
/// status, and ask it to change. What either answer *means* is
/// `LoginItemPolicy`, in `SleeppyCore`, where it can be tested.
enum LoginItem {
    static var state: LoginItemState {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        case .notRegistered: return .off
        case .notFound: return .unavailable
        // A status added by some later macOS. Reported as off rather than
        // guessed at: the box unticks, which is at least true of "not running
        // at login", and nothing invents a reason for it.
        @unknown default: return .off
        }
    }

    /// `SMAppService` needs a signed bundle with a stable identifier, so this
    /// fails on an unsigned local build. That is worth surfacing rather than
    /// swallowing — a checkbox that silently does nothing is worse than one
    /// that says why.
    ///
    /// Note that success here is not the same as being on: registering a login
    /// item the user has not approved returns without throwing and leaves the
    /// status at `requiresApproval`. That case is the reason the caller reads
    /// the state again rather than trusting this to have done it.
    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    /// Opens System Settings at the pane the approval lives in.
    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
