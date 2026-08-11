import XCTest
@testable import SleepyCore

final class PreferencesTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var preferences: Preferences!

    override func setUp() {
        super.setUp()
        suiteName = "sleepy.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        preferences = Preferences(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testDefaultsMatchTheAdvertisedFiveAndTwoSeconds() {
        XCTAssertEqual(preferences.countdownSeconds, 5)
        XCTAssertEqual(preferences.quietSeconds, 2)
        XCTAssertEqual(preferences.config, .default)
    }

    func testRoundTripsValues() {
        preferences.countdownSeconds = 12
        preferences.quietSeconds = 3.5
        XCTAssertEqual(Preferences(defaults: defaults).config,
                       SleepCoordinator.Config(countdown: 12, quiet: 3.5))
    }

    func testClampsOutOfRangeValuesOnWrite() {
        preferences.countdownSeconds = 9_000
        XCTAssertEqual(preferences.countdownSeconds, Preferences.countdownRange.upperBound)

        preferences.countdownSeconds = -5
        XCTAssertEqual(preferences.countdownSeconds, Preferences.countdownRange.lowerBound)

        preferences.quietSeconds = 0
        XCTAssertEqual(preferences.quietSeconds, Preferences.quietRange.lowerBound)
    }

    /// `defaults write` can put anything in there, and a zero-second quiet
    /// window would quietly disable the feature the app is named after.
    func testClampsHostileValuesWrittenDirectlyToDefaults() {
        defaults.set(-100.0, forKey: Preferences.Key.quietSeconds)
        XCTAssertEqual(preferences.quietSeconds, Preferences.quietRange.lowerBound)

        defaults.set(Double.nan, forKey: Preferences.Key.quietSeconds)
        XCTAssertEqual(preferences.quietSeconds, SleepCoordinator.Config.default.quiet)

        defaults.set(Double.infinity, forKey: Preferences.Key.countdownSeconds)
        XCTAssertEqual(preferences.countdownSeconds, SleepCoordinator.Config.default.countdown)
    }
}
