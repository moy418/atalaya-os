import Foundation
import CryptoKit
import Security

// MARK: - Long-term identity

/// Each device keeps one Curve25519 signing key in the Keychain. The host pins viewer keys at pairing time,
/// and the viewer pins the host key (trust on first successful pairing).
public struct Identity {
    public let privateKey: Curve25519.Signing.PrivateKey
    public var publicKey: Data { privateKey.publicKey.rawRepresentation }

    public static func loadOrCreate(account: String) -> Identity {
        if let raw = Keychain.read(account: account),
           let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) {
            return Identity(privateKey: key)
        }
        let key = Curve25519.Signing.PrivateKey()
        Keychain.write(account: account, data: key.rawRepresentation)
        return Identity(privateKey: key)
    }

    public func sign(_ data: Data) -> Data {
        (try? privateKey.signature(for: data)) ?? Data()
    }

    public static func verify(signature: Data, data: Data, publicKey: Data) -> Bool {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else { return false }
        return key.isValidSignature(signature, for: data)
    }

    /// Short human-checkable fingerprint, e.g. "3F2A-91C0".
    public static func fingerprint(_ publicKey: Data) -> String {
        let h = SHA256.hash(data: publicKey).prefix(4).map { String(format: "%02X", $0) }.joined()
        return String(h.prefix(4)) + "-" + String(h.suffix(4))
    }
}

// MARK: - Handshake

public enum Handshake {
    public static func transcript(clientEphemeral: Data, serverEphemeral: Data,
                                  clientIdentity: Data, serverIdentity: Data) -> Data {
        var t = Data("atalaya-handshake-v1".utf8)
        t.append(clientEphemeral)
        t.append(serverEphemeral)
        t.append(clientIdentity)
        t.append(serverIdentity)
        return t
    }

    /// Derives one key per direction from the X25519 shared secret.
    /// When pairing, the 6-digit code is part of the salt: a wrong code gives different keys, so the
    /// first encrypted message fails to open. An attacker in the middle only gets one online guess per attempt.
    public static func channel(ephemeral: Curve25519.KeyAgreement.PrivateKey, peerEphemeral: Data,
                               transcript: Data, code: String?, isServer: Bool) throws -> SecureChannel {
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerEphemeral)
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: peer)
        var saltInput = transcript
        saltInput.append(Data("|code:\(code ?? "")".utf8))
        let salt = Data(SHA256.hash(data: saltInput))
        let c2s = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                                                 sharedInfo: Data("atalaya c2s".utf8), outputByteCount: 32)
        let s2c = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                                                 sharedInfo: Data("atalaya s2c".utf8), outputByteCount: 32)
        return isServer ? SecureChannel(sendKey: s2c, receiveKey: c2s) : SecureChannel(sendKey: c2s, receiveKey: s2c)
    }

    public static func randomCode() -> String {
        String(format: "%06d", Int.random(in: 0...999_999))
    }
}

// MARK: - Session encryption

public enum SecureChannelError: Error { case shortMessage }

/// ChaChaPoly with a per-direction counter nonce. Must be used from one serial queue per direction.
public final class SecureChannel {
    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sendCounter: UInt64 = 0
    private var receiveCounter: UInt64 = 0

    public init(sendKey: SymmetricKey, receiveKey: SymmetricKey) {
        self.sendKey = sendKey
        self.receiveKey = receiveKey
    }

    private static func nonce(_ counter: UInt64) throws -> ChaChaPoly.Nonce {
        var d = Data(count: 4)
        d.appendBigEndian(counter)
        return try ChaChaPoly.Nonce(data: d)
    }

    public func seal(type: UInt8, _ plaintext: Data) throws -> Data {
        let n = try Self.nonce(sendCounter)
        sendCounter += 1
        let box = try ChaChaPoly.seal(plaintext, using: sendKey, nonce: n, authenticating: Data([type]))
        return box.ciphertext + box.tag
    }

    public func open(type: UInt8, _ message: Data) throws -> Data {
        guard message.count >= 16 else { throw SecureChannelError.shortMessage }
        let n = try Self.nonce(receiveCounter)
        receiveCounter += 1
        let box = try ChaChaPoly.SealedBox(nonce: n,
                                           ciphertext: message.prefix(message.count - 16),
                                           tag: message.suffix(16))
        return try ChaChaPoly.open(box, using: receiveKey, authenticating: Data([type]))
    }
}

// MARK: - Keychain

public enum Keychain {
    static let service = "atalaya-os"   // keychain service for identities and tokens

    public static func read(account: String) -> Data? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    @discardableResult
    public static func write(account: String, data: Data) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = data
        #if os(iOS) || os(tvOS)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #endif
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
