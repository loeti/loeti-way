import Foundation
import Security

/// The key pass-cli encrypts lw's sessions with (`PROTON_PASS_KEY_PROVIDER=env`). It lives in
/// the user's login keychain, created by lw, so only lw gets it without asking. Without it the
/// session directories are useless, also to a process that starts pass-cli itself; pass-cli's
/// own key (provider `keyring`) would be handed to any pass-cli process.
///
/// After a rebuild of lw macOS asks once whether lw may read it ("Immer erlauben").
public enum SessionKey {
    static let service = "loeti-way"
    static let account = "pass-cli-session-key"

    public static func loadOrCreate() throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, let key = String(data: data, encoding: .utf8),
            !key.isEmpty
        {
            return key
        }
        guard status == errSecItemNotFound else {
            throw LWError("Schlüssel für die pass-cli-Sitzungen nicht lesbar (Schlüsselbund: \(message(status)))")
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw LWError("Kein Zufall für den Sitzungsschlüssel")
        }
        let key = bytes.map { String(format: "%02x", $0) }.joined()
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "loeti-way: Schlüssel der pass-cli-Sitzungen",
            kSecValueData as String: Data(key.utf8),
        ]
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else {
            throw LWError(
                "Schlüssel für die pass-cli-Sitzungen lässt sich nicht ablegen (Schlüsselbund: \(message(added)))")
        }
        return key
    }

    static func message(_ status: OSStatus) -> String {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "Status \(status)"
    }
}
