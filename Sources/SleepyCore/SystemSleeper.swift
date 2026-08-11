import Foundation

public protocol SystemSleeping {
    /// Requests system sleep. `completion` reports whether the request was
    /// accepted, on an unspecified queue.
    func sleepNow(completion: @escaping (Result<Void, Error>) -> Void)
}

public enum SleepError: LocalizedError {
    case commandFailed(status: Int32, message: String)
    case appleEventFailed(code: Int, message: String)

    /// The user said no to the consent prompt, or turned Sleepy off in Privacy
    /// & Security afterwards. Worth its own wording: the generic AppleScript
    /// message names neither the setting nor the way back.
    private static let notPermitted = -1743

    public var errorDescription: String? {
        switch self {
        case let .commandFailed(status, message):
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? "`pmset sleepnow` exited with status \(status)."
                : "`pmset sleepnow` failed: \(detail)"

        case let .appleEventFailed(code, message):
            if code == Self.notPermitted {
                return "Sleepy isn’t allowed to control System Events. "
                    + "Turn Sleepy on in System Settings ▸ Privacy & Security ▸ Automation."
            }
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? "System Events refused the sleep request (error \(code))."
                : "System Events refused the sleep request: \(detail)"
        }
    }
}

/// Sleeps the machine with `/usr/bin/pmset sleepnow`.
///
/// The alternatives are worse: `IOPMSleepSystem` needs root, and the System
/// Events AppleScript route triggers an Automation consent prompt and can be
/// revoked in Privacy settings later, leaving the app's one function broken.
/// `pmset sleepnow` needs neither privilege nor consent.
public struct PMSetSleeper: SystemSleeping {
    private static let pmsetPath = "/usr/bin/pmset"

    public init() {}

    public func sleepNow(completion: @escaping (Result<Void, Error>) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.pmsetPath)
        process.arguments = ["sleepnow"]

        let errorPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe

        // pmset returns as soon as the request is queued, well before the
        // display goes dark, so waiting for exit costs nothing — but it happens
        // off the main thread anyway so a wedged pmset can never freeze the
        // status item.
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try process.run()
                let stderrData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    completion(.success(()))
                } else {
                    completion(.failure(SleepError.commandFailed(
                        status: process.terminationStatus,
                        message: String(decoding: stderrData, as: UTF8.self)
                    )))
                }
            } catch {
                completion(.failure(error))
            }
        }
    }
}
