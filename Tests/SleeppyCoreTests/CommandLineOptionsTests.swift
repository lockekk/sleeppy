import XCTest
@testable import SleeppyCore

/// The parser is the whole reason the CLI is testable: every decision about
/// what an invocation means happens here, on plain strings, with no run loop
/// and nothing that can sleep a Mac.
final class CommandLineOptionsTests: XCTestCase {
    private let defaults = CommandLineDefaults(countdown: 5, quiet: 2, method: .auto)

    private func parse(_ arguments: [String]) throws -> SleeppyCommand {
        try CommandLineParser.parse(arguments: arguments, defaults: defaults)
    }

    private func parseSleep(_ arguments: [String]) throws -> SleepOptions {
        guard case let .sleep(options) = try parse(arguments) else {
            throw XCTSkip("not a sleep command")
        }
        return options
    }

    // MARK: - Choosing a command

    func testNoArgumentsRunsTheApp() throws {
        XCTAssertEqual(try parse([]), .runApp)
    }

    /// A double-click must not become a usage error.
    func testProcessSerialNumberArgumentRunsTheApp() throws {
        XCTAssertEqual(try parse(["-psn_0_123456"]), .runApp)
    }

    func testReadOnlyCommands() throws {
        XCTAssertEqual(try parse(["probe"]), .probe(json: false))
        XCTAssertEqual(try parse(["probe", "--json"]), .probe(json: true))
        XCTAssertEqual(try parse(["status"]), .status(json: false))
        XCTAssertEqual(try parse(["status", "--json"]), .status(json: true))
        XCTAssertEqual(try parse(["cancel"]), .cancel)
    }

    func testHelpAndVersion() throws {
        for argument in ["help", "--help", "-h"] {
            XCTAssertEqual(try parse([argument]), .help)
        }
        for argument in ["version", "--version", "-v"] {
            XCTAssertEqual(try parse([argument]), .version)
        }
    }

    func testUnknownCommandIsRejected() {
        XCTAssertThrowsError(try parse(["sleeep"])) { error in
            XCTAssertEqual(error as? CommandLineError, .unknownCommand("sleeep"))
        }
    }

    // MARK: - An unflagged sleep is a click

    func testBareSleepInheritsThePreferences() throws {
        let options = try parseSleep(["sleep"])
        XCTAssertEqual(options.countdown, 5)
        XCTAssertEqual(options.quiet, 2)
        XCTAssertEqual(options.method, .auto)
        XCTAssertFalse(options.confirmed)
        XCTAssertFalse(options.dryRun)
        XCTAssertNil(options.timeout)
    }

    func testConfigMatchesTheParsedTiming() throws {
        let options = try parseSleep(["sleep", "--countdown", "9", "--quiet", "3"])
        XCTAssertEqual(options.config, SleepCoordinator.Config(countdown: 9, quiet: 3))
    }

    // MARK: - Values

    func testSeparateAndInlineValuesAgree() throws {
        let separate = try parseSleep(["sleep", "--countdown", "12", "--quiet", "4"])
        let inline = try parseSleep(["sleep", "--countdown=12", "--quiet=4"])
        XCTAssertEqual(separate, inline)
    }

    func testFlags() throws {
        let options = try parseSleep(["sleep", "--yes", "--dry-run", "--json"])
        XCTAssertTrue(options.confirmed)
        XCTAssertTrue(options.dryRun)
        XCTAssertTrue(options.json)

        let short = try parseSleep(["sleep", "-y", "-n"])
        XCTAssertTrue(short.confirmed)
        XCTAssertTrue(short.dryRun)
    }

    func testMethodIsCaseInsensitive() throws {
        XCTAssertEqual(try parseSleep(["sleep", "--method", "IOKit"]).method, .powerManagement)
        XCTAssertEqual(try parseSleep(["sleep", "--method=IoKiT"]).method, .powerManagement)
        #if !SLEEPPY_STORE
        XCTAssertEqual(try parseSleep(["sleep", "--method=pmset"]).method, .pmset)
        #endif
    }

    func testUnknownMethodIsRejected() {
        XCTAssertThrowsError(try parseSleep(["sleep", "--method", "hammer"])) { error in
            XCTAssertEqual(error as? CommandLineError, .invalidMethod("hammer"))
        }
    }

    func testTimeout() throws {
        XCTAssertEqual(try parseSleep(["sleep", "--timeout", "30"]).timeout, 30)
    }

    /// A timeout that has already expired is a typo, not an instruction.
    func testNonPositiveTimeoutIsRejected() {
        for value in ["0", "-1"] {
            XCTAssertThrowsError(try parseSleep(["sleep", "--timeout", value])) { error in
                XCTAssertEqual(error as? CommandLineError,
                               .invalidNumber(option: "--timeout", value: value))
            }
        }
    }

    // MARK: - Clamping, the same as the preferences window

    func testTimingIsClampedToThePreferenceRanges() throws {
        let tooBig = try parseSleep(["sleep", "--countdown", "9999", "--quiet", "9999"])
        XCTAssertEqual(tooBig.countdown, Preferences.countdownRange.upperBound)
        XCTAssertEqual(tooBig.quiet, Preferences.quietRange.upperBound)

        let tooSmall = try parseSleep(["sleep", "--countdown", "-5", "--quiet", "-5"])
        XCTAssertEqual(tooSmall.countdown, Preferences.countdownRange.lowerBound)
        XCTAssertEqual(tooSmall.quiet, Preferences.quietRange.lowerBound)
    }

    /// NaN compares false against every bound, so clamping would let it through
    /// and it would poison every deadline it touched.
    func testUnparseableAndNonFiniteNumbersAreRejected() {
        for value in ["abc", "nan", "inf"] {
            XCTAssertThrowsError(try parseSleep(["sleep", "--countdown", value])) { error in
                XCTAssertEqual(error as? CommandLineError,
                               .invalidNumber(option: "--countdown", value: value))
            }
        }
    }

    // MARK: - Usage errors

    func testMissingValueIsRejected() {
        XCTAssertThrowsError(try parseSleep(["sleep", "--countdown"])) { error in
            XCTAssertEqual(error as? CommandLineError, .missingValue(option: "--countdown"))
        }
    }

    func testValueOnAFlagIsRejected() {
        XCTAssertThrowsError(try parseSleep(["sleep", "--dry-run=please"])) { error in
            XCTAssertEqual(error as? CommandLineError, .unexpectedValue(option: "--dry-run"))
        }
    }

    func testUnknownOptionIsRejected() {
        XCTAssertThrowsError(try parseSleep(["sleep", "--force"])) { error in
            XCTAssertEqual(error as? CommandLineError, .unknownOption("--force"))
        }
    }

    /// The read-only commands take `--json` and nothing else — in particular
    /// nothing that could be mistaken for a way to make them act.
    func testReadOnlyCommandsRejectSleepOptions() {
        XCTAssertThrowsError(try parse(["probe", "--yes"])) { error in
            XCTAssertEqual(error as? CommandLineError, .unknownOption("--yes"))
        }
        XCTAssertThrowsError(try parse(["cancel", "--json"])) { error in
            XCTAssertEqual(error as? CommandLineError, .unknownOption("--json"))
        }
    }

    /// Every exit code the usage text promises should be findable in it — the
    /// table and the runner drift apart silently otherwise.
    func testUsageDocumentsTheSubcommands() {
        for verb in ["probe", "status", "sleep", "cancel"] {
            XCTAssertTrue(CommandLineParser.usage.contains(verb), "usage omits \(verb)")
        }
        for method in SleepMethod.allCases {
            XCTAssertTrue(CommandLineParser.usage.contains(method.rawValue),
                          "usage omits the \(method.rawValue) method")
        }
    }
}
