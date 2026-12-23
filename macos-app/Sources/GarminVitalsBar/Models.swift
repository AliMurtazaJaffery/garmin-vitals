// Models.swift
// Codable structs matching the Garmin Vitals backend API + display formatters.
// The JSONDecoder uses `.convertFromSnakeCase`, so `resting_hr` -> `restingHr`, etc.

import Foundation

// MARK: - API models

struct HealthResponse: Codable, Sendable {
    let status: String
    let lastSync: String?
    let llmProvider: String
    let hasGarminTokens: Bool
}

struct DailyVitals: Codable, Identifiable, Sendable {
    let date: String
    let restingHr: Int?
    let minHr: Int?
    let maxHr: Int?
    let hrvStatus: String?
    let hrvLastNightAvg: Double?
    let hrvWeeklyAvg: Double?
    let bodyBatteryCurrent: Int?
    let bodyBatteryHigh: Int?
    let bodyBatteryLow: Int?
    let bodyBatteryCharged: Int?
    let bodyBatteryDrained: Int?
    let stressAvg: Int?
    let stressMax: Int?
    let sleepScore: Int?
    let sleepDurationSec: Int?
    let sleepDeepSec: Int?
    let sleepLightSec: Int?
    let sleepRemSec: Int?
    let sleepAwakeSec: Int?
    let steps: Int?
    let caloriesTotal: Int?
    let caloriesActive: Int?
    let distanceM: Double?
    let spo2Avg: Double?
    let respirationAvg: Double?
    let vo2Max: Double?
    let trainingReadiness: Int?
    // Extended history fields (added with the full-archive sync)
    let stepsGoal: Int?
    let floorsUp: Int?
    let floorsDown: Int?
    let intensityModerateMin: Int?
    let intensityVigorousMin: Int?
    let intensityGoalMin: Int?
    let restingCalories: Int?
    let stressRestSec: Int?
    let stressLowSec: Int?
    let stressMediumSec: Int?
    let stressHighSec: Int?
    let stressActivitySec: Int?
    let hydrationMl: Int?
    let hydrationGoalMl: Int?
    let respirationMin: Double?
    let respirationMax: Double?
    let sleepQuality: String?
    let sleepStart: String?
    let sleepEnd: String?
    let sleepNeedMin: Int?
    let sleepAvgHr: Double?
    let sleepAvgHrv: Double?
    let sleepAvgRespiration: Double?
    let sleepSpo2: Double?
    let skinTempC: Double?
    let sleepBbChange: Int?
    let napCount: Int?
    let napTotalSec: Int?
    let naps: [NapRecord]?
    let hrvFiveMinHigh: Double?
    let hrvBaselineLow: Double?
    let hrvBaselineHigh: Double?
    let hrvFeedback: String?
    let readinessLevel: String?
    let readinessFeedback: String?
    let acuteLoad: Double?
    let chronicLoad: Double?
    let acwrPercent: Double?
    let acwrStatus: String?
    let trainingStatus: String?
    let fitnessAge: Double?
    let rawJson: String?
    let syncedAt: String?

    var id: String { date }
}

struct NapRecord: Codable, Identifiable, Sendable {
    let napId: String
    let calendarDate: String?
    let startGmt: String?
    let endGmt: String?
    let startLocal: String?
    let endLocal: String?
    let startOffsetMin: Int?
    let endOffsetMin: Int?
    let durationSec: Int?
    let feedback: String?
    let source: Int?
    let sourceLabel: String?
    let rawJson: String?
    let syncedAt: String?

    var id: String { napId }

    var startClock: String {
        Format.timeOfDay(fromISO: startLocal) ?? Format.timeOfDay(fromISO: startGmt) ?? "—"
    }

    var endClock: String {
        Format.timeOfDay(fromISO: endLocal) ?? Format.timeOfDay(fromISO: endGmt) ?? "—"
    }

    var durationText: String {
        guard let durationSec, durationSec > 0 else { return "—" }
        return Format.compactDuration(seconds: durationSec)
    }

    var sourceText: String {
        if let sourceLabel, !sourceLabel.isEmpty { return sourceLabel }
        switch source {
        case 0: return "Auto-detected"
        case 1: return "Garmin Connect"
        case 2: return "Manual"
        default: return "Nap"
        }
    }

    /// Humanize Garmin's concatenated nap feedback tokens (e.g.
    /// `LATE_TIMING_IDEAL_DURATION_LOW_NEED` -> "Late timing · Ideal duration · Low need").
    var feedbackText: String? {
        guard let feedback, !feedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        if feedback.contains(" ") { return Format.displayCode(feedback) }
        let known: [(String, String)] = [
            ("LATE_TIMING", "Late timing"),
            ("EARLY_TIMING", "Early timing"),
            ("IDEAL_TIMING", "Ideal timing"),
            ("IDEAL_DURATION", "Ideal duration"),
            ("SHORT_DURATION", "Short duration"),
            ("LONG_DURATION", "Long duration"),
            ("LOW_NEED", "Low need"),
            ("HIGH_NEED", "High need"),
            ("NO_FEEDBACK", "No feedback"),
        ]
        var remaining = feedback.uppercased()
        var parts: [String] = []
        for (token, label) in known where remaining.contains(token) {
            parts.append(label)
            remaining = remaining.replacingOccurrences(of: token, with: "")
        }
        let leftovers = remaining
            .split(separator: "_")
            .map { String($0).lowercased() }
            .filter { !$0.isEmpty }
        if !leftovers.isEmpty {
            let text = leftovers.joined(separator: " ")
            parts.append(text.prefix(1).uppercased() + text.dropFirst())
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct ActivityRecord: Codable, Identifiable, Sendable {
    let activityId: String
    let startTime: String
    let date: String
    let name: String?
    let activityType: String?
    let durationSec: Double?
    let distanceM: Double?
    let avgHr: Int?
    let maxHr: Int?
    let calories: Int?
    let avgPaceSecPerKm: Double?
    let elevationGainM: Double?
    let rawJson: String?
    let syncedAt: String?

    var id: String { activityId }
}

struct BodyComposition: Codable, Identifiable, Sendable {
    let sampleId: String
    let calendarDate: String
    let measuredAt: String?
    let weightKg: Double?
    let bmi: Double?
    let bodyFatPct: Double?
    let bodyWaterPct: Double?
    let boneMassKg: Double?
    let muscleMassKg: Double?
    let visceralFat: Double?
    let metabolicAge: Int?
    let source: String?
    let rawJson: String?
    let syncedAt: String?

    var id: String { sampleId }
}

struct PersonalRecord: Codable, Identifiable, Sendable {
    let recordId: String
    let typeId: Int?
    let activityType: String?
    let label: String
    let value: Double?
    let unit: String?
    let activityId: String?
    let activityName: String?
    let achievedAt: String?
    let status: String?
    let rawJson: String?
    let syncedAt: String?

    var id: String { recordId }
}

struct RacePredictions: Codable, Sendable {
    let date: String?
    let time5k: Int?
    let time10k: Int?
    let timeHalfMarathon: Int?
    let timeMarathon: Int?
}

struct ArchiveSummary: Codable, Sendable {
    let totalDays: Int?
    let firstDate: String?
    let lastDate: String?
    let totalSteps: Double?
    let totalDistanceM: Double?
    let totalCaloriesActive: Double?
    let totalCaloriesTotal: Double?
    let totalSleepSec: Double?
    let sleepNights: Int?
    let totalNaps: Int?
    let totalNapSec: Double?
    let napDays: Int?
    let readinessDays: Int?
    let vo2Days: Int?
    let hrvDays: Int?
    let totalActivities: Int?
    let firstActivity: String?
    let lastActivity: String?
    let totalActivityDistanceM: Double?
    let totalActivityDurationSec: Double?
    let totalActivityCalories: Double?
    let totalWeighIns: Int?
    let totalPersonalRecords: Int?
    let lastFullSync: String?
}

struct InsightsResponse: Codable, Sendable {
    let archive: ArchiveSummary
    let bodyComposition: [BodyComposition]
    let personalRecords: [PersonalRecord]
    let racePredictions: RacePredictions?
}

struct IntervalAverages: Codable, Identifiable, Sendable {
    let days: Int
    let label: String
    let windowStart: String?
    let windowEnd: String?
    let daysRecorded: Int?
    let firstDate: String?
    let lastDate: String?
    let nights: Int?
    let avgSleepDurationSec: Double?
    let avgSleepScore: Double?
    let avgDeepSec: Double?
    let avgLightSec: Double?
    let avgRemSec: Double?
    let avgAwakeSec: Double?
    let avgSleepNeedMin: Double?
    let avgSleepAvgHr: Double?
    let avgSleepAvgHrv: Double?
    let avgSleepAvgRespiration: Double?
    let avgSleepBbChange: Double?
    let napDays: Int?
    let avgNapDurationSec: Double?
    let avgNapCount: Double?
    let totalNaps: Int?
    let totalNapSec: Int?
    /// Days in the interval with overnight sleep or naps.
    let totalSleepDays: Int?
    /// Average total sleep per sleep day: overnight sleep + naps (seconds).
    let avgTotalSleepSec: Double?
    /// Average overnight component of total sleep per sleep day (seconds).
    let avgTotalNightSleepSec: Double?
    /// Average nap component of total sleep per sleep day (seconds).
    let avgTotalNapSec: Double?
    /// Accumulated overnight sleep across recorded nights (seconds).
    let totalNightSleepSec: Int?
    /// Accumulated sleep including daytime naps (seconds).
    let totalSleepSec: Int?
    /// Accumulated Garmin daytime sleep need across the window (seconds).
    let totalSleepNeedSec: Int?
    let avgHrvLastNight: Double?
    let avgHrvWeekly: Double?
    let avgRestingHr: Double?
    let avgStress: Double?
    let avgBodyBattery: Double?
    let avgBodyBatteryHigh: Double?
    let avgBodyBatteryLow: Double?
    let avgSteps: Double?
    let avgCaloriesActive: Double?
    let avgTrainingReadiness: Double?
    let avgRespiration: Double?
    let avgVo2Max: Double?

    var id: Int { days }
}

struct AveragesResponse: Codable, Sendable {
    let endDate: String?
    let intervals: [IntervalAverages]
}

// MARK: - Personal baselines (outlier detection)

struct MetricBaseline: Codable, Sendable {
    let value: Double?
    let date: String?
    let label: String?
    let unit: String?
    let kind: String?
    let digits: Int?
    let direction: String?
    let status: String?
    let isOutlier: Bool?
    let side: String?
    let median: Double?
    let usualLow: Double?
    let usualHigh: Double?
    let percentile: Double?
    let robustZ: Double?
    let sampleCount: Int?
    let windowStart: String?
    let windowEnd: String?
}

struct BaselinesResponse: Codable, Sendable {
    let asOf: String?
    let windowDays: Int?
    let minSamples: Int?
    let zThreshold: Double?
    let percentileLow: Double?
    let percentileHigh: Double?
    let metrics: [String: MetricBaseline]?
}

// MARK: - Activity analysis

struct ActivityAnalysisRequest: Encodable, Sendable {
    let categoryKey: String
}

struct ActivityAnalysisContent: Codable, Sendable {
    let summary: String?
    let observations: [String]?
    let recommendations: [String]?
}

struct ActivityAnalysisResponse: Codable, Sendable {
    let categoryKey: String?
    let categoryLabel: String?
    let sessionCount: Int?
    let analysis: ActivityAnalysisContent?
    let provider: String?
    let model: String?
}

// MARK: - Activity detail (route map, splits, HR zones, weather) & best efforts

struct ActivitySplit: Codable, Identifiable, Sendable {
    let index: Int
    let distanceM: Double?
    let durationSec: Double?
    let movingDurationSec: Double?
    let paceSecPerKm: Double?
    let speedMps: Double?
    let avgHr: Int?
    let maxHr: Int?
    let elevationGainM: Double?
    let elevationLossM: Double?
    let calories: Double?
    let avgTempC: Double?
    let cadence: Double?
    let powerW: Double?

    var id: Int { index }
}

struct ActivityHRZone: Codable, Identifiable, Sendable {
    let zone: Int
    let label: String?
    let lowBpm: Int?
    let highBpm: Int?
    let seconds: Double?
    let percent: Double?

    var id: Int { zone }
}

struct ActivityWeather: Codable, Sendable {
    let temperatureC: Double?
    let apparentTemperatureC: Double?
    let humidityPct: Double?
    let windSpeedKmh: Double?
    let precipitationMm: Double?
    let weatherCode: Int?
    let condition: String?
    let pm25: Double?
    let pm10: Double?
    let usAqi: Double?
    let europeanAqi: Double?
    let pollenIndex: Double?
    let heatPenaltyPct: Double?
    let adjustedPaceSecPerKm: Double?
    let fetchedAt: String?
}

struct ActivityDetailResponse: Codable, Sendable {
    let activity: ActivityRecord
    let splits: [ActivitySplit]
    let hrZones: [ActivityHRZone]
    let track: [[Double]]
    let weather: ActivityWeather?
    let detailsSyncedAt: String?
    let weatherSyncedAt: String?
    let hasDetails: Bool?
    let hasTrack: Bool?
}

struct ActivityDetailsSyncResponse: Codable, Sendable {
    let synced: Int?
    let skipped: Int?
    let failed: [String]?
    let total: Int?
    let syncedAt: String?
}

struct BestEffortEntry: Codable, Sendable {
    let timeSec: Double?
    let paceSecPerKm: Double?
    let activityId: String?
    let activityName: String?
    let activityType: String?
    let date: String?
}

struct BestEffortTarget: Codable, Identifiable, Sendable {
    let key: String
    let label: String
    let distanceM: Double?
    let allTime: BestEffortEntry?
    let recent: BestEffortEntry?

    var id: String { key }
}

struct BestEffortsResponse: Codable, Sendable {
    let generatedAt: String?
    let targets: [BestEffortTarget]
    let source: String?
    let recentDays: Int?
    let runningActivities: Int?
    let activitiesWithSplits: Int?
}

// MARK: - Environment context (Open-Meteo weather, air quality, pollen)

struct EnvironmentLocation: Codable, Sendable {
    let latitude: Double?
    let longitude: Double?
    let name: String?
    let source: String?
    let timezone: String?
    let resolvedAt: String?
}

struct EnvironmentLocationResult: Codable, Identifiable, Sendable {
    let name: String
    let admin1: String?
    let country: String?
    let latitude: Double
    let longitude: Double
    let timezone: String?
    let label: String?

    var id: String { "\(latitude),\(longitude)" }
}

struct EnvironmentLocationSearchResponse: Codable, Sendable {
    let query: String?
    let results: [EnvironmentLocationResult]
}

struct EnvironmentLocationResponse: Codable, Sendable {
    let location: EnvironmentLocation?
}

struct EnvironmentLocationRequest: Encodable, Sendable {
    let city: String?
    let latitude: Double?
    let longitude: Double?
    let name: String?
}

struct EnvironmentDay: Codable, Identifiable, Sendable {
    let date: String
    let tempMeanC: Double?
    let tempMaxC: Double?
    let tempMinC: Double?
    let apparentTempMeanC: Double?
    let humidityMean: Double?
    let precipMm: Double?
    let windMaxKmh: Double?
    let weatherCode: Int?
    let pm25: Double?
    let pm10: Double?
    let europeanAqi: Double?
    let usAqi: Double?
    let pollenIndex: Double?
    let pollen: [String: Double]?
    // Joined from daily vitals for the same day
    let stressAvg: Int?
    let restingHr: Int?
    let sleepScore: Int?
    let hrvLastNightAvg: Double?
    let trainingReadiness: Int?
    let steps: Int?

    var id: String { date }
}

struct EnvironmentCorrelation: Codable, Identifiable, Sendable {
    let id: String
    let title: String
    let envKey: String?
    let envLabel: String?
    let healthKey: String?
    let healthLabel: String?
    let r: Double?
    let n: Int?
    let strength: String?
    let highAvg: Double?
    let lowAvg: Double?
    let highEnvAvg: Double?
    let lowEnvAvg: Double?
    let text: String?
}

struct ActivityWeatherContext: Codable, Identifiable, Sendable {
    let activityId: String
    let name: String?
    let date: String?
    let activityType: String?
    let categoryKey: String?
    let distanceM: Double?
    let durationSec: Double?
    let avgPaceSecPerKm: Double?
    let weather: ActivityWeather?

    var id: String { activityId }
}

struct EnvironmentCoverage: Codable, Sendable {
    let daysCount: Int?
    let firstDate: String?
    let lastDate: String?
    let fetchedAt: String?
}

struct EnvironmentResponse: Codable, Sendable {
    let location: EnvironmentLocation?
    let latest: EnvironmentDay?
    let days: [EnvironmentDay]?
    let correlations: [EnvironmentCorrelation]?
    let pollenAvailable: Bool?
    let pollenNote: String?
    let activityWeather: [ActivityWeatherContext]?
    let coverage: EnvironmentCoverage?
}

struct EnvironmentSyncResponse: Codable, Sendable {
    let daysSynced: Int?
    let firstDate: String?
    let lastDate: String?
    let activitiesUpdated: Int?
    let location: EnvironmentLocation?
    let pollenAvailable: Bool?
    let warnings: [String]?
    let syncedAt: String?
}

/// Canonical activity categories shared with the backend (`activity_analysis.py`).
enum ActivityCategory {
    static func key(for raw: String?) -> String {
        let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.isEmpty { return "other" }
        if text.contains("run") { return "running" }
        if text.contains("tennis") { return "tennis" }
        if text.contains("paddel") || text.contains("padel") { return "padel" }
        if text.contains("strength") || text.contains("weight") || text.contains("train") { return "strength" }
        if text.contains("swim") { return "swimming" }
        if text.contains("walk") || text.contains("hik") { return "walking" }
        if text.contains("cycl") || text.contains("bik") { return "cycling" }
        if text.contains("row") { return "rowing" }
        if text.contains("yoga") { return "yoga" }
        let mapped = String(text.map { ch in (ch.isLetter || ch.isNumber) ? ch : "_" })
        let cleaned = mapped.split(separator: "_").joined(separator: "_")
        return cleaned.isEmpty ? "other" : cleaned
    }

    static func label(for key: String) -> String {
        switch key {
        case "all": return "All"
        case "running": return "Running"
        case "tennis": return "Tennis"
        case "padel": return "Padel"
        case "strength": return "Strength"
        case "swimming": return "Swimming"
        case "walking": return "Walking"
        case "cycling": return "Cycling"
        case "rowing": return "Rowing"
        case "yoga": return "Yoga"
        case "other": return "Other"
        default: return key.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

// MARK: - Contextual AI analysis

struct DataWindowInfo: Codable, Equatable, Sendable {
    let startDate: String?
    let endDate: String?
    let daysRecorded: Int?
    let requestedDays: Int?
    let label: String?
    let matchedFromMessage: Bool?
}

struct InsightAnalysisRequest: Encodable, Sendable {
    let scope: String
    let focus: String
    let days: Int
    let activityId: String?
    let date: String?
}

struct InsightAnalysisResponse: Codable, Sendable {
    let scope: String?
    let focus: String?
    let title: String?
    let dataWindow: DataWindowInfo?
    let analysis: ActivityAnalysisContent?
    let provider: String?
    let model: String?
}

/// One "Analyze with AI" request: scope = trend | averages | current | history | activity.
struct AnalysisTarget: Identifiable, Equatable {
    let id = UUID()
    let scope: String
    let focus: String
    let days: Int
    let activityId: String?
    /// For `current` scope: anchor the 14-day context to this recorded day.
    let date: String?
    let title: String
    let subtitle: String?

    init(
        scope: String,
        focus: String,
        days: Int,
        activityId: String? = nil,
        date: String? = nil,
        title: String,
        subtitle: String? = nil
    ) {
        self.scope = scope
        self.focus = focus
        self.days = days
        self.activityId = activityId
        self.date = date
        self.title = title
        self.subtitle = subtitle
    }

    var cacheKey: String {
        "\(scope)|\(focus)|\(days)|\(activityId ?? "")|\(date ?? "")"
    }
}

struct Evaluation: Codable, Identifiable, Sendable {
    let id: Int?
    let createdAt: String?
    let rangeDays: Int?
    let provider: String?
    let model: String?
    let readinessLabel: String?
    let summary: String?
    let observations: [String]?
    let recommendations: [String]?
    let observationsJson: String?
    let recommendationsJson: String?
    let rawResponse: String?

    /// Observations as an array, falling back to the raw JSON column if needed.
    var observationList: [String] {
        if let observations, !observations.isEmpty { return observations }
        return Format.jsonStringArray(observationsJson)
    }

    /// Recommendations as an array, falling back to the raw JSON column if needed.
    var recommendationList: [String] {
        if let recommendations, !recommendations.isEmpty { return recommendations }
        return Format.jsonStringArray(recommendationsJson)
    }
}

struct Note: Codable, Identifiable, Sendable {
    let id: Int
    let createdAt: String
    let date: String
    let source: String?
    let mood: Int?
    let energy: Int?
    let text: String
}

struct TodayResponse: Codable, Sendable {
    var date: String?
    var vitals: DailyVitals?
    var notes: [Note]
    var evaluation: Evaluation?

    enum CodingKeys: String, CodingKey {
        case date, vitals, notes, evaluation
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        date = try container.decodeIfPresent(String.self, forKey: .date)
        vitals = try container.decodeIfPresent(DailyVitals.self, forKey: .vitals)
        notes = try container.decodeIfPresent([Note].self, forKey: .notes) ?? []
        evaluation = try container.decodeIfPresent(Evaluation.self, forKey: .evaluation)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(date, forKey: .date)
        try container.encodeIfPresent(vitals, forKey: .vitals)
        try container.encode(notes, forKey: .notes)
        try container.encodeIfPresent(evaluation, forKey: .evaluation)
    }
}

struct SyncResponse: Codable, Sendable {
    let syncedDays: Int
    let syncedActivities: Int
    let syncedAt: String
    let syncedWeighIns: Int?
    let syncedPersonalRecords: Int?
    let syncedActivityDetails: Int?
    let syncedEnvironmentDays: Int?
    let syncedNaps: Int?
    let syncedNapDays: Int?
    let full: Bool?
    let historyStart: String?
    let historyEnd: String?
    let totalDays: Int?
    let totalActivities: Int?
}

struct EvaluateRequest: Encodable, Sendable {
    let days: Int
}

struct NoteRequest: Encodable, Sendable {
    let text: String
    let mood: Int?
    let energy: Int?
    let source: String
}

struct GarminStatusResponse: Codable, Sendable {
    let hasTokens: Bool
    let email: String?
    let pendingLogin: Bool?
}

struct GarminLoginRequest: Encodable, Sendable {
    let email: String
    let password: String
}

struct GarminMfaRequest: Encodable, Sendable {
    let loginId: String
    let code: String
}

struct GarminLoginResponse: Codable, Sendable {
    /// "ok" or "mfa_required"
    let status: String
    let loginId: String?
    let message: String?
}

// MARK: - OpenCode Go chat

struct ChatUsageMeter: Codable, Sendable {
    let status: String?
    let percent: Int?
    let resetsAt: String?
}

struct ChatUsageLimits: Codable, Sendable {
    let rolling: ChatUsageMeter?
    let weekly: ChatUsageMeter?
    let monthly: ChatUsageMeter?
}

struct ChatStatusResponse: Codable, Sendable {
    let configured: Bool
    let provider: String?
    let model: String?
    let source: String?
    let keyHint: String?
    let usage: ChatUsageLimits?
    let defaultModel: String?
}

struct ChatModelInfo: Codable, Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let family: String?
    let context: Int?
    let description: String?
    let zdr: Bool?
}

struct ChatModelsResponse: Codable, Sendable {
    let models: [ChatModelInfo]
    let fallback: Bool?
    let defaultModel: String?
}

struct ChatConfigRequest: Encodable, Sendable {
    let apiKey: String?
    let model: String?
}

struct ChatRequestMessage: Codable, Sendable {
    let role: String
    let content: String
}

struct ChatRequest: Encodable, Sendable {
    let messages: [ChatRequestMessage]
    let days: Int
    let sessionId: String
}

struct ChatCompletionUsage: Codable, Sendable {
    let promptTokens: Int?
    let completionTokens: Int?
    let totalTokens: Int?
    let cost: Double?
    let allowance: Double?
    let listCost: Double?
    let billingSource: String?
}

/// One SSE event from `/api/chat/stream`: delta | done | error.
struct ChatStreamEvent: Codable, Sendable {
    let type: String
    let text: String?
    let reply: String?
    let model: String?
    let provider: String?
    let sessionId: String?
    let usage: ChatCompletionUsage?
    let message: String?
    let status: Int?
    let window: DataWindowInfo?
}

enum ChatRole: String, Sendable {
    case user
    case assistant
}

struct ChatMessage: Identifiable, Equatable, Sendable {
    let id: UUID
    let role: ChatRole
    var text: String
    let createdAt: Date
    var dataWindow: DataWindowInfo?

    init(
        id: UUID = UUID(),
        role: ChatRole,
        text: String,
        createdAt: Date = Date(),
        dataWindow: DataWindowInfo? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
        self.dataWindow = dataWindow
    }
}

// MARK: - Display formatting

enum Format {
    private static func dayParts(_ day: String) -> (Int, Int, Int)? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return (parts[0], parts[1], parts[2])
    }

    /// Parse a `YYYY-MM-DD` calendar day in the current time zone.
    static func parseDay(_ day: String) -> Date? {
        guard let (year, month, d) = dayParts(day) else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = d
        return Calendar.current.date(from: components)
    }

    /// Parse a UTC ISO-8601 timestamp (with or without fractional seconds).
    static func parseISO(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: string) { return date }
        // Last resort for naive local timestamps such as "2026-12-21T07:10:00"
        let fallback = DateFormatter()
        fallback.locale = Locale(identifier: "en_US_POSIX")
        fallback.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return fallback.date(from: string)
    }

    static func intText(_ value: Int?) -> String {
        guard let value else { return "—" }
        return value.formatted(.number.grouping(.automatic))
    }

    static func doubleText(_ value: Double?, digits: Int = 0) -> String {
        guard let value, value.isFinite else { return "—" }
        return value.formatted(.number.precision(.fractionLength(digits)))
    }

    static func hoursMinutes(fromSeconds seconds: Int?) -> String {
        guard let seconds, seconds > 0 else { return "—" }
        let totalMinutes = Int((Double(seconds) / 60.0).rounded())
        return String(format: "%dh %02dm", totalMinutes / 60, totalMinutes % 60)
    }

    static func duration(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "—" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    static func pace(_ secondsPerKm: Double?) -> String? {
        guard let secondsPerKm, secondsPerKm > 0 else { return nil }
        let total = Int(secondsPerKm.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func raceTime(_ seconds: Int?) -> String {
        guard let seconds, seconds > 0 else { return "—" }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%d:%02d", minutes, secs)
    }

    static func raceTime(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "—" }
        return raceTime(Int(seconds.rounded()))
    }

    static func personalRecordValue(_ record: PersonalRecord) -> String {
        guard let value = record.value else { return "—" }
        switch record.unit {
        case "seconds":
            return raceTime(value)
        case "meters":
            if value >= 1000 { return String(format: "%.2f km", value / 1000.0) }
            return String(format: "%.0f m", value)
        case "steps":
            return "\(Int(value.rounded()).formatted(.number.grouping(.automatic))) steps"
        case "days":
            let days = Int(value.rounded())
            return "\(days) day\(days == 1 ? "" : "s")"
        case "watts":
            return "\(Int(value.rounded())) W"
        default:
            return doubleText(value, digits: abs(value.rounded() - value) > 0.05 ? 1 : 0)
        }
    }

    /// Turn Garmin enum-style strings ("FAIR", "GOOD_RECOVERY") into readable text.
    static func displayCode(_ raw: String?) -> String {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "—" }
        var parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "_").map { String($0).lowercased() }
        if parts.count > 1, let last = parts.last, Int(last) != nil { parts.removeLast() }
        guard !parts.isEmpty else { return "—" }
        let text = parts.joined(separator: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func compactDuration(seconds: Int?) -> String {
        guard let seconds else { return "—" }
        if seconds <= 0 { return "0m" }
        if seconds < 60 { return "\(seconds)s" }
        let totalMinutes = seconds / 60
        if totalMinutes < 60 { return "\(totalMinutes)m" }
        return "\(totalMinutes / 60)h \(totalMinutes % 60)m"
    }

    static func hoursMinutes(fromSeconds seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "—" }
        return hoursMinutes(fromSeconds: Int(seconds.rounded()))
    }

    static func shortDate(day: String) -> String {
        guard let date = parseDay(day) else { return day }
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter.string(from: date)
    }

    static func dayTitle(day: String) -> String {
        guard let date = parseDay(day) else { return day }
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return formatter.string(from: date)
    }

    static func dateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMdjmm")
        return formatter.string(from: date)
    }

    static func timestamp(_ iso: String?) -> String {
        guard let date = parseISO(iso) else { return "—" }
        return dateTime(date)
    }

    static func timeOfDay(fromISO string: String?) -> String? {
        guard let date = parseISO(string) else { return nil }
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        return formatter.string(from: date)
    }

    static func relative(from iso: String?) -> String {
        guard let date = parseISO(iso) else { return "—" }
        let diff = Date().timeIntervalSince(date)
        if diff < 0 { return dateTime(date) }
        if diff < 60 { return "just now" }
        if diff < 3600 { return "\(Int(diff / 60))m ago" }
        if diff < 86400 { return "\(Int(diff / 3600))h ago" }
        return dateTime(date)
    }

    static func jsonStringArray(_ raw: String?) -> [String] {
        guard let raw, let data = raw.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return []
        }
        return parsed.compactMap { $0 as? String }
    }
}
