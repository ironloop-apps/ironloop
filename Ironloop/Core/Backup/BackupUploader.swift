import Foundation

/// Sends the sealed backup with a background URLSession, so that the system goes on with it, and finishes it, when the
/// app is left, suspended or closed. The session wakes the app again when it is done: see `handleEvents`.
final class BackupUploader: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = BackupUploader()
    static let sessionIdentifier = "app.ironloop.backup.upload"

    private let lock = NSLock()
    private var _session: URLSession?
    private var completionHandler: (() -> Void)?

    private override init() { super.init() }

    /// Made once; making it again with the same identifier, as at launch, is what brings back an upload that went on
    /// without the app.
    private var session: URLSession {
        lock.lock()
        defer { lock.unlock() }
        if let _session { return _session }
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.waitsForConnectivity = true
        config.timeoutIntervalForResource = BackupUploadLogic.window
        // Its events come on the main queue, where `BackupManager` lives.
        let created = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        _session = created
        return created
    }

    /// The app was started, or woken, because the upload has news.
    func handleEvents(identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == Self.sessionIdentifier else { return completionHandler() }
        lock.lock()
        let previous = self.completionHandler
        self.completionHandler = { previous?(); completionHandler() }
        lock.unlock()
        _ = session
    }

    /// `file`: sealed already; the system reads it from there, so it has to stay until the upload ends.
    func start(file: URL, request: URLRequest) {
        let task = session.uploadTask(with: request, fromFile: file)
        task.taskDescription = file.lastPathComponent
        task.resume()
    }

    /// Only that file's: one started right after must not be caught by it.
    func cancel(file: String) {
        Task { for task in await session.allTasks where task.taskDescription == file { task.cancel() } }
    }

    /// What is on its way.
    func pending() async -> [URLSessionTask] { await session.allTasks }

    // MARK: URLSessionTaskDelegate

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        // Whatever the server said counts, also when the connection broke after it.
        let status = (task.response as? HTTPURLResponse)?.statusCode
        let file = task.taskDescription
        MainActor.assumeIsolated { BackupManager.shared.uploadEnded(file: file, status: status) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.lock()
        let handler = completionHandler
        completionHandler = nil
        lock.unlock()
        handler?()
    }
}
