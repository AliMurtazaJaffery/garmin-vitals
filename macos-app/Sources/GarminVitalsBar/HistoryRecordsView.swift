// HistoryRecordsView.swift
// "History & Records" dashboard section: local archive totals, Garmin personal
// records, race predictions and body composition / weight history.

import SwiftUI

struct HistoryArchiveView: View {
    @EnvironmentObject private var store: AppStore
    @State private var insightTarget: AnalysisTarget?

    private var sectionHeaderTrailing: String {
        guard let archive = store.insights?.archive else { return "" }
        let start = archive.firstDate.map { Format.shortDate(day: $0) } ?? "—"
        let end = archive.lastDate.map { Format.shortDate(day: $0) } ?? "—"
        return "\(start) → \(end) · \(archive.totalDays ?? 0) days stored locally"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("History & Records")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Button {
                    insightTarget = AnalysisTarget(
                        scope: "history",
                        focus: "all",
                        days: 0,
                        title: "History & Records",
                        subtitle: "All-time archive, personal records, race predictions & weight"
                    )
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Analyze Archive")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.gvGreen)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.gvGreen.opacity(0.12)))
                    .overlay(Capsule().stroke(Color.gvGreen.opacity(0.3), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Analyze your all-time archive with AI")
                Spacer()
                if !sectionHeaderTrailing.isEmpty {
                    Text(sectionHeaderTrailing)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.gvMuted)
                }
            }

            if let insights = store.insights {
                content(insights)
            } else {
                Text("No archive summary yet — Sync or backfill history in Settings.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.gvMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 26)
                    .gvCard()
            }
        }
        .sheet(item: $insightTarget) { target in
            AIAnalysisSheet(target: target)
                .environmentObject(store)
        }
    }

    @ViewBuilder
    private func content(_ insights: InsightsResponse) -> some View {
        let archive = insights.archive
        let days = archive.totalDays ?? 0
        let totalDistanceKm = (archive.totalDistanceM ?? 0) / 1000.0
        let activityDistanceKm = (archive.totalActivityDistanceM ?? 0) / 1000.0
        let totalActivities = archive.totalActivities ?? 0
        let sleepNights = archive.sleepNights ?? 0
        let avgSleepSec = sleepNights > 0 ? (archive.totalSleepSec ?? 0) / Double(sleepNights) : 0
        let trained = Format.hoursMinutes(fromSeconds: archive.totalActivityDurationSec)

        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 158), spacing: 10)],
            alignment: .leading,
            spacing: 10
        ) {
            ArchiveStatCard(
                title: "Total Steps",
                icon: "figure.walk",
                tint: .gvSky,
                value: Format.intText(Int(archive.totalSteps ?? 0)),
                unit: "steps",
                caption: "across \(days) archived days",
                infoKey: "steps"
            )
            ArchiveStatCard(
                title: "Total Distance",
                icon: "point.topleft.down.to.point.bottomright.curvepath.fill",
                tint: .gvGreen,
                value: String(format: "%.1f", totalDistanceKm),
                unit: "km",
                caption: "\(totalActivities) activities · \(String(format: "%.1f", activityDistanceKm)) km",
                infoKey: "distance"
            )
            ArchiveStatCard(
                title: "Active Energy",
                icon: "flame.fill",
                tint: .gvAmber,
                value: Format.intText(Int(archive.totalCaloriesActive ?? 0)),
                unit: "kcal",
                caption: "Total burn \(Format.intText(Int(archive.totalCaloriesTotal ?? 0))) kcal",
                infoKey: "calories_active"
            )
            ArchiveStatCard(
                title: "Activities",
                icon: "figure.run",
                tint: .gvRose,
                value: "\(totalActivities)",
                unit: "sessions",
                caption: "\(trained) recorded",
                infoKey: "activities"
            )
            ArchiveStatCard(
                title: "Avg Sleep",
                icon: "moon.stars.fill",
                tint: .gvIndigo,
                value: sleepNights > 0 ? Format.hoursMinutes(fromSeconds: Int(avgSleepSec)) : "—",
                unit: nil,
                caption: sleepNights > 0 ? "\(sleepNights) nights recorded" : "No sleep data yet",
                infoKey: "avg_sleep"
            )
            ArchiveStatCard(
                title: "Local Archive",
                icon: "externaldrive.fill",
                tint: .gvViolet,
                value: "\(days)",
                unit: "days",
                caption: archive.lastFullSync.map { "Backfilled \(Format.relative(from: $0))" } ?? "Run Backfill in Settings",
                infoKey: "local_archive"
            )
        }

        HStack(alignment: .top, spacing: 12) {
            personalRecordsCard(insights.personalRecords)
            VStack(spacing: 12) {
                if let race = insights.racePredictions {
                    racePredictionsCard(race)
                }
                bodyCompositionCard(insights.bodyComposition)
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Cards

    private func cardHeader(_ title: String, icon: String, trailing: String = "", infoKey: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Label(title.uppercased(), systemImage: icon)
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Color.gvMuted)
            if let infoKey {
                MetricInfoButton(key: infoKey, size: 9)
            }
            Spacer(minLength: 6)
            if !trailing.isEmpty {
                Text(trailing)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func personalRecordsCard(_ records: [PersonalRecord]) -> some View {
        let valid = records.filter { $0.value != nil }
        VStack(alignment: .leading, spacing: 9) {
            cardHeader(
                "Personal Records",
                icon: "trophy.fill",
                trailing: valid.isEmpty ? "" : "\(valid.count) records",
                infoKey: "personal_records"
            )
            if valid.isEmpty {
                Text("No personal records returned by Garmin yet — run a Sync.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 158), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(valid) { record in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(record.label)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.gvMuted)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text(Format.personalRecordValue(record))
                                .font(.system(size: 13, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(Color.gvText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            if let subtitle = recordSubtitle(record) {
                                Text(subtitle)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(Color.gvMuted.opacity(0.85))
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.black.opacity(0.2))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(Color.gvBorder, lineWidth: 1)
                        )
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.gvSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    private func recordSubtitle(_ record: PersonalRecord) -> String? {
        var parts: [String] = []
        if let achieved = record.achievedAt, achieved.count >= 10 {
            let day = String(achieved.prefix(10))
            if Format.parseDay(day) != nil { parts.append(Format.shortDate(day: day)) }
        }
        if let name = record.activityName, !name.isEmpty { parts.append(name) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func racePredictionsCard(_ race: RacePredictions) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            cardHeader(
                "Race Predictions",
                icon: "flag.checkered",
                trailing: race.date.map { "As of \(Format.shortDate(day: $0))" } ?? "",
                infoKey: "race_predictions"
            )
            HStack(spacing: 8) {
                raceCell("5K", Format.raceTime(race.time5k))
                raceCell("10K", Format.raceTime(race.time10k))
                raceCell("Half", Format.raceTime(race.timeHalfMarathon))
                raceCell("Marathon", Format.raceTime(race.timeMarathon))
            }
            Text("Garmin's predicted finish times based on your training and VO₂ max.")
                .font(.system(size: 10))
                .foregroundStyle(Color.gvMuted)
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

    private func raceCell(_ label: String, _ time: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(.system(size: 8.5, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(Color.gvMuted)
            Text(time)
                .font(.system(size: 14.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color.gvText)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black.opacity(0.2))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func bodyCompositionCard(_ weighIns: [BodyComposition]) -> some View {
        let valid = weighIns.filter { $0.weightKg != nil }
        VStack(alignment: .leading, spacing: 9) {
            cardHeader(
                "Body & Weight",
                icon: "scalemass.fill",
                trailing: valid.isEmpty ? "" : "\(valid.count) weigh-ins",
                infoKey: "weight"
            )
            if let latest = valid.last {
                let previous = valid.dropLast().last
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(Format.doubleText(latest.weightKg, digits: 1)) kg")
                        .font(.system(size: 20, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.gvText)
                    if let bmi = latest.bmi {
                        Text("BMI \(Format.doubleText(bmi, digits: 1))")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.gvMuted)
                    }
                    if let previous, let old = previous.weightKg, let current = latest.weightKg {
                        let delta = current - old
                        Text(delta == 0 ? "no change" : String(format: "%+.1f kg", delta))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(delta == 0 ? Color.gvMuted : (delta > 0 ? Color.gvAmber : Color.gvGreen))
                    }
                    Spacer(minLength: 0)
                }
                ForEach(Array(valid.suffix(4).reversed())) { row in
                    HStack(spacing: 6) {
                        Text(Format.shortDate(day: row.calendarDate))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.gvText.opacity(0.9))
                            .frame(width: 58, alignment: .leading)
                        Text("\(Format.doubleText(row.weightKg, digits: 1)) kg")
                            .font(.system(size: 10.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.gvText)
                        if let bmi = row.bmi {
                            Text("BMI \(Format.doubleText(bmi, digits: 1))")
                                .font(.system(size: 10))
                                .monospacedDigit()
                                .foregroundStyle(Color.gvMuted)
                        }
                        Spacer(minLength: 0)
                        if let source = row.source {
                            Text(Format.displayCode(source))
                                .font(.system(size: 9))
                                .foregroundStyle(Color.gvMuted.opacity(0.8))
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.black.opacity(0.18))
                    )
                }
                if latest.weightKg != nil, valid.count >= 2 {
                    Text("Weight trend is charted under Trends when at least two weigh-ins exist.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.gvMuted)
                }
            } else {
                Text("No weigh-ins in Garmin Connect yet — add one in the Garmin app and Sync.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
                    .padding(.vertical, 6)
            }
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
}

private struct ArchiveStatCard: View {
    let title: String
    let icon: String
    let tint: Color
    let value: String
    let unit: String?
    let caption: String
    var infoKey: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tint.opacity(0.14))
                        .frame(width: 26, height: 26)
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 3) {
                Text(title.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.7)
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
                if let infoKey {
                    MetricInfoButton(key: infoKey, size: 8.5)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 19, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(Color.gvText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                if let unit {
                    Text(unit)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.gvMuted)
                        .lineLimit(1)
                }
            }
            Text(caption)
                .font(.system(size: 10))
                .foregroundStyle(Color.gvMuted)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.gvSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }
}
