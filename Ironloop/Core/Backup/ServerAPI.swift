import Foundation

/// Calls to ironloop-server's Claude endpoints. Everything degrades gracefully when the server
/// isn't set up or can't be reached.
enum ServerAPI {
    enum Failure: LocalizedError {
        case notConfigured, unreachable, busy

        var errorDescription: String? {
            switch self {
            case .notConfigured: "Connect your server in Settings to use this."
            case .unreachable: "Couldn't reach your server. Is Tailscale on?"
            case .busy: "Claude is busy. Try again in a moment."
            }
        }
    }

    struct Sorted: Decodable {
        let bucket: String
        let title: String
        let remind_at: String?
    }

    static func sortCapture(_ text: String) async throws -> Sorted {
        let now = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.colon))
        return try await post("v1/capture/sort", ["text": text, "now": now])
    }

    struct Advice: Decodable { let answer: String }

    static func gymAdvice(question: String, history: [[String: String]]) async throws -> Advice {
        try await post("v1/gym/advice", ["question": question, "history": history] as [String: Any])
    }

    private static func post<T: Decodable>(_ path: String, _ body: [String: Any]) async throws -> T {
        guard var req = ServerConfig.request(path, method: "POST") else { throw Failure.notConfigured }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw Failure.unreachable
        }
        switch (resp as? HTTPURLResponse)?.statusCode {
        case 200: return try JSONDecoder().decode(T.self, from: data)
        case 503: throw Failure.busy
        default: throw Failure.unreachable
        }
    }
}
