// CurrentValuesView.swift
// "Current Values" dashboard section: a complete snapshot of the latest
// recorded reading for every health metric, each with an info explanation.

import SwiftUI

struct CurrentValuesView: View {
    @EnvironmentObject private var store: AppStore

    private struct ValueItem: Identifiable {
        let id = UUID()
        let label: String
        let value: String
        let infoKey: String
    }

    private struct ValueSection: Identifiable {
        let id = UUID()
        let title: String
        let icon: String
        let items: [ValueItem]
    }

    private var latestWeight: BodyComposition? {
        store.insights?.bodyComposition.last(where: { $0.weightKg != nil })
    }

    private var latestVo2: Double? {
        guard let today = store.today?.vitals?.vo2Max else {
            return store.history.reversed().compactMap(\.vo2Max).first
        }
        return today
    }

    private func intUnit(_ value: Int?, _ unit: String) -> String {
        guard let value else { return "—" }
        return "\(Format.intText(value)) \(unit)"
    }

    private func doubleUnit(_ value: Double?, digits: Int = 1, _ unit: String) -> String {
        guard let value else { return "—" }
        return "\(Format.doubleText(value, digits: digits)) \(unit)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Current Values")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Spacer()
                if let v = store.today?.vitals {
                    Text("Latest readings · \(Format.dayTitle(day: v.date))")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.gvMuted)
                }
            }

            if let v = store.today?.vitals {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    alignment: .leading,
                    spacing: 12
                ) {
                    ForEach(sections(for: v)) { section in
                        sectionCard(section)
                    }
                }
            } else {
                Text("No current readings yet — connect Garmin and hit Sync.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.gvMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 26)
                    .gvCard()
            }
        }
    }

    private func sectionCard(_ section: ValueSection) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(section.title.uppercased(), systemImage: section.icon)
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Color.gvMuted)
                .padding(.bottom, 2)
            ForEach(section.items) { item in
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(item.label)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.gvMuted)
                        .lineLimit(1)
                    MetricInfoButton(key: item.infoKey, size: 8.5)
                    Spacer(minLength: 6)
                    Text(item.value)
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(item.value == "—" ? Color.gvMuted : Color.gvText.opacity(0.94))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
                .padding(.vertical, 2.5)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.gvSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    private func sections(for v: DailyVitals) -> [ValueSection] {
        let sleepWindow: String = {
            guard let start = v.sleepStart, let end = v.sleepEnd else { return "—" }
            let a = Format.timeOfDay(fromISO: start) ?? "—"
            let b = Format.timeOfDay(fromISO: end) ?? "—"
            return "\(a) – \(b)"
        }()
        let sleepNeed = v.sleepNeedMin.map { Format.compactDuration(seconds: $0 * 60) } ?? "—"
        let steps: String = {
            guard let count = v.steps else { return "—" }
            if let goal = v.stepsGoal, goal > 0 {
                return "\(Format.intText(count)) / \(Format.intText(goal)) goal"
            }
            return Format.intText(count)
        }()
        let intensity: String = {
            guard v.intensityModerateMin != nil || v.intensityVigorousMin != nil else { return "—" }
            let mod = Format.intText(v.intensityModerateMin ?? 0)
            let vig = Format.intText(v.intensityVigorousMin ?? 0)
            let goal = v.intensityGoalMin.map { " / \(Format.intText($0)) goal" } ?? ""
            return "\(mod) mod + \(vig) vig\(goal) min"
        }()
        let hydration: String = {
            guard let ml = v.hydrationMl else { return "—" }
            if let goal = v.hydrationGoalMl, goal > 0 {
                return "\(Format.intText(ml)) / \(Format.intText(goal)) mL"
            }
            return "\(Format.intText(ml)) mL"
        }()
        let respirationRange: String = {
            switch (v.respirationMin, v.respirationMax) {
            case let (low?, high?):
                return "\(Format.doubleText(low, digits: 1))–\(Format.doubleText(high, digits: 1)) br/min"
            default:
                return "—"
            }
        }()
        let acwr: String = {
            guard let percent = v.acwrPercent else { return "—" }
            let status = v.acwrStatus.map { " (\(Format.displayCode($0)))" } ?? ""
            return "\(Format.doubleText(percent, digits: 0))%\(status)"
        }()
        let vo2: String = {
            guard let value = latestVo2 else { return "—" }
            return "\(Format.doubleText(value, digits: 1)) mL/kg/min"
        }()
        let weightText: String = latestWeight?.weightKg.map { "\(Format.doubleText($0, digits: 1)) kg" } ?? "—"
        let bmiText: String = latestWeight?.bmi.map { Format.doubleText($0, digits: 1) } ?? "—"

        return [
            ValueSection(title: "Recovery & Training", icon: "heart.fill", items: [
                ValueItem(label: "Body Battery", value: v.bodyBatteryCurrent.map { "\(Format.intText($0)) / 100" } ?? "—", infoKey: "body_battery"),
                ValueItem(label: "Resting HR", value: intUnit(v.restingHr, "bpm"), infoKey: "resting_hr"),
                ValueItem(label: "HRV last night", value: doubleUnit(v.hrvLastNightAvg, "ms"), infoKey: "hrv_last_night"),
                ValueItem(label: "HRV status", value: Format.displayCode(v.hrvStatus), infoKey: "hrv_status"),
                ValueItem(label: "HRV weekly avg", value: doubleUnit(v.hrvWeeklyAvg, "ms"), infoKey: "hrv_weekly"),
                ValueItem(label: "Stress avg", value: v.stressAvg.map { "\(Format.intText($0)) / 100" } ?? "—", infoKey: "stress"),
                ValueItem(label: "Stress max", value: Format.intText(v.stressMax), infoKey: "stress_max"),
                ValueItem(label: "Training readiness", value: v.trainingReadiness.map { "\(Format.intText($0)) / 100" } ?? "—", infoKey: "training_readiness"),
                ValueItem(label: "Readiness level", value: Format.displayCode(v.readinessLevel), infoKey: "readiness_level"),
                ValueItem(label: "Readiness feedback", value: Format.displayCode(v.readinessFeedback), infoKey: "readiness_feedback"),
                ValueItem(label: "Training status", value: Format.displayCode(v.trainingStatus), infoKey: "training_status"),
                ValueItem(label: "Acute load", value: Format.doubleText(v.acuteLoad, digits: 0), infoKey: "acute_load"),
                ValueItem(label: "Chronic load", value: Format.doubleText(v.chronicLoad, digits: 0), infoKey: "chronic_load"),
                ValueItem(label: "ACWR", value: acwr, infoKey: "acwr"),
            ]),
            ValueSection(title: "Sleep", icon: "moon.stars.fill", items: [
                ValueItem(label: "Sleep score", value: v.sleepScore.map { "\(Format.intText($0)) / 100" } ?? "—", infoKey: "sleep_score"),
                ValueItem(label: "Sleep quality", value: Format.displayCode(v.sleepQuality), infoKey: "sleep_quality"),
                ValueItem(label: "Duration", value: Format.hoursMinutes(fromSeconds: v.sleepDurationSec), infoKey: "sleep_duration"),
                ValueItem(label: "Sleep window", value: sleepWindow, infoKey: "sleep_window"),
                ValueItem(label: "Sleep need", value: sleepNeed, infoKey: "sleep_need"),
                ValueItem(label: "Deep", value: Format.hoursMinutes(fromSeconds: v.sleepDeepSec), infoKey: "deep_sleep"),
                ValueItem(label: "Light", value: Format.hoursMinutes(fromSeconds: v.sleepLightSec), infoKey: "light_sleep"),
                ValueItem(label: "REM", value: Format.hoursMinutes(fromSeconds: v.sleepRemSec), infoKey: "rem_sleep"),
                ValueItem(label: "Awake", value: Format.hoursMinutes(fromSeconds: v.sleepAwakeSec), infoKey: "awake_sleep"),
                ValueItem(label: "Avg HR", value: doubleUnit(v.sleepAvgHr, "bpm"), infoKey: "sleep_avg_hr"),
                ValueItem(label: "Avg HRV", value: doubleUnit(v.sleepAvgHrv, "ms"), infoKey: "sleep_avg_hrv"),
                ValueItem(label: "Avg respiration", value: doubleUnit(v.sleepAvgRespiration, "br/min"), infoKey: "sleep_avg_respiration"),
            ]),
            ValueSection(title: "Activity & Energy", icon: "flame.fill", items: [
                ValueItem(label: "Steps", value: steps, infoKey: "steps"),
                ValueItem(label: "Distance", value: v.distanceM.map { "\(Format.doubleText($0 / 1000.0, digits: 2)) km" } ?? "—", infoKey: "distance"),
                ValueItem(label: "Floors up", value: Format.intText(v.floorsUp), infoKey: "floors"),
                ValueItem(label: "Floors down", value: Format.intText(v.floorsDown), infoKey: "floors"),
                ValueItem(label: "Intensity minutes", value: intensity, infoKey: "intensity_minutes"),
                ValueItem(label: "Calories active", value: intUnit(v.caloriesActive, "kcal"), infoKey: "calories_active"),
                ValueItem(label: "Calories total", value: intUnit(v.caloriesTotal, "kcal"), infoKey: "calories_total"),
                ValueItem(label: "Resting calories", value: intUnit(v.restingCalories, "kcal"), infoKey: "resting_calories"),
                ValueItem(label: "Hydration", value: hydration, infoKey: "hydration"),
                ValueItem(label: "Body Battery high", value: Format.intText(v.bodyBatteryHigh), infoKey: "body_battery_high"),
                ValueItem(label: "Body Battery low", value: Format.intText(v.bodyBatteryLow), infoKey: "body_battery_low"),
            ]),
            ValueSection(title: "Cardio, Oxygen & Body", icon: "waveform.path.ecg", items: [
                ValueItem(label: "VO₂ max", value: vo2, infoKey: "vo2_max"),
                ValueItem(label: "SpO₂ avg", value: doubleUnit(v.spo2Avg, "%"), infoKey: "spo2"),
                ValueItem(label: "Respiration avg", value: doubleUnit(v.respirationAvg, "br/min"), infoKey: "respiration_avg"),
                ValueItem(label: "Respiration range", value: respirationRange, infoKey: "respiration_range"),
                ValueItem(label: "Skin temp", value: doubleUnit(v.skinTempC, "°C"), infoKey: "skin_temp"),
                ValueItem(label: "Weight", value: weightText, infoKey: "weight"),
                ValueItem(label: "BMI", value: bmiText, infoKey: "bmi"),
                ValueItem(label: "Fitness age", value: doubleUnit(v.fitnessAge, "yr"), infoKey: "fitness_age"),
            ]),
        ]
    }
}
