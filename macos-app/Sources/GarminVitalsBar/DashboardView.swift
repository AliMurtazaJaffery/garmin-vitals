// DashboardView.swift
// Expanded "Garmin Vitals" window: fixed header + tab bar that distributes the
// content into focused tabs (Today, Current, Averages, Trends, History,
// Activities, AI, Notes) so all info stays available without crowding one page.

import SwiftUI
import Charts

// MARK: - Tabs

enum DashboardTab: String, CaseIterable, Identifiable {
    case today, current, averages, trends, history, activities, ai, notes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .current: return "Current"
        case .averages: return "Averages"
        case .trends: return "Trends"
        case .history: return "History"
        case .activities: return "Activities"
        case .ai: return "AI"
        case .notes: return "Notes"
        }
    }

    var icon: String {
        switch self {
        case .today: return "sun.max.fill"
        case .current: return "waveform.path.ecg"
        case .averages: return "chart.bar.fill"
        case .trends: return "chart.line.uptrend.xyaxis"
        case .history: return "clock.arrow.circlepath"
        case .activities: return "figure.run"
        case .ai: return "sparkles"
        case .notes: return "square.and.pencil"
        }
    }

    var help: String {
        switch self {
        case .today: return "Today at a Glance — key current metrics"
        case .current: return "Current Values — browse recorded days by section, with explanations"
        case .averages: return "Averages by Interval — average sleep and more for 3D…All"
        case .trends: return "Trends — charts over the selected history range"
        case .history: return "History & Records + Daily Vitals Detail"
        case .activities: return "Activities — every synced Garmin workout"
        case .ai: return "AI Recovery Brief + Ask Garmin Vitals chat"
        case .notes: return "Quick Note and recent check-ins"
        }
    }
}

// MARK: - Dashboard

struct DashboardView: View {
    init(initialTab: DashboardTab = .today) {
        _selectedTab = State(initialValue: initialTab)
    }

    @EnvironmentObject private var store: AppStore
    @State private var showSettings = false
    @State private var selectedTab: DashboardTab = .today
    @State private var trendRangeDays: Int = 30
    @State private var noteText = ""
    @State private var noteMood: Int?
    @State private var noteEnergy: Int?
    @State private var insightTarget: AnalysisTarget?

    var body: some View {
        ZStack {
            Color.gvBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    header
                    tabBar
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 10)
                .frame(maxWidth: 1060, alignment: .leading)
                .frame(maxWidth: .infinity)

                Divider()
                    .overlay(Color.gvBorder)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            banners
                            tabContent
                        }
                        .padding(20)
                        .frame(maxWidth: 1060, alignment: .leading)
                        .frame(maxWidth: .infinity)
                        .id("tabTop")
                    }
                    .task(id: store.focusChatRequest) {
                        guard store.focusChatRequest > 0 else { return }
                        selectedTab = .ai
                        try? await Task.sleep(for: .milliseconds(280))
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo("chat", anchor: .top)
                        }
                    }
                    .onChange(of: selectedTab) { _, _ in
                        withAnimation(.easeInOut(duration: 0.15)) {
                            proxy.scrollTo("tabTop", anchor: .top)
                        }
                    }
                }
            }
        }
        .frame(minWidth: 760, minHeight: 540)
        .background(Color.gvBackground)
        .preferredColorScheme(.dark)
        .task {
            store.startAutoRefresh()
            if store.promptServerSetupIfNeeded() {
                showSettings = true
            }
            if store.isServerConfigured, store.today == nil { await store.refreshAll() }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(store)
        }
        .sheet(
            isPresented: $store.showGarminLogin,
            onDismiss: { store.garminLoginSheetDismissed() }
        ) {
            GarminLoginView()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.showOpenCodeGoSheet) {
            OpenCodeGoSheet()
                .environmentObject(store)
        }
        .sheet(item: $insightTarget) { target in
            AIAnalysisSheet(target: target)
                .environmentObject(store)
        }
    }

    // MARK: Tab bar + content

    private var tabBar: some View {
        HStack(spacing: 5) {
            ForEach(DashboardTab.allCases) { tab in
                let selected = selectedTab == tab
                Button {
                    guard selectedTab != tab else { return }
                    selectedTab = tab
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 10, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(selected ? Color.gvGreen : Color.gvMuted)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selected ? Color.gvGreen.opacity(0.14) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(selected ? Color.gvGreen.opacity(0.42) : Color.clear, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tab.help)
                .accessibilityLabel(tab.help)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private var banners: some View {
        if store.isServerConfigured, let error = store.errorMessage {
            OfflineBanner(
                title: store.isOffline ? "Server offline" : "Last action failed",
                message: error,
                isRetrying: store.isLoading,
                onRetry: { Task { await store.refreshAll() } }
            )
        }

        if store.isServerConfigured, store.garminNeedsConnection {
            GarminConnectBanner(
                title: "Garmin not connected",
                message: "Connect your Garmin account (with 2FA if enabled) to sync real data from Garmin Connect.",
                actionTitle: "Connect Garmin"
            ) {
                store.promptGarminLogin(reason: nil)
            }
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        if !store.isServerConfigured {
            serverSetupCard
        } else {
            switch selectedTab {
            case .today:
                kpiSection
                TodayEnvironmentCard()
            case .current:
                CurrentValuesView()
            case .averages:
                AveragesView()
            case .trends:
                chartsSection
            case .history:
                HistoryArchiveView()
                DetailedVitalsView()
            case .activities:
                ActivitiesView()
            case .ai:
                aiContextBar
                evaluationSection
                AskAIChatView()
                    .id("chat")
            case .notes:
                notesSection
            }
        }
    }

    private var serverSetupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "server.rack")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.gvSky)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect to your Garmin Vitals server")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.gvText)
                    Text("This Mac app is an online client for your always-on VM.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.gvMuted)
                }
            }
            Text("Your Garmin archive, AI briefs, chat, Garmin tokens and OpenCode Go key live on the canonical server, shared with the iPhone PWA. Make sure Tailscale is connected on this Mac, then open Settings and enter your server's private HTTPS URL (for example https://garmin-vitals.<your-tailnet>.ts.net).")
                .font(.system(size: 12))
                .foregroundStyle(Color.gvMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showSettings = true
            } label: {
                Label("Set Server URL", systemImage: "gearshape")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(.gvGreen)
            .foregroundStyle(Color.gvInk)
        }
        .gvCard(padding: 16)
    }

    /// Local interval selector for the AI tab only — controls the context window
    /// used by both the AI Recovery Brief and Ask Garmin Vitals chat.
    private var aiContextBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "calendar")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.gvMuted)
            VStack(alignment: .leading, spacing: 1) {
                Text("AI CONTEXT WINDOW")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.7)
                    .foregroundStyle(Color.gvMuted)
                Text("Briefs + chat use \(store.aiRangeText). Name a period in chat anytime (e.g. \"in September\", \"last 60 days\", \"all time\").")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            RangeTabs(
                selection: Binding(
                    get: { store.aiRangeDays },
                    set: { newValue in store.setAIRange(newValue) }
                ),
                options: AppStore.allowedAIRanges
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.gvSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Garmin Vitals")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Color.gvText)
                    if !store.isServerConfigured {
                        StatusPill(text: "SETUP", tint: .gvAmber)
                    } else if store.health != nil {
                        StatusPill(text: "LIVE", tint: .gvGreen)
                    }
                }
                Text(headerSubtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                Task { await store.sync() }
            } label: {
                Label(store.isSyncing ? "Syncing…" : "Sync", systemImage: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .disabled(!store.isServerConfigured || store.isSyncing)

            Button {
                store.promptGarminLogin(reason: nil)
            } label: {
                Image(systemName: store.health?.hasGarminTokens == true ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .disabled(!store.isServerConfigured)
            .help(store.health?.hasGarminTokens == true ? "Garmin account — reconnect" : "Connect Garmin account")

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .help("Server settings")
        }
    }

    private var headerSubtitle: String {
        if !store.isServerConfigured { return "No server configured — open Settings to connect to your VM" }
        guard let health = store.health else { return "Waiting for the server at \(store.baseURLString)…" }
        let syncText = health.lastSync.map { "Synced \(Format.relative(from: $0))" } ?? "Not synced yet"
        let dataDate = store.today?.vitals.map { " · Latest data \(Format.shortDate(day: $0.date))" } ?? ""
        return "\(syncText) · LLM: \(health.llmProvider)\(dataDate)"
    }

    private func sectionHeader(_ title: String, trailing: String = "") -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color.gvText)
            Spacer()
            if !trailing.isEmpty {
                Text(trailing)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.gvMuted)
            }
        }
    }

    // MARK: KPI cards

    /// Resting-HR change versus the closest reading at least 7 days earlier (or the
    /// earliest available row when the range is shorter).
    private func restingHrDelta(from history: [DailyVitals]) -> (diff: Int, days: Int, previous: Int)? {
        guard history.count >= 2, let latest = history.last,
              let latestDate = Format.parseDay(latest.date), let current = latest.restingHr else {
            return nil
        }
        var previousRow: DailyVitals?
        for row in history.dropLast().reversed() {
            guard let day = Format.parseDay(row.date), row.restingHr != nil else { continue }
            previousRow = row
            let diffDays = Calendar.current.dateComponents([.day], from: day, to: latestDate).day ?? 0
            if diffDays >= 7 { break }
        }
        guard let previousRow, let previous = previousRow.restingHr,
              let previousDate = Format.parseDay(previousRow.date) else { return nil }
        let days = max(1, Calendar.current.dateComponents([.day], from: previousDate, to: latestDate).day ?? 1)
        return (current - previous, days, previous)
    }

    private var kpiSection: some View {
        let v = store.today?.vitals
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)
        let hrvDigits: Int = {
            guard let hrv = v?.hrvLastNightAvg else { return 0 }
            return abs(hrv.rounded() - hrv) > 0.05 ? 1 : 0
        }()
        let sleepCaption: String = {
            guard let v, v.sleepDurationSec != nil else { return "No sleep data" }
            var parts = [
                Format.hoursMinutes(fromSeconds: v.sleepDurationSec),
                "Deep \(Format.hoursMinutes(fromSeconds: v.sleepDeepSec))",
                "Light \(Format.hoursMinutes(fromSeconds: v.sleepLightSec))",
                "REM \(Format.hoursMinutes(fromSeconds: v.sleepRemSec))",
                "Awake \(Format.hoursMinutes(fromSeconds: v.sleepAwakeSec))",
            ]
            if let napSec = v.napTotalSec, napSec > 0 {
                let count = v.napCount ?? v.naps?.count ?? 1
                parts.append("Nap \(Format.compactDuration(seconds: napSec)) (\(count))")
            }
            return parts.joined(separator: " · ")
        }()
        let latestVo2: (value: Double, date: String?)? = {
            if let today = v?.vo2Max { return (today, nil) }
            if let row = store.history.reversed().first(where: { $0.vo2Max != nil }), let value = row.vo2Max {
                return (value, row.date)
            }
            return nil
        }()
        let vo2Caption: String = {
            guard let latestVo2 else { return "VO2 Max not recorded" }
            let text = "VO2 Max \(Format.doubleText(latestVo2.value, digits: 1)) mL/kg/min"
            if let date = latestVo2.date { return "\(text) · \(Format.shortDate(day: date))" }
            return text
        }()
        let rhrCaption: String = {
            let base = "Day range \(Format.intText(v?.minHr))–\(Format.intText(v?.maxHr)) bpm"
            guard let delta = restingHrDelta(from: store.history) else { return base }
            let trend = delta.diff == 0 ? "steady" : "\(delta.diff < 0 ? "↓" : "↑") \(abs(delta.diff)) bpm"
            return "\(base) · \(trend) vs \(delta.days)d ago"
        }()

        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Today at a Glance", trailing: v.map { Format.dayTitle(day: $0.date) } ?? "")
            if let v {
                LazyVGrid(columns: columns, spacing: 12) {
                    DashboardKPI(
                        title: "Body Battery",
                        icon: "battery.75percent",
                        value: Format.intText(v.bodyBatteryCurrent),
                        unit: v.bodyBatteryCurrent == nil ? nil : "/ 100",
                        caption: "⚡ +\(Format.intText(v.bodyBatteryCharged)) charged · −\(Format.intText(v.bodyBatteryDrained)) drained",
                        tint: .gvGreen,
                        progress: v.bodyBatteryCurrent.map { min(max(Double($0) / 100.0, 0), 1) },
                        infoKey: "body_battery"
                    )
                    DashboardKPI(
                        title: "Sleep",
                        icon: "moon.stars.fill",
                        value: Format.intText(v.sleepScore),
                        unit: v.sleepScore == nil ? nil : "/ 100",
                        caption: sleepCaption,
                        tint: .gvIndigo,
                        progress: v.sleepScore.map { min(max(Double($0) / 100.0, 0), 1) },
                        infoKey: "sleep_score"
                    )
                    DashboardKPI(
                        title: "HRV",
                        icon: "heart.fill",
                        value: Format.doubleText(v.hrvLastNightAvg, digits: hrvDigits),
                        unit: v.hrvLastNightAvg == nil ? nil : "ms",
                        caption: "7-day avg \(Format.doubleText(v.hrvWeeklyAvg, digits: 1)) ms · \((v.hrvStatus ?? "—").capitalized)",
                        tint: .gvRose,
                        progress: nil,
                        infoKey: "hrv"
                    )
                    DashboardKPI(
                        title: "Resting HR",
                        icon: "waveform.path.ecg",
                        value: Format.intText(v.restingHr),
                        unit: v.restingHr == nil ? nil : "bpm",
                        caption: rhrCaption,
                        tint: .gvRose,
                        progress: nil,
                        infoKey: "resting_hr"
                    )
                    DashboardKPI(
                        title: "Stress",
                        icon: "bolt.fill",
                        value: Format.intText(v.stressAvg),
                        unit: v.stressAvg == nil ? nil : "avg",
                        caption: "Peak \(Format.intText(v.stressMax))",
                        tint: .gvAmber,
                        progress: v.stressAvg.map { min(max(Double($0) / 100.0, 0), 1) },
                        infoKey: "stress"
                    )
                    DashboardKPI(
                        title: "Steps",
                        icon: "figure.walk",
                        value: Format.intText(v.steps),
                        unit: v.steps == nil ? nil : "steps",
                        caption: v.distanceM.map { String(format: "%.2f km covered", $0 / 1000.0) } ?? "Distance unavailable",
                        tint: .gvSky,
                        progress: v.steps.map { min(max(Double($0) / 10000.0, 0), 1) },
                        infoKey: "steps"
                    )
                    if v.trainingReadiness != nil || latestVo2 != nil {
                        if let readiness = v.trainingReadiness {
                            DashboardKPI(
                                title: "Training Readiness",
                                icon: "speedometer",
                                value: Format.intText(readiness),
                                unit: "/ 100",
                                caption: vo2Caption,
                                tint: .gvGreen,
                                progress: min(max(Double(readiness) / 100.0, 0), 1),
                                infoKey: "training_readiness"
                            )
                        } else if let latestVo2 {
                            DashboardKPI(
                                title: "VO2 Max",
                                icon: "speedometer",
                                value: Format.doubleText(latestVo2.value, digits: 1),
                                unit: "mL/kg/min",
                                caption: latestVo2.date.map { "Latest reading · \(Format.shortDate(day: $0))" } ?? "Today's reading",
                                tint: .gvGreen,
                                progress: nil,
                                infoKey: "vo2_max"
                            )
                        }
                    }
                    DashboardKPI(
                        title: "Calories",
                        icon: "flame.fill",
                        value: Format.intText(v.caloriesActive),
                        unit: v.caloriesActive == nil ? nil : "active",
                        caption: "Total \(Format.intText(v.caloriesTotal)) kcal",
                        tint: .gvAmber,
                        progress: nil,
                        infoKey: "calories_active"
                    )
                    DashboardKPI(
                        title: "SpO₂",
                        icon: "drop.fill",
                        value: v.spo2Avg == nil ? "—" : Format.doubleText(v.spo2Avg, digits: 1),
                        unit: v.spo2Avg == nil ? nil : "%",
                        caption: v.spo2Avg == nil ? "Not recorded — enable Pulse Ox on watch" : "Average blood oxygen",
                        tint: .gvSky,
                        progress: nil,
                        infoKey: "spo2"
                    )
                    DashboardKPI(
                        title: "Respiration",
                        icon: "wind",
                        value: v.respirationAvg == nil ? "—" : Format.doubleText(v.respirationAvg, digits: 1),
                        unit: v.respirationAvg == nil ? nil : "br/min",
                        caption: v.respirationAvg == nil ? "Not recorded" : "Average waking respiration",
                        tint: .gvSky,
                        progress: nil,
                        infoKey: "respiration_avg"
                    )
                }
            } else {
                Text("No vitals yet — connect your Garmin account and hit Sync to pull your data.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.gvMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 28)
                    .gvCard()
            }
        }
    }

    // MARK: AI evaluation panel

    private var evaluationSection: some View {
        let evaluation = store.latestEvaluation
        let aiChecking = store.evaluatorUsesOpenCodeGo && !store.chatStatusLoaded
        let needsKey = store.aiNeedsOpenCodeKey

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text("AI Recovery Brief")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Spacer(minLength: 6)
                if needsKey {
                    Text("OpenCode Go")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.gvMuted)
                } else if !aiChecking {
                    if store.evaluatorUsesOpenCodeGo && store.chatConfigured {
                        ModelSwitcherMenu()
                    } else if let evaluation {
                        Text("\(evaluation.provider ?? "—") · \(evaluation.model ?? "—")")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.gvMuted)
                    }
                }
                Button {
                    Task { await store.evaluate() }
                } label: {
                    HStack(spacing: 5) {
                        if store.isEvaluating {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        Text(store.isEvaluating ? "Evaluating…" : "Evaluate")
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.gvGreen)
                .foregroundStyle(Color.gvInk)
                .controlSize(.small)
                .disabled(store.isEvaluating)
                .help("Generate or refresh the AI Recovery Brief for the last \(store.aiRangeDays) days")
            }
            if aiChecking {
                HStack(spacing: 9) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Checking OpenCode Go connection…")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.gvMuted)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .gvCard()
            } else if needsKey {
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.gvGreen.opacity(0.13))
                            .frame(width: 36, height: 36)
                        Image(systemName: "key.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.gvGreen)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Connect OpenCode Go for AI briefs")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.gvText)
                        Text("The AI Recovery Brief is written by your OpenCode Go model. Add your API key once, then press Evaluate.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.gvMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            store.showOpenCodeGoSheet = true
                        } label: {
                            Label("Add OpenCode Go key", systemImage: "key.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.gvGreen)
                        .foregroundStyle(Color.gvInk)
                        .controlSize(.small)
                        .padding(.top, 3)
                    }
                    Spacer(minLength: 0)
                }
                .gvCard(padding: 16, cornerRadius: 18)
            } else if let evaluation {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 10) {
                        ReadinessBadge(label: evaluation.readinessLabel ?? "Steady", large: true)
                        Text(Readiness.descriptor(evaluation.readinessLabel))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.gvMuted)
                        Spacer(minLength: 6)
                        Text("\(AppStore.rangeDisplay(evaluation.rangeDays ?? store.aiRangeDays)) · \(Format.relative(from: evaluation.createdAt))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.gvMuted)
                    }

                    Text(evaluation.summary ?? "")
                        .font(.system(size: 13.5))
                        .foregroundStyle(Color.gvText)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(alignment: .top, spacing: 12) {
                        bulletColumn(
                            title: "Observations",
                            icon: "eye.fill",
                            items: evaluation.observationList,
                            emptyText: "No observations were returned.",
                            tint: .gvSky
                        )
                        bulletColumn(
                            title: "Recommendations",
                            icon: "checkmark.seal.fill",
                            items: evaluation.recommendationList,
                            emptyText: "No recommendations were returned.",
                            tint: .gvGreen
                        )
                    }
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.gvGreen.opacity(0.11),
                                    Color.gvSky.opacity(0.06),
                                    Color.gvSurface
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.gvGreen.opacity(0.24), lineWidth: 1)
                )
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.gvGreen)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No AI brief yet")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.gvText)
                        Text("Hit Evaluate to analyze \(store.aiRangeText) with your AI model.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.gvMuted)
                    }
                    Spacer(minLength: 0)
                }
                .gvCard()
            }
        }
    }

    private func bulletColumn(
        title: String,
        icon: String,
        items: [String],
        emptyText: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title.uppercased(), systemImage: icon)
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Color.gvMuted)
            if items.isEmpty {
                Text(emptyText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
            } else {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 7) {
                        Circle()
                            .fill(tint)
                            .frame(width: 5, height: 5)
                            .padding(.top, 5)
                        Text(item)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.gvText.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.18))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    // MARK: Charts

    private var chartsSection: some View {
        let history = AppStore.sliceHistory(store.history, days: trendRangeDays)
        let weighIns: [BodyComposition] = {
            let all = store.insights?.bodyComposition ?? []
            guard trendRangeDays > 0, trendRangeDays < AppStore.allRangeDays,
                  let latestText = store.history.last?.date,
                  let latest = Format.parseDay(latestText),
                  let cutoff = Calendar.current.date(byAdding: .day, value: -(trendRangeDays - 1), to: latest) else {
                return all
            }
            return all.filter { row in
                guard let day = Format.parseDay(row.calendarDate) else { return false }
                return day >= cutoff
            }
        }()
        let rangeCaption: String = trendRangeDays >= AppStore.allRangeDays
            ? "\(history.count) days"
            : "last \(AppStore.rangeLabel(trendRangeDays))"
        let trendSubtitle = trendRangeDays >= AppStore.allRangeDays
            ? "Trends · all history (\(history.count) days)"
            : "Trends · last \(AppStore.rangeLabel(trendRangeDays))"

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Text("Trends")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.gvText)
                if !history.isEmpty {
                    Text(rangeCaption)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.gvMuted)
                }
                Spacer(minLength: 8)
                RangeTabs(selection: $trendRangeDays, options: AppStore.allowedRanges)
            }
            if store.history.isEmpty {
                Text("No history yet — run a Sync to populate the trend charts.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.gvMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 26)
                    .gvCard()
            } else if history.isEmpty {
                Text("No data in this interval — pick another range tab.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.gvMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 26)
                    .gvCard()
            } else {
                VStack(spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        ChartCard(
                            title: "HRV & Resting HR",
                            subtitle: "HRV last-night avg (ms) vs resting HR (bpm)",
                            infoKey: "hrv",
                            onAnalyze: {
                                insightTarget = AnalysisTarget(scope: "trend", focus: "hrv_rhr", days: trendRangeDays, title: "HRV & Resting HR", subtitle: trendSubtitle)
                            }
                        ) {
                            HRVChart(history: history)
                        }
                        ChartCard(
                            title: "Body Battery & Stress",
                            subtitle: "Daily high / low and average stress (0–100)",
                            infoKey: "body_battery",
                            onAnalyze: {
                                insightTarget = AnalysisTarget(scope: "trend", focus: "body_battery_stress", days: trendRangeDays, title: "Body Battery & Stress", subtitle: trendSubtitle)
                            }
                        ) {
                            BatteryStressChart(history: history)
                        }
                    }
                    ChartCard(
                        title: "Sleep Stages",
                        subtitle: "Nightly sleep stacked by Deep, Light, REM and Awake (hours) — hover a bar for total sleep",
                        infoKey: "sleep_stages",
                        onAnalyze: {
                            insightTarget = AnalysisTarget(scope: "trend", focus: "sleep_stages", days: trendRangeDays, title: "Sleep Stages", subtitle: trendSubtitle)
                        }
                    ) {
                        SleepChart(history: history)
                    }
                    HStack(alignment: .top, spacing: 12) {
                        ChartCard(
                            title: "Steps",
                            subtitle: "Daily step total across the selected interval",
                            infoKey: "steps",
                            onAnalyze: {
                                insightTarget = AnalysisTarget(scope: "trend", focus: "steps", days: trendRangeDays, title: "Steps", subtitle: trendSubtitle)
                            }
                        ) {
                            StepsChart(history: history)
                        }
                        ChartCard(
                            title: "Sleep Score & Readiness",
                            subtitle: "Sleep score vs training readiness (0–100)",
                            infoKey: "sleep_score",
                            onAnalyze: {
                                insightTarget = AnalysisTarget(scope: "trend", focus: "sleep_readiness", days: trendRangeDays, title: "Sleep Score & Readiness", subtitle: trendSubtitle)
                            }
                        ) {
                            SleepReadinessChart(history: history)
                        }
                    }
                    HStack(alignment: .top, spacing: 12) {
                        ChartCard(
                            title: "Training Load",
                            subtitle: "Acute vs chronic training load from Garmin Training Status",
                            infoKey: "acute_load",
                            onAnalyze: {
                                insightTarget = AnalysisTarget(scope: "trend", focus: "training_load", days: trendRangeDays, title: "Training Load", subtitle: trendSubtitle)
                            }
                        ) {
                            TrainingLoadChart(history: history)
                        }
                        ChartCard(
                            title: "Weight",
                            subtitle: "Measured weigh-ins synced from Garmin Connect (kg)",
                            infoKey: "weight",
                            onAnalyze: {
                                insightTarget = AnalysisTarget(scope: "trend", focus: "weight", days: trendRangeDays, title: "Weight", subtitle: trendSubtitle)
                            }
                        ) {
                            WeightChart(weighIns: weighIns)
                        }
                    }
                }
            }
        }
    }

    // MARK: Quick note

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Quick Note", trailing: "POST /api/notes · same endpoint as the iPhone Shortcut")
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("How do you feel right now?", text: $noteText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.gvText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.black.opacity(0.25))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(Color.gvBorder, lineWidth: 1)
                        )
                        .onSubmit { submitNote() }

                    Button {
                        submitNote()
                    } label: {
                        HStack(spacing: 5) {
                            if store.isSavingNote {
                                ProgressView().controlSize(.mini)
                            }
                            Text(store.isSavingNote ? "Saving…" : "Save Note")
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.gvGreen)
                    .foregroundStyle(Color.gvInk)
                    .disabled(
                        store.isSavingNote
                            || noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }

                HStack(spacing: 18) {
                    scorePicker(title: "Mood", selection: $noteMood, tint: .gvGreen)
                    scorePicker(title: "Energy", selection: $noteEnergy, tint: .gvAmber)
                    Spacer(minLength: 0)
                }

                if !store.notes.isEmpty {
                    Divider().overlay(Color.gvBorder)
                    VStack(alignment: .leading, spacing: 7) {
                        Text("RECENT NOTES")
                            .font(.system(size: 9, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(Color.gvMuted)
                        ForEach(Array(store.notes.prefix(4))) { note in
                            HStack(alignment: .top, spacing: 9) {
                                Text(Format.relative(from: note.createdAt))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Color.gvMuted)
                                    .frame(width: 62, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(note.text)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Color.gvText.opacity(0.92))
                                        .lineLimit(2)
                                    HStack(spacing: 6) {
                                        if let mood = note.mood { noteTag("Mood \(mood)/5") }
                                        if let energy = note.energy { noteTag("Energy \(energy)/5") }
                                        Text((note.source ?? "mac").uppercased())
                                            .font(.system(size: 8.5, weight: .bold))
                                            .tracking(0.6)
                                            .foregroundStyle(Color.gvMuted.opacity(0.8))
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }
            .gvCard(padding: 14, cornerRadius: 16)
        }
    }

    private func scorePicker(title: String, selection: Binding<Int?>, tint: Color) -> some View {
        HStack(spacing: 5) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold))
                .tracking(0.7)
                .foregroundStyle(Color.gvMuted)
            ForEach(1...5, id: \.self) { value in
                let selected = selection.wrappedValue == value
                Button {
                    selection.wrappedValue = selected ? nil : value
                } label: {
                    Text("\(value)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .frame(width: 25, height: 25)
                        .foregroundStyle(selected ? Color.gvInk : Color.gvMuted)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selected ? tint : Color.white.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(selected ? tint : Color.gvBorder, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func noteTag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Color.gvMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.white.opacity(0.06), in: Capsule())
    }

    private func submitNote() {
        let text = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let mood = noteMood
        let energy = noteEnergy
        Task {
            let saved = await store.addNote(text: text, mood: mood, energy: energy)
            if saved {
                noteText = ""
                noteMood = nil
                noteEnergy = nil
                store.statusMessage = "Note saved"
            }
        }
    }
}

// MARK: - Dashboard KPI card

private struct DashboardKPI: View {
    let title: String
    let icon: String
    let value: String
    let unit: String?
    let caption: String
    let tint: Color
    let progress: Double?
    let infoKey: String?

    init(
        title: String,
        icon: String,
        value: String,
        unit: String?,
        caption: String,
        tint: Color,
        progress: Double?,
        infoKey: String? = nil
    ) {
        self.title = title
        self.icon = icon
        self.value = value
        self.unit = unit
        self.caption = caption
        self.tint = tint
        self.progress = progress
        self.infoKey = infoKey
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Text(title.uppercased())
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
                if let infoKey {
                    MetricInfoButton(key: infoKey, size: 9.5)
                }
                Spacer(minLength: 4)
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value)
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.gvText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                if let unit {
                    Text(unit)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.gvMuted)
                        .lineLimit(1)
                }
                if let infoKey {
                    OutlierBadge(infoKey: infoKey, size: 11)
                }
            }

            Text(caption)
                .font(.system(size: 10.5))
                .foregroundStyle(Color.gvMuted)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            if let progress {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [tint, tint.opacity(0.55)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(4, geometry.size.width * progress))
                    }
                }
                .frame(height: 5)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 116, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.gvSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }
}

// MARK: - Chart card container

private struct ChartCard<Content: View>: View {
    let title: String
    let subtitle: String
    let infoKey: String?
    let onAnalyze: (() -> Void)?
    let content: Content

    init(
        title: String,
        subtitle: String,
        infoKey: String? = nil,
        onAnalyze: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.infoKey = infoKey
        self.onAnalyze = onAnalyze
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.gvText)
                    if let infoKey {
                        MetricInfoButton(key: infoKey, size: 10)
                    }
                    Spacer(minLength: 0)
                    if let onAnalyze {
                        Button(action: onAnalyze) {
                            HStack(spacing: 3) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 9, weight: .semibold))
                                Text("Analyze")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(Color.gvGreen)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.gvGreen.opacity(0.12)))
                            .overlay(Capsule().stroke(Color.gvGreen.opacity(0.3), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help("Analyze this chart with AI")
                    }
                }
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(2)
            }
            content
                .frame(height: 190)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.gvSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }
}

private struct ChartPoint: Identifiable {
    let id = UUID()
    let date: Date
    let value: Double
    let series: String
}

private func chartEmptyState(_ message: String = "No data in this range") -> some View {
    Text(message)
        .font(.system(size: 12))
        .foregroundStyle(Color.gvMuted)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
}

// MARK: - HRV & Resting HR chart

private struct HRVChart: View {
    let history: [DailyVitals]

    private var points: [ChartPoint] {
        var result: [ChartPoint] = []
        for row in history {
            guard let day = Format.parseDay(row.date) else { continue }
            if let hrv = row.hrvLastNightAvg {
                result.append(ChartPoint(date: day, value: hrv, series: "HRV (ms)"))
            }
            if let rhr = row.restingHr {
                result.append(ChartPoint(date: day, value: Double(rhr), series: "Resting HR (bpm)"))
            }
        }
        return result
    }

    private var yDomain: ClosedRange<Double> {
        let values = points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return 40...80 }
        let pad = max(3, (high - low) * 0.18)
        return (low - pad)...(high + pad)
    }

    var body: some View {
        if points.isEmpty {
            chartEmptyState()
        } else {
            Chart(points) { point in
                LineMark(
                    x: .value("Day", point.date, unit: .day),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(by: .value("Metric", point.series))
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                .symbol(by: .value("Metric", point.series))
                .symbolSize(26)
            }
            .chartForegroundStyleScale([
                "HRV (ms)": Color.gvGreen,
                "Resting HR (bpm)": Color.gvRose
            ])
            .chartYScale(domain: yDomain)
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

// MARK: - Body Battery & Stress chart

private struct BatteryStressChart: View {
    let history: [DailyVitals]

    private var points: [ChartPoint] {
        var result: [ChartPoint] = []
        for row in history {
            guard let day = Format.parseDay(row.date) else { continue }
            if let high = row.bodyBatteryHigh {
                result.append(ChartPoint(date: day, value: Double(high), series: "Body Battery high"))
            }
            if let low = row.bodyBatteryLow {
                result.append(ChartPoint(date: day, value: Double(low), series: "Body Battery low"))
            }
            if let stress = row.stressAvg {
                result.append(ChartPoint(date: day, value: Double(stress), series: "Stress avg"))
            }
        }
        return result
    }

    private func dash(for series: String) -> [CGFloat] {
        series == "Body Battery low" ? [5, 4] : []
    }

    var body: some View {
        if points.isEmpty {
            chartEmptyState()
        } else {
            Chart(points) { point in
                LineMark(
                    x: .value("Day", point.date, unit: .day),
                    y: .value("Score", point.value)
                )
                .foregroundStyle(by: .value("Metric", point.series))
                .interpolationMethod(.catmullRom)
                .lineStyle(
                    StrokeStyle(
                        lineWidth: 2,
                        lineCap: .round,
                        lineJoin: .round,
                        dash: dash(for: point.series)
                    )
                )
                .symbol(by: .value("Metric", point.series))
                .symbolSize(22)
            }
            .chartForegroundStyleScale([
                "Body Battery high": Color.gvSky,
                "Body Battery low": Color(red: 0.13, green: 0.83, blue: 0.93),
                "Stress avg": Color.gvAmber
            ])
            .chartYScale(domain: 0.0...100.0)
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
                AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                    AxisValueLabel()
                        .font(.system(size: 10))
                        .foregroundStyle(Color.gvMuted)
                }
            }
        }
    }
}

// MARK: - Sleep stages chart (stacked bars)

private struct SleepSegment: Identifiable {
    let id = UUID()
    let date: Date
    let stage: String
    let hours: Double
}

private struct SleepChart: View {
    let history: [DailyVitals]
    @State private var hoverDate: Date?

    private struct DaySleep {
        let date: Date
        let row: DailyVitals
    }

    private var segments: [SleepSegment] {
        var result: [SleepSegment] = []
        for row in history {
            guard let day = Format.parseDay(row.date) else { continue }
            let parts: [(String, Int?)] = [
                ("Deep", row.sleepDeepSec),
                ("Light", row.sleepLightSec),
                ("REM", row.sleepRemSec),
                ("Awake", row.sleepAwakeSec)
            ]
            for (stage, seconds) in parts {
                guard let seconds, seconds > 0 else { continue }
                result.append(SleepSegment(date: day, stage: stage, hours: Double(seconds) / 3600.0))
            }
        }
        return result
    }

    private var days: [DaySleep] {
        history.compactMap { row in
            guard let day = Format.parseDay(row.date) else { return nil }
            let hasSleep = row.sleepDurationSec != nil
                || row.sleepDeepSec != nil
                || row.sleepLightSec != nil
                || row.sleepRemSec != nil
                || row.sleepScore != nil
            return hasSleep ? DaySleep(date: day, row: row) : nil
        }
    }

    private func hoveredDay(for date: Date?) -> DaySleep? {
        guard let date else { return nil }
        let target = Calendar.current.startOfDay(for: date)
        guard let nearest = days.min(by: {
            abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target))
        }) else { return nil }
        // Only show a tooltip when the pointer is close to an actual sleep day.
        return abs(nearest.date.timeIntervalSince(target)) <= 36 * 3600 ? nearest : nil
    }

    private func totalSleepSec(_ row: DailyVitals) -> Int? {
        if let total = row.sleepDurationSec, total > 0 { return total }
        let parts = [row.sleepDeepSec, row.sleepLightSec, row.sleepRemSec].compactMap { $0 }
        let sum = parts.reduce(0, +)
        return sum > 0 ? sum : nil
    }

    var body: some View {
        if segments.isEmpty {
            chartEmptyState("No sleep data in this range")
        } else {
            Chart(segments) { segment in
                BarMark(
                    x: .value("Day", segment.date, unit: .day),
                    y: .value("Hours", segment.hours)
                )
                .foregroundStyle(by: .value("Stage", segment.stage))
                .cornerRadius(2)
            }
            .chartForegroundStyleScale([
                "Deep": Color.gvIndigo,
                "Light": Color.gvSky,
                "REM": Color.gvViolet,
                "Awake": Color.gvAmber
            ])
            .chartLegend(position: .top, alignment: .trailing, spacing: 8)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 8)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.04))
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                        .font(.system(size: 10))
                        .foregroundStyle(Color.gvMuted)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                    AxisValueLabel()
                        .font(.system(size: 10))
                        .foregroundStyle(Color.gvMuted)
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle()
                        .fill(Color.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                guard let plotFrame = proxy.plotFrame else {
                                    hoverDate = nil
                                    return
                                }
                                let frame = geometry[plotFrame]
                                let x = location.x - frame.origin.x
                                guard x >= 0, x <= frame.width,
                                      let date: Date = proxy.value(atX: x) else {
                                    hoverDate = nil
                                    return
                                }
                                hoverDate = date
                            case .ended:
                                hoverDate = nil
                            }
                        }
                }
            }
            .overlay(alignment: .topLeading) {
                if let hovered = hoveredDay(for: hoverDate) {
                    sleepTooltip(hovered)
                        .padding(.top, 24)
                        .padding(.leading, 4)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
        }
    }

    private func sleepTooltip(_ day: DaySleep) -> some View {
        let row = day.row
        return VStack(alignment: .leading, spacing: 5) {
            Text(Format.dayTitle(day: row.date))
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Color.gvMuted)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("Total sleep")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.gvMuted)
                Text(Format.hoursMinutes(fromSeconds: totalSleepSec(row)))
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(Color.gvText)
                if let score = row.sleepScore {
                    Text("· Score \(score)/100")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.gvMuted)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                tooltipStage("Deep", row.sleepDeepSec, .gvIndigo)
                tooltipStage("Light", row.sleepLightSec, .gvSky)
                tooltipStage("REM", row.sleepRemSec, .gvViolet)
                tooltipStage("Awake", row.sleepAwakeSec, .gvAmber)
            }
            if let napSec = row.napTotalSec, napSec > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("Naps")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.gvMuted)
                    Text(Format.compactDuration(seconds: napSec))
                        .font(.system(size: 11, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.gvText)
                    if let count = row.napCount, count > 0 {
                        Text("· \(count) nap\(count == 1 ? "" : "s")")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.gvMuted)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.gvBackground.opacity(0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
    }

    private func tooltipStage(_ label: String, _ seconds: Int?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Circle()
                    .fill(color)
                    .frame(width: 5, height: 5)
                Text(label)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Color.gvMuted)
            }
            Text(Format.hoursMinutes(fromSeconds: seconds))
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Color.gvText)
                .lineLimit(1)
        }
    }
}

// MARK: - Activity row

struct ActivityRow: View {
    let activity: ActivityRecord
    var weather: ActivityWeather? = nil
    var onOpen: (() -> Void)? = nil
    var onAnalyze: (() -> Void)? = nil

    /// Running and walking get a heat-adjusted pace estimate from Open-Meteo conditions.
    private var isPaceSport: Bool {
        ["running", "walking"].contains(ActivityCategory.key(for: activity.activityType))
    }

    private var adjustedPaceHelp: String {
        guard let adjusted = weather?.adjustedPaceSecPerKm, let text = Format.pace(adjusted) else {
            return "Weather-adjusted pace — no conditions stored for this activity yet. Press Sync or open the activity to fetch weather."
        }
        let feels = EnvironmentFormat.tempText(weather?.apparentTemperatureC ?? weather?.temperatureC)
        if let penalty = weather?.heatPenaltyPct, penalty > 0 {
            return String(
                format: "Weather-adjusted pace %@ /km — estimated pace in ~12°C feel-like conditions (feels like %@, ≈%.0f%% heat penalty). Open the activity for full conditions.",
                text, feels, penalty
            )
        }
        return "Weather-adjusted pace \(text) /km — cool conditions, little or no heat adjustment (feels like \(feels))."
    }

    private var weatherAdjustedMetric: some View {
        let adjusted = weather?.adjustedPaceSecPerKm
        return VStack(alignment: .trailing, spacing: 1) {
            Text("ADJ PACE")
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Color.gvMuted.opacity(0.8))
            Text(Format.pace(adjusted).map { "\($0) /km" } ?? "—")
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(adjusted == nil ? Color.gvMuted : Color.gvGreen)
                .lineLimit(1)
        }
        .frame(minWidth: 56, alignment: .trailing)
        .help(adjustedPaceHelp)
    }

    private var style: (icon: String, label: String, tint: Color) {
        let type = (activity.activityType ?? "").lowercased()
        if type.contains("run") {
            return ("figure.run", "Running", .gvGreen)
        }
        if type.contains("cycl") || type.contains("bik") {
            return ("figure.outdoor.cycle", "Cycling", .gvAmber)
        }
        if type.contains("walk") || type.contains("hik") {
            return ("figure.walk", "Walking", .gvSky)
        }
        if type.contains("strength") || type.contains("weight") || type.contains("train") || type.contains("core") {
            return ("dumbbell.fill", "Strength", .gvViolet)
        }
        return ("heart.fill", (activity.activityType ?? "Activity").capitalized, .gvMuted)
    }

    var body: some View {
        let style = self.style
        HStack(spacing: 10) {
            Button {
                onOpen?()
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(style.tint.opacity(0.14))
                            .frame(width: 32, height: 32)
                        Image(systemName: style.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(style.tint)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(activity.name ?? "Activity")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.gvText)
                            .lineLimit(1)
                        let timeText = Format.timeOfDay(fromISO: activity.startTime).map { " · \($0)" } ?? ""
                        Text("\(Format.shortDate(day: activity.date))\(timeText) · \(style.label)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.gvMuted)
                            .lineLimit(1)
                    }
                    .layoutPriority(1)

                    Spacer(minLength: 6)

                    metric("Distance", activity.distanceM.map { String(format: "%.2f km", $0 / 1000.0) } ?? "—")
                    metric("Duration", Format.duration(activity.durationSec))
                    metric("Pace", Format.pace(activity.avgPaceSecPerKm).map { "\($0) /km" } ?? "—")
                    if isPaceSport {
                        weatherAdjustedMetric
                    }
                    metric("Avg HR", activity.avgHr.map { "\($0) bpm" } ?? "—")
                    metric("Max HR", activity.maxHr.map { "\($0) bpm" } ?? "—")
                    metric("Kcal", activity.calories.map { "\($0)" } ?? "—")
                    metric("Elev", activity.elevationGainM.map { String(format: "↑ %.0f m", $0) } ?? "—")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(onOpen == nil)
            .help("Open route map, splits, HR zones and weather")

            if let onAnalyze {
                Button(action: onAnalyze) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.gvGreen)
                        .frame(width: 25, height: 25)
                        .background(Color.gvGreen.opacity(0.12), in: Circle())
                        .overlay(Circle().stroke(Color.gvGreen.opacity(0.3), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Analyze this activity with AI")
                .accessibilityLabel("Analyze \(activity.name ?? "activity") with AI")
            }

            if onOpen != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.gvMuted.opacity(0.65))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label.uppercased())
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Color.gvMuted.opacity(0.8))
            Text(value)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Color.gvText.opacity(0.92))
                .lineLimit(1)
        }
        .frame(minWidth: 52, alignment: .trailing)
    }
}
