import SwiftUI
import AppKit

enum MonoAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "시스템"
        case .light: return "라이트"
        case .dark: return "다크"
        }
    }

    var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    var next: MonoAppearance {
        switch self {
        case .system: return .light
        case .light: return .dark
        case .dark: return .system
        }
    }
}

/// Pure achromatic (무채색) adaptive color system for DocStudio PDF Editor.
/// Every token has 0% chroma so the entire app stays strictly monochrome in both Light and Dark appearances.
enum MonoTheme {
    private static func adaptive(lightWhite: CGFloat, darkWhite: CGFloat, alpha: CGFloat = 1.0) -> Color {
        let ns = NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(white: isDark ? darkWhite : lightWhite, alpha: alpha)
        }
        return Color(nsColor: ns)
    }

    // Surfaces
    static let canvasDesk     = adaptive(lightWhite: 0.89, darkWhite: 0.09)
    static let surfaceWindow  = adaptive(lightWhite: 0.96, darkWhite: 0.13)
    static let surfacePanel   = adaptive(lightWhite: 0.94, darkWhite: 0.15)
    static let surfaceCard    = adaptive(lightWhite: 1.00, darkWhite: 0.19)
    static let surfaceControl = adaptive(lightWhite: 0.91, darkWhite: 0.23)

    // Borders & dividers
    static let borderSubtle   = adaptive(lightWhite: 0.82, darkWhite: 0.26)
    static let borderMedium   = adaptive(lightWhite: 0.68, darkWhite: 0.38)
    static let borderStrong   = adaptive(lightWhite: 0.14, darkWhite: 0.88)

    // Ink / text
    static let inkPrimary     = adaptive(lightWhite: 0.10, darkWhite: 0.94)
    static let inkSecondary   = adaptive(lightWhite: 0.40, darkWhite: 0.64)
    static let inkTertiary    = adaptive(lightWhite: 0.56, darkWhite: 0.48)

    // Monochrome accents (replaces system blue everywhere)
    static let accentSolid      = adaptive(lightWhite: 0.12, darkWhite: 0.90)
    static let accentForeground = adaptive(lightWhite: 0.98, darkWhite: 0.10)
    static let accentSoft       = adaptive(lightWhite: 0.00, darkWhite: 1.00, alpha: 0.08)
    static let accentHover      = adaptive(lightWhite: 0.00, darkWhite: 1.00, alpha: 0.05)

    // App mark gradient
    static let markTop    = adaptive(lightWhite: 0.18, darkWhite: 0.26)
    static let markBottom = adaptive(lightWhite: 0.07, darkWhite: 0.14)
}

/// High-contrast monochrome primary button style (solid charcoal in Light, crisp light-gray in Dark).
struct MonoPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .foregroundStyle(MonoTheme.accentForeground)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(MonoTheme.accentSolid.opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1.0) : 0.35))
            )
    }
}

/// Subtle achromatic secondary button style with crisp hairline border.
struct MonoSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.medium))
            .foregroundStyle(isEnabled ? MonoTheme.inkPrimary : MonoTheme.inkTertiary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(configuration.isPressed ? MonoTheme.surfaceControl : MonoTheme.surfaceCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(MonoTheme.borderSubtle, lineWidth: 1)
            )
    }
}

/// Clean monochrome card container for inspector sections.
struct MonoSectionBox<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(MonoTheme.inkSecondary)

            VStack(alignment: .leading, spacing: 8) {
                content()
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(MonoTheme.surfaceCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(MonoTheme.borderSubtle, lineWidth: 1)
            )
        }
    }
}
