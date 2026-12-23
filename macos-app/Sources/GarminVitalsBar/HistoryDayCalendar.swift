// HistoryDayCalendar.swift
// Compact month calendar used by Current Values to jump between recorded
// days. Days without data are dimmed and disabled; dots mark days with data.

import SwiftUI

struct HistoryDayCalendar: View {
    let selectedDate: String
    let dataDates: Set<String>
    let latestDate: String
    let onSelect: (String) -> Void

    @State private var visibleMonth: Date

    init(
        selectedDate: String,
        dataDates: Set<String>,
        latestDate: String,
        onSelect: @escaping (String) -> Void
    ) {
        self.selectedDate = selectedDate
        self.dataDates = dataDates
        self.latestDate = latestDate
        self.onSelect = onSelect
        let anchor = Format.parseDay(selectedDate) ?? Date()
        let calendar = Calendar.current
        let comps = calendar.dateComponents([.year, .month], from: anchor)
        _visibleMonth = State(initialValue: calendar.date(from: comps) ?? anchor)
    }

    private var calendar: Calendar { Calendar.current }

    private var monthStart: Date {
        let comps = calendar.dateComponents([.year, .month], from: visibleMonth)
        return calendar.date(from: comps) ?? visibleMonth
    }

    private var latestMonthStart: Date {
        let anchor = Format.parseDay(latestDate) ?? Date()
        let comps = calendar.dateComponents([.year, .month], from: anchor)
        return calendar.date(from: comps) ?? anchor
    }

    private var canGoForward: Bool {
        monthStart < latestMonthStart
    }

    private var daysInMonth: Int {
        calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 30
    }

    private var leadingEmpty: Int {
        let weekday = calendar.component(.weekday, from: monthStart)
        return (weekday - calendar.firstWeekday + 7) % 7
    }

    private var cells: [Date?] {
        var result: [Date?] = Array(repeating: nil, count: leadingEmpty)
        for offset in 0..<daysInMonth {
            if let date = calendar.date(byAdding: .day, value: offset, to: monthStart) {
                result.append(date)
            }
        }
        return result
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortWeekdaySymbols
        return (0..<7).map { offset in
            symbols[(calendar.firstWeekday - 1 + offset) % 7]
        }
    }

    private func dayKey(_ date: Date) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    private func monthTitle(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMMy")
        return formatter.string(from: date)
    }

    private func shiftMonth(_ delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: monthStart) {
            visibleMonth = next
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Button {
                    shiftMonth(-1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.gvText)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("Previous month")
                .accessibilityLabel("Previous month")

                Spacer(minLength: 4)
                Text(monthTitle(monthStart))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Spacer(minLength: 4)

                Button {
                    shiftMonth(1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(canGoForward ? Color.gvText : Color.gvMuted.opacity(0.35))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .disabled(!canGoForward)
                .help(canGoForward ? "Next month" : "Latest recorded month")
                .accessibilityLabel("Next month")
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.gvMuted)
                        .frame(maxWidth: .infinity)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                    if let date {
                        dayCell(date)
                    } else {
                        Color.clear
                            .frame(height: 31)
                    }
                }
            }

            Divider().overlay(Color.gvBorder)

            HStack(spacing: 5) {
                Circle().fill(Color.gvGreen).frame(width: 5, height: 5)
                Text("Recorded day")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.gvMuted)
                Spacer(minLength: 4)
                Circle()
                    .stroke(Color.gvGreen.opacity(0.7), lineWidth: 1)
                    .frame(width: 7, height: 7)
                Text("Latest \(Format.shortDate(day: latestDate))")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.gvMuted)
            }
        }
        .padding(12)
        .frame(width: 274)
        .background(Color.gvSurface)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .preferredColorScheme(.dark)
    }

    private func dayCell(_ date: Date) -> some View {
        let key = dayKey(date)
        let hasData = dataDates.contains(key)
        let isSelected = key == selectedDate
        let isLatest = key == latestDate
        let dayNumber = calendar.component(.day, from: date)

        return Button {
            onSelect(key)
        } label: {
            VStack(spacing: 1) {
                Text("\(dayNumber)")
                    .font(.system(size: 11, weight: isSelected ? .bold : (hasData ? .semibold : .regular)))
                    .monospacedDigit()
                    .foregroundStyle(
                        isSelected
                            ? Color.gvInk
                            : (hasData ? Color.gvText : Color.gvMuted.opacity(0.42))
                    )
                    .frame(width: 27, height: 24)
                    .background(
                        Circle().fill(isSelected ? Color.gvGreen : Color.clear)
                    )
                    .overlay(
                        Circle().stroke(
                            isLatest && !isSelected ? Color.gvGreen.opacity(0.6) : Color.clear,
                            lineWidth: 1
                        )
                    )
                Circle()
                    .fill(hasData ? (isSelected ? Color.gvInk.opacity(0.75) : Color.gvGreen) : Color.clear)
                    .frame(width: 3.5, height: 3.5)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 31)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!hasData)
        .help(hasData ? (isLatest ? "Latest recorded day" : "Recorded day") : "No Garmin data")
        .accessibilityLabel(
            hasData
                ? "\(Format.dayTitle(day: key))\(isSelected ? ", selected" : "")\(isLatest ? ", latest" : "")"
                : "\(Format.shortDate(day: key)), no data"
        )
    }
}
