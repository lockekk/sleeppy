import XCTest
@testable import SleeppyCore

final class PreferencesTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var preferences: Preferences!

    override func setUp() {
        super.setUp()
        suiteName = "sleeppy.tests.\(UUID().uuidString)"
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

    /// One click is the interface unless the user says otherwise: a second one
    /// is a cost paid on every single sleep, to prevent a mistake most people
    /// will never make.
    func testDoubleClickToSleepIsOffUntilAskedFor() {
        XCTAssertFalse(preferences.doubleClickToSleep)
        preferences.doubleClickToSleep = true
        XCTAssertTrue(Preferences(defaults: defaults).doubleClickToSleep)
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

    /// Sleeping a Mac nobody clicked on has to be asked for.
    func testAutoSleepAfterWakeIsOffByDefault() {
        XCTAssertFalse(preferences.autoSleepAfterWake)
        XCTAssertEqual(preferences.wakeConfig, .default)
        XCTAssertEqual(preferences.wakeCooldownSeconds, WakeWatcher.Config.default.cooldown)
    }

    func testRoundTripsTheWakeSettings() {
        preferences.autoSleepAfterWake = true
        preferences.wakeCooldownSeconds = 300
        XCTAssertEqual(Preferences(defaults: defaults).wakeConfig,
                       WakeWatcher.Config(isEnabled: true, cooldown: 300))
    }

    func testClampsTheCooldownToItsRange() {
        preferences.wakeCooldownSeconds = 9_000
        XCTAssertEqual(preferences.wakeCooldownSeconds, Preferences.wakeCooldownRange.upperBound)

        preferences.wakeCooldownSeconds = 1
        XCTAssertEqual(preferences.wakeCooldownSeconds, Preferences.wakeCooldownRange.lowerBound)

        defaults.set(Double.nan, forKey: Preferences.Key.wakeCooldownSeconds)
        XCTAssertEqual(preferences.wakeCooldownSeconds, WakeWatcher.Config.default.cooldown)
    }

    /// On by default, unlike the wake watch: this one only ever stops a sleep,
    /// and the cost of it being wrong is a dialog rather than a lost session.
    func testRemoteSessionsAreProtectedByDefault() {
        XCTAssertTrue(preferences.protectRemoteSessions)
        XCTAssertTrue(preferences.wakeConfig.protectsRemoteSessions)
    }

    func testRoundTripsTheRemoteSessionSetting() {
        preferences.protectRemoteSessions = false
        let reloaded = Preferences(defaults: defaults)
        XCTAssertFalse(reloaded.protectRemoteSessions)
        XCTAssertFalse(reloaded.wakeConfig.protectsRemoteSessions)
    }

    func testSleepMethodDefaultsToAutoAndRoundTrips() {
        XCTAssertEqual(preferences.sleepMethod, .auto)

        // A method every shape of the build has, so the round trip is about
        // storage rather than about which routes were compiled in.
        preferences.sleepMethod = .powerManagement
        XCTAssertEqual(Preferences(defaults: defaults).sleepMethod, .powerManagement)
    }

    /// It is set by hand with `defaults write`, so it will be misspelled. An
    /// app that cannot sleep at all is a worse answer than ignoring the typo.
    func testUnreadableSleepMethodFallsBackToAuto() {
        defaults.set("carrier pigeon", forKey: Preferences.Key.sleepMethod)
        XCTAssertEqual(preferences.sleepMethod, .auto)

        defaults.set(42, forKey: Preferences.Key.sleepMethod)
        XCTAssertEqual(preferences.sleepMethod, .auto)
    }

    func testSleepMethodIgnoresCase() {
        defaults.set("IOKit", forKey: Preferences.Key.sleepMethod)
        XCTAssertEqual(preferences.sleepMethod, .powerManagement)

        #if !SLEEPPY_STORE
        defaults.set("AppleScript", forKey: Preferences.Key.sleepMethod)
        XCTAssertEqual(preferences.sleepMethod, .appleScript)
        #endif
    }

    /// A store build reading defaults a direct build wrote. `applescript` is
    /// not a method it has, and the answer is the default rather than a crash
    /// or a route that cannot sleep anything.
    func testAMethodThisBuildDoesNotHaveFallsBackToAuto() {
        defaults.set("applescript", forKey: Preferences.Key.sleepMethod)
        #if SLEEPPY_STORE
        XCTAssertEqual(preferences.sleepMethod, .auto)
        #else
        XCTAssertEqual(preferences.sleepMethod, .appleScript)
        #endif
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

    func testTheKeepAwakeLengthStartsAtTwoHoursAndIsRemembered() {
        XCTAssertEqual(preferences.keepAwakeDuration, .default)

        preferences.keepAwakeDuration = KeepAwakeDuration(minutes: 95)
        XCTAssertEqual(Preferences(defaults: defaults).keepAwakeDuration.minutes, 95)
    }

    func testAHostileKeepAwakeLengthIsClamped() {
        defaults.set(-100.0, forKey: Preferences.Key.keepAwakeSeconds)
        XCTAssertEqual(preferences.keepAwakeDuration.minutes, KeepAwakeDuration.range.lowerBound)

        defaults.set(1e9, forKey: Preferences.Key.keepAwakeSeconds)
        XCTAssertEqual(preferences.keepAwakeDuration.minutes, KeepAwakeDuration.range.upperBound)

        defaults.set(Double.nan, forKey: Preferences.Key.keepAwakeSeconds)
        XCTAssertEqual(preferences.keepAwakeDuration, .default)
    }

    func testKeepAwakeKeepsTheDisplayOnUntilToldOtherwise() {
        XCTAssertFalse(preferences.keepAwakeLetsDisplaySleep)

        preferences.keepAwakeLetsDisplaySleep = true
        XCTAssertTrue(Preferences(defaults: defaults).keepAwakeLetsDisplaySleep)
    }
}
