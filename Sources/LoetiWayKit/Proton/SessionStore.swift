import Foundation

/// The pass-cli logins lw keeps, each in its own `PROTON_PASS_SESSION_DIR` below `base`,
/// encrypted with `encryptionKey` (`SessionKey`). pass-cli's default session, which every
/// process of the macOS user would find, stays empty.
///
/// - `host-…`: the host agent (viewer on the token vault only), one directory per lw process
///   (`HostLogin`), logged in only while lw reads an agent token and deleted afterwards.
/// - `account`: the user's account, only while a command that needs it runs.
/// - `agent-<customer>`: a customer's agent, reads its tokens and `env` values. Stays logged in.
public struct SessionStore {
    /// Prefix of the host agent's directories; `host` itself is what older versions kept.
    public static let host = "host"
    public static let account = "account"

    public let base: URL
    private let runner: any CommandRunner
    private let encryptionKey: String?

    public init(base: URL, runner: any CommandRunner, encryptionKey: String? = nil) {
        self.base = base
        self.runner = runner
        self.encryptionKey = encryptionKey
    }

    public static func agent(customer: String) -> String {
        "agent-\(Slug.make(customer))"
    }

    public func directory(_ name: String) -> URL {
        base.appendingPathComponent(name, isDirectory: true)
    }

    /// pass-cli's own default session, the one every process finds. lw only looks at it.
    public func defaultSession() -> PassCLI {
        PassCLI(runner: runner)
    }

    public func pass(_ name: String, reason: String? = nil) -> PassCLI {
        PassCLI(runner: runner, sessionDirectory: directory(name), reason: reason, encryptionKey: encryptionKey)
    }

    /// An agent login, reused while pass-cli accepts it. `token` is only read for a new login.
    /// `expected` is the agent's name: a session of any other agent is refused, so a swapped
    /// token can't make lw read with someone else's rights.
    public func agent(_ name: String, expected: String, token: () throws -> String) throws -> PassCLI {
        let pass = pass(name)
        if case .token(let agent) = try pass.session() {
            try Self.check(agent, expected: expected)
            return pass
        }
        return try relogin(name, expected: expected, token: token())
    }

    /// Throws away the login in `name` and logs in again with `token`, e.g. after a renewal.
    /// A failed login is tried once more in a fresh directory: leftovers of an older login
    /// (seen after `lw renew`) can make the first attempt fail with a valid token.
    public func relogin(_ name: String, expected: String, token: String) throws -> PassCLI {
        try reset(name)
        let pass = pass(name)
        do {
            try pass.login(token: token)
        } catch {
            try reset(name)
            try pass.login(token: token)
        }
        guard case .token(let agent) = try pass.session() else {
            throw LWError("Nach dem Anmelden mit dem Agent-Token meldet pass-cli keine Agent-Sitzung.")
        }
        do {
            try Self.check(agent, expected: expected)
        } catch {
            try? reset(name)
            throw error
        }
        return pass
    }

    /// Fails closed: a session that doesn't name its agent is refused too.
    static func check(_ agent: String?, expected: String) throws {
        guard let agent else {
            throw LWError("pass-cli info nennt den angemeldeten Agent nicht, erwartet '\(expected)'; nichts gelesen.")
        }
        guard agent == expected else {
            throw LWError(
                "Angemeldet ist Agent '\(agent)', erwartet '\(expected)'. Der Token gehört zu einem anderen Agent; nichts gelesen."
            )
        }
    }

    /// Logs out (as far as possible) and deletes the directory.
    public func reset(_ name: String) throws {
        let directory = directory(name)
        if FileManager.default.fileExists(atPath: directory.path) {
            try? pass(name).logout(force: true)
            try FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// Logs the user's account in through the browser, runs `body`, then logs out and deletes
    /// the session, also when `body` fails.
    public func withAccount<T>(_ body: (PassCLI) async throws -> T) async throws -> T {
        try reset(Self.account)
        let pass = pass(Self.account)
        defer { endAccount() }
        try pass.loginInteractively()
        try pass.session().requireAccount()
        return try await body(pass)
    }

    func endAccount() {
        end(Self.account)
    }

    /// Logs out and deletes the directory.
    public func end(_ name: String) {
        guard FileManager.default.fileExists(atPath: directory(name).path) else { return }
        let pass = pass(name)
        if (try? pass.logout()) == nil {
            try? pass.logout(force: true)
        }
        try? FileManager.default.removeItem(at: directory(name))
    }

    /// Logs the host agent in with `token`, runs `body` and logs it out again, also on failure.
    public func withHost<T>(expected: String, token: @escaping () throws -> String, _ body: (PassCLI) throws -> T)
        throws -> T
    {
        let host = HostLogin(sessions: self, expected: expected, token: token)
        defer { host.end() }
        return try host.read(body)
    }

    /// Host logins left behind by an lw process that didn't get to clean up (killed, crashed),
    /// and `host` from older versions. A running lw needs its login only for seconds.
    public func removeStaleHosts(now: Date = Date(), maxAge: TimeInterval = 600) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []
        for name in names where name == Self.host || name.hasPrefix(Self.host + "-") {
            let modified =
                (try? FileManager.default.attributesOfItem(atPath: directory(name).path)[.modificationDate]) as? Date
            if name == Self.host || modified.map({ now.timeIntervalSince($0) > maxAge }) ?? true {
                end(name)
            }
        }
    }
}

/// The host agent's login for one lw process, in its own directory so parallel lw processes
/// (several shells running `lw env`) don't log each other out. Logs in on first use, at most
/// once: a refused Touch ID isn't asked again. `end()` logs out and deletes the directory.
public final class HostLogin {
    let sessions: SessionStore
    let expected: String
    let token: () throws -> String
    public let name: String
    private var login: Result<PassCLI, Error>?

    public init(sessions: SessionStore, expected: String, token: @escaping () throws -> String) {
        self.sessions = sessions
        self.expected = expected
        self.token = token
        self.name = "\(SessionStore.host)-\(UUID().uuidString.prefix(8).lowercased())"
    }

    public var isLoggedIn: Bool {
        if case .success = login { return true }
        return false
    }

    public func read<T>(_ body: (PassCLI) throws -> T) throws -> T {
        if login == nil {
            sessions.removeStaleHosts()
            login = Result { try sessions.relogin(name, expected: expected, token: token()) }
        }
        return try body(login!.get())
    }

    public func end() {
        if login != nil {
            sessions.end(name)
        }
        login = nil
    }
}
