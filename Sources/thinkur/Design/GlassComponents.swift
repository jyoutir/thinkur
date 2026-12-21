import SwiftUI

// MARK: - Interactive Card

struct InteractiveCard: ViewModifier {
    @Environment(SettingsManager.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = CornerRadius.card

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(settings.accentUITint.opacity(colorScheme == .dark ? 0.2 : 0.4), lineWidth: 1)
                )
        } else {
            content
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(settings.accentUITint.opacity(colorScheme == .dark ? 0.2 : 0.4), lineWidth: 1)
                )
        }
    }
}

extension View {
    func interactiveCard(cornerRadius: CGFloat = CornerRadius.card) -> some View {
        modifier(InteractiveCard(cornerRadius: cornerRadius))
    }
}

// MARK: - Lightweight Row Card Surface

/// Flat, low-cost card surface for repeating list rows. Avoids per-row Liquid Glass
/// and offscreen Core Animation filter passes while matching Thinkur's card tokens.
struct RowCardSurface: ViewModifier {
    @Environment(SettingsManager.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = CornerRadius.card
    var isHovered: Bool = false

    private var fillColor: Color {
        if colorScheme == .dark {
            return Color(hex: "1C1C1E", opacity: isHovered ? 0.78 : 0.6)
        } else {
            return Color(hex: "FFFFFF", opacity: isHovered ? 0.88 : 0.68)
        }
    }

    private var borderOpacity: Double {
        if colorScheme == .dark {
            return isHovered ? 0.28 : 0.16
        } else {
            return isHovered ? 0.42 : 0.24
        }
    }

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(fillColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(settings.accentUITint.opacity(borderOpacity), lineWidth: 1)
            )
    }
}

extension View {
    func rowCardSurface(cornerRadius: CGFloat = CornerRadius.card, isHovered: Bool = false) -> some View {
        modifier(RowCardSurface(cornerRadius: cornerRadius, isHovered: isHovered))
    }
}

// MARK: - Material Clear

struct MaterialClear: ViewModifier {
    var cornerRadius: CGFloat = CornerRadius.card

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content
                .glassEffect(.clear, in: .rect(cornerRadius: cornerRadius))
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
        }
    }
}

extension View {
    func materialClear(cornerRadius: CGFloat = CornerRadius.card) -> some View {
        modifier(MaterialClear(cornerRadius: cornerRadius))
    }
}

// MARK: - Material Capsule

struct MaterialCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content
                .glassEffect(.regular, in: .capsule)
        } else {
            content
                .background(.regularMaterial, in: Capsule())
        }
    }
}

extension View {
    func materialCapsule() -> some View {
        modifier(MaterialCapsule())
    }
}

// MARK: - Glass Empty State

struct GlassEmptyState: View {
    @Environment(SettingsManager.self) private var settings
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: Spacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 40))
                .foregroundStyle(settings.accentUITint.opacity(0.3))

            Text(title)
                .font(Typography.headline)
                .foregroundStyle(ColorTokens.textSecondary)

            Text(subtitle)
                .font(Typography.caption)
                .foregroundStyle(ColorTokens.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.xl)
        .materialClear()
    }
}
