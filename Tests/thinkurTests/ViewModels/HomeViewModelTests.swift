import Testing
import Foundation
@testable import thinkur

@Suite("HomeViewModel")
struct HomeViewModelTests {

    // MARK: - Helpers

    @MainActor
    private func makeViewModel(records: [TranscriptionRecord] = [], activeDates: Set<String> = []) -> (MockAnalyticsRecording, HomeViewModel) {
        let mock = MockAnalyticsRecording()
        mock.transcriptionsToReturn = records
        mock.activeDateStringsToReturn = activeDates
        let vm = HomeViewModel(analyticsService: mock, sharedState: SharedAppState())
        return (mock, vm)
    }

    private func makeRecord(text: String, daysAgo: Int, appName: String = "Notes") -> TranscriptionRecord {
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now)!
        return TranscriptionRecord(
            rawText: text,
            processedText: text,
            duration: 2.0,
            timestamp: date,
            appBundleID: "com.apple.Notes",
            appName: appName
        )
    }

    // MARK: - Loading

    @Test @MainActor func loadDataPopulatesGroupsLazily() async {
        let (mock, vm) = makeViewModel(records: [
            makeRecord(text: "hello", daysAgo: 0),
            makeRecord(text: "world", daysAgo: 0),
            makeRecord(text: "yesterday", daysAgo: 1),
        ])

        await vm.loadData()

        #expect(vm.groupedTranscriptions.count == 2)
        // Never performs an eager 30-day / 5000-row scan.
        #expect(mock.fetchTranscriptionsSinceCalls == 0)
        #expect(mock.fetchTranscriptionsRangeArgs.count == 1)

        // Today starts expanded and loaded.
        let todayGroup = vm.groupedTranscriptions.first { $0.title == "Today" }
        #expect(todayGroup?.totalCount == 2)
        #expect(todayGroup?.isLoaded == true)
        #expect(todayGroup?.records.count == 2)

        // Yesterday starts collapsed with count from DailySummary and no rows loaded yet.
        let yesterdayGroup = vm.groupedTranscriptions.first { $0.title == "Yesterday" }
        #expect(yesterdayGroup?.totalCount == 1)
        #expect(yesterdayGroup?.isLoaded == false)
        #expect(yesterdayGroup?.records.isEmpty == true)

        // Expanding yesterday fetches only yesterday's rows.
        await vm.loadRecords(for: yesterdayGroup!.id)
        #expect(mock.fetchTranscriptionsRangeArgs.count == 2)
        let loadedYesterday = vm.groupedTranscriptions.first { $0.title == "Yesterday" }
        #expect(loadedYesterday?.isLoaded == true)
        #expect(loadedYesterday?.records.count == 1)
        #expect(loadedYesterday?.records.first?.rawText == "yesterday")
    }

    @Test @MainActor func loadDataIfNeededSkipsRedundantReload() async {
        let sharedState = SharedAppState()
        let mock = MockAnalyticsRecording()
        mock.transcriptionsToReturn = [makeRecord(text: "today", daysAgo: 0)]
        mock.totalWordsToReturn = 1
        mock.totalSessionsToReturn = 1
        let vm = HomeViewModel(analyticsService: mock, sharedState: sharedState)

        await vm.loadDataIfNeeded()
        #expect(mock.fetchTotalsCalls == 1)
        #expect(mock.fetchDailySummariesSinceArgs == [30])
        #expect(mock.fetchTranscriptionsRangeArgs.count == 1)

        // Calling again with same day and version performs zero queries.
        mock.resetSpyCounters()
        await vm.loadDataIfNeeded()
        #expect(mock.fetchTotalsCalls == 0)
        #expect(mock.fetchDailySummariesSinceArgs.isEmpty)
        #expect(mock.fetchTranscriptionsRangeArgs.isEmpty)
    }

    @Test @MainActor func handleTranscriptionCompletedRefreshesOnlyToday() async {
        let sharedState = SharedAppState()
        let mock = MockAnalyticsRecording()
        let todayRecord = makeRecord(text: "first", daysAgo: 0)
        let yesterdayRecord = makeRecord(text: "yesterday", daysAgo: 1)
        mock.transcriptionsToReturn = [todayRecord, yesterdayRecord]
        mock.totalWordsToReturn = 2
        mock.totalSessionsToReturn = 2
        let vm = HomeViewModel(analyticsService: mock, sharedState: sharedState)

        await vm.loadData()
        let yesterdayID = vm.groupedTranscriptions.first { $0.title == "Yesterday" }!.id
        await vm.loadRecords(for: yesterdayID)
        mock.resetSpyCounters()

        // Simulate a new dictation arriving.
        let newerRecord = makeRecord(text: "second", daysAgo: 0)
        mock.transcriptionsToReturn = [newerRecord, todayRecord, yesterdayRecord]
        mock.totalWordsToReturn = 3
        mock.totalSessionsToReturn = 3
        sharedState.transcriptionVersion += 1

        await vm.loadDataIfNeeded()

        // Incremental refresh: only 1 day of summaries and 1 day range (Today).
        #expect(mock.fetchTotalsCalls == 1)
        #expect(mock.fetchDailySummariesSinceArgs == [1])
        #expect(mock.fetchTranscriptionsRangeArgs.count == 1)
        #expect(mock.fetchTranscriptionsSinceCalls == 0)
        #expect(vm.totalWords == 3)
        let todayGroup = vm.groupedTranscriptions.first { $0.title == "Today" }
        #expect(todayGroup?.records.count == 2)
        // Yesterday's previously loaded records remain intact without refetching.
        let yesterdayGroup = vm.groupedTranscriptions.first { $0.title == "Yesterday" }
        #expect(yesterdayGroup?.records.count == 1)
    }

    @Test @MainActor func navigatingCalendarDoesNotHideRecentActivity() async {
        let (_, vm) = makeViewModel(records: [
            makeRecord(text: "today", daysAgo: 0),
        ])
        vm.displayedMonth = Calendar.current.date(byAdding: .month, value: -1, to: .now)!

        await vm.loadData()

        #expect(vm.groupedTranscriptions.count == 1)
        #expect(vm.groupedTranscriptions.first?.title == "Today")
    }

    @Test @MainActor func monthRolloverKeepsNewRecordsAndExplicitDateSelection() async {
        let calendar = Calendar.current
        let september = calendar.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 12))!
        let october = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 12))!
        let oldRecord = TranscriptionRecord(
            rawText: "September", processedText: "September", duration: 1,
            timestamp: september, appBundleID: "com.test", appName: "Test"
        )
        let newRecord = TranscriptionRecord(
            rawText: "October", processedText: "October", duration: 1,
            timestamp: october, appBundleID: "com.test", appName: "Test"
        )
        let mock = MockAnalyticsRecording()
        mock.transcriptionsToReturn = [oldRecord]
        var clock = september
        let vm = HomeViewModel(analyticsService: mock, sharedState: SharedAppState(), now: { clock })
        vm.displayedMonth = september
        await vm.loadData()

        clock = october
        mock.transcriptionsToReturn = [newRecord, oldRecord]
        await vm.loadData()
        #expect(vm.groupedTranscriptions.count == 2)
        #expect(vm.groupedTranscriptions.first?.title == "Today")
        #expect(vm.groupedTranscriptions.first?.records.map(\.rawText) == ["October"])
        #expect(vm.groupedTranscriptions.last?.title == "Yesterday")
        #expect(vm.groupedTranscriptions.last?.isLoaded == false)

        vm.selectDate(september)
        await vm.loadRecordsForActiveRange()
        #expect(vm.groupedTranscriptions.flatMap(\.records).map(\.rawText) == ["September"])

        vm.clearFilter()
        #expect(vm.groupedTranscriptions.count == 2)
        #expect(vm.groupedTranscriptions.flatMap(\.records).map(\.rawText) == ["October", "September"])
    }

    @Test @MainActor func loadDataSetsActiveDateStrings() async {
        let (mock, vm) = makeViewModel()
        mock.dailySummariesToReturn = [
            DailySummary(dateString: "2026-02-15", transcriptionCount: 3, totalWords: 20),
            DailySummary(dateString: "2026-02-16", transcriptionCount: 1, totalWords: 5),
        ]

        await vm.loadData()

        #expect(vm.activeDateStrings == ["2026-02-15", "2026-02-16"])
    }

    @Test @MainActor func emptyDataShowsNoGroups() async {
        let (_, vm) = makeViewModel()

        await vm.loadData()

        #expect(vm.groupedTranscriptions.isEmpty)
    }

    // MARK: - Date Filtering

    @Test @MainActor func selectDateFiltersSingleDay() async {
        let today = Calendar.current.startOfDay(for: .now)
        let (_, vm) = makeViewModel(records: [
            makeRecord(text: "today", daysAgo: 0),
            makeRecord(text: "yesterday", daysAgo: 1),
        ])

        await vm.loadData()
        #expect(vm.groupedTranscriptions.count == 2)

        vm.selectDate(today)
        #expect(vm.groupedTranscriptions.count == 1)
        #expect(vm.groupedTranscriptions.first?.title == "Today")
        #expect(vm.rangeStart != nil)
        #expect(vm.rangeEnd == nil)
    }

    @Test @MainActor func selectDateRangeFiltersTwoDays() async {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let (_, vm) = makeViewModel(records: [
            makeRecord(text: "today", daysAgo: 0),
            makeRecord(text: "yesterday", daysAgo: 1),
            makeRecord(text: "old", daysAgo: 3),
        ])

        await vm.loadData()
        #expect(vm.groupedTranscriptions.count == 3)

        // Select range: yesterday to today
        vm.selectDate(yesterday)
        vm.selectDate(today)
        #expect(vm.rangeStart != nil)
        #expect(vm.rangeEnd != nil)
        #expect(vm.groupedTranscriptions.count == 2)
    }

    @Test @MainActor func clearFilterShowsAllRecords() async {
        let today = Calendar.current.startOfDay(for: .now)
        let (_, vm) = makeViewModel(records: [
            makeRecord(text: "today", daysAgo: 0),
            makeRecord(text: "yesterday", daysAgo: 1),
        ])

        await vm.loadData()
        vm.selectDate(today)
        #expect(vm.groupedTranscriptions.count == 1)

        vm.clearFilter()
        #expect(vm.groupedTranscriptions.count == 2)
        #expect(vm.rangeStart == nil)
        #expect(vm.rangeEnd == nil)
    }

    @Test @MainActor func tappingSameDateClearsFilter() async {
        let today = Calendar.current.startOfDay(for: .now)
        let (_, vm) = makeViewModel(records: [
            makeRecord(text: "today", daysAgo: 0),
            makeRecord(text: "yesterday", daysAgo: 1),
        ])

        await vm.loadData()
        vm.selectDate(today)
        #expect(vm.rangeStart != nil)

        // Tap same date again — should clear
        vm.selectDate(today)
        #expect(vm.rangeStart == nil)
        #expect(vm.groupedTranscriptions.count == 2)
    }

    // MARK: - Filter Description

    @Test @MainActor func filterDescriptionNilWhenNoFilter() async {
        let (_, vm) = makeViewModel()
        await vm.loadData()
        #expect(vm.filterDescription == nil)
    }

    @Test @MainActor func filterDescriptionShowsSingleDate() async {
        let today = Calendar.current.startOfDay(for: .now)
        let (_, vm) = makeViewModel(records: [makeRecord(text: "hello", daysAgo: 0)])

        await vm.loadData()
        vm.selectDate(today)
        #expect(vm.filterDescription != nil)
    }

    // MARK: - Group Collapsing

    @Test @MainActor func toggleGroupCollapsesAndExpands() async {
        let (_, vm) = makeViewModel(records: [makeRecord(text: "hello", daysAgo: 0)])

        await vm.loadData()
        let groupID = vm.groupedTranscriptions.first!.id

        #expect(vm.expandedGroups.contains(groupID))

        vm.toggleGroup(groupID)
        #expect(!vm.expandedGroups.contains(groupID))

        vm.toggleGroup(groupID)
        #expect(vm.expandedGroups.contains(groupID))
    }

    @Test @MainActor func onlyTodayStaysExpandedAfterDayChanges() async {
        let calendar = Calendar.current
        let dayOne = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
        let dayTwo = calendar.date(byAdding: .day, value: 1, to: dayOne)!
        let dayThree = calendar.date(byAdding: .day, value: 2, to: dayOne)!
        func record(_ text: String, at date: Date) -> TranscriptionRecord {
            TranscriptionRecord(
                rawText: text, processedText: text, duration: 1,
                timestamp: date, appBundleID: "com.test", appName: "Test"
            )
        }
        var clock = dayOne
        let mock = MockAnalyticsRecording()
        mock.transcriptionsToReturn = [record("one", at: dayOne)]
        let vm = HomeViewModel(analyticsService: mock, sharedState: SharedAppState(), now: { clock })

        await vm.loadData()
        #expect(vm.expandedGroups == ["2026-12-10"])

        // A long-running app crosses midnight twice; older days must not stay expanded.
        clock = dayTwo
        mock.transcriptionsToReturn = [record("two", at: dayTwo), record("one", at: dayOne)]
        await vm.loadData()
        vm.toggleGroup("2026-12-10")
        #expect(vm.expandedGroups == ["2026-12-10", "2026-12-11"])

        clock = dayThree
        mock.transcriptionsToReturn = [record("three", at: dayThree)] + mock.transcriptionsToReturn
        await vm.loadData()
        #expect(vm.expandedGroups == ["2026-12-12"])

        // Reloading on the same day keeps the user's choices.
        vm.toggleGroup("2026-12-11")
        await vm.loadData()
        #expect(vm.expandedGroups == ["2026-12-11", "2026-12-12"])
    }

    // MARK: - Date Range Swap

    @Test @MainActor func selectDateAutoSwapsWhenEndBeforeStart() async {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: today)!
        let (_, vm) = makeViewModel(records: [
            makeRecord(text: "today", daysAgo: 0),
            makeRecord(text: "old", daysAgo: 2),
        ])

        await vm.loadData()

        // Select today first, then 2 days ago — should auto-swap
        vm.selectDate(today)
        vm.selectDate(twoDaysAgo)

        #expect(vm.rangeStart != nil)
        #expect(vm.rangeEnd != nil)
        // Start should be the earlier date
        #expect(calendar.isDate(vm.rangeStart!, inSameDayAs: twoDaysAgo))
        #expect(calendar.isDate(vm.rangeEnd!, inSameDayAs: today))
    }

    // MARK: - Grouping Order

    @Test @MainActor func groupsAreSortedNewestFirst() async {
        let (_, vm) = makeViewModel(records: [
            makeRecord(text: "old", daysAgo: 3),
            makeRecord(text: "today", daysAgo: 0),
            makeRecord(text: "yesterday", daysAgo: 1),
        ])

        await vm.loadData()

        #expect(vm.groupedTranscriptions.count == 3)
        #expect(vm.groupedTranscriptions[0].title == "Today")
        #expect(vm.groupedTranscriptions[1].title == "Yesterday")
    }

    @Test @MainActor func totalsAreObservableWhenUpdated() async {
        let (mock, vm) = makeViewModel()
        mock.totalWordsToReturn = 42
        mock.totalTimeSavedToReturn = 120

        var wordsChanged = false
        var timeSavedChanged = false
        withObservationTracking {
            _ = vm.totalWords
            _ = vm.totalTimeSaved
        } onChange: {
            wordsChanged = true
            timeSavedChanged = true
        }

        await vm.loadData()

        #expect(vm.totalWords == 42)
        #expect(vm.totalTimeSaved == 120)
        #expect(wordsChanged)
        #expect(timeSavedChanged)
    }

    @Test @MainActor func selectingDateOutside30DaysFetchesRecordsOnDemand() async {
        let calendar = Calendar.current
        let oldDate = calendar.date(byAdding: .day, value: -60, to: .now)!
        let oldRecord = TranscriptionRecord(
            rawText: "sixty days ago", processedText: "sixty days ago", duration: 1,
            timestamp: oldDate, appBundleID: "com.test", appName: "Test"
        )
        let mock = MockAnalyticsRecording()
        mock.dailySummariesToReturn = []
        mock.transcriptionsToReturn = [oldRecord]
        let vm = HomeViewModel(analyticsService: mock, sharedState: SharedAppState())

        await vm.loadData()
        #expect(vm.groupedTranscriptions.isEmpty)

        vm.selectDate(oldDate)
        await vm.loadRecordsForActiveRange()

        #expect(vm.groupedTranscriptions.count == 1)
        #expect(vm.groupedTranscriptions.first?.records.map(\.rawText) == ["sixty days ago"])
    }

    // MARK: - Concurrency, Cache Safety & Version Snapshots

    @Test @MainActor func rapidSelectDateAndClearFilterDiscardsStaleRangeResults() async {
        let calendar = Calendar.current
        let oldDate = calendar.date(byAdding: .day, value: -60, to: .now)!
        let oldRecord = TranscriptionRecord(
            rawText: "stale range row", processedText: "stale range row", duration: 1,
            timestamp: oldDate, appBundleID: "com.test", appName: "Test"
        )
        let todayRecord = makeRecord(text: "today row", daysAgo: 0)

        let mock = MockAnalyticsRecording()
        mock.transcriptionsToReturn = [todayRecord]
        let vm = HomeViewModel(analyticsService: mock, sharedState: SharedAppState())
        await vm.loadData()

        var releaseStaleFetch: CheckedContinuation<Void, Never>?
        var didEnterStaleFetch: CheckedContinuation<Void, Never>?
        mock.fetchTranscriptionsRangeHook = { _, _, _ in
            didEnterStaleFetch?.resume()
            didEnterStaleFetch = nil
            await withCheckedContinuation { continuation in
                releaseStaleFetch = continuation
            }
            return [oldRecord]
        }

        vm.selectDate(oldDate)
        #expect(vm.isLoadingRange == true)
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd"
        let oldKey = formatter.string(from: calendar.startOfDay(for: oldDate))
        #expect(vm.expandedGroups.contains(oldKey))

        await withCheckedContinuation { continuation in
            didEnterStaleFetch = continuation
        }

        // User clears the filter while the 60-day range query is still in flight.
        vm.clearFilter()
        #expect(vm.isLoadingRange == false)
        #expect(vm.rangeStart == nil)

        // Release the stale query and let its task unwind.
        releaseStaleFetch?.resume()
        await Task.yield()
        await Task.yield()

        // Stale range results must not corrupt the unfiltered Today view.
        #expect(vm.groupedTranscriptions.count == 1)
        #expect(vm.groupedTranscriptions.first?.title == "Today")
        #expect(vm.groupedTranscriptions.first?.records.map(\.rawText) == ["today row"])
    }

    @Test @MainActor func truncatedRangeFetchDoesNotPoisonRecordsByDayCache() async {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!

        // 2,000 rows spanning today and yesterday (hits rangeFetchLimit).
        var truncatedRecords: [TranscriptionRecord] = []
        truncatedRecords.reserveCapacity(HomeViewModel.rangeFetchLimit)
        for i in 0..<(HomeViewModel.rangeFetchLimit - 1) {
            truncatedRecords.append(TranscriptionRecord(
                rawText: "today-\(i)", processedText: "today-\(i)", duration: 1,
                timestamp: today.addingTimeInterval(Double(i)), appBundleID: "com.test", appName: "Test"
            ))
        }
        truncatedRecords.append(TranscriptionRecord(
            rawText: "yesterday-partial", processedText: "yesterday-partial", duration: 1,
            timestamp: yesterday.addingTimeInterval(60), appBundleID: "com.test", appName: "Test"
        ))

        let fullYesterdayRecord1 = TranscriptionRecord(
            rawText: "yesterday-full-1", processedText: "yesterday-full-1", duration: 1,
            timestamp: yesterday.addingTimeInterval(60), appBundleID: "com.test", appName: "Test"
        )
        let fullYesterdayRecord2 = TranscriptionRecord(
            rawText: "yesterday-full-2", processedText: "yesterday-full-2", duration: 1,
            timestamp: yesterday.addingTimeInterval(120), appBundleID: "com.test", appName: "Test"
        )

        let mock = MockAnalyticsRecording()
        mock.dailySummariesToReturn = [
            DailySummary(dateString: {
                let f = DateFormatter()
                f.calendar = Calendar(identifier: .gregorian)
                f.locale = Locale(identifier: "en_US_POSIX")
                f.timeZone = .autoupdatingCurrent
                f.dateFormat = "yyyy-MM-dd"
                return f.string(from: today)
            }(), transcriptionCount: HomeViewModel.rangeFetchLimit - 1, totalWords: 100),
            DailySummary(dateString: {
                let f = DateFormatter()
                f.calendar = Calendar(identifier: .gregorian)
                f.locale = Locale(identifier: "en_US_POSIX")
                f.timeZone = .autoupdatingCurrent
                f.dateFormat = "yyyy-MM-dd"
                return f.string(from: yesterday)
            }(), transcriptionCount: 2, totalWords: 2),
        ]
        mock.transcriptionsToReturn = [fullYesterdayRecord1, fullYesterdayRecord2]
        mock.fetchTranscriptionsRangeHook = { _, _, limit in
            if limit == HomeViewModel.rangeFetchLimit {
                return truncatedRecords
            }
            return nil
        }

        let vm = HomeViewModel(analyticsService: mock, sharedState: SharedAppState())
        await vm.loadData()

        vm.selectDate(yesterday)
        vm.selectDate(today)
        await vm.loadRecordsForActiveRange()

        vm.clearFilter()
        let yesterdayGroup = vm.groupedTranscriptions.first { $0.title == "Yesterday" }!
        // Because the 2,000-row range fetch was truncated, yesterday must NOT be cached yet.
        #expect(yesterdayGroup.isLoaded == false)

        await vm.loadRecords(for: yesterdayGroup.id)
        let loadedYesterday = vm.groupedTranscriptions.first { $0.title == "Yesterday" }!
        #expect(loadedYesterday.isLoaded == true)
        #expect(loadedYesterday.records.count == 2)
    }

    @Test @MainActor func loadDataAndHandleCompletionSnapshotVersionBeforeAwait() async {
        let sharedState = SharedAppState()
        let mock = MockAnalyticsRecording()
        mock.transcriptionsToReturn = [makeRecord(text: "initial", daysAgo: 0)]

        var bumpDuringLoad = true
        mock.fetchTotalsHook = {
            if bumpDuringLoad {
                bumpDuringLoad = false
                sharedState.transcriptionVersion += 1
            }
        }

        let vm = HomeViewModel(analyticsService: mock, sharedState: sharedState)
        await vm.loadData()

        // Version bumped mid-loadData, so loadDataIfNeeded must run an incremental refresh.
        mock.resetSpyCounters()
        await vm.loadDataIfNeeded()
        #expect(mock.fetchDailySummariesSinceArgs == [1])
        #expect(mock.fetchTotalsCalls == 1)

        // Now bump version mid-handleTranscriptionCompleted as well.
        mock.resetSpyCounters()
        bumpDuringLoad = true
        sharedState.transcriptionVersion += 1
        await vm.handleTranscriptionCompleted()

        mock.resetSpyCounters()
        await vm.loadDataIfNeeded()
        #expect(mock.fetchDailySummariesSinceArgs == [1])
        #expect(mock.fetchTotalsCalls == 1)
    }

    @Test @MainActor func loadedUntruncatedDayShowsExactLoadedCount() async {
        let calendar = Calendar.current
        let yesterday = calendar.date(byAdding: .day, value: -1, to: .now)!
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "yyyy-MM-dd"
        let yesterdayKey = f.string(from: yesterday)

        let mock = MockAnalyticsRecording()
        // Summary claims 5 rows (e.g. from a different timezone), but local day bounds have 0 rows.
        mock.dailySummariesToReturn = [
            DailySummary(dateString: yesterdayKey, transcriptionCount: 5, totalWords: 10),
        ]
        mock.transcriptionsToReturn = []

        let vm = HomeViewModel(analyticsService: mock, sharedState: SharedAppState())
        await vm.loadData()
        #expect(vm.groupedTranscriptions.first?.totalCount == 5)
        #expect(vm.groupedTranscriptions.first?.isLoaded == false)

        await vm.loadRecords(for: yesterdayKey)
        #expect(vm.groupedTranscriptions.first?.isLoaded == true)
        #expect(vm.groupedTranscriptions.first?.totalCount == 0)
    }
}
