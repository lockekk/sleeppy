import AppKit
import SleepyCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences = Preferences()
    private let history = SleepHistory()
    private var statusItem: StatusItemController!
    private var driver: SleepDriver!
    private var preferencesWindow: PreferencesWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = StatusItemController(history: history)
        driver = SleepDriver(
            configProvider: { [preferences] in preferences.config },
            history: history
        )

        driver.onPhaseChange = { [weak statusItem] phase in
            statusItem?.render(phase)
        }
        driver.onSleepFailure = { [weak self] error in
            self?.presentSleepFailure(error)
        }
        statusItem.onToggle = { [weak driver] in
            driver?.toggle()
        }
        statusItem.onCancel = { [weak driver] in
            driver?.cancel()
        }
        statusItem.onOpenPreferences = { [weak self] in
            self?.showPreferences()
        }
    }

    private func showPreferences() {
        if preferencesWindow == nil {
            preferencesWindow = PreferencesWindowController(preferences: preferences) { [weak self] in
                // A timing change mid-countdown would move a deadline the user
                // is already watching, so it only takes effect on the next arm.
                // Cancelling here keeps that rule honest and visible.
                self?.driver.cancel()
            }
        }
        preferencesWindow?.show()
    }

    private func presentSleepFailure(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Sleepy couldn’t put this Mac to sleep."
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        // An accessory app is never frontmost, so the alert would otherwise
        // open behind whatever the user is looking at.
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    /// An accessory app has no windows keeping it alive, and quitting when the
    /// preferences window closes would take the status item with it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
