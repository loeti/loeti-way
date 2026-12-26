import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Seals `host-token` with a P-256 key in the Secure Enclave. The private key never leaves the
/// chip; `keyFile` only holds a handle that works on this Mac. Using it needs the user's
/// presence (Touch ID, or the password where there is no Touch ID, e.g. with the lid closed).
///
/// Sealing is ECIES: an ephemeral P-256 key agrees on a secret with the enclave key's public
/// key, HKDF-SHA256 derives an AES-GCM key. Only opening needs the enclave and the user.
public struct SecureEnclaveSealer: HostTokenSealer {
    public let keyFile: URL
    static let info = Data("loeti-way host-token v1".utf8)
    static let publicKeyLength = 65

    public init(keyFile: URL) {
        self.keyFile = keyFile
    }

    public func seal(_ plaintext: Data) throws -> Data {
        let recipient = try loadOrCreateKey().publicKey
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let key = Self.derive(
            try ephemeral.sharedSecretFromKeyAgreement(with: recipient), ephemeral: ephemeral.publicKey,
            recipient: recipient)
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else {
            throw LWError("host-token lässt sich nicht verschlüsseln")
        }
        return ephemeral.publicKey.x963Representation + combined
    }

    public func open(_ sealed: Data, reason: String) throws -> Data {
        guard sealed.count > Self.publicKeyLength else {
            throw LWError("\(keyFile.path): host-token ist beschädigt → lw host --set-token")
        }
        let ephemeral = try P256.KeyAgreement.PublicKey(x963Representation: Data(sealed.prefix(Self.publicKeyLength)))
        let context = LAContext()
        context.localizedReason = reason
        let privateKey: SecureEnclave.P256.KeyAgreement.PrivateKey
        do {
            let handle = try SecretFile.read(
                keyFile, missing: "\(keyFile.path) fehlt: host-token lässt sich nicht entschlüsseln → lw host --renew")
            privateKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(
                dataRepresentation: handle, authenticationContext: context)
        } catch let error as LWError {
            throw error
        } catch {
            throw LWError("\(keyFile.path) gehört nicht zur Secure Enclave dieses Macs → lw host --renew")
        }
        let secret: SharedSecret
        do {
            secret = try privateKey.sharedSecretFromKeyAgreement(with: ephemeral)  // asks for Touch ID
        } catch {
            throw LWError("Freigabe für den Host-Agent abgebrochen oder fehlgeschlagen")
        }
        let key = Self.derive(secret, ephemeral: ephemeral, recipient: privateKey.publicKey)
        do {
            return try AES.GCM.open(
                AES.GCM.SealedBox(combined: Data(sealed.dropFirst(Self.publicKeyLength))), using: key)
        } catch {
            throw LWError("host-token passt nicht zum Schlüssel in \(keyFile.path) → lw host --renew")
        }
    }

    static func derive(
        _ secret: SharedSecret, ephemeral: P256.KeyAgreement.PublicKey, recipient: P256.KeyAgreement.PublicKey
    ) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: ephemeral.x963Representation + recipient.x963Representation,
            sharedInfo: info, outputByteCount: 32)
    }

    /// The enclave key, created on first use. A handle that no longer works here (other Mac,
    /// reset enclave) is replaced: whatever it sealed is lost anyway.
    func loadOrCreateKey() throws -> SecureEnclave.P256.KeyAgreement.PrivateKey {
        if let handle = try? SecretFile.read(keyFile, missing: ""),
            let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: handle)
        {
            return key
        }
        guard SecureEnclave.isAvailable else { throw LWError("Dieser Mac hat keine Secure Enclave") }
        var error: Unmanaged<CFError>?
        guard
            let access = SecAccessControlCreateWithFlags(
                kCFAllocatorDefault, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                [.privateKeyUsage, .userPresence], &error)
        else {
            throw LWError("Zugriffsregel für die Secure Enclave lässt sich nicht anlegen")
        }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
        try SecretFile.write(key.dataRepresentation, to: keyFile)
        return key
    }
}
