import Foundation

/// Persisted log of completed sleeps, newest first.
///
/// A capped ring in UserDefaults rather than a file or a database: the whole
/// history is a few kilobytes of JSON, it needs no migration story, and it
/// disappears cleanly with the app's defaults.
public final class SleepHistory {
    /// Enough to cover a fortnight of heavy use while staying trivial to
    /// encode on every write.
    public static let capacity = 50

    public enum Key {
        public static let records = "sleepHistory"
    }

    private let defaults: UserDefaults
    private var cache: [SleepRecord]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.cache = Self.load(from: defaults)
    }

    /// Newest first.
    public var records: [SleepRecord] { cache }

    public var last: SleepRecord? { cache.first }

    public func recent(_ count: Int) -> [SleepRecord] {
        Array(cache.prefix(count))
    }

    public func append(_ record: SleepRecord) {
        cache.insert(record, at: 0)
        if cache.count > Self.capacity {
            cache.removeLast(cache.count - Self.capacity)
        }
        save()
    }

    public func clear() {
        cache = []
        defaults.removeObject(forKey: Key.records)
    }

    /// Records from the same calendar day as `date`.
    public func records(onSameDayAs date: Date, calendar: Calendar = .current) -> [SleepRecord] {
        cache.filter { calendar.isDate($0.date, inSameDayAs: date) }
    }

    public func stats(onSameDayAs date: Date, calendar: Calendar = .current) -> SleepStats? {
        SleepStats(records(onSameDayAs: date, calendar: calendar))
    }

    public func stats(forLast count: Int) -> SleepStats? {
        SleepStats(recent(count))
    }

    // MARK: - Persistence

    private static func load(from defaults: UserDefaults) -> [SleepRecord] {
        guard let data = defaults.data(forKey: Key.records) else { return [] }
        // Corrupt or older-format data is dropped rather than propagated: this
        // is a convenience log, and losing it must never stop the app working.
        return (try? JSONDecoder().decode([SleepRecord].self, from: data)) ?? []
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        defaults.set(data, forKey: Key.records)
    }
}
