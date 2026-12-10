import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// One thing in the vault. Everything here is stored encrypted, including titles.
struct VaultEntry: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case document, card, note

        var title: String {
            switch self {
            case .document: "Document"
            case .card: "Card"
            case .note: "Secure note"
            }
        }

        var symbol: String {
            switch self {
            case .document: "doc.text.image.fill"
            case .card: "creditcard.fill"
            case .note: "note.text"
            }
        }
    }

    var id = UUID()
    var kind: Kind
    var title: String
    var createdAt = Date()
    /// Card: number, name, expiry, cvv, bank. Document: number, expiry, notes. Note: text.
    var fields: [String: String] = [:]
    /// Encrypted image files belonging to this entry.
    var files: [UUID] = []
}

enum VaultTier: String { case normal, hidden }

/// Keeps vault keys in the Keychain. The normal key needs Face ID or the device passcode to read.
enum VaultKeychain {
    private static let service = "ironloop.vault"

    static func readNormal(reason: String) throws -> SymmetricKey? {
        try read(account: "normal", reason: reason)
    }

    static func writeNormal(_ key: SymmetricKey) throws {
        try write(key, account: "normal")
    }

    private static func read(account: String, reason: String) throws -> SymmetricKey? {
        let ctx = LAContext()
        ctx.localizedReason = reason
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecUseAuthenticationContext as String: ctx,
        ]
        var out: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = out as? Data else { throw NSError(domain: "vault", code: Int(status)) }
        return SymmetricKey(data: data)
    }

    private static func write(_ key: SymmetricKey, account: String) throws {
        var err: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, &err) else {
            throw err!.takeRetainedValue() as Error
        }
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: key.withUnsafeBytes { Data($0) },
            kSecAttrAccessControl as String: access,
        ]
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: "vault", code: Int(status)) }
    }
}

/// Encrypted on-disk vault: one encrypted index plus encrypted files per tier.
@MainActor
final class VaultStore: ObservableObject {
    @Published private(set) var normal: [VaultEntry] = []
    @Published private(set) var hidden: [VaultEntry] = []
    @Published private(set) var isUnlocked = false
    @Published private(set) var hiddenUnlocked = false
    @Published var error: String?

    private var normalKey: SymmetricKey?
    private var hiddenKey: SymmetricKey?
    private let root: URL
    private let testing: Bool

    init(root: URL? = nil) {
        testing = ProcessInfo.processInfo.arguments.contains("-uiTesting")
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Vault", isDirectory: true)
        self.root = base
        for tier in [VaultTier.normal, .hidden] {
            try? FileManager.default.createDirectory(at: dir(tier), withIntermediateDirectories: true)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var r = base
        try? r.setResourceValues(values)
    }

    var hasHiddenSection: Bool { FileManager.default.fileExists(atPath: wrappedKeyURL.path) || testing }

    // MARK: Unlock

    func unlock() {
        if testing {
            normalKey = VaultCrypto.newKey()
            normal = SampleVault.normal
            isUnlocked = true
            return
        }
        do {
            let key = try normalKeyForUnlock()
            normalKey = key
            normal = try loadIndex(.normal, key: key)
            isUnlocked = true
            error = nil
        } catch {
            self.error = "Couldn't unlock. Your iPhone needs a passcode set for the vault to work."
        }
    }

    /// The vault's normal key: from the Keychain, or (after a restore on a new phone) from the copy
    /// wrapped with the backup key, or a new one. A wrapped copy is always kept so backups can restore it.
    private func normalKeyForUnlock() throws -> SymmetricKey {
        let wrappedURL = dir(.normal).appendingPathComponent("key.wrapped")
        let backupKey = BackupManager.shared.key
        if let key = try VaultKeychain.readNormal(reason: "Open your vault") {
            if !FileManager.default.fileExists(atPath: wrappedURL.path) {
                try VaultCrypto.seal(key.withUnsafeBytes { Data($0) }, key: backupKey)
                    .write(to: wrappedURL, options: [.atomic, .completeFileProtection])
            }
            return key
        }
        if let sealed = try? Data(contentsOf: wrappedURL), let raw = try? VaultCrypto.open(sealed, key: backupKey) {
            let key = SymmetricKey(data: raw)
            try VaultKeychain.writeNormal(key)
            return key
        }
        let key = VaultCrypto.newKey()
        try VaultKeychain.writeNormal(key)
        try VaultCrypto.seal(key.withUnsafeBytes { Data($0) }, key: backupKey)
            .write(to: wrappedURL, options: [.atomic, .completeFileProtection])
        return key
    }

    /// Sets up the hidden section the first time, or unlocks it.
    func unlockHidden(passcode: String) -> Bool {
        if testing {
            guard passcode == "0000" else { return false }
            hiddenKey = VaultCrypto.newKey()
            hidden = SampleVault.hidden
            hiddenUnlocked = true
            return true
        }
        do {
            if let data = try? Data(contentsOf: wrappedKeyURL) {
                let wrapped = try JSONDecoder().decode(VaultCrypto.WrappedKey.self, from: data)
                let key = try wrapped.unwrap(passcode: passcode)
                hiddenKey = key
                hidden = try loadIndex(.hidden, key: key)
            } else {
                let key = VaultCrypto.newKey()
                let wrapped = try VaultCrypto.WrappedKey.make(dataKey: key, passcode: passcode)
                try JSONEncoder().encode(wrapped).write(to: wrappedKeyURL, options: [.atomic, .completeFileProtection])
                hiddenKey = key
                hidden = []
                try saveIndex(.hidden)
            }
            hiddenUnlocked = true
            return true
        } catch {
            return false
        }
    }

    func lockHidden() {
        hiddenKey = nil
        hidden = []
        hiddenUnlocked = false
    }

    func lock() {
        lockHidden()
        normalKey = nil
        normal = []
        isUnlocked = false
    }

    // MARK: Entries

    func save(_ entry: VaultEntry, tier: VaultTier) {
        switch tier {
        case .normal:
            if let i = normal.firstIndex(where: { $0.id == entry.id }) { normal[i] = entry } else { normal.insert(entry, at: 0) }
        case .hidden:
            if let i = hidden.firstIndex(where: { $0.id == entry.id }) { hidden[i] = entry } else { hidden.insert(entry, at: 0) }
        }
        try? saveIndex(tier)
    }

    func delete(_ entry: VaultEntry, tier: VaultTier) {
        for f in entry.files { try? FileManager.default.removeItem(at: fileURL(f, tier)) }
        switch tier {
        case .normal: normal.removeAll { $0.id == entry.id }
        case .hidden: hidden.removeAll { $0.id == entry.id }
        }
        try? saveIndex(tier)
    }

    func addFile(_ data: Data, tier: VaultTier) -> UUID? {
        guard let key = key(tier) else { return nil }
        let id = UUID()
        guard let sealed = try? VaultCrypto.seal(data, key: key),
              (try? sealed.write(to: fileURL(id, tier), options: [.atomic, .completeFileProtection])) != nil else { return nil }
        return id
    }

    func readFile(_ id: UUID, tier: VaultTier) -> Data? {
        if testing { return nil }
        guard let key = key(tier), let sealed = try? Data(contentsOf: fileURL(id, tier)) else { return nil }
        return try? VaultCrypto.open(sealed, key: key)
    }

    // MARK: Storage

    private func key(_ tier: VaultTier) -> SymmetricKey? { tier == .normal ? normalKey : hiddenKey }
    private func dir(_ tier: VaultTier) -> URL { root.appendingPathComponent(tier.rawValue, isDirectory: true) }
    private func fileURL(_ id: UUID, _ tier: VaultTier) -> URL { dir(tier).appendingPathComponent(id.uuidString + ".enc") }
    private func indexURL(_ tier: VaultTier) -> URL { dir(tier).appendingPathComponent("index.enc") }
    private var wrappedKeyURL: URL { dir(.hidden).appendingPathComponent("key.json") }

    private func loadIndex(_ tier: VaultTier, key: SymmetricKey) throws -> [VaultEntry] {
        guard let sealed = try? Data(contentsOf: indexURL(tier)) else { return [] }
        return try JSONDecoder().decode([VaultEntry].self, from: try VaultCrypto.open(sealed, key: key))
    }

    private func saveIndex(_ tier: VaultTier) throws {
        guard !testing, let key = key(tier) else { return }
        let entries = tier == .normal ? normal : hidden
        let sealed = try VaultCrypto.seal(try JSONEncoder().encode(entries), key: key)
        try sealed.write(to: indexURL(tier), options: [.atomic, .completeFileProtection])
    }
}

/// Made-up entries for UI-test screenshots only.
enum SampleVault {
    static let normal: [VaultEntry] = [
        VaultEntry(kind: .document, title: "Passport", fields: ["number": "X0000000", "expiry": "2031-05-01"]),
        VaultEntry(kind: .document, title: "Driving licence", fields: ["number": "XX00 00000000000", "expiry": "2040-01-01"]),
        VaultEntry(kind: .document, title: "Vehicle RC", fields: ["number": "XX 00 XX 0000"]),
        VaultEntry(kind: .note, title: "Wi-Fi at home", fields: ["text": "network: sample / pass: sample"]),
    ]
    static let hidden: [VaultEntry] = [
        VaultEntry(kind: .card, title: "Sample Bank card", fields: ["number": "4111 1111 1111 1111", "name": "SAMPLE PERSON", "expiry": "12/29", "cvv": "123", "bank": "Sample Bank"]),
    ]
}
