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

    @Test @MainActor func loadDataPopulatesGroups() async {
        let (_, vm) = makeViewModel(records: [
            makeRecord(text: "hello", daysAgo: 0),
            makeRecord(text: "world", daysAgo: 0),
            makeRecord(text: "yesterday", daysAgo: 1),
        ])

        await vm.loadData()

        #expect(vm.groupedTranscriptions.count == 2)
        // Today's group should have 2 records
        let todayGroup = vm.groupedTranscriptions.first { $0.title == "Today" }
        #expect(todayGroup?.records.count == 2)
        // Yesterday's group should have 1 record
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
        let (mock, vm) = makeViewModel(records: [oldRecord])
        vm.displayedMonth = september
        await vm.loadData()
        mock.transcriptionsToReturn = [newRecord, oldRecord]
        await vm.loadData()
        #expect(vm.groupedTranscriptions.flatMap(\.records).map(\.rawText) == ["October", "September"])

        vm.selectDate(september)
        #expect(vm.groupedTranscriptions.flatMap(\.records).map(\.rawText) == ["September"])
        vm.clearFilter()
        #expect(vm.groupedTranscriptions.flatMap(\.records).map(\.rawText) == ["October", "September"])
    }

    @Test @MainActor func loadDataSetsActiveDateStrings() async {
        let activeDates: Set<String> = ["2026-02-15", "2026-02-16"]
        let (_, vm) = makeViewModel(activeDates: activeDates)

        await vm.loadData()

        #expect(vm.activeDateStrings == activeDates)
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
}
