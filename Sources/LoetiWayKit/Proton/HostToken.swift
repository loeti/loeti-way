import Foundation

/// Encrypts the host agent's token at rest. `SecureEnclaveSealer` in lw, a fake in tests.
public protocol HostTokenSealer {
    /// Needs no user interaction: only the public key is used.
    func seal(_ plaintext: Data) throws -> Data
    /// Asks the user (Touch ID or password). `reason` completes "lw möchte …" in the dialog.
    func open(_ sealed: Data, reason: String) throws -> Data
}

/// `host-token`: the host agent's token, sealed by a `HostTokenSealer`, in a file only the
/// user may read. Earlier versions wrote the token in plain text; `lw host` converts such a file.
public enum HostToken {
    static let header = "lw-host-token-v1"

    public enum State: Equatable, Sendable {
        case missing
        /// Written by an older lw: the token in plain text.
        case plaintext
        case sealed
        /// Others may read it (mode in octal).
        case exposed(String)
        case invalid
    }

    public static func state(_ file: URL) -> State {
        guard let mode = SecretFile.mode(file) else { return .missing }
        guard mode & 0o077 == 0 else { return .exposed(String(mode, radix: 8)) }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return .invalid }
        if text.hasPrefix(header + "\n") { return .sealed }
        return PassCLI.stripPrefix(text).hasPrefix("pst_") ? .plaintext : .invalid
    }

    static func missing(_ file: URL) -> String {
        "\(file.path) fehlt. Host-Agent einrichten: lw host --setup, oder einen vorhandenen Token ablegen: lw host --set-token"
    }

    /// Decrypts the token; the sealer asks the user for it.
    public static func read(_ file: URL, sealer: any HostTokenSealer, reason: String) throws -> String {
        let text = String(decoding: try SecretFile.read(file, missing: missing(file)), as: UTF8.self)
        guard text.hasPrefix(header + "\n") else {
            if PassCLI.stripPrefix(text).hasPrefix("pst_") {
                throw LWError("\(file.path) ist noch unverschlüsselt → lw host")
            }
            throw LWError("\(file.path) ist kein host-token von lw → lw host --set-token")
        }
        guard
            let sealed = Data(
                base64Encoded: text.dropFirst(header.count + 1).trimmingCharacters(in: .whitespacesAndNewlines))
        else {
            throw LWError("\(file.path) ist beschädigt → lw host --set-token")
        }
        let token = String(decoding: try sealer.open(sealed, reason: reason), as: UTF8.self)
        guard token.hasPrefix("pst_") else {
            throw LWError("\(file.path) enthält keinen Proton-Agent-Token → lw host --set-token")
        }
        return token
    }

    /// A token written by an older lw, for converting it.
    public static func readPlaintext(_ file: URL) throws -> String {
        let token = PassCLI.stripPrefix(
            String(decoding: try SecretFile.read(file, missing: missing(file)), as: UTF8.self))
        guard token.hasPrefix("pst_") else { throw LWError("\(file.path) ist kein unverschlüsselter host-token") }
        return token
    }

    /// Seals and writes the token, mode 0600, replacing the file atomically.
    public static func write(_ token: String, to file: URL, sealer: any HostTokenSealer) throws {
        let token = PassCLI.stripPrefix(token)
        guard token.hasPrefix("pst_") else {
            throw LWError("Das ist kein Proton-Agent-Token (beginnt nicht mit pst_).")
        }
        let sealed = try sealer.seal(Data(token.utf8))
        try SecretFile.write(Data("\(header)\n\(sealed.base64EncodedString())\n".utf8), to: file)
    }
}
