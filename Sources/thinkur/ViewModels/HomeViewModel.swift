import Foundation

enum TimeFilter: String, CaseIterable {
    case today = "Today"
    case week = "This Week"
    case month = "This Month"
    case all = "All"
}

struct TranscriptionGroup: Identifiable {
    let id: String        // "2026-02-16"
    let title: String     // "Today", "Yesterday", "Monday, Feb 14"
    let records: [TranscriptionRecord]
    let totalCount: Int
    let isLoaded: Bool
    let isLoading: Bool

    init(
        id: String,
        title: String,
        records: [TranscriptionRecord],
        totalCount: Int? = nil,
        isLoaded: Bool = true,
        isLoading: Bool = false
    ) {
        self.id = id
        self.title = title
        self.records = records
        self.totalCount = totalCount ?? records.count
        self.isLoaded = isLoaded
        self.isLoading = isLoading
    }
}

@MainActor
@Observable
final class HomeViewModel {
    // Keep observable - these affect UI directly
    var groupedTranscriptions: [TranscriptionGroup] = []
    /// Day groups shown expanded. Every other day stays collapsed, so the Home page
    /// never builds rows for days the user has not opened.
    var expandedGroups: Set<String> = []
    var rangeStart: Date?
    var rangeEnd: Date?
    var displayedMonth: Date = .now
    var activeDateStrings: Set<String> = []
    var totalTimeSaved: TimeInterval = 0
    var totalWords: Int = 0
    var activeFilter: TimeFilter = .all
    var isLoadingRange = false

    static let dayFetchLimit = 1000
    static let rangeFetchLimit = 2000

    /// Day key ("yyyy-MM-dd") that `expandedGroups` was last reset for. When the
    /// day changes, only the new day starts expanded again.
    @ObservationIgnored
    private var expansionDayKey: String?

    @ObservationIgnored
    private var hasLoaded = false

    @ObservationIgnored
    private var lastLoadedDayKey: String?

    @ObservationIgnored
    private var loadedTranscriptionVersion: Int?

    @ObservationIgnored
    private var loadGeneration = 0

    @ObservationIgnored
    private var activeLoadTask: Task<Void, Never>?

    @ObservationIgnored
    private var rangeLoadGeneration = 0

    @ObservationIgnored
    private var rangeLoadTask: Task<Void, Never>?

    @ObservationIgnored
    private var dailySummaries: [String: DailySummary] = [:]

    @ObservationIgnored
    private var recordsByDay: [String: [TranscriptionRecord]] = [:]

    @ObservationIgnored
    private var untruncatedLoadedDays: Set<String> = []

    @ObservationIgnored
    private var loadingDays: Set<String> = []

    @ObservationIgnored
    private var rangeRecords: [TranscriptionRecord]?

    @ObservationIgnored
    private let now: () -> Date

    @ObservationIgnored
    private let analyticsService: any AnalyticsRecording

    @ObservationIgnored
    private let sharedState: SharedAppState

    // Computed property - no observation needed
    var transcriptionVersion: Int { sharedState.transcriptionVersion }

    private static let dateKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let displayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "EEEE, MMM d"
        return f
    }()

    private static let shortDisplayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "MMM d"
        return f
    }()

    init(analyticsService: any AnalyticsRecording, sharedState: SharedAppState, now: @escaping () -> Date = { .now }) {
        self.analyticsService = analyticsService
        self.sharedState = sharedState
        self.now = now
    }

    /// Loads data only when needed (initial load, day rollover, or new transcription since last load).
    func loadDataIfNeeded() async {
        if let activeLoadTask {
            await activeLoadTask.value
            let todayKey = Self.dateKeyFormatter.string(from: now())
            if hasLoaded && lastLoadedDayKey == todayKey && loadedTranscriptionVersion == sharedState.transcriptionVersion {
                return
            }
            if !hasLoaded || lastLoadedDayKey != todayKey {
                await loadData()
            } else {
                await handleTranscriptionCompleted()
            }
            return
        }

        let todayKey = Self.dateKeyFormatter.string(from: now())
        if !hasLoaded || lastLoadedDayKey != todayKey {
            await loadData()
        } else if loadedTranscriptionVersion != sharedState.transcriptionVersion {
            await handleTranscriptionCompleted()
        }
    }

    /// Performs a full summary reload and fetches records only for expanded days (and any active date filter).
    func loadData() async {
        loadGeneration += 1
        let generation = loadGeneration
        let targetVersion = sharedState.transcriptionVersion
        cancelRangeLoad()

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performLoadData(generation: generation, targetVersion: targetVersion)
        }
        activeLoadTask = task
        await task.value
        if generation == loadGeneration {
            activeLoadTask = nil
        }
    }

    private func performLoadData(generation: Int, targetVersion: Int) async {
        defer {
            if generation == loadGeneration {
                activeLoadTask = nil
            }
        }

        let currentDate = now()
        let todayKey = Self.dateKeyFormatter.string(from: currentDate)
        if expansionDayKey != todayKey {
            expansionDayKey = todayKey
            expandedGroups = [todayKey]
        }

        let totals = await analyticsService.fetchTotals()
        let summaries = await analyticsService.fetchDailySummaries(since: 30)
        guard generation == loadGeneration else { return }

        totalTimeSaved = totals.totalTimeSaved
        totalWords = totals.totalWords

        let nonEmptySummaries = summaries.filter { $0.transcriptionCount > 0 }
        dailySummaries = Dictionary(
            nonEmptySummaries.map { ($0.dateString, $0) },
            uniquingKeysWith: { existing, incoming in
                DailySummary(
                    dateString: existing.dateString,
                    transcriptionCount: max(existing.transcriptionCount, incoming.transcriptionCount),
                    totalWords: max(existing.totalWords, incoming.totalWords)
                )
            }
        )
        activeDateStrings = Set(nonEmptySummaries.map(\.dateString))
        recordsByDay.removeAll()
        untruncatedLoadedDays.removeAll()
        loadingDays.removeAll()
        rangeRecords = nil

        // Lazy load: fetch full TranscriptionRecord rows only for expanded days.
        for dayKey in expandedGroups where dailySummaries[dayKey] != nil {
            guard let bounds = dayBounds(for: dayKey) else { continue }
            let records = await analyticsService.fetchTranscriptions(from: bounds.start, to: bounds.end, limit: Self.dayFetchLimit)
            guard generation == loadGeneration else { return }
            recordsByDay[dayKey] = records.sorted { $0.timestamp > $1.timestamp }
            if records.count < Self.dayFetchLimit {
                untruncatedLoadedDays.insert(dayKey)
            }
        }

        if rangeStart != nil {
            await loadRecordsForActiveRange()
            guard generation == loadGeneration else { return }
        }

        loadedTranscriptionVersion = targetVersion
        lastLoadedDayKey = todayKey
        hasLoaded = true
        rebuildGroups()
    }

    /// Incrementally refreshes only today's group and aggregate totals after a new dictation.
    func handleTranscriptionCompleted() async {
        let currentDate = now()
        let todayKey = Self.dateKeyFormatter.string(from: currentDate)
        guard hasLoaded, lastLoadedDayKey == todayKey else {
            await loadData()
            return
        }

        let generation = loadGeneration
        let targetVersion = sharedState.transcriptionVersion
        guard let bounds = dayBounds(for: todayKey) else { return }

        let totals = await analyticsService.fetchTotals()
        let recentSummaries = await analyticsService.fetchDailySummaries(since: 1)
        let todayRecords = await analyticsService.fetchTranscriptions(from: bounds.start, to: bounds.end, limit: Self.dayFetchLimit)
        guard generation == loadGeneration else { return }

        totalTimeSaved = totals.totalTimeSaved
        totalWords = totals.totalWords

        for summary in recentSummaries {
            if summary.transcriptionCount > 0 {
                dailySummaries[summary.dateString] = summary
                activeDateStrings.insert(summary.dateString)
            }
        }
        if !todayRecords.isEmpty && dailySummaries[todayKey] == nil {
            dailySummaries[todayKey] = DailySummary(
                dateString: todayKey,
                transcriptionCount: todayRecords.count,
                totalWords: todayRecords.reduce(0) { $0 + $1.wordCount }
            )
            activeDateStrings.insert(todayKey)
        }

        recordsByDay[todayKey] = todayRecords.sorted { $0.timestamp > $1.timestamp }
        if todayRecords.count < Self.dayFetchLimit {
            untruncatedLoadedDays.insert(todayKey)
        } else {
            untruncatedLoadedDays.remove(todayKey)
        }

        // If the active range includes today and rangeRecords is already loaded, keep it in sync.
        if let currentRangeRecords = rangeRecords,
           let start = rangeStart {
            let calendar = Calendar.current
            let startOfStart = calendar.startOfDay(for: start)
            let endTarget = rangeEnd ?? start
            if let nextDay = calendar.date(byAdding: .day, value: 1, to: endTarget) {
                let endExclusive = calendar.startOfDay(for: nextDay)
                if bounds.start >= startOfStart && bounds.start < endExclusive {
                    let existing = currentRangeRecords.filter {
                        Self.dateKeyFormatter.string(from: calendar.startOfDay(for: $0.timestamp)) != todayKey
                    }
                    rangeRecords = (todayRecords + existing).sorted { $0.timestamp > $1.timestamp }
                }
            }
        }

        loadedTranscriptionVersion = targetVersion
        rebuildGroups()
    }

    /// Lazily loads a single day's transcription rows if not already loaded.
    func loadRecords(for groupID: String) async {
        guard recordsByDay[groupID] == nil, !loadingDays.contains(groupID) else { return }
        guard let bounds = dayBounds(for: groupID) else { return }

        let generation = loadGeneration
        loadingDays.insert(groupID)
        rebuildGroups()

        let records = await analyticsService.fetchTranscriptions(from: bounds.start, to: bounds.end, limit: Self.dayFetchLimit)
        guard generation == loadGeneration else { return }

        loadingDays.remove(groupID)
        recordsByDay[groupID] = records.sorted { $0.timestamp > $1.timestamp }
        if records.count < Self.dayFetchLimit {
            untruncatedLoadedDays.insert(groupID)
        } else {
            untruncatedLoadedDays.remove(groupID)
        }
        rebuildGroups()
    }

    /// Fetches records for the currently selected date or date range on demand.
    func loadRecordsForActiveRange() async {
        cancelRangeLoad()
        rangeRecords = nil

        guard rangeStart != nil else {
            rebuildGroups()
            return
        }

        let rangeGeneration = rangeLoadGeneration
        let generation = loadGeneration
        isLoadingRange = true
        await performRangeLoad(rangeGeneration: rangeGeneration, loadGeneration: generation)
    }

    private func startRangeLoad() {
        cancelRangeLoad()
        rangeRecords = nil

        guard let start = rangeStart else {
            rebuildGroups()
            return
        }

        if rangeEnd == nil {
            let selectedKey = Self.dateKeyFormatter.string(from: Calendar.current.startOfDay(for: start))
            expandedGroups.insert(selectedKey)
        }

        let rangeGeneration = rangeLoadGeneration
        let generation = loadGeneration
        isLoadingRange = true
        rebuildGroups()
        rangeLoadTask = Task { [weak self] in
            await self?.performRangeLoad(rangeGeneration: rangeGeneration, loadGeneration: generation)
        }
    }

    private func performRangeLoad(rangeGeneration: Int, loadGeneration generation: Int) async {
        guard let start = rangeStart else {
            if rangeGeneration == rangeLoadGeneration && generation == loadGeneration {
                isLoadingRange = false
                rangeLoadTask = nil
                rangeRecords = nil
                rebuildGroups()
            }
            return
        }

        let calendar = Calendar.current
        let startOfStart = calendar.startOfDay(for: start)
        let endTarget = rangeEnd ?? start
        guard let endExclusive = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: endTarget)) else {
            if rangeGeneration == rangeLoadGeneration && generation == loadGeneration {
                isLoadingRange = false
                rangeLoadTask = nil
            }
            return
        }

        let records = await analyticsService.fetchTranscriptions(from: startOfStart, to: endExclusive, limit: Self.rangeFetchLimit)
        guard !Task.isCancelled,
              rangeGeneration == rangeLoadGeneration,
              generation == loadGeneration,
              rangeStart != nil else {
            if rangeGeneration == rangeLoadGeneration && generation == loadGeneration {
                isLoadingRange = false
                rangeLoadTask = nil
            }
            return
        }

        let sortedRecords = records.sorted { $0.timestamp > $1.timestamp }
        rangeRecords = sortedRecords
        isLoadingRange = false
        rangeLoadTask = nil

        // Only populate per-day cache when the fetch is guaranteed untruncated
        // (either fewer than rangeFetchLimit rows returned, or a single-day fetch).
        let canCacheByDay = records.count < Self.rangeFetchLimit || rangeEnd == nil
        if canCacheByDay {
            let grouped = Dictionary(grouping: sortedRecords) { record in
                Self.dateKeyFormatter.string(from: calendar.startOfDay(for: record.timestamp))
            }
            for (dayKey, dayRecords) in grouped {
                recordsByDay[dayKey] = dayRecords.sorted { $0.timestamp > $1.timestamp }
                if records.count < Self.rangeFetchLimit {
                    untruncatedLoadedDays.insert(dayKey)
                }
            }
        }
        if rangeEnd == nil {
            let selectedKey = Self.dateKeyFormatter.string(from: startOfStart)
            expandedGroups.insert(selectedKey)
        }

        rebuildGroups()
    }

    private func cancelRangeLoad() {
        rangeLoadGeneration += 1
        rangeLoadTask?.cancel()
        rangeLoadTask = nil
        isLoadingRange = false
    }

    /// Range selection: first click sets start, second sets end, third clears and starts fresh
    func selectDate(_ day: Date) {
        let calendar = Calendar.current
        activeFilter = .all

        if rangeStart != nil, rangeEnd != nil {
            // Both set — clear and start fresh
            rangeStart = day
            rangeEnd = nil
        } else if let start = rangeStart {
            // Only start set
            if calendar.isDate(day, inSameDayAs: start) {
                // Same day — clear
                rangeStart = nil
            } else {
                // Different day — set range, ensure start ≤ end
                if day < start {
                    rangeStart = day
                    rangeEnd = start
                } else {
                    rangeEnd = day
                }
            }
        } else {
            // Nothing selected — set start
            rangeStart = day
        }

        startRangeLoad()
    }

    func applyFilter(_ filter: TimeFilter) {
        if activeFilter == filter {
            activeFilter = .all
        } else {
            activeFilter = filter
        }

        let calendar = Calendar.current
        let currentDate = now()
        switch activeFilter {
        case .today:
            rangeStart = calendar.startOfDay(for: currentDate)
            rangeEnd = nil
        case .week:
            rangeStart = calendar.date(byAdding: .day, value: -7, to: currentDate)
            rangeEnd = currentDate
        case .month:
            rangeStart = calendar.date(byAdding: .month, value: -1, to: currentDate)
            rangeEnd = currentDate
        case .all:
            rangeStart = nil
            rangeEnd = nil
        }

        startRangeLoad()
    }

    func clearFilter() {
        cancelRangeLoad()
        activeFilter = .all
        rangeStart = nil
        rangeEnd = nil
        rangeRecords = nil
        rebuildGroups()
    }

    func toggleGroup(_ groupID: String) {
        if expandedGroups.contains(groupID) {
            expandedGroups.remove(groupID)
            rebuildGroups()
        } else {
            expandedGroups.insert(groupID)
            rebuildGroups()
            if recordsByDay[groupID] == nil {
                Task { [weak self] in
                    await self?.loadRecords(for: groupID)
                }
            }
        }
    }

    var filterDescription: String? {
        guard let start = rangeStart else { return nil }
        let startStr = Self.shortDisplayFormatter.string(from: start)
        if let end = rangeEnd {
            let endStr = Self.shortDisplayFormatter.string(from: end)
            return "\(startStr) – \(endStr)"
        }
        return startStr
    }

    private static func gregorianCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    private func date(for dateKey: String) -> Date? {
        let parts = dateKey.split(separator: "-")
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        let calendar = Self.gregorianCalendar()
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let date = calendar.date(from: components) else { return nil }
        let resolved = calendar.dateComponents([.year, .month, .day], from: date)
        guard resolved.year == year, resolved.month == month, resolved.day == day else { return nil }
        return date
    }

    private func dayBounds(for dateKey: String) -> (start: Date, end: Date)? {
        guard let start = date(for: dateKey) else { return nil }
        let calendar = Self.gregorianCalendar()
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        return (start, end)
    }

    private func title(for date: Date) -> String {
        let calendar = Calendar.current
        let currentDate = now()
        if calendar.isDate(date, inSameDayAs: currentDate) {
            return "Today"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: currentDate),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return Self.displayFormatter.string(from: date)
    }

    private func displayCount(for dateKey: String, summary: DailySummary, loaded: [TranscriptionRecord]?) -> Int {
        guard let loaded else { return summary.transcriptionCount }
        return untruncatedLoadedDays.contains(dateKey)
            ? loaded.count
            : max(loaded.count, summary.transcriptionCount)
    }

    private func rebuildGroups() {
        let calendar = Calendar.current

        if let start = rangeStart {
            let startKey = Self.dateKeyFormatter.string(from: calendar.startOfDay(for: start))
            let endKey = Self.dateKeyFormatter.string(from: calendar.startOfDay(for: rangeEnd ?? start))

            if let loadedRangeRecords = rangeRecords {
                let grouped = Dictionary(grouping: loadedRangeRecords) { record in
                    Self.dateKeyFormatter.string(from: calendar.startOfDay(for: record.timestamp))
                }
                groupedTranscriptions = grouped.keys.sorted(by: >).compactMap { dateKey in
                    guard let date = date(for: dateKey) else { return nil }
                    let sorted = (grouped[dateKey] ?? []).sorted { $0.timestamp > $1.timestamp }
                    return TranscriptionGroup(
                        id: dateKey,
                        title: title(for: date),
                        records: sorted,
                        totalCount: sorted.count,
                        isLoaded: true,
                        isLoading: false
                    )
                }
                return
            }

            // Before the async range fetch completes, show matching summaries if known.
            let matchingKeys = dailySummaries.keys.filter { $0 >= startKey && $0 <= endKey }.sorted(by: >)
            groupedTranscriptions = matchingKeys.compactMap { dateKey in
                guard let summary = dailySummaries[dateKey],
                      let date = date(for: dateKey) else { return nil }
                let loaded = recordsByDay[dateKey]
                return TranscriptionGroup(
                    id: dateKey,
                    title: title(for: date),
                    records: loaded ?? [],
                    totalCount: displayCount(for: dateKey, summary: summary, loaded: loaded),
                    isLoaded: loaded != nil,
                    isLoading: loaded == nil
                )
            }
            return
        }

        // Unfiltered 30-day view: headers come from lightweight DailySummary rows;
        // records are populated only for days that have been lazily loaded.
        groupedTranscriptions = dailySummaries.keys.sorted(by: >).compactMap { dateKey in
            guard let summary = dailySummaries[dateKey],
                  summary.transcriptionCount > 0,
                  let date = date(for: dateKey) else { return nil }
            let loaded = recordsByDay[dateKey]
            return TranscriptionGroup(
                id: dateKey,
                title: title(for: date),
                records: loaded ?? [],
                totalCount: displayCount(for: dateKey, summary: summary, loaded: loaded),
                isLoaded: loaded != nil,
                isLoading: loadingDays.contains(dateKey)
            )
        }
    }
}
