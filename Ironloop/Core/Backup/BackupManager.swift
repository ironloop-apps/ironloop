import CryptoKit
import Foundation
import SQLite3
import UIKit

/// Small Keychain helper for secrets that background work may read (no Face ID prompt).
enum PlainKeychain {
    private static let service = "ironloop.app"

    static func get(_ account: String) -> Data? { (try? read(account)) ?? nil }

    /// Nil only when it was never saved; a Keychain that can't be read right now throws.
    static func read(_ account: String) throws -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
        var out: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw CocoaError(.fileReadNoPermission) }
        return out as? Data
    }

    /// False when the Keychain refused it.
    @discardableResult
    static func set(_ data: Data?, _ account: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        guard let data else {
            SecItemDelete(base as CFDictionary)
            return true
        }
        // changed in place, so a failure never leaves the phone without the old one
        let content: [String: Any] = [kSecValueData as String: data,
                                      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let updated = SecItemUpdate(base as CFDictionary, content as CFDictionary)
        guard updated == errSecItemNotFound else { return updated == errSecSuccess }
        return SecItemAdd(base.merging(content) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}

/// Where the phone talks to ironloop-server (over Tailscale).
enum ServerConfig {
    static var url: URL? {
        get { UserDefaults.standard.string(forKey: "server.url").flatMap(URL.init(string:)) }
        set { UserDefaults.standard.set(newValue?.absoluteString, forKey: "server.url") }
    }

    static var token: String? {
        get { PlainKeychain.get("server.token").flatMap { String(data: $0, encoding: .utf8) } }
        set { PlainKeychain.set(newValue.map { Data($0.utf8) }, "server.token") }
    }

    static var isConfigured: Bool { url != nil && !(token ?? "").isEmpty }

    static func request(_ path: String, method: String = "GET") -> URLRequest? {
        guard let url, let token else { return nil }
        var r = URLRequest(url: url.appendingPathComponent(path))
        r.httpMethod = method
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.timeoutInterval = 120
        return r
    }
}

@MainActor
final class BackupManager: ObservableObject {
    static let shared = BackupManager()

    @Published private(set) var lastBackup: Date? = UserDefaults.standard.object(forKey: "backup.last") as? Date
    @Published private(set) var running = false
    @Published var message: String?

    /// The iPhone keeps the original slot; an iPad backs up beside it instead of over it.
    private static var slot: String { Hardware.isPad ? "app-ipad" : "app" }
    /// Where a restore looks: this device's own backup first, then the iPhone's.
    private static var restoreSlots: [String] { slot == "app" ? ["app"] : [slot, "app"] }
    private var appSupport: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    private var pendingDir: URL { appSupport.appendingPathComponent(RestoreSwap.pendingName, isDirectory: true) }

    /// The backup key, created on first use. Shown to the user once as a recovery code.
    /// Throws rather than making another one when it can't be read: a second key would make the
    /// code that was written down useless.
    func key() throws -> SymmetricKey {
        if let d = try PlainKeychain.read("backup.key") { return SymmetricKey(data: d) }
        let k = SymmetricKey(size: .bits256)
        guard PlainKeychain.set(k.withUnsafeBytes { Data($0) }, "backup.key") else { throw CocoaError(.fileWriteNoPermission) }
        return k
    }

    var recoveryCode: String? { (try? key()).map(BackupArchive.recoveryCode) }

    // MARK: Back up

    func backUpIfDue() {
        guard ServerConfig.isConfigured, !running else { return }
        // a restore is waiting for the next launch: what is here now is what it replaces
        guard !FileManager.default.fileExists(atPath: pendingDir.path) else { return }
        if let last = lastBackup, Date().timeIntervalSince(last) < 20 * 3600 { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "backup")
        Task {
            // A phone that never backed up may be new, with the real data still on the server.
            // Only the person can say which one counts.
            if await wouldReplace() == false { await backUp() }
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    /// Whether a first backup from here would go over one that is already on the server.
    /// Nil when the server can't be asked.
    func wouldReplace() async -> Bool? {
        guard lastBackup == nil else { return false }
        guard var req = ServerConfig.request("v1/backup/\(Self.slot)/info") else { return nil }
        running = true
        defer { running = false }
        req.timeoutInterval = 15
        struct Info: Decodable { let versions: [String]? }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let info = try? JSONDecoder().decode(Info.self, from: data) else { return nil }
        let found = !(info.versions ?? []).isEmpty
        if found { message = "Your server already has a backup. Restore it below, or tap Back up now to replace it with what's here." }
        return found
    }

    func backUp() async {
        guard !FileManager.default.fileExists(atPath: pendingDir.path) else {
            message = "Close and reopen Ironloop first, to finish the restore."
            return
        }
        guard var req = ServerConfig.request("v1/backup/\(Self.slot)", method: "PUT") else {
            message = "Set the server address first."
            return
        }
        running = true
        defer { running = false }
        do {
            let sealed = try VaultCrypto.seal(BackupArchive.pack(try collect()), key: try key())
            req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            let (_, resp) = try await URLSession.shared.upload(for: req, from: sealed)
            guard (resp as? HTTPURLResponse)?.statusCode == 201 else { throw URLError(.badServerResponse) }
            lastBackup = .now
            UserDefaults.standard.set(lastBackup, forKey: "backup.last")
            message = "Backed up \(ByteCountFormatter.string(fromByteCount: Int64(sealed.count), countStyle: .file))."
        } catch {
            message = "Backup failed. It retries next time you leave the app."
        }
    }

    private func collect() throws -> [(path: String, data: Data)] {
        var files: [(String, Data)] = []
        if let db = try snapshotDatabase() { files.append(("db/default.store", db)) }
        let external = appSupport.appendingPathComponent(RestoreSwap.externalDataPath, isDirectory: true)
        if let names = try? FileManager.default.contentsOfDirectory(atPath: external.path) {
            for name in names where !name.hasPrefix(".") {
                files.append(("external/" + name, try Data(contentsOf: external.appendingPathComponent(name))))
            }
        }
        let vault = appSupport.appendingPathComponent("Vault", isDirectory: true)
        if let e = FileManager.default.enumerator(at: vault, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let url as URL in e where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                let rel = "vault/" + url.path.replacingOccurrences(of: vault.path + "/", with: "")
                files.append((rel, try Data(contentsOf: url)))
            }
        }
        return files
    }

    /// Consistent copy of the SwiftData SQLite store via SQLite's online backup API.
    private func snapshotDatabase() throws -> Data? {
        let src = appSupport.appendingPathComponent("default.store")
        guard FileManager.default.fileExists(atPath: src.path) else { return nil }
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: dst) }
        var from: OpaquePointer?, to: OpaquePointer?
        guard sqlite3_open_v2(src.path, &from, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_open(dst.path, &to) == SQLITE_OK else { throw URLError(.cannotOpenFile) }
        defer { sqlite3_close(from); sqlite3_close(to) }
        guard let b = sqlite3_backup_init(to, "main", from, "main") else { throw URLError(.cannotOpenFile) }
        // A busy or locked database gives a partial copy: never upload that over a good backup.
        let step = sqlite3_backup_step(b, -1)
        guard sqlite3_backup_finish(b) == SQLITE_OK, step == SQLITE_DONE else { throw URLError(.cannotCreateFile) }
        return try Data(contentsOf: dst)
    }

    // MARK: Restore

    /// Downloads and decrypts the latest backup, then stages it to be applied on next launch.
    func restore(code: String) async -> Bool {
        guard let k = BackupArchive.key(fromRecoveryCode: code) else {
            message = "That recovery code isn't valid."
            return false
        }
        guard ServerConfig.isConfigured else {
            message = "Set the server address first."
            return false
        }
        running = true
        defer { running = false }
        do {
            var plain: Data?
            var found = false
            for slot in Self.restoreSlots {
                guard let req = ServerConfig.request("v1/backup/\(slot)") else { continue }
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { continue }
                found = true
                if let opened = try? VaultCrypto.open(data, key: k) {
                    plain = opened
                    break
                }
            }
            guard let plain else {
                message = found ? "That recovery code doesn't match the backup." : "No backup found on the server."
                return false
            }
            let files = try BackupArchive.unpack(plain)
            // written beside it first: a half-written restore must never be applied
            let staging = appSupport.appendingPathComponent("PendingRestore.partial", isDirectory: true)
            try? FileManager.default.removeItem(at: staging)
            for f in files {
                let url = staging.appendingPathComponent(f.path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                // the database is also opened behind the lock screen, by reminders and widgets
                try f.data.write(to: url, options: f.path.hasPrefix("vault/") ? .completeFileProtection : .completeFileProtectionUntilFirstUserAuthentication)
            }
            // the key first: without it the restored vault could not be opened
            guard PlainKeychain.set(k.withUnsafeBytes { Data($0) }, "backup.key") else { throw CocoaError(.fileWriteNoPermission) }
            try? FileManager.default.removeItem(at: pendingDir)
            try FileManager.default.moveItem(at: staging, to: pendingDir)
            lastBackup = .now
            UserDefaults.standard.set(lastBackup, forKey: "backup.last")
            message = "Restored. Close and reopen Ironloop to finish."
            return true
        } catch is URLError {
            message = "Restore failed: couldn't reach the server."
            return false
        } catch {
            message = "Restore failed: the backup couldn't be saved on this phone. Check the free space and try again."
            return false
        }
    }

    /// Called at launch before the database opens: moves a staged restore into place.
    nonisolated static func applyPendingRestore() {
        RestoreSwap.apply(in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
    }
}
