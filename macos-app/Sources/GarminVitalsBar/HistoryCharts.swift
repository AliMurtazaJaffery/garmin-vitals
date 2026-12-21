// HistoryCharts.swift
// Additional native Swift Charts used by the long-term Trends section:
// daily steps, sleep score vs training readiness, training load and weight.

import SwiftUI
import Charts

struct HistoryPoint: Identifiable {
    let id = UUID()
    let date: Date
    let value: Double
    let series: String
}

struct HistorySeries {
    let name: String
    let color: Color
    let points: [HistoryPoint]
}

private func historyEmpty(_ message: String = "No data in this range") -> some View {
    Text(message)
        .font(.system(size: 12))
        .foregroundStyle(Color.gvMuted)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
}

/// Reusable multi-series line chart styled like the dashboard's existing charts.
struct HistoryLineChart: View {
    let series: [HistorySeries]
    var yDomain: ClosedRange<Double>? = nil
    var showSymbols: Bool = true

    private var allPoints: [HistoryPoint] { series.flatMap(\.points) }
    private var colors: [String: Color] {
        Dictionary(uniqueKeysWithValues: series.map { ($0.name, $0.color) })
    }
    private var computedDomain: ClosedRange<Double> {
        if let yDomain { return yDomain }
        let values = allPoints.map(\.value)
        guard let low = values.min(), let high = values.max() else { return 0...100 }
        if abs(high - low) < 0.001 {
            let pad = max(1, abs(high) * 0.05)
            return (low - pad)...(high + pad)
        }
        let pad = max(1.0, (high - low) * 0.14)
        return (low - pad)...(high + pad)
    }

    var body: some View {
        if allPoints.isEmpty {
            historyEmpty()
        } else {
            Chart(allPoints) { point in
                LineMark(
                    x: .value("Day", point.date, unit: .day),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(by: .value("Metric", point.series))
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
                if showSymbols {
                    PointMark(
                        x: .value("Day", point.date, unit: .day),
                        y: .value("Value", point.value)
                    )
                    .foregroundStyle(by: .value("Metric", point.series))
                    .symbolSize(allPoints.count > 60 ? 8 : 20)
                }
            }
            .chartForegroundStyleScale(domain: series.map(\.name), range: series.map(\.color))
            .chartYScale(domain: computedDomain)
            .chartLegend(position: .top, alignment: .trailing, spacing: 8)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { _ in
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

/// Daily step bars across the selected range.
struct StepsChart: View {
    let history: [DailyVitals]

    private var points: [(date: Date, steps: Double)] {
        history.compactMap { row in
            guard let day = Format.parseDay(row.date), let steps = row.steps, steps > 0 else { return nil }
            return (day, Double(steps))
        }
    }

    var body: some View {
        if points.isEmpty {
            historyEmpty()
        } else {
            Chart(points, id: \.date) { point in
                BarMark(
                    x: .value("Day", point.date, unit: .day),
                    y: .value("Steps", point.steps)
                )
                .foregroundStyle(Color.gvSky.gradient)
                .cornerRadius(points.count > 45 ? 1 : 3)
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.04))
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                        .font(.system(size: 10))
                        .foregroundStyle(Color.gvMuted)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text(number >= 1000 ? "\(Int((number / 1000).rounded()))k" : "\(Int(number))")
                                .font(.system(size: 10))
                                .foregroundStyle(Color.gvMuted)
                        }
                    }
                }
            }
        }
    }
}

/// Sleep score vs training readiness (both 0–100).
struct SleepReadinessChart: View {
    let history: [DailyVitals]

    private var series: [HistorySeries] {
        var sleep: [HistoryPoint] = []
        var readiness: [HistoryPoint] = []
        for row in history {
            guard let day = Format.parseDay(row.date) else { continue }
            if let score = row.sleepScore {
                sleep.append(HistoryPoint(date: day, value: Double(score), series: "Sleep score"))
            }
            if let ready = row.trainingReadiness {
                readiness.append(HistoryPoint(date: day, value: Double(ready), series: "Training readiness"))
            }
        }
        return [
            HistorySeries(name: "Sleep score", color: .gvIndigo, points: sleep),
            HistorySeries(name: "Training readiness", color: .gvGreen, points: readiness),
        ]
    }

    var body: some View {
        HistoryLineChart(series: series, yDomain: 0...100)
    }
}

/// Acute vs chronic training load across the selected range.
struct TrainingLoadChart: View {
    let history: [DailyVitals]

    private var series: [HistorySeries] {
        var acute: [HistoryPoint] = []
        var chronic: [HistoryPoint] = []
        for row in history {
            guard let day = Format.parseDay(row.date) else { continue }
            if let value = row.acuteLoad, value > 0 {
                acute.append(HistoryPoint(date: day, value: value, series: "Acute load"))
            }
            if let value = row.chronicLoad, value > 0 {
                chronic.append(HistoryPoint(date: day, value: value, series: "Chronic load"))
            }
        }
        return [
            HistorySeries(name: "Acute load", color: .gvAmber, points: acute),
            HistorySeries(name: "Chronic load", color: .gvSky, points: chronic),
        ]
    }

    var body: some View {
        if series.allSatisfy({ $0.points.isEmpty }) {
            historyEmpty("No training load data in this range")
        } else {
            HistoryLineChart(series: series)
        }
    }
}

/// Weight readings over time (usually few points because weigh-ins are manual).
struct WeightChart: View {
    let weighIns: [BodyComposition]

    private var series: [HistorySeries] {
        let points: [HistoryPoint] = weighIns.compactMap { row in
            guard let weight = row.weightKg, let day = Format.parseDay(row.calendarDate) else { return nil }
            return HistoryPoint(date: day, value: weight, series: "Weight (kg)")
        }
        return [HistorySeries(name: "Weight (kg)", color: .gvViolet, points: points)]
    }

    var body: some View {
        if series.first?.points.count ?? 0 < 2 {
            historyEmpty("Add at least two weigh-ins to see a trend")
        } else {
            HistoryLineChart(series: series)
        }
    }
}
