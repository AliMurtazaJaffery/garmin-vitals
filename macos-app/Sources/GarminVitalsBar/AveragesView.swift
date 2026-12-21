// AveragesView.swift
// "Averages by Interval" dashboard section: average sleep (and related
// sleep/heart/training averages) across 7D, 14D, 30D, 60D, 90D, 6M, 1Y and All.

import SwiftUI

struct AveragesView: View {
    @EnvironmentObject private var store: AppStore

    private var intervals: [IntervalAverages] { store.averages?.intervals ?? [] }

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
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 238), spacing: 10, alignment: .top)],
                    alignment: .leading,
                    spacing: 10
                ) {
                    ForEach(intervals) { interval in
                        intervalCard(interval)
                    }
                }
            }
        }
    }

    private func isSelected(_ interval: IntervalAverages) -> Bool {
        if interval.days == 0 { return store.rangeDays >= AppStore.allRangeDays }
        return interval.days == store.rangeDays
    }

    private func dateRangeText(_ interval: IntervalAverages) -> String {
        if let first = interval.firstDate, let last = interval.lastDate {
            if first == last { return Format.shortDate(day: first) }
            return "\(Format.shortDate(day: first)) – \(Format.shortDate(day: last))"
        }
        return interval.days == 0 ? "No data" : "No data in window"
    }

    @ViewBuilder
    private func intervalCard(_ interval: IntervalAverages) -> some View {
        let selected = isSelected(interval)
        let nights = interval.nights ?? 0
        let hasSleep = nights > 0 && interval.avgSleepDurationSec != nil
        let coverage: String = {
            if nights > 0 { return "\(nights) night\(nights == 1 ? "" : "s")" }
            let days = interval.daysRecorded ?? 0
            return days > 0 ? "\(days) days · no sleep" : "no data"
        }()

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(interval.label)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(selected ? Color.gvGreen : Color.gvText)
                Spacer(minLength: 4)
                Text(dateRangeText(interval))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                HStack(spacing: 3) {
                    Text("AVG SLEEP")
                        .font(.system(size: 8.5, weight: .bold))
                        .tracking(0.7)
                        .foregroundStyle(Color.gvMuted)
                    MetricInfoButton(key: "avg_sleep", size: 9)
                }
                Spacer(minLength: 4)
                Text(coverage)
                    .font(.system(size: 9))
                    .foregroundStyle(Color.gvMuted)
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(hasSleep ? Format.hoursMinutes(fromSeconds: interval.avgSleepDurationSec) : "—")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(hasSleep ? Color.gvText : Color.gvMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                Spacer(minLength: 0)
                if let score = interval.avgSleepScore {
                    HStack(spacing: 3) {
                        Text("Score")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.gvMuted)
                        Text(Format.doubleText(score, digits: 0))
                            .font(.system(size: 13, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(Color.gvText)
                        Text("/100")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(Color.gvMuted)
                        MetricInfoButton(key: "sleep_score", size: 8.5)
                    }
                }
            }

            HStack(spacing: 8) {
                miniAverage("Deep", Format.hoursMinutes(fromSeconds: interval.avgDeepSec), "deep_sleep")
                miniAverage("REM", Format.hoursMinutes(fromSeconds: interval.avgRemSec), "rem_sleep")
            }

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)],
                alignment: .leading,
                spacing: 5
            ) {
                miniStat("Sleep need", interval.avgSleepNeedMin.map { Format.compactDuration(seconds: Int(($0 * 60).rounded())) } ?? "—", "sleep_need")
                miniStat("Overnight HR", interval.avgSleepAvgHr.map { "\(Format.doubleText($0, digits: 0)) bpm" } ?? "—", "sleep_avg_hr")
                miniStat("HRV", interval.avgHrvLastNight.map { "\(Format.doubleText($0, digits: 0)) ms" } ?? "—", "hrv_last_night")
                miniStat("Resting HR", interval.avgRestingHr.map { "\(Format.doubleText($0, digits: 0)) bpm" } ?? "—", "resting_hr")
                miniStat("Steps", interval.avgSteps.map { Format.intText(Int($0.rounded())) } ?? "—", "steps")
                miniStat("Readiness", interval.avgTrainingReadiness.map { "\(Format.doubleText($0, digits: 0)) / 100" } ?? "—", "training_readiness")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.gvSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(selected ? Color.gvGreen.opacity(0.55) : Color.gvBorder, lineWidth: selected ? 1.3 : 1)
        )
    }

    private func miniAverage(_ label: String, _ value: String, _ infoKey: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(label.uppercased())
                .font(.system(size: 8, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(Color.gvMuted)
            MetricInfoButton(key: infoKey, size: 8)
            Text(value)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(value == "—" ? Color.gvMuted : Color.gvText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func miniStat(_ label: String, _ value: String, _ infoKey: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(Color.gvMuted)
                .lineLimit(1)
            MetricInfoButton(key: infoKey, size: 8)
            Spacer(minLength: 2)
            Text(value)
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(value == "—" ? Color.gvMuted : Color.gvText.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}
