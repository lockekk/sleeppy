import XCTest
@testable import SleeppyCore

/// The arithmetic behind the menu's two adjusters. Every press has to land
/// somewhere a person would predict, or the quickest control in the menu
/// becomes the one that has to be watched.
final class KeepAwakeDurationTests: XCTestCase {
    private func duration(_ hours: Int, _ minutes: Int) -> KeepAwakeDuration {
        KeepAwakeDuration(minutes: hours * 60 + minutes)
    }

    func testTheDefaultIsTwoHours() {
        XCTAssertEqual(KeepAwakeDuration.default.hours, 2)
        XCTAssertEqual(KeepAwakeDuration.default.minutesPastTheHour, 0)
        XCTAssertEqual(KeepAwakeDuration.default.seconds, 7_200)
    }

    func testClampedToFiveMinutesAndADay() {
        XCTAssertEqual(KeepAwakeDuration(minutes: 0).minutes, 5)
        XCTAssertEqual(KeepAwakeDuration(minutes: -30).minutes, 5)
        XCTAssertEqual(KeepAwakeDuration(minutes: 3_000).minutes, 24 * 60)
    }

    /// 1 h 55 min and one more press is two hours, not one: the minutes field
    /// is part of a length, not a dial that wraps on its own.
    func testMinutesCarryIntoTheHours() {
        XCTAssertEqual(duration(1, 55).steppingMinutes(by: 1), duration(2, 0))
        XCTAssertEqual(duration(2, 0).steppingMinutes(by: -1), duration(1, 55))
    }

    func testMinutesMoveFiveAtATime() {
        XCTAssertEqual(duration(2, 0).steppingMinutes(by: 1), duration(2, 5))
        XCTAssertEqual(duration(2, 0).steppingMinutes(by: 3), duration(2, 15))
    }

    /// Only `defaults write` makes a length like 7 minutes, and the first
    /// press puts it back on the grid in whichever direction was asked for.
    func testAnOffGridLengthSnapsOntoTheGrid() {
        XCTAssertEqual(duration(0, 7).steppingMinutes(by: 1), duration(0, 10))
        XCTAssertEqual(duration(0, 7).steppingMinutes(by: -1), duration(0, 5))
        XCTAssertEqual(duration(0, 7).steppingMinutes(by: 0), duration(0, 7))
    }

    /// The view greys a button out by asking whether a press would change
    /// anything, so at either end the answer has to be no.
    func testMinutesStopAtEitherEnd() {
        XCTAssertEqual(duration(0, 5).steppingMinutes(by: -1), duration(0, 5))
        XCTAssertEqual(duration(24, 0).steppingMinutes(by: 1), duration(24, 0))
    }

    func testHoursKeepTheMinutes() {
        XCTAssertEqual(duration(1, 30).addingHours(1), duration(2, 30))
        XCTAssertEqual(duration(2, 30).addingHours(-1), duration(1, 30))
    }

    /// The hours button on 0 h 45 min has nothing to take away. Clamping would
    /// have dropped it to 0 h 05 min — the hours button changing only minutes.
    func testHoursDoNothingBelowZero() {
        XCTAssertEqual(duration(0, 45).addingHours(-1), duration(0, 45))
    }

    /// Taking the last hour away goes as low as a hold goes.
    func testTheLastHourGoesDownToTheFloor() {
        XCTAssertEqual(duration(1, 0).addingHours(-1), duration(0, 5))
    }

    /// 23 h 30 min and one more hour is a day, which is as long as it goes —
    /// a quick way to the top rather than a press that refuses.
    func testHoursStopAtADay() {
        XCTAssertEqual(duration(23, 30).addingHours(1), duration(24, 0))
        XCTAssertEqual(duration(24, 0).addingHours(1), duration(24, 0))
    }

    func testStoredSecondsRoundToTheNearestMinute() {
        XCTAssertEqual(KeepAwakeDuration(seconds: 7_199.6), duration(2, 0))
        XCTAssertEqual(KeepAwakeDuration(seconds: 2_700), duration(0, 45))
    }

    /// A value that is not a number means nothing usable was stored, which is
    /// not the same as asking for a bound.
    func testAnUnreadableStoredValueFallsBackToTheDefault() {
        XCTAssertEqual(KeepAwakeDuration(seconds: .nan), .default)
        XCTAssertEqual(KeepAwakeDuration(seconds: .infinity), .default)
    }

    /// Too large to be an Int at all, which would trap in the conversion if it
    /// were not clamped first.
    func testAHugeStoredValueClampsRatherThanCrashing() {
        XCTAssertEqual(KeepAwakeDuration(seconds: 1e300), duration(24, 0))
        XCTAssertEqual(KeepAwakeDuration(seconds: -1e300), duration(0, 5))
    }
}

final class KeepAwakeFormatterTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private lazy var formatter = KeepAwakeFormatter(
        locale: Locale(identifier: "en_GB"),
        calendar: calendar
    )

    /// 2026-10-22 17:00 UTC.
    private let afternoon = Date(timeIntervalSince1970: 1_792_688_400)

    /// The same two fields the adjusters show, in the same shape.
    func testLengthReadsAsHoursAndMinutes() {
        XCTAssertEqual(formatter.duration(.default), "2 h 00 min")
        XCTAssertEqual(formatter.duration(KeepAwakeDuration(minutes: 95)), "1 h 35 min")
        XCTAssertEqual(formatter.duration(KeepAwakeDuration(minutes: 24 * 60)), "24 h 00 min")
    }

    /// "0 h 45 min" is a field nobody needs to read.
    func testUnderAnHourLeavesTheHoursOut() {
        XCTAssertEqual(formatter.duration(KeepAwakeDuration(minutes: 45)), "45 min")
        XCTAssertEqual(formatter.duration(KeepAwakeDuration(minutes: 5)), "5 min")
    }

    func testTimeLeftRoundsUp() {
        let end = afternoon.addingTimeInterval(6_130)
        XCTAssertEqual(formatter.timeLeft(until: end, now: afternoon), "1 h 43 min left")
        XCTAssertEqual(formatter.timeLeft(until: afternoon.addingTimeInterval(7_200), now: afternoon),
                       "2 h 00 min left")
    }

    /// The last seconds still read as a minute: "0 min left" would be a hold
    /// that says it is over while it is still holding.
    func testTheLastSecondsStillReadAsAMinute() {
        XCTAssertEqual(formatter.timeLeft(until: afternoon.addingTimeInterval(20), now: afternoon),
                       "1 min left")
        XCTAssertEqual(formatter.timeLeft(until: afternoon, now: afternoon), "1 min left")
    }

    func testEndTimeTodayIsJustTheClock() {
        let end = afternoon.addingTimeInterval(90 * 60)
        XCTAssertEqual(formatter.endTime(end, now: afternoon), "18:30")
    }

    /// The longest hold is a day, so the end can be tomorrow — and "until
    /// 17:00" at five in the afternoon would read as right now.
    func testEndTimeTomorrowSaysSo() {
        let end = afternoon.addingTimeInterval(24 * 3_600)
        XCTAssertEqual(formatter.endTime(end, now: afternoon), "tomorrow 17:00")
    }

    func testEndTimeFurtherOffIsAPlainDate() {
        let end = afternoon.addingTimeInterval(3 * 24 * 3_600)
        XCTAssertEqual(formatter.endTime(end, now: afternoon), "25/10/2026, 17:00")
    }
}
