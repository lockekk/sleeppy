import AppKit
import SleepyCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences = Preferences()
    private let history = SleepHistory()
    private let remoteSessions: RemoteSessionDetecting = SystemRemoteSessionMonitor()
    private var statusItem: StatusItemController!
    private var driver: SleepDriver!
    private var wakeWatcher: WakeWatcher!
    private var preferencesWindow: PreferencesWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = StatusItemController(history: history)
        driver = SleepDriver(
            configProvider: { [preferences] in preferences.config },
            // Chosen once, here: switching route is a test, and a test wants a
            // relaunch anyway.
            sleeper: preferences.sleepMethod.makeSleeper(),
            history: history
        )
        wakeWatcher = WakeWatcher(configProvider: { [preferences] in preferences.wakeConfig })
        observePowerNotifications()

        driver.onPhaseChange = { [weak statusItem] phase in
            statusItem?.render(phase)
        }
        driver.onSleepFailure = { [weak self] error in
            self?.presentSleepFailure(error)
        }
        wakeWatcher.onSleepRequested = { [weak driver] in
            // Into the normal sequence rather than straight to `pmset`, so an
            // automatic sleep gets the same stillness check, the same history
            // entry, and the same last chance to pause it as a clicked one.
            driver?.arm()
        }
        statusItem.onToggle = { [weak self] in
            guard let self else { return }
            // Only an arming click is worth asking about. Pausing or resuming
            // a sequence already under way disconnects nobody, and a prompt on
            // every click would be unusable.
            if case .idle = self.driver.phase, !self.confirmSleepWithRemoteSessions() { return }
            // A click is input, so the watch would call itself off within the
            // second anyway — but the user taking the wheel should not depend
            // on a tick landing first.
            self.wakeWatcher.cancel()
            self.driver.toggle()
        }
        statusItem.onCancel = { [weak self] in
            self?.wakeWatcher.cancel()
            self?.driver.cancel()
        }
        statusItem.onOpenPreferences = { [weak self] in
            self?.showPreferences()
        }
    }

    /// The wake is what starts a watch; the sleep is what ends one, whichever
    /// route it arrived by — the Apple menu, `pmset`, or macOS itself deciding
    /// the machine has been idle long enough.
    private func observePowerNotifications() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(systemDidWake),
                           name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(systemWillSleep),
                           name: NSWorkspace.willSleepNotification, object: nil)
    }

    @objc private func systemDidWake() {
        wakeWatcher.systemDidWake()
    }

    @objc private func systemWillSleep() {
        wakeWatcher.systemWillSleep()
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

    /// Asks before a click cuts off somebody working from elsewhere, and
    /// returns whether to go ahead.
    ///
    /// Only the click path asks. The wake watcher faces the same hazard and
    /// answers it by standing down silently — a machine nobody is sitting at
    /// has nobody to answer a dialog either.
    private func confirmSleepWithRemoteSessions() -> Bool {
        guard preferences.protectRemoteSessions else { return true }
        let sessions = remoteSessions.activeRemoteSessions()
        guard !sessions.isEmpty else { return true }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = sessions.count == 1
            ? "Someone is logged in to this Mac remotely."
            : "\(sessions.count) people are logged in to this Mac remotely."
        alert.informativeText = Self.disconnectionWarning(for: sessions)

        alert.addButton(withTitle: "Sleep Anyway")
        alert.addButton(withTitle: "Cancel")
        // Cancel takes the Return key as well as Escape. Sleeping is the
        // destructive answer here, so it should not be the one a reflex picks.
        alert.buttons[0].keyEquivalent = ""
        alert.buttons[1].keyEquivalent = "\r"

        // An accessory app is never frontmost, so the alert would otherwise
        // open behind whatever the user is looking at.
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Names the hosts when they are known. The power-assertion fallback knows
    /// a session exists without knowing where from, so an empty host is not
    /// dressed up as one.
    private static func disconnectionWarning(for sessions: [RemoteSession]) -> String {
        let hosts = sessions.map(\.host).filter { !$0.isEmpty }
        guard !hosts.isEmpty else {
            return "Sleeping now will disconnect them."
        }
        return "Sleeping now will disconnect \(ListFormatter.localizedString(byJoining: hosts))."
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
