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

        public init(isEnabled: Bool, cooldown: TimeInterval) {
            self.isEnabled = isEnabled
            self.cooldown = cooldown
        }

        public static let `default` = Config(isEnabled: false, cooldown: 120)
    }

    /// The events that did the waking land around the notification rather than
    /// before it, and a knocked mouse keeps rolling for a moment afterwards.
    /// Input this close to the start of the watch is the wake itself, not a
    /// person, and counting it would mean the watch never survived its own
    /// first second.
    private static let wakeEventGrace: TimeInterval = 1.5

    private let configProvider: () -> Config
    private let reasonReader: WakeReasonReading
    private let input: InputActivityMonitoring
    private let tickInterval: TimeInterval
    private let now: () -> TimeInterval

    private var timer: Timer?
    /// Both nil unless a watch is running.
    private var startedAt: TimeInterval?
    private var cooldownEnd: TimeInterval?

    /// The cooldown ran out untouched: put the machine back to sleep.
    public var onSleepRequested: (() -> Void)?
    /// Seconds left of the current watch, or nil when nothing is being watched.
    public var onWatchChange: ((TimeInterval?) -> Void)?

    public init(
        configProvider: @escaping () -> Config,
        reasonReader: WakeReasonReading = IOKitWakeReasonReader(),
        input: InputActivityMonitoring = SystemInputActivityMonitor(),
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

        let start = now()
        startedAt = start
        cooldownEnd = start + config.cooldown
        publish()
        startTimer()
    }

    /// Call when the machine is going to sleep, whoever asked for it. A sleep
    /// that arrives by any other route is a fine outcome — it is the outcome
    /// this was working towards — so the watch just ends.
    public func systemWillSleep() {
        stopWatching()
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

        guard timestamp >= cooldownEnd else {
            publish()
            return
        }

        // Untouched for the whole cooldown. Stop before asking, so a sleep that
        // takes its time cannot be requested twice.
        stopWatching()
        onSleepRequested?()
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
        if wasWatching { publish() }
    }

    private func publish() {
        onWatchChange?(remaining)
    }
}
