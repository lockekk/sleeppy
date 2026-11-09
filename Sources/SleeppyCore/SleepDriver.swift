import Foundation
import QuartzCore

/// Where a background result is delivered. Exists so tests can run the
/// sleeper's completion synchronously instead of pumping a run loop.
public protocol CallbackScheduler {
    func schedule(_ work: @escaping () -> Void)
}

public struct MainQueueScheduler: CallbackScheduler {
    public init() {}
    public func schedule(_ work: @escaping () -> Void) {
        DispatchQueue.main.async(execute: work)
    }
}

/// Drives `SleepCoordinator` from a timer, reads the mouse, and calls the
/// sleeper when the coordinator says so.
///
/// It is also the one place that asks whether a sleep would cut somebody off.
/// Every route to a sleep — a click, the menu, the command line, the wake
/// watch — arrives here, and a check made only where a sleep is *asked for*
/// misses the session that connects while the countdown runs, or while a
/// sequence sits paused for an hour. So the question is put on arming, on
/// resuming, and once more at the last moment, just before the sleeper is
/// called.
///
/// The tick rate only governs how promptly stillness is noticed and how
/// smoothly the countdown animates. Deadlines come from absolute timestamps,
/// so a late or coalesced tick can never shorten the wait.
public final class SleepDriver {
    private let coordinator: SleepCoordinator
    private let configProvider: () -> SleepCoordinator.Config
    private let mouse: MouseActivityMonitoring
    private let sleeper: SystemSleeping
    private let remote: RemoteSessionDetecting
    private let protectsRemoteSessions: () -> Bool
    private let scheduler: CallbackScheduler
    private let tickInterval: TimeInterval
    private let now: () -> TimeInterval

    private var timer: Timer?

    /// The remote sessions the user has already said to sleep over, for this
    /// sequence only. Kept so the last-moment check asks about somebody new
    /// rather than putting the same question twice in ten seconds.
    private var acknowledgedSessions: [RemoteSession] = []
    /// A question is on screen. The dialog runs a modal loop that still
    /// delivers timers and clicks, and nothing should arm, resume or tick its
    /// way past an answer the user has not given yet.
    private var isAsking = false

    public var onPhaseChange: ((SleepPhase) -> Void)?
    public var onSleepFailure: ((Error) -> Void)?
    /// Asked, with everybody logged in remotely, whenever a sleep would cut off
    /// somebody the user has not yet agreed to cut off. Return true to sleep
    /// anyway. Unset means there is nobody to ask, and the answer is no.
    public var confirmSleepWithRemoteSessions: (([RemoteSession]) -> Bool)?

    public init(
        configProvider: @escaping () -> SleepCoordinator.Config,
        mouse: MouseActivityMonitoring = SystemMouseActivityMonitor(),
        // The route that ships. This default long outlived the period when
        // `pmset` was the way in, and every caller that matters passes its own
        // sleeper — the app hands over `preferences.sleepMethod.makeSleeper()`
        // and the tests inject a recorder — so it was only ever wrong in
        // principle. It is also the one route a store build still has.
        sleeper: SystemSleeping = PowerManagementSleeper(),
        remote: RemoteSessionDetecting = SystemRemoteSessionMonitor(),
        // Read per check rather than held, so the preference applies to a
        // sequence already running — turning protection *on* mid-countdown is
        // exactly when somebody wants it to take.
        protectsRemoteSessions: @escaping () -> Bool = { true },
        scheduler: CallbackScheduler = MainQueueScheduler(),
        // Fast enough to honour a 2-second quiet window to within a tenth of a
        // second, slow enough to cost nothing.
        tickInterval: TimeInterval = 0.1,
        // CACurrentMediaTime is monotonic and, unlike Date, does not jump when
        // the clock is corrected — and it stops while the machine is asleep,
        // which is exactly right for a countdown that a sleep should end.
        now: @escaping () -> TimeInterval = { CACurrentMediaTime() }
    ) {
        self.coordinator = SleepCoordinator(config: configProvider())
        self.configProvider = configProvider
        self.mouse = mouse
        self.sleeper = sleeper
        self.remote = remote
        self.protectsRemoteSessions = protectsRemoteSessions
        self.scheduler = scheduler
        self.tickInterval = tickInterval
        self.now = now
    }

    deinit {
        timer?.invalidate()
    }

    public var isArmed: Bool { coordinator.isArmed }
    public var phase: SleepPhase { coordinator.phase }

    public var isPaused: Bool {
        if case .paused = coordinator.phase { return true }
        return false
    }

    /// Arms if idle, pauses what is running, resumes what is held. This is what
    /// a click does — cancelling is the menu's job.
    public func toggle() {
        switch coordinator.phase {
        case .idle: arm()
        case .counting, .settling: pause()
        case .paused: resume()
        case .sleeping: break
        }
    }

    /// Starts a sequence, or restarts the one running. Returns false when the
    /// user declined to sleep over a remote session, in which case nothing
    /// changed.
    ///
    /// - Parameter acknowledgingRemoteSessions: the question was already
    ///   answered somewhere else — `Sleeppy sleep --yes` — so the sessions open
    ///   now are taken as agreed to. Anybody who connects later is still asked
    ///   about.
    @discardableResult
    public func arm(acknowledgingRemoteSessions: Bool = false) -> Bool {
        guard !isAsking else { return false }
        if case .declined = clearRemoteSessions(
            acknowledging: acknowledgingRemoteSessions) { return false }
        // Picked up here rather than held, so a preference edit applies to the
        // next sleep without disturbing one already counting down.
        coordinator.update(config: configProvider())
        coordinator.arm(now: now())
        publish()
        startTimer()
        return true
    }

    public func cancel() {
        stopTimer()
        coordinator.cancel()
        acknowledgedSessions = []
        publish()
    }

    /// Holds a running sequence. The timer stops with it — a paused coordinator
    /// has nothing to advance, so ticking it would only burn wake-ups.
    public func pause() {
        // Already held: nothing changes, so there is nothing to publish.
        guard !isPaused else { return }
        coordinator.pause(now: now())
        guard isPaused else { return }
        stopTimer()
        publish()
    }

    /// Picks a held sequence back up and starts ticking again, unless somebody
    /// has logged in remotely while it was held and the user would rather not
    /// cut them off — then the sequence ends.
    public func resume() {
        guard isPaused, !isAsking else { return }
        // A pause can last all afternoon, so whoever was agreed to at arming
        // says nothing about who is logged in now.
        if case .declined = clearRemoteSessions() {
            cancel()
            return
        }
        // Cancelled from the menu while the question was up. The agreement
        // was recorded after the cancel cleared it, so it is cleared again
        // rather than carried into the next sequence.
        guard isPaused else {
            acknowledgedSessions = []
            return
        }
        coordinator.resume(now: now())
        publish()
        startTimer()
    }

    private func startTimer() {
        stopTimer()
        let timer = Timer(timeInterval: tickInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        // .common keeps the countdown running while a menu is open or a window
        // is being dragged; on the default mode those tracking loops stall it.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    /// One step of the sequence. Internal rather than private so the tests can
    /// drive it with a fake clock instead of waiting on a real timer.
    func tick() {
        guard !isAsking else { return }
        let phase = coordinator.advance(
            now: now(),
            secondsSinceMouseMoved: mouse.secondsSinceMouseMoved()
        )
        guard phase == .sleeping else {
            publish()
            return
        }
        // The coordinator reports .sleeping exactly once, but stop the timer
        // too so nothing keeps ticking while the machine goes down.
        stopTimer()

        // The last moment, and the check that matters most: arming asked about
        // whoever was there seconds ago, not about somebody who has connected
        // since. Asked before .sleeping is published, so the menu bar does not
        // say "Going to sleep…" over a question that may yet say no.
        switch clearRemoteSessions() {
        case .declined:
            cancel()
            return
        case .agreed:
            // Cancelled from the menu while the question was up — see resume().
            guard coordinator.phase == .sleeping else {
                acknowledgedSessions = []
                return
            }
            // The answer was a click, and a hand that has just left the mouse
            // is the very thing the countdown exists to wait out. So agreeing
            // starts the sequence over rather than sleeping on the click.
            coordinator.arm(now: now())
            publish()
            startTimer()
            return
        case .clear:
            break
        }

        publish()
        sleeper.sleepNow { [weak self] result in
            self?.scheduler.schedule { self?.finish(result) }
        }
    }

    private func finish(_ result: Result<SleepRoute, Error>) {
        // Either way the attempt is over: go back to idle so the next click
        // arms a fresh sequence rather than reading as a cancel. On success
        // this happens behind an already-dark screen, leaving a clean status
        // item on wake.
        coordinator.cancel()
        acknowledgedSessions = []
        publish()

        if case let .failure(error) = result {
            onSleepFailure?(error)
        }
    }

    private func publish() {
        onPhaseChange?(coordinator.phase)
    }

    // MARK: - Remote sessions

    private enum Clearance {
        /// Nobody remote, nobody new, or protection is off.
        case clear
        /// Somebody new, and the user said to sleep over them.
        case agreed
        /// Somebody new, and the user said not to — or there was nobody to ask.
        case declined
    }

    /// Whether the sequence may go on, given who is logged in remotely right
    /// now. Asks about anybody not already agreed to, and remembers the answer
    /// for the rest of the sequence.
    private func clearRemoteSessions(acknowledging: Bool = false) -> Clearance {
        guard protectsRemoteSessions() else { return .clear }
        let sessions = remote.activeRemoteSessions()
        guard !Self.unacknowledged(sessions, given: acknowledgedSessions).isEmpty
        else { return .clear }

        if !acknowledging {
            isAsking = true
            // Everybody is passed, not just the newcomers: the dialog counts
            // who will be cut off, and that is all of them.
            let agreed = confirmSleepWithRemoteSessions?(sessions) ?? false
            isAsking = false
            guard agreed else { return .declined }
        }
        acknowledgedSessions = sessions
        return acknowledging ? .clear : .agreed
    }

    /// The sessions in `sessions` that `acknowledged` does not account for,
    /// counted one for one. A second login from the same host is somebody new,
    /// and so is a second blank-host session from the power-assertion fallback
    /// — though that fallback only ever reports one, which is why a sandboxed
    /// build cannot tell a second remote login from the first.
    static func unacknowledged(
        _ sessions: [RemoteSession],
        given acknowledged: [RemoteSession]
    ) -> [RemoteSession] {
        var unmatched = acknowledged
        return sessions.filter { session in
            guard let index = unmatched.firstIndex(of: session) else { return true }
            unmatched.remove(at: index)
            return false
        }
    }
}
