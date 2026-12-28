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

/// Whether a database file is whole: every table and every index. SwiftData opens one that is damaged further in, and
/// only fails once it gets there.
enum StoreCheck {
    struct Damaged: Error {}

    /// Off the main thread: it reads the whole file. Stops when its task is cancelled.
    static func check(_ file: URL) async throws {
        let whole = readable(file)
        // Stopped halfway it says no as well, and that isn't damage.
        try Task.checkCancellation()
        guard whole else { throw Damaged() }
    }

    static func readable(_ file: URL) -> Bool {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        // Nobody else has this copy open: read as it is, with no log made beside it.
        guard sqlite3_open_v2(file.absoluteString + "?immutable=1", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { return false }
        sqlite3_progress_handler(db, 10_000, { _ in Task.isCancelled ? 1 : 0 }, nil)
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db, "PRAGMA quick_check", -1, &s, nil) == SQLITE_OK else { return false }
        // One row that says "ok", or one for each thing that is wrong.
        guard sqlite3_step(s) == SQLITE_ROW, let said = sqlite3_column_text(s, 0), String(cString: said) == "ok" else { return false }
        return sqlite3_step(s) == SQLITE_DONE
    }
}

@MainActor
final class BackupManager: ObservableObject {
    static let shared = BackupManager()

    @Published private(set) var lastBackup: Date? = UserDefaults.standard.object(forKey: "backup.last") as? Date
    /// Reading, packing and sealing the backup, or another job that must not meet a backup.
    @Published private(set) var running = false
    /// A sealed backup is on its way to the server, sent by the system: it goes on without the app.
    @Published private(set) var uploading = BackupManager.upload != nil
    var busy: Bool { running || uploading }
    @Published var message: String? = BackupManager.finishing ? BackupManager.finishingText : UserDefaults.standard.bool(forKey: "restore.failed")
        ? "The restore couldn't be put in place. This \(Hardware.deviceWord) still has its old data, and backups are paused. Restore again to retry, or cancel it." : nil
    /// See `RestoreSwap.finishing`.
    static var finishing: Bool { RestoreSwap.finishing(in: support) }
    /// Some of the old data is still set aside: the next launch goes on with it, and what waits has to be there then.
    private static var halfway: Bool { RestoreSwap.begun(in: support) }
    private static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    private static var halfwayText: String {
        finishing ? finishingText : "A restore is halfway. Swipe Ironloop away in the app switcher and open it again."
    }
    private static let finishingText = "Your backup is in place. One last step is left: swipe Ironloop away in the app switcher and open it again. Backups are paused until then."
    /// A restore was just made ready: nothing entered from here on would be kept.
    @Published private(set) var restoreReady = false
    /// Also true for one that couldn't be put in place at launch.
    var restoreWaiting: Bool { FileManager.default.fileExists(atPath: pendingDir.path) }
    var canCancelRestore: Bool { restoreWaiting && !Self.halfway }
    /// When the waiting restore's backup was made.
    @Published private(set) var restoreDate: Date?

    /// The iPhone keeps the original slot; an iPad backs up beside it instead of over it.
    private static var slot: String { Hardware.isPad ? "app-ipad" : "app" }
    /// Where a restore looks: this device's own backup first, then the iPhone's.
    private static var restoreSlots: [String] { slot == "app" ? ["app"] : [slot, "app"] }
    private var appSupport: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    /// Where SwiftData really keeps the records: the App Group's folder once the app has one,
    /// with an old copy left behind in Application Support.
    private var storeFolder: URL { AppStore.storeURL.deletingLastPathComponent() }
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

    /// Nil until there is a key: showing one made on the spot would replace a code that still opens
    /// the backup on the server.
    var recoveryCode: String? {
        PlainKeychain.get("backup.key").map { BackupArchive.recoveryCode(for: SymmetricKey(data: $0)) }
    }

    /// There is a code, but no backup from this phone opens with it yet.
    var codeUnused: Bool {
        guard let d = PlainKeychain.get("backup.key") else { return false }
        return UserDefaults.standard.string(forKey: "backup.keyID") != Self.keyID(SymmetricKey(data: d))
    }

    /// Names a key without revealing it.
    private static func keyID(_ k: SymmetricKey) -> String {
        SHA256.hash(data: k.withUnsafeBytes { Data($0) }).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private func remember(_ k: SymmetricKey, at date: Date = .now) { remember(keyID: Self.keyID(k), at: date) }

    private func remember(keyID: String, at date: Date) {
        lastBackup = date
        UserDefaults.standard.set(lastBackup, forKey: "backup.last")
        UserDefaults.standard.set(keyID, forKey: "backup.keyID")
    }

    // MARK: Back up

    func backUpIfDue() {
        guard ServerConfig.isConfigured, !running else { return }
        // One on its way is left alone, unless it holds records from hours ago: then a new one is made, and takes its
        // place once it is sealed and started (`backUp`). Not before: if it can't be made, the old one goes on.
        if uploading {
            guard let state = Self.upload, BackupUploadLogic.isOld(state, now: .now) else { return }
        }
        // a restore is waiting for the next launch: what is here now is what it replaces
        guard !FileManager.default.fileExists(atPath: pendingDir.path) else { return }
        // Backups from before the key was remembered also missed the records: make a new one right away.
        // Also when an upload ended during a restore's download: it was of this phone's data from before the restore.
        let atOnce = UserDefaults.standard.bool(forKey: Self.dueAtOnce)
        if !atOnce, UserDefaults.standard.string(forKey: "backup.keyID") != nil, let last = lastBackup, Date().timeIntervalSince(last) < 20 * 3600 { return }
        let work = Task {
            // A phone that never backed up may be new, with the real data still on the server.
            // Only the person can say which one counts.
            if await wouldReplace() == false { await backUp() }
        }
        // Out of time while it is read and sealed: stop, and try again the next time you leave. Once it is sealed the
        // system sends it, and this is over.
        let hold = BackgroundHold("Backup") { work.cancel() }
        Task {
            await work.value
            hold.end()
        }
    }

    /// Whether a backup from here would go over one on the server that this phone didn't make,
    /// or that a new recovery code couldn't open.
    /// Nil when the server can't be asked.
    func wouldReplace() async -> Bool? {
        if lastBackup != nil {
            // Settings come back when a phone is set up from an iPhone backup; the backup key does not.
            let stored: Data?
            do { stored = try PlainKeychain.read("backup.key") } catch { return nil }
            guard let stored else { return replacesOtherKey() }
            guard let made = UserDefaults.standard.string(forKey: "backup.keyID"),
                  made != Self.keyID(SymmetricKey(data: stored)) else { return false }
            return replacesOtherKey()
        }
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

    private func replacesOtherKey() -> Bool {
        message = "Your server's backup was made with another recovery code. Restore it below with that code, or tap Back up now to replace it."
        return true
    }

    func backUp() async {
        guard !FileManager.default.fileExists(atPath: pendingDir.path) else {
            message = Self.finishing ? Self.finishingText : "A restore is waiting. Swipe Ironloop away in the app switcher and open it again, or cancel the restore below."
            return
        }
        // One at a time: a restore beside it would change the key under it.
        guard !running else { return }
        guard ServerConfig.isConfigured else {
            message = "Set the server address first."
            return
        }
        // The server and sign-in this is made for: if they change while it is sealed, it isn't sent there.
        let sentTo = (ServerConfig.url, ServerConfig.token)
        // One still waiting for a connection goes on until this is sealed and started, then it is replaced.
        let replaced = Self.upload
        running = true
        defer { running = false }
        var file: URL?
        defer { Self.sealing = nil }
        do {
            let k = try key()
            let snapshot = FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-\(UUID().uuidString).sqlite")
            defer { try? FileManager.default.removeItem(at: snapshot) }
            // The records and what belongs to them in one go, so that they fit; what takes long comes after.
            let taken = Date.now
            try snapshotDatabase(to: snapshot)
            Self.tidyUploads()
            let folder = Self.uploadFolder
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appendingPathComponent("backup-\(UUID().uuidString).bin")
            file = target
            Self.sealing = target.lastPathComponent
            let size = try await Self.seal(snapshot, with: try collect(), key: k, to: target)
            // after a restore the vault's own key is still wrapped with the old backup key until it's opened
            var vaultOpens = true
            if let w = try? Data(contentsOf: appSupport.appendingPathComponent("Vault/normal/key.wrapped")), (try? VaultCrypto.open(w, key: k)) == nil {
                vaultOpens = false
            }
            // Built now, not before the seal: the address or token may have been changed meanwhile.
            guard ServerConfig.url == sentTo.0, ServerConfig.token == sentTo.1,
                  var request = ServerConfig.request("v1/backup/\(Self.slot)", method: "PUT") else { throw URLError(.userAuthenticationRequired) }
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            // Written down before it starts: whoever hears of the end must know what it was.
            let state = BackupUploadLogic.State(file: target.lastPathComponent, keyID: Self.keyID(k), started: taken, size: size, vaultOpens: vaultOpens)
            guard let data = try? JSONEncoder().encode(state) else { throw CocoaError(.fileWriteUnknown) }
            UserDefaults.standard.set(data, forKey: Self.uploadKey)
            uploading = true
            BackupUploader.shared.start(file: target, request: request)
            // Only now does the one it replaces go: its task, and its file.
            if let replaced, replaced.file != state.file {
                BackupUploader.shared.cancel(file: replaced.file)
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(replaced.file))
            }
            // True also while there is no connection: a background session says nothing when it waits for one.
            message = "\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) handed over to be sent as soon as there is a connection, also if you leave the app."
        } catch is StoreCheck.Damaged {
            message = "Nothing was sent: some of the records on this \(Hardware.deviceWord) can't be read, and the good backup on your server would be replaced by that. Restore it below."
        } catch {
            if let file { try? FileManager.default.removeItem(at: file) }
            message = "Backup failed. It retries next time you leave the app."
        }
    }

    // MARK: The upload

    private static let uploadKey = "backup.upload"
    /// Set when an upload ended during a restore's download: the next backup is due at once, and clears it when the server has it.
    private static let dueAtOnce = "backup.dueAtOnce"
    private static var uploadFolder: URL { support.appendingPathComponent("BackupUpload", isDirectory: true) }

    /// What is being sent now, if anything.
    private static var upload: BackupUploadLogic.State? {
        UserDefaults.standard.data(forKey: uploadKey).flatMap { try? JSONDecoder().decode(BackupUploadLogic.State.self, from: $0) }
    }

    /// The file being sealed now: it has no state yet, and a clean-up in between must leave it.
    private static var sealing: String?

    /// Nothing is being sent any more, or it will never end: forgets it, and removes every file but one that is
    /// still on its way. Our own code does this, as the system leaves the file where it is.
    private static func tidyUploads() {
        var state = upload
        if let s = state, BackupUploadLogic.isLost(s, now: .now) {
            UserDefaults.standard.removeObject(forKey: uploadKey)
            state = nil
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: uploadFolder.path)) ?? []
        for name in BackupUploadLogic.leftOver(names, keeping: state, sealing: sealing) { try? FileManager.default.removeItem(at: uploadFolder.appendingPathComponent(name)) }
    }

    /// At launch, also when the system started the app for the upload alone: joins what the system went on with, so
    /// that its end is heard here.
    func resumeUpload() {
        Self.tidyUploads()
        uploading = Self.upload != nil
        guard uploading else { return }
        Task {
            // Asking brings the upload's session back.
            guard await BackupUploader.shared.pending().isEmpty else { return }
            // Nothing is on its way, yet nothing has been heard: swiping the app away stops an upload. Whatever
            // the system has to say about one that ended comes in the first moments.
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard Self.upload != nil, await BackupUploader.shared.pending().isEmpty else { return }
            UserDefaults.standard.removeObject(forKey: Self.uploadKey)
            Self.tidyUploads()
            uploading = false
        }
    }

    /// Stops the upload on its way and forgets it: its file goes, and what the system says of it later is ignored
    /// (`uploadEnded` knows only the one written down). For a restore, a new backup, or another server.
    func cancelUpload() {
        let old = Self.upload?.file
        UserDefaults.standard.removeObject(forKey: Self.uploadKey)
        uploading = false
        if let old { BackupUploader.shared.cancel(file: old) }
        Self.tidyUploads()
    }

    /// The system tells that the upload ended. Only now, and only when the server said yes, is it backed up.
    func uploadEnded(file: String?, status: Int?) {
        guard let state = Self.upload, state.file == file else { return }
        UserDefaults.standard.removeObject(forKey: Self.uploadKey)
        Self.tidyUploads()
        uploading = false
        let outcome = BackupUploadLogic.outcome(status: status)
        // When its records were taken, not when the server got them: that can be a day later.
        if outcome == .done {
            remember(keyID: state.keyID, at: state.started)
            // Only now: an upload that got lost on its way leaves the next one due at once.
            UserDefaults.standard.removeObject(forKey: Self.dueAtOnce)
        }
        message = BackupUploadLogic.message(outcome, size: state.size, vaultOpens: state.vaultOpens)
    }

    /// The whole backup, sealed into `file`, or nothing: a damaged copy of the records, or running out of time, throws.
    /// Not on the main thread. Written so that it can be read while the phone is locked: it is encrypted already.
    /// - Returns: its size.
    private nonisolated static func seal(_ snapshot: URL, with rest: [(path: String, data: Data)], key: SymmetricKey, to file: URL) async throws -> Int {
        try await StoreCheck.check(snapshot)
        let records = (path: "db/default.store", data: try Data(contentsOf: snapshot))
        let sealed = try VaultCrypto.seal(BackupArchive.pack([records] + rest), key: key)
        try Task.checkCancellation()
        try sealed.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var url = file
        try? url.setResourceValues(excluded)
        return sealed.count
    }

    /// All but the records.
    private func collect() throws -> [(path: String, data: Data)] {
        var files: [(String, Data)] = []
        if let settings = BackupSettings.collect(UserDefaults.standard.dictionaryRepresentation()) { files.append((BackupSettings.path, settings)) }
        let external = storeFolder.appendingPathComponent(RestoreSwap.externalDataPath, isDirectory: true)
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
    private func snapshotDatabase(to dst: URL) throws {
        let src = AppStore.storeURL
        // a backup without the records would still look like a good one
        guard FileManager.default.fileExists(atPath: src.path) else { throw CocoaError(.fileNoSuchFile) }
        try Self.copyDatabase(src, to: dst)
    }

    static func copyDatabase(_ src: URL, to dst: URL) throws {
        var from: OpaquePointer?, to: OpaquePointer?
        guard sqlite3_open_v2(src.path, &from, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_open(dst.path, &to) == SQLITE_OK else { throw URLError(.cannotOpenFile) }
        defer { sqlite3_close(from); sqlite3_close(to) }
        guard let b = sqlite3_backup_init(to, "main", from, "main") else { throw URLError(.cannotOpenFile) }
        // A busy or locked database gives a partial copy: never upload that over a good backup.
        let step = sqlite3_backup_step(b, -1)
        guard sqlite3_backup_finish(b) == SQLITE_OK, step == SQLITE_DONE else { throw URLError(.cannotCreateFile) }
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
        guard !Self.halfway else {
            message = Self.halfwayText
            return false
        }
        guard !running else {
            message = "A backup is just being made. Try again in a moment."
            return false
        }
        running = true
        defer { running = false }
        // An upload on its way now may end before the download is done, and put this phone's older data on the server.
        let uploadWasOn = Self.upload != nil
        do {
            var plain: Data?
            var found = false
            var made: Date?
            for slot in Self.restoreSlots {
                guard let req = ServerConfig.request("v1/backup/\(slot)") else { continue }
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { continue }
                found = true
                if let opened = try? VaultCrypto.open(data, key: k) {
                    plain = opened
                    made = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Backup-Version").flatMap(BackupSettings.date(ofVersion:))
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
            // moved away when all goes well; otherwise a readable copy must not stay behind
            defer { try? FileManager.default.removeItem(at: staging) }
            for f in files {
                let url = staging.appendingPathComponent(f.path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                // the database is also opened behind the lock screen, by reminders and widgets
                try f.data.write(to: url, options: f.path.hasPrefix("vault/") ? .completeFileProtection : .completeFileProtectionUntilFirstUserAuthentication)
            }
            // It would open, and this phone's own data would be let go for it.
            try await StoreCheck.check(staging.appendingPathComponent("db/default.store"))
            try Data(Self.keyID(k).utf8).write(to: staging.appendingPathComponent(RestoreSwap.keyIDPath),
                                               options: .completeFileProtectionUntilFirstUserAuthentication)
            // The download is whole and fits: a backup on its way is of what is here now, and its end must not count
            // after the restore. Not before: a damaged download or a full disk changes nothing.
            // One that ended meanwhile is on the server already: the next backup must not wait for the 20 hours.
            if uploadWasOn, Self.upload == nil { UserDefaults.standard.set(true, forKey: Self.dueAtOnce) }
            cancelUpload()
            // so that it can still be cancelled
            let first = !restoreWaiting, keyBefore = try PlainKeychain.read("backup.key")
            if first {
                try keepOwnKey()
            } else if let keyBefore {
                // If the app is closed before the new download is in place, the one waiting still needs its key.
                guard PlainKeychain.set(keyBefore, Self.spareKey) else { throw CocoaError(.fileWriteNoPermission) }
                try nameKey(keyBefore)
            }
            // For a second one too: should the waiting download get lost on the way, this phone's own key comes back.
            UserDefaults.standard.set(true, forKey: Self.keyOnly)
            do {
                // the key first: without it the restored vault could not be opened
                guard PlainKeychain.set(k.withUnsafeBytes { Data($0) }, "backup.key") else { throw CocoaError(.fileWriteNoPermission) }
                if first {
                    try FileManager.default.moveItem(at: staging, to: pendingDir)
                } else {
                    // one that was already waiting stays until this one is in its place
                    _ = try FileManager.default.replaceItemAt(pendingDir, withItemAt: staging)
                }
            } catch {
                // All or nothing: the restore already waiting keeps its key, or this phone's data its own.
                if restoreWaiting {
                    if PlainKeychain.set(keyBefore, "backup.key") {
                        PlainKeychain.set(nil, Self.spareKey)
                        UserDefaults.standard.removeObject(forKey: Self.keyOnly)
                    }
                } else if Self.putOwnKeyBack() {
                    lastBackup = UserDefaults.standard.object(forKey: "backup.last") as? Date
                } else {
                    PlainKeychain.set(keyBefore, "backup.key")
                }
                throw error
            }
            UserDefaults.standard.removeObject(forKey: Self.keyOnly)
            UserDefaults.standard.removeObject(forKey: Self.cancelling)
            PlainKeychain.set(nil, Self.spareKey)
            BackupSettings.dropAside(in: appSupport)
            // the backup is as old as it is: "just now" would be wrong
            remember(k, at: made ?? .now)
            restoreDate = made
            message = nil
            restoreReady = true
            return true
        } catch is URLError {
            message = "Restore failed: couldn't reach the server."
            return false
        } catch is StoreCheck.Damaged {
            message = "Restore stopped: some of the records in this backup can't be read. Nothing was changed on this \(Hardware.deviceWord)."
            return false
        } catch {
            message = "Restore failed: the backup couldn't be saved on this \(Hardware.deviceWord). Check the free space and try again."
            return false
        }
    }

    /// When the newest backup a restore would find was made. Nil when the server can't say.
    func newestBackup() async -> Date? {
        struct Info: Decodable { let versions: [String]? }
        for slot in Self.restoreSlots {
            guard var req = ServerConfig.request("v1/backup/\(slot)/info") else { return nil }
            req.timeoutInterval = 10
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let info = try? JSONDecoder().decode(Info.self, from: data), let last = info.versions?.last else { continue }
            return BackupSettings.date(ofVersion: last)
        }
        return nil
    }

    /// This phone's own key, kept aside while a restore waits.
    private static let ownKey = "backup.key.before", ownInfo = "restore.before"
    /// Set while the key is already the backup's and the download isn't in its place yet.
    private static let keyOnly = "restore.keyOnly"
    /// The waiting restore's key, while another restore takes its place.
    private static let spareKey = "backup.key.waiting"
    /// Set while a cancel is under way: the next launch finishes it if the app is closed halfway.
    private static let cancelling = "restore.cancelling"

    /// Writes the name of its key into the waiting download, where an older version left it out.
    private func nameKey(_ key: Data) throws {
        let id = pendingDir.appendingPathComponent(RestoreSwap.keyIDPath)
        guard !FileManager.default.fileExists(atPath: id.path) else { return }
        try Data(Self.keyID(SymmetricKey(data: key)).utf8).write(to: id, options: .completeFileProtectionUntilFirstUserAuthentication)
    }

    /// This phone's own key again, with what was known of its last backup. False when the Keychain
    /// refuses, or when none was kept.
    private static func putOwnKeyBack() -> Bool {
        let defaults = UserDefaults.standard
        guard let info = defaults.dictionary(forKey: ownInfo) else { return false }
        do {
            // nil when this phone had none yet
            guard PlainKeychain.set(try PlainKeychain.read(ownKey), "backup.key") else { return false }
        } catch { return false }
        defaults.set(info["last"] as? Date, forKey: "backup.last")
        defaults.set(info["keyID"] as? String, forKey: "backup.keyID")
        forgetOwnKey()
        return true
    }

    private func keepOwnKey() throws {
        guard PlainKeychain.set(try PlainKeychain.read("backup.key"), Self.ownKey) else { throw CocoaError(.fileWriteNoPermission) }
        var info: [String: Any] = [:]
        info["last"] = lastBackup
        info["keyID"] = UserDefaults.standard.string(forKey: "backup.keyID")
        UserDefaults.standard.set(info, forKey: Self.ownInfo)
    }

    /// Leaves everything as it was before "Restore"; the backup on the server stays.
    func cancelRestore() {
        let defaults = UserDefaults.standard
        // The restored vault opens with the backup's key only: this phone's own must not come back over it.
        guard !Self.halfway else {
            message = Self.halfwayText
            return
        }
        // The key first: if the Keychain refuses, the restore simply stays waiting. One made ready
        // by an older version kept none; then the key stays as it is.
        if let info = defaults.dictionary(forKey: Self.ownInfo) {
            do {
                // The download keeps the name of its key, so it can't be put in place with this phone's.
                if let current = try PlainKeychain.read("backup.key") { try nameKey(current) }
                defaults.set(true, forKey: Self.cancelling)
                guard PlainKeychain.set(try PlainKeychain.read(Self.ownKey), "backup.key") else { throw CocoaError(.fileWriteNoPermission) }
            } catch {
                defaults.removeObject(forKey: Self.cancelling)
                message = "The restore couldn't be cancelled just now. Try again."
                return
            }
            lastBackup = info["last"] as? Date
            defaults.set(lastBackup, forKey: "backup.last")
            defaults.set(info["keyID"] as? String, forKey: "backup.keyID")
        }
        do { try FileManager.default.removeItem(at: pendingDir) } catch {
            message = "The restore couldn't be cancelled just now. Try again."
            return
        }
        BackupSettings.dropAside(in: appSupport)
        Self.forgetOwnKey()
        defaults.set(false, forKey: "restore.failed")
        restoreReady = false
        restoreDate = nil
        message = "Restore cancelled. Nothing was changed."
    }

    private static func forgetOwnKey() {
        // The notes first: with them still there and the key gone, the next launch would take it
        // that this phone never had a key.
        UserDefaults.standard.removeObject(forKey: ownInfo)
        UserDefaults.standard.removeObject(forKey: keyOnly)
        UserDefaults.standard.removeObject(forKey: cancelling)
        PlainKeychain.set(nil, ownKey)
        PlainKeychain.set(nil, spareKey)
    }

    /// The app was closed between taking the backup's key and putting the download in place:
    /// nothing was restored, so this phone's own key comes back.
    private static func undoKeyOnly() {
        // A Keychain that can't be read just now is tried again next time.
        if UserDefaults.standard.bool(forKey: keyOnly) || UserDefaults.standard.bool(forKey: cancelling) { _ = putOwnKeyBack() }
    }

    /// Makes sure the key is the waiting download's. False: it must not be put in place now.
    private static func matchKey(to pending: URL) -> Bool {
        let id = (try? Data(contentsOf: pending.appendingPathComponent(RestoreSwap.keyIDPath))).map { String(decoding: $0, as: UTF8.self) }
        do {
            switch RestoreSwap.checkKey(id: id, current: try PlainKeychain.read("backup.key"), spare: try PlainKeychain.read(spareKey),
                                        name: { keyID(SymmetricKey(data: $0)) }) {
            case .fine: return true
            case .use(let key): return PlainKeychain.set(key, "backup.key")
            case .wrong: return false
            }
        } catch { return false }
    }

    /// Called at launch before the database opens: moves a staged restore into place.
    static func applyPendingRestore() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let pending = support.appendingPathComponent(RestoreSwap.pendingName, isDirectory: true)
        // Killed in the middle of the swap: the key was right when it began, and it has to be finished.
        let begun = RestoreSwap.begun(in: support)
        if !begun, UserDefaults.standard.bool(forKey: cancelling) {
            // You cancelled it and the app was closed halfway; the key follows below.
            try? FileManager.default.removeItem(at: pending)
            BackupSettings.dropAside(in: support)
        }
        var ready = true
        if FileManager.default.fileExists(atPath: pending.path) {
            // it is in its place, so this phone's old key must not come back over it
            UserDefaults.standard.removeObject(forKey: keyOnly)
            ready = matchKey(to: pending) || begun
            // the swap tidies the download away, so the settings wait beside it
            BackupSettings.setAside(from: pending, in: support)
        } else {
            undoKeyOnly()
        }
        let done = ready && RestoreSwap.apply(in: support, store: AppStore.storeURL.deletingLastPathComponent())
        // still there after a try: it failed, and every backup waits behind it
        let stuck = FileManager.default.fileExists(atPath: pending.path)
        UserDefaults.standard.set(stuck, forKey: "restore.failed")
        // Otherwise once the database has opened. Also when the app was closed right after the swap last time.
        if !stuck, !RestoreSwap.waitsForOpening(in: support) { settleRestore(in: support, done: done) }
    }

    private static func settleRestore(in support: URL, done: Bool) {
        if done {
            forgetOwnKey()
            // also when the app was closed before it noted which key the backup was made with
            if let d = PlainKeychain.get("backup.key") { UserDefaults.standard.set(keyID(SymmetricKey(data: d)), forKey: "backup.keyID") }
        }
        BackupSettings.applyAside(in: support, to: .standard)
    }

    /// The database opened. After a restore, only now is this phone's old data let go.
    static func databaseOpened() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        guard RestoreSwap.waitsForOpening(in: support), !RestoreSwap.puttingBack(in: support) else { return }
        settleRestore(in: support, done: true)
        RestoreSwap.opened(in: support)
    }

    /// See `RestoreSwap.puttingBack`: no database may be opened, or made, until that is done.
    static var puttingBack: Bool {
        RestoreSwap.puttingBack(in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
    }
    static var databaseIsBack: Bool {
        RestoreSwap.databaseIsBack(in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
                                   store: AppStore.storeURL.deletingLastPathComponent())
    }

    /// The database didn't open. True when that was a restored one and the old data is back: try again with that. The
    /// restore waits until you ask for it again.
    static func putOldDataBack() -> Bool {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        guard RestoreSwap.takeBack(in: support, store: AppStore.storeURL.deletingLastPathComponent()) else { return false }
        RestoreSwap.dontRetry(in: support)
        UserDefaults.standard.set(true, forKey: "restore.failed")
        return true
    }
}
