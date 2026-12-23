// DetailedVitalsView.swift
// Full per-day breakdown of every stored Garmin field. Pick any day in the
// selected range from the menu at the top right.

import SwiftUI

struct DetailedVitalsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var selectedDate: String?

    private var history: [DailyVitals] { store.history }

    private var availableDates: [String] {
        Array(history.map(\.date).reversed())
    }

    private var selectedRow: DailyVitals? {
        if let selectedDate, let match = history.first(where: { $0.date == selectedDate }) {
            return match
        }
        return history.last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text("Daily Vitals Detail")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Spacer(minLength: 6)
                if let row = selectedRow {
                    Text("Synced \(Format.relative(from: row.syncedAt))")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.gvMuted)
                    Picker(
                        "Day",
                        selection: Binding(
                            get: { selectedDate ?? row.date },
                            set: { selectedDate = $0 }
                        )
                    ) {
                        ForEach(availableDates, id: \.self) { day in
                            Text(Format.dayTitle(day: day)).tag(day)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 190)
                    .disabled(history.count <= 1)
                }
            }

            if let row = selectedRow {
                detailCard(for: row)
            } else {
                Text("No daily vitals yet — Sync to pull data.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.gvMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 26)
                    .gvCard()
            }
        }
        .onAppear { ensureSelection() }
        .onChange(of: history.map(\.date)) { _, _ in ensureSelection() }
    }

    private func ensureSelection() {
        if let selectedDate, history.contains(where: { $0.date == selectedDate }) { return }
        selectedDate = history.last?.date
    }

    // MARK: Groups

    private struct DetailItem: Identifiable {
        let id = UUID()
        let label: String
        let value: String
    }

    private struct DetailGroup: Identifiable {
        let id = UUID()
        let title: String
        let icon: String
        let items: [DetailItem]
    }

    private func intUnit(_ value: Int?, _ unit: String) -> String {
        guard let value else { return "—" }
        return "\(Format.intText(value)) \(unit)"
    }

    private func doubleUnit(_ value: Double?, digits: Int = 1, _ unit: String) -> String {
        guard let value else { return "—" }
        return "\(Format.doubleText(value, digits: digits)) \(unit)"
    }

    private func groups(for v: DailyVitals) -> [DetailGroup] {
        let hrv = Format.displayCode(v.hrvStatus)
        let hrvBaseline: String = {
            if let low = v.hrvBaselineLow, let high = v.hrvBaselineHigh {
                return "\(Format.doubleText(low, digits: 1))–\(Format.doubleText(high, digits: 1)) ms"
            }
            return "—"
        }()
        let bbCharged = v.bodyBatteryCharged.map { "+\(Format.intText($0))" } ?? "—"
        let bbDrained = v.bodyBatteryDrained.map { "−\(Format.intText($0))" } ?? "—"
        let distance = v.distanceM.map { "\(Format.doubleText($0 / 1000.0, digits: 2)) km" } ?? "—"
        let sleepScore = v.sleepScore.map { "\(Format.intText($0)) / 100" } ?? "—"
        let sleepQuality = Format.displayCode(v.sleepQuality)
        let sleepWindow: String = {
            guard let start = v.sleepStart, let end = v.sleepEnd else { return "—" }
            let startTime = Format.timeOfDay(fromISO: start) ?? "—"
            let endTime = Format.timeOfDay(fromISO: end) ?? "—"
            return "\(startTime)–\(endTime)"
        }()
        let sleepNeed = v.sleepNeedMin.map { Format.compactDuration(seconds: $0 * 60) } ?? "—"
        let napList = v.naps ?? []
        let napCount = v.napCount ?? (v.naps != nil ? napList.count : nil)
        let napTotal = v.napTotalSec ?? (v.naps != nil ? napList.reduce(0) { $0 + ($1.durationSec ?? 0) } : nil)
        let napCountText: String = {
            guard let napCount else { return "—" }
            if napCount == 0 { return "None" }
            return "\(napCount)"
        }()
        let napTotalText = Format.compactDuration(seconds: napTotal)
        let napTimes: String = {
            if napList.isEmpty { return "—" }
            return napList.map { "\($0.startClock)–\($0.endClock) (\($0.durationText))" }.joined(separator: " · ")
        }()
        let readiness = v.trainingReadiness.map { "\(Format.intText($0)) / 100" } ?? "—"
        let readinessLevel = Format.displayCode(v.readinessLevel)
        let readinessFeedback = Format.displayCode(v.readinessFeedback)
        let battery = v.bodyBatteryCurrent.map { "\(Format.intText($0)) / 100" } ?? "—"
        let steps: String = {
            guard let steps = v.steps else { return "—" }
            if let goal = v.stepsGoal, goal > 0 {
                return "\(Format.intText(steps)) / \(Format.intText(goal))"
            }
            return Format.intText(steps)
        }()
        let intensity: String = {
            guard v.intensityModerateMin != nil || v.intensityVigorousMin != nil else { return "—" }
            let moderate = v.intensityModerateMin ?? 0
            let vigorous = v.intensityVigorousMin ?? 0
            let goal = v.intensityGoalMin.map { " / \(Format.intText($0)) goal" } ?? ""
            return "\(Format.intText(moderate)) mod + \(Format.intText(vigorous)) vig\(goal) min"
        }()
        let hydration: String = {
            guard let ml = v.hydrationMl else { return "—" }
            if let goal = v.hydrationGoalMl, goal > 0 {
                return "\(Format.intText(ml)) / \(Format.intText(goal)) mL"
            }
            return "\(Format.intText(ml)) mL"
        }()
        let acwr: String = {
            guard let percent = v.acwrPercent else { return "—" }
            let status = v.acwrStatus.map { " (\(Format.displayCode($0)))" } ?? ""
            return "\(Format.doubleText(percent, digits: 0))%\(status)"
        }()
        let acwrStatus = Format.displayCode(v.acwrStatus)
        let trainingStatus = Format.displayCode(v.trainingStatus)
        let hrvFeedback = Format.displayCode(v.hrvFeedback)
        let respirationRange: String = {
            switch (v.respirationMin, v.respirationMax) {
            case let (low?, high?):
                return "\(Format.doubleText(low, digits: 1))–\(Format.doubleText(high, digits: 1)) br/min"
            case let (low?, nil):
                return "min \(Format.doubleText(low, digits: 1)) br/min"
            case let (nil, high?):
                return "max \(Format.doubleText(high, digits: 1)) br/min"
            default:
                return "—"
            }
        }()

        return [
            DetailGroup(title: "Heart & Recovery", icon: "heart.fill", items: [
                DetailItem(label: "Resting HR", value: intUnit(v.restingHr, "bpm")),
                DetailItem(label: "Min HR", value: intUnit(v.minHr, "bpm")),
                DetailItem(label: "Max HR", value: intUnit(v.maxHr, "bpm")),
                DetailItem(label: "HRV status", value: hrv),
                DetailItem(label: "HRV last night", value: doubleUnit(v.hrvLastNightAvg, "ms")),
                DetailItem(label: "HRV weekly avg", value: doubleUnit(v.hrvWeeklyAvg, "ms")),
                DetailItem(label: "HRV 5-min high", value: doubleUnit(v.hrvFiveMinHigh, "ms")),
                DetailItem(label: "HRV baseline", value: hrvBaseline),
                DetailItem(label: "HRV feedback", value: hrvFeedback),
                DetailItem(label: "Training readiness", value: readiness),
                DetailItem(label: "Readiness level", value: readinessLevel),
                DetailItem(label: "Readiness feedback", value: readinessFeedback),
                DetailItem(label: "VO₂ max", value: doubleUnit(v.vo2Max, "mL/kg/min")),
                DetailItem(label: "Fitness age", value: doubleUnit(v.fitnessAge, "yr")),
            ]),
            DetailGroup(title: "Training Load", icon: "gauge.with.dots.needle.67percent", items: [
                DetailItem(label: "Training status", value: trainingStatus),
                DetailItem(label: "Acute load", value: Format.doubleText(v.acuteLoad, digits: 0)),
                DetailItem(label: "Chronic load", value: Format.doubleText(v.chronicLoad, digits: 0)),
                DetailItem(label: "ACWR", value: acwr),
                DetailItem(label: "ACWR status", value: acwrStatus),
            ]),
            DetailGroup(title: "Energy, Stress & Activity", icon: "bolt.fill", items: [
                DetailItem(label: "Body Battery", value: battery),
                DetailItem(label: "BB high", value: Format.intText(v.bodyBatteryHigh)),
                DetailItem(label: "BB low", value: Format.intText(v.bodyBatteryLow)),
                DetailItem(label: "BB charged", value: bbCharged),
                DetailItem(label: "BB drained", value: bbDrained),
                DetailItem(label: "Stress avg", value: Format.intText(v.stressAvg)),
                DetailItem(label: "Stress max", value: Format.intText(v.stressMax)),
                DetailItem(label: "Stress rest", value: Format.compactDuration(seconds: v.stressRestSec)),
                DetailItem(label: "Stress low", value: Format.compactDuration(seconds: v.stressLowSec)),
                DetailItem(label: "Stress medium", value: Format.compactDuration(seconds: v.stressMediumSec)),
                DetailItem(label: "Stress high", value: Format.compactDuration(seconds: v.stressHighSec)),
                DetailItem(label: "Stress activity", value: Format.compactDuration(seconds: v.stressActivitySec)),
                DetailItem(label: "Steps", value: steps),
                DetailItem(label: "Distance", value: distance),
                DetailItem(label: "Floors up", value: Format.intText(v.floorsUp)),
                DetailItem(label: "Floors down", value: Format.intText(v.floorsDown)),
                DetailItem(label: "Intensity minutes", value: intensity),
                DetailItem(label: "Calories active", value: intUnit(v.caloriesActive, "kcal")),
                DetailItem(label: "Calories total", value: intUnit(v.caloriesTotal, "kcal")),
                DetailItem(label: "Resting calories", value: intUnit(v.restingCalories, "kcal")),
                DetailItem(label: "Hydration", value: hydration),
            ]),
            DetailGroup(title: "Sleep", icon: "moon.stars.fill", items: [
                DetailItem(label: "Sleep score", value: sleepScore),
                DetailItem(label: "Sleep quality", value: sleepQuality),
                DetailItem(label: "Duration", value: Format.hoursMinutes(fromSeconds: v.sleepDurationSec)),
                DetailItem(label: "Deep", value: Format.hoursMinutes(fromSeconds: v.sleepDeepSec)),
                DetailItem(label: "Light", value: Format.hoursMinutes(fromSeconds: v.sleepLightSec)),
                DetailItem(label: "REM", value: Format.hoursMinutes(fromSeconds: v.sleepRemSec)),
                DetailItem(label: "Awake", value: Format.hoursMinutes(fromSeconds: v.sleepAwakeSec)),
                DetailItem(label: "Sleep window", value: sleepWindow),
                DetailItem(label: "Sleep need", value: sleepNeed),
                DetailItem(label: "Naps", value: napCountText),
                DetailItem(label: "Nap total", value: napTotalText),
                DetailItem(label: "Nap times", value: napTimes),
                DetailItem(label: "Avg HR", value: doubleUnit(v.sleepAvgHr, "bpm")),
                DetailItem(label: "Avg HRV", value: doubleUnit(v.sleepAvgHrv, "ms")),
                DetailItem(label: "Avg respiration", value: doubleUnit(v.sleepAvgRespiration, "br/min")),
                DetailItem(label: "Overnight SpO₂", value: doubleUnit(v.sleepSpo2, "%")),
                DetailItem(label: "BB change", value: v.sleepBbChange.map { "\($0 >= 0 ? "+" : "")\(Format.intText($0))" } ?? "—"),
            ]),
            DetailGroup(title: "Breathing & Oxygen", icon: "wind", items: [
                DetailItem(label: "SpO₂ avg", value: doubleUnit(v.spo2Avg, "%")),
                DetailItem(label: "Respiration avg", value: doubleUnit(v.respirationAvg, "br/min")),
                DetailItem(label: "Respiration range", value: respirationRange),
            ]),
        ]
    }

    // MARK: Detail card

    private func detailCard(for row: DailyVitals) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Format.dayTitle(day: row.date))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.gvText)
                if let status = row.trainingStatus, !status.isEmpty {
                    Text(Format.displayCode(status))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.gvGreen)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.gvGreen.opacity(0.12), in: Capsule())
                }
                Spacer(minLength: 0)
                if let synced = row.syncedAt {
                    Text("Synced \(Format.timestamp(synced))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.gvMuted)
                }
            }

            ForEach(Array(groups(for: row).enumerated()), id: \.offset) { _, group in
                VStack(alignment: .leading, spacing: 7) {
                    Label(group.title.uppercased(), systemImage: group.icon)
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color.gvMuted)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 148), spacing: 9, alignment: .leading)],
                        alignment: .leading,
                        spacing: 8
                    ) {
                        ForEach(group.items) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 3) {
                                    Text(item.label.uppercased())
                                        .font(.system(size: 8.5, weight: .bold))
                                        .tracking(0.6)
                                        .foregroundStyle(Color.gvMuted)
                                        .lineLimit(1)
                                    if let key = MetricHelp.key(forLabel: item.label) {
                                        MetricInfoButton(key: key, size: 8)
                                    }
                                }
                                Text(item.value)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(item.value == "—" ? Color.gvMuted : Color.gvText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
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

            if row.spo2Avg == nil {
                Text("SpO₂ wasn't recorded for this day — enable Pulse Ox tracking on the watch to collect it.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
            }
        }
        .padding(16)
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
