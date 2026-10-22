import Foundation

/// How long a timed Keep Awake lasts, and the arithmetic behind the menu's two
/// adjusters.
///
/// Whole minutes, because that is what the menu shows and what anybody asking
/// for "two hours" means. In the core rather than in the view that adjusts it,
/// because the carrying and the clamping are decisions — the view is AppKit,
/// and never runs in the test suite.
public struct KeepAwakeDuration: Equatable {
    /// Five minutes to a day. Anything shorter is not worth a trip into a
    /// submenu, and anything longer is a Mac that will not sleep tomorrow for a
    /// reason nobody remembers — which is what Indefinitely is for, with a tick
    /// beside it saying so.
    public static let range: ClosedRange<Int> = 5...(24 * 60)

    public static let `default` = KeepAwakeDuration(minutes: 2 * 60)

    /// What one press of the minutes adjuster moves by. Single minutes would
    /// take forty-five presses to reach three quarters of an hour, and nobody
    /// keeping a Mac awake needs that precision.
    public static let minuteStep = 5

    public let minutes: Int

    /// Clamped, like every other length in here: the menu cannot produce a
    /// value outside the range, but `defaults write` can.
    public init(minutes: Int) {
        self.minutes = min(max(minutes, Self.range.lowerBound), Self.range.upperBound)
    }

    /// From a stored number of seconds, to the nearest minute. Anything that is
    /// not a number at all falls back to the default rather than to a bound.
    public init(seconds: TimeInterval) {
        guard seconds.isFinite else {
            self = .default
            return
        }
        // Clamped as a double first: a huge stored value would trap converting
        // to Int before `init(minutes:)` got the chance to clamp it.
        let bounded = min(max(seconds / 60, 0), Double(Self.range.upperBound))
        self.init(minutes: Int(bounded.rounded()))
    }

    public var seconds: TimeInterval { TimeInterval(minutes * 60) }

    /// The two numbers the adjusters show: 2 and 30 for two and a half hours.
    public var hours: Int { minutes / 60 }
    public var minutesPastTheHour: Int { minutes % 60 }

    /// One press of the hours adjuster. The minutes ride along, so 1 h 30 min
    /// goes up to 2 h 30 min rather than to 2 h.
    ///
    /// A press that would take the hours field itself past 0 or 24 does
    /// nothing. Without that, − on 0 h 45 min would clamp to the five-minute
    /// floor: a press of the hours button changing only the minutes.
    public func addingHours(_ hours: Int) -> KeepAwakeDuration {
        let maximumHours = Self.range.upperBound / 60
        guard (0...maximumHours).contains(self.hours + hours) else { return self }
        return KeepAwakeDuration(minutes: minutes + hours * 60)
    }

    /// One press of the minutes adjuster: the next five-minute mark in that
    /// direction, carrying into the hours, so 1 h 55 min goes up to 2 h 00 min
    /// rather than wrapping round to 1 h 00 min. A value off the grid — only a
    /// `defaults write` makes one — lands on it with the first press.
    public func steppingMinutes(by steps: Int) -> KeepAwakeDuration {
        guard steps != 0 else { return self }
        let step = Self.minuteStep
        let mark = steps > 0
            ? minutes / step                   // rounded down, then up from there
            : (minutes + step - 1) / step      // rounded up, then down from there
        return KeepAwakeDuration(minutes: (mark + steps) * step)
    }
}
