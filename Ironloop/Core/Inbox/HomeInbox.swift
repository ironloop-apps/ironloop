import Foundation
import Observation
import PDFKit
import SwiftData
import UIKit

/// Fetches items shared to the server's inbox, silently filing notes and holding waiting recipes
/// and bills for their respective screens.
@MainActor
@Observable
final class HomeInbox {
    static let shared = HomeInbox()

    private(set) var items: [InboxItem] = []

    var recipes: [InboxItem] { items.filter { $0.kind == .recipe } }
    var dues: [InboxItem] { items.filter { $0.kind == .due } }

    private var lastChecked: Date?
    private var activeTask: Task<Void, Never>?

    private var isUITesting: Bool { ProcessInfo.processInfo.arguments.contains("-uiTesting") }
    private var hasUIInbox: Bool { ProcessInfo.processInfo.arguments.contains("-uiInbox") }

    private init() {
        if isUITesting, hasUIInbox {
            items = [
                InboxItem(
                    id: "00000000000000000000000000000001",
                    kind: .recipe,
                    url: "https://www.seriouseats.com/vegetable-pasta-recipe",
                    createdAt: .now
                ),
                InboxItem(
                    id: "00000000000000000000000000000002",
                    kind: .due,
                    filename: "hdfc-statement.jpg",
                    size: 142_000,
                    createdAt: .now
                ),
            ]
        }
    }

    /// Checks `v1/inbox` at most once every 20 seconds unless `force` is true (pull-to-refresh).
    /// Runs one pass at a time; network and older-server errors fail silently.
    func refresh(context: ModelContext, force: Bool = false) async {
        guard !isUITesting else { return }
        while let running = activeTask {
            await running.value
        }
        guard ServerConfig.isConfigured else { return }
        guard InboxLogic.shouldRefresh(lastChecked: lastChecked, now: .now, force: force) else { return }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performRefresh(context: context)
            // Cleared here, not by whoever waits: a second waiter would otherwise find a finished task for ever.
            self.activeTask = nil
        }
        activeTask = task
        await task.value
    }

    /// Removes a handled or discarded item locally and deletes it from the server.
    func remove(_ item: InboxItem) async {
        items.removeAll { $0.id == item.id }
        guard !isUITesting else { return }
        // Remembered, so it doesn't come back when the server can't be reached now.
        InboxLogic.markFiled(item.id)
        await deleteOnServer(id: item.id)
    }

    /// Downloads an inbox file (`image/*` or `application/pdf`) and converts it to JPEG bytes off the main thread.
    func jpegs(for item: InboxItem, maxSide: CGFloat) async throws -> [Data] {
        let data: Data, contentType: String?
        if isUITesting, hasUIInbox {
            data = SamplePage.jpeg("HDFC Millennia Statement")
            contentType = "image/jpeg"
        } else {
            guard var req = ServerConfig.request("v1/inbox/\(item.id)/file") else {
                throw ServerAPI.Failure.notConfigured
            }
            req.timeoutInterval = 60
            let resp: URLResponse
            do {
                (data, resp) = try await URLSession.shared.data(for: req)
            } catch {
                try Task.checkCancellation()
                throw ServerAPI.Failure.unreachable
            }
            try Task.checkCancellation()
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 { throw ServerAPI.Failure.badToken }
            if status == 404 { throw ServerAPI.Failure.notThere }
            guard status == 200, !data.isEmpty else { throw ServerAPI.Failure.oddAnswer }
            contentType = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")
        }

        let isPDF = InboxLogic.isPDF(contentType: contentType, filename: item.filename, data: data)
        let encoded = await Task.detached(priority: .userInitiated) {
            Self.convertToJPEGs(data: data, isPDF: isPDF, maxSide: maxSide)
        }.value
        try Task.checkCancellation()
        guard !encoded.isEmpty else { throw ServerAPI.Failure.oddAnswer }
        return encoded
    }

    private func performRefresh(context: ModelContext) async {
        guard var req = ServerConfig.request("v1/inbox") else { return }
        req.timeoutInterval = 20
        lastChecked = .now

        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            return
        }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 {
            // Older server without inbox support: stay quiet and show nothing.
            items = []
            return
        }
        guard status == 200, let decoded = InboxLogic.decode(data) else { return }

        var filedAny = false
        for note in decoded where note.kind == .note {
            if !InboxLogic.hasFiled(note.id) {
                let text = InboxLogic.noteText(text: note.text, url: note.url)
                if !text.isEmpty {
                    CaptureFiling.file(text, said: note.createdAt ?? .now, context: context)
                    filedAny = true
                }
                // Remember on this device right after saving so a failed DELETE never files twice.
                InboxLogic.markFiled(note.id)
            }
            await deleteOnServer(id: note.id)
        }

        let waiting = decoded.filter { $0.kind == .recipe || $0.kind == .due }
        // Asked now, not before the notes went: one may have been added or removed meanwhile.
        items = waiting.filter { !InboxLogic.hasFiled($0.id) }
        for done in waiting where InboxLogic.hasFiled(done.id) { await deleteOnServer(id: done.id) }

        if filedAny {
            CaptureNotifier.reschedule(context: context)
            await CaptureSorter.run(context: context)
        }
    }

    private func deleteOnServer(id: String) async {
        guard var req = ServerConfig.request("v1/inbox/\(id)", method: "DELETE") else { return }
        req.timeoutInterval = 20
        _ = try? await URLSession.shared.data(for: req)
    }

    nonisolated private static func convertToJPEGs(data: Data, isPDF: Bool, maxSide: CGFloat) -> [Data] {
        if isPDF {
            guard let doc = PDFDocument(data: data) else { return [] }
            let count = min(doc.pageCount, 3)
            var out: [Data] = []
            for i in 0..<count {
                guard !Task.isCancelled else { return [] }
                guard let page = doc.page(at: i) else { continue }
                let jpeg: Data? = autoreleasepool {
                    // Render at ~2000 px on the long side with an explicit white background.
                    let targetLong: CGFloat = 2000
                    let thumb = page.thumbnail(of: CGSize(width: targetLong, height: targetLong), for: .cropBox)
                    guard thumb.size.width > 0, thumb.size.height > 0 else { return nil }
                    let format = UIGraphicsImageRendererFormat.default()
                    format.scale = 1
                    format.opaque = true
                    let white = UIGraphicsImageRenderer(size: thumb.size, format: format).image { ctx in
                        UIColor.white.setFill()
                        ctx.fill(CGRect(origin: .zero, size: thumb.size))
                        thumb.draw(in: CGRect(origin: .zero, size: thumb.size))
                    }
                    return white.shrunk(maxSide: max(maxSide, targetLong)).jpegData(compressionQuality: 0.75)
                }
                if let jpeg { out.append(jpeg) }
            }
            return out
        } else {
            return autoreleasepool {
                guard let image = UIImage(data: data),
                      let jpeg = image.shrunk(maxSide: maxSide).jpegData(compressionQuality: 0.75) else {
                    return []
                }
                return [jpeg]
            }
        }
    }
}
