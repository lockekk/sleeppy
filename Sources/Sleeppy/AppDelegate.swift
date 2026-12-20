import AppKit
import SleeppyCore
import os

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences = Preferences()
    private var statusItem: StatusItemController!
    private var screenCountdown = ScreenOffCountdown()
    private var screenTimer: Timer?
    private let mouse = SystemMouseActivityMonitor()
    private var driver: SleepDriver!
    private var wakeWatcher: WakeWatcher!
    private var wakeOnLANWatcher: WakeOnLANWatcher!
    private var powerObserver: SystemPowerObserver?
    /// The other direction: holding the Mac awake rather than sleeping it. Off
    /// on ordinary launches — a Mac that silently refuses to sleep after
    /// a restart, with nobody left to remember why, is the failure this app
    /// exists to prevent. Whether it lets the screen go dark is remembered,
    /// though: that is how somebody likes it held, not a hold.
    private lazy var keepAwake = KeepAwake(
        letsDisplaySleep: preferences.keepAwakeLetsDisplaySleep)
    private var preferencesWindow: PreferencesWindowController?
    /// Timing handed in by `Sleeppy sleep --countdown … --quiet …`, in force for
    /// one sequence only. Nil the rest of the time, which is every click.
    private var configOverride: SleepCoordinator.Config?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // What the sleep history logged before it was taken out. Clear History
        // went with it and was the only way to delete this, so it goes here.
        UserDefaults.standard.removeObject(forKey: "sleepHistory")

        statusItem = StatusItemController(
            // Read per call, so the tooltip is right on the first render of the
            // session and follows the setting from then on.
            requiresDoubleClick: { [preferences] in preferences.doubleClickToSleep },
            keepAwakeDuration: preferences.keepAwakeDuration,
            keepAwakeLetsDisplaySleep: keepAwake.letsDisplaySleep
        )
        driver = SleepDriver(
            configProvider: { [weak self] in
                guard let self else { return SleepCoordinator.Config.default }
                return self.configOverride ?? self.preferences.config
            },
            // Chosen once, here: switching route is a test, and a test wants a
            // relaunch anyway.
            sleeper: preferences.sleepMethod.makeSleeper(),
            protectsRemoteSessions: { [preferences] in preferences.protectRemoteSessions }
        )
        wakeWatcher = WakeWatcher(configProvider: { [preferences] in preferences.wakeConfig })
        observePowerNotifications()
        wakeOnLANWatcher = WakeOnLANWatcher(
            isEnabled: { [preferences] in preferences.keepAwakeAfterWakeOnLAN })
        wakeOnLANWatcher.onMagicPacket = { [weak self] in
            guard let self else { return }
            self.changeKeepAwake {
                let log = Logger(subsystem: "Sleeppy", category: "wake-on-lan")
                do {
                    try $0.turnOnAfterRemoteWake()
                    log.notice("PreventSystemSleep active indefinitely")
                } catch {
                    log.error("Remote wake assertion failed: \(error.localizedDescription, privacy: .public)")
                    throw error
                }
            }
        }
        powerObserver = SystemPowerObserver { [weak self] in
            self?.wakeOnLANWatcher.systemDidWake()
        }

        driver.onPhaseChange = { [weak self, weak statusItem] phase in
            if phase != .idle { self?.cancelScreenOff() }
            statusItem?.render(phase)
            // Back to idle is the end of the sequence however it ended, so a
            // one-off timing from the command line cannot leak into the next
            // click.
            if case .idle = phase { self?.configOverride = nil }
        }
        driver.onSleepFailure = { [weak self] error in
            self?.presentSleepFailure(error)
        }
        driver.confirmSleepWithRemoteSessions = { [weak self] sessions in
            self?.confirmSleep(over: sessions) ?? false
        }
        wakeWatcher.onWatchChange = { [weak statusItem] remaining in
            // A sleep nobody asked for should be visible while it is coming,
            // not only in the five seconds at the end of it.
            statusItem?.renderWatch(remaining)
        }
        wakeWatcher.onSleepRequested = { [weak self, weak driver] in
            // Into the normal sequence rather than straight to `pmset`, so an
            // automatic sleep gets the same stillness check, the same last
            // chance to pause it and the same remote-session question as a
            // clicked one. The watch stands down while anybody is logged in
            // remotely, so the question only comes up for somebody who
            // connects in the last few seconds — and a dialog left unanswered
            // on an empty desk keeps the Mac awake, which is the right way to
            // be wrong.
            guard driver?.arm() == true else { return }
            // Belt and braces: the watch stands down while anything holds sleep
            // off, this assertion included, so it should never reach here with
            // the switch on.
            self?.keepAwake.turnOff()
        }
        statusItem.onScreenOff = { [weak self] in self?.startScreenOff() }
        statusItem.onCancelScreenOff = { [weak self] in self?.cancelScreenOff() }
        statusItem.onClick = { [weak self] clickCount in
            guard let self else { return }
            self.perform(ClickPolicy.action(
                phase: self.driver.phase,
                clickCount: clickCount,
                // Read per click rather than held, so the setting takes effect
                // the moment it is ticked.
                requiresDoubleClick: self.preferences.doubleClickToSleep,
                keepingAwake: self.keepAwake.isOn
            ))
        }
        statusItem.onToggle = { [weak self] in
            guard let self else { return }
            // The menu item says what it does and takes a deliberate selection
            // to reach, so it acts on one activation whatever the setting is.
            // Over the cup it still says Sleep Now and means it: Keep Awake is
            // let go on the way, as it is for any sleep `perform` arms.
            self.perform(ClickPolicy.action(
                phase: self.driver.phase, clickCount: 1, requiresDoubleClick: false,
                keepingAwake: false))
        }
        statusItem.onCancel = { [weak self] in
            self?.wakeWatcher.cancel()
            self?.driver.cancel()
        }
        keepAwake.onChange = { [weak self] state in
            guard let self else { return }
            self.statusItem.renderKeepAwake(
                state, letsDisplaySleep: self.keepAwake.letsDisplaySleep)
        }
        statusItem.onToggleKeepAwake = { [weak self] in
            self?.changeKeepAwake { try $0.toggle() }
        }
        statusItem.onKeepAwakeFor = { [weak self] duration in
            self?.changeKeepAwake { try $0.turnOn(for: duration) }
        }
        statusItem.onTurnOffKeepAwake = { [weak self] in
            self?.keepAwake.turnOff()
        }
        statusItem.onToggleLetsDisplaySleep = { [weak self] in
            self?.toggleLetsDisplaySleep()
        }
        statusItem.onKeepAwakeDurationChange = { [preferences] duration in
            preferences.keepAwakeDuration = duration
        }
        statusItem.onOpenPreferences = { [weak self] in
            self?.showPreferences()
        }

        // A live update can explicitly hand over a WoL hold while the
        // old copy still owns it. Never persist the request across launches.
        if ProcessInfo.processInfo.environment["SLEEPPY_HANDOFF_INDEFINITE"] == "1",
           SystemSleepAssertionMonitor().sleepPreventingAssertions().contains(where: {
               $0.owner == "Sleeppy" && $0.name == KeepAwake.assertionReason
                   && $0.type == "PreventSystemSleep"
           }) {
            wakeOnLANWatcher.onMagicPacket?()
        }
    }

    /// Moves the Caffeine switch, and calls off anything that was already
    /// heading for a sleep if it is now on — indefinitely or for a while.
    ///
    /// The assertion alone would very nearly do it — the wake watch asks what
    /// is holding sleep off and would find this one — but a countdown already
    /// running answers to nobody's assertions, and watching one tick down after
    /// ticking "Keep Awake" would be absurd.
    private func changeKeepAwake(_ change: (KeepAwake) throws -> Void) {
        do {
            try change(keepAwake)
        } catch {
            presentKeepAwakeFailure(error)
            return
        }
        guard keepAwake.isOn else { return }
        wakeWatcher.cancel()
        driver.cancel()
    }

    /// Allow Display Auto Off, remembered once it has taken. Nothing to call off
    /// here: it never turns the switch on, and a switch already on has called
    /// everything off already.
    private func toggleLetsDisplaySleep() {
        let lets = !keepAwake.letsDisplaySleep
        do {
            try keepAwake.setLetsDisplaySleep(lets)
        } catch {
            // Only taking the display back can fail, and the Mac is still kept
            // awake when it does, so "could not keep this Mac awake" would be
            // wrong about the one thing that matters.
            presentKeepAwakeFailure(error, message: "Sleeppy could not keep the display on.")
            return
        }
        preferences.keepAwakeLetsDisplaySleep = lets
    }

    /// Carries out what a click meant.
    ///
    /// Every click ends the wake watch, including the ones that do nothing else
    /// — the first click of a double click is still somebody at the machine. A
    /// click is input, so the watch would call itself off within the second
    /// anyway, but the user taking the wheel should not wait on a tick.
    private func perform(_ action: ClickAction) {
        wakeWatcher.cancel()

        switch action {
        case .ignore:
            break
        case .cancelKeepAwake:
            keepAwake.turnOff()
        case .arm:
            // The driver asks about remote sessions first, and declining
            // leaves everything as it was — Keep Awake included.
            guard driver.arm() else { return }
            // Asking for a sleep is the one thing that outranks the switch. A
            // forced sleep goes straight past the assertion anyway, so leaving
            // it held would only mean waking up to a Mac still refusing to
            // doze, with the menu item explaining why nobody read it.
            keepAwake.turnOff()
        case .pause:
            driver.pause()
        case .resume:
            driver.resume()
        }
    }

    // MARK: - The command line, arriving as a URL

    /// `Sleeppy sleep` and `Sleeppy cancel` reach the app here.
    ///
    /// The CLI hands the request over rather than sleeping in its own process,
    /// so there is one countdown rather than two racing, the menu bar shows it
    /// coming, and the sleep happens inside the signed bundle — which is the
    /// only place the sandbox grant that makes `IOPMSleepSystem` work applies.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == CommandLineRunner.urlScheme {
            handle(url)
        }
    }

    private func handle(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }

        switch url.host {
        case "sleep":
            // Set before arming, since arming is what reads it.
            let previousOverride = configOverride
            configOverride = Self.config(
                countdown: value("countdown"),
                quiet: value("quiet"),
                preferences: preferences
            )
            // Arm rather than toggle: `sleep` means sleep. Toggling would make
            // a second invocation pause the first one's countdown, which reads
            // as the command having silently done nothing.
            //
            // `--yes` was already answered on the other side, where the refusal
            // could be an exit code, so the sessions open now count as agreed
            // to. Without it the dialog still comes up: this URL can be typed
            // by hand, and a hand-typed one deserves the question.
            guard driver.arm(acknowledgingRemoteSessions: value("yes") == "1") else {
                // Declined: nothing armed, so nothing will reach idle to clear
                // the override, and it must not leak into the next click.
                configOverride = previousOverride
                return
            }
            wakeWatcher.cancel()

        case "cancel":
            wakeWatcher.cancel()
            driver.cancel()

        default:
            break
        }
    }

    /// Clamped here as well as in the parser. The parser guards the CLI; this
    /// guards the URL, which anything on the machine can open with a hand-typed
    /// countdown of a million seconds.
    private static func config(
        countdown: String?,
        quiet: String?,
        preferences: Preferences
    ) -> SleepCoordinator.Config {
        func clamped(
            _ raw: String?,
            _ range: ClosedRange<TimeInterval>,
            _ fallback: TimeInterval
        ) -> TimeInterval {
            guard let raw, let value = TimeInterval(raw), value.isFinite else { return fallback }
            return min(max(value, range.lowerBound), range.upperBound)
        }
        return SleepCoordinator.Config(
            countdown: clamped(countdown, Preferences.countdownRange, preferences.countdownSeconds),
            quiet: clamped(quiet, Preferences.quietRange, preferences.quietSeconds)
        )
    }

    /// The wake is what starts a watch; the sleep is what ends one, whichever
    /// route it arrived by — the Apple menu, `pmset`, or macOS itself deciding
    /// the machine has been idle long enough.
    private func startScreenOff() {
        guard driver.phase == .idle, screenTimer == nil else { return }
        wakeWatcher.cancel()
        screenCountdown.start(now: ProcessInfo.processInfo.systemUptime, config: preferences.config)
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.tickScreenOff()
        }
        screenTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        tickScreenOff()
    }

    @objc private func cancelScreenOff() {
        guard let screenTimer else { return }
        screenTimer.invalidate()
        self.screenTimer = nil
        screenCountdown.cancel()
        statusItem.renderScreenOff(nil)
    }

    private func tickScreenOff() {
        guard let remaining = screenCountdown.tick(
            now: ProcessInfo.processInfo.systemUptime, mouseIdle: mouse.secondsSinceMouseMoved()
        ) else { return }
        if remaining > 0 {
            statusItem.renderScreenOff(remaining)
            return
        }
        // Stop observing movement before the request so a wake cannot re-arm it.
        cancelScreenOff()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        process.terminationHandler = { task in
            guard task.terminationStatus != 0 else { return }
            DispatchQueue.main.async {
                Self.screenOffFailed("pmset exited with status \(task.terminationStatus).")
            }
        }
        do {
            try process.run()
        } catch {
            Self.screenOffFailed(error.localizedDescription)
        }
    }

    private static func screenOffFailed(_ detail: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn’t turn off the screen"
        alert.informativeText = detail
        alert.runModal()
    }

    private func observePowerNotifications() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(cancelScreenOff),
                           name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(systemDidWake),
                           name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(systemWillSleep),
                           name: NSWorkspace.willSleepNotification, object: nil)
        // The screen, separately from the machine. On a Mac that takes
        // maintenance wakes all night, a mouse nudge often promotes a DarkWake
        // to a full one rather than waking anything, and only this fires for
        // that. WakeWatcher decides whether it counts; see screensDidWake().
        center.addObserver(self, selector: #selector(screensDidWake),
                           name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    @objc private func systemDidWake() {
        // First, so a hold that ran out while the lid was shut is not still
        // there when the watch asks what is holding sleep off.
        keepAwake.checkExpiry()
        wakeWatcher.systemDidWake()
    }

    @objc private func screensDidWake() {
        wakeWatcher.screensDidWake()
    }

    @objc private func systemWillSleep() {
        cancelScreenOff()
        wakeWatcher.systemWillSleep()
        wakeOnLANWatcher.stop()
        keepAwake.systemWillSleep()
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

    /// Asks before a sleep cuts off somebody working from elsewhere, and
    /// returns whether to go ahead. The driver decides when to ask — on arming,
    /// on resuming, and at the last moment before sleeping — and only ever
    /// about somebody the user has not already agreed to.
    private func confirmSleep(over sessions: [RemoteSession]) -> Bool {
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

    /// Power management refusing an assertion has never been seen on this Mac,
    /// but a switch that silently does not switch is the kind of thing somebody
    /// finds out about when their Mac sleeps mid-presentation.
    private func presentKeepAwakeFailure(
        _ error: Error,
        message: String = "Sleeppy could not keep this Mac awake."
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func presentSleepFailure(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Sleeppy couldn’t put this Mac to sleep."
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
