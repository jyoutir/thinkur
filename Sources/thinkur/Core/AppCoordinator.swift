import SwiftUI
import os

@MainActor
@Observable
final class AppCoordinator {
    let services: ServiceContainer
    private let viewModels: ViewModelFactory
    private let modelLoadCoordinator: ModelLoadCoordinator
    let updaterService: UpdaterService

    private var hasSetup = false

    // Convenience accessors
    var settings: SettingsManager { services.settings }
    var sharedState: SharedAppState { services.sharedState }
    var permissionManager: PermissionManager { services.permissionManager }
    var telemetryService: TelemetryService { services.telemetryService }

    var recordingViewModel: RecordingViewModel { viewModels.recordingViewModel }
    var homeViewModel: HomeViewModel { viewModels.homeViewModel }
    var shortcutsViewModel: ShortcutsViewModel { viewModels.shortcutsViewModel }
    var styleViewModel: StyleViewModel { viewModels.styleViewModel }
    var insightsViewModel: InsightsViewModel { viewModels.insightsViewModel }
    var onboardingViewModel: OnboardingViewModel { viewModels.onboardingViewModel }
    var integrationsViewModel: IntegrationsViewModel { viewModels.integrationsViewModel }
    var meetingViewModel: MeetingViewModel { viewModels.meetingViewModel }
    var meetingCoordinator: MeetingCoordinator { viewModels.meetingCoordinator }

    init() {
        let services = ServiceContainer()
        self.services = services
        self.viewModels = ViewModelFactory(services: services)
        self.modelLoadCoordinator = ModelLoadCoordinator(
            engine: services.transcriptionEngine,
            sharedState: services.sharedState,
            telemetryService: services.telemetryService
        )
        self.updaterService = UpdaterService(settings: services.settings)

        // Check permissions synchronously so RootView has correct state on first render.
        // All three checks (AXIsProcessTrusted, recordPermission, CGPreflightListenEventAccess)
        // are synchronous — safe to call here.
        services.permissionManager.checkAll()

        Task { [weak self] in
            await self?.setup()
        }
    }

    private func setup() async {
        guard !hasSetup else { return }
        hasSetup = true

        MediaControlService.restoreIfNeeded()

        // Start model loading concurrently — runs alongside permission setup
        async let modelLoad: () = modelLoadCoordinator.loadModel()

        // permissionManager.checkAll() already ran synchronously in init()

        services.telemetryService.initialize()
        services.frontmostAppDetector.startObserving()
        recordingViewModel.setupHotkey()

        await modelLoad
    }

    func updateHotkey() {
        configureHotkeyManager(settings.effectiveHotkeyBinding)
    }

    func selectHotkeyShortcutOption(_ option: HotkeyShortcutOption) {
        settings.selectHotkeyShortcutOption(option)
        updateHotkey()
    }

    func applyCustomHotkey(_ binding: HotkeyBinding) {
        settings.applyCustomHotkey(binding)
        updateHotkey()
    }

    private func configureHotkeyManager(_ binding: HotkeyBinding) {
        services.hotkeyManager.stop()
        services.hotkeyManager.configure(
            keyCode: binding.keyCode,
            modifiers: CGEventFlags(rawValue: UInt64(binding.modifiers))
        )
        _ = services.hotkeyManager.start()
    }

    func clearAllHistory() async {
        await Self.clearAllHistory(
            analyticsService: services.analyticsService,
            homeViewModel: homeViewModel,
            insightsViewModel: insightsViewModel
        )
    }

    static func clearAllHistory(
        analyticsService: AnalyticsService,
        homeViewModel: HomeViewModel,
        insightsViewModel: InsightsViewModel
    ) async {
        try? await analyticsService.clearAllHistory()
        DiffCache.shared.clear()
        await homeViewModel.loadData()
        await insightsViewModel.loadData()
    }
}
