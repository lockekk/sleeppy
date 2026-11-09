import Foundation

/// One way of writing a duration, shared by every report and by the CLI itself
/// so that "5.0s" means the same thing wherever it appears.
public enum SecondsFormatter {
    public static func string(_ value: TimeInterval) -> String {
        guard value.isFinite else { return "unknown" }
        return String(format: "%.1fs", value)
    }
}

/// What Sleeppy's own readers see right now, and what a click would therefore
/// do about it.
///
/// The readings are passed in rather than taken, so the interesting part — the
/// verdict, and the wording that explains it — is testable without a Mac in any
/// particular state. `CommandLineRunner` is the only thing that builds one of
/// these from the live readers.
public struct ProbeReport: Equatable {
    /// Whether arming right now would go through, and if not, why not.
    public enum Verdict: Equatable {
        case wouldSleep
        /// The check at `SleepDriver.confirmSleepWithRemoteSessions`, answered
        /// without a dialog to answer it with.
        case refusedRemoteSessions([RemoteSession])
    }

    public let wakeReason: WakeReason
    public let secondsSinceInput: TimeInterval
    public let remoteSessions: [RemoteSession]
    public let protectRemoteSessions: Bool
    public let method: SleepMethod
    public let countdown: TimeInterval
    public let quiet: TimeInterval
    /// Everything holding system sleep off, `powerd`'s display bookkeeping
    /// included — the report says which is which rather than hiding either.
    /// Defaulted so that a report built for some other purpose need not care.
    public let sleepAssertions: [SleepAssertion]

    public init(
        wakeReason: WakeReason,
        secondsSinceInput: TimeInterval,
        remoteSessions: [RemoteSession],
        protectRemoteSessions: Bool,
        method: SleepMethod,
        countdown: TimeInterval,
        quiet: TimeInterval,
        sleepAssertions: [SleepAssertion] = []
    ) {
        self.wakeReason = wakeReason
        self.secondsSinceInput = secondsSinceInput
        self.remoteSessions = remoteSessions
        self.protectRemoteSessions = protectRemoteSessions
        self.method = method
        self.countdown = countdown
        self.quiet = quiet
        self.sleepAssertions = sleepAssertions
    }

    /// The ones `WakeWatcher` treats as work in progress: bookkeeping removed.
    /// Non-empty means the automatic path will stand down; a click still
    /// overrides everything, which is why this does not touch `verdict`.
    public var blockingAssertions: [SleepAssertion] {
        sleepAssertions.filter { !$0.isSystemBookkeeping }
    }

    /// A remote login only blocks a sleep while the preference is on — turning
    /// it off is the user saying they know, and the CLI does not second-guess
    /// that any more than the status item does.
    public var verdict: Verdict {
        guard protectRemoteSessions, !remoteSessions.isEmpty else { return .wouldSleep }
        return .refusedRemoteSessions(remoteSessions)
    }

    public var text: String {
        var lines = [
            "wake reason:      \(wakeReason.label) "
                + "(mayBeAccidental: \(wakeReason.mayBeAccidental))",
            "idle:             \(SecondsFormatter.string(secondsSinceInput)) since any input",
            "remote sessions:  \(Self.describe(remoteSessions))",
            "machine busy:     \(Self.describe(sleepAssertions))",
            "sleep method:     \(method.rawValue)\(Self.chain(method))",
            "timing:           \(SecondsFormatter.string(countdown)) countdown, "
                + "then \(SecondsFormatter.string(quiet)) of stillness",
        ]

        switch verdict {
        case .wouldSleep:
            lines.append("would sleep now:  YES")
        case let .refusedRemoteSessions(sessions):
            let hosts = sessions.map(\.host).filter { !$0.isEmpty }
            let who = hosts.isEmpty
                ? "origin unreadable"
                : ListFormatter.localizedString(byJoining: hosts)
            lines.append(
                "would sleep now:  NO — \(sessions.count) remote "
                    + "\(sessions.count == 1 ? "session" : "sessions") (\(who)); "
                    + "pass --yes to override"
            )
        }

        return lines.joined(separator: "\n")
    }

    public var json: String {
        let payload: [String: Any] = [
            "wakeReason": wakeReason.label,
            "mayBeAccidental": wakeReason.mayBeAccidental,
            "remoteSessions": remoteSessions.map { ["host": $0.host] },
            "protectRemoteSessions": protectRemoteSessions,
            "sleepMethod": method.rawValue,
            "countdownSeconds": countdown,
            "quietSeconds": quiet,
            "wouldSleepNow": verdict == .wouldSleep,
            "sleepAssertions": sleepAssertions.map {
                [
                    "type": $0.type,
                    "name": $0.name,
                    "owner": $0.owner,
                    "countsAsWork": !$0.isSystemBookkeeping,
                ]
            },
            "machineIsBusy": !blockingAssertions.isEmpty,
            // Explicitly null rather than absent when unreadable: a consumer
            // should not have to tell "no reading" from "key I forgot".
            "secondsSinceInput": secondsSinceInput.isFinite
                ? secondsSinceInput as Any
                : NSNull(),
        ]
        return Self.encode(payload)
    }

    /// Written from the automatic path's point of view, since that is the only
    /// thing these change. Bookkeeping is counted separately rather than
    /// dropped: "no" reading as "nothing at all is held" would be a lie on any
    /// Mac with its screen on.
    private static func describe(_ assertions: [SleepAssertion]) -> String {
        let blocking = assertions.filter { !$0.isSystemBookkeeping }
        let ignored = assertions.count - blocking.count
        let tail = ignored > 0 ? " (\(ignored) ignored as bookkeeping)" : ""
        guard !blocking.isEmpty else { return "no\(tail)" }
        let held = blocking
            .map { "\($0.owner): \($0.name.isEmpty ? $0.type : $0.name)" }
            .joined(separator: ", ")
        return "yes — \(held)\(tail); no automatic sleep while this holds"
    }

    private static func describe(_ sessions: [RemoteSession]) -> String {
        guard !sessions.isEmpty else { return "0" }
        let hosts = sessions.map(\.host).filter { !$0.isEmpty }
        guard !hosts.isEmpty else {
            // The power-assertion fallback knows a session exists without
            // knowing where from. Not dressed up as a host.
            return "\(sessions.count) (origin unreadable — sandboxed build?)"
        }
        return "\(sessions.count) (\(hosts.joined(separator: ", ")))"
    }

    private static func chain(_ method: SleepMethod) -> String {
        method == .auto ? " -> iokit, then pmset, then applescript" : ""
    }

    /// The payloads here are strings, numbers, bools and arrays of those, which
    /// `JSONSerialization` cannot fail on — the fallback exists so that a
    /// hypothetical failure prints something parseable rather than nothing.
    fileprivate static func encode(_ payload: [String: Any]) -> String {
        guard
            let data = try? JSONSerialization.data(
                withJSONObject: payload,
                options: [.prettyPrinted, .sortedKeys]
            ),
            let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }
}

/// What a `--dry-run` sequence did.
///
/// A dry run is the real coordinator on the real clock watching the real mouse.
/// The only thing faked is the last step, so this reports a sequence that
/// genuinely happened and then did not sleep.
public struct DryRunReport: Equatable {
    public enum Outcome: Equatable {
        /// Both stages completed; a real run would have called the sleeper here.
        case wouldSleep
        /// `--timeout` expired with the mouse still moving.
        case timedOut
        /// Somebody logged in remotely during the rehearsal. The app would have
        /// asked before sleeping; a command line has nobody to ask, so it
        /// stops, just as it refuses one already logged in without `--yes`.
        case refusedRemoteSessions
    }

    public let outcome: Outcome
    /// Wall time from arming to the end, however it ended.
    public let total: TimeInterval
    /// How much of that was spent waiting for the mouse, after the countdown.
    public let settling: TimeInterval
    /// How many times the mouse moved and bought back the whole quiet window.
    public let restarts: Int
    /// Whether the countdown finished at all. A timeout that fired before it
    /// did is not the mouse's fault, and should not be reported as though it
    /// were.
    public let reachedSettling: Bool
    public let countdown: TimeInterval
    public let quiet: TimeInterval

    public init(
        outcome: Outcome,
        total: TimeInterval,
        settling: TimeInterval,
        restarts: Int,
        reachedSettling: Bool,
        countdown: TimeInterval,
        quiet: TimeInterval
    ) {
        self.outcome = outcome
        self.total = total
        self.settling = settling
        self.restarts = restarts
        self.reachedSettling = reachedSettling
        self.countdown = countdown
        self.quiet = quiet
    }

    /// 0 when the sequence would have slept, 3 when a remote login stopped it,
    /// 4 when it ran out of patience. Matches the table in
    /// `CommandLineParser.usage`.
    public var exitCode: Int32 {
        switch outcome {
        case .wouldSleep: return 0
        case .refusedRemoteSessions: return 3
        case .timedOut: return 4
        }
    }

    public var text: String {
        var lines: [String] = []
        switch outcome {
        case .wouldSleep:
            lines.append("would sleep now — nothing was slept")
        case .refusedRemoteSessions:
            lines.append("stopped — somebody logged in remotely during the sequence, "
                + "and the app would have asked before sleeping on them")
        case .timedOut where reachedSettling:
            lines.append("timed out — the mouse never held still for \(SecondsFormatter.string(quiet))")
        case .timedOut:
            lines.append("timed out — the \(SecondsFormatter.string(countdown)) countdown "
                + "had not finished, so the mouse was never asked about")
        }
        lines.append("  total:     \(SecondsFormatter.string(total))")
        lines.append("  settling:  \(SecondsFormatter.string(settling))")
        lines.append("  restarts:  \(restarts)"
            + (restarts > 0 ? " (the mouse moved and bought back the window)" : ""))
        return lines.joined(separator: "\n")
    }

    public var json: String {
        ProbeReport.encode([
            "dryRun": true,
            "outcome": Self.name(of: outcome),
            "totalSeconds": total,
            "settlingSeconds": settling,
            "mouseRestarts": restarts,
            "reachedSettling": reachedSettling,
            "countdownSeconds": countdown,
            "quietSeconds": quiet,
        ])
    }

    private static func name(of outcome: Outcome) -> String {
        switch outcome {
        case .wouldSleep: return "wouldSleep"
        case .timedOut: return "timedOut"
        case .refusedRemoteSessions: return "refusedRemoteSessions"
        }
    }
}

/// How Sleeppy is set up and whether it is running.
///
/// Deliberately not the live countdown: reading that would mean asking the
/// running app across a channel that does not exist yet, and inventing one to
/// print a number is not worth the moving part. What this answers is "is there
/// an app there to take a `sleep`, and what will it do with one".
public struct StatusReport: Equatable {
    public let isRunning: Bool
    public let countdown: TimeInterval
    public let quiet: TimeInterval
    public let method: SleepMethod
    public let protectRemoteSessions: Bool
    public let autoSleepAfterWake: Bool
    public let wakeCooldown: TimeInterval
    /// nil outside a bundle, which is how a `swift run` build reports.
    public let version: String?

    public init(
        isRunning: Bool,
        countdown: TimeInterval,
        quiet: TimeInterval,
        method: SleepMethod,
        protectRemoteSessions: Bool,
        autoSleepAfterWake: Bool,
        wakeCooldown: TimeInterval,
        version: String?
    ) {
        self.isRunning = isRunning
        self.countdown = countdown
        self.quiet = quiet
        self.method = method
        self.protectRemoteSessions = protectRemoteSessions
        self.autoSleepAfterWake = autoSleepAfterWake
        self.wakeCooldown = wakeCooldown
        self.version = version
    }

    public var text: String {
        var lines = [
            "running:               \(isRunning ? "yes" : "no")",
            "version:               \(version ?? "(not a bundle)")",
            "countdown:             \(SecondsFormatter.string(countdown))",
            "quiet:                 \(SecondsFormatter.string(quiet))",
            "sleepMethod:           \(method.rawValue)",
            "protectRemoteSessions: \(protectRemoteSessions)",
            "autoSleepAfterWake:    \(autoSleepAfterWake)",
            "wakeCooldown:          \(SecondsFormatter.string(wakeCooldown))",
        ]
        if !isRunning {
            lines.append("")
            lines.append("`Sleeppy sleep` needs the app running. `Sleeppy sleep --dry-run` does not.")
        }
        return lines.joined(separator: "\n")
    }

    public var json: String {
        ProbeReport.encode([
            "running": isRunning,
            "version": version.map { $0 as Any } ?? NSNull(),
            "countdownSeconds": countdown,
            "quietSeconds": quiet,
            "sleepMethod": method.rawValue,
            "protectRemoteSessions": protectRemoteSessions,
            "autoSleepAfterWake": autoSleepAfterWake,
            "wakeCooldownSeconds": wakeCooldown,
        ])
    }
}
