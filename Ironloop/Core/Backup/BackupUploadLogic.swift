import Foundation

/// The rules around a backup that is sent by the system, after the app has been left. Nothing here touches the
/// network or the disk.
enum BackupUploadLogic {
    /// What was written down when the sealed file was handed over, so that whoever hears of the end of the upload,
    /// maybe after the app was started again for just that, knows what it was.
    struct State: Codable, Equatable {
        /// Its name in the upload folder.
        var file: String
        /// Names the key it was sealed with, see `BackupManager.keyID`.
        var keyID: String
        var started: Date
        var size: Int
        /// Whether the vault's own key opens with the backup key, checked when it was made.
        var vaultOpens: Bool
    }

    /// The system gives up on an upload after this long.
    static let window: TimeInterval = 24 * 3600
    /// How old the last backup may get before the app says so.
    static let warnAfter: TimeInterval = 7 * 86400

    enum Outcome: Equatable { case done, tooLarge, badToken, failed }

    /// `status`: nil when the server never answered.
    static func outcome(status: Int?) -> Outcome {
        switch status {
        case 201: .done
        case 413: .tooLarge
        case 401: .badToken
        default: .failed
        }
    }

    /// It holds records from this long ago: a backup asked for now replaces it.
    static let oldAfter: TimeInterval = 3 * 3600

    static func isOld(_ state: State, now: Date) -> Bool { now.timeIntervalSince(state.started) > oldAfter }

    /// Nothing can come of it any more: the system has long given up on it.
    static func isLost(_ state: State, now: Date) -> Bool { now.timeIntervalSince(state.started) > window + 3600 }

    /// The files in the upload folder to remove: all but the one that is on its way.
    /// `sealing`: the one still being written, which has no state yet.
    static func leftOver(_ names: [String], keeping state: State?, sealing: String? = nil) -> [String] {
        names.filter { $0 != state?.file && $0 != sealing }
    }

    static func message(_ outcome: Outcome, size: Int, vaultOpens: Bool) -> String {
        switch outcome {
        case .done:
            let sent = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
            return vaultOpens ? "Backed up \(sent)." : "Backed up, but the vault can't be opened from this backup yet. Open the vault once, then back up again."
        case .tooLarge: return "The backup is larger than your server accepts. Raise the backup size limit on your server, then back up again."
        case .badToken: return "Your server didn't accept the access token, so the backup wasn't kept. Check it in Settings."
        case .failed: return "Backup failed. It retries next time you leave the app."
        }
    }

    /// A quiet line for when automatic backups have not got through for a week. Not for one that never ran: that is
    /// "Never" beside it already.
    static func staleNote(last: Date?, now: Date, automatic: Bool) -> String? {
        guard automatic, let last, now.timeIntervalSince(last) > warnAfter else { return nil }
        return "The last backup is more than a week old. It tries again when you leave the app."
    }
}
