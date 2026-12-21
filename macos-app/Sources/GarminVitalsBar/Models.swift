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
    let title: String
    let subtitle: String?

    init(
        scope: String,
        focus: String,
        days: Int,
        activityId: String? = nil,
        title: String,
        subtitle: String? = nil
    ) {
        self.scope = scope
        self.focus = focus
        self.days = days
        self.activityId = activityId
        self.title = title
        self.subtitle = subtitle
    }

    var cacheKey: String {
        "\(scope)|\(focus)|\(days)|\(activityId ?? "")"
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
