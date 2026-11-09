import Foundation

/// What an invocation asked Sleeppy to do.
///
/// Turning argv into one of these is a decision worth testing, so it lives here
/// rather than in the AppKit shell. Nothing in this file reads UserDefaults,
/// starts a run loop, or touches the machine — the tests drive the whole
/// surface as pure values.
public enum SleeppyCommand: Equatable {
    /// No arguments, or an argument Launch Services added: be the menu bar app,
    /// exactly as before there was a command line at all.
    case runApp
    case probe(json: Bool)
    case status(json: Bool)
    case sleep(SleepOptions)
    case cancel
    case help
    case version
}

/// The `sleep` subcommand, resolved against the same preferences the status
/// item uses. An invocation with no options is a click.
public struct SleepOptions: Equatable {
    /// Grace period after arming, during which mouse movement is expected and
    /// ignored. Clamped to `Preferences.countdownRange`.
    public var countdown: TimeInterval
    /// How long the mouse must then hold still. Clamped to
    /// `Preferences.quietRange`.
    public var quiet: TimeInterval
    public var method: SleepMethod
    /// `--yes`. Without it an open remote login is a refusal rather than a
    /// prompt: there is no modal to show, and the status item's dialog defaults
    /// to Cancel, so refusing is the faithful translation.
    public var confirmed: Bool
    /// `--dry-run`: run both stages for real, on the real clock and the real
    /// mouse, then report what would have happened instead of sleeping.
    public var dryRun: Bool
    public var json: Bool
    /// `--timeout`: give up if the mouse never holds still long enough. nil
    /// waits indefinitely, which is what a click does.
    public var timeout: TimeInterval?

    public init(
        countdown: TimeInterval,
        quiet: TimeInterval,
        method: SleepMethod,
        confirmed: Bool = false,
        dryRun: Bool = false,
        json: Bool = false,
        timeout: TimeInterval? = nil
    ) {
        self.countdown = countdown
        self.quiet = quiet
        self.method = method
        self.confirmed = confirmed
        self.dryRun = dryRun
        self.json = json
        self.timeout = timeout
    }

    public var config: SleepCoordinator.Config {
        SleepCoordinator.Config(countdown: countdown, quiet: quiet)
    }
}

/// The starting values an unflagged `sleep` inherits. Injected rather than read
/// so the parser stays testable and so the caller decides whether "default"
/// means the user's preferences or the app's built-ins.
public struct CommandLineDefaults: Equatable {
    public var countdown: TimeInterval
    public var quiet: TimeInterval
    public var method: SleepMethod

    public init(countdown: TimeInterval, quiet: TimeInterval, method: SleepMethod) {
        self.countdown = countdown
        self.quiet = quiet
        self.method = method
    }

    /// What the app ships with, for a caller that has no preferences to hand.
    public static let fallback = CommandLineDefaults(
        countdown: SleepCoordinator.Config.default.countdown,
        quiet: SleepCoordinator.Config.default.quiet,
        method: .default
    )
}

public enum CommandLineError: LocalizedError, Equatable {
    case unknownCommand(String)
    case unknownOption(String)
    case missingValue(option: String)
    case unexpectedValue(option: String)
    case invalidNumber(option: String, value: String)
    case invalidMethod(String)

    public var errorDescription: String? {
        switch self {
        case let .unknownCommand(name):
            return "Unknown command '\(name)'. Try: probe, status, sleep, cancel."
        case let .unknownOption(name):
            return "Unknown option '\(name)'."
        case let .missingValue(option):
            return "'\(option)' needs a value."
        case let .unexpectedValue(option):
            return "'\(option)' is a flag and takes no value."
        case let .invalidNumber(option, value):
            return "'\(option)' expects a number of seconds, not '\(value)'."
        case let .invalidMethod(value):
            let known = SleepMethod.allCases.map(\.rawValue).joined(separator: ", ")
            return "Unknown sleep method '\(value)'. Known methods: \(known)."
        }
    }
}

public enum CommandLineParser {
    /// Parses the arguments after the executable name.
    ///
    /// - Parameter defaults: what an unflagged `sleep` starts from.
    public static func parse(
        arguments: [String],
        defaults: CommandLineDefaults = .fallback
    ) throws -> SleeppyCommand {
        guard let verb = arguments.first else { return .runApp }

        // Launch Services still passes a process-serial-number argument to a
        // bundled app on some paths. Treating it as a bad command would turn a
        // double-click into a usage error, so it means "just be the app".
        if verb.hasPrefix("-psn_") { return .runApp }

        let rest = Array(arguments.dropFirst())

        switch verb {
        case "help", "--help", "-h":
            return .help
        case "version", "--version", "-v":
            return .version
        case "probe":
            return .probe(json: try parseReadOnlyFlags(rest))
        case "status":
            return .status(json: try parseReadOnlyFlags(rest))
        case "cancel":
            _ = try parseReadOnlyFlags(rest, allowJSON: false)
            return .cancel
        case "sleep":
            return .sleep(try parseSleep(rest, defaults: defaults))
        default:
            throw CommandLineError.unknownCommand(verb)
        }
    }

    /// The commands that only read take `--json` and nothing else.
    private static func parseReadOnlyFlags(
        _ arguments: [String],
        allowJSON: Bool = true
    ) throws -> Bool {
        var json = false
        for argument in arguments {
            let (name, inlineValue) = split(argument)
            switch name {
            case "--json" where allowJSON:
                guard inlineValue == nil else {
                    throw CommandLineError.unexpectedValue(option: name)
                }
                json = true
            default:
                throw CommandLineError.unknownOption(name)
            }
        }
        return json
    }

    private static func parseSleep(
        _ arguments: [String],
        defaults: CommandLineDefaults
    ) throws -> SleepOptions {
        var options = SleepOptions(
            countdown: defaults.countdown,
            quiet: defaults.quiet,
            method: defaults.method
        )

        var index = 0
        while index < arguments.count {
            let (name, inlineValue) = split(arguments[index])
            // How far to step afterwards: two when the value came from the next
            // argument rather than from `--option=value`.
            var advance = 1

            func requireValue() throws -> String {
                if let inlineValue { return inlineValue }
                guard index + 1 < arguments.count else {
                    throw CommandLineError.missingValue(option: name)
                }
                advance = 2
                return arguments[index + 1]
            }

            func requireFlag() throws {
                guard inlineValue == nil else {
                    throw CommandLineError.unexpectedValue(option: name)
                }
            }

            switch name {
            case "--countdown":
                options.countdown = clamp(
                    try seconds(requireValue(), option: name),
                    to: Preferences.countdownRange
                )
            case "--quiet":
                options.quiet = clamp(
                    try seconds(requireValue(), option: name),
                    to: Preferences.quietRange
                )
            case "--method":
                let raw = try requireValue()
                guard let method = SleepMethod(rawValue: raw.lowercased()) else {
                    throw CommandLineError.invalidMethod(raw)
                }
                options.method = method
            case "--timeout":
                // No range of its own: a timeout is the caller's patience, not a
                // safety limit. Zero or less would mean "give up before
                // starting", which is a typo rather than an intention.
                let raw = try requireValue()
                let value = try seconds(raw, option: name)
                guard value > 0 else {
                    throw CommandLineError.invalidNumber(option: name, value: raw)
                }
                options.timeout = value
            case "--yes", "-y":
                try requireFlag()
                options.confirmed = true
            case "--dry-run", "-n":
                try requireFlag()
                options.dryRun = true
            case "--json":
                try requireFlag()
                options.json = true
            default:
                throw CommandLineError.unknownOption(name)
            }

            index += advance
        }

        return options
    }

    /// Splits `--option=value` into its parts. A bare argument has no value,
    /// and a lone `-y` is never split — short flags take no inline value.
    private static func split(_ argument: String) -> (name: String, value: String?) {
        guard argument.hasPrefix("--"), let equals = argument.firstIndex(of: "=") else {
            return (argument, nil)
        }
        return (
            String(argument[argument.startIndex..<equals]),
            String(argument[argument.index(after: equals)...])
        )
    }

    /// NaN and the infinities parse as `Double` but would poison every deadline
    /// they touched, so they are rejected here rather than clamped — the same
    /// hazard `Preferences` guards against on read.
    private static func seconds(_ raw: String, option: String) throws -> TimeInterval {
        guard let value = TimeInterval(raw), value.isFinite else {
            throw CommandLineError.invalidNumber(option: option, value: raw)
        }
        return value
    }

    /// Clamped rather than rejected, so the CLI and the preferences window
    /// disagree about nothing. The effective value is printed back either way.
    private static func clamp(
        _ value: TimeInterval,
        to range: ClosedRange<TimeInterval>
    ) -> TimeInterval {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// Built from `SleepMethod.allCases` rather than written out, so a build
    /// with the lower rungs compiled out does not advertise routes it cannot
    /// take. `--method pmset` in a store build is an error, and the usage text
    /// should say so by omission.
    private static let methodList = SleepMethod.allCases
        .map(\.rawValue)
        .joined(separator: " | ")

    public static let usage = """
    Sleeppy — put this Mac to sleep without waking it straight back up.

    USAGE
      Sleeppy                       Run as the menu bar app (no arguments).
      Sleeppy probe [--json]        Print what Sleeppy's readers see right now.
      Sleeppy status [--json]       Print whether the app is running, and how it
                                   is configured.
      Sleeppy sleep [options]       Do what clicking Sleep Now does.
      Sleeppy cancel                Do what Cancel Sleep does.

    SLEEP OPTIONS
      Every option defaults to the preference the status item uses, so an
      unflagged `sleep` is a click. `Sleeppy status` prints the current values.

      --countdown <seconds>  Grace period before the stillness check starts.
                             Range 0–60.
      --quiet <seconds>      How long the mouse must hold still. Every movement
                             buys back the whole window.
                             Range 0.5–30.
      --method <name>        \(methodList).
      --timeout <seconds>    Give up if the mouse never holds still.
                             Default: wait indefinitely, as a click does.
      -y, --yes              Sleep even though somebody is logged in remotely.
                             Without this, a remote login is a refusal.
      -n, --dry-run          Run both stages for real, then report instead of
                             sleeping. Nothing is put to sleep. Needs no
                             running app.
      --json                 Machine-readable output.

    EXIT CODES
      0  Done. For a dry run: the sequence completed and would have slept.
         For a real sleep: the running app accepted the request.
      1  The sleep failed, or the request could not be delivered.
      2  The arguments did not parse.
      3  Refused: somebody is logged in remotely and --yes was not given.
         For a dry run: somebody logged in remotely while it ran.
      4  Timed out waiting for the mouse to hold still.
      5  Sleeppy is not running, so there is nothing to drive.

    A real sleep is handed to the running menu bar app, which runs the identical
    click path: the same countdown in the same menu bar.
    Exit 0 means the app took the request, not that the Mac is asleep yet.
    """
}
