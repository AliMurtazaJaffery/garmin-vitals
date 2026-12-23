// OutlierBadge.swift
// Small red flag shown next to a current reading that is a statistical outlier
// against the user's own trailing 90-day baseline. Hover (or click) reveals the
// comparison. Informational only — not a medical diagnosis.

import SwiftUI

/// Renders nothing unless `store.baselines` flags the metric as an outlier.
struct OutlierBadge: View {
    let metricKey: String
    var size: CGFloat = 10
    /// Optional date-specific override; falls back to the store's latest baseline.
    var baselinesOverride: BaselinesResponse?

    /// Maps the app's existing `MetricInfo` keys to backend baseline metric keys.
    private static let aliases: [String: String] = [
        "body_battery": "body_battery_current",
        "hrv": "hrv_last_night_avg",
        "hrv_last_night": "hrv_last_night_avg",
        "hrv_weekly": "hrv_weekly_avg",
        "stress": "stress_avg",
        "spo2": "spo2_avg",
        "sleep_duration": "sleep_duration_sec",
        "deep_sleep": "sleep_deep_sec",
        "light_sleep": "sleep_light_sec",
        "rem_sleep": "sleep_rem_sec",
        "awake_sleep": "sleep_awake_sec",
        "distance": "distance_m",
        "hydration": "hydration_ml",
        "acwr": "acwr_percent",
    ]

    init(metricKey: String, size: CGFloat = 10, baselines: BaselinesResponse? = nil) {
        self.metricKey = Self.aliases[metricKey] ?? metricKey
        self.size = size
        self.baselinesOverride = baselines
    }

    init(infoKey: String, size: CGFloat = 10, baselines: BaselinesResponse? = nil) {
        self.metricKey = Self.aliases[infoKey] ?? infoKey
        self.size = size
        self.baselinesOverride = baselines
    }

    @EnvironmentObject private var store: AppStore
    @State private var showing = false
    @State private var hideTask: Task<Void, Never>?

    private var baseline: MetricBaseline? {
        guard let entry = (baselinesOverride ?? store.baselines)?.metrics?[metricKey],
              entry.isOutlier == true,
              entry.value != nil else { return nil }
        return entry
    }

    var body: some View {
        if let baseline {
            Button {
                hideTask?.cancel()
                showing.toggle()
            } label: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(Color.gvRose)
                    .padding(1.5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Same hover-to-show / delayed-hide behavior as MetricInfoButton.
            .onHover { hovering in
                hideTask?.cancel()
                if hovering {
                    showing = true
                } else {
                    hideTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(180))
                        guard !Task.isCancelled else { return }
                        showing = false
                    }
                }
            }
            .onDisappear {
                hideTask?.cancel()
                showing = false
            }
            .accessibilityLabel(accessibilityText(for: baseline))
            .help("Unusual for you — hover for details")
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                OutlierPopover(baseline: baseline)
            }
        }
    }

    private func accessibilityText(for entry: MetricBaseline) -> String {
        let direction = entry.side == "high" ? "unusually high" : "unusually low"
        return "\(entry.label ?? metricKey) is \(direction) compared with your personal baseline"
    }
}

// MARK: - Hover popover

private struct OutlierPopover: View {
    let baseline: MetricBaseline

    private var sideHigh: Bool { baseline.side != "low" }
    private var kind: String { baseline.kind ?? "" }
    private var digits: Int { baseline.digits ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.gvRose)
                Text(sideHigh ? "Unusually high" : "Unusually low")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Spacer(minLength: 0)
            }
            Text(baseline.label ?? "Reading")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.gvMuted)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(baseline.value.map { BaselineFormat.value($0, kind: kind, digits: digits) } ?? "—")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.gvText)
                Spacer(minLength: 0)
                if let day = baseline.date, !day.isEmpty {
                    Text("Reading \(Format.shortDate(day: day))")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.gvMuted)
                }
            }

            if let value = baseline.value,
               let low = baseline.usualLow,
               let high = baseline.usualHigh {
                BaselineRangeBar(
                    value: value,
                    usualLow: low,
                    usualHigh: high,
                    median: baseline.median ?? (low + high) / 2
                )
            }

            VStack(alignment: .leading, spacing: 3) {
                if let low = baseline.usualLow, let high = baseline.usualHigh {
                    Text("Your usual range: \(BaselineFormat.range(low, high, kind: kind, digits: digits))")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.gvText.opacity(0.92))
                }
                Text(baselineSummary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(extremeSummary)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.gvText.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
                .overlay(Color.gvBorder)

            Text("Unusual for you — informational only, not medical advice.")
                .font(.system(size: 9.5))
                .foregroundStyle(Color.gvMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(width: 280, alignment: .leading)
        .background(Color.gvSurface)
        .preferredColorScheme(.dark)
    }

    private var baselineSummary: String {
        var parts: [String] = []
        if let median = baseline.median {
            parts.append("Typical \(BaselineFormat.value(median, kind: kind, digits: digits))")
        }
        if let count = baseline.sampleCount, count > 0 {
            parts.append("\(count) reading\(count == 1 ? "" : "s")")
        }
        if let start = baseline.windowStart, let end = baseline.windowEnd {
            parts.append("\(Format.shortDate(day: start)) → \(Format.shortDate(day: end))")
        }
        return parts.joined(separator: " · ")
    }

    private var extremeSummary: String {
        guard let percentile = baseline.percentile,
              let count = baseline.sampleCount, count > 0 else {
            return "Outside your usual range."
        }
        if sideHigh {
            if percentile >= 99.5 {
                return "Higher than every other reading in that window."
            }
            return "Higher than \(Int(percentile.rounded()))% of those readings."
        }
        let lowerShare = 100.0 - percentile
        if lowerShare >= 99.5 {
            return "Lower than every other reading in that window."
        }
        return "Lower than \(Int(lowerShare.rounded()))% of those readings."
    }
}

// MARK: - Usual-range strip

/// Tiny horizontal strip: green band = usual 95% range, tick = median,
/// red dot = the current reading.
private struct BaselineRangeBar: View {
    let value: Double
    let usualLow: Double
    let usualHigh: Double
    let median: Double

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let low = CGFloat(min(usualLow, value, median))
            let high = CGFloat(max(usualHigh, value, median))
            let span = max(high - low, max(abs(high), 1) * 0.001)
            let pad = span * 0.12
            let domainLow = low - pad
            let domainSpan = max(span + 2 * pad, 0.0001)
            let bandStart = clamp((CGFloat(usualLow) - domainLow) / domainSpan, 0, 1)
            let bandEnd = clamp((CGFloat(usualHigh) - domainLow) / domainSpan, 0, 1)
            let bandWidth = max(width * max(bandEnd - bandStart, 0.025), 3)
            let marker = clamp((CGFloat(value) - domainLow) / domainSpan, 0, 1)
            let medianPosition = clamp((CGFloat(median) - domainLow) / domainSpan, 0, 1)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.08))
                    .frame(width: width, height: 4)
                Capsule()
                    .fill(Color.gvGreen.opacity(0.30))
                    .frame(width: bandWidth, height: 4)
                    .offset(x: min(width * bandStart, width - bandWidth))
                Rectangle()
                    .fill(Color.gvMuted.opacity(0.85))
                    .frame(width: 1, height: 9)
                    .offset(x: clamp(width * medianPosition - 0.5, 0, width - 1))
                Circle()
                    .fill(Color.gvRose)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Color.gvSurface, lineWidth: 1.5))
                    .offset(x: clamp(width * marker - 4.5, 0, width - 9))
            }
            .frame(width: width, height: 10, alignment: .leading)
        }
        .frame(height: 10)
    }

    private func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        min(max(value, low), max(low, high))
    }
}

// MARK: - Formatting

enum BaselineFormat {
    static func suffix(for kind: String) -> String {
        switch kind {
        case "bpm": return "bpm"
        case "ms": return "ms"
        case "percent": return "%"
        case "br_min": return "br/min"
        case "steps": return "steps"
        case "km": return "km"
        case "minutes": return "min"
        case "kcal": return "kcal"
        case "ml": return "mL"
        case "floors": return "floors"
        case "vo2": return "mL/kg/min"
        default: return ""
        }
    }

    static func number(_ value: Double, kind: String, digits: Int) -> String {
        switch kind {
        case "steps":
            return Format.intText(Int(value.rounded()))
        case "km":
            return Format.doubleText(value / 1000.0, digits: 2)
        case "duration":
            return durationText(value)
        default:
            return Format.doubleText(value, digits: digits)
        }
    }

    static func value(_ value: Double, kind: String, digits: Int) -> String {
        switch kind {
        case "score":
            return "\(Format.doubleText(value, digits: 0)) / 100"
        case "duration":
            return durationText(value)
        case "load":
            return Format.doubleText(value, digits: 0)
        default:
            let text = number(value, kind: kind, digits: digits)
            let unit = suffix(for: kind)
            return unit.isEmpty ? text : "\(text) \(unit)"
        }
    }

    static func range(_ low: Double, _ high: Double, kind: String, digits: Int) -> String {
        switch kind {
        case "score":
            return "\(Format.doubleText(low, digits: 0))–\(Format.doubleText(high, digits: 0)) / 100"
        case "duration":
            return "\(durationText(low))–\(durationText(high))"
        case "load":
            return "\(Format.doubleText(low, digits: 0))–\(Format.doubleText(high, digits: 0))"
        default:
            let text = "\(number(low, kind: kind, digits: digits))–\(number(high, kind: kind, digits: digits))"
            let unit = suffix(for: kind)
            return unit.isEmpty ? text : "\(text) \(unit)"
        }
    }

    static func durationText(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        guard total > 0 else { return "0m" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m" }
        return "\(total)s"
    }
}
