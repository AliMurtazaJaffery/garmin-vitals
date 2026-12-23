// CurrentValuesView.swift
// "Current Values" dashboard tab: recorded readings for a selected day
// (defaults to the latest day), presented as vertically stacked, icon-rich
// section cards with metric tiles, progress bars, captions and info icons.
// A date navigator + calendar lets you browse every recorded day in the archive.

import SwiftUI

struct CurrentValuesView: View {
    @EnvironmentObject private var store: AppStore
    @State private var insightTarget: AnalysisTarget?
    @State private var selectedDate: String?
    @State private var showCalendar = false
    @State private var selectedSectionKey = "recovery"

    private struct ValueItem: Identifiable {
        let id = UUID()
        let label: String
        let value: String
        let infoKey: String
        let icon: String
        let tint: Color
        let caption: String?
        let progress: Double?
        /// Explicit baseline metric key when it differs from `infoKey` (e.g. floors up/down, overnight SpO₂).
        let outlierKey: String?

        init(
            label: String,
            value: String,
            infoKey: String,
            icon: String,
            tint: Color,
            caption: String? = nil,
            progress: Double? = nil,
            outlierKey: String? = nil
        ) {
            self.label = label
            self.value = value
            self.infoKey = infoKey
            self.icon = icon
            self.tint = tint
            self.caption = caption
            self.progress = progress
            self.outlierKey = outlierKey
        }
    }

    private struct ValueSection: Identifiable {
        var id: String { focusKey }
        let title: String
        let subtitle: String
        let icon: String
        let accent: Color
        let focusKey: String
        let badge: String?
        let badgeKey: String?
        let badgeTint: Color
        let badgeOutlierKey: String?
        let showsSleepStages: Bool
        let showsNapBreakdown: Bool
        let items: [ValueItem]

        init(
            title: String,
            subtitle: String,
            icon: String,
            accent: Color,
            focusKey: String,
            badge: String? = nil,
            badgeKey: String? = nil,
            badgeTint: Color = .gvGreen,
            badgeOutlierKey: String? = nil,
            showsSleepStages: Bool = false,
            showsNapBreakdown: Bool = false,
            items: [ValueItem]
        ) {
            self.title = title
            self.subtitle = subtitle
            self.icon = icon
            self.accent = accent
            self.focusKey = focusKey
            self.badge = badge
            self.badgeKey = badgeKey
            self.badgeTint = badgeTint
            self.badgeOutlierKey = badgeOutlierKey
            self.showsSleepStages = showsSleepStages
            self.showsNapBreakdown = showsNapBreakdown
            self.items = items
        }
    }

    /// Days with at least one core reading — keeps sparse status-only rows out of
    /// the day navigator (matches the backend's "latest meaningful day" rule).
    private var archiveRows: [DailyVitals] {
        var rows = store.history.filter { hasMeaningfulData($0) }
        if let v = store.today?.vitals, hasMeaningfulData(v),
           !rows.contains(where: { $0.date == v.date }) {
            rows.append(v)
            rows.sort { $0.date < $1.date }
        }
        return rows
    }

    private func hasMeaningfulData(_ v: DailyVitals) -> Bool {
        v.steps != nil
            || v.sleepScore != nil
            || v.sleepDurationSec != nil
            || v.restingHr != nil
            || v.hrvLastNightAvg != nil
            || v.bodyBatteryCurrent != nil
            || v.stressAvg != nil
            || v.trainingReadiness != nil
            || v.caloriesTotal != nil
            || v.vo2Max != nil
            || v.napCount != nil
            || v.napTotalSec != nil
    }

    private var selectedRow: DailyVitals? {
        if let selectedDate, let match = archiveRows.first(where: { $0.date == selectedDate }) {
            return match
        }
        return archiveRows.last
    }

    private var selectedIndex: Int? {
        guard let row = selectedRow else { return nil }
        return archiveRows.firstIndex(where: { $0.date == row.date })
    }

    private var latestRecordedDate: String? { archiveRows.last?.date }

    private var isViewingLatest: Bool {
        guard let row = selectedRow else { return true }
        return row.date == latestRecordedDate
    }

    private func baselines(for date: String) -> BaselinesResponse? {
        if let cached = store.baselinesByDate[date] { return cached }
        if store.baselines?.asOf == date { return store.baselines }
        return nil
    }

    private func weight(onOrBefore day: String) -> BodyComposition? {
        let weighIns = (store.insights?.bodyComposition ?? [])
            .filter { $0.calendarDate <= day && $0.weightKg != nil }
        return weighIns.last
    }

    private func vo2(onOrBefore day: String) -> (value: Double, date: String)? {
        guard let row = archiveRows.last(where: { $0.date <= day && $0.vo2Max != nil }),
              let value = row.vo2Max else { return nil }
        return (value, row.date)
    }

    private func stepDay(_ delta: Int) {
        guard let index = selectedIndex else { return }
        let target = index + delta
        guard archiveRows.indices.contains(target) else { return }
        let day = archiveRows[target].date
        selectedDate = day == latestRecordedDate ? nil : day
    }

    private func selectDay(_ day: String) {
        selectedDate = day == latestRecordedDate ? nil : day
        showCalendar = false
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.gvSky)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Current Values")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color.gvText)
                        if let row = selectedRow {
                            Text(isViewingLatest
                                 ? "Latest readings · \(Format.dayTitle(day: row.date))"
                                 : "Viewing \(Format.dayTitle(day: row.date)) · earlier recorded day")
                                .font(.system(size: 10.5))
                                .foregroundStyle(isViewingLatest ? Color.gvMuted : Color.gvAmber)
                        }
                    }
                }
                Spacer(minLength: 8)
                if let row = selectedRow, let index = selectedIndex {
                    dayNavigator(row: row, index: index)
                }
            }

            if let v = selectedRow {
                let dayBaselines = baselines(for: v.date)
                let allSections = sections(for: v)
                let activeSection = allSections.first(where: { $0.focusKey == selectedSectionKey }) ?? allSections.first
                VStack(alignment: .leading, spacing: 12) {
                    sectionTabs(allSections)
                    if let activeSection {
                        sectionCard(activeSection, vitals: v, baselines: dayBaselines)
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
        .task(id: selectedRow?.date ?? "") {
            if let day = selectedRow?.date {
                await store.loadBaselines(for: day)
            }
        }
        .onChange(of: archiveRows.map(\.date)) { _, dates in
            if let selectedDate, !dates.contains(selectedDate) {
                self.selectedDate = nil
            }
        }
        .sheet(item: $insightTarget) { target in
            AIAnalysisSheet(target: target)
                .environmentObject(store)
        }
    }

    // MARK: Day navigator

    private func dayNavigator(row: DailyVitals, index: Int) -> some View {
        let day = row.date
        let atStart = index <= 0
        let atEnd = index >= archiveRows.count - 1
        return HStack(spacing: 4) {
            Button {
                stepDay(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(atStart ? Color.gvMuted.opacity(0.4) : Color.gvText)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.white.opacity(0.05)))
                    .overlay(Circle().stroke(Color.gvBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(atStart)
            .help(atStart ? "Earliest recorded day" : "Previous recorded day")
            .accessibilityLabel("Previous recorded day")

            Button {
                showCalendar.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.gvGreen)
                    Text(Format.dayTitle(day: day))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.gvText)
                        .monospacedDigit()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Color.gvMuted)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.gvSurface))
                .overlay(
                    Capsule().stroke(isViewingLatest ? Color.gvBorder : Color.gvGreen.opacity(0.55), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .help("Open calendar — jump to any recorded day")
            .accessibilityLabel("Choose a recorded day, currently \(Format.dayTitle(day: day))")
            .popover(isPresented: $showCalendar, arrowEdge: .bottom) {
                HistoryDayCalendar(
                    selectedDate: day,
                    dataDates: Set(archiveRows.map(\.date)),
                    latestDate: latestRecordedDate ?? day,
                    onSelect: { picked in
                        selectDay(picked)
                    }
                )
            }

            Button {
                stepDay(1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(atEnd ? Color.gvMuted.opacity(0.4) : Color.gvText)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.white.opacity(0.05)))
                    .overlay(Circle().stroke(Color.gvBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(atEnd)
            .help(atEnd ? "Latest recorded day" : "Next recorded day")
            .accessibilityLabel("Next recorded day")

            if !isViewingLatest {
                Button {
                    selectedDate = nil
                } label: {
                    Text("Latest")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(Color.gvGreen)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.gvGreen.opacity(0.14)))
                        .overlay(Capsule().stroke(Color.gvGreen.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Jump back to the latest recorded day")
                .accessibilityLabel("Jump to latest recorded day")
            }
        }
    }

    // MARK: Section tabs

    private func sectionTabs(_ sections: [ValueSection]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(sections) { section in
                    let active = section.focusKey == selectedSectionKey
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            selectedSectionKey = section.focusKey
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: section.icon)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(active ? section.accent : Color.gvMuted)
                            Text(section.title)
                                .font(.system(size: 11, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? Color.gvText : Color.gvMuted)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(active ? section.accent.opacity(0.16) : Color.white.opacity(0.035))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(active ? section.accent.opacity(0.55) : Color.gvBorder, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Show \(section.title)")
                    .accessibilityLabel(section.title)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .padding(.vertical, 1)
        }
    }

    // MARK: Section card (selected tab)

    private func sectionCard(_ section: ValueSection, vitals: DailyVitals, baselines: BaselinesResponse?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(section.accent.opacity(0.15))
                        .frame(width: 34, height: 34)
                    Image(systemName: section.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(section.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.gvText)
                    Text(section.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.gvMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let badge = section.badge {
                    HStack(spacing: 4) {
                        Text(badge)
                            .font(.system(size: 11, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(section.badgeTint)
                        if let badgeKey = section.badgeKey {
                            MetricInfoButton(key: badgeKey, size: 9)
                        }
                        if let badgeOutlierKey = section.badgeOutlierKey {
                            OutlierBadge(metricKey: badgeOutlierKey, size: 9, baselines: baselines)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(section.badgeTint.opacity(0.12)))
                    .overlay(Capsule().stroke(section.badgeTint.opacity(0.3), lineWidth: 1))
                }
                Button {
                    let dayLabel = Format.dayTitle(day: vitals.date)
                    insightTarget = AnalysisTarget(
                        scope: "current",
                        focus: section.focusKey,
                        days: 14,
                        date: vitals.date,
                        title: "Current · \(section.title)",
                        subtitle: vitals.date == latestRecordedDate
                            ? "\(dayLabel) · latest readings + last 14 days"
                            : "\(dayLabel) · that day + prior 14 days"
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
                .help("Analyze these current \(section.title.lowercased()) values with AI")
            }

            if section.showsSleepStages {
                sleepStageBar(vitals)
            }
            if section.showsNapBreakdown && (vitals.naps != nil || vitals.napCount != nil) {
                napBreakdown(vitals)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 200), spacing: 9, alignment: .top)],
                alignment: .leading,
                spacing: 9
            ) {
                ForEach(section.items) { item in
                    metricTile(item, baselines: baselines)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [section.accent.opacity(0.13), Color.gvSurface, Color.gvSurface],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(section.accent.opacity(0.24), lineWidth: 1)
        )
    }

    private func metricTile(_ item: ValueItem, baselines: BaselinesResponse?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(item.tint.opacity(0.14))
                        .frame(width: 25, height: 25)
                    Image(systemName: item.icon)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(item.tint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        Text(item.label)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.gvMuted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        MetricInfoButton(key: item.infoKey, size: 8.5)
                    }
                    HStack(spacing: 4) {
                        Text(item.value)
                            .font(.system(size: 13.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(item.value == "—" ? Color.gvMuted : Color.gvText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        OutlierBadge(metricKey: item.outlierKey ?? item.infoKey, size: 10, baselines: baselines)
                    }
                }
                Spacer(minLength: 0)
            }
            if let progress = item.progress {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.07))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [item.tint, item.tint.opacity(0.55)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(3, geometry.size.width * min(max(progress, 0), 1)))
                    }
                }
                .frame(height: 4)
                .padding(.top, 1)
            }
            if let caption = item.caption, !caption.isEmpty {
                Text(caption)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.18))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    // MARK: Sleep stages distribution bar

    @ViewBuilder
    private func sleepStageBar(_ v: DailyVitals) -> some View {
        let stages: [(label: String, seconds: Int, color: Color)] = [
            ("Deep", v.sleepDeepSec ?? 0, .gvIndigo),
            ("Light", v.sleepLightSec ?? 0, .gvSky),
            ("REM", v.sleepRemSec ?? 0, .gvViolet),
            ("Awake", v.sleepAwakeSec ?? 0, .gvAmber),
        ]
        let total = stages.reduce(0) { $0 + $1.seconds }
        if total > 0 {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 4) {
                    Text("SLEEP STAGES")
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.7)
                        .foregroundStyle(Color.gvMuted)
                    MetricInfoButton(key: "sleep_stages", size: 9)
                }
                GeometryReader { geometry in
                    let visibleCount = stages.filter { $0.seconds > 0 }.count
                    let spacing = CGFloat(max(0, visibleCount - 1)) * 2
                    let usable = max(0, geometry.size.width - spacing)
                    HStack(spacing: 2) {
                        ForEach(Array(stages.enumerated()), id: \.offset) { _, stage in
                            if stage.seconds > 0 {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(stage.color)
                                    .frame(width: max(2, usable * CGFloat(stage.seconds) / CGFloat(total)))
                            }
                        }
                    }
                }
                .frame(height: 8)
                HStack(spacing: 12) {
                    ForEach(Array(stages.enumerated()), id: \.offset) { _, stage in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(stage.color)
                                .frame(width: 5, height: 5)
                            Text(stage.label)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.gvMuted)
                            Text(Format.hoursMinutes(fromSeconds: stage.seconds))
                                .font(.system(size: 9.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Color.gvText)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.black.opacity(0.16))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.gvBorder, lineWidth: 1)
            )
        }
    }

    // MARK: Nap breakdown

    @ViewBuilder
    private func napBreakdown(_ v: DailyVitals) -> some View {
        let naps = v.naps ?? []
        let totalSec = v.napTotalSec ?? naps.reduce(0) { $0 + ($1.durationSec ?? 0) }
        let count = v.napCount ?? naps.count
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Text("NAPS")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.7)
                    .foregroundStyle(Color.gvMuted)
                MetricInfoButton(key: "naps", size: 9)
                Spacer(minLength: 4)
                if naps.isEmpty || totalSec <= 0 {
                    Text("None recorded")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.gvMuted)
                } else {
                    Text("\(count) nap\(count == 1 ? "" : "s") · \(Format.compactDuration(seconds: totalSec)) total")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.gvText)
                }
            }
            if !naps.isEmpty {
                VStack(spacing: 5) {
                    ForEach(naps) { nap in
                        HStack(alignment: .center, spacing: 8) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.gvIndigo.opacity(0.16))
                                    .frame(width: 22, height: 22)
                                Image(systemName: "bed.double.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Color.gvIndigo)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(nap.startClock) – \(nap.endClock)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.gvText)
                                Text(nap.feedbackText ?? "Recorded nap")
                                    .font(.system(size: 9))
                                    .foregroundStyle(Color.gvMuted)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.78)
                            }
                            Spacer(minLength: 4)
                            Text(nap.durationText)
                                .font(.system(size: 11, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(Color.gvText)
                            Text(nap.sourceText)
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(Color.gvMuted)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.white.opacity(0.06)))
                                .overlay(Capsule().stroke(Color.gvBorder, lineWidth: 1))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.black.opacity(0.14))
                        )
                    }
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.16))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    // MARK: Sections

    private func sections(for v: DailyVitals) -> [ValueSection] {
        let sleepWindow: String = {
            guard let start = v.sleepStart, let end = v.sleepEnd else { return "—" }
            let a = Format.timeOfDay(fromISO: start) ?? "—"
            let b = Format.timeOfDay(fromISO: end) ?? "—"
            return "\(a) – \(b)"
        }()
        let sleepNeedText = v.sleepNeedMin.map { Format.compactDuration(seconds: $0 * 60) } ?? "—"
        let sleepProgress: Double? = {
            guard let duration = v.sleepDurationSec, let need = v.sleepNeedMin, need > 0 else { return nil }
            return min(max(Double(duration) / Double(need * 60), 0), 1)
        }()
        let sleepDurationCaption: String? = v.sleepNeedMin.map {
            "Target \(Format.compactDuration(seconds: $0 * 60))"
        }

        let stepsValue = v.steps.map { Format.intText($0) } ?? "—"
        let stepsProgress: Double? = {
            guard let steps = v.steps, let goal = v.stepsGoal, goal > 0 else { return nil }
            return min(max(Double(steps) / Double(goal), 0), 1)
        }()
        let stepsCaption: String? = v.stepsGoal.map { "Goal \(Format.intText($0)) steps" }

        let intensityModerate = v.intensityModerateMin ?? 0
        let intensityVigorous = v.intensityVigorousMin ?? 0
        let intensityTotal = intensityModerate + 2 * intensityVigorous
        let hasIntensity = v.intensityModerateMin != nil || v.intensityVigorousMin != nil
        let intensityValue: String = hasIntensity
            ? (v.intensityGoalMin.map { "\(Format.intText(intensityTotal)) / \(Format.intText($0)) min" } ?? "\(Format.intText(intensityTotal)) min")
            : "—"
        let intensityProgress: Double? = (hasIntensity && (v.intensityGoalMin ?? 0) > 0)
            ? min(max(Double(intensityTotal) / Double(v.intensityGoalMin ?? 1), 0), 1)
            : nil
        let intensityCaption: String? = hasIntensity
            ? "\(Format.intText(intensityModerate)) moderate · \(Format.intText(intensityVigorous)) vigorous (×2)"
            : nil

        let hydrationValue: String = {
            guard let ml = v.hydrationMl else { return "—" }
            if let goal = v.hydrationGoalMl, goal > 0 {
                return "\(Format.intText(ml)) / \(Format.intText(goal)) mL"
            }
            return "\(Format.intText(ml)) mL"
        }()
        let hydrationProgress: Double? = {
            guard let ml = v.hydrationMl, let goal = v.hydrationGoalMl, goal > 0 else { return nil }
            return min(max(Double(ml) / Double(goal), 0), 1)
        }()
        let hydrationCaption: String? = v.hydrationGoalMl.map { "Goal \(Format.intText($0)) mL" }

        let hrvStatusText = Format.displayCode(v.hrvStatus)
        let hrvStatusTint: Color = {
            let status = (v.hrvStatus ?? "").uppercased()
            if status.isEmpty { return .gvMuted }
            return status == "BALANCED" ? .gvGreen : .gvAmber
        }()
        let hrvBaselineCaption: String? = {
            if let low = v.hrvBaselineLow, let high = v.hrvBaselineHigh {
                return "Baseline \(Format.doubleText(low, digits: 0))–\(Format.doubleText(high, digits: 0)) ms"
            }
            return nil
        }()
        let hrvFiveMinCaption: String? = v.hrvFiveMinHigh.map { "5-min high \(Format.doubleText($0, digits: 0)) ms" }

        let readinessProgress = v.trainingReadiness.map { min(max(Double($0) / 100.0, 0), 1) }
        let readinessCaption: String? = {
            let parts = [
                v.readinessLevel.map { Format.displayCode($0) },
                v.readinessFeedback.map { Format.displayCode($0) },
            ].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }()

        let acwrTint: Color = (v.acwrStatus ?? "").lowercased().contains("optimal") ? .gvGreen : .gvAmber
        let acwrValue = v.acwrPercent.map { "\(Format.doubleText($0, digits: 0))%" } ?? "—"
        let acwrCaption = v.acwrStatus.map { Format.displayCode($0) }
        let stressProgress = v.stressAvg.map { min(max(Double($0) / 100.0, 0), 1) }
        let batteryProgress = v.bodyBatteryCurrent.map { min(max(Double($0) / 100.0, 0), 1) }

        let dayWeight = weight(onOrBefore: v.date)
        let dayVo2 = vo2(onOrBefore: v.date)
        let vo2Value = dayVo2.map { "\(Format.doubleText($0.value, digits: 1)) mL/kg/min" } ?? "—"
        let vo2Caption: String? = dayVo2.map { info in
            info.date == v.date
                ? "Reading \(Format.shortDate(day: info.date))"
                : "Latest before · \(Format.shortDate(day: info.date))"
        }
        let weightText: String = dayWeight?.weightKg.map { "\(Format.doubleText($0, digits: 1)) kg" } ?? "—"
        let bmiText: String = dayWeight?.bmi.map { Format.doubleText($0, digits: 1) } ?? "—"
        let weightCaption: String? = dayWeight.map {
            $0.calendarDate == v.date
                ? "Weigh-in \(Format.shortDate(day: $0.calendarDate))"
                : "Last weigh-in · \(Format.shortDate(day: $0.calendarDate))"
        }
        let weightBodyCaption: String? = dayWeight.map {
            let prefix = $0.calendarDate == v.date ? "From weigh-in" : "From last weigh-in"
            return "\(prefix) \(Format.shortDate(day: $0.calendarDate))"
        }
        let respirationRange: String = {
            switch (v.respirationMin, v.respirationMax) {
            case let (low?, high?):
                return "\(Format.doubleText(low, digits: 1))–\(Format.doubleText(high, digits: 1)) br/min"
            default:
                return "—"
            }
        }()

        let trainingStatusBadge = v.trainingStatus.map { Format.displayCode($0) }
        let trainingStatusTint: Color = (v.trainingStatus ?? "").lowercased().contains("productive") ? .gvGreen : .gvAmber
        let sleepScoreBadge = v.sleepScore.map { "\(Format.intText($0)) / 100" }
        let napList = v.naps ?? []
        let napCount = v.napCount ?? (v.naps != nil ? napList.count : nil)
        let napTotal = v.napTotalSec ?? (v.naps != nil ? napList.reduce(0) { $0 + ($1.durationSec ?? 0) } : nil)
        let napTileValue: String = {
            guard napCount != nil || napTotal != nil else { return "—" }
            guard let total = napTotal, total > 0 else { return "None" }
            return Format.compactDuration(seconds: total)
        }()
        let napTileCaption: String? = {
            guard let count = napCount else { return nil }
            if count <= 0 { return "No naps recorded" }
            return "\(count) nap\(count == 1 ? "" : "s") today"
        }()
        let sleepQualityTint: Color = {
            switch (v.sleepQuality ?? "").uppercased() {
            case "EXCELLENT", "GOOD": return .gvGreen
            case "FAIR": return .gvAmber
            case "POOR": return .gvRose
            default: return .gvIndigo
            }
        }()

        return [
            ValueSection(
                title: "Recovery & Training",
                subtitle: "Energy, heart rate variability, stress, readiness and training load",
                icon: "heart.fill",
                accent: .gvRose,
                focusKey: "recovery",
                badge: trainingStatusBadge,
                badgeKey: trainingStatusBadge == nil ? nil : "training_status",
                badgeTint: trainingStatusTint,
                items: [
                    ValueItem(
                        label: "Body Battery",
                        value: v.bodyBatteryCurrent.map { "\(Format.intText($0)) / 100" } ?? "—",
                        infoKey: "body_battery",
                        icon: "battery.75percent",
                        tint: .gvGreen,
                        caption: "High \(Format.intText(v.bodyBatteryHigh)) · Low \(Format.intText(v.bodyBatteryLow))",
                        progress: batteryProgress
                    ),
                    ValueItem(
                        label: "Resting HR",
                        value: intUnit(v.restingHr, "bpm"),
                        infoKey: "resting_hr",
                        icon: "waveform.path.ecg",
                        tint: .gvRose,
                        caption: "Day range \(Format.intText(v.minHr))–\(Format.intText(v.maxHr)) bpm"
                    ),
                    ValueItem(
                        label: "HRV last night",
                        value: doubleUnit(v.hrvLastNightAvg, "ms"),
                        infoKey: "hrv_last_night",
                        icon: "heart.fill",
                        tint: .gvRose,
                        caption: hrvFiveMinCaption
                    ),
                    ValueItem(
                        label: "HRV status",
                        value: hrvStatusText,
                        infoKey: "hrv_status",
                        icon: "checkmark.seal.fill",
                        tint: hrvStatusTint,
                        caption: hrvBaselineCaption
                    ),
                    ValueItem(
                        label: "HRV weekly avg",
                        value: doubleUnit(v.hrvWeeklyAvg, "ms"),
                        infoKey: "hrv_weekly",
                        icon: "chart.line.uptrend.xyaxis",
                        tint: .gvRose
                    ),
                    ValueItem(
                        label: "Stress avg",
                        value: v.stressAvg.map { "\(Format.intText($0)) / 100" } ?? "—",
                        infoKey: "stress",
                        icon: "bolt.fill",
                        tint: .gvAmber,
                        caption: "Peak \(Format.intText(v.stressMax))",
                        progress: stressProgress
                    ),
                    ValueItem(
                        label: "Stress max",
                        value: Format.intText(v.stressMax),
                        infoKey: "stress_max",
                        icon: "bolt.fill",
                        tint: .gvAmber
                    ),
                    ValueItem(
                        label: "Training readiness",
                        value: v.trainingReadiness.map { "\(Format.intText($0)) / 100" } ?? "—",
                        infoKey: "training_readiness",
                        icon: "speedometer",
                        tint: .gvGreen,
                        caption: readinessCaption,
                        progress: readinessProgress
                    ),
                    ValueItem(
                        label: "Acute load",
                        value: Format.doubleText(v.acuteLoad, digits: 0),
                        infoKey: "acute_load",
                        icon: "chart.bar.fill",
                        tint: .gvAmber,
                        caption: "Recent ~7-day training stress"
                    ),
                    ValueItem(
                        label: "Chronic load",
                        value: Format.doubleText(v.chronicLoad, digits: 0),
                        infoKey: "chronic_load",
                        icon: "chart.bar.fill",
                        tint: .gvIndigo,
                        caption: "Longer-term base (~4 weeks)"
                    ),
                    ValueItem(
                        label: "ACWR",
                        value: acwrValue,
                        infoKey: "acwr",
                        icon: "gauge.with.dots.needle.50percent",
                        tint: acwrTint,
                        caption: acwrCaption
                    ),
                ]
            ),
            ValueSection(
                title: "Sleep",
                subtitle: "Last night's sleep quality, stages and overnight recovery",
                icon: "moon.stars.fill",
                accent: .gvIndigo,
                focusKey: "sleep",
                badge: sleepScoreBadge,
                badgeKey: sleepScoreBadge == nil ? nil : "sleep_score",
                badgeTint: sleepQualityTint,
                badgeOutlierKey: sleepScoreBadge == nil ? nil : "sleep_score",
                showsSleepStages: true,
                showsNapBreakdown: true,
                items: [
                    ValueItem(
                        label: "Duration",
                        value: Format.hoursMinutes(fromSeconds: v.sleepDurationSec),
                        infoKey: "sleep_duration",
                        icon: "clock.fill",
                        tint: .gvIndigo,
                        caption: sleepDurationCaption,
                        progress: sleepProgress
                    ),
                    ValueItem(
                        label: "Sleep quality",
                        value: Format.displayCode(v.sleepQuality),
                        infoKey: "sleep_quality",
                        icon: "star.fill",
                        tint: sleepQualityTint
                    ),
                    ValueItem(
                        label: "Sleep window",
                        value: sleepWindow,
                        infoKey: "sleep_window",
                        icon: "bed.double.fill",
                        tint: .gvIndigo
                    ),
                    ValueItem(
                        label: "Naps",
                        value: napTileValue,
                        infoKey: "naps",
                        icon: "bed.double.fill",
                        tint: .gvIndigo,
                        caption: napTileCaption
                    ),
                    ValueItem(
                        label: "Sleep need",
                        value: sleepNeedText,
                        infoKey: "sleep_need",
                        icon: "hourglass",
                        tint: .gvIndigo,
                        caption: "Garmin personal target"
                    ),
                    ValueItem(
                        label: "Deep",
                        value: Format.hoursMinutes(fromSeconds: v.sleepDeepSec),
                        infoKey: "deep_sleep",
                        icon: "moon.fill",
                        tint: .gvIndigo
                    ),
                    ValueItem(
                        label: "Light",
                        value: Format.hoursMinutes(fromSeconds: v.sleepLightSec),
                        infoKey: "light_sleep",
                        icon: "moon.fill",
                        tint: .gvSky
                    ),
                    ValueItem(
                        label: "REM",
                        value: Format.hoursMinutes(fromSeconds: v.sleepRemSec),
                        infoKey: "rem_sleep",
                        icon: "sparkles",
                        tint: .gvViolet
                    ),
                    ValueItem(
                        label: "Awake",
                        value: Format.hoursMinutes(fromSeconds: v.sleepAwakeSec),
                        infoKey: "awake_sleep",
                        icon: "eye.fill",
                        tint: .gvAmber
                    ),
                    ValueItem(
                        label: "Avg HR",
                        value: doubleUnit(v.sleepAvgHr, "bpm"),
                        infoKey: "sleep_avg_hr",
                        icon: "heart.fill",
                        tint: .gvRose,
                        caption: "Overnight average"
                    ),
                    ValueItem(
                        label: "Avg HRV",
                        value: doubleUnit(v.sleepAvgHrv, "ms"),
                        infoKey: "sleep_avg_hrv",
                        icon: "waveform.path.ecg",
                        tint: .gvRose,
                        caption: "Overnight average"
                    ),
                    ValueItem(
                        label: "Avg respiration",
                        value: doubleUnit(v.sleepAvgRespiration, "br/min"),
                        infoKey: "sleep_avg_respiration",
                        icon: "wind",
                        tint: .gvSky,
                        caption: "Overnight average"
                    ),
                    ValueItem(
                        label: "Overnight SpO₂",
                        value: doubleUnit(v.sleepSpo2, "%"),
                        infoKey: "spo2",
                        icon: "drop.fill",
                        tint: .gvSky,
                        caption: v.sleepSpo2 == nil ? "Not reported" : "Pulse Ox overnight",
                        outlierKey: "sleep_spo2"
                    ),
                ]
            ),
            ValueSection(
                title: "Activity & Energy",
                subtitle: "Movement, intensity, calories burned and hydration",
                icon: "flame.fill",
                accent: .gvAmber,
                focusKey: "activity",
                items: [
                    ValueItem(
                        label: "Steps",
                        value: stepsValue,
                        infoKey: "steps",
                        icon: "figure.walk",
                        tint: .gvSky,
                        caption: stepsCaption,
                        progress: stepsProgress
                    ),
                    ValueItem(
                        label: "Distance",
                        value: v.distanceM.map { "\(Format.doubleText($0 / 1000.0, digits: 2)) km" } ?? "—",
                        infoKey: "distance",
                        icon: "location.fill",
                        tint: .gvSky,
                        caption: "Covered today"
                    ),
                    ValueItem(
                        label: "Intensity minutes",
                        value: intensityValue,
                        infoKey: "intensity_minutes",
                        icon: "timer",
                        tint: .gvAmber,
                        caption: intensityCaption,
                        progress: intensityProgress
                    ),
                    ValueItem(
                        label: "Calories active",
                        value: intUnit(v.caloriesActive, "kcal"),
                        infoKey: "calories_active",
                        icon: "flame.fill",
                        tint: .gvAmber,
                        caption: "Total \(Format.intText(v.caloriesTotal)) kcal"
                    ),
                    ValueItem(
                        label: "Calories total",
                        value: intUnit(v.caloriesTotal, "kcal"),
                        infoKey: "calories_total",
                        icon: "flame",
                        tint: .gvAmber,
                        caption: "Active + resting burn"
                    ),
                    ValueItem(
                        label: "Resting calories",
                        value: intUnit(v.restingCalories, "kcal"),
                        infoKey: "resting_calories",
                        icon: "bed.double.fill",
                        tint: .gvAmber,
                        caption: "Basal metabolism (BMR)"
                    ),
                    ValueItem(
                        label: "Hydration",
                        value: hydrationValue,
                        infoKey: "hydration",
                        icon: "drop.fill",
                        tint: .gvSky,
                        caption: hydrationCaption,
                        progress: hydrationProgress
                    ),
                    ValueItem(
                        label: "Floors up",
                        value: Format.intText(v.floorsUp),
                        infoKey: "floors",
                        icon: "arrow.up.circle.fill",
                        tint: .gvSky,
                        outlierKey: "floors_up"
                    ),
                    ValueItem(
                        label: "Floors down",
                        value: Format.intText(v.floorsDown),
                        infoKey: "floors",
                        icon: "arrow.down.circle.fill",
                        tint: .gvSky,
                        outlierKey: "floors_down"
                    ),
                    ValueItem(
                        label: "Body Battery high",
                        value: Format.intText(v.bodyBatteryHigh),
                        infoKey: "body_battery_high",
                        icon: "battery.100percent",
                        tint: .gvGreen
                    ),
                    ValueItem(
                        label: "Body Battery low",
                        value: Format.intText(v.bodyBatteryLow),
                        infoKey: "body_battery_low",
                        icon: "battery.25percent",
                        tint: .gvAmber
                    ),
                ]
            ),
            ValueSection(
                title: "Cardio, Oxygen & Body",
                subtitle: "Fitness, breathing, blood oxygen and body composition",
                icon: "waveform.path.ecg",
                accent: .gvSky,
                focusKey: "cardio",
                items: [
                    ValueItem(
                        label: "VO₂ max",
                        value: vo2Value,
                        infoKey: "vo2_max",
                        icon: "speedometer",
                        tint: .gvGreen,
                        caption: vo2Caption
                    ),
                    ValueItem(
                        label: "SpO₂ avg",
                        value: doubleUnit(v.spo2Avg, "%"),
                        infoKey: "spo2",
                        icon: "drop.fill",
                        tint: .gvSky,
                        caption: v.spo2Avg == nil ? "Enable Pulse Ox on watch" : "Average blood oxygen"
                    ),
                    ValueItem(
                        label: "Respiration avg",
                        value: doubleUnit(v.respirationAvg, "br/min"),
                        infoKey: "respiration_avg",
                        icon: "wind",
                        tint: .gvSky,
                        caption: "Waking average"
                    ),
                    ValueItem(
                        label: "Respiration range",
                        value: respirationRange,
                        infoKey: "respiration_range",
                        icon: "arrow.up.and.down",
                        tint: .gvSky,
                        caption: "Low – high today"
                    ),
                    ValueItem(
                        label: "Weight",
                        value: weightText,
                        infoKey: "weight",
                        icon: "scalemass.fill",
                        tint: .gvViolet,
                        caption: weightCaption
                    ),
                    ValueItem(
                        label: "BMI",
                        value: bmiText,
                        infoKey: "bmi",
                        icon: "scalemass.fill",
                        tint: .gvViolet,
                        caption: weightBodyCaption ?? "No weigh-in yet"
                    ),
                    ValueItem(
                        label: "Fitness age",
                        value: doubleUnit(v.fitnessAge, "yr"),
                        infoKey: "fitness_age",
                        icon: "person.fill",
                        tint: .gvGreen,
                        caption: v.fitnessAge == nil ? "Needs more data" : "Garmin estimate"
                    ),
                ]
            ),
        ]
    }
}
