// BestEffortsCard.swift
// Best efforts (fastest 1 km / 5 km / 10 km / half marathon / marathon) derived
// from recorded running laps, shown all-time and for the last 90 days.

import SwiftUI

struct BestEffortsCard: View {
    @EnvironmentObject private var store: AppStore
    var onOpenActivity: (ActivityRecord) -> Void

    var body: some View {
        let response = store.bestEfforts
        let targets = response?.targets ?? []
        let withSplits = response?.activitiesWithSplits ?? 0
        let recentDays = response?.recentDays ?? 90
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text("Best Efforts")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.gvText)
                        MetricInfoButton(key: "best_efforts", size: 10)
                    }
                    Text("Fastest continuous distance from your running laps · all-time vs last \(recentDays) days")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.gvMuted)
                }
                Spacer(minLength: 8)
                if withSplits == 0 {
                    Button {
                        Task { await store.syncActivityDetails() }
                    } label: {
                        HStack(spacing: 5) {
                            if store.isSyncingDetails {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.down.circle")
                            }
                            Text(store.isSyncingDetails ? "Syncing…" : "Sync splits")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.gvGreen)
                    .foregroundStyle(Color.gvInk)
                    .controlSize(.small)
                    .disabled(store.isSyncingDetails)
                    .help("Fetch laps, HR zones and GPS tracks from Garmin Connect")
                }
            }
            if withSplits == 0 {
                HStack(spacing: 9) {
                    Image(systemName: "stopwatch")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.gvGreen)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Best efforts need lap splits")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.gvText)
                        Text("Press Sync splits to fetch each activity's laps, HR zones and GPS track from Garmin Connect (one Garmin login on your server). Then fastest 1 km, 5 km, 10 km, half and marathon are computed on your server from recorded laps.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.gvMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(11)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.18)))
            } else if targets.isEmpty {
                Text("No running laps stored yet.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 292), spacing: 9, alignment: .top)],
                    alignment: .leading,
                    spacing: 9
                ) {
                    ForEach(targets) { target in
                        bestEffortTile(target, recentDays: recentDays)
                    }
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

    private func bestEffortTile(_ target: BestEffortTarget, recentDays: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "stopwatch.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.gvGreen)
                    .frame(width: 22, height: 22)
                    .background(Color.gvGreen.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(target.label)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Spacer(minLength: 4)
                Image(systemName: "hand.tap")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.gvMuted.opacity(0.7))
                Text("tap time for map")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.gvMuted.opacity(0.8))
            }
            HStack(alignment: .top, spacing: 10) {
                effortColumn(title: "All-time", entry: target.allTime, highlight: true)
                Rectangle()
                    .fill(Color.gvBorder)
                    .frame(width: 1, height: 40)
                effortColumn(title: "Last \(recentDays)D", entry: target.recent, highlight: false)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.18)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.gvBorder, lineWidth: 1))
    }

    @ViewBuilder
    private func effortColumn(title: String, entry: BestEffortEntry?, highlight: Bool) -> some View {
        let content = VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 8.5, weight: .bold))
                .tracking(0.55)
                .foregroundStyle(Color.gvMuted)
            Text(entry.map { Format.raceTime($0.timeSec) } ?? "—")
                .font(.system(size: highlight ? 17 : 14.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(entry == nil ? Color.gvMuted : (highlight ? Color.gvGreen : Color.gvText))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let entry {
                let paceText = Format.pace(entry.paceSecPerKm).map { "\($0) /km" } ?? ""
                let dateText = entry.date.map { Format.shortDate(day: $0) } ?? ""
                Text([paceText, dateText].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else {
                Text("No qualifying run")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.gvMuted.opacity(0.8))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if let entry, let activityId = entry.activityId,
           let activity = store.activities.first(where: { $0.activityId == activityId }) {
            Button {
                onOpenActivity(activity)
            } label: {
                content.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open this activity's route map, splits, HR zones and weather")
        } else {
            content
        }
    }
}
