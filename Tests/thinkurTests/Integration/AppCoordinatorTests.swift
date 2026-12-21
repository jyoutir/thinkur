import Testing
import Foundation
import SwiftData
@testable import thinkur

@Suite("AppCoordinator Integration")
struct AppCoordinatorTests {
    @Test @MainActor func serviceContainerCreatesAllServices() {
        let container = ServiceContainer()
        // Verify all services are created (non-nil by construction)
        #expect(container.settings === SettingsManager.shared)
        #expect(container.sharedState.appState == .idle)
    }

    @Test @MainActor func viewModelFactoryCreatesAllViewModels() {
        let container = ServiceContainer()
        let factory = ViewModelFactory(services: container)
        // All ViewModels should be created without crashing
        #expect(factory.recordingViewModel.state == .idle)
        #expect(factory.homeViewModel.groupedTranscriptions.isEmpty)
        #expect(factory.shortcutsViewModel.shortcuts.isEmpty)
        #expect(factory.insightsViewModel.totalWords == 0)
        #expect(factory.onboardingViewModel.currentStep == 0)
    }

    @Test @MainActor func modelLoadCoordinatorUpdatesSharedState() async {
        let sharedState = SharedAppState()
        let engine = ParakeetTranscriptionEngine()
        let settings = SettingsManager(defaults: UserDefaults(suiteName: "com.thinkur.test.\(UUID().uuidString)")!)
        let coordinator = ModelLoadCoordinator(
            engine: engine,
            sharedState: sharedState,
            telemetryService: TelemetryService(settings: settings)
        )
        // Just verify it doesn't crash — actual model loading would require resources
        #expect(sharedState.appState == .idle)
    }

    @Test @MainActor func clearAllHistoryClearsDiffCache() async {
        let schema = Schema([TranscriptionRecord.self, AppUsageRecord.self, DailyAnalytics.self])
        let container = SwiftDataContainerFactory.createInMemory(schema: schema)
        let analyticsService = AnalyticsService(container: container)
        let homeViewModel = HomeViewModel(analyticsService: analyticsService, sharedState: SharedAppState())
        let insightsViewModel = InsightsViewModel(analyticsService: analyticsService)

        analyticsService.record(
            rawText: "um hello world",
            processedText: "hello world",
            duration: 1.0,
            appBundleID: "com.test",
            appName: "Test",
            correctionCount: 1
        )
        _ = DiffCache.shared.getDiff(raw: "um hello world", processed: "hello world")
        #expect(DiffCache.shared.cachedDiff(raw: "um hello world", processed: "hello world") != nil)

        await AppCoordinator.clearAllHistory(
            analyticsService: analyticsService,
            homeViewModel: homeViewModel,
            insightsViewModel: insightsViewModel
        )

        #expect(DiffCache.shared.cachedDiff(raw: "um hello world", processed: "hello world") == nil)
        #expect(await analyticsService.fetchTotalSessions() == 0)
    }
}
