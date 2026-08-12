import AppKit
import SleeppyCore

// Arguments are settled before anything AppKit does, so `Sleeppy probe` costs a
// process start and nothing else: no status item, no run loop, no second moon
// in the menu bar next to the copy that is already running.
let arguments = Array(CommandLine.arguments.dropFirst())
let command: SleeppyCommand
do {
    // An unflagged `sleep` should be a click, so the defaults it starts from
    // are the user's preferences rather than the app's built-ins.
    let preferences = Preferences()
    command = try CommandLineParser.parse(
        arguments: arguments,
        defaults: CommandLineDefaults(
            countdown: preferences.countdownSeconds,
            quiet: preferences.quietSeconds,
            method: preferences.sleepMethod
        )
    )
} catch {
    CommandLineRunner.fail(error.localizedDescription, hint: "`Sleeppy help` lists everything.")
    exit(CommandLineRunner.ExitCode.usage)
}

// Every other command reports and exits. Only the no-argument launch — a
// double-click, a login item, `open build/Sleeppy.app` — becomes the app.
guard case .runApp = command else {
    exit(CommandLineRunner.run(command))
}

let application = NSApplication.shared

// LSUIElement in Info.plist covers the packaged app; setting it here too keeps
// `swift run` from bouncing a Dock icon during development.
application.setActivationPolicy(.accessory)

let delegate = AppDelegate()
application.delegate = delegate
application.run()
