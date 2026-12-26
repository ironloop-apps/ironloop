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

    /// What the search in the open vault looks at. Never the security code: that isn't a way to find a card.
    var searchTexts: [String] {
        [title, kind.title] + fields.filter { $0.key != "cvv" }.map { $0.key == "expiry" ? VaultDates.pretty($0.value) : $0.value }
    }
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

    /// After a restore the vault on disk belongs to another key than this phone's.
    static func replaceNormal(_ key: SymmetricKey) throws {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                       kSecAttrAccount as String: "normal"] as CFDictionary)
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
    @Published private(set) var unsavedForms: Set<UUID> = []
    @Published var error: String?

    var isAnyUnlocked: Bool { isUnlocked || hiddenUnlocked }
    var hasUnsavedForm: Bool { !unsavedForms.isEmpty }

    func setFormUnsaved(_ dirty: Bool, id: UUID) {
        if dirty { unsavedForms.insert(id) } else { unsavedForms.remove(id) }
    }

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
            self.error = Self.explain(error)
        }
    }

    private static func explain(_ error: Error) -> String? {
        let e = error as NSError
        guard e.domain == "vault" else { return "Couldn't open the vault. Nothing in it was changed." }
        switch OSStatus(e.code) {
        case errSecUserCanceled: return nil
        case errSecAuthFailed: return "Not unlocked. Try again."
        default: return "Couldn't unlock. Your \(Hardware.appleDeviceWord) needs a passcode set for the vault to work."
        }
    }

    /// The vault's normal key: from the Keychain, or (after a restore on a new phone) from the copy
    /// wrapped with the backup key, or a new one. A wrapped copy is always kept so backups can restore it.
    private func normalKeyForUnlock() throws -> SymmetricKey {
        let wrappedURL = dir(.normal).appendingPathComponent("key.wrapped")
        let backupKey = try BackupManager.shared.key()
        let wrapped = (try? Data(contentsOf: wrappedURL))
            .flatMap { try? VaultCrypto.open($0, key: backupKey) }.map { SymmetricKey(data: $0) }
        if let key = try VaultKeychain.readNormal(reason: "Open your vault") {
            if (try? loadIndex(.normal, key: key)) == nil, let wrapped, (try? loadIndex(.normal, key: wrapped)) != nil {
                try VaultKeychain.replaceNormal(wrapped)
                return wrapped
            }
            // missing, or sealed with an older backup key: the next backup could not be opened from it
            if wrapped != key, (try? loadIndex(.normal, key: key)) != nil {
                try? VaultCrypto.seal(key.withUnsafeBytes { Data($0) }, key: backupKey)
                    .write(to: wrappedURL, options: [.atomic, .completeFileProtection])
            }
            return key
        }
        if let wrapped {
            try VaultKeychain.writeNormal(wrapped)
            return wrapped
        }
        // a new key can't open what is already here; keep it for the right one
        guard !FileManager.default.fileExists(atPath: indexURL(.normal).path) else { throw CocoaError(.fileReadNoPermission) }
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
            // unreadable is not new: setting it up again would write over what is there
            if FileManager.default.fileExists(atPath: wrappedKeyURL.path) || FileManager.default.fileExists(atPath: indexURL(.hidden).path) {
                let data = try Data(contentsOf: wrappedKeyURL)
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

    func isOpen(_ tier: VaultTier) -> Bool { tier == .normal ? isUnlocked : hiddenUnlocked }

    /// False when it is not on disk: the vault is locked, or writing failed.
    func save(_ entry: VaultEntry, tier: VaultTier) -> Bool {
        guard isOpen(tier) else { return false }
        let before = (normal, hidden)
        switch tier {
        case .normal:
            if let i = normal.firstIndex(where: { $0.id == entry.id }) { normal[i] = entry } else { normal.insert(entry, at: 0) }
        case .hidden:
            if let i = hidden.firstIndex(where: { $0.id == entry.id }) { hidden[i] = entry } else { hidden.insert(entry, at: 0) }
        }
        do { try saveIndex(tier) } catch {
            (normal, hidden) = before
            return false
        }
        return true
    }

    /// The entry as it is now; screens hold on to older copies.
    func current(_ entry: VaultEntry, tier: VaultTier) -> VaultEntry {
        (tier == .normal ? normal : hidden).first { $0.id == entry.id } ?? entry
    }

    /// False when it is still there.
    func delete(_ entry: VaultEntry, tier: VaultTier) -> Bool {
        guard isOpen(tier) else { return false }
        let before = (normal, hidden)
        switch tier {
        case .normal: normal.removeAll { $0.id == entry.id }
        case .hidden: hidden.removeAll { $0.id == entry.id }
        }
        // the list first: an entry must not stay behind without its scans
        do { try saveIndex(tier) } catch {
            (normal, hidden) = before
            return false
        }
        removeFiles(entry.files, tier: tier)
        return true
    }

    func removeFiles(_ ids: [UUID], tier: VaultTier) {
        for id in ids { try? FileManager.default.removeItem(at: fileURL(id, tier)) }
    }

    func addFile(_ data: Data, tier: VaultTier) -> UUID? {
        guard let key = key(tier) else { return nil }
        let id = UUID()
        guard let sealed = try? VaultCrypto.seal(data, key: key),
              (try? sealed.write(to: fileURL(id, tier), options: [.atomic, .completeFileProtection])) != nil else { return nil }
        return id
    }

    func readFile(_ id: UUID, tier: VaultTier) -> Data? {
        if testing { return isOpen(tier) ? SampleVault.page : nil }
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
        // unreadable is not empty: the next save would write over everything
        guard FileManager.default.fileExists(atPath: indexURL(tier).path) else { return [] }
        let sealed = try Data(contentsOf: indexURL(tier))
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
    static let page = SamplePage.jpeg("Sample passport")
    static let normal: [VaultEntry] = [
        VaultEntry(kind: .document, title: "Passport", fields: ["number": "X0000000", "expiry": "2031-05-01"], files: [UUID(), UUID()]),
        VaultEntry(kind: .document, title: "Driving licence", fields: ["number": "XX00 00000000000", "expiry": "2040-01-01"]),
        VaultEntry(kind: .document, title: "Vehicle RC", fields: ["number": "XX 00 XX 0000"]),
        VaultEntry(kind: .note, title: "Wi-Fi at home", fields: ["text": "network: sample / pass: sample"]),
    ]
    static let hidden: [VaultEntry] = [
        VaultEntry(kind: .card, title: "Sample Bank card", fields: ["number": "4111 1111 1111 1111", "name": "SAMPLE PERSON", "expiry": "12/29", "cvv": "123", "bank": "Sample Bank"]),
    ]
}
