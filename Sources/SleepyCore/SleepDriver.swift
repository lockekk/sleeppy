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
    private let history: SleepHistory?
    private let tickInterval: TimeInterval
    private let now: () -> TimeInterval
    private let date: () -> Date

    private var timer: Timer?

    /// Measurements for the sequence currently in flight.
    private var armedAt: TimeInterval?
    private var settlingSince: TimeInterval?
    private var lastQuietRemaining: TimeInterval?
    private var restarts = 0
    /// Built when sleep is requested, committed only once the request succeeds.
    private var pendingRecord: SleepRecord?

    public var onPhaseChange: ((SleepPhase) -> Void)?
    public var onSleepFailure: ((Error) -> Void)?
    /// Fired after a sleep is logged, so a menu built from history can refresh.
    public var onHistoryChange: (() -> Void)?

    public init(
        configProvider: @escaping () -> SleepCoordinator.Config,
        mouse: MouseActivityMonitoring = SystemMouseActivityMonitor(),
        sleeper: SystemSleeping = PMSetSleeper(),
        scheduler: CallbackScheduler = MainQueueScheduler(),
        history: SleepHistory? = nil,
        // Fast enough to honour a 2-second quiet window to within a tenth of a
        // second, slow enough to cost nothing.
        tickInterval: TimeInterval = 0.1,
        // CACurrentMediaTime is monotonic and, unlike Date, does not jump when
        // the clock is corrected — and it stops while the machine is asleep,
        // which is exactly right for a countdown that a sleep should end.
        now: @escaping () -> TimeInterval = { CACurrentMediaTime() },
        // Wall clock, for stamping history entries only. Durations never come
        // from here.
        date: @escaping () -> Date = { Date() }
    ) {
        self.coordinator = SleepCoordinator(config: configProvider())
        self.configProvider = configProvider
        self.mouse = mouse
        self.sleeper = sleeper
        self.scheduler = scheduler
        self.history = history
        self.tickInterval = tickInterval
        self.now = now
        self.date = date
    }

    deinit {
        timer?.invalidate()
    }

    public var isArmed: Bool { coordinator.isArmed }
    public var phase: SleepPhase { coordinator.phase }

    /// Arms if idle, cancels if already armed. This is what a click does.
    public func toggle() {
        if coordinator.isArmed { cancel() } else { arm() }
    }

    public func arm() {
        // Picked up here rather than held, so a preference edit applies to the
        // next sleep without disturbing one already counting down.
        coordinator.update(config: configProvider())
        let start = now()
        coordinator.arm(now: start)
        resetMeasurements(armedAt: start)
        publish()
        startTimer()
    }

    public func cancel() {
        stopTimer()
        coordinator.cancel()
        resetMeasurements(armedAt: nil)
        publish()
    }

    private func resetMeasurements(armedAt: TimeInterval?) {
        self.armedAt = armedAt
        settlingSince = nil
        lastQuietRemaining = nil
        restarts = 0
        pendingRecord = nil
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
        let timestamp = now()
        let phase = coordinator.advance(
            now: timestamp,
            secondsSinceMouseMoved: mouse.secondsSinceMouseMoved()
        )
        measure(phase, at: timestamp)
        publish()

        guard phase == .sleeping else { return }
        // The coordinator reports .sleeping exactly once, but stop the timer
        // too so nothing keeps ticking while the machine goes down.
        stopTimer()
        sleeper.sleepNow { [weak self] result in
            self?.scheduler.schedule { self?.finish(result) }
        }
    }

    /// Tracks how long this sequence took and how much of it the mouse cost.
    private func measure(_ phase: SleepPhase, at timestamp: TimeInterval) {
        switch phase {
        case let .settling(quietRemaining):
            if settlingSince == nil { settlingSince = timestamp }
            // The quiet window only ever counts *down*, so an increase means
            // the mouse moved and bought back the whole window.
            if let previous = lastQuietRemaining, quietRemaining > previous {
                restarts += 1
            }
            lastQuietRemaining = quietRemaining

        case .sleeping:
            guard let armedAt else { return }
            pendingRecord = SleepRecord(
                date: date(),
                total: timestamp - armedAt,
                // Zero when the mouse was already still at the end of the
                // countdown, which is the ideal case.
                settling: settlingSince.map { timestamp - $0 } ?? 0,
                restarts: restarts
            )

        case .idle, .counting:
            break
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        // Logged only on success. pmset returns as soon as the request is
        // accepted, so this still runs before the screen goes dark.
        if case .success = result, let record = pendingRecord {
            history?.append(record)
            onHistoryChange?()
        }

        // Either way the attempt is over: go back to idle so the next click
        // arms a fresh sequence rather than reading as a cancel. On success
        // this happens behind an already-dark screen, leaving a clean status
        // item on wake.
        coordinator.cancel()
        resetMeasurements(armedAt: nil)
        publish()

        if case let .failure(error) = result {
            onSleepFailure?(error)
        }
    }

    private func publish() {
        onPhaseChange?(coordinator.phase)
    }
}
