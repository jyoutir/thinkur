import SwiftUI
import Cocoa

struct HomeView: View {
    @Environment(HomeViewModel.self) private var viewModel
    @Environment(SettingsManager.self) private var settings
    @State private var appeared = false
    @State private var calendarExpanded = false
    @State private var isWindowVisible = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    Text("Your recent voice typing activity.")
                        .font(Typography.callout)
                        .foregroundStyle(ColorTokens.textTertiary)

                    // Summary stats + calendar toggle + activation prompt
                    HStack(spacing: Spacing.sm) {
                        StatPill(value: Formatters.formatTimeSaved(viewModel.totalTimeSaved), label: "saved")
                        StatPill(value: Formatters.compactNumber(viewModel.totalWords), label: "words")

                        Button {
                            withAnimation(Animations.glassMorph) {
                                calendarExpanded.toggle()
                            }
                        } label: {
                            HStack(spacing: Spacing.xs) {
                                Image(systemName: "calendar")
                                    .font(Typography.headline)
                                    .foregroundStyle(ColorTokens.textTertiary)

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(ColorTokens.textTertiary)
                                    .rotationEffect(calendarExpanded ? .degrees(90) : .zero)
                                    .animation(Animations.glassMorph, value: calendarExpanded)

                                if let desc = viewModel.filterDescription {
                                    Text(desc)
                                        .font(Typography.caption)
                                        .foregroundStyle(ColorTokens.textTertiary)
                                }
                            }
                            .padding(.horizontal, Spacing.md)
                            .padding(.vertical, Spacing.sm)
                            .contentShape(Rectangle())
                            .interactiveCard()
                        }
                        .buttonStyle(.plain)

                        if viewModel.rangeStart != nil {
                            Button {
                                viewModel.clearFilter()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(Typography.caption)
                                    .foregroundStyle(ColorTokens.textTertiary)
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer()

                        HStack(spacing: Spacing.xs) {
                            Text("Press")
                                .font(Typography.callout)
                                .foregroundStyle(ColorTokens.textTertiary)
                            KeyboardShortcutBadge(key: hotkeyLabel)
                            Text("to start")
                                .font(Typography.callout)
                                .foregroundStyle(ColorTokens.textTertiary)
                        }
                    }

                    // Calendar grid (collapsible)
                    if calendarExpanded {
                        MiniCalendarView(
                            activeDateStrings: viewModel.activeDateStrings,
                            rangeStart: Binding(
                                get: { viewModel.rangeStart },
                                set: { _ in }
                            ),
                            rangeEnd: Binding(
                                get: { viewModel.rangeEnd },
                                set: { _ in }
                            ),
                            displayedMonth: Binding(
                                get: { viewModel.displayedMonth },
                                set: { viewModel.displayedMonth = $0 }
                            ),
                            onSelectDate: { viewModel.selectDate($0) },
                            accentColor: settings.accentUITint
                        )
                        .frame(maxWidth: 240)
                    }
                }
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 6)
                .animation(Animations.glassMaterialize, value: appeared)

                // Grouped transcriptions
                if viewModel.groupedTranscriptions.isEmpty {
                    if viewModel.isLoadingRange {
                        HStack(spacing: Spacing.sm) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Loading transcriptions…")
                                .font(Typography.callout)
                                .foregroundStyle(ColorTokens.textTertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Spacing.xl)
                    } else {
                        GlassEmptyState(
                            icon: "mic",
                            title: "No transcriptions yet",
                            subtitle: "Press \(hotkeyLabel) to start dictating"
                        )
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 6)
                        .animation(Animations.glassMaterialize, value: appeared)
                    }
                } else {
                    // Lazy so only rows near the visible area are constructed;
                    // a busy day holds hundreds of transcriptions.
                    LazyVStack(alignment: .leading, spacing: Spacing.sm) {
                        ForEach(viewModel.groupedTranscriptions, id: \.id) { group in
                            let isExpanded = viewModel.expandedGroups.contains(group.id)

                            // Collapsible day header
                            Button {
                                withAnimation(Animations.hoverFade) {
                                    viewModel.toggleGroup(group.id)
                                }
                            } label: {
                                HStack(spacing: Spacing.xs) {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(ColorTokens.textTertiary)
                                        .rotationEffect(isExpanded ? .degrees(90) : .zero)
                                        .animation(Animations.hoverFade, value: isExpanded)

                                    Text(group.title)
                                        .font(Typography.headline)
                                        .foregroundStyle(ColorTokens.textPrimary)
                                    Text("\(group.totalCount)")
                                        .font(Typography.caption)
                                        .foregroundStyle(settings.accentUITint)
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.top, group.id == viewModel.groupedTranscriptions.first?.id ? 0 : Spacing.xl - Spacing.sm)

                            if isExpanded {
                                if group.isLoading && group.records.isEmpty {
                                    HStack(spacing: Spacing.xs) {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("Loading…")
                                            .font(Typography.caption)
                                            .foregroundStyle(ColorTokens.textTertiary)
                                    }
                                    .padding(.vertical, Spacing.sm)
                                } else {
                                    ForEach(group.records, id: \.persistentModelID) { record in
                                        TranscriptRowView(
                                            appName: record.appName,
                                            appBundleID: record.appBundleID,
                                            timestamp: record.timestamp,
                                            preview: record.processedText,
                                            rawText: record.rawText,
                                            correctionCount: record.correctionCount
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.lg)
            .padding(.bottom, Spacing.lg)
        }
        .navigationTitle("Home")
        .onWindowVisibilityChange { visible in
            let wasVisible = isWindowVisible
            isWindowVisible = visible
            if visible && !wasVisible {
                Task { await viewModel.loadDataIfNeeded() }
            }
        }
        .task { await viewModel.loadDataIfNeeded() }
        .onChange(of: viewModel.transcriptionVersion) {
            guard isWindowVisible else { return }
            Task { await viewModel.handleTranscriptionCompleted() }
        }
        .onAppear { appeared = true }
    }

    private var hotkeyLabel: String {
        HotkeyDisplayHelper.displayName(
            keyCode: settings.effectiveHotkeyCode,
            modifiers: NSEvent.ModifierFlags(rawValue: UInt(settings.effectiveHotkeyModifiers))
        )
    }

}

// MARK: - Stat Pill

private struct StatPill: View {
    @Environment(SettingsManager.self) private var settings
    let value: String
    let label: String

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Text(value)
                .font(Typography.headline)
                .foregroundStyle(settings.accentUITint)
            Text(label)
                .font(Typography.callout)
                .foregroundStyle(ColorTokens.textTertiary)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .interactiveCard()
    }

}

// MARK: - Hover Surface Modifier

private struct HoverBrightnessModifier: ViewModifier {
    let cornerRadius: CGFloat
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .overlay(
                Color.primary
                    .opacity(isHovered ? 0.03 : 0)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                    .allowsHitTesting(false)
            )
            .animation(Animations.hoverFade, value: isHovered)
            .onHover { isHovered = $0 }
    }
}

extension View {
    func hoverBrightness(cornerRadius: CGFloat = CornerRadius.card) -> some View {
        modifier(HoverBrightnessModifier(cornerRadius: cornerRadius))
    }
}
