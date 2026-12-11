import Foundation

/// Calls to ironloop-server's Claude endpoints. Everything degrades gracefully when the server
/// isn't set up or can't be reached.
enum ServerAPI {
    enum Failure: LocalizedError {
        case notConfigured, unreachable, busy

        var errorDescription: String? {
            switch self {
            case .notConfigured: "Connect your server in Settings to use this."
            case .unreachable: "Couldn't reach your server. Check your connection and try again."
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

    /// What Claude read off a medicine pack. Empty strings / nils mean "not readable".
    struct MedScan: Decodable, Equatable {
        var name: String
        var generic: String
        var dose: String
        var form: String
        var used_for: String
        var category: String
        var quantity: Int?
        var unit: String
        var expiry: String?
        var batch: String
        var manufacturer: String
        var prescription_only: Bool
        var warnings: [String]
        var unreadable: Bool
    }

    /// Sends up to three JPEG photos of a pack to the server, where Claude reads them.
    /// Reads a medicine pack, or a household product when `home` is true (same reply shape).
    static func scanMedicine(jpegs: [Data], categories: [String], home: Bool = false) async throws -> MedScan {
        try await post("v1/scan/medicine", [
            "images": jpegs.prefix(3).map { $0.base64EncodedString() },
            "categories": categories,
            "kind": home ? "home" : "medicine",
        ] as [String: Any], timeout: 90)
    }

    /// What Claude read off a bill, policy, receipt or invoice.
    struct DueScan: Decodable, Equatable {
        var kind: String
        var name: String
        var due_day: Int?
        var date: String?
        var `repeat`: String
        var amount: Double?
        var notes: String
        var unreadable: Bool
    }

    static func scanDue(jpegs: [Data], kind: String) async throws -> DueScan {
        let today = Date().formatted(.iso8601.year().month().day())
        return try await post("v1/scan/due", [
            "images": jpegs.prefix(3).map { $0.base64EncodedString() },
            "kind": kind,
            "today": today,
        ] as [String: Any], timeout: 90)
    }

    private static func post<T: Decodable>(_ path: String, _ body: [String: Any], timeout: TimeInterval = 60) async throws -> T {
        guard var req = ServerConfig.request(path, method: "POST") else { throw Failure.notConfigured }
        req.timeoutInterval = timeout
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
