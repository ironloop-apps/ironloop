import Charts
import SwiftUI

struct AirView: View {
    @StateObject private var service = AirService()
    private let tint = Module.air.tint

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let r = service.report {
                    aqiHero(r)
                    adviceCard(r)
                    if let stations = r.stations, !stations.isEmpty { stationsCard(stations) }
                    weatherCard(r)
                    if !r.hourly.isEmpty, r.station == nil { forecastCard(r) }
                    Text(sourceNote(r))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                    if let error = service.error {
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                    }
                } else if let error = service.error {
                    message(error)
                } else {
                    ProgressView().padding(.top, 80)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .moduleBackground()
        .navigationTitle("Air")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .refreshable { await service.refresh() }
        .task { await service.refresh() }
        .onChange(of: DayClock.shared.now) { _, now in
            // Back after a while: this is about the air right now.
            guard !service.loading, now.timeIntervalSince(service.report?.fetchedAt ?? .distantPast) > 30 * 60 else { return }
            Task { await service.refresh() }
        }
    }

    private static func when(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return date.formatted(.dateTime.hour().minute()) }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }

    static func color(_ c: IndianAQI.Category) -> Color {
        switch c {
        case .good: .green
        case .satisfactory: Color(red: 0.55, green: 0.75, blue: 0.2)
        case .moderate: .yellow
        case .poor: .orange
        case .veryPoor: .red
        case .severe: Color(red: 0.5, green: 0.05, blue: 0.1)
        }
    }

    private func aqiHero(_ r: AirReport) -> some View {
        let cat = r.category ?? .good
        let c = Self.color(cat)
        let lightText = cat == .good || cat.rawValue >= IndianAQI.Category.poor.rawValue
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(r.place, systemImage: "location.fill").font(.subheadline.weight(.semibold))
                Spacer()
                // With the day when it isn't today's, so an old reading can't pass for now.
                Text(Self.when(r.fetchedAt)).font(.caption).opacity(0.85)
            }
            Spacer(minLength: 10)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(r.aqi.map(String.init) ?? "—")
                    .font(.system(size: 76, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                VStack(alignment: .leading, spacing: 2) {
                    Text("AQI").font(.headline)
                    Text(r.category?.title ?? "No data").font(.title3.weight(.semibold))
                }
            }
            if let st = r.station {
                Text("Mostly \(st.dominant) · \(st.station.cpcbShortName)")
                    .font(.subheadline)
                    .lineLimit(1)
                    .opacity(0.9)
            } else if let dominant = r.dominant {
                Text("Estimate · mostly \(dominant)")
                    .font(.subheadline)
                    .opacity(0.9)
            }
        }
        .foregroundStyle(lightText ? Color.white : Color.black.opacity(0.85))
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 210, alignment: .leading)
        .background(
            LinearGradient(colors: [c, c.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
        .accessibilityIdentifier("air.hero")
    }

    /// Dark text on the light yellow/lime bands, white elsewhere.
    static func chipText(_ c: IndianAQI.Category) -> Color {
        c == .good || c.rawValue >= IndianAQI.Category.poor.rawValue ? .white : Color.black.opacity(0.85)
    }

    private func sourceNote(_ r: AirReport) -> String {
        if let st = r.station {
            let time = st.updated.formatted(.dateTime.hour().minute())
            return "AQI from CPCB's nearest station, \(st.distance_km.formatted(.number.precision(.fractionLength(1)))) km away, 24-hour average as of \(time). Weather from Open-Meteo."
        }
        return "AQI is a model estimate from Open-Meteo, not a station reading. Connect your server in Settings for real CPCB station data. Weather from Open-Meteo."
    }

    private func stationsCard(_ stations: [ServerAPI.AirStation]) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Nearby stations").font(.headline)
                ForEach(stations, id: \.self) { st in
                    HStack(spacing: 12) {
                        Text("\(st.aqi)")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(Self.chipText(IndianAQI.Category.of(st.aqi)))
                            .frame(width: 48, height: 30)
                            .background(Self.color(IndianAQI.Category.of(st.aqi)), in: Capsule())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(st.station.cpcbShortName).font(.subheadline).lineLimit(1)
                            Text("\(st.distance_km.formatted(.number.precision(.fractionLength(1)))) km · mostly \(st.dominant)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("air.stations")
    }

    private func adviceCard(_ r: AirReport) -> some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "figure.run").font(.title2).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Today").font(.headline)
                    Text(advice(r)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func advice(_ r: AirReport) -> String {
        var parts = [r.category?.advice ?? "No air data right now."]
        if r.rainChanceNext12h >= 60 { parts.append("Rain likely in the next 12 hours (\(r.rainChanceNext12h)%).") }
        if r.uvMax >= 8 { parts.append("Very strong sun around noon, so sunscreen if you're out.") }
        if r.feelsLike >= 38 { parts.append("Feels like \(Int(safe: r.feelsLike))°, so drink extra water.") }
        return parts.joined(separator: " ")
    }

    private func weatherCard(_ r: AirReport) -> some View {
        let (desc, symbol) = WeatherCode.describe(r.weatherCode)
        return Card {
            HStack(spacing: 16) {
                Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.system(size: 44))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Int(safe: r.temperature.rounded()))°").font(.system(size: 40, weight: .semibold, design: .rounded))
                    Text("\(desc) · feels \(Int(safe: r.feelsLike.rounded()))°").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Label("\(Int(safe: r.todayHigh.rounded()))° / \(Int(safe: r.todayLow.rounded()))°", systemImage: "thermometer.medium")
                    Label("\(r.rainChanceNext12h)%", systemImage: "umbrella.fill")
                    Label("UV \(Int(safe: r.uvMax.rounded()))", systemImage: "sun.max.fill")
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            }
        }
    }

    private func forecastCard(_ r: AirReport) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("Next 12 hours").font(.headline)
                Chart(r.hourly, id: \.time) { p in
                    BarMark(x: .value("Time", p.time, unit: .hour), y: .value("AQI", p.aqi))
                        .foregroundStyle(Self.color(IndianAQI.Category.of(p.aqi)).gradient)
                        .cornerRadius(4)
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                        AxisValueLabel(format: .dateTime.hour())
                    }
                }
                .frame(height: 130)
                Text("Model forecast from PM2.5").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func message(_ text: String) -> some View {
        VStack(spacing: 16) {
            IconBadge(symbol: Module.air.symbol, tint: tint, size: 72)
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Try again") { Task { await service.refresh() } }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
        }
        .padding(.top, 60)
    }
}
