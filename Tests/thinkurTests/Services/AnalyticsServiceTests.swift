import Testing
import Foundation
import SwiftData
@testable import thinkur

@Suite("AnalyticsService", .serialized)
struct AnalyticsServiceTests {
    @MainActor
    private func makeService() -> AnalyticsService {
        let schema = Schema([TranscriptionRecord.self, AppUsageRecord.self, DailyAnalytics.self])
        let container = SwiftDataContainerFactory.createInMemory(schema: schema)
        return AnalyticsService(container: container)
    }

    @Test @MainActor func recordCreatesRecords() async {
        let service = makeService()
        service.record(
            rawText: "hello world",
            processedText: "Hello world.",
            duration: 2.0,
            appBundleID: "com.test.app",
            appName: "TestApp",
            correctionCount: 0
        )
        let words = await service.fetchTotalWords()
        #expect(words == 2)

        let sessions = await service.fetchTotalSessions()
        #expect(sessions == 1)
    }

    @Test @MainActor func fetchTotalTimeSavedUsesWordBasedFormula() async {
        let service = makeService()
        // "one two three four five" = 5 words, 10s duration
        service.record(
            rawText: "one two three four five",
            processedText: "one two three four five",
            duration: 10.0,
            appBundleID: "com.test",
            appName: "Test",
            correctionCount: 0
        )
        let timeSaved = await service.fetchTotalTimeSaved()
        // Expected: same as ProductivityCalculator.actualSummary(words: 5, durationSeconds: 10.0)
        let expected = ProductivityCalculator.actualSummary(words: 5, durationSeconds: 10.0)
        #expect(timeSaved == expected.displayTimeSavedSeconds)
    }

    @Test @MainActor func fetchTotalTimeSavedClampsNegative() async {
        let service = makeService()
        // 1 word, 600s — should clamp to 0
        service.record(
            rawText: "hello",
            processedText: "hello",
            duration: 600.0,
            appBundleID: "com.test",
            appName: "Test",
            correctionCount: 0
        )
        let timeSaved = await service.fetchTotalTimeSaved()
        #expect(timeSaved == 0)
    }

    @Test @MainActor func fetchTopAppsSortsByWordCount() async {
        let service = makeService()
        service.record(
            rawText: "a", processedText: "a", duration: 1.0,
            appBundleID: "com.app1", appName: "App1",
            correctionCount: 0
        )
        service.record(
            rawText: "one two three four five",
            processedText: "one two three four five",
            duration: 1.0,
            appBundleID: "com.app2", appName: "App2",
            correctionCount: 0
        )
        let topApps = await service.fetchTopApps(limit: 5)
        #expect(topApps.count == 2)
        #expect(topApps.first?.bundleID == "com.app2")
    }

    @Test @MainActor func clearAllHistoryDeletesEverything() async throws {
        let service = makeService()
        service.record(
            rawText: "test", processedText: "test", duration: 1.0,
            appBundleID: "com.test", appName: "Test",
            correctionCount: 0
        )
        try await service.clearAllHistory()
        let words = await service.fetchTotalWords()
        #expect(words == 0)
        let sessions = await service.fetchTotalSessions()
        #expect(sessions == 0)
    }

    @Test @MainActor func multipleRecordsAccumulate() async {
        let service = makeService()
        service.record(
            rawText: "hello", processedText: "hello", duration: 1.0,
            appBundleID: "com.test", appName: "Test",
            correctionCount: 0
        )
        service.record(
            rawText: "world", processedText: "world", duration: 2.0,
            appBundleID: "com.test", appName: "Test",
            correctionCount: 0
        )
        let sessions = await service.fetchTotalSessions()
        #expect(sessions == 2)
        let words = await service.fetchTotalWords()
        #expect(words == 2)
    }

    @Test @MainActor func fetchTotalsIncludesMoreThan365Days() async throws {
        let schema = Schema([TranscriptionRecord.self, AppUsageRecord.self, DailyAnalytics.self])
        let container = SwiftDataContainerFactory.createInMemory(schema: schema)
        let context = container.mainContext
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let baseDate = calendar.startOfDay(for: .now)

        let dayCount = 400
        for offset in 0..<dayCount {
            let date = calendar.date(byAdding: .day, value: -offset, to: baseDate)!
            let daily = DailyAnalytics(dateString: formatter.string(from: date))
            daily.transcriptionCount = 2
            daily.totalWords = 10
            daily.totalDuration = 3.0
            context.insert(daily)
        }
        try context.save()

        let service = AnalyticsService(container: container)
        let totals = await service.fetchTotals()
        let expected = ProductivityCalculator.actualSummary(
            words: dayCount * 10,
            durationSeconds: Double(dayCount) * 3.0
        )

        #expect(totals.totalWords == dayCount * 10)
        #expect(totals.totalSessions == dayCount * 2)
        #expect(totals.totalTimeSaved == expected.displayTimeSavedSeconds)
        #expect(await service.fetchTotalWords() == dayCount * 10)
        #expect(await service.fetchTotalSessions() == dayCount * 2)
        #expect(await service.fetchTotalTimeSaved() == expected.displayTimeSavedSeconds)
    }

    @Test @MainActor func fetchDailySummariesAndDateRangeQuery() async throws {
        let schema = Schema([TranscriptionRecord.self, AppUsageRecord.self, DailyAnalytics.self])
        let container = SwiftDataContainerFactory.createInMemory(schema: schema)
        let context = container.mainContext
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"

        let today = calendar.startOfDay(for: .now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let fiveDaysAgo = calendar.date(byAdding: .day, value: -5, to: today)!

        context.insert(TranscriptionRecord(
            rawText: "today", processedText: "today", duration: 1,
            timestamp: today.addingTimeInterval(60), appBundleID: "com.test", appName: "Test"
        ))
        context.insert(TranscriptionRecord(
            rawText: "yesterday", processedText: "yesterday", duration: 1,
            timestamp: yesterday.addingTimeInterval(60), appBundleID: "com.test", appName: "Test"
        ))
        context.insert(TranscriptionRecord(
            rawText: "old", processedText: "old", duration: 1,
            timestamp: fiveDaysAgo.addingTimeInterval(60), appBundleID: "com.test", appName: "Test"
        ))

        let todayDaily = DailyAnalytics(dateString: formatter.string(from: today))
        todayDaily.transcriptionCount = 1
        todayDaily.totalWords = 1
        let yesterdayDaily = DailyAnalytics(dateString: formatter.string(from: yesterday))
        yesterdayDaily.transcriptionCount = 1
        yesterdayDaily.totalWords = 1
        context.insert(todayDaily)
        context.insert(yesterdayDaily)
        try context.save()

        let service = AnalyticsService(container: container)
        let summaries = await service.fetchDailySummaries(since: 30)
        #expect(summaries.count == 2)
        #expect(summaries.first?.dateString == formatter.string(from: today))

        let onlyYesterday = await service.fetchTranscriptions(from: yesterday, to: today, limit: 100)
        #expect(onlyYesterday.count == 1)
        #expect(onlyYesterday.first?.rawText == "yesterday")
    }
}
