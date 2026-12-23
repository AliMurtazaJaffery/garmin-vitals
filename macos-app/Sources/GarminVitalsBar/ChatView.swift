// ChatView.swift
// "Ask Garmin Vitals" chat panel (OpenCode Go streaming, grounded in the server's
// health snapshot) and the Connect OpenCode Go sheet.

import SwiftUI
import AppKit

// MARK: - Chat panel

struct AskAIChatView: View {
    @EnvironmentObject private var store: AppStore
    @State private var draft = ""
    @FocusState private var inputFocused: Bool

    private let suggestions = [
        "How did I sleep this week?",
        "Should I train hard today?",
        "What's driving my readiness?",
        "Any stress or HRV trends to watch?"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            card
        }
        .task {
            if !store.chatStatusLoaded {
                await store.loadChatStatus()
            }
        }
        .task(id: store.focusChatRequest) {
            guard store.focusChatRequest > 0 else { return }
            try? await Task.sleep(for: .milliseconds(260))
            inputFocused = true
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Ask Garmin Vitals")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color.gvText)

            if store.chatConfigured {
                ModelSwitcherMenu()
                if let rolling = store.chatStatus?.usage?.rolling, let percent = rolling.percent {
                    badge(
                        icon: "timer",
                        text: "5h \(percent)%",
                        tint: percent >= 90 ? .gvRose : (percent >= 70 ? .gvAmber : .gvSky)
                    )
                }
            } else {
                Text("OpenCode Go")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.gvMuted)
            }

            Spacer(minLength: 6)

            if store.chatConfigured {
                Button {
                    store.showOpenCodeGoSheet = true
                } label: {
                    Image(systemName: "key.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("OpenCode Go settings and usage")

                if !store.chatMessages.isEmpty {
                    Button {
                        store.clearChat()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.isChatStreaming)
                    .help("Clear chat")
                }
            }
        }
    }

    private func badge(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
            Text(text)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tint.opacity(0.12), in: Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.28), lineWidth: 1))
    }

    // MARK: Card

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.chatStatus == nil && !store.chatStatusLoaded {
                loadingState
            } else if store.chatStatus == nil {
                statusErrorState
            } else if !store.chatConfigured {
                connectState
            } else {
                chatBody
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.gvSurface, Color.black.opacity(0.22)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 1)
        )
    }

    private var loadingState: some View {
        HStack(spacing: 9) {
            ProgressView()
                .controlSize(.small)
            Text("Checking OpenCode Go…")
                .font(.system(size: 12))
                .foregroundStyle(Color.gvMuted)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 26)
    }

    private var statusErrorState: some View {
        VStack(spacing: 9) {
            Text(store.chatStatusError ?? "Could not load chat status.")
                .font(.system(size: 12))
                .foregroundStyle(Color.gvMuted)
                .multilineTextAlignment(.center)
            Button("Retry") {
                Task { await store.loadChatStatus() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(20)
    }

    private var connectState: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.gvGreen.opacity(0.13))
                    .frame(width: 36, height: 36)
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.gvGreen)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Ask your dashboard anything")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.gvText)
                Text("Connect OpenCode Go to chat about your sleep, HRV, training and recovery, and to generate AI recovery briefs. It uses your OpenCode Go subscription — no Ollama or extra billing.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gvMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    store.showOpenCodeGoSheet = true
                } label: {
                    Label("Connect OpenCode Go", systemImage: "key.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.gvGreen)
                .foregroundStyle(Color.gvInk)
                .controlSize(.small)
                .padding(.top, 3)
            }
        }
        .padding(16)
    }

    // MARK: Chat body

    private var chatBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.chatMessages.isEmpty {
                emptyChatState
            } else {
                chatScroll
            }
            Divider()
                .overlay(Color.gvBorder)
            VStack(alignment: .leading, spacing: 8) {
                if let error = store.chatError {
                    errorBanner(error)
                }
                inputRow
                Text(footerHint)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.gvMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
        }
    }

    private var emptyChatState: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.and.text.bubble.right.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.gvGreen)
                Text("Ask about \(store.aiRangeText) — sleep, HRV, training, stress or recovery. You can also name a period like \"in September\" or \"last 60 days\".")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.gvText.opacity(0.9))
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 210), spacing: 8, alignment: .leading)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(suggestions, id: \.self) { prompt in
                    Button {
                        store.sendChatMessage(prompt)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.gvGreen)
                            Text(prompt)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.gvText.opacity(0.88))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(Color.gvBorder, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isChatStreaming)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var chatScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(store.chatMessages) { message in
                        ChatBubbleRow(
                            message: message,
                            isStreaming: store.isChatStreaming && message.id == store.chatMessages.last?.id
                        )
                        .id(message.id)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("chat-bottom")
                }
                .padding(14)
            }
            .frame(height: 300)
            .onChange(of: store.chatMessages.last?.text ?? "") { _, _ in
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
            }
            .onChange(of: store.chatMessages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
            }
            .onAppear {
                proxy.scrollTo("chat-bottom", anchor: .bottom)
            }
        }
    }

    private var footerHint: String {
        "Reading \(store.aiRangeText) + activities and notes · sent to OpenCode Go (\(store.chatModelDisplayName)) · not medical advice"
    }

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask about your sleep, HRV, training or recovery…", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.gvText)
                .lineLimit(1...4)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.black.opacity(0.25))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.gvBorder, lineWidth: 1)
                )
                .focused($inputFocused)
                .disabled(store.isChatStreaming)
                .onSubmit { send() }

            if store.isChatStreaming {
                Button {
                    store.stopChatStreaming()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
            } else {
                Button {
                    send()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11, weight: .bold))
                        Text("Send")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.gvGreen)
                .foregroundStyle(Color.gvInk)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.gvRose)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color(red: 1.0, green: 0.84, blue: 0.87))
                    .fixedSize(horizontal: false, vertical: true)
                Button("OpenCode Go settings…") {
                    store.showOpenCodeGoSheet = true
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            Spacer(minLength: 0)
            Button {
                store.chatError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.gvMuted)
        }
        .padding(10)
        .background(Color.gvRose.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.gvRose.opacity(0.28), lineWidth: 1)
        )
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !store.isChatStreaming else { return }
        draft = ""
        store.sendChatMessage(text)
    }
}

// MARK: - Model switcher (dropdown)

/// Compact dropdown showing the active OpenCode Go model. Selecting a model saves it
/// immediately (no key needed) and applies to future chat messages and AI briefs.
struct ModelSwitcherMenu: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Menu {
            if store.chatModels.isEmpty {
                Button {
                    Task { await store.loadChatModels(force: true) }
                } label: {
                    Label("Load models", systemImage: "arrow.clockwise")
                }
            } else {
                ForEach(store.chatModels) { model in
                    Button {
                        Task { _ = await store.switchChatModel(to: model.id) }
                    } label: {
                        if model.id == store.chatStatus?.model {
                            Label(model.name, systemImage: "checkmark")
                        } else {
                            Text(model.name)
                        }
                    }
                }
                Divider()
                Button {
                    Task { await store.loadChatModels(force: true) }
                } label: {
                    Label("Refresh model list", systemImage: "arrow.clockwise")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(store.chatModelDisplayName)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                if store.isSwitchingModel {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .foregroundStyle(Color.gvGreen)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.gvGreen.opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke(Color.gvGreen.opacity(0.28), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(store.isSwitchingModel || store.isChatStreaming || store.isEvaluating)
        .help("Switch AI model — applies to chat and the AI Recovery Brief")
    }
}

// MARK: - Bubble

private struct ChatBubbleRow: View {
    let message: ChatMessage
    let isStreaming: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if message.role == .user {
                Spacer(minLength: 60)
                Text(message.text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.gvText)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(Color.gvGreen.opacity(0.16))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(Color.gvGreen.opacity(0.30), lineWidth: 1)
                    )
            } else {
                ZStack {
                    Circle()
                        .fill(Color.gvGreen.opacity(0.14))
                        .frame(width: 24, height: 24)
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.gvGreen)
                }
                VStack(alignment: .leading, spacing: 4) {
                    if message.text.isEmpty && isStreaming {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("Thinking…")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.gvMuted)
                        }
                        .padding(.vertical, 3)
                    } else {
                        Text(message.text + (isStreaming ? " ▍" : ""))
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.gvText.opacity(0.94))
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        if !isStreaming, let window = message.dataWindow,
                           let label = window.label, !label.isEmpty {
                            HStack(spacing: 4) {
                                Image(systemName: "calendar")
                                    .font(.system(size: 8.5, weight: .semibold))
                                Text("Data: \(label)")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(window.matchedFromMessage == true ? Color.gvGreen.opacity(0.9) : Color.gvMuted)
                            .padding(.top, 2)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.black.opacity(0.22))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(Color.gvBorder, lineWidth: 1)
                )
                Spacer(minLength: 20)
            }
        }
    }
}

// MARK: - Connect OpenCode Go sheet

struct OpenCodeGoSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var apiKey = ""
    @State private var selectedModel = ""
    @State private var isWorking = false
    @State private var errorText: String?
    @State private var infoText: String?
    @State private var didLoad = false

    private var isConfigured: Bool { store.chatStatus?.configured == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if isConfigured {
                connectedSummary
            }
            keySection
            modelSection
            if let infoText {
                infoBox(infoText, systemImage: "checkmark.circle.fill", tint: .gvGreen)
            }
            if let errorText {
                infoBox(errorText, systemImage: "exclamationmark.triangle.fill", tint: .gvRose)
            }
            usageSection
            buttonRow
            footerNote
        }
        .padding(20)
        .frame(width: 470)
        .background(Color.gvBackground)
        .preferredColorScheme(.dark)
        .task { await load() }
        .onChange(of: store.chatModels) { _, models in
            guard !models.isEmpty else { return }
            if selectedModel.isEmpty || !models.contains(where: { $0.id == selectedModel }) {
                selectedModel = preferredModel(from: models)
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.gvGreen.opacity(0.14))
                    .frame(width: 38, height: 38)
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.gvGreen)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Connect OpenCode Go")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Text("Used for Ask Garmin Vitals chat and the AI Recovery Brief.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.gvMuted)
            }
            Spacer(minLength: 0)
        }
    }

    private var connectedSummary: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.gvGreen)
            VStack(alignment: .leading, spacing: 1) {
                Text("Connected to OpenCode Go")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.gvText)
                Text(connectedDetail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.gvGreen.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.gvGreen.opacity(0.24), lineWidth: 1)
        )
    }

    private var connectedDetail: String {
        var parts: [String] = []
        if let model = store.chatStatus?.model { parts.append(model) }
        if let hint = store.chatStatus?.keyHint { parts.append("key \(hint)") }
        if store.chatStatus?.source == "env" {
            parts.append("from .env")
        } else {
            parts.append("saved on your server")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Key

    private var keySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            fieldLabel(isConfigured ? "REPLACE API KEY (OPTIONAL)" : "OPENCODE GO API KEY")
            SecureField(
                isConfigured ? "Paste a new oc_sk_… key to replace the saved one" : "oc_sk_…",
                text: $apiKey
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(Color.gvText)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(fieldBackground)
            .disabled(isWorking)
            .onSubmit { save() }

            HStack(alignment: .center, spacing: 8) {
                Text("Create a personal API key (permission: Models only) in OpenCode Console → API keys. It uses your Go plan allowance.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Open OpenCode Console") {
                    if let url = URL(string: "https://opencode.ai/console") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
    }

    // MARK: Model

    @ViewBuilder
    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("MODEL")
            if store.chatModelsLoading && store.chatModels.isEmpty {
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Loading OpenCode Go models…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.gvMuted)
                }
                .padding(.vertical, 4)
            } else if store.chatModels.isEmpty {
                TextField("deepseek-v4.1-flash", text: $selectedModel)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.gvText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(fieldBackground)
                    .disabled(isWorking)
                if let err = store.chatModelsError {
                    Text("Couldn't load the model list (\(err)). You can type a model ID instead.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.gvMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Picker("Model", selection: $selectedModel) {
                    ForEach(store.chatModels) { model in
                        Text(model.name).tag(model.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 340, alignment: .leading)
                .disabled(isWorking)
                if let model = store.chatModels.first(where: { $0.id == selectedModel }) {
                    Text(modelDetail(model))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.gvMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if store.chatModelsFallback {
                    Text("Using a built-in fallback model list — OpenCode Go's catalog couldn't be reached.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.gvAmber.opacity(0.9))
                }
            }
        }
    }

    private func modelDetail(_ model: ChatModelInfo) -> String {
        var parts = [model.id]
        if let context = model.context {
            parts.append("\(context.formatted(.number.grouping(.automatic))) token context")
        }
        if model.zdr == true {
            parts.append("ZDR (0-day retention)")
        }
        return parts.joined(separator: " · ")
    }

    private func preferredModel(from models: [ChatModelInfo]) -> String {
        let wanted = store.chatStatus?.model ?? store.chatStatus?.defaultModel ?? "deepseek-v4.1-flash"
        if models.contains(where: { $0.id == wanted }) { return wanted }
        if let fallback = store.chatStatus?.defaultModel,
           models.contains(where: { $0.id == fallback }) {
            return fallback
        }
        return models.first?.id ?? wanted
    }

    // MARK: Usage

    @ViewBuilder
    private var usageSection: some View {
        if let usage = store.chatStatus?.usage,
           usage.rolling != nil || usage.weekly != nil || usage.monthly != nil {
            VStack(alignment: .leading, spacing: 9) {
                fieldLabel("OPENCODE GO USAGE")
                usageRow(title: "5-hour limit", meter: usage.rolling)
                usageRow(title: "Weekly limit", meter: usage.weekly)
                usageRow(title: "Monthly limit", meter: usage.monthly)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.black.opacity(0.2)))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.gvBorder, lineWidth: 1)
            )
        }
    }

    @ViewBuilder
    private func usageRow(title: String, meter: ChatUsageMeter?) -> some View {
        if let meter, let percent = meter.percent {
            let clamped = min(max(percent, 0), 100)
            let tint: Color = clamped >= 90 ? .gvRose : (clamped >= 70 ? .gvAmber : .gvGreen)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.gvText.opacity(0.88))
                    Spacer()
                    Text(meter.status == "rate-limited" ? "\(percent)% · rate limited" : "\(percent)% used")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(tint)
                }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(tint)
                            .frame(width: max(3, geometry.size.width * CGFloat(clamped) / 100))
                    }
                }
                .frame(height: 5)
                if let rawReset = meter.resetsAt, let date = Format.parseISO(rawReset) {
                    Text((meter.status == "rate-limited" ? "Rate limited · resets " : "Resets ") + Format.dateTime(date))
                        .font(.system(size: 10))
                        .foregroundStyle(Color.gvMuted)
                }
            }
        }
    }

    // MARK: Buttons + footer

    private var buttonRow: some View {
        HStack(spacing: 8) {
            if isConfigured {
                Button("Disconnect") { disconnect() }
                    .buttonStyle(.bordered)
                    .disabled(isWorking)
            }
            Spacer(minLength: 0)
            Button("Cancel") { dismiss() }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                .disabled(isWorking)
            Button {
                save()
            } label: {
                HStack(spacing: 6) {
                    if isWorking {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(Color.gvInk)
                    }
                    Text(isWorking ? "Checking…" : (isConfigured ? "Save & Test" : "Connect"))
                        .font(.system(size: 12, weight: .bold))
                }
                .frame(minWidth: 104)
            }
            .buttonStyle(.borderedProminent)
            .tint(.gvGreen)
            .foregroundStyle(Color.gvInk)
            .keyboardShortcut(.defaultAction)
            .disabled(
                isWorking
                    || (!isConfigured && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            )
        }
    }

    private var footerNote: some View {
        Text("Your key is saved only on your Garmin Vitals server in a private git-ignored file (data/chat_config.json, mode 600) and is never returned by the API or committed to git. Chat questions and AI recovery briefs send a compact snapshot of your Garmin data to OpenCode Go; usage draws from your Go plan.")
            .font(.system(size: 10))
            .foregroundStyle(Color.gvMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(Color.gvMuted)
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Color.black.opacity(0.28))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.gvBorder, lineWidth: 1)
            )
    }

    private func infoBox(_ text: String, systemImage: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(tint == .gvRose ? Color(red: 1.0, green: 0.84, blue: 0.87) : Color.gvText.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(tint.opacity(0.28), lineWidth: 1)
        )
    }

    // MARK: Actions

    @MainActor
    private func load() async {
        guard !didLoad else { return }
        didLoad = true
        await store.loadChatStatus()
        await store.loadChatModels()
        if !store.chatModels.isEmpty {
            selectedModel = preferredModel(from: store.chatModels)
        } else {
            selectedModel = store.chatStatus?.model ?? store.chatStatus?.defaultModel ?? "deepseek-v4.1-flash"
        }
    }

    private func save() {
        guard !isWorking else { return }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isConfigured && trimmedKey.isEmpty {
            errorText = "Enter your OpenCode Go API key."
            return
        }
        let modelToSave = selectedModel.trimmingCharacters(in: .whitespacesAndNewlines)
        errorText = nil
        infoText = nil
        isWorking = true
        Task { @MainActor in
            defer { isWorking = false }
            do {
                _ = try await store.saveChatConfig(
                    apiKey: trimmedKey.isEmpty ? nil : trimmedKey,
                    model: modelToSave.isEmpty ? nil : modelToSave
                )
                apiKey = ""
                store.showOpenCodeGoSheet = false
            } catch {
                errorText = friendlyMessage(error)
            }
        }
    }

    private func disconnect() {
        guard !isWorking else { return }
        errorText = nil
        infoText = nil
        isWorking = true
        Task { @MainActor in
            defer { isWorking = false }
            do {
                let status = try await store.disconnectChat()
                apiKey = ""
                if status.configured {
                    infoText = "Saved key removed, but an OPENCODE_API_KEY from .env is still active."
                } else {
                    infoText = "Disconnected — the saved key was removed from your server."
                }
            } catch {
                errorText = friendlyMessage(error)
            }
        }
    }

    private func friendlyMessage(_ error: Error) -> String {
        if let apiError = error as? APIError {
            return apiError.friendlyMessage
        }
        return error.localizedDescription
    }
}
