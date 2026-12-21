import Foundation
@testable import thinkur

@MainActor
final class MockAnalyticsRecording: AnalyticsRecording {
    var recordedEntries: [(rawText: String, processedText: String, duration: Double, appBundleID: String, appName: String, correctionCount: Int)] = []
    var transcriptionsToReturn: [TranscriptionRecord] = []
    var dailySummariesToReturn: [DailySummary]?
    var activeDateStringsToReturn: Set<String> = []
    var totalTimeSavedToReturn: TimeInterval = 0
    var totalWordsToReturn: Int = 0
    var totalSessionsToReturn: Int = 0
    var dailyAnalyticsToReturn: [DailyAnalytics] = []
    var topAppsToReturn: [AppUsageRecord] = []

    // Query spies for verifying lazy/incremental loading
    var fetchTotalsCalls = 0
    var fetchDailySummariesSinceArgs: [Int] = []
    var fetchTranscriptionsSinceCalls = 0
    var fetchTranscriptionsRangeArgs: [(start: Date, end: Date, limit: Int)] = []

    var fetchTotalsHook: (() async -> Void)?
    var fetchTranscriptionsRangeHook: ((Date, Date, Int) async -> [TranscriptionRecord]?)?

    private static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    func record(rawText: String, processedText: String, duration: Double, appBundleID: String, appName: String, correctionCount: Int) {
        recordedEntries.append((rawText, processedText, duration, appBundleID, appName, correctionCount))
    }

    func fetchTranscriptions(since days: Int, limit: Int) async -> [TranscriptionRecord] {
        fetchTranscriptionsSinceCalls += 1
        return Array(transcriptionsToReturn.prefix(limit))
    }

    func fetchTranscriptions(from startDate: Date, to endDate: Date, limit: Int) async -> [TranscriptionRecord] {
        fetchTranscriptionsRangeArgs.append((startDate, endDate, limit))
        if let hook = fetchTranscriptionsRangeHook,
           let custom = await hook(startDate, endDate, limit) {
            return custom
        }
        return transcriptionsToReturn
            .filter { $0.timestamp >= startDate && $0.timestamp < endDate }
            .sorted { $0.timestamp > $1.timestamp }
            .prefix(limit)
            .map { $0 }
    }

    func fetchDailySummaries(since days: Int) async -> [DailySummary] {
        fetchDailySummariesSinceArgs.append(days)
        if let explicit = dailySummariesToReturn {
            return explicit
        }
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: transcriptionsToReturn) { record in
            Self.dayKeyFormatter.string(from: calendar.startOfDay(for: record.timestamp))
        }
        return grouped.keys.sorted(by: >).map { key in
            let records = grouped[key] ?? []
            return DailySummary(
                dateString: key,
                transcriptionCount: records.count,
                totalWords: records.reduce(0) { $0 + $1.wordCount }
            )
        }
    }

    func fetchActiveDateStrings(since days: Int) async -> Set<String> {
        activeDateStringsToReturn
    }

    func fetchTotals() async -> AnalyticsTotals {
        fetchTotalsCalls += 1
        if let hook = fetchTotalsHook {
            await hook()
        }
        return AnalyticsTotals(
            totalTimeSaved: totalTimeSavedToReturn,
            totalWords: totalWordsToReturn,
            totalSessions: totalSessionsToReturn
        )
    }

    func fetchTotalTimeSaved() async -> TimeInterval {
        totalTimeSavedToReturn
    }

    func fetchTotalWords() async -> Int {
        totalWordsToReturn
    }

    func fetchTotalSessions() async -> Int {
        totalSessionsToReturn
    }

    func fetchDailyAnalytics(for period: InsightsPeriod) async -> [DailyAnalytics] {
        dailyAnalyticsToReturn
    }

    func fetchTopApps(limit: Int) async -> [AppUsageRecord] {
        topAppsToReturn
    }

    func resetSpyCounters() {
        fetchTotalsCalls = 0
        fetchDailySummariesSinceArgs.removeAll()
        fetchTranscriptionsSinceCalls = 0
        fetchTranscriptionsRangeArgs.removeAll()
    }
}
