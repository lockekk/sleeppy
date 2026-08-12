import Foundation

/// Turns records into the short strings the menu shows. Lives in the core, and
/// takes its calendar and "now" as arguments, so the wording is testable
/// without a running app or a particular machine clock.
public struct SleepHistoryFormatter {
    private let locale: Locale
    private let calendar: Calendar

    public init(locale: Locale = .current, calendar: Calendar = .current) {
        self.locale = locale
        self.calendar = calendar
    }

    /// Durations here are seconds-to-minutes, never hours, so the units stay
    /// short: "7.3s", "1m 04s".
    public func duration(_ seconds: TimeInterval) -> String {
        let seconds = max(0, seconds)
        if seconds < 60 {
            return String(format: "%.1fs", seconds)
        }
        let minutes = Int(seconds) / 60
        let remainder = Int(seconds.rounded()) % 60
        return String(format: "%dm %02ds", minutes, remainder)
    }

    public func clockTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }

    /// Clock time alone for today, prefixed with the day otherwise.
    ///
    /// A list mixing days without saying so reads as out of order — yesterday's
    /// 15:45 sitting under today's 15:31 looks like a sorting bug rather than
    /// an older entry.
    public func timestamp(_ date: Date, now: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return clockTime(date)
        }

        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeStyle = .short
        formatter.dateStyle = .short
        // Turns the previous day into "Yesterday" in the user's language, and
        // leaves anything older as a plain short date.
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date)
    }

    /// "just now", "5 min ago", "yesterday" — enough to place a record without
    /// reading a timestamp.
    public func relative(_ date: Date, now: Date) -> String {
        let elapsed = now.timeIntervalSince(date)
        if elapsed < 60 { return "just now" }

        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: now)
    }

    /// The one-line headline: "Last sleep: 7.3s · 5 min ago".
    public func lastSleepSummary(_ record: SleepRecord?, now: Date) -> String {
        guard let record else { return "No sleeps recorded yet" }
        return "Last sleep: \(duration(record.total)) · \(relative(record.date, now: now))"
    }

    /// One row per sleep: "19:24 — 7.3s (2.3s settling, 1 restart) · iokit".
    ///
    /// The route is left off when the record predates it being tracked, rather
    /// than guessed at or shown as "unknown" — an older row simply ends early.
    public func row(_ record: SleepRecord, now: Date) -> String {
        var line = "\(timestamp(record.date, now: now)) — \(duration(record.total))"
        if record.settling > 0.05 {
            line += " (\(duration(record.settling)) settling"
            if record.restarts > 0 {
                line += ", \(record.restarts) restart\(record.restarts == 1 ? "" : "s")"
            }
            line += ")"
        } else {
            line += " (mouse already still)"
        }

        if let route = record.route {
            line += " · \(route.rawValue)"
        }
        return line
    }

    /// "4 sleeps · avg 8.1s · longest 14.2s".
    public func statsSummary(_ stats: SleepStats?) -> String {
        guard let stats else { return "No sleeps yet" }
        return "\(stats.count) sleep\(stats.count == 1 ? "" : "s")"
            + " · avg \(duration(stats.averageTotal))"
            + " · longest \(duration(stats.longestTotal))"
    }
}
