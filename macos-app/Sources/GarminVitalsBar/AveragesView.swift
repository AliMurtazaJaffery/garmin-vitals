// AveragesView.swift
// "Averages by Interval" dashboard section: a SINGLE card with interval tabs
// (7D, 14D, 30D, 60D, 90D, 6M, 1Y, All). Tapping a tab switches the averages
// shown in the card instead of rendering one card per interval.

import SwiftUI

struct AveragesView: View {
    @EnvironmentObject private var store: AppStore
    @State private var selectedDays: Int = 7

    private var intervals: [IntervalAverages] { store.averages?.intervals ?? [] }

    private var selectedInterval: IntervalAverages? {
        intervals.first(where: { $0.days == selectedDays }) ?? intervals.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 5) {
                    Text("Averages by Interval")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.gvText)
                    MetricInfoButton(key: "avg_sleep", size: 11)
                }
                Spacer()
                if let end = store.averages?.endDate {
                    Text("Rolling windows ending \(Format.shortDate(day: end)) · averaged over recorded nights")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.gvMuted)
                }
            }

            if intervals.isEmpty {
                Text("No averages yet — run a Sync to populate the archive.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.gvMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 26)
                    .gvCard()
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    intervalTabs
                    if let interval = selectedInterval {
                        Divider().overlay(Color.gvBorder)
                        selectedCard(interval)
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
    }

    // MARK: Interval tabs

    private var intervalTabs: some View {
        HStack(spacing: 5) {
            ForEach(intervals) { interval in
                let active = selectedInterval?.days == interval.days
                Button {
                    guard selectedDays != interval.days else { return }
                    selectedDays = interval.days
                } label: {
                    Text(interval.label)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(active ? Color.gvGreen : Color.gvMuted)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(active ? Color.gvGreen.opacity(0.14) : Color.white.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(active ? Color.gvGreen.opacity(0.45) : Color.gvBorder, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show \(interval.label) averages")
                .accessibilityLabel("Show \(interval.label) averages")
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Selected interval card content

    private func dateRangeText(_ interval: IntervalAverages) -> String {
        if let first = interval.firstDate, let last = interval.lastDate {
            if first == last { return Format.shortDate(day: first) }
            return "\(Format.shortDate(day: first)) – \(Format.shortDate(day: last))"
        }
        return "No data"
    }

    private func coverageText(_ interval: IntervalAverages) -> String {
        let nights = interval.nights ?? 0
        let days = interval.daysRecorded ?? 0
        if interval.days == 0 {
            return "\(days) archived days"
        }
        if nights > 0 {
            return "\(nights) night\(nights == 1 ? "" : "s") · \(days) days recorded"
        }
        return "\(days) days recorded · no sleep data"
    }

    private func numberText(_ value: Double?, digits: Int = 0) -> String {
        guard let value else { return "—" }
        return Format.doubleText(value, digits: digits)
    }

    @ViewBuilder
    private func selectedCard(_ interval: IntervalAverages) -> some View {
        let nights = interval.nights ?? 0
        let hasSleep = nights > 0 && interval.avgSleepDurationSec != nil
        let scoreText = numberText(interval.avgSleepScore, digits: 0)
        let needText = interval.avgSleepNeedMin.map {
            Format.compactDuration(seconds: Int(($0 * 60).rounded()))
        } ?? "—"

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(interval.days == 0 ? "All-time average" : "\(interval.label) average")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Text(dateRangeText(interval))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                Spacer(minLength: 0)
                Text(coverageText(interval))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
            }

            // Hero averages
            HStack(alignment: .top, spacing: 12) {
                heroMetric(
                    title: "Avg Sleep / Night",
                    infoKey: "avg_sleep",
                    value: hasSleep ? Format.hoursMinutes(fromSeconds: interval.avgSleepDurationSec) : "—",
                    unit: nil,
                    caption: hasSleep ? "per recorded night" : "No sleep in this interval",
                    valueSize: 30
                )
                heroMetric(
                    title: "Avg Sleep Score",
                    infoKey: "sleep_score",
                    value: scoreText,
                    unit: scoreText == "—" ? nil : "/ 100",
                    caption: nights > 0 ? "across \(nights) night\(nights == 1 ? "" : "s")" : "No scored nights",
                    valueSize: 24
                )
                heroMetric(
                    title: "Avg Sleep Need",
                    infoKey: "sleep_need",
                    value: needText,
                    unit: nil,
                    caption: "Garmin personal target",
                    valueSize: 24
                )
            }

            // Average sleep stages
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 4) {
                    Text("AVG SLEEP STAGES")
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.7)
                        .foregroundStyle(Color.gvMuted)
                    MetricInfoButton(key: "sleep_stages", size: 9)
                }
                HStack(spacing: 10) {
                    stageMetric("Deep", interval.avgDeepSec, .gvIndigo, "deep_sleep")
                    stageMetric("Light", interval.avgLightSec, .gvSky, "light_sleep")
                    stageMetric("REM", interval.avgRemSec, .gvViolet, "rem_sleep")
                    stageMetric("Awake", interval.avgAwakeSec, .gvAmber, "awake_sleep")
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

            // Other averages
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), spacing: 10, alignment: .leading)],
                alignment: .leading,
                spacing: 9
            ) {
                averageTile("HRV Last Night", interval.avgHrvLastNight.map { "\(numberText($0)) ms" } ?? "—", "hrv_last_night")
                averageTile("HRV Weekly Avg", interval.avgHrvWeekly.map { "\(numberText($0)) ms" } ?? "—", "hrv_weekly")
                averageTile("Resting HR", interval.avgRestingHr.map { "\(numberText($0)) bpm" } ?? "—", "resting_hr")
                averageTile("Overnight HR", interval.avgSleepAvgHr.map { "\(numberText($0)) bpm" } ?? "—", "sleep_avg_hr")
                averageTile("Overnight HRV", interval.avgSleepAvgHrv.map { "\(numberText($0)) ms" } ?? "—", "sleep_avg_hrv")
                averageTile("Overnight Respiration", interval.avgSleepAvgRespiration.map { "\(numberText($0, digits: 1)) br/min" } ?? "—", "sleep_avg_respiration")
                averageTile("Stress Avg", interval.avgStress.map { "\(numberText($0)) avg" } ?? "—", "stress")
                averageTile("Body Battery", interval.avgBodyBattery.map { "\(numberText($0)) / 100" } ?? "—", "body_battery")
                averageTile("Steps / Day", interval.avgSteps.map { Format.intText(Int($0.rounded())) } ?? "—", "steps")
                averageTile("Active Calories / Day", interval.avgCaloriesActive.map { "\(Format.intText(Int($0.rounded()))) kcal" } ?? "—", "calories_active")
                averageTile("Training Readiness", interval.avgTrainingReadiness.map { "\(numberText($0)) / 100" } ?? "—", "training_readiness")
                averageTile("VO₂ Max", interval.avgVo2Max.map { "\(numberText($0, digits: 1)) mL/kg/min" } ?? "—", "vo2_max")
                averageTile("Sleep Battery Change", interval.avgSleepBbChange.map { value in
                    let rounded = Int(value.rounded())
                    return "\(rounded >= 0 ? "+" : "")\(Format.intText(rounded))"
                } ?? "—", "sleep_bb_change")
                averageTile("Waking Respiration", interval.avgRespiration.map { "\(numberText($0, digits: 1)) br/min" } ?? "—", "respiration_avg")
            }
        }
    }

    private func heroMetric(
        title: String,
        infoKey: String,
        value: String,
        unit: String?,
        caption: String,
        valueSize: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(title.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.7)
                    .foregroundStyle(Color.gvMuted)
                MetricInfoButton(key: infoKey, size: 9)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: valueSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(value == "—" ? Color.gvMuted : Color.gvText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                if let unit {
                    Text(unit)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.gvMuted)
                        .lineLimit(1)
                }
            }
            Text(caption)
                .font(.system(size: 10))
                .foregroundStyle(Color.gvMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.18))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    private func stageMetric(_ label: String, _ seconds: Double?, _ color: Color, _ infoKey: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                Text(label.uppercased())
                    .font(.system(size: 8.5, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(Color.gvMuted)
                MetricInfoButton(key: infoKey, size: 8)
            }
            Text(Format.hoursMinutes(fromSeconds: seconds))
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(seconds == nil ? Color.gvMuted : Color.gvText)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func averageTile(_ label: String, _ value: String, _ infoKey: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                Text(label.uppercased())
                    .font(.system(size: 8.5, weight: .bold))
                    .tracking(0.55)
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                MetricInfoButton(key: infoKey, size: 8)
            }
            Text(value)
                .font(.system(size: 14.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(value == "—" ? Color.gvMuted : Color.gvText)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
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
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }
}
