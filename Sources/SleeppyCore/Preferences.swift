import Foundation

/// The two knobs, persisted in UserDefaults.
///
/// Both are clamped on read as well as write: defaults are world-writable via
/// `defaults write`, and a zero or negative quiet window would defeat the only
/// thing this app exists to do.
public final class Preferences {
    public enum Key {
        public static let countdownSeconds = "countdownSeconds"
        public static let quietSeconds = "quietSeconds"
        public static let autoSleepAfterWake = "autoSleepAfterWake"
        public static let wakeCooldownSeconds = "wakeCooldownSeconds"
        public static let protectRemoteSessions = "protectRemoteSessions"
        public static let doubleClickToSleep = "doubleClickToSleep"
        public static let sleepMethod = "sleepMethod"
        public static let keepAwakeSeconds = "keepAwakeSeconds"
        public static let keepAwakeLetsDisplaySleep = "keepAwakeLetsDisplaySleep"
        public static let keepAwakeAfterWakeOnLAN = "keepAwakeAfterWakeOnLAN"
    }

    public static let countdownRange: ClosedRange<TimeInterval> = 0...60
    public static let quietRange: ClosedRange<TimeInterval> = 0.5...30
    /// Long enough that a person fetching a coffee is not slept on, short
    /// enough that an accidental wake does not cost an hour of battery.
    ///
    /// The floor was 15 seconds until somebody watching a knocked desk decided
    /// that was fifteen seconds of a lit screen too many. A watch this short
    /// leans on the checks rather than on the wait: any input at all still ends
    /// it, and the sleep it asks for is a countdown anybody can click away.
    public static let wakeCooldownRange: ClosedRange<TimeInterval> = 10...900

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.countdownSeconds: SleepCoordinator.Config.default.countdown,
            Key.quietSeconds: SleepCoordinator.Config.default.quiet,
            Key.autoSleepAfterWake: WakeWatcher.Config.default.isEnabled,
            Key.wakeCooldownSeconds: WakeWatcher.Config.default.cooldown,
            Key.protectRemoteSessions: WakeWatcher.Config.default.protectsRemoteSessions,
            Key.doubleClickToSleep: false,
            Key.sleepMethod: SleepMethod.default.rawValue,
            Key.keepAwakeSeconds: KeepAwakeDuration.default.seconds,
            Key.keepAwakeLetsDisplaySleep: false,
            Key.keepAwakeAfterWakeOnLAN: false,
        ])
    }

    public var countdownSeconds: TimeInterval {
        get {
            Self.clamp(defaults.double(forKey: Key.countdownSeconds),
                       to: Self.countdownRange,
                       fallback: SleepCoordinator.Config.default.countdown)
        }
        set {
            defaults.set(Self.clamp(newValue,
                                    to: Self.countdownRange,
                                    fallback: SleepCoordinator.Config.default.countdown),
                         forKey: Key.countdownSeconds)
        }
    }

    public var quietSeconds: TimeInterval {
        get {
            Self.clamp(defaults.double(forKey: Key.quietSeconds),
                       to: Self.quietRange,
                       fallback: SleepCoordinator.Config.default.quiet)
        }
        set {
            defaults.set(Self.clamp(newValue,
                                    to: Self.quietRange,
                                    fallback: SleepCoordinator.Config.default.quiet),
                         forKey: Key.quietSeconds)
        }
    }

    public var autoSleepAfterWake: Bool {
        get { defaults.bool(forKey: Key.autoSleepAfterWake) }
        set { defaults.set(newValue, forKey: Key.autoSleepAfterWake) }
    }

    public var wakeCooldownSeconds: TimeInterval {
        get {
            Self.clamp(defaults.double(forKey: Key.wakeCooldownSeconds),
                       to: Self.wakeCooldownRange,
                       fallback: WakeWatcher.Config.default.cooldown)
        }
        set {
            defaults.set(Self.clamp(newValue,
                                    to: Self.wakeCooldownRange,
                                    fallback: WakeWatcher.Config.default.cooldown),
                         forKey: Key.wakeCooldownSeconds)
        }
    }

    /// Guards both routes to sleep: a click asks first, and an automatic sleep
    /// after an accidental wake stands down without asking, there being nobody
    /// at the machine to ask.
    public var protectRemoteSessions: Bool {
        get { defaults.bool(forKey: Key.protectRemoteSessions) }
        set { defaults.set(newValue, forKey: Key.protectRemoteSessions) }
    }

    /// Whether starting a sleep takes a double click. Off by default: one click
    /// is the whole interface, and a second one is only worth asking for from
    /// someone a stray click has actually cost.
    ///
    /// Stopping one is never governed by this — see `ClickPolicy`.
    public var doubleClickToSleep: Bool {
        get { defaults.bool(forKey: Key.doubleClickToSleep) }
        set { defaults.set(newValue, forKey: Key.doubleClickToSleep) }
    }

    /// Deliberately not in the Preferences window: a way to test both routes on
    /// one build, not a choice to put in front of users. Anything unrecognised
    /// falls back to `.auto` rather than leaving the app unable to sleep.
    public var sleepMethod: SleepMethod {
        get {
            let stored = defaults.string(forKey: Key.sleepMethod) ?? ""
            return SleepMethod(rawValue: stored.lowercased()) ?? .default
        }
        set { defaults.set(newValue.rawValue, forKey: Key.sleepMethod) }
    }

    /// How long the menu's timed Keep Awake runs, as last set there. Not in the
    /// Preferences window: it is adjusted where it is used.
    ///
    /// The length is remembered and the hold is not. A Mac kept awake across a
    /// relaunch is the failure `KeepAwake` is off at launch to prevent, but the
    /// two hours somebody always picks should not have to be set every time.
    public var keepAwakeDuration: KeepAwakeDuration {
        get { KeepAwakeDuration(seconds: defaults.double(forKey: Key.keepAwakeSeconds)) }
        set { defaults.set(newValue.seconds, forKey: Key.keepAwakeSeconds) }
    }

    /// Whether Keep Awake leaves the screen to its own idle timer. Off by
    /// default, which is the switch as it always was; remembered for the same
    /// reason the length is, and set in the same place.
    public var keepAwakeLetsDisplaySleep: Bool {
        get { defaults.bool(forKey: Key.keepAwakeLetsDisplaySleep) }
        set { defaults.set(newValue, forKey: Key.keepAwakeLetsDisplaySleep) }
    }

    /// Whether a magic packet turns Keep Awake on indefinitely.
    public var keepAwakeAfterWakeOnLAN: Bool {
        get { defaults.bool(forKey: Key.keepAwakeAfterWakeOnLAN) }
        set { defaults.set(newValue, forKey: Key.keepAwakeAfterWakeOnLAN) }
    }

    public var config: SleepCoordinator.Config {
        SleepCoordinator.Config(countdown: countdownSeconds, quiet: quietSeconds)
    }

    public var wakeConfig: WakeWatcher.Config {
        WakeWatcher.Config(isEnabled: autoSleepAfterWake,
                           cooldown: wakeCooldownSeconds,
                           protectsRemoteSessions: protectRemoteSessions)
    }

    /// NaN compares false against every bound, so an unparseable stored value
    /// would slip through a plain min/max clamp and poison every deadline it
    /// touched. It is treated as "no usable value", not as a bound.
    private static func clamp(
        _ value: TimeInterval,
        to range: ClosedRange<TimeInterval>,
        fallback: TimeInterval
    ) -> TimeInterval {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}
