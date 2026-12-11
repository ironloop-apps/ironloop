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

    struct ListInfo {
        let key: String
        let name: String
    }

    static func sortCapture(_ text: String, lists: [ListInfo]) async throws -> Sorted {
        let now = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.colon))
        let body: [String: Any] = ["text": text, "now": now, "lists": lists.map { ["key": $0.key, "name": $0.name] }]
        return try await post("v1/capture/sort", body)
    }

    struct Advice: Decodable { let answer: String }

    static func gymAdvice(question: String, history: [[String: String]]) async throws -> Advice {
        try await post("v1/gym/advice", ["question": question, "history": history] as [String: Any])
    }

    struct AirStation: Codable, Equatable, Hashable {
        let station: String
        let city: String
        let updated: Date
        let aqi: Int
        let dominant: String
        let distance_km: Double
    }

    /// Nearest CPCB stations with a current AQI, read on the server from CPCB's real-time feed.
    static func airStations(lat: Double, lon: Double) async throws -> [AirStation] {
        guard var req = ServerConfig.request("v1/air"), let url = req.url,
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw Failure.notConfigured }
        comps.queryItems = [.init(name: "lat", value: String(lat)), .init(name: "lon", value: String(lon))]
        req.url = comps.url
        req.timeoutInterval = 15
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw Failure.unreachable
        }
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.unreachable }
        struct Body: Decodable { let stations: [AirStation]? }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Body.self, from: data).stations ?? []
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
