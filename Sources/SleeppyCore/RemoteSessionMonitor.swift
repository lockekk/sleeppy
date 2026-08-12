import Foundation
import IOKit
import IOKit.pwr_mgt

/// Somebody working on this Mac from somewhere else.
public struct RemoteSession: Equatable {
    /// Where the login came from, as recorded at login — usually an address.
    /// Empty when a session is known to exist but its origin is not readable,
    /// which is all the power-assertion fallback below can say.
    public let host: String

    public init(host: String) {
        self.host = host
    }
}

public protocol RemoteSessionDetecting {
    /// Every remote login currently open. Empty means nobody is out there.
    func activeRemoteSessions() -> [RemoteSession]
}

/// Answers the one question that matters before a forced sleep: will this cut
/// somebody off?
///
/// macOS already tracks this. `ttyskeepawake` is on by default, and while a
/// remote login is open power management holds an assertion named
/// `com.apple.powermanagement.ttyassertion` — visible in `pmset -g assertions`.
/// But that assertion only defends against *idle* sleep. `pmset sleepnow` is a
/// forced sleep and goes straight past it, and a forced sleep is the only kind
/// Sleeppy ever asks for. So the check has to be made here; the system will not
/// make it for us.
///
/// Two sources, ordered by how much each can tell us:
/// - `utmpx`, the login database `who` reads. It names the host, and it depends
///   on no setting having been left at its default.
/// - the power assertion, which knows only that *a* remote login exists. This
///   is the fallback for when utmpx cannot be read, as in a sandboxed build.
///
/// Neither needs a privilege or a subprocess: `/var/run/utmpx` is world
/// readable, and the assertions come from the same IOKit the wake reason does.
public struct SystemRemoteSessionMonitor: RemoteSessionDetecting {
    public init() {}

    public func activeRemoteSessions() -> [RemoteSession] {
        let logins = Self.loginDatabaseSessions()
        if !logins.isEmpty { return logins }

        // Nothing in utmpx means either nobody is logged in remotely or the
        // file is out of reach. Power management is asked second because all it
        // can answer is yes or no.
        return Self.hasRemoteLoginAssertion() ? [RemoteSession(host: "")] : []
    }

    // MARK: - The login database

    private static func loginDatabaseSessions() -> [RemoteSession] {
        setutxent()
        defer { endutxent() }

        var sessions: [RemoteSession] = []
        // The returned pointer is a shared static buffer that the next call
        // overwrites, so each entry is read out before the loop goes round.
        while let entry = getutxent() {
            guard entry.pointee.ut_type == Int16(USER_PROCESS) else { continue }
            let host = Self.string(from: entry.pointee.ut_host)
            guard isRemote(host: host) else { continue }
            sessions.append(RemoteSession(host: host))
        }
        return sessions
    }

    /// A local login records no host at all; a remote one records where it came
    /// from. A leading colon is a display name like `:0` — a window server
    /// session sitting at this desk, not somebody out on the network.
    ///
    /// Internal rather than private so the tests can pin the rule down without
    /// needing a second machine to log in from.
    static func isRemote(host: String) -> Bool {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !trimmed.hasPrefix(":")
    }

    /// `ut_host` is a fixed 256-byte field padded with zeroes, and a value that
    /// fills it exactly is not terminated, so it is read as bytes up to the
    /// first zero rather than as a C string.
    private static func string<Field>(from field: Field) -> String {
        withUnsafeBytes(of: field) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    // MARK: - The power assertion

    /// Matched loosely, like the wake-reason strings and for the same reason:
    /// it is undocumented. Its absence is never read as proof that nobody is
    /// there — that is what the login database is for.
    static func namesRemoteLogin(_ assertionName: String) -> Bool {
        assertionName.lowercased().contains("ttyassertion")
    }

    private static func hasRemoteLoginAssertion() -> Bool {
        var assertionsByPID: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertionsByPID) == kIOReturnSuccess,
              let byProcess = assertionsByPID?.takeRetainedValue() as? [AnyHashable: Any]
        else { return false }

        let nameKey = kIOPMAssertionNameKey as String
        for held in byProcess.values {
            guard let assertions = held as? [[String: Any]] else { continue }
            for assertion in assertions {
                guard let name = assertion[nameKey] as? String else { continue }
                if namesRemoteLogin(name) { return true }
            }
        }
        return false
    }
}
