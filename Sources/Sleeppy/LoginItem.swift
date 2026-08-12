import Foundation
import ServiceManagement

/// Launch-at-login, backed by `SMAppService`.
///
/// The registration lives in the system's Login Items, not in a preference of
/// ours, so `isEnabled` always reads the real state — including the user
/// switching it off in System Settings behind our back.
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// `SMAppService` needs a signed bundle with a stable identifier, so this
    /// fails on an unsigned local build. That is worth surfacing rather than
    /// swallowing — a checkbox that silently does nothing is worse than one
    /// that says why.
    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
