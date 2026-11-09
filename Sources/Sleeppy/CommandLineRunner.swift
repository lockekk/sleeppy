import AppKit
import QuartzCore
import SleeppyCore

/// Runs everything `Sleeppy <command>` can do, and returns the process exit
/// code. The decisions live in `SleeppyCore`; this is the part that reads the
/// machine, prints, and talks to the running app.
enum CommandLineRunner {
    static let bundleIdentifier = "com.lockekk.sleeppy"
    /// The scheme registered in Info.plist. A real sleep is handed to the
    /// running app through this rather than performed here — see `runSleep`.
    static let urlScheme = "sleeppy"

    enum ExitCode {
        static let ok: Int32 = 0
        static let failed: Int32 = 1
        static let usage: Int32 = 2
        static let refusedRemoteSessions: Int32 = 3
        static let timedOut: Int32 = 4
        static let notRunning: Int32 = 5
    }

    static func run(_ command: SleeppyCommand) -> Int32 {
        switch command {
        case .runApp:
            // Handled by main.swift, which has to stay on the main thread and
            // never return. Reaching here would be a bug.
            return ExitCode.usage
        case let .probe(json):
            return runProbe(json: json)
        case let .status(json):
            return runStatus(json: json)
        case let .sleep(options):
            return runSleep(options)
        case .cancel:
            return runCancel()
        case .help:
            print(CommandLineParser.usage)
            return ExitCode.ok
        case .version:
            print(version ?? "(not a bundle)")
            return ExitCode.ok
        }
    }

    // MARK: - Reading

    private static func runProbe(json: Bool) -> Int32 {
        let preferences = Preferences()
        let report = ProbeReport(
            wakeReason: IOKitWakeReasonReader().wakeReason(),
            secondsSinceInput: SystemInputActivityMonitor().secondsSinceAnyInput(),
            remoteSessions: SystemRemoteSessionMonitor().activeRemoteSessions(),
            protectRemoteSessions: preferences.protectRemoteSessions,
            method: preferences.sleepMethod,
            countdown: preferences.countdownSeconds,
            quiet: preferences.quietSeconds,
            sleepAssertions: SystemSleepAssertionMonitor().sleepPreventingAssertions()
        )
        print(json ? report.json : report.text)
        // A probe reports; it does not judge. Exit 0 even when the verdict is
        // "would not sleep", so a script can tell "I read the machine" from "I
        // could not read the machine".
        return ExitCode.ok
    }

    private static func runStatus(json: Bool) -> Int32 {
        let preferences = Preferences()
        let report = StatusReport(
            isRunning: !otherRunningInstances.isEmpty,
            countdown: preferences.countdownSeconds,
            quiet: preferences.quietSeconds,
            method: preferences.sleepMethod,
            protectRemoteSessions: preferences.protectRemoteSessions,
            autoSleepAfterWake: preferences.autoSleepAfterWake,
            wakeCooldown: preferences.wakeCooldownSeconds,
            version: version
        )
        print(json ? report.json : report.text)
        return ExitCode.ok
    }

    // MARK: - Sleeping

    private static func runSleep(_ options: SleepOptions) -> Int32 {
        // Checked before the dry-run branch as well: a dry run that skipped the
        // guard would report "would sleep" for a sequence that a real run would
        // have refused, which is the one lie a rehearsal must not tell.
        if let refusal = refuseForRemoteSessions(options) { return refusal }

        if options.dryRun { return runDryRun(options) }

        guard let app = otherRunningInstances.first else {
            fail("Sleeppy is not running, so there is nothing to drive.",
                 hint: "Launch it with `open build/Sleeppy.app`, or rehearse with "
                     + "`Sleeppy sleep --dry-run`.")
            return ExitCode.notRunning
        }

        var components = URLComponents()
        components.scheme = urlScheme
        components.host = "sleep"
        components.queryItems = [
            URLQueryItem(name: "countdown", value: String(options.countdown)),
            URLQueryItem(name: "quiet", value: String(options.quiet)),
            // Carried through so the app does not raise a modal nobody is
            // sitting in front of: the refusal above already settled this.
            URLQueryItem(name: "yes", value: options.confirmed ? "1" : "0"),
        ]

        guard let url = components.url, NSWorkspace.shared.open(url) else {
            fail("Could not hand the request to Sleeppy (pid \(app.processIdentifier)).")
            return ExitCode.failed
        }

        if options.json {
            print(#"{"delivered": true, "pid": \#(app.processIdentifier)}"#)
        } else {
            print("Armed. \(SecondsFormatter.string(options.countdown)) countdown, then "
                + "\(SecondsFormatter.string(options.quiet)) of stillness — watch the menu bar.")
            print("Cancel with `Sleeppy cancel` or the menu.")
        }
        // The request is delivered, not completed. `open` is one-way, and
        // inventing a reply channel to turn this into "the Mac slept" would be
        // a moving part earning nothing: the screen going dark is the report.
        return ExitCode.ok
    }

    /// The real coordinator, the real clock, the real mouse — and a sleeper that
    /// records instead of sleeping. Needs no running app.
    private static func runDryRun(_ options: SleepOptions) -> Int32 {
        if !options.json {
            print("Dry run — this will not sleep the Mac.")
            print("  timing:  \(SecondsFormatter.string(options.countdown)) countdown, then "
                + "\(SecondsFormatter.string(options.quiet)) of stillness")
            print("  method:  \(options.method.rawValue) (never called in a dry run)")
        }

        let sleeper = RecordingSleeper()
        let driver = SleepDriver(
            configProvider: { options.config },
            sleeper: sleeper,
            protectsRemoteSessions: { Preferences().protectRemoteSessions }
        )
        // No confirmer: a CLI has nowhere to put the dialog, so somebody who
        // logs in remotely mid-rehearsal ends it, exactly as the guard above
        // would have refused them at the start.

        var restarts = 0
        var settlingSince: TimeInterval?
        var lastQuietRemaining: TimeInterval?
        var announcedSettling = false

        driver.onPhaseChange = { phase in
            guard case let .settling(quietRemaining) = phase else { return }
            if settlingSince == nil { settlingSince = CACurrentMediaTime() }
            if !announcedSettling, !options.json {
                announcedSettling = true
                print("  countdown done — waiting for the mouse to hold still…")
            }
            // The quiet window only ever counts down, so an increase is the
            // mouse having moved and bought the whole window back.
            if let previous = lastQuietRemaining, quietRemaining > previous {
                restarts += 1
            }
            lastQuietRemaining = quietRemaining
        }

        let started = CACurrentMediaTime()
        let deadline = options.timeout.map { started + $0 }
        func refused() -> Int32 {
            finish(
                DryRunReport(
                    outcome: .refusedRemoteSessions,
                    total: CACurrentMediaTime() - started,
                    settling: settlingSince.map { CACurrentMediaTime() - $0 } ?? 0,
                    restarts: restarts,
                    reachedSettling: settlingSince != nil,
                    countdown: options.countdown,
                    quiet: options.quiet
                ),
                json: options.json
            )
        }
        // `--yes` got past the guard above, so whoever is logged in now is
        // agreed to; only somebody new is asked about.
        guard driver.arm(acknowledgingRemoteSessions: options.confirmed) else { return refused() }

        while !sleeper.didSleep {
            // Back to idle without the sleeper having been called is the
            // driver declining at the last moment.
            if case .idle = driver.phase { return refused() }
            if let deadline, CACurrentMediaTime() >= deadline {
                driver.cancel()
                return finish(
                    DryRunReport(
                        outcome: .timedOut,
                        total: CACurrentMediaTime() - started,
                        settling: settlingSince.map { CACurrentMediaTime() - $0 } ?? 0,
                        restarts: restarts,
                        reachedSettling: settlingSince != nil,
                        countdown: options.countdown,
                        quiet: options.quiet
                    ),
                    json: options.json
                )
            }
            // The driver's timer is on the main run loop in `.common`, which
            // `.default` belongs to. Nothing advances unless this pumps.
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }

        let ended = CACurrentMediaTime()
        return finish(
            DryRunReport(
                outcome: .wouldSleep,
                total: ended - started,
                settling: settlingSince.map { ended - $0 } ?? 0,
                restarts: restarts,
                reachedSettling: settlingSince != nil,
                countdown: options.countdown,
                quiet: options.quiet
            ),
            json: options.json
        )
    }

    private static func finish(_ report: DryRunReport, json: Bool) -> Int32 {
        print(json ? report.json : report.text)
        return report.exitCode
    }

    private static func runCancel() -> Int32 {
        guard !otherRunningInstances.isEmpty else {
            fail("Sleeppy is not running, so there is nothing to cancel.")
            return ExitCode.notRunning
        }
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = "cancel"
        guard let url = components.url, NSWorkspace.shared.open(url) else {
            fail("Could not hand the request to Sleeppy.")
            return ExitCode.failed
        }
        print("Cancelled.")
        return ExitCode.ok
    }

    // MARK: - Guards and helpers

    /// The same question `SleepDriver.confirmSleepWithRemoteSessions` puts to
    /// the user in the app,
    /// answered without a dialog. A CLI has nowhere to put a modal, and the
    /// status item's dialog defaults to Cancel, so refusing is the faithful
    /// translation — and it makes the automatable path the safe one.
    private static func refuseForRemoteSessions(_ options: SleepOptions) -> Int32? {
        guard !options.confirmed else { return nil }
        guard Preferences().protectRemoteSessions else { return nil }
        let sessions = SystemRemoteSessionMonitor().activeRemoteSessions()
        guard !sessions.isEmpty else { return nil }

        let hosts = sessions.map(\.host).filter { !$0.isEmpty }
        let who = hosts.isEmpty ? "origin unreadable" : hosts.joined(separator: ", ")
        fail("Refusing: \(sessions.count) remote "
                + "\(sessions.count == 1 ? "session" : "sessions") open (\(who)).",
             hint: "Sleeping now would disconnect them. Pass --yes if you mean it.")
        return ExitCode.refusedRemoteSessions
    }

    /// Every other Sleeppy on this machine. Filtering by pid matters: this
    /// process is the same binary out of the same bundle, and counting itself
    /// would make `sleep` believe an app was listening when none is.
    private static var otherRunningInstances: [NSRunningApplication] {
        let mine = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleIdentifier)
            .filter { $0.processIdentifier != mine }
    }

    private static var version: String? {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    static func fail(_ message: String, hint: String? = nil) {
        var text = "Sleeppy: \(message)\n"
        if let hint { text += "  \(hint)\n" }
        FileHandle.standardError.write(Data(text.utf8))
    }
}

/// Stands in for a real sleeper during `--dry-run`. The one faked step in an
/// otherwise real sequence.
private final class RecordingSleeper: SystemSleeping {
    private(set) var didSleep = false

    func sleepNow(completion: @escaping (Result<SleepRoute, Error>) -> Void) {
        didSleep = true
        // Nothing reads the route. It reports the one a real run would have
        // reached first anyway, so the fake never claims to be a rung it is
        // standing in for.
        completion(.success(.powerManagement))
    }
}
