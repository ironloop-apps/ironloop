import CryptoKit
import Foundation

/// A simple container for many files: magic, then for each file a JSON header line and its bytes.
/// The whole archive is sealed with AES-GCM before it leaves the phone.
enum BackupArchive {
    struct Entry: Codable, Equatable {
        let path: String
        let size: Int
    }

    private static let magic = Data("IRONLOOP-BACKUP-1\n".utf8)

    static func pack(_ files: [(path: String, data: Data)]) -> Data {
        var out = magic
        for f in files {
            let header = try! JSONEncoder().encode(Entry(path: f.path, size: f.data.count))
            out.append(header)
            out.append(0x0A)
            out.append(f.data)
        }
        return out
    }

    enum Failure: Error { case notAnArchive, corrupt, unsafePath }

    static func unpack(_ data: Data) throws -> [(path: String, data: Data)] {
        guard data.starts(with: magic) else { throw Failure.notAnArchive }
        var i = data.startIndex + magic.count
        var files: [(String, Data)] = []
        while i < data.endIndex {
            guard let nl = data[i...].firstIndex(of: 0x0A) else { throw Failure.corrupt }
            let entry = try JSONDecoder().decode(Entry.self, from: data[i..<nl])
            // Only plain relative paths: no absolute paths, no "..".
            guard !entry.path.hasPrefix("/"), !entry.path.split(separator: "/").contains("..") else { throw Failure.unsafePath }
            let start = nl + 1
            guard entry.size >= 0, start + entry.size <= data.endIndex else { throw Failure.corrupt }
            files.append((entry.path, Data(data[start..<start + entry.size])))
            i = start + entry.size
        }
        return files
    }

    /// Recovery code: the 32-byte key as 8 groups of base32-ish characters, easy to write down.
    private static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")  // no 0/O/1/I

    static func recoveryCode(for key: SymmetricKey) -> String {
        let bytes = key.withUnsafeBytes { Array($0) }
        var bits = 0, value = 0
        var chars: [Character] = []
        for b in bytes {
            value = (value << 8) | Int(b)
            bits += 8
            while bits >= 5 {
                chars.append(alphabet[(value >> (bits - 5)) & 31])
                bits -= 5
            }
            value &= (1 << bits) - 1  // keep only unconsumed bits so the buffer never overflows
        }
        if bits > 0 { chars.append(alphabet[(value << (5 - bits)) & 31]) }
        return stride(from: 0, to: chars.count, by: 6).map { String(chars[$0..<min($0 + 6, chars.count)]) }.joined(separator: "-")
    }

    static func key(fromRecoveryCode code: String) -> SymmetricKey? {
        let clean = code.uppercased().filter { alphabet.contains($0) }
        guard clean.count == 52 else { return nil }
        var bits = 0, value = 0
        var bytes: [UInt8] = []
        for c in clean {
            guard let v = alphabet.firstIndex(of: c) else { return nil }
            value = (value << 5) | v
            bits += 5
            if bits >= 8 {
                bytes.append(UInt8((value >> (bits - 8)) & 0xFF))
                bits -= 8
            }
            value &= (1 << bits) - 1
        }
        guard bytes.count >= 32 else { return nil }
        return SymmetricKey(data: bytes.prefix(32))
    }
}
