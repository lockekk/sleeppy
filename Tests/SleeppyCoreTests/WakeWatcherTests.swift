import XCTest
@testable import SleeppyCore

/// Drives `WakeWatcher.tick()` by hand against a fake clock, so a two-minute
/// cooldown runs in microseconds and the Mac never actually goes anywhere.
final class WakeWatcherTests: XCTestCase {
    private var clock: TimeInterval = 100
    private var input: FakeInput!
    private var reader: FakeWakeReasonReader!
    private var remote: FakeRemoteSessions!
    private var assertions: FakeSleepAssertions!
    private var config = WakeWatcher.Config(isEnabled: true, cooldown: 120)
    private var sleepRequests = 0

    override func setUp() {
        super.setUp()
        clock = 100
        sleepRequests = 0
        config = WakeWatcher.Config(isEnabled: true, cooldown: 120)
        input = FakeInput()
        input.clock = { [unowned self] in self.clock }
        // The wake itself: something was touched at the moment the Mac woke.
        input.lastInputAt = 100
        reader = FakeWakeReasonReader()
        // Nobody logged in from anywhere, which is the ordinary case every
        // other test in this file assumes.
        remote = FakeRemoteSessions()
        // Likewise an idle machine: nothing holding sleep off.
        assertions = FakeSleepAssertions()
    }

    private func makeWatcher() -> WakeWatcher {
        let watcher = WakeWatcher(
            configProvider: { [unowned self] in self.config },
            reasonReader: reader,
            input: input,
            remote: remote,
            assertions: assertions,
            tickInterval: 1,
            now: { [unowned self] in self.clock }
        )
        watcher.onSleepRequested = { [unowned self] in self.sleepRequests += 1 }
        return watcher
    }

    /// Ticks once a second, the way the real timer does.
    private func run(_ watcher: WakeWatcher, seconds: TimeInterval) {
        for _ in 0..<Int(seconds) {
            clock += 1
            watcher.tick()
        }
    }

    // MARK: - The point of the thing

    func testSleepsAgainWhenNothingIsTouchedForTheWholeCooldown() {
        let watcher = makeWatcher()
        watcher.systemDidWake()
        XCTAssertTrue(watcher.isWatching)

        run(watcher, seconds: 119)
        XCTAssertEqual(sleepRequests, 0, "still inside the cooldown")

        run(watcher, seconds: 1)
        XCTAssertEqual(sleepRequests, 1)
        XCTAssertFalse(watcher.isWatching)
    }

    func testAnyInputAtAllCallsItOff() {
        let watcher = makeWatcher()
        watcher.systemDidWake()

        run(watcher, seconds: 30)
        input.touch()
        run(watcher, seconds: 1)
        XCTAssertFalse(watcher.isWatching, "somebody is here")

        run(watcher, seconds: 600)
        XCTAssertEqual(sleepRequests, 0)
    }

    /// The knock that did the waking is still arriving as the watch starts, and
    /// a mouse it nudged keeps rolling for a moment. Counting that as a person
    /// would mean the watch never survived its own first second.
    func testTheWakeEventItselfIsNotMistakenForAPerson() {
        let watcher = makeWatcher()
        watcher.systemDidWake()

        // The tail of the knock: events at +0.5s and +1s, then nothing.
        clock += 0.5
        input.touch()
        watcher.tick()
        clock += 0.5
        input.touch()
        watcher.tick()
        XCTAssertTrue(watcher.isWatching)

        run(watcher, seconds: 200)
        XCTAssertEqual(sleepRequests, 1)
    }

    /// A touch just past the grace is a person, not the knock.
    func testInputAfterTheGraceIsAPerson() {
        let watcher = makeWatcher()
        watcher.systemDidWake()

        clock += 3
        input.touch()
        run(watcher, seconds: 5)
        XCTAssertFalse(watcher.isWatching)
        XCTAssertEqual(sleepRequests, 0)
    }

    // MARK: - Which wakes are watched

    func testDeliberateWakesAreLeftAlone() {
        for reason in [WakeReason.deliberate, .scheduled, .network, .unknown] {
            sleepRequests = 0
            clock = 100
            reader.reason = reason
            let watcher = makeWatcher()
            watcher.systemDidWake()

            XCTAssertFalse(watcher.isWatching, "\(reason)")
            run(watcher, seconds: 600)
            XCTAssertEqual(sleepRequests, 0, "\(reason)")
        }
    }

    // MARK: - A busy machine is not an abandoned one

    /// The failure this exists to stop: a wake nobody follows up on, with a
    /// backup running. Every other check in the watcher reads this as an empty
    /// desk, because it is one.
    func testDoesNotSleepWhileSomethingIsHoldingSleepOff() {
        assertions.startBackup()
        let watcher = makeWatcher()
        watcher.systemDidWake()

        // The watch starts — a wake is too noisy to judge on — and ends at the
        // first tick past the grace, having found the backup still there.
        run(watcher, seconds: 600)
        XCTAssertEqual(sleepRequests, 0)
        XCTAssertFalse(watcher.isWatching)
    }

    /// The regression that shipped and was caught on a real Mac the same day.
    ///
    /// `WindowServer` takes out `PreventSystemSleep` at the instant of a full
    /// wake and drops it a second later. Asking about assertions *at the wake*
    /// therefore found one every single time, started no watch at all, and the
    /// feature never fired once. Recorded verbatim from `pmset -g log`:
    ///
    ///     20:21:29  Wake — DarkWake to FullWake … UserActivity Assertion
    ///     20:21:29  WindowServer Created  PreventSystemSleep "…WindowServer.PUIDS"
    ///     20:21:30  WindowServer Released PreventSystemSleep "…WindowServer.PUIDS"
    func testAnAssertionHeldOnlyAtTheWakeDoesNotPreventTheWatch() {
        assertions.held = [SleepAssertion(type: "PreventSystemSleep",
                                          name: "com.apple.WindowServer.PUIDS",
                                          owner: "WindowServer")]
        let watcher = makeWatcher()
        watcher.systemDidWake()
        XCTAssertTrue(watcher.isWatching, "the wake's own noise is not work")

        // Held for the first second, exactly as the log shows, then gone.
        run(watcher, seconds: 1)
        assertions.finish()
        run(watcher, seconds: 120)

        XCTAssertEqual(sleepRequests, 1)
    }

    /// The same assertion, held throughout. It is the display being on, filed
    /// under a system-sleep type, and it must not count even mid-watch — it
    /// comes back on every display tickle.
    func testWindowServerDisplayAssertionIsNeverWork() {
        assertions.held = [SleepAssertion(type: "PreventSystemSleep",
                                          name: "com.apple.WindowServer.PUIDS",
                                          owner: "WindowServer")]
        let watcher = makeWatcher()
        watcher.systemDidWake()

        run(watcher, seconds: 121)
        XCTAssertEqual(sleepRequests, 1)
    }

    /// The commonest case in practice: the machine is idle at the wake and
    /// something starts up seconds later — a wake-triggered backup or sync.
    func testStandsDownWhenWorkStartsDuringTheCooldown() {
        let watcher = makeWatcher()
        watcher.systemDidWake()
        XCTAssertTrue(watcher.isWatching)

        run(watcher, seconds: 30)
        assertions.startBackup()
        run(watcher, seconds: 200)

        XCTAssertEqual(sleepRequests, 0)
        XCTAssertFalse(watcher.isWatching)
    }

    /// `powerd` says "the display is on" as a sleep assertion, and after a wake
    /// the display is always on. Counting it would mean the feature could never
    /// fire once — the exact silent failure this is meant to avoid.
    func testPowerdDisplayBookkeepingIsNotWork() {
        assertions.displayIsOn()
        let watcher = makeWatcher()
        watcher.systemDidWake()

        XCTAssertTrue(watcher.isWatching)
        run(watcher, seconds: 121)
        XCTAssertEqual(sleepRequests, 1)
    }

    /// The one that was actually costing sleeps, and the reason this file grew
    /// a third bookkeeping case.
    ///
    /// `sharingd` takes out `Handoff` while Continuity advertises, and holds it
    /// for minutes — median 2m12s across 135 holds on this Mac, longest 14m57s.
    /// It coincided with only 3 of the last 22 full wakes, but a cooldown worth
    /// setting expires well inside one, so whenever it did coincide the watch
    /// stood down about two seconds in and that wake went unslept. Intermittent
    /// by nature, which is why it read as the feature being unreliable rather
    /// than broken. From `pmset -g log`:
    ///
    ///     10:33:08  Wake — USB2_wake … /HID Activity
    ///     10:33:09  sharingd Created  PreventUserIdleSystemSleep "Handoff"
    ///     10:33:38  ← cooldown would have expired here
    ///     10:36:01  sharingd Released PreventUserIdleSystemSleep "Handoff"
    func testHandoffAdvertisingIsNeverWork() {
        assertions.handoffAdvertising()
        let watcher = makeWatcher()
        watcher.systemDidWake()

        XCTAssertTrue(watcher.isWatching, "Continuity advertising is not work")
        // Held throughout, well past the cooldown, exactly as the log shows.
        run(watcher, seconds: 121)
        XCTAssertEqual(sleepRequests, 1)
    }

    /// The failure traced on 2026-09-17, and the reason work now has to last.
    ///
    /// `runningboardd` takes out a `PreventUserIdleSystemSleep` on behalf of
    /// whichever background network service woke up with the Mac, and drops it
    /// one second later. Ten seconds into a thirty-second cooldown, with nobody
    /// touching anything:
    ///
    ///     18:22:24  Wake … USB2_wake … /UserActivity Assertion
    ///     18:22:34  runningboardd  …nsurlsessiond…:com.apple.CFNetwork.StorageDB
    ///     18:22:35  gone again
    ///
    /// One tick against it ended the watch for good. What that looked like from
    /// the menu bar was a countdown reaching 0:20 and disappearing.
    func testAnAssertionHeldForOneSecondDoesNotEndTheWatch() {
        let watcher = makeWatcher()
        watcher.systemDidWake()

        run(watcher, seconds: 10)
        assertions.networkServiceBlip()
        run(watcher, seconds: 1)
        XCTAssertTrue(watcher.isWatching, "a second is not work")
        assertions.finish()

        run(watcher, seconds: 120)
        XCTAssertEqual(sleepRequests, 1)
    }

    /// The other side of it: something that is still there three seconds later
    /// is real, and the watch ends as it always did. The wait is what is new —
    /// a backup is not slept through while it is being given the benefit of the
    /// doubt.
    func testWorkThatLastsStandsTheWatchDownAfterTheGrace() {
        let watcher = makeWatcher()
        watcher.systemDidWake()

        run(watcher, seconds: 10)
        assertions.startBackup()
        run(watcher, seconds: 2)
        XCTAssertTrue(watcher.isWatching, "still inside the grace")

        run(watcher, seconds: 2)
        XCTAssertFalse(watcher.isWatching, "a backup is work")
        run(watcher, seconds: 200)
        XCTAssertEqual(sleepRequests, 0)
    }

    /// A blip landing exactly on the deadline delays the sleep rather than
    /// cancelling it, and delays it only by its own length: the deadline itself
    /// never moves.
    func testABlipAtTheDeadlineDelaysTheSleepRatherThanCancellingIt() {
        let watcher = makeWatcher()
        watcher.systemDidWake()

        run(watcher, seconds: 119)
        assertions.networkServiceBlip(service: "com.apple.akd")
        run(watcher, seconds: 2)
        XCTAssertEqual(sleepRequests, 0, "not slept into something unresolved")
        XCTAssertTrue(watcher.isWatching)

        assertions.finish()
        run(watcher, seconds: 1)
        XCTAssertEqual(sleepRequests, 1, "and it goes the moment the blip clears")
    }

    /// The limit of the exemption above. `sharingd` also runs AirDrop, and a
    /// transfer in flight is work worth keeping the machine up for, so the
    /// process is excused by assertion name and never wholesale.
    func testSharingdUnderAnotherNameIsStillWork() {
        assertions.startAirDropTransfer()
        let watcher = makeWatcher()
        watcher.systemDidWake()

        run(watcher, seconds: 121)
        XCTAssertEqual(sleepRequests, 0)
        XCTAssertFalse(watcher.isWatching)
    }

    // MARK: - Wakes that are not wakes

    /// The failure reported on 2026-09-12, and the reason the screen is now
    /// watched separately from the machine.
    ///
    /// This Mac takes maintenance wakes all night, so it is usually already in
    /// DarkWake when somebody touches the mouse. That does not wake it — it
    /// promotes it — and `didWakeNotification` fired hours earlier against the
    /// maintenance wake, which is correctly not watched:
    ///
    ///     19:39:43  DarkWake from Deep Idle … rtc/Maintenance
    ///     20:03:26  Wake — DarkWake to FullWake … due to HID Activity
    ///
    /// 0 of 5 promoted wakes were slept in the two days before this, against
    /// 2 of 4 direct ones, and one of them left the Mac awake 224 minutes.
    func testAPromotedDarkWakeArmsWhenTheScreenComesOn() {
        let watcher = makeWatcher()
        watcher.systemWillSleep()

        // The maintenance wake. Nothing to watch, and nothing is watched.
        reader.reason = .scheduled
        watcher.systemDidWake()
        XCTAssertFalse(watcher.isWatching, "a timer wake is not a knocked desk")

        // Minutes of DarkWake, screen still off, then the mouse is nudged.
        clock += 1_400
        input.lastInputAt = clock
        reader.reason = .hid
        watcher.screensDidWake()

        XCTAssertTrue(watcher.isWatching, "the promotion is the wake that counts")
        run(watcher, seconds: 121)
        XCTAssertEqual(sleepRequests, 1)
    }

    /// The reason `screensDidWake()` is not simply wired to `systemDidWake()`.
    ///
    /// The screen also comes on when it has merely timed out in front of
    /// somebody who never left, and arming there would sleep a Mac being read
    /// from — a worse bug than the one being fixed. Only a screen coming back
    /// from an actual sleep counts.
    func testAScreenThatMerelyTimedOutArmsNothing() {
        let watcher = makeWatcher()
        reader.reason = .hid

        // No sleep anywhere in this sequence: the machine never went away.
        watcher.screensDidWake()

        XCTAssertFalse(watcher.isWatching)
        run(watcher, seconds: 121)
        XCTAssertEqual(sleepRequests, 0)
    }

    /// The flag is spent by the first screen wake, not held indefinitely.
    /// Otherwise an evening's second display timeout would arm a watch on the
    /// strength of a sleep that happened hours earlier.
    func testOnlyTheFirstScreenWakeAfterASleepCounts() {
        let watcher = makeWatcher()
        watcher.systemWillSleep()
        reader.reason = .hid

        watcher.screensDidWake()
        XCTAssertTrue(watcher.isWatching)
        watcher.cancel()

        // Display times out later in the same session and comes back.
        clock += 3_600
        input.lastInputAt = clock
        watcher.screensDidWake()

        XCTAssertFalse(watcher.isWatching, "no sleep since, so nothing to watch for")
        run(watcher, seconds: 121)
        XCTAssertEqual(sleepRequests, 0)
    }

    /// A direct full wake still arms through `systemDidWake()`, and the screen
    /// notification that follows it a moment later must not double-arm into a
    /// second, later deadline.
    func testADirectWakeIsNotRearmedByTheScreenFollowingIt() {
        let watcher = makeWatcher()
        watcher.systemWillSleep()
        reader.reason = .hid
        watcher.systemDidWake()
        XCTAssertTrue(watcher.isWatching)

        // Half the cooldown gone, then the screen reports itself awake.
        run(watcher, seconds: 60)
        watcher.screensDidWake()

        // 61 more seconds: enough for the original deadline, not for a restart.
        run(watcher, seconds: 61)
        XCTAssertEqual(sleepRequests, 1, "the screen must not have moved the deadline")
    }

    /// One reason is watched and only one. A knocked desk is what this feature
    /// is for, and a wake the classifier could not read is not evidence of one.
    func testOnlyHIDWakesAreWatched() {
        sleepRequests = 0
        clock = 100
        input.lastInputAt = clock
        reader.reason = .hid
        let watcher = makeWatcher()
        watcher.systemDidWake()

        run(watcher, seconds: 121)
        XCTAssertEqual(sleepRequests, 1)
    }

    func testRecordsTheReasonEvenWhenItDoesNotWatch() {
        reader.reason = .network
        let watcher = makeWatcher()
        watcher.systemDidWake()
        XCTAssertEqual(watcher.lastWakeReason, .network)
    }

    func testDoesNothingWhenTurnedOff() {
        config.isEnabled = false
        let watcher = makeWatcher()
        watcher.systemDidWake()

        XCTAssertFalse(watcher.isWatching)
        run(watcher, seconds: 600)
        XCTAssertEqual(sleepRequests, 0)
    }

    // MARK: - Somebody logged in from elsewhere

    /// The hazard this exists for: an SSH session touches no keyboard the input
    /// monitor can see, so a machine in active use looks exactly like an
    /// abandoned one. Sleeping would cut them off mid-command.
    func testDoesNotWatchWhenSomebodyIsAlreadyLoggedInRemotely() {
        remote.connect()
        let watcher = makeWatcher()
        watcher.systemDidWake()

        XCTAssertFalse(watcher.isWatching, "somebody is working from elsewhere")
        run(watcher, seconds: 600)
        XCTAssertEqual(sleepRequests, 0)
    }

    /// Checked every tick, not just at wake — connecting during the cooldown is
    /// somebody arriving, and they are as much a person as one at the desk.
    func testStandsDownWhenARemoteSessionConnectsDuringTheCooldown() {
        let watcher = makeWatcher()
        watcher.systemDidWake()

        run(watcher, seconds: 30)
        XCTAssertTrue(watcher.isWatching)

        remote.connect()
        run(watcher, seconds: 1)
        XCTAssertFalse(watcher.isWatching)

        run(watcher, seconds: 600)
        XCTAssertEqual(sleepRequests, 0)
    }

    /// A session that drops during the cooldown takes its protection with it —
    /// nobody is out there any more, so the watch runs to its end.
    func testASessionThatDisconnectsAgainDoesNotHoldTheWatchOff() {
        remote.connect()
        let watcher = makeWatcher()
        remote.disconnect()
        watcher.systemDidWake()

        run(watcher, seconds: 121)
        XCTAssertEqual(sleepRequests, 1)
    }

    func testSleepsAnywayWhenTheProtectionIsTurnedOff() {
        config.protectsRemoteSessions = false
        remote.connect()
        let watcher = makeWatcher()
        watcher.systemDidWake()

        XCTAssertTrue(watcher.isWatching, "the user asked for this")
        run(watcher, seconds: 121)
        XCTAssertEqual(sleepRequests, 1)
    }

    /// The setting is snapshotted at wake like the cooldown is, so turning the
    /// protection off cannot strand a watch that started under it.
    func testTheSettingIsReadAtWakeTime() {
        let watcher = makeWatcher()
        watcher.systemDidWake()

        config.protectsRemoteSessions = false
        remote.connect()
        run(watcher, seconds: 121)
        XCTAssertEqual(sleepRequests, 0, "this watch began under the old setting")
    }

    // MARK: - Ending the watch some other way

    /// Whoever put the machine to sleep, that was the goal. The watch just ends.
    func testASleepFromAnywhereElseEndsTheWatch() {
        let watcher = makeWatcher()
        watcher.systemDidWake()
        run(watcher, seconds: 30)

        watcher.systemWillSleep()
        XCTAssertFalse(watcher.isWatching)

        run(watcher, seconds: 600)
        XCTAssertEqual(sleepRequests, 0, "the Mac is already asleep")
    }

    func testCancelEndsTheWatch() {
        let watcher = makeWatcher()
        watcher.systemDidWake()
        watcher.cancel()

        XCTAssertFalse(watcher.isWatching)
        run(watcher, seconds: 600)
        XCTAssertEqual(sleepRequests, 0)
    }

    func testSleepIsRequestedOnlyOncePerWake() {
        let watcher = makeWatcher()
        watcher.systemDidWake()

        run(watcher, seconds: 600)
        XCTAssertEqual(sleepRequests, 1)
    }

    /// Wake, sleep, wake again: the second wake gets its own full cooldown.
    func testASecondWakeStartsAFreshCooldown() {
        let watcher = makeWatcher()
        watcher.systemDidWake()
        run(watcher, seconds: 60)

        watcher.systemWillSleep()
        clock += 3_600
        input.lastInputAt = clock
        watcher.systemDidWake()

        run(watcher, seconds: 119)
        XCTAssertEqual(sleepRequests, 0, "the first watch's 60 seconds do not carry over")
        run(watcher, seconds: 1)
        XCTAssertEqual(sleepRequests, 1)
    }

    func testSettingsAreReadAtWakeTime() {
        let watcher = makeWatcher()
        config.cooldown = 30
        watcher.systemDidWake()

        run(watcher, seconds: 31)
        XCTAssertEqual(sleepRequests, 1)
    }

    // MARK: - Reporting

    func testReportsRemainingWhileWatchingAndNilOnceDone() {
        let watcher = makeWatcher()
        var reported: [TimeInterval?] = []
        watcher.onWatchChange = { reported.append($0) }

        watcher.systemDidWake()
        XCTAssertEqual(reported.last ?? nil, 120)

        run(watcher, seconds: 20)
        XCTAssertEqual(reported.last ?? nil, 100)

        input.touch()
        run(watcher, seconds: 1)
        XCTAssertEqual(reported.count, 22)
        XCTAssertNil(reported.last ?? nil, "nil means nothing is being watched")
    }

    func testRemainingIsNilWhenIdle() {
        let watcher = makeWatcher()
        XCTAssertNil(watcher.remaining)
    }
}

// MARK: - Fakes

/// Reports the age of the last input against the same fake clock the watcher
/// reads, so "nobody touched it" needs no bookkeeping in the tests.
private final class FakeInput: InputActivityMonitoring {
    var clock: () -> TimeInterval = { 0 }
    var lastInputAt: TimeInterval = 0

    func secondsSinceAnyInput() -> TimeInterval { clock() - lastInputAt }

    /// Somebody touches something, right now.
    func touch() { lastInputAt = clock() }
}

private final class FakeWakeReasonReader: WakeReasonReading {
    var reason: WakeReason = .hid
    func wakeReason() -> WakeReason { reason }
}

/// The machine getting busy and going quiet again, without needing a backup to
/// actually run.
private final class FakeSleepAssertions: SleepAssertionReading {
    var held: [SleepAssertion] = []

    func sleepPreventingAssertions() -> [SleepAssertion] { held }

    func startBackup() {
        held = [SleepAssertion(type: "PreventUserIdleSystemSleep",
                               name: "Time Machine backup in progress",
                               owner: "backupd")]
    }

    /// What `powerd` holds for as long as the screen is lit, read verbatim off
    /// a live Mac. Present on every wake, so if this counted the watch could
    /// never run at all.
    func displayIsOn() {
        held = [SleepAssertion(type: "PreventUserIdleSystemSleep",
                               name: "Powerd - Prevent sleep while display is on",
                               owner: "powerd")]
    }

    /// What `sharingd` holds from the instant of every full wake while
    /// Continuity re-advertises, read verbatim off a live Mac. Like the two
    /// above it is present on every wake, and it outlasts any usable cooldown.
    func handoffAdvertising() {
        held = [SleepAssertion(type: "PreventUserIdleSystemSleep",
                               name: "Handoff",
                               owner: "sharingd")]
    }

    /// The same process doing something that genuinely is work. The name is
    /// invented — only `Handoff` has been read off a live Mac — which is the
    /// point: an unrecognised name from this owner must still count.
    func startAirDropTransfer() {
        held = [SleepAssertion(type: "PreventUserIdleSystemSleep",
                               name: "AirDrop transfer in progress",
                               owner: "sharingd")]
    }

    /// What `runningboardd` holds on behalf of a background network service for
    /// about a second after a wake, read verbatim off a live Mac. The service
    /// in the name changes — `nsurlsessiond` on one wake, `akd` on the next —
    /// so this is the shape of the thing rather than a name worth matching.
    func networkServiceBlip(service: String = "com.apple.nsurlsessiond") {
        held = [SleepAssertion(
            type: "PreventUserIdleSystemSleep",
            name: "osservice<\(service)(501)>624-966-111208:com.apple.CFNetwork.StorageDB",
            owner: "runningboardd")]
    }

    func finish() { held = [] }
}

/// Somebody logging in and out from elsewhere, without needing a second machine
/// to log in from.
private final class FakeRemoteSessions: RemoteSessionDetecting {
    var sessions: [RemoteSession] = []

    func activeRemoteSessions() -> [RemoteSession] { sessions }

    func connect(from host: String = "100.101.102.103") {
        sessions = [RemoteSession(host: host)]
    }

    func disconnect() { sessions = [] }
}
