import SwiftUI
import UIKit

enum AppearanceKey {
    static let liquidGlass = "prism.ui.liquidGlass"
    static let theme = "prism.ui.theme"
    static let accent = "prism.ui.accent"
    static let cornerRadius = "prism.ui.cornerRadius"
    static let compact = "prism.ui.compact"
    static let developer = "prism.ui.showDeveloper"

    static let defaultAccent = "#6E6BFF"
    static let defaultRadius = 22.0
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanHexInt64(&value)
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: 1
        )
    }

    private var rgb: (red: Double, green: Double, blue: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func clamp(_ v: CGFloat) -> Double { Double(min(max(v, 0), 1)) }
        return (clamp(r), clamp(g), clamp(b))
    }

    var hexString: String {
        let c = rgb
        return String(format: "#%02X%02X%02X",
                      Int((c.red * 255).rounded()),
                      Int((c.green * 255).rounded()),
                      Int((c.blue * 255).rounded()))
    }

    /// Black or white, whichever reads better on top of this color.
    var readableForeground: Color {
        let c = rgb
        return (0.299 * c.red + 0.587 * c.green + 0.114 * c.blue) > 0.65 ? Color.black : Color.white
    }
}

private struct PrismAccentKey: EnvironmentKey {
    static let defaultValue = Color(hex: AppearanceKey.defaultAccent)
}

extension EnvironmentValues {
    var prismAccent: Color {
        get { self[PrismAccentKey.self] }
        set { self[PrismAccentKey.self] = newValue }
    }
}

/// Applies the user's theme and accent. Use at the root and on every sheet.
struct PrismAppearanceModifier: ViewModifier {
    @AppStorage(AppearanceKey.theme) var theme = AppTheme.system.rawValue
    @AppStorage(AppearanceKey.accent) var accentHex = AppearanceKey.defaultAccent

    func body(content: Content) -> some View {
        let accent = Color(hex: accentHex)
        content
            .tint(accent)
            .environment(\.prismAccent, accent)
            .preferredColorScheme(AppTheme(rawValue: theme)?.colorScheme)
    }
}

struct PrismGlassModifier: ViewModifier {
    @AppStorage(AppearanceKey.liquidGlass) var liquidGlass = true
    @AppStorage(AppearanceKey.cornerRadius) var cornerRadius = AppearanceKey.defaultRadius
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @Environment(\.prismAccent) var accent

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if liquidGlass && !reduceTransparency {
            glass(content, shape: shape)
        } else {
            content
                .background(Color(.secondarySystemGroupedBackground), in: shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        }
    }

    @ViewBuilder
    private func glass(_ content: Content, shape: RoundedRectangle) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            materialGlass(content, shape: shape)
        }
        #else
        materialGlass(content, shape: shape)
        #endif
    }

    private func materialGlass(_ content: Content, shape: RoundedRectangle) -> some View {
        content
            .background(.ultraThinMaterial, in: shape)
            .overlay(
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.55), Color.white.opacity(0.08), accent.opacity(0.45)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 8)
    }
}

extension View {
    func prismGlass() -> some View { modifier(PrismGlassModifier()) }
    func prismAppearance() -> some View { modifier(PrismAppearanceModifier()) }

    /// Soft filled background for text fields and rows inside a card.
    func prismField() -> some View {
        padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct GlassCard<Content: View>: View {
    let title: String?
    let icon: String?
    let content: Content
    @AppStorage(AppearanceKey.compact) var compact = false
    @Environment(\.prismAccent) var accent

    init(_ title: String? = nil, icon: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            if let title {
                HStack(spacing: 8) {
                    if let icon {
                        Image(systemName: icon).foregroundStyle(accent)
                    }
                    Text(title).font(.headline)
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compact ? 12 : 18)
        .prismGlass()
    }
}

struct PrismBackground: View {
    @AppStorage(AppearanceKey.liquidGlass) var liquidGlass = true
    @Environment(\.prismAccent) var accent

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
            if liquidGlass {
                GeometryReader { proxy in
                    let size = proxy.size
                    ZStack {
                        glow(accent, diameter: size.width * 1.1)
                            .position(x: size.width * 0.1, y: size.height * 0.08)
                        glow(Color.cyan, diameter: size.width * 0.9)
                            .position(x: size.width * 1.0, y: size.height * 0.45)
                        glow(Color.pink, diameter: size.width * 0.9)
                            .position(x: size.width * 0.15, y: size.height * 0.95)
                    }
                }
            }
        }
        .ignoresSafeArea()
    }

    private func glow(_ color: Color, diameter: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color.opacity(0.38), color.opacity(0)],
                                 center: .center, startRadius: 0, endRadius: diameter / 2))
            .frame(width: diameter, height: diameter)
    }
}

struct PrismButtonStyle: ButtonStyle {
    @Environment(\.prismAccent) var accent
    @Environment(\.isEnabled) var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(accent.readableForeground)
            .padding(.vertical, 13)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .background(accent.gradient, in: Capsule())
            .shadow(color: accent.opacity(0.4), radius: 12, x: 0, y: 6)
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}
