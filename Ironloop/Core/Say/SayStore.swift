import Foundation

/// The sentences and their cards, in one small file on this device. Not in iCloud: the entries they
/// become are, and two devices logging the same sentence would log it twice.
struct SayStore {
    let fileURL: URL

    static func standard() -> SayStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SayStore(fileURL: support.appendingPathComponent("Say", isDirectory: true).appendingPathComponent("sayings.json"))
    }

    /// A card another version of the app wrote may not read any more. The sentence itself always does,
    /// and one that wasn't read yet is simply sent.
    private struct Row: Decodable {
        let saying: Saying?

        private enum Keys: String, CodingKey { case id, text, at, phase }

        init(from decoder: Decoder) throws {
            if let whole = try? Saying(from: decoder) { saying = whole; return }
            guard let box = try? decoder.container(keyedBy: Keys.self), let id = try? box.decode(UUID.self, forKey: .id),
                  let text = try? box.decode(String.self, forKey: .text), let at = try? box.decode(Date.self, forKey: .at),
                  (try? box.decode(String.self, forKey: .phase)) != Saying.Phase.done.rawValue else { saying = nil; return }
            saying = Saying(id: id, text: text, at: at, phase: .waiting)
        }
    }

    func load(now: Date = .now) -> [Saying] {
        guard let data = try? Data(contentsOf: fileURL), let rows = try? JSONDecoder().decode([Row].self, from: data) else { return [] }
        return SayShelf.kept(rows.compactMap(\.saying), now: now)
    }

    /// False when it couldn't be written.
    @discardableResult
    func save(_ all: [Saying]) -> Bool {
        let fm = FileManager.default
        guard !all.isEmpty else {
            try? fm.removeItem(at: fileURL)
            return true
        }
        try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(all) else { return false }
        #if canImport(UIKit)
        // Readable behind the lock screen once the phone was unlocked: Siri and answers arriving there need it.
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = [.atomic]
        #endif
        do { try data.write(to: fileURL, options: options) } catch { return false }
        return true
    }
}
