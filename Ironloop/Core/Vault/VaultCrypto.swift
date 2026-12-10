import CommonCrypto
import CryptoKit
import Foundation

/// Encryption primitives for the vault. Pure functions; key storage lives in VaultKeychain.
enum VaultCrypto {
    enum Failure: Error { case badData, wrongPasscode, kdf }

    /// AES-256-GCM. Output = nonce ‖ ciphertext ‖ tag.
    static func seal(_ plaintext: Data, key: SymmetricKey) throws -> Data {
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else { throw Failure.badData }
        return combined
    }

    static func open(_ sealed: Data, key: SymmetricKey) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key)
    }

    static func newKey() -> SymmetricKey { SymmetricKey(size: .bits256) }

    static func randomBytes(_ n: Int) -> Data {
        var d = Data(count: n)
        _ = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) }
        return d
    }

    /// PBKDF2-HMAC-SHA256. Used only to turn the hidden-section passcode into a key-wrapping key.
    static func deriveKey(passcode: String, salt: Data, rounds: UInt32 = 600_000) throws -> SymmetricKey {
        let pass = Array(passcode.utf8)
        var out = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { saltPtr in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                pass.map { Int8(bitPattern: $0) }, pass.count,
                saltPtr.bindMemory(to: UInt8.self).baseAddress, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                &out, out.count)
        }
        guard status == kCCSuccess else { throw Failure.kdf }
        return SymmetricKey(data: out)
    }

    /// A data key wrapped by a passcode: the passcode can change without re-encrypting files.
    struct WrappedKey: Codable {
        var salt: Data
        var rounds: UInt32
        var wrapped: Data

        static func make(dataKey: SymmetricKey, passcode: String, rounds: UInt32 = 600_000) throws -> WrappedKey {
            let salt = randomBytes(16)
            let kek = try deriveKey(passcode: passcode, salt: salt, rounds: rounds)
            let raw = dataKey.withUnsafeBytes { Data($0) }
            return WrappedKey(salt: salt, rounds: rounds, wrapped: try seal(raw, key: kek))
        }

        func unwrap(passcode: String) throws -> SymmetricKey {
            let kek = try deriveKey(passcode: passcode, salt: salt, rounds: rounds)
            guard let raw = try? open(wrapped, key: kek) else { throw Failure.wrongPasscode }
            return SymmetricKey(data: raw)
        }
    }
}
