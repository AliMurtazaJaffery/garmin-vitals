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
                Text("No daily vitals for this range yet — Sync to pull data.")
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
        let hrv: String = {
            guard let status = v.hrvStatus, !status.isEmpty else { return "—" }
            return status.capitalized
        }()
        let bbCharged = v.bodyBatteryCharged.map { "+\(Format.intText($0))" } ?? "—"
        let bbDrained = v.bodyBatteryDrained.map { "−\(Format.intText($0))" } ?? "—"
        let distance = v.distanceM.map { "\(Format.doubleText($0 / 1000.0, digits: 2)) km" } ?? "—"
        let sleepScore = v.sleepScore.map { "\(Format.intText($0)) / 100" } ?? "—"
        let readiness = v.trainingReadiness.map { "\(Format.intText($0)) / 100" } ?? "—"
        let battery = v.bodyBatteryCurrent.map { "\(Format.intText($0)) / 100" } ?? "—"

        return [
            DetailGroup(title: "Heart & Recovery", icon: "heart.fill", items: [
                DetailItem(label: "Resting HR", value: intUnit(v.restingHr, "bpm")),
                DetailItem(label: "Min HR", value: intUnit(v.minHr, "bpm")),
                DetailItem(label: "Max HR", value: intUnit(v.maxHr, "bpm")),
                DetailItem(label: "HRV last night", value: doubleUnit(v.hrvLastNightAvg, "ms")),
                DetailItem(label: "HRV weekly avg", value: doubleUnit(v.hrvWeeklyAvg, "ms")),
                DetailItem(label: "HRV status", value: hrv),
                DetailItem(label: "Training readiness", value: readiness),
                DetailItem(label: "VO₂ max", value: doubleUnit(v.vo2Max, "mL/kg/min")),
            ]),
            DetailGroup(title: "Energy, Stress & Activity", icon: "bolt.fill", items: [
                DetailItem(label: "Body Battery", value: battery),
                DetailItem(label: "BB high", value: Format.intText(v.bodyBatteryHigh)),
                DetailItem(label: "BB low", value: Format.intText(v.bodyBatteryLow)),
                DetailItem(label: "BB charged", value: bbCharged),
                DetailItem(label: "BB drained", value: bbDrained),
                DetailItem(label: "Stress avg", value: Format.intText(v.stressAvg)),
                DetailItem(label: "Stress max", value: Format.intText(v.stressMax)),
                DetailItem(label: "Steps", value: Format.intText(v.steps)),
                DetailItem(label: "Distance", value: distance),
                DetailItem(label: "Calories active", value: intUnit(v.caloriesActive, "kcal")),
                DetailItem(label: "Calories total", value: intUnit(v.caloriesTotal, "kcal")),
            ]),
            DetailGroup(title: "Sleep", icon: "moon.stars.fill", items: [
                DetailItem(label: "Sleep score", value: sleepScore),
                DetailItem(label: "Duration", value: Format.hoursMinutes(fromSeconds: v.sleepDurationSec)),
                DetailItem(label: "Deep", value: Format.hoursMinutes(fromSeconds: v.sleepDeepSec)),
                DetailItem(label: "Light", value: Format.hoursMinutes(fromSeconds: v.sleepLightSec)),
                DetailItem(label: "REM", value: Format.hoursMinutes(fromSeconds: v.sleepRemSec)),
                DetailItem(label: "Awake", value: Format.hoursMinutes(fromSeconds: v.sleepAwakeSec)),
            ]),
            DetailGroup(title: "Breathing & Oxygen", icon: "wind", items: [
                DetailItem(label: "SpO₂ avg", value: doubleUnit(v.spo2Avg, "%")),
                DetailItem(label: "Respiration avg", value: doubleUnit(v.respirationAvg, "br/min")),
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
                                Text(item.label.uppercased())
                                    .font(.system(size: 8.5, weight: .bold))
                                    .tracking(0.6)
                                    .foregroundStyle(Color.gvMuted)
                                    .lineLimit(1)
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
