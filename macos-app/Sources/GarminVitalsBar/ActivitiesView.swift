// ActivitiesView.swift
// Activities tab: activity-type tabs (All, Running, Tennis, Padel, Strength,
// Swimming, Walking, ...), a per-type analysis summary, breakdown cards for all
// types, session charts, on-demand AI activity analysis and the filtered list.

import SwiftUI
import Charts

struct ActivitiesView: View {
    @EnvironmentObject private var store: AppStore
    @State private var selectedKey: String = "all"
    @State private var insightTarget: AnalysisTarget?
    @State private var detailActivity: ActivityRecord?

    // MARK: Models

    private struct Group: Identifiable {
        let key: String
        let label: String
        let activities: [ActivityRecord] // newest first
        var id: String { key }
    }

    private struct Stats {
        let count: Int
        let totalDistanceM: Double
        let totalDurationSec: Double
        let totalCalories: Double
        let totalElevationM: Double
        let avgHr: Double?
        let avgSessionDurationSec: Double?
        let avgDistanceM: Double?
        let avgPaceSecPerKm: Double?
        let longestDistanceM: Double?
        let firstDate: String?
        let lastDate: String?
    }

    private struct StatTile: Identifiable {
        let id = UUID()
        let label: String
        let value: String
        let infoKey: String
        let tint: Color
    }

    private struct SessionPoint: Identifiable {
        let id: String
        let date: Date
        let durationMin: Double
        let avgHr: Double?
    }

    // MARK: Data

    private var groups: [Group] {
        var byKey: [String: [ActivityRecord]] = [:]
        for activity in store.activities {
            let key = ActivityCategory.key(for: activity.activityType)
            byKey[key, default: []].append(activity)
        }
        return byKey.map { key, rows in
            Group(
                key: key,
                label: ActivityCategory.label(for: key),
                activities: rows.sorted { $0.startTime > $1.startTime }
            )
        }
        .sorted { lhs, rhs in
            if lhs.activities.count != rhs.activities.count {
                return lhs.activities.count > rhs.activities.count
            }
            return lhs.label < rhs.label
        }
    }

    private var allGroup: Group {
        Group(
            key: "all",
            label: "All",
            activities: store.activities.sorted { $0.startTime > $1.startTime }
        )
    }

    private var selectedGroup: Group {
        if selectedKey == "all" { return allGroup }
        return groups.first(where: { $0.key == selectedKey }) ?? allGroup
    }

    private var typeKeys: [String] { ["all"] + groups.map(\.key) }

    private func typeLabel(_ key: String) -> String {
        if key == "all" { return "All" }
        return groups.first(where: { $0.key == key })?.label ?? ActivityCategory.label(for: key)
    }

    private func categoryIcon(_ key: String) -> String {
        switch key {
        case "running": return "figure.run"
        case "tennis", "padel": return "tennis.racket"
        case "strength": return "dumbbell.fill"
        case "swimming": return "figure.pool.swim"
        case "walking", "hiking": return "figure.walk"
        case "cycling": return "figure.outdoor.cycle"
        default: return "figure.mixed.cardio"
        }
    }

    private func categoryTint(_ key: String) -> Color {
        switch key {
        case "running": return .gvGreen
        case "tennis": return .gvAmber
        case "padel": return .gvViolet
        case "strength": return .gvRose
        case "swimming": return .gvSky
        case "walking", "hiking": return .gvSky
        case "cycling": return .gvAmber
        default: return .gvMuted
        }
    }

    // MARK: Stats + formatting

    private func stats(for group: Group) -> Stats {
        let rows = group.activities
        let count = rows.count
        let totalDist = rows.compactMap(\.distanceM).reduce(0, +)
        let totalDur = rows.compactMap(\.durationSec).reduce(0, +)
        let totalCal = Double(rows.compactMap(\.calories).reduce(0, +))
        let totalElev = rows.compactMap(\.elevationGainM).reduce(0, +)
        let avgHrs = rows.compactMap(\.avgHr).map(Double.init)
        let distances = rows.compactMap(\.distanceM)
        let dates = rows.map(\.date).sorted()
        let paceRelevant = ["running", "walking", "hiking"].contains(group.key)
        let avgPace: Double? = (paceRelevant && totalDist > 500 && totalDur > 0)
            ? totalDur / (totalDist / 1000.0)
            : nil
        return Stats(
            count: count,
            totalDistanceM: totalDist,
            totalDurationSec: totalDur,
            totalCalories: totalCal,
            totalElevationM: totalElev,
            avgHr: avgHrs.isEmpty ? nil : avgHrs.reduce(0, +) / Double(avgHrs.count),
            avgSessionDurationSec: count > 0 ? totalDur / Double(count) : nil,
            avgDistanceM: (count > 0 && totalDist > 0) ? totalDist / Double(count) : nil,
            avgPaceSecPerKm: avgPace,
            longestDistanceM: distances.max(),
            firstDate: dates.first,
            lastDate: dates.last
        )
    }

    private func km(_ meters: Double) -> String {
        String(format: "%.2f km", meters / 1000.0)
    }

    private func dateRangeText(_ s: Stats) -> String {
        guard let first = s.firstDate, let last = s.lastDate else { return "No dates" }
        if first == last { return Format.shortDate(day: first) }
        return "\(Format.shortDate(day: first)) – \(Format.shortDate(day: last))"
    }

    private func summaryTiles(for group: Group, _ s: Stats) -> [StatTile] {
        var tiles: [StatTile] = [
            StatTile(label: "Sessions", value: Format.intText(s.count), infoKey: "activity_sessions", tint: .gvGreen),
            StatTile(label: "Total Distance", value: s.totalDistanceM > 0 ? km(s.totalDistanceM) : "—", infoKey: "activity_distance", tint: .gvSky),
            StatTile(label: "Total Time", value: Format.hoursMinutes(fromSeconds: Int(s.totalDurationSec.rounded())), infoKey: "activity_duration", tint: .gvIndigo),
            StatTile(label: "Active Calories", value: "\(Format.intText(Int(s.totalCalories.rounded()))) kcal", infoKey: "activity_calories", tint: .gvAmber),
        ]
        if let avgSession = s.avgSessionDurationSec, avgSession > 0 {
            tiles.append(StatTile(label: "Avg Session", value: Format.hoursMinutes(fromSeconds: Int(avgSession.rounded())), infoKey: "activity_duration", tint: .gvIndigo))
        }
        if let avgHr = s.avgHr {
            tiles.append(StatTile(label: "Avg HR", value: "\(Format.doubleText(avgHr, digits: 0)) bpm", infoKey: "activity_avg_hr", tint: .gvRose))
        }
        if let pace = s.avgPaceSecPerKm, let text = Format.pace(pace) {
            tiles.append(StatTile(label: "Avg Pace", value: "\(text) /km", infoKey: "activity_pace", tint: .gvGreen))
        }
        if let avgDistance = s.avgDistanceM, avgDistance > 0 {
            tiles.append(StatTile(label: "Avg Distance", value: km(avgDistance), infoKey: "activity_distance", tint: .gvViolet))
        }
        if let longest = s.longestDistanceM, longest > 0 {
            tiles.append(StatTile(label: "Longest Session", value: km(longest), infoKey: "activity_distance", tint: .gvViolet))
        }
        if s.totalElevationM > 0 {
            tiles.append(StatTile(label: "Elevation Gain", value: String(format: "↑ %.0f m", s.totalElevationM), infoKey: "activity_elevation", tint: .gvSky))
        }
        return tiles
    }

    // MARK: Body

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if store.activities.isEmpty {
                Text("No activities yet — run a Sync to pull them from Garmin Connect.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.gvMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 26)
                    .gvCard()
            } else {
                typeTabs
                summaryCard(for: selectedGroup)
                if selectedKey == "all" || selectedKey == "running" {
                    BestEffortsCard { activity in
                        detailActivity = activity
                    }
                }
                if selectedKey == "all" {
                    breakdownCard(groups)
                }
                sessionCharts(for: selectedGroup)
                aiAnalysisCard(for: selectedGroup)
                sessionsList(for: selectedGroup)
            }
        }
        .onChange(of: store.activities.count) { _, _ in
            if selectedKey != "all", !groups.contains(where: { $0.key == selectedKey }) {
                selectedKey = "all"
            }
        }
        .sheet(item: $insightTarget) { target in
            AIAnalysisSheet(target: target)
                .environmentObject(store)
        }
        .sheet(item: $detailActivity) { activity in
            ActivityDetailView(activity: activity)
                .environmentObject(store)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            HStack(spacing: 5) {
                Text("Activity Analysis")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.gvText)
                MetricInfoButton(key: "activity_analysis", size: 11)
            }
            Spacer()
            if !store.activities.isEmpty {
                let allStats = stats(for: allGroup)
                Text("\(store.activities.count) sessions · \(groups.count) type\(groups.count == 1 ? "" : "s") · \(dateRangeText(allStats))")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.gvMuted)
            }
        }
    }

    // MARK: Type tabs

    private var typeTabs: some View {
        HStack(spacing: 6) {
            ChoiceTabs(selection: $selectedKey, options: typeKeys, label: { typeLabel($0) })
            Spacer(minLength: 0)
            if let total = store.activities.first?.date, let first = store.activities.last?.date, first != total {
                Text("Newest first")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.gvMuted.opacity(0.8))
            }
        }
    }

    // MARK: Summary card

    private func summaryCard(for group: Group) -> some View {
        let s = stats(for: group)
        let loading = store.activityAnalysisLoadingKey == group.key
        let hasResult = store.activityAnalyses[group.key] != nil
        let tiles = summaryTiles(for: group, s)
        let buttonTitle: String = {
            if loading { return "Analyzing…" }
            if !store.chatConfigured { return "Connect OpenCode Go" }
            return hasResult ? "Re-analyze" : "Analyze with AI"
        }()
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.key == "all" ? "All Activities" : "\(group.label) Analysis")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.gvText)
                    Text("\(s.count) session\(s.count == 1 ? "" : "s") · \(dateRangeText(s))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.gvMuted)
                }
                Spacer(minLength: 8)
                Button {
                    Task { await store.analyzeActivities(categoryKey: group.key) }
                } label: {
                    HStack(spacing: 5) {
                        if loading {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "sparkles")
                        }
                        Text(buttonTitle)
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.gvGreen)
                .foregroundStyle(Color.gvInk)
                .disabled(store.activityAnalysisLoadingKey != nil)
                .help(
                    store.chatConfigured
                        ? "Ask your AI model to analyze these \(group.label) sessions"
                        : "Connect OpenCode Go to analyze your activities"
                )
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 136), spacing: 9, alignment: .leading)],
                alignment: .leading,
                spacing: 9
            ) {
                ForEach(tiles) { tile in
                    statTile(tile)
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

    private func statTile(_ tile: StatTile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 3) {
                Text(tile.label.uppercased())
                    .font(.system(size: 8.5, weight: .bold))
                    .tracking(0.55)
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                MetricInfoButton(key: tile.infoKey, size: 8)
            }
            Text(tile.value)
                .font(.system(size: 14.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(tile.value == "—" ? Color.gvMuted : Color.gvText)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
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
                .stroke(tile.tint.opacity(0.22), lineWidth: 1)
        )
    }

    // MARK: Breakdown by activity type

    private func breakdownCard(_ groups: [Group]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Breakdown by Activity Type")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Spacer()
                Text("\(groups.count) types · tap a card to filter")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.gvMuted)
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 236), spacing: 10, alignment: .top)],
                alignment: .leading,
                spacing: 10
            ) {
                ForEach(groups) { group in
                    let s = stats(for: group)
                    Button {
                        selectedKey = group.key
                    } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                Image(systemName: categoryIcon(group.key))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(categoryTint(group.key))
                                    .frame(width: 24, height: 24)
                                    .background(categoryTint(group.key).opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                Text(group.label)
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundStyle(Color.gvText)
                                Spacer(minLength: 4)
                                Text("\(s.count) session\(s.count == 1 ? "" : "s")")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.gvMuted)
                            }
                            HStack(spacing: 12) {
                                breakdownMetric("Distance", s.totalDistanceM > 0 ? km(s.totalDistanceM) : "—")
                                breakdownMetric("Time", Format.hoursMinutes(fromSeconds: Int(s.totalDurationSec.rounded())))
                                breakdownMetric("Calories", "\(Format.intText(Int(s.totalCalories.rounded()))) kcal")
                            }
                            HStack(spacing: 8) {
                                if let avgHr = s.avgHr {
                                    Text("Avg HR \(Format.doubleText(avgHr, digits: 0)) bpm")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(Color.gvMuted)
                                }
                                if let pace = s.avgPaceSecPerKm, let text = Format.pace(pace) {
                                    Text("· Pace \(text) /km")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(Color.gvMuted)
                                }
                                Spacer(minLength: 0)
                                Text(dateRangeText(s))
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(Color.gvMuted.opacity(0.85))
                                    .lineLimit(1)
                            }
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.black.opacity(0.18))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.gvBorder, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Show \(group.label) analysis")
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

    private func breakdownMetric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased())
                .font(.system(size: 8, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(Color.gvMuted)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Color.gvText.opacity(0.94))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    // MARK: Session charts

    private func sessionPoints(for group: Group) -> [SessionPoint] {
        group.activities.compactMap { activity in
            guard let date = Format.parseISO(activity.startTime),
                  let duration = activity.durationSec, duration > 0 else { return nil }
            return SessionPoint(
                id: activity.activityId,
                date: date,
                durationMin: duration / 60.0,
                avgHr: activity.avgHr.map(Double.init)
            )
        }
        .sorted { $0.date < $1.date }
    }

    @ViewBuilder
    private func sessionCharts(for group: Group) -> some View {
        let points = sessionPoints(for: group)
        if points.count >= 2 {
            let tint = group.key == "all" ? Color.gvSky : categoryTint(group.key)
            HStack(alignment: .top, spacing: 12) {
                activityChartCard(
                    title: "Session Duration",
                    subtitle: "Minutes per \(group.key == "all" ? "activity" : group.label.lowercased() + " session")"
                ) {
                    Chart(points) { point in
                        BarMark(
                            x: .value("Date", point.date, unit: .day),
                            y: .value("Minutes", point.durationMin)
                        )
                        .foregroundStyle(tint.gradient)
                        .cornerRadius(2)
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                            AxisGridLine().foregroundStyle(Color.white.opacity(0.04))
                            AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                                .font(.system(size: 10))
                                .foregroundStyle(Color.gvMuted)
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                            AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                            AxisValueLabel()
                                .font(.system(size: 10))
                                .foregroundStyle(Color.gvMuted)
                        }
                    }
                }
                let hrPoints = points.filter { $0.avgHr != nil }
                if hrPoints.count >= 2 {
                    activityChartCard(
                        title: "Average Heart Rate",
                        subtitle: "Per-session average heart rate (bpm)"
                    ) {
                        Chart(hrPoints) { point in
                            LineMark(
                                x: .value("Date", point.date, unit: .day),
                                y: .value("BPM", point.avgHr ?? 0)
                            )
                            .foregroundStyle(Color.gvRose)
                            .interpolationMethod(.catmullRom)
                            .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                            PointMark(
                                x: .value("Date", point.date, unit: .day),
                                y: .value("BPM", point.avgHr ?? 0)
                            )
                            .foregroundStyle(Color.gvRose)
                            .symbolSize(20)
                        }
                        .chartXAxis {
                            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                                AxisGridLine().foregroundStyle(Color.white.opacity(0.04))
                                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color.gvMuted)
                            }
                        }
                        .chartYAxis {
                            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                                AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                                AxisValueLabel()
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color.gvMuted)
                            }
                        }
                    }
                }
            }
        }
    }

    private func activityChartCard<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.gvText)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(2)
            }
            content()
                .frame(height: 160)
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

    // MARK: AI activity analysis result

    @ViewBuilder
    private func aiAnalysisCard(for group: Group) -> some View {
        let key = group.key
        let loading = store.activityAnalysisLoadingKey == key
        let error = store.activityAnalysisErrors[key]
        let result = store.activityAnalyses[key]
        if loading || error != nil || result != nil {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label("AI Activity Analysis", systemImage: "sparkles")
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color.gvMuted)
                    Spacer()
                    if let result {
                        let meta = [result.provider, result.model].compactMap { $0 }.joined(separator: " · ")
                        if !meta.isEmpty {
                            Text(meta)
                                .font(.system(size: 9.5))
                                .foregroundStyle(Color.gvMuted)
                                .lineLimit(1)
                        }
                    }
                }

                if loading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Analyzing \(group.key == "all" ? "all activities" : group.label) with your AI model…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.gvMuted)
                    }
                    .padding(.vertical, 6)
                } else if let error, !error.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.gvRose)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Try Again") {
                            Task { await store.analyzeActivities(categoryKey: key) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(store.activityAnalysisLoadingKey != nil)
                    }
                } else if let result, let analysis = result.analysis {
                    if let summary = analysis.summary, !summary.isEmpty {
                        Text(summary)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.gvText.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let observations = analysis.observations, !observations.isEmpty {
                        bulletBlock("Observations", observations, tint: .gvSky)
                    }
                    if let recommendations = analysis.recommendations, !recommendations.isEmpty {
                        bulletBlock("Suggestions", recommendations, tint: .gvGreen)
                    }
                    Text("Generated from your local \(group.key == "all" ? "activity archive" : group.label.lowercased() + " sessions") by OpenCode Go · informational only, not medical advice.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.gvMuted)
                        .fixedSize(horizontal: false, vertical: true)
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

    private func bulletBlock(_ title: String, _ items: [String], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold))
                .tracking(0.7)
                .foregroundStyle(Color.gvMuted)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 7) {
                    Circle()
                        .fill(tint)
                        .frame(width: 5, height: 5)
                        .padding(.top, 4)
                    Text(item)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.gvText.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.black.opacity(0.16))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    // MARK: Sessions list

    /// Stored conditions (incl. heat-adjusted pace) for an activity, if environment sync has run.
    private func weatherFor(_ activity: ActivityRecord) -> ActivityWeather? {
        store.environment?.activityWeather?.first(where: { $0.activityId == activity.activityId })?.weather
    }

    private func sessionsList(for group: Group) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(group.key == "all" ? "All Sessions" : "\(group.label) Sessions")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Spacer()
                Text("\(group.activities.count) recorded")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.gvMuted)
            }
            VStack(spacing: 0) {
                ForEach(Array(group.activities.enumerated()), id: \.element.id) { index, activity in
                    ActivityRow(
                        activity: activity,
                        weather: weatherFor(activity),
                        onOpen: { detailActivity = activity },
                        onAnalyze: {
                            insightTarget = AnalysisTarget(
                                scope: "activity",
                                focus: "session",
                                days: 0,
                                activityId: activity.activityId,
                                title: activity.name ?? "Activity",
                                subtitle: "\(Format.shortDate(day: activity.date)) · \(ActivityCategory.label(for: ActivityCategory.key(for: activity.activityType))) · single session analysis"
                            )
                        }
                    )
                    if index < group.activities.count - 1 {
                        Divider()
                            .overlay(Color.gvBorder)
                            .padding(.leading, 52)
                    }
                }
            }
            .gvCard(padding: 6, cornerRadius: 16)
        }
    }
}
