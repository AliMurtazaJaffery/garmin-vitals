// APIClient.swift
// Async URLSession client for the canonical Garmin Vitals server (the always-on
// VM behind Tailscale Serve, configured in Settings) plus the shared @MainActor
// AppStore that drives both the menu bar popover and dashboard window.

import Foundation

// MARK: - Errors

enum APIError: LocalizedError {
    case invalidURL(String)
    case notConfigured
    case offline(String)
    case server(Int, String)
    case decoding(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL(let value):
            return "Invalid server URL: \(value)"
        case .notConfigured:
            return "Set your Garmin Vitals server URL in Settings."
        case .offline(let base):
            return "Can't reach your Garmin Vitals server at \(base). Check that Tailscale is connected and the server is running, then hit Retry."
        case .server(let status, let message):
            return "Server error \(status): \(message)"
        case .decoding(let detail):
            return "Couldn't read the server response: \(detail)"
        case .invalidResponse:
            return "The server returned an unexpected response."
        }
    }

    /// Message suitable for showing directly to the user (no "Server error 400:" prefix).
    var friendlyMessage: String {
        switch self {
        case .server(_, let message):
            return message
        default:
            return errorDescription ?? localizedDescription
        }
    }
}

// MARK: - API client

final class APIClient: @unchecked Sendable {
    /// Empty until the user enters the always-on server URL in Settings (or
    /// install_services.sh --server-url / GARMIN_VITALS_URL supplies it).
    static let defaultBaseURLString = ""

    let baseURL: URL?
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(baseURL: URL? = nil) {
        self.baseURL = baseURL

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 320
        configuration.waitsForConnectivity = false
        self.session = URLSession(configuration: configuration)

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self.decoder = decoder

        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        self.encoder = encoder
    }

    // MARK: Transport

    private func requestData(
        path: String,
        method: String = "GET",
        bodyData: Data? = nil,
        timeout: TimeInterval = 15
    ) async throws -> Data {
        guard let baseURL else {
            throw APIError.notConfigured
        }
        guard let url = URL(string: path, relativeTo: baseURL)?.absoluteURL else {
            throw APIError.invalidURL(baseURL.absoluteString)
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bodyData {
            request.httpBody = bodyData
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.offline(baseURL.absoluteString)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            var message = String(data: data, encoding: .utf8) ?? "Unknown error"
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let detail = object["detail"] {
                if let text = detail as? String {
                    message = text
                } else {
                    message = String(describing: detail)
                }
            }
            throw APIError.server(http.statusCode, message)
        }
        return data
    }

    private func request<T: Decodable>(
        path: String,
        method: String = "GET",
        bodyData: Data? = nil,
        timeout: TimeInterval = 15
    ) async throws -> T {
        let data = try await requestData(path: path, method: method, bodyData: bodyData, timeout: timeout)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    // MARK: Endpoints

    func fetchHealth() async throws -> HealthResponse {
        try await request(path: "/api/health")
    }

    func fetchToday() async throws -> TodayResponse {
        try await request(path: "/api/today")
    }

    func fetchHistory(days: Int) async throws -> [DailyVitals] {
        try await request(path: "/api/history?days=\(days)")
    }

    func fetchActivities(limit: Int = 500) async throws -> [ActivityRecord] {
        try await request(path: "/api/activities?limit=\(limit)")
    }

    /// One activity with its GPS track, splits/laps, HR zones and weather context.
    func fetchActivityDetail(activityId: String) async throws -> ActivityDetailResponse {
        try await request(path: "/api/activities/\(activityId)", timeout: 25)
    }

    /// Fastest 1 km / 5 km / 10 km / half / marathon from recorded running laps.
    func fetchBestEfforts() async throws -> BestEffortsResponse {
        try await request(path: "/api/activities/best-efforts", timeout: 25)
    }

    /// Fetch per-activity splits, HR zones and GPS tracks from Garmin (logs in with cached tokens).
    func syncActivityDetails(force: Bool = false) async throws -> ActivityDetailsSyncResponse {
        try await request(
            path: "/api/activities/details/sync?force=\(force ? "true" : "false")",
            method: "POST",
            timeout: 600
        )
    }

    /// Daily weather, air quality (PM2.5/AQI), pollen and correlations (Open-Meteo).
    func fetchEnvironment(days: Int = 400) async throws -> EnvironmentResponse {
        try await request(path: "/api/environment?days=\(days)", timeout: 25)
    }

    /// Refresh Open-Meteo weather/air/pollen context (optionally just the last `days` days).
    /// `refreshLocation` re-detects the automatic IP location; `force` refreshes per-activity weather too.
    func syncEnvironment(days: Int? = nil, refreshLocation: Bool = false, force: Bool = false) async throws -> EnvironmentSyncResponse {
        var parts: [String] = []
        if let days { parts.append("days=\(days)") }
        if refreshLocation { parts.append("refresh_location=true") }
        if force { parts.append("force=true") }
        let query = parts.isEmpty ? "" : "?" + parts.joined(separator: "&")
        return try await request(path: "/api/environment/sync\(query)", method: "POST", timeout: 300)
    }

    /// Search cities for the environment location picker (Open-Meteo geocoding).
    func searchEnvironmentLocations(query: String) async throws -> EnvironmentLocationSearchResponse {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
        return try await request(path: "/api/environment/location/search?q=\(encoded)", timeout: 20)
    }

    /// Choose a city by name (geocoded once on the server) as the weather/air location.
    func setEnvironmentLocation(city: String) async throws -> EnvironmentLocationResponse {
        let body = try encoder.encode(EnvironmentLocationRequest(city: city, latitude: nil, longitude: nil, name: nil))
        return try await request(path: "/api/environment/location", method: "PUT", bodyData: body, timeout: 30)
    }

    /// Choose a location directly from coordinates (e.g. a search result).
    func setEnvironmentLocation(latitude: Double, longitude: Double, name: String) async throws -> EnvironmentLocationResponse {
        let body = try encoder.encode(EnvironmentLocationRequest(city: nil, latitude: latitude, longitude: longitude, name: name))
        return try await request(path: "/api/environment/location", method: "PUT", bodyData: body, timeout: 30)
    }

    /// Forget the chosen location and auto-detect again (network/IP, then activity GPS).
    func resetEnvironmentLocation() async throws -> EnvironmentLocationResponse {
        try await request(path: "/api/environment/location", method: "DELETE", timeout: 30)
    }

    func fetchInsights() async throws -> InsightsResponse {
        try await request(path: "/api/insights", timeout: 20)
    }

    func fetchAverages() async throws -> AveragesResponse {
        try await request(path: "/api/averages", timeout: 20)
    }

    /// Personal 90-day baselines + outlier flags for the latest readings (or a selected historical day).
    func fetchBaselines(date: String? = nil) async throws -> BaselinesResponse {
        var path = "/api/baselines"
        if let date, !date.isEmpty {
            path += "?date=\(date)"
        }
        return try await request(path: path, timeout: 20)
    }

    /// AI analysis of stored activities for one type (or "all"). Uses the saved OpenCode Go key/model.
    func analyzeActivities(categoryKey: String) async throws -> ActivityAnalysisResponse {
        let body = try encoder.encode(ActivityAnalysisRequest(categoryKey: categoryKey))
        return try await request(
            path: "/api/activities/analyze",
            method: "POST",
            bodyData: body,
            timeout: 180
        )
    }

    /// Contextual AI analysis for a chart, averages card, current section, history or single activity.
    func analyzeInsight(scope: String, focus: String, days: Int, activityId: String?, date: String? = nil) async throws -> InsightAnalysisResponse {
        let body = try encoder.encode(
            InsightAnalysisRequest(scope: scope, focus: focus, days: days, activityId: activityId, date: date)
        )
        return try await request(
            path: "/api/analyze",
            method: "POST",
            bodyData: body,
            timeout: 180
        )
    }

    /// Refresh the last `days` days, or backfill the entire Garmin archive when `full` is true.
    func triggerSync(days: Int = 14, full: Bool = false) async throws -> SyncResponse {
        let query = full ? "full=true&days=30" : "days=\(days)"
        return try await request(path: "/api/sync?\(query)", method: "POST", timeout: 300)
    }

    func runEvaluation(days: Int = 7) async throws -> Evaluation {
        let body = try encoder.encode(EvaluateRequest(days: days))
        return try await request(path: "/api/evaluate", method: "POST", bodyData: body, timeout: 250)
    }

    func fetchLatestEvaluation() async throws -> Evaluation? {
        let data = try await requestData(path: "/api/evaluations/latest")
        if data.isEmpty { return nil }
        let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw == "null" { return nil }
        do {
            return try decoder.decode(Evaluation.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    func fetchNotes(days: Int = 7) async throws -> [Note] {
        try await request(path: "/api/notes?days=\(days)")
    }

    func createNote(text: String, mood: Int? = nil, energy: Int? = nil, source: String = "mac") async throws -> Note {
        let body = try encoder.encode(NoteRequest(text: text, mood: mood, energy: energy, source: source))
        return try await request(path: "/api/notes", method: "POST", bodyData: body)
    }

    // MARK: Garmin account

    func fetchGarminStatus() async throws -> GarminStatusResponse {
        try await request(path: "/api/garmin/status")
    }

    func loginGarmin(email: String, password: String) async throws -> GarminLoginResponse {
        let body = try encoder.encode(GarminLoginRequest(email: email, password: password))
        return try await request(path: "/api/garmin/login", method: "POST", bodyData: body, timeout: 90)
    }

    func submitGarminMfa(loginId: String, code: String) async throws -> GarminLoginResponse {
        let body = try encoder.encode(GarminMfaRequest(loginId: loginId, code: code))
        return try await request(path: "/api/garmin/login/mfa", method: "POST", bodyData: body, timeout: 90)
    }

    // MARK: OpenCode Go chat

    func fetchChatStatus() async throws -> ChatStatusResponse {
        try await request(path: "/api/chat/status", timeout: 20)
    }

    func fetchChatModels() async throws -> ChatModelsResponse {
        try await request(path: "/api/chat/models", timeout: 25)
    }

    func saveChatConfig(apiKey: String?, model: String?) async throws -> ChatStatusResponse {
        let body = try encoder.encode(ChatConfigRequest(apiKey: apiKey, model: model))
        return try await request(path: "/api/chat/config", method: "POST", bodyData: body, timeout: 30)
    }

    func deleteChatConfig() async throws -> ChatStatusResponse {
        try await request(path: "/api/chat/config", method: "DELETE", timeout: 20)
    }

    /// Streams chat events from `/api/chat/stream` (SSE data lines decoded to ChatStreamEvent).
    func streamChat(
        messages: [ChatRequestMessage],
        days: Int,
        sessionId: String
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        let session = self.session
        let decoder = self.decoder
        let encoder = self.encoder
        let baseURL = self.baseURL

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let baseURL else {
                        throw APIError.notConfigured
                    }
                    guard let url = URL(string: "/api/chat/stream", relativeTo: baseURL)?.absoluteURL else {
                        throw APIError.invalidURL(baseURL.absoluteString)
                    }
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.timeoutInterval = 180
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    request.httpBody = try encoder.encode(
                        ChatRequest(messages: messages, days: days, sessionId: sessionId)
                    )

                    let bytes: URLSession.AsyncBytes
                    let response: URLResponse
                    do {
                        (bytes, response) = try await session.bytes(for: request)
                    } catch is CancellationError {
                        continuation.finish()
                        return
                    } catch let error as URLError where error.code == .cancelled {
                        continuation.finish()
                        return
                    } catch {
                        throw APIError.offline(baseURL.absoluteString)
                    }

                    guard let http = response as? HTTPURLResponse else {
                        throw APIError.invalidResponse
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        var data = Data()
                        do {
                            for try await byte in bytes {
                                data.append(byte)
                                if data.count >= 8192 { break }
                            }
                        } catch {
                            // fall through with whatever we got
                        }
                        var message = String(data: data, encoding: .utf8) ?? "Request failed (\(http.statusCode))"
                        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                           let detail = object["detail"] {
                            if let text = detail as? String {
                                message = text
                            } else {
                                message = String(describing: detail)
                            }
                        }
                        throw APIError.server(http.statusCode, message)
                    }

                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard trimmed.hasPrefix("data:") else { continue }
                        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard !payload.isEmpty, let payloadData = payload.data(using: .utf8) else { continue }
                        if let event = try? decoder.decode(ChatStreamEvent.self, from: payloadData) {
                            continuation.yield(event)
                            if event.type == "done" || event.type == "error" {
                                break
                            }
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}

// MARK: - App store

@MainActor
final class AppStore: ObservableObject {
    static let baseURLKey = "garminVitalsBaseURL"
    static let envURLKey = "GARMIN_VITALS_URL"
    static let defaultBaseURL = APIClient.defaultBaseURLString
    /// Interval presets used by stock/crypto-style selectors (Trends / Averages).
    /// 3650 is the "All" sentinel (all server history).
    static let allowedRanges = [3, 7, 14, 30, 60, 90, 180, 365, 3650]
    static let allRangeDays = 3650
    /// Local AI context-window presets (the AI tab has its own selector).
    /// Default is the full archive; the trailing-day options narrow it.
    static let allowedAIRanges = [7, 14, 30, 60, 90, 180, 365, 3650]
    static let defaultAIRange = 3650
    static let quickSyncDays = 14

    /// Human-readable description of a saved/requested range (0 or All sentinel = all history).
    static func rangeDisplay(_ days: Int?) -> String {
        guard let days else { return "Selected period" }
        if days <= 0 || days >= allRangeDays { return "All history" }
        switch days {
        case 365: return "Last 1Y"
        case 180: return "Last 6M"
        default: return "Last \(days) days"
        }
    }

    static func rangeLabel(_ range: Int) -> String {
        switch range {
        case allRangeDays: return "All"
        case 365: return "1Y"
        case 180: return "6M"
        default: return "\(range)D"
        }
    }

    /// Rows from `history` (ascending) that fall in the trailing `days` window.
    /// Windows are anchored to the latest recorded date, not the wall clock.
    /// `days >= allRangeDays` returns the whole archive.
    static func sliceHistory(_ history: [DailyVitals], days: Int) -> [DailyVitals] {
        guard days > 0, days < allRangeDays else { return history }
        guard let latestText = history.last?.date,
              let latest = Format.parseDay(latestText),
              let cutoff = Calendar.current.date(byAdding: .day, value: -(days - 1), to: latest) else {
            return history
        }
        return history.filter { row in
            guard let day = Format.parseDay(row.date) else { return false }
            return day >= cutoff
        }
    }

    // Data
    @Published var health: HealthResponse?
    @Published var today: TodayResponse?
    @Published var history: [DailyVitals] = []
    @Published var activities: [ActivityRecord] = []
    @Published var latestEvaluation: Evaluation?
    @Published var notes: [Note] = []
    @Published var insights: InsightsResponse?
    @Published var averages: AveragesResponse?
    @Published var baselines: BaselinesResponse?
    /// Date-specific baseline responses for browsing historical days in Current Values.
    @Published var baselinesByDate: [String: BaselinesResponse] = [:]
    @Published var bestEfforts: BestEffortsResponse?
    @Published var environment: EnvironmentResponse?
    /// Per-activity detail cache (route map, splits, HR zones, weather), keyed by activity id.
    @Published var activityDetails: [String: ActivityDetailResponse] = [:]
    @Published var activityDetailLoadingId: String?
    @Published var activityDetailErrors: [String: String] = [:]
    @Published var isSyncingDetails = false
    @Published var isSyncingEnvironment = false
    /// Location picker state for the weather/air environment.
    @Published var locationSearchResults: [EnvironmentLocationResult] = []
    @Published var isSearchingLocation = false
    @Published var isSettingLocation = false
    @Published var locationSearchError: String?
    /// Cached AI activity analyses keyed by category key ("all", "running", ...).
    @Published var activityAnalyses: [String: ActivityAnalysisResponse] = [:]
    @Published var activityAnalysisLoadingKey: String?
    @Published var activityAnalysisErrors: [String: String] = [:]
    /// Cached contextual AI analyses (charts, averages, current values, history, single activities).
    @Published var insightAnalyses: [String: InsightAnalysisResponse] = [:]
    @Published var insightAnalysisLoadingKey: String?
    @Published var insightAnalysisErrors: [String: String] = [:]

    // UI state
    @Published var isLoading = false
    /// Context window for AI briefs/chat — owned by the AI tab's own selector.
    @Published var aiRangeDays: Int = AppStore.defaultAIRange
    @Published var isSyncing = false
    @Published var isEvaluating = false
    @Published var isSavingNote = false
    @Published var errorMessage: String?
    @Published var statusMessage: String?
    @Published var garminStatus: GarminStatusResponse?
    @Published var showGarminLogin = false
    @Published var garminLoginReason: String?
    @Published var garminLoginWasForSync = false
    // Chat (OpenCode Go)
    @Published var chatMessages: [ChatMessage] = []
    @Published var chatStatus: ChatStatusResponse?
    @Published var chatStatusLoaded = false
    @Published var chatStatusError: String?
    @Published var chatModels: [ChatModelInfo] = []
    @Published var chatModelsLoading = false
    @Published var chatModelsFallback = false
    @Published var chatModelsError: String?
    @Published var isChatStreaming = false
    @Published var isSwitchingModel = false
    @Published var chatError: String?
    @Published var showOpenCodeGoSheet = false
    @Published var focusChatRequest = 0
    @Published private(set) var baseURLString: String {
        didSet { UserDefaults.standard.set(baseURLString, forKey: Self.baseURLKey) }
    }
    /// True after the first-launch Settings prompt has been shown.
    @Published private(set) var didPromptServerSetup = false

    private var client: APIClient
    private var autoRefreshTask: Task<Void, Never>?
    private var lastRefresh = Date.distantPast
    private var chatSessionId = "ses_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    private var chatTask: Task<Void, Never>?

    init() {
        let saved = (UserDefaults.standard.string(forKey: Self.baseURLKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let environmentURL = (ProcessInfo.processInfo.environment[Self.envURLKey] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let initial = Self.normalizedURL(saved.isEmpty ? environmentURL : saved)
        baseURLString = initial.map(Self.cleanURLString) ?? ""
        client = APIClient(baseURL: initial)
    }

    // MARK: Derived state

    /// True when a server URL has been saved (or supplied via GARMIN_VITALS_URL).
    var isServerConfigured: Bool {
        !baseURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Show the Settings sheet once on launch when no server is configured yet.
    func promptServerSetupIfNeeded() -> Bool {
        guard !isServerConfigured, !didPromptServerSetup else { return false }
        didPromptServerSetup = true
        return true
    }

    /// Normalize a server URL (adds https:// for .ts.net hosts, default http://
    /// for explicit local-dev hosts, strips trailing slashes). Nil if blank or invalid.
    static func normalizedURL(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            text = (lower.contains(".ts.net") ? "https://" : "http://") + text
        }
        guard let url = URL(string: text), let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    static func cleanURLString(_ url: URL) -> String {
        var text = url.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// True when no Garmin tokens are stored yet.
    var garminNeedsConnection: Bool {
        guard let health else { return false }
        return !health.hasGarminTokens
    }

    var garminAccountEmail: String? { garminStatus?.email }

    /// Update the AI context window from the AI tab's local interval tabs.
    func setAIRange(_ days: Int) {
        guard Self.allowedAIRanges.contains(days) else { return }
        aiRangeDays = days
    }

    /// Friendly phrase for prompts/labels ("your entire archive" or "the last 30D").
    var aiRangeText: String {
        aiRangeDays >= Self.allRangeDays ? "your entire archive" : "the last \(Self.rangeLabel(aiRangeDays))"
    }

    var chatConfigured: Bool { chatStatus?.configured == true }

    /// True when the evaluator is configured to use OpenCode Go (the default).
    var evaluatorUsesOpenCodeGo: Bool {
        (health?.llmProvider ?? "opencode-go").lowercased() == "opencode-go"
    }

    /// True when AI briefs need an OpenCode Go key and none is connected yet.
    var aiNeedsOpenCodeKey: Bool {
        evaluatorUsesOpenCodeGo && chatStatusLoaded && chatStatus != nil && !chatConfigured
    }

    var chatModelDisplayName: String {
        let id = chatStatus?.model ?? chatStatus?.defaultModel ?? "deepseek-v4.1-flash"
        if let match = chatModels.first(where: { $0.id == id }) { return match.name }
        return id
    }

    /// True when we have never successfully talked to the server (or it dropped).
    var isOffline: Bool { health == nil }

    var hasAnyData: Bool { today?.vitals != nil || health != nil }

    /// Compact menu bar label: Body Battery when available, otherwise resting HR.
    var menuBarBadge: String? {
        if let battery = today?.vitals?.bodyBatteryCurrent { return "\(battery)" }
        if let restingHr = today?.vitals?.restingHr { return "\(restingHr)" }
        return nil
    }

    // MARK: Base URL

    func applyBaseURL(_ raw: String) {
        let trim = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let normalized = Self.normalizedURL(trim) else {
            baseURLString = ""
            client = APIClient(baseURL: nil)
            resetServerState()
            return
        }
        baseURLString = Self.cleanURLString(normalized)
        client = APIClient(baseURL: normalized)
        resetServerState()
        Task { await refreshAll() }
    }

    /// Clear all loaded data whenever the server URL changes or is cleared.
    private func resetServerState() {
        health = nil
        today = nil
        history = []
        activities = []
        latestEvaluation = nil
        notes = []
        insights = nil
        averages = nil
        baselines = nil
        baselinesByDate = [:]
        bestEfforts = nil
        environment = nil
        activityDetails = [:]
        activityDetailErrors = [:]
        activityAnalyses = [:]
        activityAnalysisErrors = [:]
        insightAnalyses = [:]
        insightAnalysisErrors = [:]
        locationSearchResults = []
        locationSearchError = nil
        garminStatus = nil
        errorMessage = nil
        statusMessage = nil
        lastRefresh = .distantPast
        chatStatus = nil
        chatStatusLoaded = false
        chatStatusError = nil
        chatModels = []
        chatModelsError = nil
        clearChat()
    }

    // MARK: Refresh

    func startAutoRefresh() {
        guard autoRefreshTask == nil else { return }
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                if Task.isCancelled { break }
                await self?.refreshAll()
            }
        }
    }

    func refreshIfStale() async {
        guard isServerConfigured else { return }
        if today == nil || Date().timeIntervalSince(lastRefresh) > 30 {
            await refreshAll()
        }
    }

    func refreshAll() async {
        guard isServerConfigured else {
            isLoading = false
            health = nil
            errorMessage = nil
            return
        }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        let api = client
        do {
            async let healthTask = api.fetchHealth()
            async let todayTask = api.fetchToday()
            // The archive is small enough to load whole; each section slices
            // it with its own interval tabs (Trends, Averages, AI).
            async let historyTask = api.fetchHistory(days: 0)
            async let activitiesTask = api.fetchActivities(limit: 500)
            async let notesTask = api.fetchNotes(days: 7)
            async let insightsTask = api.fetchInsights()
            async let averagesTask = api.fetchAverages()

            let (health, today, history, activities, notes, insights, averages) = try await (
                healthTask, todayTask, historyTask, activitiesTask, notesTask, insightsTask, averagesTask
            )
            // Context endpoints are optional so a failure never blanks the dashboard.
            async let bestEffortsFetch = api.fetchBestEfforts()
            async let environmentFetch = api.fetchEnvironment(days: 400)
            async let baselinesFetch = api.fetchBaselines()
            let bestEfforts = try? await bestEffortsFetch
            let environment = try? await environmentFetch
            let baselines = try? await baselinesFetch

            self.health = health
            self.today = today
            self.history = history
            self.activities = activities
            self.notes = notes
            self.insights = insights
            self.averages = averages
            self.baselines = baselines ?? self.baselines
            self.bestEfforts = bestEfforts ?? self.bestEfforts
            self.environment = environment ?? self.environment
            self.latestEvaluation = today.evaluation
            self.errorMessage = nil
            self.lastRefresh = Date()
            if !chatStatusLoaded {
                Task { await self.loadChatStatus() }
            }
        } catch is CancellationError {
            return
        } catch {
            self.health = nil
            self.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: Actions

    /// Quick refresh of the recent window. Older server history stays untouched.
    func sync() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let result = try await client.triggerSync(days: Self.quickSyncDays)
            let activities = result.syncedActivities
            let extras = (result.syncedWeighIns ?? 0) > 0 ? " · \(result.syncedWeighIns ?? 0) weigh-ins" : ""
            let napExtra = (result.syncedNaps ?? 0) > 0 ? " · \(result.syncedNaps ?? 0) nap\(result.syncedNaps == 1 ? "" : "s")" : ""
            statusMessage = "Synced \(result.syncedDays) days · \(activities) activities\(extras)\(napExtra)"
            activityAnalyses = [:]
            activityAnalysisErrors = [:]
            insightAnalyses = [:]
            insightAnalysisErrors = [:]
            activityDetails = [:]
            activityDetailErrors = [:]
            await refreshAll()
        } catch is CancellationError {
            return
        } catch let error as APIError {
            if case .server(401, let message) = error {
                // Garmin token missing or expired: ask for credentials in the UI, then retry.
                errorMessage = nil
                statusMessage = "Garmin reconnect required"
                promptGarminLogin(reason: message, forSync: true)
            } else {
                errorMessage = error.errorDescription ?? error.localizedDescription
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Load one activity's route map, splits, HR zones and weather (cached per id).
    func loadActivityDetail(activityId: String, force: Bool = false) async {
        if !force, activityDetails[activityId] != nil { return }
        activityDetailLoadingId = activityId
        activityDetailErrors[activityId] = nil
        defer { if activityDetailLoadingId == activityId { activityDetailLoadingId = nil } }
        do {
            let detail = try await client.fetchActivityDetail(activityId: activityId)
            activityDetails[activityId] = detail
        } catch is CancellationError {
            return
        } catch let error as APIError {
            activityDetailErrors[activityId] = error.friendlyMessage
        } catch {
            activityDetailErrors[activityId] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Fetch splits, HR zones and GPS tracks from Garmin for activities missing them.
    func syncActivityDetails(force: Bool = false) async {
        guard !isSyncingDetails else { return }
        isSyncingDetails = true
        defer { isSyncingDetails = false }
        statusMessage = "Syncing activity maps, splits & HR zones from Garmin… this can take a minute"
        do {
            let result = try await client.syncActivityDetails(force: force)
            let synced = result.synced ?? 0
            let skipped = result.skipped ?? 0
            activityDetails = [:]
            activityDetailErrors = [:]
            await refreshAll()
            statusMessage = "Activity details synced · \(synced) updated\(skipped > 0 ? " · \(skipped) already saved" : "")"
        } catch is CancellationError {
            return
        } catch let error as APIError {
            if case .server(401, let message) = error {
                errorMessage = nil
                statusMessage = "Garmin reconnect required to sync activity details"
                promptGarminLogin(reason: message, forSync: false)
            } else {
                errorMessage = error.friendlyMessage
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Refresh Open-Meteo weather / air quality / pollen context (whole archive or last `days`).
    func syncEnvironment(days: Int? = nil, refreshLocation: Bool = false) async {
        guard !isSyncingEnvironment else { return }
        isSyncingEnvironment = true
        defer { isSyncingEnvironment = false }
        do {
            let result = try await client.syncEnvironment(days: days, refreshLocation: refreshLocation)
            if let env = try? await client.fetchEnvironment(days: 400) {
                environment = env
            }
            let place = result.location?.name.map { " · \($0)" } ?? ""
            statusMessage = "Environment updated · \(result.daysSynced ?? 0) days\(place)"
            if let warning = result.warnings?.first, !warning.isEmpty {
                errorMessage = warning
            }
        } catch is CancellationError {
            return
        } catch let error as APIError {
            errorMessage = error.friendlyMessage
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: Environment location (weather / air quality)

    /// Search cities for the environment location picker.
    func searchEnvironmentLocations(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            locationSearchResults = []
            locationSearchError = nil
            return
        }
        isSearchingLocation = true
        locationSearchError = nil
        defer { isSearchingLocation = false }
        do {
            let response = try await client.searchEnvironmentLocations(query: trimmed)
            locationSearchResults = response.results
            if response.results.isEmpty {
                locationSearchError = "No cities found for “\(trimmed)”."
            }
        } catch is CancellationError {
            return
        } catch let error as APIError {
            locationSearchResults = []
            locationSearchError = error.friendlyMessage
        } catch {
            locationSearchResults = []
            locationSearchError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Pick a city by name as the weather/air location, then refill environment data.
    func setEnvironmentCity(_ city: String) async {
        await changeEnvironmentLocation(status: "Setting weather location…") {
            try await self.client.setEnvironmentLocation(city: city)
        }
    }

    /// Pick a specific search result as the weather/air location.
    func setEnvironmentLocation(_ result: EnvironmentLocationResult) async {
        let name = result.label ?? result.name
        await changeEnvironmentLocation(status: "Setting weather location…") {
            try await self.client.setEnvironmentLocation(
                latitude: result.latitude,
                longitude: result.longitude,
                name: name
            )
        }
    }

    /// Forget the chosen location and auto-detect again (network/IP, then activity GPS).
    func resetEnvironmentLocation() async {
        await changeEnvironmentLocation(status: "Auto-detecting location…") {
            try await self.client.resetEnvironmentLocation()
        }
    }

    private func changeEnvironmentLocation(
        status: String,
        _ operation: @escaping () async throws -> EnvironmentLocationResponse
    ) async {
        guard !isSettingLocation else { return }
        isSettingLocation = true
        defer { isSettingLocation = false }
        statusMessage = status
        do {
            let response = try await operation()
            locationSearchResults = []
            locationSearchError = nil
            let sync = try await client.syncEnvironment()
            if let env = try? await client.fetchEnvironment(days: 400) {
                environment = env
            }
            let place = environment?.location?.name ?? response.location?.name ?? ""
            statusMessage = "Location: \(place) · \(sync.daysSynced ?? 0) days refreshed"
            if let warning = sync.warnings?.first, !warning.isEmpty {
                errorMessage = warning
            }
        } catch is CancellationError {
            return
        } catch let error as APIError {
            errorMessage = error.friendlyMessage
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func analyzeActivities(categoryKey: String) async {
        guard activityAnalysisLoadingKey == nil else { return }
        let key = categoryKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let safeKey = key.isEmpty ? "all" : key
        if !chatStatusLoaded { await loadChatStatus() }
        guard chatConfigured else {
            activityAnalysisErrors[safeKey] = nil
            chatError = "Connect OpenCode Go to analyze your activities."
            showOpenCodeGoSheet = true
            return
        }
        activityAnalysisLoadingKey = safeKey
        activityAnalysisErrors[safeKey] = nil
        defer { activityAnalysisLoadingKey = nil }
        do {
            let result = try await client.analyzeActivities(categoryKey: safeKey)
            activityAnalyses[safeKey] = result
            statusMessage = "Activity analysis ready · \(result.categoryLabel ?? safeKey)"
        } catch is CancellationError {
            return
        } catch let error as APIError {
            if case .server(let status, let message) = error,
               [401, 402, 403, 429].contains(status)
                || (status == 400 && message.lowercased().contains("opencode go")) {
                chatError = message
                showOpenCodeGoSheet = true
            } else {
                activityAnalysisErrors[safeKey] = error.friendlyMessage
            }
        } catch {
            activityAnalysisErrors[safeKey] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Load personal baselines anchored to one historical day (cached per date).
    func loadBaselines(for date: String) async {
        guard !date.isEmpty else { return }
        if baselinesByDate[date] != nil || baselines?.asOf == date { return }
        do {
            let response = try await client.fetchBaselines(date: date)
            baselinesByDate[date] = response
        } catch is CancellationError {
            return
        } catch {
            // Badges are optional; browsing still works without them.
        }
    }

    /// Contextual AI analysis (chart/trend, averages, current section, history or single activity).
    /// Results are cached by the target key; the sheet shows loading/error/result.
    func analyzeInsight(_ target: AnalysisTarget) async {
        guard insightAnalysisLoadingKey == nil else { return }
        let key = target.cacheKey
        if !chatStatusLoaded { await loadChatStatus() }
        guard chatConfigured else {
            insightAnalysisErrors[key] = "Connect OpenCode Go to analyze your data with AI."
            return
        }
        insightAnalysisLoadingKey = key
        insightAnalysisErrors[key] = nil
        defer { insightAnalysisLoadingKey = nil }
        do {
            let result = try await client.analyzeInsight(
                scope: target.scope,
                focus: target.focus,
                days: target.days,
                activityId: target.activityId,
                date: target.date
            )
            insightAnalyses[key] = result
            statusMessage = "AI analysis ready · \(target.title)"
        } catch is CancellationError {
            return
        } catch let error as APIError {
            insightAnalysisErrors[key] = error.friendlyMessage
        } catch {
            insightAnalysisErrors[key] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// One-time / on-demand full-history backfill from Garmin Connect. Existing
    /// server rows are merged, never deleted.
    func backfillHistory() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        statusMessage = "Backfilling all Garmin history… this can take a minute"
        do {
            let result = try await client.triggerSync(full: true)
            let days = result.totalDays ?? result.syncedDays
            let start = result.historyStart.map { " from \(Format.shortDate(day: $0))" } ?? ""
            let activities = result.totalActivities ?? result.syncedActivities
            statusMessage = "History backfilled · \(days) days\(start) · \(activities) activities"
            activityAnalyses = [:]
            activityAnalysisErrors = [:]
            insightAnalyses = [:]
            insightAnalysisErrors = [:]
            activityDetails = [:]
            activityDetailErrors = [:]
            await refreshAll()
        } catch is CancellationError {
            return
        } catch let error as APIError {
            if case .server(401, let message) = error {
                errorMessage = nil
                statusMessage = "Garmin reconnect required to backfill history"
                promptGarminLogin(reason: message, forSync: false)
            } else {
                errorMessage = error.errorDescription ?? error.localizedDescription
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: Garmin account (in-app sign-in / reconnect)

    func promptGarminLogin(reason: String? = nil, forSync: Bool = false) {
        garminLoginReason = reason
        garminLoginWasForSync = forSync
        showGarminLogin = true
    }

    func cancelGarminLogin() {
        garminLoginReason = nil
        garminLoginWasForSync = false
        showGarminLogin = false
    }

    func garminLoginSheetDismissed() {
        garminLoginReason = nil
        garminLoginWasForSync = false
    }

    func fetchGarminStatus() async -> GarminStatusResponse? {
        do {
            let status = try await client.fetchGarminStatus()
            garminStatus = status
            return status
        } catch {
            return nil
        }
    }

    func beginGarminLogin(email: String, password: String) async throws -> GarminLoginResponse {
        try await client.loginGarmin(email: email, password: password)
    }

    func submitGarminMfa(loginId: String, code: String) async throws -> GarminLoginResponse {
        try await client.submitGarminMfa(loginId: loginId, code: code)
    }

    /// Called by the sign-in sheet after tokens were saved. Refreshes and, if the
    /// sheet was triggered by a failed Sync, retries the Sync automatically.
    func garminLoginSucceeded() async {
        let shouldSync = garminLoginWasForSync
        garminLoginWasForSync = false
        garminLoginReason = nil
        showGarminLogin = false
        statusMessage = "Garmin connected"
        garminStatus = nil
        await refreshAll()
        if shouldSync {
            await sync()
        }
    }

    func evaluate() async {
        guard !isEvaluating else { return }
        if evaluatorUsesOpenCodeGo && !chatConfigured {
            if !chatStatusLoaded { await loadChatStatus() }
            if !chatConfigured {
                errorMessage = nil
                showOpenCodeGoSheet = true
                return
            }
        }
        isEvaluating = true
        defer { isEvaluating = false }
        do {
            let evaluation = try await client.runEvaluation(days: aiRangeDays)
            latestEvaluation = evaluation
            today?.evaluation = evaluation
            errorMessage = nil
            chatError = nil
            statusMessage = "AI brief ready · \(evaluation.readinessLabel ?? "Steady")"
        } catch is CancellationError {
            return
        } catch let error as APIError {
            if evaluatorUsesOpenCodeGo, case .server(let status, let message) = error,
               [400, 401, 402, 403, 429].contains(status) {
                errorMessage = nil
                chatError = message
                showOpenCodeGoSheet = true
            } else {
                errorMessage = error.errorDescription ?? error.localizedDescription
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Returns true when the note was saved.
    func addNote(text: String, mood: Int?, energy: Int?) async -> Bool {
        guard !isSavingNote else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        isSavingNote = true
        defer { isSavingNote = false }
        do {
            _ = try await client.createNote(text: trimmed, mood: mood, energy: energy, source: "mac")
            if let notes = try? await client.fetchNotes(days: 7) {
                self.notes = notes
            }
            if let today = try? await client.fetchToday() {
                self.today = today
                self.latestEvaluation = today.evaluation
            }
            errorMessage = nil
            return true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    // MARK: Chat (OpenCode Go)

    func requestChatFocus() {
        focusChatRequest += 1
    }

    func loadChatStatus() async {
        do {
            let status = try await client.fetchChatStatus()
            chatStatus = status
            chatStatusLoaded = true
            chatStatusError = nil
            if status.configured && chatModels.isEmpty && !chatModelsLoading {
                await loadChatModels()
            }
        } catch {
            chatStatusLoaded = true
            if chatStatus == nil {
                chatStatusError = friendlyMessage(error)
            }
        }
    }

    /// Switch the OpenCode Go model without re-entering the key. Applies to chat and AI briefs.
    func switchChatModel(to modelId: String) async -> Bool {
        guard chatStatus?.configured == true, !isSwitchingModel, !isChatStreaming else { return false }
        if modelId == chatStatus?.model { return true }
        isSwitchingModel = true
        defer { isSwitchingModel = false }
        do {
            let status = try await client.saveChatConfig(apiKey: nil, model: modelId)
            chatStatus = status
            chatError = nil
            let name = chatModels.first(where: { $0.id == modelId })?.name ?? modelId
            statusMessage = "AI model: \(name)"
            return true
        } catch {
            chatError = "Couldn't switch model: \(friendlyMessage(error))"
            return false
        }
    }

    func loadChatModels(force: Bool = false) async {
        if chatModelsLoading { return }
        if !force && !chatModels.isEmpty { return }
        chatModelsLoading = true
        chatModelsError = nil
        defer { chatModelsLoading = false }
        do {
            let response = try await client.fetchChatModels()
            chatModels = response.models
            chatModelsFallback = response.fallback ?? false
            if response.models.isEmpty {
                chatModelsError = "OpenCode Go returned no chat models."
            }
        } catch {
            chatModelsError = friendlyMessage(error)
        }
    }

    func saveChatConfig(apiKey: String?, model: String?) async throws -> ChatStatusResponse {
        let status = try await client.saveChatConfig(apiKey: apiKey, model: model)
        chatStatus = status
        chatStatusLoaded = true
        chatStatusError = nil
        chatError = nil
        return status
    }

    func disconnectChat() async throws -> ChatStatusResponse {
        let status = try await client.deleteChatConfig()
        chatStatus = status
        chatStatusLoaded = true
        chatStatusError = nil
        chatError = nil
        return status
    }

    func clearChat() {
        chatTask?.cancel()
        chatTask = nil
        isChatStreaming = false
        chatMessages = []
        chatError = nil
        chatSessionId = "ses_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    func stopChatStreaming() {
        chatTask?.cancel()
        chatTask = nil
        isChatStreaming = false
        if let last = chatMessages.last, last.role == .assistant, last.text.isEmpty {
            chatMessages.removeLast()
        }
    }

    func sendChatMessage(_ rawText: String) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isChatStreaming else { return }
        guard chatConfigured else {
            chatError = "Connect OpenCode Go to start chatting."
            showOpenCodeGoSheet = true
            return
        }
        chatError = nil

        chatMessages.append(ChatMessage(role: .user, text: text))
        let assistantId = UUID()
        chatMessages.append(ChatMessage(id: assistantId, role: .assistant, text: ""))
        isChatStreaming = true

        let history = chatMessages.dropLast().suffix(20).map {
            ChatRequestMessage(role: $0.role.rawValue, content: $0.text)
        }
        let days = aiRangeDays
        let sessionId = chatSessionId
        let api = client

        chatTask?.cancel()
        chatTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var accumulated = ""
            var failed = false
            do {
                for try await event in api.streamChat(
                    messages: Array(history),
                    days: days,
                    sessionId: sessionId
                ) {
                    if Task.isCancelled { break }
                    switch event.type {
                    case "delta":
                        if let chunk = event.text, !chunk.isEmpty {
                            accumulated += chunk
                            self.updateChatMessage(id: assistantId, text: accumulated)
                        }
                    case "done":
                        let finalText = (event.reply?.isEmpty == false ? event.reply! : accumulated)
                        self.updateChatMessage(id: assistantId, text: finalText, dataWindow: event.window)
                        if let newSession = event.sessionId, !newSession.isEmpty {
                            self.chatSessionId = newSession
                        }
                        if finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            failed = true
                            self.failChat(
                                message: "OpenCode Go returned an empty reply. Try again.",
                                assistantId: assistantId
                            )
                        }
                        Task { await self.loadChatStatus() }
                    case "error":
                        failed = true
                        self.failChat(
                            message: event.message ?? "OpenCode Go returned an error.",
                            assistantId: assistantId
                        )
                    default:
                        break
                    }
                    if failed { break }
                }
                if !Task.isCancelled, !failed, accumulated.isEmpty,
                   let index = self.chatMessages.firstIndex(where: { $0.id == assistantId }),
                   self.chatMessages[index].text.isEmpty {
                    self.failChat(
                        message: "OpenCode Go returned an empty reply. Try again.",
                        assistantId: assistantId
                    )
                }
            } catch is CancellationError {
                // User stopped the stream; keep any partial text.
            } catch {
                if !Task.isCancelled {
                    self.failChat(message: self.friendlyMessage(error), assistantId: assistantId)
                }
            }
            if !Task.isCancelled {
                self.isChatStreaming = false
                self.chatTask = nil
            }
        }
    }

    private func updateChatMessage(id: UUID, text: String, dataWindow: DataWindowInfo? = nil) {
        guard let index = chatMessages.firstIndex(where: { $0.id == id }) else { return }
        chatMessages[index].text = text
        if let dataWindow {
            chatMessages[index].dataWindow = dataWindow
        }
    }

    private func failChat(message: String, assistantId: UUID) {
        chatError = message
        if let index = chatMessages.firstIndex(where: { $0.id == assistantId }),
           chatMessages[index].text.isEmpty {
            chatMessages.remove(at: index)
        }
    }

    private func friendlyMessage(_ error: Error) -> String {
        if let apiError = error as? APIError {
            return apiError.friendlyMessage
        }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
