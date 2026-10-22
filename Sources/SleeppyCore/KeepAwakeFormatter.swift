import Foundation

/// The strings a timed Keep Awake shows: its length in the menu, and when it
/// ends in the menu and the tooltip. Takes its calendar and "now" as arguments,
/// like `SleepHistoryFormatter`, so the wording is testable without a running
/// app or a particular machine clock.
public struct KeepAwakeFormatter {
    private let locale: Locale
    private let calendar: Calendar

    public init(locale: Locale = .current, calendar: Calendar = .current) {
        self.locale = locale
        self.calendar = calendar
    }

    /// "2 h 00 min", "45 min" — the same two fields the adjusters show, so the
    /// menu item reads as what they are set to. The minutes keep both digits
    /// beside an hour, so the item does not change width every five minutes.
    public func duration(_ duration: KeepAwakeDuration) -> String {
        hoursAndMinutes(duration.minutes)
    }

    /// "1 h 42 min left". Rounded up, like every countdown in here: a hold that
    /// has just started reads its full length, and its last seconds still read
    /// as a minute rather than as none.
    public func timeLeft(until end: Date, now: Date) -> String {
        let minutes = max(1, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
        return hoursAndMinutes(minutes) + " left"
    }

    /// The clock time it ends, with "tomorrow" in front when it does not end
    /// today. A day is the longest hold there is, so that is as far as it goes;
    /// anything further — only a clock set back by hand gets there — is given a
    /// plain date rather than a wrong word.
    public func endTime(_ end: Date, now: Date) -> String {
        if calendar.isDate(end, inSameDayAs: now) {
            return clockTime(end)
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(end, inSameDayAs: tomorrow) {
            return "tomorrow " + clockTime(end)
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: end)
    }

    private func clockTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }

    private func hoursAndMinutes(_ minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes) min" }
        return String(format: "%d h %02d min", minutes / 60, minutes % 60)
    }
}
