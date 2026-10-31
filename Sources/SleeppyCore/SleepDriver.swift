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
/// The tick rate only governs how promptly stillness is noticed and how
/// smoothly the countdown animates. Deadlines come from absolute timestamps,
/// so a late or coalesced tick can never shorten the wait.
public final class SleepDriver {
    private let coordinator: SleepCoordinator
    private let configProvider: () -> SleepCoordinator.Config
    private let mouse: MouseActivityMonitoring
    private let sleeper: SystemSleeping
    private let scheduler: CallbackScheduler
    private let tickInterval: TimeInterval
    private let now: () -> TimeInterval

    private var timer: Timer?

    public var onPhaseChange: ((SleepPhase) -> Void)?
    public var onSleepFailure: ((Error) -> Void)?

    public init(
        configProvider: @escaping () -> SleepCoordinator.Config,
        mouse: MouseActivityMonitoring = SystemMouseActivityMonitor(),
        // The route that ships. This default long outlived the period when
        // `pmset` was the way in, and every caller that matters passes its own
        // sleeper — the app hands over `preferences.sleepMethod.makeSleeper()`
        // and the tests inject a recorder — so it was only ever wrong in
        // principle. It is also the one route a store build still has.
        sleeper: SystemSleeping = PowerManagementSleeper(),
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

    public func arm() {
        // Picked up here rather than held, so a preference edit applies to the
        // next sleep without disturbing one already counting down.
        coordinator.update(config: configProvider())
        coordinator.arm(now: now())
        publish()
        startTimer()
    }

    public func cancel() {
        stopTimer()
        coordinator.cancel()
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

    /// Picks a held sequence back up and starts ticking again.
    public func resume() {
        guard isPaused else { return }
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
        let phase = coordinator.advance(
            now: now(),
            secondsSinceMouseMoved: mouse.secondsSinceMouseMoved()
        )
        publish()

        guard phase == .sleeping else { return }
        // The coordinator reports .sleeping exactly once, but stop the timer
        // too so nothing keeps ticking while the machine goes down.
        stopTimer()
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
        publish()

        if case let .failure(error) = result {
            onSleepFailure?(error)
        }
    }

    private func publish() {
        onPhaseChange?(coordinator.phase)
    }
}
