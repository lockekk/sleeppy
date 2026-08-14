import Foundation
import IOKit
import IOKit.pwr_mgt

/// Which route actually slept the Mac.
///
/// Distinct from `SleepMethod`, which is the *preference* and can be `auto`.
/// `auto` is exactly the case where the configured value answers nothing, so a
/// successful sleep reports the rung that did the work rather than the setting
/// that chose it. Raw values match `SleepMethod`'s so the two read alike.
public enum SleepRoute: String, Codable, Equatable {
    case powerManagement = "iokit"
    case pmset
    case appleScript = "applescript"
}

public protocol SystemSleeping {
    /// Requests system sleep. `completion` reports whether the request was
    /// accepted — and if it was, which route accepted it — on an unspecified
    /// queue.
    func sleepNow(completion: @escaping (Result<SleepRoute, Error>) -> Void)
}

public enum SleepError: LocalizedError {
    // The first two belong to routes a store build does not carry, and their
    // wording names what those routes talk to — `pmset`, System Events. Left in,
    // they would put the same strings in the binary that compiling the routes
    // out was meant to remove, which is the whole point of §3.4.
    #if !SLEEPPY_STORE
    case commandFailed(status: Int32, message: String)
    case appleEventFailed(code: Int, message: String)
    #endif
    case powerManagementFailed(code: IOReturn)

    #if !SLEEPPY_STORE
    /// The user said no to the consent prompt, or turned Sleeppy off in Privacy
    /// & Security afterwards. Worth its own wording: the generic AppleScript
    /// message names neither the setting nor the way back.
    private static let notPermitted = -1743
    #endif

    public var errorDescription: String? {
        switch self {
        #if !SLEEPPY_STORE
        case let .commandFailed(status, message):
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? "`pmset sleepnow` exited with status \(status)."
                : "`pmset sleepnow` failed: \(detail)"

        case let .appleEventFailed(code, message):
            if code == Self.notPermitted {
                return "Sleeppy isn’t allowed to control System Events. "
                    + "Turn Sleeppy on in System Settings ▸ Privacy & Security ▸ Automation."
            }
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? "System Events refused the sleep request (error \(code))."
                : "System Events refused the sleep request: \(detail)"
        #endif

        case let .powerManagementFailed(code):
            // The one failure with a cause worth naming: the kernel requires
            // root or the console user, so this is what a login window or a
            // fast-user-switched-away session looks like.
            if code == kIOReturnNotPrivileged {
                return "Power management refused the sleep request: "
                    + "Sleeppy is not running as the console user."
            }
            return "Power management refused the sleep request "
                + "(IOReturn 0x\(String(format: "%08x", UInt32(bitPattern: code))))."
        }
    }
}

/// Sleeps the machine by asking the power manager directly, through the two
/// public IOKit calls that `/usr/bin/pmset sleepnow` is itself made of.
///
/// This is the route with nothing to give up. `IOPMSleepSystem` is often
/// described as requiring root; its header says otherwise — "caller must be
/// root **or the console user**" — and `pmset` proves it, sleeping the Mac for
/// an ordinary user while holding no power-related entitlement of its own.
///
/// It is also the only route that survives the App Sandbox untouched.
/// `application.sb` grants every sandboxed app `RootDomainUserClient`
/// unconditionally, so this needs no entitlement beyond the sandbox itself, no
/// consent prompt, and no subprocess. See `docs/APP_STORE.md`.
public struct PowerManagementSleeper: SystemSleeping {
    public init() {}

    public func sleepNow(completion: @escaping (Result<SleepRoute, Error>) -> Void) {
        // Off the main thread on principle, like the others: the call returns
        // once the request is accepted, but that is the power manager's promise
        // rather than ours to rely on.
        DispatchQueue.global(qos: .userInitiated).async {
            let connection = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
            guard connection != 0 else {
                completion(.failure(SleepError.powerManagementFailed(code: kIOReturnNoDevice)))
                return
            }
            defer { IOServiceClose(connection) }

            let result = IOPMSleepSystem(connection)
            if result == kIOReturnSuccess {
                completion(.success(.powerManagement))
            } else {
                completion(.failure(SleepError.powerManagementFailed(code: result)))
            }
        }
    }
}

/// Sleeps the machine with `/usr/bin/pmset sleepnow`.
///
/// Kept as the middle rung of the fallback chain rather than as the way in.
/// `PowerManagementSleeper` makes the same two IOKit calls this subprocess
/// would, without the fork, the exec, or the question of whether App Review
/// likes a GUI app shelling out to a system binary. What `pmset` still buys is
/// a second opinion: if the direct call ever fails for a reason particular to
/// how this process is talking to the power manager, the same request from a
/// separate process is a genuinely different attempt.
///
/// Compiled out of a store build (`-DSLEEPPY_STORE`), where the second opinion
/// is worth nothing: `pmset` is a child of this process, inherits the same
/// sandbox and the same console-user status, and makes the identical two IOKit
/// calls. If the direct call fails, this fails for the same reason — and a
/// sandboxed GUI app spawning a system binary is a thing App Review can take an
/// interest in for its own sake. `docs/SHIPPING.md` §3.5.
#if !SLEEPPY_STORE
public struct PMSetSleeper: SystemSleeping {
    private static let pmsetPath = "/usr/bin/pmset"

    public init() {}

    public func sleepNow(completion: @escaping (Result<SleepRoute, Error>) -> Void) {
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
                    completion(.success(.pmset))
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
#endif
