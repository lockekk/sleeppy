import Foundation

/// One completed sleep, and what it cost to get there.
///
/// `total` is the interesting number: how long from clicking the icon to the
/// machine actually being told to sleep. `settling` is the part of that the
/// mouse was responsible for — the countdown is fixed and known, so the
/// difference is what a hand still on the mouse added.
public struct SleepRecord: Codable, Equatable {
    public let date: Date
    /// Click → sleep, in seconds.
    public let total: TimeInterval
    /// Of `total`, the seconds spent waiting for the mouse to hold still after
    /// the countdown had already finished.
    public let settling: TimeInterval
    /// How many times the mouse moved during that wait, each one restarting
    /// the full stillness window.
    public let restarts: Int
    /// Which route actually slept the Mac.
    ///
    /// Optional because records written before this was tracked cannot answer,
    /// and old history has to keep decoding — `nil` reads as "not recorded",
    /// which is the truth about them. Recovering the route for those means
    /// matching `pmset -g log` on the requesting PID by hand.
    public let route: SleepRoute?

    public init(
        date: Date,
        total: TimeInterval,
        settling: TimeInterval,
        restarts: Int,
        route: SleepRoute? = nil
    ) {
        self.date = date
        self.total = total
        self.settling = settling
        self.restarts = restarts
        self.route = route
    }

    /// The same record with the route filled in.
    ///
    /// The measurement is complete at the moment sleep is requested, but the
    /// route is only known when that request comes back, so the record is built
    /// first and stamped on success.
    public func recording(_ route: SleepRoute) -> SleepRecord {
        SleepRecord(date: date, total: total, settling: settling,
                    restarts: restarts, route: route)
    }
}

/// Aggregate over a set of records.
public struct SleepStats: Equatable {
    public let count: Int
    public let averageTotal: TimeInterval
    public let longestTotal: TimeInterval
    /// Seconds spent waiting on the mouse across all of them — the time this
    /// app traded for not waking straight back up.
    public let totalSettling: TimeInterval

    public init?(_ records: [SleepRecord]) {
        guard !records.isEmpty else { return nil }
        count = records.count
        averageTotal = records.reduce(0) { $0 + $1.total } / Double(records.count)
        longestTotal = records.map(\.total).max() ?? 0
        totalSettling = records.reduce(0) { $0 + $1.settling }
    }
}
