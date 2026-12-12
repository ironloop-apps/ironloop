import Foundation

/// India's National Air Quality Index (CPCB): sub-index per pollutant by linear
/// interpolation inside breakpoint bands; the AQI is the highest sub-index.
enum IndianAQI {
    enum Pollutant: String, CaseIterable {
        case pm25 = "PM2.5", pm10 = "PM10", no2 = "NO₂", o3 = "O₃", co = "CO", so2 = "SO₂"
    }

    enum Category: Int, CaseIterable {
        case good, satisfactory, moderate, poor, veryPoor, severe

        static func of(_ aqi: Int) -> Category {
            switch aqi {
            case ...50: .good
            case ...100: .satisfactory
            case ...200: .moderate
            case ...300: .poor
            case ...400: .veryPoor
            default: .severe
            }
        }

        var title: String {
            switch self {
            case .good: "Good"
            case .satisfactory: "Satisfactory"
            case .moderate: "Moderate"
            case .poor: "Poor"
            case .veryPoor: "Very poor"
            case .severe: "Severe"
            }
        }

        /// Short, practical advice, tied to training outdoors.
        var advice: String {
            switch self {
            case .good: "Great air. Outdoor runs and walks are fine."
            case .satisfactory: "Fine for most people. Sensitive lungs may notice it on long runs."
            case .moderate: "Keep hard outdoor cardio short; the gym is the better choice today."
            case .poor: "Train indoors. Wear an N95 if you're out for long."
            case .veryPoor: "Stay indoors where you can. N95 outside, keep windows shut."
            case .severe: "Avoid going out. Indoor workouts only, N95 if you must step out."
            }
        }
    }

    /// (concentration low, high, index low, high). The last band is open-ended up to 500.
    private static let bands: [Pollutant: [(Double, Double, Double, Double)]] = [
        .pm25: [(0, 30, 0, 50), (31, 60, 51, 100), (61, 90, 101, 200), (91, 120, 201, 300), (121, 250, 301, 400), (251, 380, 401, 500)],
        .pm10: [(0, 50, 0, 50), (51, 100, 51, 100), (101, 250, 101, 200), (251, 350, 201, 300), (351, 430, 301, 400), (431, 510, 401, 500)],
        .no2: [(0, 40, 0, 50), (41, 80, 51, 100), (81, 180, 101, 200), (181, 280, 201, 300), (281, 400, 301, 400), (401, 520, 401, 500)],
        .o3: [(0, 50, 0, 50), (51, 100, 51, 100), (101, 168, 101, 200), (169, 208, 201, 300), (209, 748, 301, 400), (749, 1000, 401, 500)],
        // mg/m³
        .co: [(0, 1, 0, 50), (1.1, 2, 51, 100), (2.1, 10, 101, 200), (10.1, 17, 201, 300), (17.1, 34, 301, 400), (34.1, 50, 401, 500)],
        .so2: [(0, 40, 0, 50), (41, 80, 51, 100), (81, 380, 101, 200), (381, 800, 201, 300), (801, 1600, 301, 400), (1601, 2100, 401, 500)],
    ]

    /// Sub-index for one pollutant. Concentrations in µg/m³ except CO in mg/m³.
    static func subIndex(_ p: Pollutant, _ c: Double) -> Int {
        guard c >= 0, let list = bands[p] else { return 0 }
        for (i, (cl, ch, il, ih)) in list.enumerated() {
            if c <= ch {
                let clamped = max(c, cl)
                return Int((il + (ih - il) * (clamped - cl) / (ch - cl)).rounded())
            }
            // Bands are written with gaps (30 → 31); a value in the gap starts the next band.
            if i + 1 < list.count, c < list[i + 1].0 {
                return Int(list[i + 1].2)
            }
        }
        return 500
    }

    /// Overall AQI from whatever pollutants are available; nil if no particulate matter is present
    /// (CPCB requires PM2.5 or PM10).
    static func aqi(_ readings: [Pollutant: Double]) -> (value: Int, dominant: Pollutant)? {
        guard readings[.pm25] != nil || readings[.pm10] != nil else { return nil }
        let subs = readings.map { ($0.key, subIndex($0.key, $0.value)) }
        guard let top = subs.max(by: { $0.1 < $1.1 }) else { return nil }
        return (min(top.1, 500), top.0)
    }
}

extension String {
    /// "Anand Vihar, Delhi - DPCC" → "Anand Vihar". CPCB names end in the city and agency.
    var cpcbShortName: String {
        let noAgency = components(separatedBy: " - ").first ?? self
        let first = noAgency.components(separatedBy: ",").first ?? noAgency
        return first.trimmingCharacters(in: .whitespaces)
    }
}
