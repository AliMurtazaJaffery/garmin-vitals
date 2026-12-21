// APIClient.swift
// Async URLSession client for the local Garmin Vitals backend (default http://127.0.0.1:8000)
// plus the shared @MainActor AppStore that drives both the menu bar popover and dashboard window.

import Foundation

// MARK: - Errors

enum APIError: LocalizedError {
    case invalidURL(String)
    case offline(String)
    case server(Int, String)
    case decoding(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL(let value):
            return "Invalid backend URL: \(value)"
        case .offline(let base):
            return "Can't reach the backend at \(base). Start the server on :8000 (cd backend && uvicorn app.main:app --reload), then hit Retry."
        case .server(let status, let message):
            return "Backend error \(status): \(message)"
        case .decoding(let detail):
            return "Couldn't read the backend response: \(detail)"
        case .invalidResponse:
            return "The backend returned an unexpected response."
        }
    }

    /// Message suitable for showing directly to the user (no "Backend error 400:" prefix).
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
    static let defaultBaseURLString = "http://127.0.0.1:8000"

    let baseURL: URL
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(baseURL: URL = URL(string: APIClient.defaultBaseURLString)!) {
        self.baseURL = baseURL

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 260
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

    func fetchActivities(limit: Int = 20) async throws -> [ActivityRecord] {
        try await request(path: "/api/activities?limit=\(limit)")
    }

    func triggerSync(days: Int = 14) async throws -> SyncResponse {
        try await request(path: "/api/sync?days=\(days)", method: "POST", timeout: 250)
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
}

// MARK: - App store

@MainActor
final class AppStore: ObservableObject {
    static let baseURLKey = "garminVitalsBaseURL"
    static let defaultBaseURL = APIClient.defaultBaseURLString
    static let allowedRanges = [7, 14, 30]

    // Data
    @Published var health: HealthResponse?
    @Published var today: TodayResponse?
    @Published var history: [DailyVitals] = []
    @Published var activities: [ActivityRecord] = []
    @Published var latestEvaluation: Evaluation?
    @Published var notes: [Note] = []

    // UI state
    @Published var rangeDays: Int = 7
    @Published var isLoading = false
    @Published var isSyncing = false
    @Published var isEvaluating = false
    @Published var isSavingNote = false
    @Published var errorMessage: String?
    @Published var statusMessage: String?
    @Published var garminStatus: GarminStatusResponse?
    @Published var showGarminLogin = false
    @Published var garminLoginReason: String?
    @Published var garminLoginWasForSync = false
    @Published private(set) var baseURLString: String {
        didSet { UserDefaults.standard.set(baseURLString, forKey: Self.baseURLKey) }
    }

    private var client: APIClient
    private var autoRefreshTask: Task<Void, Never>?
    private var lastRefresh = Date.distantPast

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.baseURLKey) ?? Self.defaultBaseURL
        baseURLString = saved
        client = APIClient(baseURL: Self.normalizedURL(saved))
    }

    // MARK: Derived state

    static func normalizedURL(_ raw: String) -> URL {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = defaultBaseURL }
        let lower = text.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            text = "http://" + text
        }
        while text.hasSuffix("/") { text.removeLast() }
        return URL(string: text) ?? URL(string: defaultBaseURL)!
    }

    var webURL: URL {
        URL(string: baseURLString) ?? URL(string: Self.defaultBaseURL)!
    }

    var demoMode: Bool { health?.demoMode ?? false }

    /// True when we're in live mode but no Garmin tokens are stored yet.
    var garminNeedsConnection: Bool {
        guard let health else { return false }
        return !health.demoMode && !health.hasGarminTokens
    }

    var garminAccountEmail: String? { garminStatus?.email }

    /// True when we have never successfully talked to the backend (or it dropped).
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
        let normalized = Self.normalizedURL(raw)
        var cleaned = normalized.absoluteString
        while cleaned.hasSuffix("/") { cleaned.removeLast() }
        baseURLString = cleaned
        client = APIClient(baseURL: normalized)
        errorMessage = nil
        statusMessage = nil
        lastRefresh = .distantPast
        Task { await refreshAll() }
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
        if today == nil || Date().timeIntervalSince(lastRefresh) > 30 {
            await refreshAll()
        }
    }

    func refreshAll() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        let api = client
        let range = rangeDays
        do {
            async let healthTask = api.fetchHealth()
            async let todayTask = api.fetchToday()
            async let historyTask = api.fetchHistory(days: range)
            async let activitiesTask = api.fetchActivities(limit: 20)
            async let notesTask = api.fetchNotes(days: 7)

            let (health, today, history, activities, notes) = try await (
                healthTask, todayTask, historyTask, activitiesTask, notesTask
            )
            // Ignore a response that arrived after the user switched ranges.
            guard range == rangeDays else { return }

            self.health = health
            self.today = today
            self.history = history
            self.activities = activities
            self.notes = notes
            self.latestEvaluation = today.evaluation
            self.errorMessage = nil
            self.lastRefresh = Date()
        } catch is CancellationError {
            return
        } catch {
            self.health = nil
            self.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func setRange(_ days: Int) async {
        guard Self.allowedRanges.contains(days), days != rangeDays else { return }
        rangeDays = days
        let api = client
        do {
            let history = try await api.fetchHistory(days: days)
            guard days == rangeDays else { return }
            self.history = history
            self.errorMessage = self.health == nil ? self.errorMessage : nil
            self.lastRefresh = Date()
        } catch {
            self.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: Actions

    func sync() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let result = try await client.triggerSync(days: max(rangeDays, 14))
            statusMessage = "Synced \(result.syncedDays) days · \(result.syncedActivities) activities"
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
        isEvaluating = true
        defer { isEvaluating = false }
        do {
            let evaluation = try await client.runEvaluation(days: rangeDays)
            latestEvaluation = evaluation
            today?.evaluation = evaluation
            errorMessage = nil
            statusMessage = "AI brief ready · \(evaluation.readinessLabel ?? "Steady")"
        } catch is CancellationError {
            return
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
}
