// AIAnalysisSheet.swift
// Reusable sheet for every contextual "Analyze with AI" button (Trends charts,
// Averages card, Current Values sections, History & Records and single
// activities). Shows the cached/streamed result from POST /api/analyze.

import SwiftUI

struct AIAnalysisSheet: View {
    let target: AnalysisTarget
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private var cacheKey: String { target.cacheKey }

    var body: some View {
        let loading = store.insightAnalysisLoadingKey == cacheKey
        let result = store.insightAnalyses[cacheKey]
        let error = store.insightAnalysisErrors[cacheKey]

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.gvGreen.opacity(0.15))
                        .frame(width: 34, height: 34)
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.gvGreen)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("AI Analysis")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.gvText)
                    Text(target.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.gvText.opacity(0.92))
                    if let subtitle = target.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.gvMuted)
                    }
                }
                Spacer(minLength: 8)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            if let window = result?.dataWindow,
               let label = window.label, !label.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Data: \(label)")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(Color.gvMuted)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.05)))
                .overlay(Capsule().stroke(Color.gvBorder, lineWidth: 1))
            }

            Divider().overlay(Color.gvBorder)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if loading {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Analyzing your data with your OpenCode Go model…")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.gvMuted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 28)
                    } else if let error, !error.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(error)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.gvRose)
                                .fixedSize(horizontal: false, vertical: true)
                            if !store.chatConfigured {
                                Button {
                                    dismiss()
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .milliseconds(320))
                                        store.showOpenCodeGoSheet = true
                                    }
                                } label: {
                                    Label("Connect OpenCode Go", systemImage: "key.fill")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.gvGreen)
                                .foregroundStyle(Color.gvInk)
                                .controlSize(.small)
                            } else {
                                Button {
                                    Task { await store.analyzeInsight(target) }
                                } label: {
                                    Label("Try Again", systemImage: "arrow.clockwise")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                    } else if let result, let analysis = result.analysis {
                        if let summary = analysis.summary, !summary.isEmpty {
                            Text(summary)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Color.gvText.opacity(0.93))
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let observations = analysis.observations, !observations.isEmpty {
                            sheetBullets("Observations", observations, tint: .gvSky)
                        }
                        if let recommendations = analysis.recommendations, !recommendations.isEmpty {
                            sheetBullets("Suggestions", recommendations, tint: .gvGreen)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Button {
                                Task { await store.analyzeInsight(target) }
                            } label: {
                                Label("Re-analyze", systemImage: "arrow.clockwise")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(store.insightAnalysisLoadingKey != nil)
                            Spacer(minLength: 6)
                            let meta = [result.provider, result.model].compactMap { $0 }.joined(separator: " · ")
                            if !meta.isEmpty {
                                Text(meta)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(Color.gvMuted)
                                    .lineLimit(1)
                            }
                        }
                        Text("Generated from your Garmin Vitals archive by OpenCode Go · informational only, not medical advice.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color.gvMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Preparing analysis…")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.gvMuted)
                        }
                        .padding(.vertical, 24)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 130, maxHeight: 440)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 580)
        .background(Color.gvBackground)
        .preferredColorScheme(.dark)
        .task(id: cacheKey) {
            if store.insightAnalyses[cacheKey] == nil, store.insightAnalysisErrors[cacheKey] == nil {
                await store.analyzeInsight(target)
            }
        }
    }

    private func sheetBullets(_ title: String, _ items: [String], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title.uppercased(), systemImage: title == "Observations" ? "eye.fill" : "checkmark.seal.fill")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Color.gvMuted)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 7) {
                    Circle()
                        .fill(tint)
                        .frame(width: 5, height: 5)
                        .padding(.top, 5)
                    Text(item)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.gvText.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.18))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }
}
