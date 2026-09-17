import Foundation
import QuartzCore

/// Watches for the wake nobody asked for.
///
/// A knocked desk or a brushed trackpad wakes a Mac exactly the way a person
/// does, and the machine then sits there awake all night. The difference only
/// shows up afterwards: a person carries on touching the thing, a knock does
/// not. So after a wake that could have been accidental this waits out a
/// cooldown, and if nothing at all is touched in that time it asks for sleep
/// again. Any input — a key, a click, a nudge of the mouse — calls it off for
/// good, because a person is evidently here.
///
/// Anything else that puts the machine to sleep first, whether that is the
/// Apple menu, `pmset`, or the system's own idle sleep, simply ends the watch.
/// The next wake starts a fresh one.
public final class WakeWatcher {
    public struct Config: Equatable {
        /// Off unless the user turns it on. A Mac that sleeps without being
        /// clicked is a surprise the first time, however welcome afterwards.
        public var isEnabled: Bool
        /// How long the machine has to sit untouched before it goes back.
        public var cooldown: TimeInterval
        /// Whether a live remote login calls the watch off.
        ///
        /// Somebody working over SSH touches no keyboard this Mac can see —
        /// `InputActivityMonitoring` reads hardware only, on purpose — so
        /// without this the watch reads a machine in active use as an
        /// abandoned one and sleeps on them mid-command.
        public var protectsRemoteSessions: Bool

        public init(
            isEnabled: Bool,
            cooldown: TimeInterval,
            protectsRemoteSessions: Bool = true
        ) {
            self.isEnabled = isEnabled
            self.cooldown = cooldown
            self.protectsRemoteSessions = protectsRemoteSessions
        }

        public static let `default` = Config(
            isEnabled: false, cooldown: 10, protectsRemoteSessions: true)
    }

    /// The events that did the waking land around the notification rather than
    /// before it, and a knocked mouse keeps rolling for a moment afterwards.
    /// Input this close to the start of the watch is the wake itself, not a
    /// person, and counting it would mean the watch never survived its own
    /// first second.
    private static let wakeEventGrace: TimeInterval = 1.5

    /// How long something has to hold sleep off before it counts as work.
    ///
    /// Three seconds, against a blip measured at one. A backup, an export or a
    /// download lasts minutes and clears this without noticing; the assertions
    /// that come and go with a wake do not.
    private static let workGrace: TimeInterval = 3

    private let configProvider: () -> Config
    private let reasonReader: WakeReasonReading
    private let input: InputActivityMonitoring
    private let remote: RemoteSessionDetecting
    private let assertions: SleepAssertionReading
    private let tickInterval: TimeInterval
    private let now: () -> TimeInterval

    private var timer: Timer?
    /// All nil unless a watch is running. The config is the snapshot taken at
    /// wake, so a preference edited mid-watch cannot move the rules underneath
    /// a sequence already running.
    private var startedAt: TimeInterval?
    private var cooldownEnd: TimeInterval?
    private var activeConfig: Config?
    /// When the work now in progress was first seen, or nil when the machine is
    /// idle. Cleared the moment nothing is holding sleep off, so only a
    /// *continuous* hold ever reaches `workGrace`.
    private var workSeenSince: TimeInterval?

    /// The machine has slept and the screen has not come back on since.
    ///
    /// This is the whole difference between a wake and a screen that merely
    /// timed out while somebody sat in front of it, and `screensDidWake()`
    /// turns on it. Set when the system sleeps, cleared by the first screen
    /// wake after that — so the second nudge of an evening, with no sleep in
    /// between, arms nothing.
    private var awaitingFirstScreenWake = false

    /// The cooldown ran out untouched: put the machine back to sleep.
    public var onSleepRequested: (() -> Void)?
    /// Seconds left of the current watch, or nil when nothing is being watched.
    public var onWatchChange: ((TimeInterval?) -> Void)?

    public init(
        configProvider: @escaping () -> Config,
        reasonReader: WakeReasonReading = IOKitWakeReasonReader(),
        input: InputActivityMonitoring = SystemInputActivityMonitor(),
        remote: RemoteSessionDetecting = SystemRemoteSessionMonitor(),
        assertions: SleepAssertionReading = SystemSleepAssertionMonitor(),
        // A cooldown is measured in minutes, so a second of resolution is
        // plenty — and a machine everybody has left alone should not be woken
        // ten times a second to be asked about it.
        tickInterval: TimeInterval = 1,
        // Monotonic, and it stops while the machine is asleep. A watch never
        // spans a sleep anyway, since going to sleep ends it.
        now: @escaping () -> TimeInterval = { CACurrentMediaTime() }
    ) {
        self.configProvider = configProvider
        self.reasonReader = reasonReader
        self.input = input
        self.remote = remote
        self.assertions = assertions
        self.tickInterval = tickInterval
        self.now = now
    }

    deinit {
        timer?.invalidate()
    }

    /// What the last wake was attributed to. Kept for the menu's tooltip and
    /// for making sense of the feature not firing on an unfamiliar Mac.
    public private(set) var lastWakeReason: WakeReason = .unknown

    public var isWatching: Bool { cooldownEnd != nil }

    public var remaining: TimeInterval? {
        guard let cooldownEnd else { return nil }
        return max(0, cooldownEnd - now())
    }

    /// Call when the machine wakes.
    public func systemDidWake() {
        stopWatching()

        let config = configProvider()
        let reason = reasonReader.wakeReason()
        lastWakeReason = reason

        guard config.isEnabled, config.cooldown > 0, reason.mayBeAccidental else { return }
        // Somebody is already working from elsewhere. This Mac is in use,
        // whatever the desk it sits on looks like, so there is nothing here to
        // watch for — start no watch at all rather than one that would only be
        // called off a second later.
        if config.protectsRemoteSessions, !remote.activeRemoteSessions().isEmpty { return }
        // Deliberately *not* asking whether the machine is busy here. A wake is
        // the noisiest moment there is for sleep assertions — drivers, the
        // window server and power management all take one out and drop it again
        // within a second or two — and refusing to start on that noise means
        // never starting at all. Work that is real is still there at the first
        // tick, which is where the question gets asked.

        let start = now()
        activeConfig = config
        startedAt = start
        cooldownEnd = start + config.cooldown
        publish()
        startTimer()
    }

    /// Call when the screen comes on, which on this hardware is not the same
    /// event as the machine waking.
    ///
    /// A Mac with maintenance wakes — this one has several an hour — spends
    /// much of the night in DarkWake: awake, screen off, nobody notified.
    /// Nudging the mouse then does not wake it, it *promotes* it, and the log
    /// says so in as many words:
    ///
    ///     19:39:43  DarkWake from Deep Idle … rtc/Maintenance
    ///     20:03:26  Wake — DarkWake to FullWake … due to HID Activity
    ///
    /// `NSWorkspace.didWakeNotification` means the system woke from sleep, and
    /// a promotion is not that: it fired back at 19:39 against a maintenance
    /// wake, which is correctly not watched, and nothing at all fired at 20:03.
    /// Measured over two days, every promoted wake went unslept — 0 of 5,
    /// against 2 of 4 direct wakes — and the Mac sat awake for up to 224
    /// minutes until somebody clicked the moon.
    ///
    /// The screen coming on is the event that was missing. It is not enough on
    /// its own, though: it also fires when the display has merely timed out in
    /// front of somebody who is still there, and arming on that would sleep a
    /// Mac being read from. Hence the flag — the screen must be coming back
    /// from an actual sleep, not from its own idle timer.
    public func screensDidWake() {
        guard awaitingFirstScreenWake else { return }
        // Spent either way. The screen is on now, so whatever comes next is a
        // display timeout in front of somebody, not a machine coming back.
        awaitingFirstScreenWake = false
        // A direct wake posts both notifications, and this one arrives second.
        // Starting over on it would push a deadline the menu bar is already
        // counting down, so a watch that is running is left to finish.
        guard !isWatching else { return }
        systemDidWake()
    }

    /// Call when the machine is going to sleep, whoever asked for it. A sleep
    /// that arrives by any other route is a fine outcome — it is the outcome
    /// this was working towards — so the watch just ends.
    public func systemWillSleep() {
        stopWatching()
        awaitingFirstScreenWake = true
    }

    /// Call when the user takes the wheel, e.g. arms a sleep of their own.
    public func cancel() {
        stopWatching()
    }

    /// One step of the watch. Internal rather than private so the tests can
    /// drive it with a fake clock instead of waiting out real minutes.
    func tick() {
        guard let startedAt, let cooldownEnd else { return }
        let timestamp = now()

        // The monitor reports the age of the last input, so an age younger than
        // the watch itself means something was touched *during* it. That is a
        // person, and it ends the matter.
        if input.secondsSinceAnyInput() + Self.wakeEventGrace < timestamp - startedAt {
            stopWatching()
            return
        }

        // Asked every tick and not only at wake: a session that connects during
        // the cooldown is somebody arriving, and cutting them off is the exact
        // thing this is here to avoid. The cost is one IOKit read a second,
        // against the sixteen event-source reads the line above already makes.
        if activeConfig?.protectsRemoteSessions == true,
           !remote.activeRemoteSessions().isEmpty {
            stopWatching()
            return
        }

        // The machine being busy, asked once the wake's own noise has cleared.
        // A backup that starts during the cooldown is the commonest way this
        // collides with work at all, since wake-triggered backups and syncs
        // begin seconds after the wake being watched.
        //
        // Work has to *last* to count. `runningboardd` takes out a
        // `PreventUserIdleSystemSleep` on behalf of whichever background network
        // service woke up with the Mac and drops it again a second later,
        // traced on this machine on 2026-09-17:
        //
        //     18:22:24  Wake … USB2_wake … /UserActivity Assertion
        //     18:22:34  runningboardd  …nsurlsessiond…:com.apple.CFNetwork.StorageDB
        //     18:22:35  gone again
        //
        // One tick against that ended the watch for good, ten seconds into a
        // thirty-second cooldown — a countdown that reached 0:20 and vanished
        // with nobody touching anything. The cycle before it was `akd` rather
        // than `nsurlsessiond`, so these are named after whatever service is
        // waking; excusing them by name the way `Handoff` is excused would last
        // until the next one.
        if timestamp - startedAt >= Self.wakeEventGrace, !workInProgress().isEmpty {
            let since = workSeenSince ?? timestamp
            workSeenSince = since
            if timestamp - since >= Self.workGrace {
                stopWatching()
                return
            }
            // Too early to call it work, and too early to sleep through it
            // either. The deadline does not move, so a blip that lands at the
            // end of a cooldown costs the sleep the length of the blip.
            publish()
            return
        }
        workSeenSince = nil

        guard timestamp >= cooldownEnd else {
            publish()
            return
        }

        // Untouched for the whole cooldown. Stop before asking, so a sleep that
        // takes its time cannot be requested twice.
        stopWatching()
        onSleepRequested?()
    }

    /// What the machine says it is busy with, bookkeeping stripped out.
    ///
    /// Every other check in here asks whether a *person* is present. This is
    /// the only one that asks whether the *computer* is working: a backup, an
    /// export, a download or a screen-sharing session holds a sleep assertion
    /// and touches no keyboard, so without this they all read as an abandoned
    /// Mac. macOS honours these for its own idle sleep; the forced sleep this
    /// asks for goes straight past them, exactly as it does past the
    /// remote-login assertion, so the question is asked here or nowhere.
    private func workInProgress() -> [SleepAssertion] {
        assertions.sleepPreventingAssertions().filter { !$0.isSystemBookkeeping }
    }

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: tickInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        // .common so an open menu or a dragged window cannot stall the watch.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopWatching() {
        timer?.invalidate()
        timer = nil

        let wasWatching = isWatching
        startedAt = nil
        cooldownEnd = nil
        activeConfig = nil
        workSeenSince = nil
        if wasWatching { publish() }
    }

    private func publish() {
        onWatchChange?(remaining)
    }
}
