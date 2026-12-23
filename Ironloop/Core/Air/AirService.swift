import CoreLocation
import Foundation

/// What the Air screen shows. AQI comes from the nearest CPCB station (through your server) when
/// one is available, otherwise from Open-Meteo's model estimate. Weather is always Open-Meteo.
struct AirReport: Codable, Equatable {
    var place: String
    var fetchedAt: Date
    var aqi: Int?
    var dominant: String?
    var pm25: Double?
    var pm10: Double?
    var temperature: Double
    var feelsLike: Double
    var weatherCode: Int
    var todayHigh: Double
    var todayLow: Double
    var rainChanceNext12h: Int
    var uvMax: Double
    /// Hourly AQI-ish forecast (PM2.5 sub-index) for the next 12 hours.
    var hourly: [HourPoint]
    /// Nearby CPCB stations, nearest first. Empty means the AQI is a model estimate.
    var stations: [ServerAPI.AirStation]? = nil

    var station: ServerAPI.AirStation? { stations?.first }

    struct HourPoint: Codable, Equatable, Hashable {
        var time: Date
        var aqi: Int
        var temp: Double
    }

    var category: IndianAQI.Category? { aqi.map(IndianAQI.Category.of) }

    static let sample = AirReport(
        place: "Your area", fetchedAt: .now, aqi: 168, dominant: "PM2.5", pm25: 79, pm10: 142,
        temperature: 24, feelsLike: 25, weatherCode: 2, todayHigh: 28, todayLow: 16, rainChanceNext12h: 10, uvMax: 6,
        hourly: (0..<12).map { HourPoint(time: Date().addingTimeInterval(Double($0) * 3600), aqi: 150 + ($0 % 5) * 9, temp: 24 - Double($0) * 0.6) },
        stations: [
            .init(station: "Civic Centre - CPCB", city: "Your area", updated: Date().addingTimeInterval(-1800), aqi: 168, dominant: "PM2.5", distance_km: 2.4),
            .init(station: "Ring Road - SPCB", city: "Your area", updated: Date().addingTimeInterval(-1800), aqi: 191, dominant: "PM10", distance_km: 5.8),
        ])
}

enum WeatherCode {
    static func describe(_ code: Int) -> (String, String) {
        switch code {
        case 0: ("Clear", "sun.max.fill")
        case 1, 2: ("Partly cloudy", "cloud.sun.fill")
        case 3: ("Cloudy", "cloud.fill")
        case 45, 48: ("Fog", "cloud.fog.fill")
        case 51...57: ("Drizzle", "cloud.drizzle.fill")
        case 61...67, 80...82: ("Rain", "cloud.rain.fill")
        case 71...77, 85, 86: ("Snow", "cloud.snow.fill")
        case 95...99: ("Thunderstorm", "cloud.bolt.rain.fill")
        default: ("—", "cloud.fill")
        }
    }
}

/// Fetches weather and air quality for a location rounded to about 11 km.
@MainActor
final class AirService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var report: AirReport?
    @Published var error: String?
    @Published var loading = false

    private let manager = CLLocationManager()
    private var pending: CheckedContinuation<CLLocation?, Never>?
    private static let cacheKey = "air.report"

    /// Last report saved on this device, for the Home tile.
    static func cached() -> AirReport? {
        if ProcessInfo.processInfo.arguments.contains("-uiTesting") { return .sample }
        guard let data = UserDefaults.standard.data(forKey: cacheKey) else { return nil }
        return try? JSONDecoder().decode(AirReport.self, from: data)
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey),
           let cached = try? JSONDecoder().decode(AirReport.self, from: data) {
            report = cached
        }
    }

    func refresh() async {
        if ProcessInfo.processInfo.arguments.contains("-uiTesting") {
            report = .sample
            return
        }
        loading = true
        // Clear the old error so "Try again" shows the spinner while it works.
        error = nil
        defer { loading = false }
        guard let loc = await location() else {
            error = "Location is off. Allow it in Settings → Ironloop to see your local air and weather."
            return
        }
        // Round to 0.1° (~11 km) so the exact spot never leaves the phone.
        let lat = (loc.coordinate.latitude * 10).rounded() / 10
        let lon = (loc.coordinate.longitude * 10).rounded() / 10
        // Your own server gets a finer position (~1 km) so it can pick the right station.
        let fineLat = (loc.coordinate.latitude * 100).rounded() / 100
        let fineLon = (loc.coordinate.longitude * 100).rounded() / 100
        async let stations = try? ServerAPI.airStations(lat: fineLat, lon: fineLon)
        do {
            var r = try await Self.fetch(lat: lat, lon: lon)
            if let near = await stations, let first = near.first {
                r.stations = near
                r.aqi = first.aqi
                r.dominant = first.dominant
            }
            r.place = await Self.placeName(CLLocation(latitude: lat, longitude: lon)) ?? r.place
            report = r
            error = nil
            if let data = try? JSONEncoder().encode(r) { UserDefaults.standard.set(data, forKey: Self.cacheKey) }
            WidgetSync.soon()
        } catch {
            self.error = "Couldn't load air and weather. Pull to try again."
        }
    }

    private func location() async -> CLLocation? {
        switch manager.authorizationStatus {
        case .denied, .restricted: return nil
        case .notDetermined: manager.requestWhenInUseAuthorization()
        default: break
        }
        let granted = manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways
        return await withCheckedContinuation { cont in
            pending?.resume(returning: nil)
            pending = cont
            // Until the person answers the prompt, the delegate asks for the position.
            if granted { manager.requestLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let loc = locations.last
        Task { @MainActor in
            self.pending?.resume(returning: loc)
            self.pending = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.pending?.resume(returning: nil)
            self.pending = nil
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            if status == .authorizedWhenInUse || status == .authorizedAlways, self.pending != nil {
                manager.requestLocation()
            } else if status == .denied || status == .restricted {
                self.pending?.resume(returning: nil)
                self.pending = nil
            }
        }
    }

    private static func placeName(_ loc: CLLocation) async -> String? {
        let marks = try? await CLGeocoder().reverseGeocodeLocation(loc)
        return marks?.first.flatMap { $0.locality ?? $0.subAdministrativeArea }
    }

    // MARK: Open-Meteo

    private struct Forecast: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let apparent_temperature: Double
            let weather_code: Int
        }
        struct Daily: Decodable {
            let temperature_2m_max: [Double]
            let temperature_2m_min: [Double]
            let uv_index_max: [Double?]
        }
        struct Hourly: Decodable {
            let time: [Date]
            let temperature_2m: [Double]
            let precipitation_probability: [Int?]
        }
        let current: Current
        let daily: Daily
        let hourly: Hourly
    }

    private struct Air: Decodable {
        struct Hourly: Decodable {
            let time: [Date]
            let pm2_5: [Double?]
            let pm10: [Double?]
            let nitrogen_dioxide: [Double?]
            let ozone: [Double?]
            let carbon_monoxide: [Double?]
            let sulphur_dioxide: [Double?]
        }
        let hourly: Hourly
    }

    static func fetch(lat: Double, lon: Double) async throws -> AirReport {
        let base = "latitude=\(lat)&longitude=\(lon)&timezone=auto&timeformat=unixtime"
        let fURL = URL(string: "https://api.open-meteo.com/v1/forecast?\(base)&current=temperature_2m,apparent_temperature,weather_code&hourly=temperature_2m,precipitation_probability&daily=temperature_2m_max,temperature_2m_min,uv_index_max&forecast_days=2")!
        let aURL = URL(string: "https://air-quality-api.open-meteo.com/v1/air-quality?\(base)&hourly=pm2_5,pm10,nitrogen_dioxide,ozone,carbon_monoxide,sulphur_dioxide&past_days=1&forecast_days=1")!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        async let fData = URLSession.shared.data(from: fURL)
        async let aData = URLSession.shared.data(from: aURL)
        let f = try decoder.decode(Forecast.self, from: try await fData.0)
        let a = try decoder.decode(Air.self, from: try await aData.0)
        return build(forecast: f, air: a, now: .now)
    }

    private static func build(forecast f: Forecast, air a: Air, now: Date) -> AirReport {
        let h = a.hourly
        let pastIdx = h.time.indices.filter { h.time[$0] <= now }
        func avg(_ values: [Double?], last n: Int) -> Double? {
            let xs = pastIdx.suffix(n).compactMap { values[$0] }
            return xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count)
        }
        // CPCB: 24-hour averages for PM, NO₂, SO₂; 8-hour for O₃ and CO (mg/m³).
        var readings: [IndianAQI.Pollutant: Double] = [:]
        readings[.pm25] = avg(h.pm2_5, last: 24)
        readings[.pm10] = avg(h.pm10, last: 24)
        readings[.no2] = avg(h.nitrogen_dioxide, last: 24)
        readings[.so2] = avg(h.sulphur_dioxide, last: 24)
        readings[.o3] = avg(h.ozone, last: 8)
        readings[.co] = avg(h.carbon_monoxide, last: 8).map { $0 / 1000 }
        let result = IndianAQI.aqi(readings.compactMapValues { $0 })

        let futureAir = h.time.indices.filter { h.time[$0] > now }.prefix(12)
        let fh = f.hourly
        let hourly: [AirReport.HourPoint] = futureAir.compactMap { i in
            guard let pm = h.pm2_5[i] else { return nil }
            let t = h.time[i]
            let tempIdx = fh.time.firstIndex { abs($0.timeIntervalSince(t)) < 1800 }
            return .init(time: t, aqi: IndianAQI.subIndex(.pm25, pm), temp: tempIdx.map { fh.temperature_2m[$0] } ?? f.current.temperature_2m)
        }
        let next12 = fh.time.indices.filter { fh.time[$0] > now }.prefix(12)
        let rain = next12.compactMap { fh.precipitation_probability[$0] }.max() ?? 0

        return AirReport(
            place: "Your area", fetchedAt: now, aqi: result?.value, dominant: result?.dominant.rawValue,
            pm25: readings[.pm25] ?? nil, pm10: readings[.pm10] ?? nil,
            temperature: f.current.temperature_2m, feelsLike: f.current.apparent_temperature, weatherCode: f.current.weather_code,
            todayHigh: f.daily.temperature_2m_max.first ?? f.current.temperature_2m,
            todayLow: f.daily.temperature_2m_min.first ?? f.current.temperature_2m,
            rainChanceNext12h: rain, uvMax: (f.daily.uv_index_max.first ?? nil) ?? 0, hourly: hourly)
    }
}
