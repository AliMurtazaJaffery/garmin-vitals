// EnvironmentView.swift
// Weather, air quality (PM2.5 / AQI) and pollen context from Open-Meteo:
// compact "Today" strip, full "Environment & Air" trend section with
// environment-vs-health correlation summaries, and weather-adjusted pace rows
// for recent sessions.

import SwiftUI
import Charts

// MARK: - Shared formatting helpers

enum EnvironmentFormat {
    static func aqiCategory(_ value: Double?, european: Bool = false) -> String {
        guard let value else { return "—" }
        if european {
            switch value {
            case ..<20: return "Good"
            case ..<40: return "Fair"
            case ..<60: return "Moderate"
            case ..<80: return "Poor"
            case ..<100: return "Very poor"
            default: return "Extremely poor"
            }
        }
        switch value {
        case ..<50: return "Good"
        case ..<100: return "Moderate"
        case ..<150: return "Sensitive groups"
        case ..<200: return "Unhealthy"
        case ..<300: return "Very unhealthy"
        default: return "Hazardous"
        }
    }

    static func aqiColor(_ value: Double?) -> Color {
        guard let value else { return .gvMuted }
        switch value {
        case ..<50: return .gvGreen
        case ..<100: return .gvAmber
        case ..<150: return Color(red: 0.98, green: 0.57, blue: 0.24)
        case ..<200: return .gvRose
        case ..<300: return .gvViolet
        default: return Color(red: 0.72, green: 0.22, blue: 0.32)
        }
    }

    static func weatherSymbol(_ code: Int?) -> String {
        guard let code else { return "cloud.fill" }
        switch code {
        case 0, 1: return "sun.max.fill"
        case 2: return "cloud.sun.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 65, 66, 67, 80, 81, 82: return "cloud.rain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func tempText(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%.0f°C", value)
    }

    static func zoneColor(_ zone: Int) -> Color {
        switch zone {
        case 1: return Color.gvSky.opacity(0.65)
        case 2: return .gvGreen
        case 3: return .gvAmber
        case 4: return Color(red: 0.98, green: 0.57, blue: 0.24)
        default: return .gvRose
        }
    }

    static func zoneRange(low: Int?, high: Int?) -> String {
        switch (low, high) {
        case let (lo?, hi?): return "\(lo)–\(hi) bpm"
        case let (lo?, nil): return "≥ \(lo) bpm"
        case let (nil, hi?): return "≤ \(hi) bpm"
        default: return "—"
        }
    }

    static func locationSourceLabel(_ source: String?) -> String {
        switch (source ?? "").lowercased() {
        case "env", "env_city": return "Set in .env"
        case "user": return "Chosen by you"
        case "ip": return "Auto-detected from your network location (IP)"
        case "activity": return "From your latest Garmin activity GPS"
        default: return "Auto-detected"
        }
    }
}

// MARK: - Small tile

struct EnvironmentTile: View {
    let label: String
    let value: String
    let caption: String?
    let infoKey: String?
    let tint: Color

    init(label: String, value: String, caption: String? = nil, infoKey: String? = nil, tint: Color = .gvMuted) {
        self.label = label
        self.value = value
        self.caption = caption
        self.infoKey = infoKey
        self.tint = tint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                Text(label.uppercased())
                    .font(.system(size: 8.5, weight: .bold))
                    .tracking(0.55)
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let infoKey {
                    MetricInfoButton(key: infoKey, size: 8)
                }
            }
            Text(value)
                .font(.system(size: 14.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(value == "—" ? Color.gvMuted : Color.gvText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(tint == .gvMuted ? Color.gvMuted : tint)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black.opacity(0.18))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(tint.opacity(tint == .gvMuted ? 0.18 : 0.28), lineWidth: 1)
        )
    }
}

private func environmentTiles(for day: EnvironmentDay?, pollenAvailable: Bool) -> [EnvironmentTile] {
    guard let day else { return [] }
    let aqiValue = day.usAqi ?? day.europeanAqi
    let tempText: String = {
        guard let high = day.tempMaxC, let low = day.tempMinC else {
            return EnvironmentFormat.tempText(day.tempMeanC)
        }
        return String(format: "%.0f° / %.0f°", high, low)
    }()
    let aqiCategory = EnvironmentFormat.aqiCategory(day.usAqi, european: day.usAqi == nil)
    var tiles: [EnvironmentTile] = [
        EnvironmentTile(label: "Temp", value: tempText, caption: day.tempMeanC.map { String(format: "mean %.0f°C", $0) } ?? "high / low", infoKey: "temperature", tint: .gvAmber),
        EnvironmentTile(label: "Feels like", value: day.apparentTempMeanC.map { String(format: "%.0f°C", $0) } ?? "—", caption: "daily mean", infoKey: "apparent_temp", tint: .gvAmber),
        EnvironmentTile(label: "Humidity", value: day.humidityMean.map { String(format: "%.0f%%", $0) } ?? "—", caption: "daily mean", infoKey: "humidity", tint: .gvSky),
        EnvironmentTile(label: "Wind", value: day.windMaxKmh.map { String(format: "%.0f km/h", $0) } ?? "—", caption: "max", infoKey: "wind", tint: .gvSky),
        EnvironmentTile(label: "Rain", value: day.precipMm.map { String(format: "%.1f mm", $0) } ?? "—", caption: "day total", infoKey: "precipitation", tint: .gvSky),
        EnvironmentTile(label: "US AQI", value: aqiValue.map { String(format: "%.0f", $0) } ?? "—", caption: aqiCategory, infoKey: "us_aqi", tint: EnvironmentFormat.aqiColor(aqiValue)),
        EnvironmentTile(label: "PM2.5", value: day.pm25.map { String(format: "%.1f", $0) } ?? "—", caption: "µg/m³ daily mean", infoKey: "pm25", tint: .gvMuted),
    ]
    let pollenValue: String = {
        guard pollenAvailable else { return "N/A" }
        return day.pollenIndex.map { String(format: "%.1f", $0) } ?? "—"
    }()
    tiles.append(
        EnvironmentTile(
            label: "Pollen",
            value: pollenValue,
            caption: pollenAvailable ? "max species mean" : "not in this region",
            infoKey: "pollen",
            tint: .gvGreen
        )
    )
    return tiles
}

// MARK: - Today tab strip

struct TodayEnvironmentCard: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let env = store.environment
        let latest = env?.latest
        let locationName = env?.location?.name
        let pollenAvailable = env?.pollenAvailable ?? false
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(spacing: 5) {
                    Text("Environment & Air")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.gvText)
                    MetricInfoButton(key: "environment", size: 11)
                }
                if let locationName, !locationName.isEmpty {
                    Text("· \(locationName)")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.gvMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let date = latest?.date {
                    Text(Format.dayTitle(day: date))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.gvMuted)
                }
                Button {
                    Task { await store.syncEnvironment() }
                } label: {
                    HStack(spacing: 4) {
                        if store.isSyncingEnvironment {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        Text(store.isSyncingEnvironment ? "Updating…" : "Refresh")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.isSyncingEnvironment)
                .help("Refresh weather, air quality and pollen from Open-Meteo (free, no API key)")
            }
            if let latest {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 112), spacing: 8, alignment: .leading)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(Array(environmentTiles(for: latest, pollenAvailable: pollenAvailable).enumerated()), id: \.offset) { _, tile in
                        tile
                    }
                }
                if let note = env?.pollenNote, !pollenAvailable {
                    Text(note)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.gvMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Outdoor conditions from Open-Meteo for your detected location — hover ⓘ or change the city in Settings → Weather & Air Location. Context only, not medical advice.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.gvMuted.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "cloud.sun.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.gvSky)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No environment data yet")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.gvText)
                        Text("Load outdoor temperature, air quality (PM2.5 / AQI) and pollen for your area from Open-Meteo.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.gvMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    Button {
                        Task { await store.syncEnvironment() }
                    } label: {
                        HStack(spacing: 5) {
                            if store.isSyncingEnvironment {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "cloud.sun.fill")
                            }
                            Text(store.isSyncingEnvironment ? "Loading…" : "Load environment")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.gvGreen)
                    .foregroundStyle(Color.gvInk)
                    .controlSize(.small)
                    .disabled(store.isSyncingEnvironment)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.gvSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }
}

// MARK: - Trends section: Environment & Air

struct EnvironmentSection: View {
    @EnvironmentObject private var store: AppStore
    let trendRangeDays: Int
    @State private var insightTarget: AnalysisTarget?

    private var allDays: [EnvironmentDay] { store.environment?.days ?? [] }
    private var pollenAvailable: Bool { store.environment?.pollenAvailable ?? false }

    private var slicedDays: [EnvironmentDay] {
        let days = allDays
        guard trendRangeDays > 0, trendRangeDays < AppStore.allRangeDays else { return days }
        guard let latestText = days.last?.date,
              let latest = Format.parseDay(latestText),
              let cutoff = Calendar.current.date(byAdding: .day, value: -(trendRangeDays - 1), to: latest) else {
            return days
        }
        return days.filter { row in
            guard let day = Format.parseDay(row.date) else { return false }
            return day >= cutoff
        }
    }

    private var rangeLabel: String {
        trendRangeDays >= AppStore.allRangeDays ? "all history" : "last \(AppStore.rangeLabel(trendRangeDays))"
    }

    var body: some View {
        let days = slicedDays
        let latest = days.last ?? store.environment?.latest
        let correlations = store.environment?.correlations ?? []
        let locationName = store.environment?.location?.name
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 5) {
                    Text("Environment & Air")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.gvText)
                    MetricInfoButton(key: "environment", size: 11)
                }
                if let locationName, !locationName.isEmpty {
                    Text("· \(locationName)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.gvMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button {
                    insightTarget = AnalysisTarget(
                        scope: "trend",
                        focus: "environment",
                        days: trendRangeDays,
                        title: "Environment & Air Quality",
                        subtitle: "Environment & Air · \(rangeLabel) (\(days.count) days)"
                    )
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9, weight: .semibold))
                        Text("Analyze")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Color.gvGreen)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.gvGreen.opacity(0.12)))
                    .overlay(Capsule().stroke(Color.gvGreen.opacity(0.3), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(days.isEmpty)
                .help("Analyze environment vs recovery with AI")
            }
            if store.environment?.latest == nil {
                Text("No environment data yet — press Refresh on the Today tab's Environment card (or the button below) to load weather and air quality from Open-Meteo.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.gvMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            } else {
                if let latest {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 112), spacing: 8, alignment: .leading)],
                        alignment: .leading,
                        spacing: 8
                    ) {
                        ForEach(Array(environmentTiles(for: latest, pollenAvailable: pollenAvailable).enumerated()), id: \.offset) { _, tile in
                            tile
                        }
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    environmentChartCard(
                        title: "PM2.5 & Stress",
                        subtitle: "Daily mean PM2.5 (µg/m³, bars) vs average stress (0–100, line)",
                        infoKey: "pm25"
                    ) {
                        PollutantStressChart(days: days, envKey: "pm25", envLabel: "PM2.5 (µg/m³)", envColor: .gvAmber)
                    }
                    correlationsCard(correlations)
                }
                if pollenAvailable {
                    environmentChartCard(
                        title: "Pollen & Stress",
                        subtitle: "Daily pollen index (bars) vs average stress (0–100, line)",
                        infoKey: "pollen"
                    ) {
                        PollutantStressChart(days: days, envKey: "pollen_index", envLabel: "Pollen index", envColor: .gvGreen)
                    }
                }
            }
        }
        .sheet(item: $insightTarget) { target in
            AIAnalysisSheet(target: target)
                .environmentObject(store)
        }
    }

    // MARK: Cards

    private func environmentChartCard<Content: View>(
        title: String,
        subtitle: String,
        infoKey: String?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.gvText)
                    if let infoKey {
                        MetricInfoButton(key: infoKey, size: 10)
                    }
                    Spacer(minLength: 0)
                }
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(2)
            }
            content()
                .frame(height: 190)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.gvSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    private func correlationsCard(_ correlations: [EnvironmentCorrelation]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text("How It Tracks With Your Body")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.gvText)
                    MetricInfoButton(key: "environment", size: 10)
                    Spacer(minLength: 0)
                }
                Text("Same-day Pearson correlation (r) against your own history — exploratory, not causal")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(2)
            }
            if correlations.isEmpty {
                Text("Not enough overlapping environment and health days yet (needs ~8 days).")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(correlations.prefix(4))) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.gvText)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(correlationBadge(item))
                                    .font(.system(size: 9.5, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(correlationColor(item.r))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(correlationColor(item.r).opacity(0.12), in: Capsule())
                            }
                            if let text = item.text, !text.isEmpty {
                                Text(text)
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color.gvMuted)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                if let note = store.environment?.pollenNote, !pollenAvailable {
                    Text(note)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.gvMuted.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.gvSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    private func correlationBadge(_ item: EnvironmentCorrelation) -> String {
        let r = item.r ?? 0
        return String(format: "r %@%.2f · n %d", r >= 0 ? "+" : "−", abs(r), item.n ?? 0)
    }

    private func correlationColor(_ r: Double?) -> Color {
        guard let r else { return .gvMuted }
        let magnitude = abs(r)
        if magnitude >= 0.5 { return .gvRose }
        if magnitude >= 0.3 { return .gvAmber }
        return .gvMuted
    }

}

// MARK: - PM2.5 / Pollen vs Stress chart

private struct PollutantStressChart: View {
    let days: [EnvironmentDay]
    let envKey: String
    let envLabel: String
    let envColor: Color

    private struct Point: Identifiable {
        let id = UUID()
        let date: Date
        let value: Double
    }

    private func envValue(_ day: EnvironmentDay) -> Double? {
        switch envKey {
        case "pm25": return day.pm25
        case "pollen_index": return day.pollenIndex
        case "us_aqi": return day.usAqi
        default: return nil
        }
    }

    private var envPoints: [Point] {
        days.compactMap { day in
            guard let date = Format.parseDay(day.date), let value = envValue(day) else { return nil }
            return Point(date: date, value: value)
        }
    }

    private var stressPoints: [Point] {
        days.compactMap { day in
            guard let date = Format.parseDay(day.date), let stress = day.stressAvg else { return nil }
            return Point(date: date, value: Double(stress))
        }
    }

    var body: some View {
        if envPoints.isEmpty && stressPoints.isEmpty {
            Text("No data in this range")
                .font(.system(size: 12))
                .foregroundStyle(Color.gvMuted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Chart {
                ForEach(envPoints) { point in
                    BarMark(
                        x: .value("Day", point.date, unit: .day),
                        y: .value("Value", point.value)
                    )
                    .foregroundStyle(by: .value("Metric", envLabel))
                    .cornerRadius(2)
                    .opacity(0.75)
                }
                ForEach(stressPoints) { point in
                    LineMark(
                        x: .value("Day", point.date, unit: .day),
                        y: .value("Score", point.value)
                    )
                    .foregroundStyle(by: .value("Metric", "Stress avg"))
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .symbol(by: .value("Metric", "Stress avg"))
                    .symbolSize(18)
                }
            }
            .chartForegroundStyleScale([
                envLabel: envColor,
                "Stress avg": Color.gvRose
            ])
            .chartLegend(position: .top, alignment: .trailing, spacing: 8)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.04))
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                        .font(.system(size: 10))
                        .foregroundStyle(Color.gvMuted)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                    AxisValueLabel()
                        .font(.system(size: 10))
                        .foregroundStyle(Color.gvMuted)
                }
            }
        }
    }
}
