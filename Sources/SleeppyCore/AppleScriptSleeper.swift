import Foundation

/// Sleeps the machine by asking System Events to do it.
///
/// The last rung of the chain, and the one that is never expected to be
/// reached. It was written for the sandbox, on the assumption that a sandboxed
/// build could sleep the Mac no other way; that assumption turned out to be
/// wrong — `PowerManagementSleeper` works sandboxed, so this is now a backstop
/// for a machine where both IOKit routes have failed rather than a route the
/// App Store forces on anyone.
///
/// It costs what the other two do not: a consent prompt the first time, and an
/// entry in Privacy & Security ▸ Automation that the user can revoke later,
/// silently breaking the app's one function. That is why it is last.
///
/// Three requirements, each of which fails differently when forgotten:
/// - `NSAppleEventsUsageDescription` in Info.plist, without which the request
///   is refused before any prompt is ever shown.
/// - `com.apple.security.automation.apple-events` under the hardened runtime,
///   which is on for anything notarized.
/// - `com.apple.security.temporary-exception.apple-events` naming
///   `com.apple.systemevents` when sandboxed.
///
/// Compiled out of a store build (`-DSLEEPPY_STORE`). A sandboxed build cannot
/// reach this route at all — the temporary exception was removed — so shipping
/// it to the App Store means a binary that carries a compiled Apple event and
/// the `NSAppleScript` symbols while its Info.plist declares no reason to send
/// one. That combination is what automated review looks for, and there is
/// nothing to lose by leaving it out. `docs/SHIPPING.md` §3.4.
#if !SLEEPPY_STORE
public struct AppleScriptSleeper: SystemSleeping {
    private static let source = "tell application \"System Events\" to sleep"

    public init() {}

    public func sleepNow(completion: @escaping (Result<SleepRoute, Error>) -> Void) {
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
                completion(.success(.appleScript))
                return
            }

            // Addressed by their documented string values, which are stable.
            let code = errorInfo["NSAppleScriptErrorNumber"] as? Int ?? 0
            let message = errorInfo["NSAppleScriptErrorMessage"] as? String ?? ""
            completion(.failure(SleepError.appleEventFailed(code: code, message: message)))
        }
    }
}
#endif

/// Tries one sleeper and then another.
///
/// This is what lets a single build work on both sides of the sandbox — and,
/// now that the first rung works everywhere, what keeps the two rungs below it
/// from ever being reached. Nesting one of these inside another chains three.
public struct FallbackSleeper: SystemSleeping {
    private let primary: SystemSleeping
    private let fallback: SystemSleeping

    public init(primary: SystemSleeping, fallback: SystemSleeping) {
        self.primary = primary
        self.fallback = fallback
    }

    public func sleepNow(completion: @escaping (Result<SleepRoute, Error>) -> Void) {
        primary.sleepNow { result in
            switch result {
            case let .success(route):
                // The winner's own route, not this wrapper's — which is the
                // whole point when `auto` nests two of these.
                completion(.success(route))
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
/// build can be tested every way before deciding how the app ships, not so
/// users have to hold an opinion about Apple events.
///
///     defaults write com.lockekk.sleeppy sleepMethod pmset
///
/// Read once at launch, so changing it needs a relaunch.
/// In a store build (`-DSLEEPPY_STORE`) the last two cases do not exist and
/// `auto` has nothing to fall back to, which is the intended shape: one sleep
/// route, easier to explain at review and provably identical in behaviour,
/// since the rungs below it were unreachable under the sandbox anyway.
/// `SleepRoute` keeps all three cases in both builds — it is decoded from
/// stored history, and a record written by a direct build must still read.
public enum SleepMethod: String, CaseIterable {
    /// IOKit, then `pmset`, then Apple events — or IOKit alone in a store
    /// build. What ships.
    case auto
    /// `IOPMSleepSystem` only. Works sandboxed and unsandboxed alike, and is
    /// what `auto` reaches first, so forcing it only proves the fallbacks are
    /// never doing the work.
    case powerManagement = "iokit"
    #if !SLEEPPY_STORE
    /// `pmset` only — the subprocess route, on its own.
    case pmset
    /// Apple events only, consent prompt and all, even where IOKit works.
    case appleScript = "applescript"
    #endif

    public static let `default` = SleepMethod.auto

    public func makeSleeper() -> SystemSleeping {
        switch self {
        case .auto:
            #if SLEEPPY_STORE
            // Nothing to fall back to, and nothing lost: both lower rungs were
            // unreachable under the sandbox. `auto` and `iokit` are the same
            // build here, deliberately — the preference stays so a store build
            // reads a `defaults write` from a direct one without complaint.
            return PowerManagementSleeper()
            #else
            // Ordered by what each costs when it works: nothing, a subprocess,
            // a consent prompt the user can revoke. A normal launch stops at
            // the first and the other two are never constructed into use.
            return FallbackSleeper(
                primary: PowerManagementSleeper(),
                fallback: FallbackSleeper(primary: PMSetSleeper(),
                                          fallback: AppleScriptSleeper())
            )
            #endif
        case .powerManagement:
            return PowerManagementSleeper()
        #if !SLEEPPY_STORE
        case .pmset:
            return PMSetSleeper()
        case .appleScript:
            return AppleScriptSleeper()
        #endif
        }
    }
}
