// AveragesView.swift
// "Averages by Interval" dashboard section: a SINGLE card with interval tabs
// (3D, 7D, 14D, 30D, 60D, 90D, 6M, 1Y, All). Tapping a tab switches the averages
// shown in the card instead of rendering one card per interval.

import SwiftUI

struct AveragesView: View {
    @EnvironmentObject private var store: AppStore
    @State private var selectedDays: Int = 7
    @State private var insightTarget: AnalysisTarget?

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
        .sheet(item: $insightTarget) { target in
            AIAnalysisSheet(target: target)
                .environmentObject(store)
        }
    }

    // MARK: Interval tabs

    private var intervalTabs: some View {
        let labels = Dictionary(uniqueKeysWithValues: intervals.map { ($0.days, $0.label) })
        return RangeTabs(
            selection: Binding(
                get: { selectedInterval?.days ?? selectedDays },
                set: { selectedDays = $0 }
            ),
            options: intervals.map(\.days),
            label: { labels[$0] ?? AppStore.rangeLabel($0) }
        )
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
        let napDays = interval.napDays ?? 0
        let napText = napDays > 0 ? " · \(napDays) nap day\(napDays == 1 ? "" : "s")" : ""
        if interval.days == 0 {
            return "\(days) archived days\(napText)"
        }
        if nights > 0 {
            return "\(nights) night\(nights == 1 ? "" : "s") · \(days) days recorded\(napText)"
        }
        return "\(days) days recorded · no sleep data\(napText)"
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
                Button {
                    insightTarget = AnalysisTarget(
                        scope: "averages",
                        focus: "sleep",
                        days: interval.days,
                        title: "Sleep & Recovery Averages",
                        subtitle: "\(interval.label) · \(dateRangeText(interval))"
                    )
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Analyze")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.gvGreen)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.gvGreen.opacity(0.12)))
                    .overlay(Capsule().stroke(Color.gvGreen.opacity(0.3), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Analyze these \(interval.label) averages with AI")
            }

            // Hero averages
            HStack(alignment: .top, spacing: 12) {
                heroMetric(
                    title: "Avg Sleep / Night",
                    infoKey: "avg_sleep",
                    value: hasSleep ? Format.hoursMinutes(fromSeconds: interval.avgSleepDurationSec) : "—",
                    unit: nil,
                    caption: hasSleep ? "overnight only · per recorded night" : "No sleep in this interval",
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

            // Avg total sleep (overnight + naps) vs daily & accumulated sleep target
            totalSleepPanel(interval)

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
                averageTile("Avg Nap / Nap Day", interval.avgNapDurationSec.map { Format.compactDuration(seconds: Int($0.rounded())) } ?? "—", "naps")
                averageTile("Naps / Nap Day", interval.avgNapCount.map { numberText($0, digits: 1) } ?? "—", "naps")
                averageTile("Waking Respiration", interval.avgRespiration.map { "\(numberText($0, digits: 1)) br/min" } ?? "—", "respiration_avg")
            }
        }
    }

    // MARK: Avg total sleep (night + naps) vs daily & accumulated target

    private func totalSleepPanel(_ interval: IntervalAverages) -> some View {
        let sleepDays = interval.totalSleepDays ?? 0
        let napDays = interval.napDays ?? 0
        let avgNight = interval.avgTotalNightSleepSec ?? 0
        let avgNap = interval.avgTotalNapSec ?? 0
        let avgTotal = interval.avgTotalSleepSec ?? (avgNight + avgNap)
        let avgTarget = interval.avgSleepNeedMin.map { $0 * 60 } ?? 0
        let ratio: Double? = avgTarget > 0 ? avgTotal / avgTarget : nil
        let pct = ratio.map { Int(($0 * 100).rounded()) } ?? 0
        let dailyDelta = avgTotal - avgTarget
        let accumTotal = interval.totalSleepSec ?? 0
        let accumTarget = interval.totalSleepNeedSec ?? Int((avgTarget * Double(max(sleepDays, 0))).rounded())
        let accumRatio: Double? = accumTarget > 0 ? Double(accumTotal) / Double(accumTarget) : nil
        let hasSleep = avgTotal > 0 && sleepDays > 0
        let accent: Color = {
            guard let ratio else { return .gvMuted }
            if ratio >= 1 { return .gvGreen }
            if ratio >= 0.9 { return .gvAmber }
            return .gvRose
        }()

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 4) {
                Text("AVG TOTAL SLEEP · NIGHT + NAPS")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.7)
                    .foregroundStyle(Color.gvMuted)
                MetricInfoButton(key: "sleep_total", size: 9)
                Spacer(minLength: 6)
                if avgTarget > 0 {
                    Text("\(pct)% of daily target")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accent)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(hasSleep ? Format.hoursMinutes(fromSeconds: Int(avgTotal.rounded())) : "—")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(hasSleep ? Color.gvText : Color.gvMuted)
                Text("avg / day · overnight + naps")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.gvMuted)
                Spacer(minLength: 4)
                if avgTarget > 0, hasSleep {
                    Text(dailyDelta > 0
                         ? "+\(Format.compactDuration(seconds: Int(dailyDelta.rounded()))) / day above"
                         : (abs(dailyDelta) < 30 ? "On target" : "\(Format.compactDuration(seconds: Int(abs(dailyDelta).rounded()))) / day short"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accent)
                }
            }

            if avgTarget > 0 {
                GeometryReader { geo in
                    let width = max(geo.size.width, 1)
                    let nightFraction = min(max(avgNight / avgTarget, 0), 1)
                    let napFraction = min(max(avgNap / avgTarget, 0), max(0, 1 - nightFraction))
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.07))
                        HStack(spacing: 0) {
                            if nightFraction > 0 {
                                Rectangle()
                                    .fill(Color.gvGreen.opacity(0.85))
                                    .frame(width: width * CGFloat(nightFraction))
                            }
                            if napFraction > 0 {
                                Rectangle()
                                    .fill(Color.gvAmber.opacity(0.92))
                                    .frame(width: width * CGFloat(napFraction))
                            }
                        }
                        .clipShape(Capsule())
                    }
                }
                .frame(height: 8)
                .accessibilityLabel("\(pct)% of daily sleep target (\(Format.hoursMinutes(fromSeconds: Int(avgNight.rounded()))) overnight, \(Format.compactDuration(seconds: Int(avgNap.rounded()))) naps)")
            }

            HStack(spacing: 8) {
                totalSleepTile(
                    title: "Avg Night Sleep",
                    value: avgNight > 0 ? Format.hoursMinutes(fromSeconds: Int(avgNight.rounded())) : "—",
                    caption: sleepDays > 0 ? "per day · \(sleepDays) day\(sleepDays == 1 ? "" : "s")" : "No sleep recorded",
                    infoKey: "sleep_duration",
                    tint: .gvGreen
                )
                totalSleepTile(
                    title: "Avg Naps",
                    value: avgNap > 0 ? Format.compactDuration(seconds: Int(avgNap.rounded())) : "0m",
                    caption: napDays > 0 ? "per day · \(napDays) nap day\(napDays == 1 ? "" : "s")" : "No naps recorded",
                    infoKey: "naps",
                    tint: .gvAmber
                )
                totalSleepTile(
                    title: "Daily Target",
                    value: avgTarget > 0 ? Format.hoursMinutes(fromSeconds: Int(avgTarget.rounded())) : "—",
                    caption: "Garmin Sleep Need",
                    infoKey: "sleep_target",
                    tint: .gvSky
                )
            }

            if accumTotal > 0, accumTarget > 0 {
                HStack(spacing: 5) {
                    Image(systemName: "sum")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color.gvMuted)
                    Text("Accumulated: \(Format.hoursMinutes(fromSeconds: accumTotal)) of \(Format.hoursMinutes(fromSeconds: accumTarget)) target")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Color.gvMuted)
                    Spacer(minLength: 4)
                    if let accumRatio {
                        Text("\(Int((accumRatio * 100).rounded()))%")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(accent)
                    }
                }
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
    }

    private func totalSleepTile(
        title: String,
        value: String,
        caption: String,
        infoKey: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Circle()
                    .fill(tint)
                    .frame(width: 5, height: 5)
                Text(title.uppercased())
                    .font(.system(size: 8.5, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                MetricInfoButton(key: infoKey, size: 8)
            }
            Text(value)
                .font(.system(size: 13.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(value == "—" ? Color.gvMuted : Color.gvText)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(caption)
                .font(.system(size: 9))
                .foregroundStyle(Color.gvMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
