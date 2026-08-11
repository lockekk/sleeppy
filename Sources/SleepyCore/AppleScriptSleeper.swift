import Foundation

/// Sleeps the machine by asking System Events to do it.
///
/// This exists for builds that cannot reach `pmset`: inside the App Sandbox the
/// binary is out of reach and no entitlement brings it back, so Apple events
/// are the route left. It costs exactly what `PMSetSleeper` was chosen to
/// avoid — a consent prompt the first time, and an entry in Privacy & Security
/// ▸ Automation that the user can revoke later, silently breaking the app's one
/// function.
///
/// Three requirements, each of which fails differently when forgotten:
/// - `NSAppleEventsUsageDescription` in Info.plist, without which the request
///   is refused before any prompt is ever shown.
/// - `com.apple.security.automation.apple-events` under the hardened runtime,
///   which is on for anything notarized.
/// - `com.apple.security.temporary-exception.apple-events` naming
///   `com.apple.systemevents` when sandboxed.
public struct AppleScriptSleeper: SystemSleeping {
    private static let source = "tell application \"System Events\" to sleep"

    public init() {}

    public func sleepNow(completion: @escaping (Result<Void, Error>) -> Void) {
        // Off the main thread because the first call blocks on the consent
        // dialog. NSAppleScript is not thread-safe, but one instance created
        // and run on the same thread — as here — is fine.
        DispatchQueue.global(qos: .userInitiated).async {
            guard let script = NSAppleScript(source: Self.source) else {
                completion(.failure(SleepError.appleEventFailed(
                    code: 0, message: "The sleep script could not be compiled.")))
                return
            }

            var errorInfo: NSDictionary?
            script.executeAndReturnError(&errorInfo)

            guard let errorInfo else {
                completion(.success(()))
                return
            }

            // Addressed by their documented string values, which are stable.
            let code = errorInfo["NSAppleScriptErrorNumber"] as? Int ?? 0
            let message = errorInfo["NSAppleScriptErrorMessage"] as? String ?? ""
            completion(.failure(SleepError.appleEventFailed(code: code, message: message)))
        }
    }
}

/// Tries one sleeper and then another.
///
/// This is what lets a single build work on both sides of the sandbox. A direct
/// build sleeps through `pmset` and never sends an Apple event at all, so it
/// never asks for consent; a sandboxed build finds `pmset` unreachable and
/// falls through to the route that does.
public struct FallbackSleeper: SystemSleeping {
    private let primary: SystemSleeping
    private let fallback: SystemSleeping

    public init(primary: SystemSleeping, fallback: SystemSleeping) {
        self.primary = primary
        self.fallback = fallback
    }

    public func sleepNow(completion: @escaping (Result<Void, Error>) -> Void) {
        primary.sleepNow { result in
            switch result {
            case .success:
                completion(.success(()))
            case .failure:
                // The first error is dropped on purpose. When the primary is
                // simply unreachable that is not news, and when both fail it is
                // the second error the user can actually act on.
                fallback.sleepNow(completion: completion)
            }
        }
    }
}

/// Which route to sleep by.
///
/// A hidden preference rather than a switch in the window: it exists so one
/// build can be tested both ways before deciding how the app ships, not so
/// users have to hold an opinion about Apple events.
///
///     defaults write com.sleepy.app sleepMethod applescript
///
/// Read once at launch, so changing it needs a relaunch.
public enum SleepMethod: String, CaseIterable {
    /// `pmset`, falling back to Apple events when it cannot be reached.
    case auto
    /// `pmset` only. Fails outright in a sandboxed build — which is the point
    /// when what you are testing is whether it fails.
    case pmset
    /// Apple events only, consent prompt and all, even where `pmset` works.
    case appleScript = "applescript"

    public static let `default` = SleepMethod.auto

    public func makeSleeper() -> SystemSleeping {
        switch self {
        case .auto:
            return FallbackSleeper(primary: PMSetSleeper(), fallback: AppleScriptSleeper())
        case .pmset:
            return PMSetSleeper()
        case .appleScript:
            return AppleScriptSleeper()
        }
    }
}
