import Foundation

struct AnalyticsTotals: Equatable, Sendable {
    let totalTimeSaved: TimeInterval
    let totalWords: Int
    let totalSessions: Int

    static let zero = AnalyticsTotals(totalTimeSaved: 0, totalWords: 0, totalSessions: 0)
}

struct DailySummary: Identifiable, Equatable, Sendable {
    let dateString: String // "yyyy-MM-dd"
    let transcriptionCount: Int
    let totalWords: Int

    var id: String { dateString }
}

@MainActor
protocol AnalyticsRecording {
    func record(rawText: String, processedText: String, duration: Double, appBundleID: String, appName: String, correctionCount: Int)
    func fetchTranscriptions(since days: Int, limit: Int) async -> [TranscriptionRecord]
    func fetchTranscriptions(from startDate: Date, to endDate: Date, limit: Int) async -> [TranscriptionRecord]
    func fetchDailySummaries(since days: Int) async -> [DailySummary]
    func fetchActiveDateStrings(since days: Int) async -> Set<String>
    func fetchTotals() async -> AnalyticsTotals
    func fetchTotalTimeSaved() async -> TimeInterval
    func fetchTotalWords() async -> Int
    func fetchTotalSessions() async -> Int
    func fetchDailyAnalytics(for period: InsightsPeriod) async -> [DailyAnalytics]
    func fetchTopApps(limit: Int) async -> [AppUsageRecord]
}

extension AnalyticsRecording {
    func fetchTranscriptions(since days: Int) async -> [TranscriptionRecord] {
        await fetchTranscriptions(since: days, limit: 200)
    }

    func fetchTranscriptions(from startDate: Date, to endDate: Date, limit: Int) async -> [TranscriptionRecord] {
        let records = await fetchTranscriptions(since: 30, limit: limit)
        return records.filter { $0.timestamp >= startDate && $0.timestamp < endDate }
    }

    func fetchDailySummaries(since days: Int) async -> [DailySummary] {
        []
    }

    func fetchTotals() async -> AnalyticsTotals {
        let timeSaved = await fetchTotalTimeSaved()
        let words = await fetchTotalWords()
        let sessions = await fetchTotalSessions()
        return AnalyticsTotals(totalTimeSaved: timeSaved, totalWords: words, totalSessions: sessions)
    }

    func fetchTopApps() async -> [AppUsageRecord] {
        await fetchTopApps(limit: 5)
    }
}
