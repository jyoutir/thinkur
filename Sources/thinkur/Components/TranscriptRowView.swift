import SwiftUI
import AppKit

struct TranscriptRowView: View {
    @Environment(SettingsManager.self) private var settings
    let appName: String
    let appBundleID: String
    let timestamp: Date
    let preview: String
    let rawText: String
    let correctionCount: Int

    @State private var copied = false
    @State private var isHovered = false
    @State private var showDiff = false
    @State private var computedDiff: AttributedString?

    private var hasDiff: Bool { correctionCount > 0 }
    private var canShowDetailedDiff: Bool {
        TextDiffBuilder.canComputeDetailedDiff(raw: rawText, processed: preview)
    }

    var body: some View {
        ZStack {
            // Normal content
            HStack(spacing: Spacing.sm) {
                AppIconView(bundleID: appBundleID, appName: appName, size: 36)

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(appName)
                            .font(Typography.body)
                            .foregroundStyle(ColorTokens.textPrimary)
                        Spacer()
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 12))
                            .foregroundStyle(ColorTokens.textTertiary)
                            .opacity(isHovered && !copied ? 1 : 0)
                        if correctionCount > 0 {
                            if canShowDetailedDiff {
                                Text("\(correctionCount)")
                                    .font(Typography.caption2)
                                    .foregroundStyle(settings.accentUITint)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(settings.accentUITint.opacity(0.12), in: Capsule())
                                    .onTapGesture {
                                        withAnimation(Animations.hoverFade) { showDiff.toggle() }
                                    }
                                    .help("Show or hide changes")
                            } else {
                                Text("\(correctionCount)")
                                    .font(Typography.caption2)
                                    .foregroundStyle(ColorTokens.textTertiary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(ColorTokens.border.opacity(0.2), in: Capsule())
                                    .help("Detailed diff unavailable for transcripts over \(TextDiffBuilder.maxDiffCharacterCount) characters")
                            }
                            Text("·")
                                .font(Typography.caption)
                                .foregroundStyle(ColorTokens.textTertiary)
                        }
                        Text(timestamp, format: .dateTime.hour().minute())
                            .font(Typography.caption)
                            .foregroundStyle(ColorTokens.textTertiary)
                    }
                    if showDiff,
                       let diff = computedDiff ?? DiffCache.shared.cachedDiff(raw: rawText, processed: preview) {
                        Text(diff)
                            .font(Typography.caption)
                            .foregroundStyle(ColorTokens.textSecondary)
                    } else {
                        Text(preview)
                            .font(Typography.caption)
                            .foregroundStyle(ColorTokens.textSecondary)
                    }
                }
            }
            .opacity(copied ? 0 : 1)

            // Copied overlay
            HStack(spacing: Spacing.xs) {
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(settings.accentUITint)
                Text("Copied to clipboard")
                    .font(Typography.body)
                    .foregroundStyle(ColorTokens.textPrimary)
            }
            .opacity(copied ? 1 : 0)
            .scaleEffect(copied ? 1 : 0.8)
        }
        .padding(.vertical, Spacing.xxs)
        .padding(Spacing.sm)
        .rowCardSurface(isHovered: isHovered)
        .contentShape(Rectangle())
        .onTapGesture { copyText() }
        .onHover { isHovered = $0 }
        .task(id: showDiff) {
            guard showDiff, canShowDetailedDiff else { return }
            if let cached = DiffCache.shared.cachedDiff(raw: rawText, processed: preview) {
                computedDiff = cached
                return
            }
            let diff = await DiffCache.shared.getDiffAsync(raw: rawText, processed: preview)
            guard !Task.isCancelled else { return }
            computedDiff = diff
        }
        .animation(.spring(duration: 0.4, bounce: 0.2), value: copied)
        .animation(Animations.hoverFade, value: isHovered)
    }

    private func copyText() {
        guard !copied else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(preview, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}
