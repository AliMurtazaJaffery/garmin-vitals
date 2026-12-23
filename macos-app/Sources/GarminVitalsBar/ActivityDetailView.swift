// ActivityDetailView.swift
// Detail sheet for one activity: GPS route map (MapKit), splits/laps with a
// speed-per-lap chart, heart-rate zone breakdown and weather/air context with a
// heat-adjusted pace estimate.

import SwiftUI
import Charts
import MapKit

struct ActivityDetailView: View {
    let activity: ActivityRecord
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var insightTarget: AnalysisTarget?

    private var detail: ActivityDetailResponse? { store.activityDetails[activity.activityId] }
    private var isLoading: Bool {
        store.activityDetailLoadingId == activity.activityId && detail == nil
    }
    private var errorText: String? { store.activityDetailErrors[activity.activityId] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Color.gvBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statTiles
                    if let errorText, !errorText.isEmpty {
                        banner(errorText, tint: .gvRose, icon: "exclamationmark.triangle.fill")
                    }
                    if let detail {
                        if detail.hasDetails != true {
                            detailsMissingCard
                        }
                        weatherCard(detail.weather)
                        mapCard(detail)
                        splitsCard(detail.splits)
                        hrZonesCard(detail.hrZones)
                    } else if isLoading {
                        loadingCard
                    } else {
                        detailsMissingCard
                    }
                }
                .padding(18)
            }
        }
        .frame(width: 800, height: 760)
        .background(Color.gvBackground)
        .preferredColorScheme(.dark)
        .task(id: activity.activityId) {
            await store.loadActivityDetail(activityId: activity.activityId)
        }
        .sheet(item: $insightTarget) { target in
            AIAnalysisSheet(target: target)
                .environmentObject(store)
        }
    }

    // MARK: Header

    private var style: (icon: String, label: String, tint: Color) {
        switch ActivityCategory.key(for: activity.activityType) {
        case "running": return ("figure.run", "Running", .gvGreen)
        case "tennis": return ("tennis.racket", "Tennis", .gvAmber)
        case "padel": return ("tennis.racket", "Padel", .gvViolet)
        case "strength": return ("dumbbell.fill", "Strength", .gvRose)
        case "swimming": return ("figure.pool.swim", "Swimming", .gvSky)
        case "walking": return ("figure.walk", "Walking", .gvSky)
        case "cycling": return ("figure.outdoor.cycle", "Cycling", .gvAmber)
        default: return ("heart.fill", ActivityCategory.label(for: ActivityCategory.key(for: activity.activityType)), .gvMuted)
        }
    }

    private var header: some View {
        let style = self.style
        return HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(style.tint.opacity(0.14))
                    .frame(width: 38, height: 38)
                Image(systemName: style.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(style.tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(activity.name ?? "Activity")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.gvText)
                        .lineLimit(1)
                    MetricInfoButton(key: "activity_map", size: 11)
                }
                let timeText = Format.timeOfDay(fromISO: activity.startTime).map { " · \($0)" } ?? ""
                Text("\(Format.dayTitle(day: activity.date))\(timeText) · \(style.label)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
            }
            Spacer(minLength: 8)
            Button {
                Task { await store.syncActivityDetails() }
            } label: {
                HStack(spacing: 4) {
                    if store.isSyncingDetails {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.down.circle")
                    }
                    Text(store.isSyncingDetails ? "Syncing…" : "Sync details")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.isSyncingDetails)
            .help("Fetch maps, splits and HR zones for activities missing them (uses your Garmin connection)")

            Button {
                insightTarget = AnalysisTarget(
                    scope: "activity",
                    focus: "session",
                    days: 0,
                    activityId: activity.activityId,
                    title: activity.name ?? "Activity",
                    subtitle: "\(Format.shortDate(day: activity.date)) · \(style.label) · single session analysis"
                )
            } label: {
                Label("Analyze", systemImage: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Analyze this session with AI")

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut(.cancelAction)
            .help("Close")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    // MARK: Tiles

    private var statTiles: some View {
        let weather = detail?.weather
        let tiles: [(String, String, String, Color)] = [
            ("Distance", activity.distanceM.map { String(format: "%.2f km", $0 / 1000.0) } ?? "—", "activity_distance", .gvSky),
            ("Duration", Format.duration(activity.durationSec), "activity_duration", .gvIndigo),
            ("Avg Pace", Format.pace(activity.avgPaceSecPerKm).map { "\($0) /km" } ?? "—", "activity_pace", .gvGreen),
            ("Avg HR", activity.avgHr.map { "\($0) bpm" } ?? "—", "activity_avg_hr", .gvRose),
            ("Max HR", activity.maxHr.map { "\($0) bpm" } ?? "—", "activity_max_hr", .gvRose),
            ("Calories", activity.calories.map { "\($0) kcal" } ?? "—", "activity_calories", .gvAmber),
            ("Elev Gain", activity.elevationGainM.map { String(format: "↑ %.0f m", $0) } ?? "—", "activity_elevation", .gvSky),
            ("Temp", weather?.temperatureC.map { String(format: "%.0f°C", $0) } ?? "—", "temperature", .gvAmber),
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 3) {
                        Text(tile.0.uppercased())
                            .font(.system(size: 8.5, weight: .bold))
                            .tracking(0.5)
                            .foregroundStyle(Color.gvMuted)
                        MetricInfoButton(key: tile.2, size: 8)
                    }
                    Text(tile.1)
                        .font(.system(size: 14, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(tile.1 == "—" ? Color.gvMuted : Color.gvText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.18)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(tile.3.opacity(0.22), lineWidth: 1))
            }
        }
    }

    // MARK: Small states

    private var loadingCard: some View {
        HStack(spacing: 9) {
            ProgressView().controlSize(.small)
            Text("Loading map, splits and HR zones…")
                .font(.system(size: 12))
                .foregroundStyle(Color.gvMuted)
        }
        .gvCard()
    }

    private var detailsMissingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "map")
                    .foregroundStyle(Color.gvGreen)
                Text("Maps, splits & HR zones not synced yet")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.gvText)
            }
            Text("Garmin Connect stores the GPS track, laps and heart-rate zones per activity. Fetch them once with your server's Garmin login — they are then kept in the archive on your server.")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.gvMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await store.syncActivityDetails() }
            } label: {
                HStack(spacing: 5) {
                    if store.isSyncingDetails {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.down.circle")
                    }
                    Text(store.isSyncingDetails ? "Syncing from Garmin…" : "Sync activity details from Garmin")
                        .font(.system(size: 11.5, weight: .semibold))
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.gvGreen)
            .foregroundStyle(Color.gvInk)
            .controlSize(.small)
            .disabled(store.isSyncingDetails)
        }
        .gvCard()
    }

    private func banner(_ text: String, tint: Color, icon: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .font(.system(size: 11, weight: .semibold))
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(Color.gvText.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(tint.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(tint.opacity(0.3), lineWidth: 1))
    }

    private func cardHeader(_ title: String, infoKey: String?, subtitle: String? = nil, trailing: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.gvText)
            if let infoKey {
                MetricInfoButton(key: infoKey, size: 10)
            }
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
            }
        }
    }

    // MARK: Weather context

    @ViewBuilder
    private func weatherCard(_ weather: ActivityWeather?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            cardHeader("Conditions", infoKey: "weather_adjusted_pace", subtitle: "Open-Meteo at activity time")
            if let weather {
                let aqiValue = weather.usAqi ?? weather.europeanAqi
                let tiles: [(String, String, String?, Color)] = {
                    var items: [(String, String, String?, Color)] = [
                        ("Feels like", EnvironmentFormat.tempText(weather.apparentTemperatureC), "apparent_temp", .gvAmber),
                        ("Humidity", weather.humidityPct.map { String(format: "%.0f%%", $0) } ?? "—", "humidity", .gvSky),
                        ("Wind", weather.windSpeedKmh.map { String(format: "%.1f km/h", $0) } ?? "—", "wind", .gvSky),
                        ("US AQI", aqiValue.map { String(format: "%.0f", $0) } ?? "—", "us_aqi", EnvironmentFormat.aqiColor(aqiValue)),
                        ("PM2.5", weather.pm25.map { String(format: "%.1f µg/m³", $0) } ?? "—", "pm25", .gvMuted),
                    ]
                    if let pollen = weather.pollenIndex, pollen > 0 {
                        items.append(("Pollen", String(format: "%.1f", pollen), "pollen", .gvGreen))
                    }
                    return items
                }()
                HStack(spacing: 10) {
                    HStack(spacing: 7) {
                        Image(systemName: EnvironmentFormat.weatherSymbol(weather.weatherCode))
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.gvAmber)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(weather.temperatureC.map { String(format: "%.1f°C", $0) } ?? "—")
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Color.gvText)
                            Text(weather.condition ?? "Conditions")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.gvMuted)
                        }
                    }
                    Spacer(minLength: 8)
                    ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 3) {
                                Text(tile.0.uppercased())
                                    .font(.system(size: 8, weight: .bold))
                                    .tracking(0.5)
                                    .foregroundStyle(Color.gvMuted)
                                if let key = tile.2 {
                                    MetricInfoButton(key: key, size: 8)
                                }
                            }
                            Text(tile.1)
                                .font(.system(size: 12, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(tile.3 == .gvMuted ? Color.gvText.opacity(0.92) : tile.3)
                                .lineLimit(1)
                        }
                    }
                }
                if let penalty = weather.heatPenaltyPct, let adjusted = weather.adjustedPaceSecPerKm,
                   let adjustedText = Format.pace(adjusted) {
                    Divider().overlay(Color.gvBorder)
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "thermometer.sun.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(penalty > 0 ? Color.gvAmber : Color.gvGreen)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text("Weather-adjusted pace")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Color.gvText)
                                MetricInfoButton(key: "weather_adjusted_pace", size: 9)
                                Spacer(minLength: 0)
                                Text("\(adjustedText) /km")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.gvGreen)
                            }
                            Text(penalty > 0
                                 ? String(format: "≈ %.0f%% heat penalty from feels-like %.0f°C — the pace you'd likely have run in ~12°C feel. Rough estimate, not lab-grade.", penalty, weather.apparentTemperatureC ?? weather.temperatureC ?? 0)
                                 : "Cool conditions — little to no heat adjustment applied.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.gvMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                Text("No weather context for this activity yet — press Sync details or Environment refresh.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
            }
        }
        .gvCard()
    }

    // MARK: Map

    @ViewBuilder
    private func mapCard(_ detail: ActivityDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            cardHeader(
                "Route",
                infoKey: "activity_map",
                trailing: detail.track.count >= 2 ? "\(detail.track.count.formatted(.number.grouping(.automatic))) GPS points" : nil
            )
            if detail.track.count >= 2 {
                RouteMapView(track: detail.track)
                    .frame(height: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.gvBorder, lineWidth: 1))
            } else {
                Text("No GPS track for this activity (recorded indoors or without GPS).")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
                    .padding(.vertical, 6)
            }
        }
        .gvCard()
    }

    // MARK: Splits

    @ViewBuilder
    private func splitsCard(_ splits: [ActivitySplit]) -> some View {
        let paced = splits.filter { ($0.paceSecPerKm ?? 0) > 0 }
        let fastestIndex = paced.min(by: { ($0.paceSecPerKm ?? .infinity) < ($1.paceSecPerKm ?? .infinity) })?.index
        VStack(alignment: .leading, spacing: 10) {
            cardHeader(
                "Splits & Laps",
                infoKey: "splits",
                trailing: splits.isEmpty ? nil : "\(splits.count) lap\(splits.count == 1 ? "" : "s")"
            )
            if splits.isEmpty {
                Text("No lap data for this activity.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
            } else {
                if paced.count >= 2 {
                    Chart(paced) { split in
                        BarMark(
                            x: .value("Lap", split.index),
                            y: .value("Speed", 3600.0 / (split.paceSecPerKm ?? 1))
                        )
                        .foregroundStyle(split.index == fastestIndex ? Color.gvGreen : Color.gvSky.opacity(0.75))
                        .cornerRadius(3)
                    }
                    .chartXAxis {
                        AxisMarks(values: paced.map(\.index)) { value in
                            AxisValueLabel {
                                if let index = value.as(Int.self) {
                                    Text("L\(index)")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(Color.gvMuted)
                                }
                            }
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                            AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                            AxisValueLabel()
                                .font(.system(size: 9.5))
                                .foregroundStyle(Color.gvMuted)
                        }
                    }
                    .frame(height: 110)
                    Text("Speed per lap (km/h) — taller bars are faster; green marks your fastest lap.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.gvMuted)
                }
                VStack(spacing: 0) {
                    splitHeaderRow
                    ForEach(splits) { split in
                        splitRow(split, isFastest: split.index == fastestIndex && paced.count >= 2)
                        if split.id != splits.last?.id {
                            Divider().overlay(Color.gvBorder.opacity(0.6))
                        }
                    }
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.16)))
            }
        }
        .gvCard()
    }

    private var splitHeaderRow: some View {
        HStack(spacing: 6) {
            Text("LAP").frame(width: 34, alignment: .leading)
            Text("DIST").frame(width: 58, alignment: .trailing)
            Text("TIME").frame(width: 58, alignment: .trailing)
            Text("PACE").frame(width: 66, alignment: .trailing)
            Text("AVG HR").frame(width: 52, alignment: .trailing)
            Text("MAX HR").frame(width: 52, alignment: .trailing)
            Text("ELEV").frame(width: 52, alignment: .trailing)
            Text("CAL").frame(width: 44, alignment: .trailing)
            Spacer(minLength: 0)
        }
        .font(.system(size: 8.5, weight: .bold))
        .tracking(0.6)
        .foregroundStyle(Color.gvMuted.opacity(0.85))
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private func splitRow(_ split: ActivitySplit, isFastest: Bool) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Circle()
                    .fill(isFastest ? Color.gvGreen : Color.clear)
                    .frame(width: 5, height: 5)
                Text("\(split.index)")
            }
            .frame(width: 34, alignment: .leading)
            Text(split.distanceM.map { String(format: "%.2f km", $0 / 1000.0) } ?? "—")
                .frame(width: 58, alignment: .trailing)
            Text(Format.duration(split.durationSec))
                .frame(width: 58, alignment: .trailing)
            Text(Format.pace(split.paceSecPerKm).map { "\($0) /km" } ?? "—")
                .foregroundStyle(isFastest ? Color.gvGreen : Color.gvText.opacity(0.92))
                .frame(width: 66, alignment: .trailing)
            Text(split.avgHr.map { "\($0)" } ?? "—")
                .frame(width: 52, alignment: .trailing)
            Text(split.maxHr.map { "\($0)" } ?? "—")
                .frame(width: 52, alignment: .trailing)
            Text(split.elevationGainM.map { String(format: "↑%.0f m", $0) } ?? "—")
                .frame(width: 52, alignment: .trailing)
            Text(split.calories.map { String(format: "%.0f", $0) } ?? "—")
                .frame(width: 44, alignment: .trailing)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(Color.gvText.opacity(0.92))
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
    }

    // MARK: HR zones

    @ViewBuilder
    private func hrZonesCard(_ zones: [ActivityHRZone]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            cardHeader("Heart Rate Zones", infoKey: "hr_zones", subtitle: "time in zone from Garmin")
            if zones.isEmpty {
                Text("No heart-rate zone data for this activity.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
            } else {
                GeometryReader { geometry in
                    HStack(spacing: 2) {
                        ForEach(zones) { zone in
                            let width = max(2, geometry.size.width * CGFloat((zone.percent ?? 0) / 100.0))
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(EnvironmentFormat.zoneColor(zone.zone))
                                .frame(width: width)
                        }
                    }
                }
                .frame(height: 12)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                VStack(spacing: 6) {
                    ForEach(zones) { zone in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(EnvironmentFormat.zoneColor(zone.zone))
                                .frame(width: 8, height: 8)
                            Text(zone.label ?? "Z\(zone.zone)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color.gvText.opacity(0.92))
                                .frame(width: 96, alignment: .leading)
                            Text(EnvironmentFormat.zoneRange(low: zone.lowBpm, high: zone.highBpm))
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.gvMuted)
                                .frame(width: 92, alignment: .leading)
                            Spacer(minLength: 4)
                            Text(Format.duration(zone.seconds))
                                .font(.system(size: 11.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Color.gvText.opacity(0.92))
                                .frame(width: 58, alignment: .trailing)
                            Text(String(format: "%.0f%%", zone.percent ?? 0))
                                .font(.system(size: 10.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Color.gvMuted)
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .gvCard()
    }
}

// MARK: - Route map (MapKit)

private struct RouteMapView: View {
    let track: [[Double]]

    private var coordinates: [CLLocationCoordinate2D] {
        track.compactMap { pair in
            guard pair.count >= 2 else { return nil }
            return CLLocationCoordinate2D(latitude: pair[0], longitude: pair[1])
        }
    }

    private var region: MKCoordinateRegion {
        let coords = coordinates
        guard let first = coords.first else {
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 0, longitude: 0),
                span: MKCoordinateSpan(latitudeDelta: 1, longitudeDelta: 1)
            )
        }
        var minLat = first.latitude, maxLat = first.latitude
        var minLon = first.longitude, maxLon = first.longitude
        for coord in coords {
            minLat = min(minLat, coord.latitude)
            maxLat = max(maxLat, coord.latitude)
            minLon = min(minLon, coord.longitude)
            maxLon = max(maxLon, coord.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.004, (maxLat - minLat) * 1.3),
            longitudeDelta: max(0.004, (maxLon - minLon) * 1.3)
        )
        return MKCoordinateRegion(center: center, span: span)
    }

    var body: some View {
        let coords = coordinates
        if coords.count >= 2 {
            Map(initialPosition: .region(region)) {
                MapPolyline(coordinates: coords)
                    .stroke(
                        Color.gvGreen,
                        style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round)
                    )
                if let start = coords.first {
                    Annotation("Start", coordinate: start) {
                        mapDot(color: .gvGreen, symbol: "play.fill")
                    }
                }
                if let finish = coords.last {
                    Annotation("Finish", coordinate: finish) {
                        mapDot(color: .gvRose, symbol: "flag.fill")
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted))
        } else {
            EmptyView()
        }
    }

    private func mapDot(color: Color, symbol: String) -> some View {
        ZStack {
            Circle()
                .fill(color)
                .frame(width: 22, height: 22)
                .overlay(Circle().stroke(Color.black.opacity(0.55), lineWidth: 1.5))
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.8))
        }
    }
}
