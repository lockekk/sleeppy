import XCTest
@testable import SleeppyCore

final class SleepHistoryTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var history: SleepHistory!

    override func setUp() {
        super.setUp()
        suiteName = "sleeppy.history.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        history = SleepHistory(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func record(
        _ offsetSeconds: TimeInterval,
        total: TimeInterval = 7,
        settling: TimeInterval = 2,
        restarts: Int = 0
    ) -> SleepRecord {
        SleepRecord(date: Date(timeIntervalSince1970: 1_770_000_000 + offsetSeconds),
                    total: total, settling: settling, restarts: restarts)
    }

    func testStartsEmpty() {
        XCTAssertTrue(history.records.isEmpty)
        XCTAssertNil(history.last)
        XCTAssertNil(history.stats(forLast: 5))
    }

    func testNewestFirst() {
        history.append(record(0, total: 5))
        history.append(record(60, total: 9))
        XCTAssertEqual(history.last?.total, 9)
        XCTAssertEqual(history.records.map(\.total), [9, 5])
    }

    func testPersistsAcrossInstances() {
        history.append(record(0, total: 8.5, settling: 3.5, restarts: 2))
        let reloaded = SleepHistory(defaults: defaults)
        XCTAssertEqual(reloaded.records.count, 1)
        XCTAssertEqual(reloaded.last?.total, 8.5)
        XCTAssertEqual(reloaded.last?.restarts, 2)
    }

    /// An unbounded log in UserDefaults would be re-encoded in full on every
    /// sleep, forever.
    func testPrunesToCapacity() {
        for i in 0..<(SleepHistory.capacity + 20) {
            history.append(record(TimeInterval(i), total: TimeInterval(i)))
        }
        XCTAssertEqual(history.records.count, SleepHistory.capacity)
        // The newest survive, the oldest are dropped.
        XCTAssertEqual(history.last?.total, TimeInterval(SleepHistory.capacity + 19))
        XCTAssertEqual(history.records.last?.total, TimeInterval(20))
    }

    func testClearEmptiesBothCacheAndStore() {
        history.append(record(0))
        history.clear()
        XCTAssertTrue(history.records.isEmpty)
        XCTAssertTrue(SleepHistory(defaults: defaults).records.isEmpty)
    }

    func testRecentReturnsAtMostTheRequestedCount() {
        for i in 0..<10 { history.append(record(TimeInterval(i))) }
        XCTAssertEqual(history.recent(5).count, 5)
        XCTAssertEqual(history.recent(50).count, 10)
    }

    func testStatsForLastN() {
        history.append(record(0, total: 6, settling: 1))
        history.append(record(1, total: 10, settling: 5))
        let stats = history.stats(forLast: 5)
        XCTAssertEqual(stats?.count, 2)
        XCTAssertEqual(stats?.averageTotal, 8)
        XCTAssertEqual(stats?.longestTotal, 10)
        XCTAssertEqual(stats?.totalSettling, 6)
    }

    func testDayFilterUsesCalendarDaysNotTwentyFourHourWindows() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!

        let today = Date(timeIntervalSince1970: 1_770_000_000)
        history.append(SleepRecord(date: today, total: 5, settling: 0, restarts: 0))
        history.append(SleepRecord(date: today.addingTimeInterval(-86_400),
                                   total: 99, settling: 0, restarts: 0))

        let todays = history.records(onSameDayAs: today, calendar: calendar)
        XCTAssertEqual(todays.count, 1)
        XCTAssertEqual(todays.first?.total, 5)
        XCTAssertEqual(history.stats(onSameDayAs: today, calendar: calendar)?.count, 1)
    }

    /// The log is a convenience; garbage in defaults must not break the app.
    func testCorruptStoredDataIsDroppedNotFatal() {
        defaults.set(Data("not json".utf8), forKey: SleepHistory.Key.records)
        XCTAssertTrue(SleepHistory(defaults: defaults).records.isEmpty)
    }
}

final class SleepHistoryFormatterTests: XCTestCase {
    private let formatter = SleepHistoryFormatter(
        locale: Locale(identifier: "en_US_POSIX"),
        calendar: {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            return calendar
        }()
    )

    func testDurationUnderAMinuteIsSecondsWithOneDecimal() {
        XCTAssertEqual(formatter.duration(7.34), "7.3s")
        XCTAssertEqual(formatter.duration(0), "0.0s")
    }

    func testDurationOverAMinuteSwitchesToMinutes() {
        XCTAssertEqual(formatter.duration(64), "1m 04s")
        XCTAssertEqual(formatter.duration(125), "2m 05s")
    }

    func testNegativeDurationsClampRatherThanPrintingMinus() {
        XCTAssertEqual(formatter.duration(-3), "0.0s")
    }

    func testLastSleepSummaryHandlesAnEmptyLog() {
        XCTAssertEqual(formatter.lastSleepSummary(nil, now: Date()),
                       "No sleeps recorded yet")
    }

    func testLastSleepSummaryReadsAsASentence() {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        let record = SleepRecord(date: now.addingTimeInterval(-10),
                                 total: 7.3, settling: 2.3, restarts: 1)
        XCTAssertEqual(formatter.lastSleepSummary(record, now: now),
                       "Last sleep: 7.3s · just now")
    }

    func testRowCallsOutAnAlreadyStillMouse() {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        let record = SleepRecord(date: now, total: 5, settling: 0, restarts: 0)
        XCTAssertTrue(formatter.row(record, now: now).hasSuffix("(mouse already still)"),
                      formatter.row(record, now: now))
    }

    func testRowReportsSettlingAndRestarts() {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        let record = SleepRecord(date: now, total: 9.5, settling: 4.5, restarts: 1)
        let row = formatter.row(record, now: now)
        XCTAssertTrue(row.contains("9.5s"), row)
        XCTAssertTrue(row.contains("4.5s settling"), row)
        XCTAssertTrue(row.contains("1 restart)"), row)

        let plural = SleepRecord(date: now, total: 12, settling: 7, restarts: 3)
        XCTAssertTrue(formatter.row(plural, now: now).contains("3 restarts"),
                      formatter.row(plural, now: now))
    }

    /// Rows from today show a bare clock time; older ones must say which day,
    /// or the list reads as though it were sorted wrong.
    func testRowsFromOtherDaysCarryADateSoTheOrderMakesSense() {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        let today = SleepRecord(date: now, total: 5, settling: 0, restarts: 0)
        let earlier = SleepRecord(date: now.addingTimeInterval(-86_400),
                                  total: 5, settling: 0, restarts: 0)

        let todayRow = formatter.row(today, now: now)
        let earlierRow = formatter.row(earlier, now: now)

        XCTAssertEqual(formatter.timestamp(now, now: now), formatter.clockTime(now))
        XCTAssertNotEqual(formatter.timestamp(earlier.date, now: now),
                          formatter.clockTime(earlier.date),
                          "a previous day must be labelled, not shown as a bare time")
        XCTAssertTrue(earlierRow.count > todayRow.count, earlierRow)
    }

    func testStatsSummaryPluralisesAndRounds() {
        let one = SleepStats([SleepRecord(date: Date(), total: 5, settling: 0, restarts: 0)])
        XCTAssertEqual(formatter.statsSummary(one), "1 sleep · avg 5.0s · longest 5.0s")

        let many = SleepStats([
            SleepRecord(date: Date(), total: 5, settling: 0, restarts: 0),
            SleepRecord(date: Date(), total: 10, settling: 0, restarts: 0),
        ])
        XCTAssertEqual(formatter.statsSummary(many), "2 sleeps · avg 7.5s · longest 10.0s")

        XCTAssertEqual(formatter.statsSummary(nil), "No sleeps yet")
    }
}
