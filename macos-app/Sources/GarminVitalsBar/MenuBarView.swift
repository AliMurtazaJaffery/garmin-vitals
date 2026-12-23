// MenuBarView.swift
// Compact 340pt popover: today's vitals, AI readiness strip, actions, and the
// optional Settings sheet for pointing at the always-on Garmin Vitals server.
// Also hosts the shared theme + small reusable views used by DashboardView.

import SwiftUI
import AppKit

// MARK: - Theme

extension Color {
    static let gvBackground = Color(red: 0.027, green: 0.043, blue: 0.071)
    static let gvSurface = Color(red: 0.071, green: 0.106, blue: 0.165)
    static let gvSurfaceRaised = Color(red: 0.098, green: 0.141, blue: 0.216)
    static let gvBorder = Color.white.opacity(0.09)
    static let gvGreen = Color(red: 0.204, green: 0.827, blue: 0.600)
    static let gvSky = Color(red: 0.220, green: 0.741, blue: 0.973)
    static let gvAmber = Color(red: 0.984, green: 0.749, blue: 0.141)
    static let gvRose = Color(red: 0.984, green: 0.443, blue: 0.522)
    static let gvViolet = Color(red: 0.655, green: 0.545, blue: 0.980)
    static let gvIndigo = Color(red: 0.510, green: 0.549, blue: 0.973)
    static let gvText = Color(red: 0.910, green: 0.935, blue: 0.973)
    static let gvMuted = Color(red: 0.522, green: 0.584, blue: 0.674)
    static let gvInk = Color(red: 0.024, green: 0.078, blue: 0.055)
}

// MARK: - Shared helpers

enum Readiness {
    static func normalized(_ raw: String?) -> String {
        let value = (raw ?? "").lowercased()
        if value.contains("push") { return "Push" }
        if value.contains("recover") { return "Recover" }
        return "Steady"
    }

    static func gradient(_ raw: String?) -> LinearGradient {
        switch normalized(raw) {
        case "Push":
            return LinearGradient(
                colors: [Color.gvGreen, Color(red: 0.52, green: 0.94, blue: 0.70)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case "Recover":
            return LinearGradient(
                colors: [Color.gvSky, Color.gvRose],
                startPoint: .leading,
                endPoint: .trailing
            )
        default:
            return LinearGradient(
                colors: [Color.gvAmber, Color(red: 0.99, green: 0.88, blue: 0.55)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    static func ink(_ raw: String?) -> Color {
        normalized(raw) == "Recover" ? .white : Color.gvInk
    }

    static func descriptor(_ raw: String?) -> String {
        switch normalized(raw) {
        case "Push": return "Recovery is strong — green light for a demanding day"
        case "Recover": return "Recovery is suppressed — downshift and recharge"
        default: return "Recovery is balanced — train and work as planned"
        }
    }
}

extension View {
    /// Standard dark card surface with subtle border.
    func gvCard(padding: CGFloat = 14, cornerRadius: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.gvSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.gvBorder, lineWidth: 1)
            )
    }
}

// MARK: - Shared small views

struct StatusPill: View {
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(tint)
                .frame(width: 5, height: 5)
            Text(text)
                .font(.system(size: 9.5, weight: .heavy))
                .tracking(1.0)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.14), in: Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.32), lineWidth: 1))
    }
}

struct ReadinessBadge: View {
    let label: String
    var large: Bool = false

    var body: some View {
        let ink = Readiness.ink(label)
        HStack(spacing: large ? 6 : 5) {
            Circle()
                .fill(ink.opacity(0.85))
                .frame(width: large ? 7 : 5, height: large ? 7 : 5)
            Text(Readiness.normalized(label).uppercased())
                .font(.system(size: large ? 12 : 10, weight: .heavy))
                .tracking(0.9)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, large ? 12 : 9)
        .padding(.vertical, large ? 6 : 4)
        .background(Readiness.gradient(label), in: Capsule())
        .fixedSize()
    }
}

struct OfflineBanner: View {
    var title: String = "Server offline"
    let message: String
    var isRetrying: Bool = false
    var retryTitle: String = "Retry"
    var onRetry: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.gvRose)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Text(message)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if let onRetry {
                Button(action: onRetry) {
                    Text(isRetrying ? "Retrying…" : retryTitle)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isRetrying)
            }
        }
        .padding(11)
        .background(Color.gvRose.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.gvRose.opacity(0.32), lineWidth: 1)
        )
    }
}

/// Compact KPI tile used in the menu bar popover grid.
struct MetricTile: View {
    let title: String
    let systemImage: String
    let value: String
    var unit: String? = nil
    var subtitle: String? = nil
    var tint: Color = .gvSky
    var infoKey: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(title.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
                if let infoKey {
                    MetricInfoButton(key: infoKey, size: 8.5)
                }
                Spacer(minLength: 3)
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tint)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 23, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.gvText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                if let unit {
                    Text(unit)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.gvMuted)
                        .lineLimit(1)
                }
                if let infoKey {
                    OutlierBadge(infoKey: infoKey, size: 9)
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.gvSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }
}

// MARK: - Menu bar popover

struct MenuBarView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var showSettings = false

    private let tileColumns = [
        GridItem(.flexible(), spacing: 9),
        GridItem(.flexible(), spacing: 9)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if !store.isServerConfigured {
                serverSetupCard
            } else {
                if let error = store.errorMessage {
                    OfflineBanner(
                        title: store.isOffline ? "Server offline" : "Last action failed",
                        message: error,
                        isRetrying: store.isLoading,
                        onRetry: { Task { await store.refreshAll() } }
                    )
                }

                if store.garminNeedsConnection {
                    GarminConnectBanner(
                        title: "Garmin not connected",
                        message: "Connect your Garmin account to sync real data.",
                        actionTitle: "Connect"
                    ) {
                        store.promptGarminLogin(reason: nil)
                    }
                }

                if store.isLoading && store.today == nil && store.health == nil {
                    loadingState
                } else {
                    vitalsGrid
                    secondaryStatsRow
                    readinessStrip
                    askAIButton

                    if let status = store.statusMessage, store.errorMessage == nil {
                        Label(status, systemImage: "checkmark.circle.fill")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.gvGreen)
                            .lineLimit(1)
                    }

                    actionGrid
                }
            }

            footerRow
        }
        .padding(16)
        .frame(width: 340)
        .background(Color.gvBackground)
        .preferredColorScheme(.dark)
        .task {
            store.startAutoRefresh()
            if store.promptServerSetupIfNeeded() {
                showSettings = true
            }
            await store.refreshIfStale()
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
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 9) {
            Image(systemName: "heart.text.square.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Color.gvGreen)
            VStack(alignment: .leading, spacing: 1) {
                Text("Garmin Vitals")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Text(subtitleText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if !store.isServerConfigured {
                StatusPill(text: "SETUP", tint: .gvAmber)
            } else if store.health != nil {
                StatusPill(text: "LIVE", tint: .gvGreen)
            } else if let error = store.errorMessage, error.contains("Invalid server URL") {
                StatusPill(text: "CONFIG", tint: .gvRose)
            }
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.gvMuted)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Server settings")
        }
    }

    private var subtitleText: String {
        if !store.isServerConfigured { return "No server configured" }
        guard let health = store.health else { return "Waiting for server…" }
        let syncText = health.lastSync.map { "Synced \(Format.relative(from: $0))" } ?? "Not synced yet"
        return "\(syncText) · \(health.llmProvider)"
    }

    private var serverSetupCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "server.rack")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.gvSky)
                Text("Connect to your server")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(Color.gvText)
            }
            Text("Garmin Vitals runs on your always-on VM. Connect Tailscale on this Mac, then enter your server's private HTTPS URL (for example https://garmin-vitals.<your-tailnet>.ts.net).")
                .font(.system(size: 11))
                .foregroundStyle(Color.gvMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showSettings = true
            } label: {
                Label("Set Server URL", systemImage: "gearshape")
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.gvGreen)
            .foregroundStyle(Color.gvInk)
        }
        .gvCard(padding: 12)
    }

    private var loadingState: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("Loading today's vitals…")
                .font(.system(size: 12))
                .foregroundStyle(Color.gvMuted)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
    }

    // MARK: Vitals

    private var vitalsGrid: some View {
        let v = store.today?.vitals
        let hrv = v?.hrvLastNightAvg
        let hrvDigits: Int = {
            guard let hrv else { return 0 }
            return abs(hrv.rounded() - hrv) > 0.05 ? 1 : 0
        }()
        let batteryTint: Color = {
            guard let level = v?.bodyBatteryCurrent else { return .gvMuted }
            return level >= 70 ? .gvGreen : (level >= 45 ? .gvAmber : .gvRose)
        }()
        let hrvStatus = (v?.hrvStatus ?? "").capitalized
        let hrvSubtitle: String = {
            guard let v, v.hrvLastNightAvg != nil else { return "No data" }
            return hrvStatus.isEmpty ? "No status" : hrvStatus
        }()
        let sleepSubtitle: String = {
            guard let v, let seconds = v.sleepDurationSec, seconds > 0 else { return "No data" }
            if let napSec = v.napTotalSec, napSec > 0 {
                return "\(Format.hoursMinutes(fromSeconds: seconds)) · nap \(Format.compactDuration(seconds: napSec))"
            }
            return Format.hoursMinutes(fromSeconds: seconds)
        }()
        let batterySubtitle: String = {
            guard let v, let high = v.bodyBatteryHigh, let low = v.bodyBatteryLow else { return "No data" }
            return "High \(high) · Low \(low)"
        }()
        let stressSubtitle: String = {
            guard let v, let peak = v.stressMax else { return "No data" }
            return "Peak \(peak)"
        }()

        return LazyVGrid(columns: tileColumns, spacing: 9) {
            MetricTile(
                title: "Body Battery",
                systemImage: "battery.75percent",
                value: Format.intText(v?.bodyBatteryCurrent),
                unit: v?.bodyBatteryCurrent == nil ? nil : "/100",
                subtitle: batterySubtitle,
                tint: batteryTint,
                infoKey: "body_battery"
            )
            MetricTile(
                title: "Sleep Score",
                systemImage: "moon.stars.fill",
                value: Format.intText(v?.sleepScore),
                unit: v?.sleepScore == nil ? nil : "/100",
                subtitle: sleepSubtitle,
                tint: .gvIndigo,
                infoKey: "sleep_score"
            )
            MetricTile(
                title: "HRV",
                systemImage: "heart.fill",
                value: Format.doubleText(hrv, digits: hrvDigits),
                unit: hrv == nil ? nil : "ms",
                subtitle: hrvSubtitle,
                tint: .gvRose,
                infoKey: "hrv"
            )
            MetricTile(
                title: "Stress",
                systemImage: "bolt.fill",
                value: Format.intText(v?.stressAvg),
                unit: v?.stressAvg == nil ? nil : "avg",
                subtitle: stressSubtitle,
                tint: .gvAmber,
                infoKey: "stress"
            )
        }
    }

    private var secondaryStatsRow: some View {
        let v = store.today?.vitals
        return HStack(spacing: 9) {
            inlineStat(
                title: "Resting HR",
                value: v?.restingHr.map { "\($0) bpm" } ?? "—",
                icon: "waveform.path.ecg",
                tint: .gvRose,
                infoKey: "resting_hr"
            )
            inlineStat(
                title: "Steps",
                value: v?.steps.map { $0.formatted() } ?? "—",
                icon: "figure.walk",
                tint: .gvSky,
                infoKey: "steps"
            )
        }
    }

    private func inlineStat(title: String, value: String, icon: String, tint: Color, infoKey: String? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 3) {
                    Text(title.uppercased())
                        .font(.system(size: 8.5, weight: .bold))
                        .tracking(0.7)
                        .foregroundStyle(Color.gvMuted)
                    if let infoKey {
                        MetricInfoButton(key: infoKey, size: 8)
                        OutlierBadge(infoKey: infoKey, size: 8.5)
                    }
                }
                Text(value)
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.gvText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.gvSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    // MARK: AI readiness strip

    private var readinessStrip: some View {
        let evaluation = store.latestEvaluation
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.gvGreen)
                Text("AI READINESS")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.9)
                    .foregroundStyle(Color.gvMuted)
                Spacer(minLength: 4)
                if let evaluation {
                    ReadinessBadge(label: evaluation.readinessLabel ?? "Steady")
                } else {
                    Text("Not run yet")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.gvMuted)
                }
            }

            if let evaluation {
                Text(evaluation.summary ?? "")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvText.opacity(0.92))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let provider = evaluation.provider, let model = evaluation.model {
                    Text("\(provider) · \(model) · \(Format.relative(from: evaluation.createdAt))")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.gvMuted)
                        .lineLimit(1)
                }
            } else if store.aiNeedsOpenCodeKey {
                Text("Connect OpenCode Go to generate your readiness brief and quick recommendations.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Connect OpenCode Go") {
                    store.showOpenCodeGoSheet = true
                }
                .buttonStyle(.borderedProminent)
                .tint(.gvGreen)
                .foregroundStyle(Color.gvInk)
                .controlSize(.mini)
            } else {
                Text("Tap Evaluate to turn \(store.aiRangeText) into a readiness label and quick recommendations.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.gvGreen.opacity(0.14), Color.gvSky.opacity(0.07)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.gvGreen.opacity(0.24), lineWidth: 1)
        )
    }

    // MARK: Ask AI

    private var askAIButton: some View {
        Button {
            store.requestChatFocus()
            openWindow(id: "dashboard")
            NSApp.activate()
            dismiss()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.gvGreen)
                Text("Ask AI about your data")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.gvText)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.gvMuted)
            }
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.gvGreen.opacity(0.16), Color.gvSky.opacity(0.08)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.gvGreen.opacity(0.32), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open the dashboard chat (OpenCode Go)")
    }

    // MARK: Actions

    private var actionGrid: some View {
        let columns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]
        return LazyVGrid(columns: columns, spacing: 8) {
            actionButton(
                title: store.isSyncing ? "Syncing…" : "Sync",
                icon: "arrow.clockwise",
                tint: .gvSky,
                busy: store.isSyncing,
                disabled: store.isSyncing
            ) {
                Task { await store.sync() }
            }
            actionButton(
                title: store.isEvaluating ? "Evaluating…" : "Evaluate",
                icon: "sparkles",
                tint: .gvGreen,
                busy: store.isEvaluating,
                disabled: store.isEvaluating
            ) {
                Task { await store.evaluate() }
            }
            actionButton(title: "Open Dashboard", icon: "macwindow", tint: .gvSky) {
                openWindow(id: "dashboard")
                NSApp.activate()
                dismiss()
            }
        }
    }

    private func actionButton(
        title: String,
        icon: String,
        tint: Color,
        busy: Bool = false,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(tint)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(disabled ? Color.gvMuted : tint)
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(disabled ? Color.gvMuted : Color.gvText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 30)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(tint.opacity(disabled ? 0.05 : 0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(tint.opacity(disabled ? 0.12 : 0.28), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private var footerRow: some View {
        HStack(spacing: 8) {
            Button {
                NSApp.terminate(nil)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "power")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Quit")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Color.gvMuted)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q", modifiers: .command)

            Spacer()

            if store.isServerConfigured {
                Button {
                    store.promptGarminLogin(reason: nil)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: store.health?.hasGarminTokens == true ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                            .font(.system(size: 10, weight: .semibold))
                        Text(store.health?.hasGarminTokens == true ? "Garmin" : "Connect Garmin")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(Color.gvMuted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Garmin account — connect or reconnect")
            }

            Text(store.baseURLString.isEmpty ? "Not configured" : store.baseURLString.replacingOccurrences(of: "http://", with: "").replacingOccurrences(of: "https://", with: ""))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(Color.gvMuted.opacity(0.75))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.top, 1)
    }
}

// MARK: - Settings sheet

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""
    @State private var urlError: String?
    @State private var locationQuery = ""

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Server Settings")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("SERVER URL")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(Color.gvMuted)
                TextField("https://garmin-vitals.<your-tailnet>.ts.net", text: $urlText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(apply)
                    .onChange(of: urlText) { _, _ in urlError = nil }
                Text("The private HTTPS URL of your always-on Garmin Vitals server (Oracle Free VM behind Tailscale Serve). Connect Tailscale on this Mac, paste the URL here, and save. Leave blank to disconnect this Mac.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.gvMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if let urlError {
                    Text(urlError)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.gvRose)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 9) {
                Text("HISTORY ARCHIVE")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(Color.gvMuted)
                if let archive = store.insights?.archive {
                    let start = archive.firstDate.map { Format.shortDate(day: $0) } ?? "—"
                    let end = archive.lastDate.map { Format.shortDate(day: $0) } ?? "—"
                    Text("\(archive.totalDays ?? 0) daily records · \(start) → \(end)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.gvText)
                    Text("\(archive.totalActivities ?? 0) activities · \(archive.totalWeighIns ?? 0) weigh-ins · \(archive.totalPersonalRecords ?? 0) personal records · \(archive.sleepNights ?? 0) sleep nights")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.gvMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    if let lastFull = archive.lastFullSync {
                        Text("Last full backfill \(Format.relative(from: lastFull))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.gvMuted)
                    }
                } else {
                    Text("No archive summary loaded yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.gvMuted)
                }
                HStack(spacing: 10) {
                    Button {
                        Task { await store.backfillHistory() }
                    } label: {
                        HStack(spacing: 6) {
                            if store.isSyncing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "clock.arrow.circlepath")
                            }
                            Text(store.isSyncing ? "Backfilling…" : "Backfill All Garmin History")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                    }
                    .disabled(store.isSyncing)
                    Spacer(minLength: 0)
                }
                if let status = store.statusMessage {
                    Text(status)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.gvMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Pulls every available Garmin day (daily summaries, sleep stages, HRV, readiness, training status/load, VO₂ max, respiration, weight, personal records, race predictions and all activities) into your server's SQLite archive. Existing history is merged, never deleted. A backfill can take about a minute.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.black.opacity(0.2))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.gvBorder, lineWidth: 1)
            )

            locationCard

            HStack {
                Button("Clear") {
                    urlText = ""
                    urlError = nil
                }
                Spacer()
                Button("Save & Connect", action: apply)
                    .buttonStyle(.borderedProminent)
                    .tint(.gvGreen)
            }
        }
        .padding(20)
        }
        .frame(width: 480, height: 660)
        .background(Color.gvBackground)
        .preferredColorScheme(.dark)
        .onAppear { urlText = store.baseURLString }
    }

    // MARK: Weather & air location

    private var locationCard: some View {
        let location = store.environment?.location
        let busy = store.isSettingLocation || store.isSyncingEnvironment
        return VStack(alignment: .leading, spacing: 9) {
            Text("WEATHER & AIR LOCATION")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Color.gvMuted)
            if let location {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "location.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.gvSky)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(location.name ?? "—")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.gvText)
                        Text(EnvironmentFormat.locationSourceLabel(location.source))
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.gvMuted)
                    }
                }
            } else {
                Text("No location detected yet.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
            }
            HStack(spacing: 8) {
                TextField("Search city — e.g. Rahim Yar Khan", text: $locationQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await store.searchEnvironmentLocations(query: locationQuery) } }
                Button {
                    Task { await store.searchEnvironmentLocations(query: locationQuery) }
                } label: {
                    HStack(spacing: 5) {
                        if store.isSearchingLocation {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "magnifyingglass")
                        }
                        Text("Search")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .disabled(store.isSearchingLocation || locationQuery.trimmingCharacters(in: .whitespacesAndNewlines).count < 2)
            }
            if store.isSettingLocation || store.isSyncingEnvironment {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text(store.isSettingLocation ? "Updating location & weather/air data…" : "Refreshing weather & air quality…")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.gvMuted)
                }
            }
            if let searchError = store.locationSearchError, !searchError.isEmpty {
                Text(searchError)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvRose)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !store.locationSearchResults.isEmpty {
                VStack(spacing: 0) {
                    ForEach(store.locationSearchResults.prefix(5)) { result in
                        Button {
                            Task { await store.setEnvironmentLocation(result) }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "mappin.circle.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.gvGreen)
                                Text(result.label ?? result.name)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Color.gvText)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(String(format: "%.2f, %.2f", result.latitude, result.longitude))
                                    .font(.system(size: 9.5))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.gvMuted)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                        .help("Set \(result.label ?? result.name) as the weather/air location")
                    }
                }
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.2)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.gvBorder, lineWidth: 1))
            }
            HStack(spacing: 8) {
                Button {
                    Task { await store.resetEnvironmentLocation() }
                } label: {
                    Label("Auto-detect from network", systemImage: "location.circle")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(busy)
                .help("Use your internet connection's city (IP-based); falls back to your latest activity's GPS")
                Spacer(minLength: 0)
                Button {
                    Task { await store.syncEnvironment(refreshLocation: true) }
                } label: {
                    Label("Re-detect & refresh", systemImage: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(busy)
                .help("Re-check your network location and refresh weather, air quality and pollen")
            }
            Text("Weather, air quality and pollen use your network (IP) location by default and re-check it every 24h — or search for any city to override. Activity conditions always use that activity's own GPS start, so runs recorded while travelling get the right weather.")
                .font(.system(size: 10.5))
                .foregroundStyle(Color.gvMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.2))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    private func apply() {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && AppStore.normalizedURL(trimmed) == nil {
            urlError = "Enter a valid server URL, e.g. https://garmin-vitals.<your-tailnet>.ts.net"
            return
        }
        store.applyBaseURL(urlText)
        dismiss()
    }
}
