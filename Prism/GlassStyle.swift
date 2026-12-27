import SwiftUI
import UIKit

enum AppearanceKey {
    static let liquidGlass = "prism.ui.liquidGlass"
    static let theme = "prism.ui.theme"
    static let accent = "prism.ui.accent"
    static let cornerRadius = "prism.ui.cornerRadius"
    static let compact = "prism.ui.compact"
    static let developer = "prism.ui.showDeveloper"

    static let defaultAccent = "mono"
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
    /// White in dark mode, black in light mode.
    static let prismMono = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .white : .black })

    init(accent: String) {
        if accent == AppearanceKey.defaultAccent {
            self = Color.prismMono
        } else {
            self.init(hex: accent)
        }
    }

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
    static let defaultValue = Color.prismMono
}

private struct PrismOnAccentKey: EnvironmentKey {
    static let defaultValue = Color(uiColor: .systemBackground)
}

extension EnvironmentValues {
    var prismAccent: Color {
        get { self[PrismAccentKey.self] }
        set { self[PrismAccentKey.self] = newValue }
    }

    /// Text and icons drawn on top of the accent.
    var prismOnAccent: Color {
        get { self[PrismOnAccentKey.self] }
        set { self[PrismOnAccentKey.self] = newValue }
    }
}

/// Applies the user's theme and accent. Use at the root and on every sheet.
struct PrismAppearanceModifier: ViewModifier {
    @AppStorage(AppearanceKey.theme) var theme = AppTheme.system.rawValue
    @AppStorage(AppearanceKey.accent) var accentHex = AppearanceKey.defaultAccent

    func body(content: Content) -> some View {
        let accent = Color(accent: accentHex)
        let mono = accentHex == AppearanceKey.defaultAccent
        content
            .tint(accent)
            .environment(\.prismAccent, accent)
            .environment(\.prismOnAccent, mono ? Color(uiColor: .systemBackground) : accent.readableForeground)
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
                            colors: [Color.white.opacity(0.5), Color.white.opacity(0.06), Color.white.opacity(0.22)],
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

/// A white tint would hide the switch knob, so monochrome switches are grey.
struct PrismToggleTint: ViewModifier {
    @AppStorage(AppearanceKey.accent) var accentHex = AppearanceKey.defaultAccent

    func body(content: Content) -> some View {
        content.tint(accentHex == AppearanceKey.defaultAccent ? Color(uiColor: .systemGray) : Color(hex: accentHex))
    }
}

/// Floating round control: real Liquid Glass on iOS 26, material before it.
struct PrismCircleGlass: ViewModifier {
    @AppStorage(AppearanceKey.liquidGlass) var liquidGlass = true

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), liquidGlass {
            content.glassEffect(.regular.interactive(), in: Circle())
        } else {
            content.background(.regularMaterial, in: Circle())
        }
        #else
        content.background(.regularMaterial, in: Circle())
        #endif
    }
}

extension View {
    func prismToggle() -> some View { modifier(PrismToggleTint()) }
    func prismCircleGlass() -> some View { modifier(PrismCircleGlass()) }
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
    /// In the compact layout, titled cards stay closed until tapped, and remember it.
    @AppStorage var open: Bool

    /// False for a card that should never close.
    let folding: Bool

    init(_ title: String? = nil, icon: String? = nil, folding: Bool = true,
         @ViewBuilder content: () -> Content) {
        self.folding = folding
        self.title = title
        self.icon = icon
        self.content = content()
        _open = AppStorage(wrappedValue: false, GlassCardIcon.openKey(title ?? ""))
    }

    private var folds: Bool { compact && folding && title != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            if let title {
                if folds {
                    Button {
                        withAnimation(.snappy) { open.toggle() }
                    } label: {
                        HStack(spacing: 8) {
                            heading(title)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(open ? 90 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(open ? "Open" : "Closed")
                } else {
                    heading(title)
                }
            }
            if !folds || open { content }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compact ? 12 : 18)
        .prismGlass()
    }

    private func heading(_ title: String) -> some View {
        HStack(spacing: 8) {
            if icon == GlassCardIcon.appTemplate {
                AppTemplateIcon()
                    .stroke(accent, lineWidth: 1.2)
                    .frame(width: 19, height: 19)
                    .accessibilityHidden(true)
            } else if let icon {
                Image(systemName: icon).foregroundStyle(accent)
            }
            Text(title).font(.headline)
        }
    }
}

struct PrismBackground: View {
    @AppStorage(AppearanceKey.liquidGlass) var liquidGlass = true

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
            if liquidGlass {
                GeometryReader { proxy in
                    let size = proxy.size
                    ZStack {
                        glow(Color.gray, diameter: size.width * 1.1)
                            .position(x: size.width * 0.1, y: size.height * 0.08)
                        glow(Color.primary.opacity(0.45), diameter: size.width * 0.9)
                            .position(x: size.width * 1.0, y: size.height * 0.45)
                        glow(Color.gray, diameter: size.width * 0.9)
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
    @Environment(\.prismOnAccent) var onAccent
    @Environment(\.isEnabled) var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(onAccent)
            .padding(.vertical, 13)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .background(accent.gradient, in: Capsule())
            .shadow(color: Color.black.opacity(0.25), radius: 10, x: 0, y: 5)
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

enum GlassCardIcon {
    static let appTemplate = "prism.appTemplate"

    /// Where the compact layout remembers that a card is open.
    static func openKey(_ title: String) -> String { "prism.open." + title }
}

/// The blank icon iOS shows for an app without one: a grid and two circles.
struct AppTemplateIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let box = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        var path = Path(roundedRect: box, cornerRadius: side * 0.23, style: .continuous)
        for part in [0.3, 0.7] {
            path.move(to: CGPoint(x: box.minX + side * part, y: box.minY))
            path.addLine(to: CGPoint(x: box.minX + side * part, y: box.maxY))
            path.move(to: CGPoint(x: box.minX, y: box.minY + side * part))
            path.addLine(to: CGPoint(x: box.maxX, y: box.minY + side * part))
        }
        for radius in [0.36, 0.2] {
            path.addEllipse(in: CGRect(x: box.midX - side * radius, y: box.midY - side * radius,
                                       width: side * radius * 2, height: side * radius * 2))
        }
        return path
    }
}

/// With Liquid Glass on this is iOS's own control, which lifts into a glass lens
/// while held. With it off, a flat one.
struct GlassSegmented<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value
    @AppStorage(AppearanceKey.liquidGlass) var liquidGlass = true
    @Namespace private var space
    @State private var width: CGFloat = 0

    init(options: [(Value, String)], selection: Binding<Value>) {
        self.options = options.map { (value: $0.0, label: $0.1) }
        _selection = selection
    }

    var body: some View {
        if liquidGlass {
            Picker("", selection: $selection) {
                ForEach(options, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        } else {
            flat
        }
    }

    private var flat: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                Button {
                    select(option.value)
                } label: {
                    Text(option.label)
                        .font(.subheadline.weight(selection == option.value ? .semibold : .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .contentShape(Capsule())
                        .background {
                            if selection == option.value {
                                pill.matchedGeometryEffect(id: "pill", in: space)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == option.value ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.08), in: Capsule())
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { width = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, value in width = value }
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 12).onChanged { drag in
                guard width > 0, abs(drag.translation.width) > abs(drag.translation.height) else { return }
                let index = Int(drag.location.x / width * CGFloat(options.count))
                select(options[min(max(index, 0), options.count - 1)].value)
            }
        )
    }

    private func select(_ value: Value) {
        guard value != selection else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.72)) { selection = value }
    }

    private var pill: some View {
        Capsule().fill(Color.primary.opacity(0.18))
    }
}

struct IconStylePicker: View {
    @Environment(DiscordSyncService.self) var syncService
    @AppStorage("prism.iconStyle") var iconStyle = "light"

    var body: some View {
        GlassSegmented(options: [("adaptive", "Adaptive"), ("light", "Light"), ("dark", "Dark")],
                       selection: Binding(
                        get: { iconStyle },
                        set: { value in
                            iconStyle = value
                            Task { await syncService.refreshAppearance() }
                        }))
    }
}

enum PresenceStatus: String, CaseIterable, Identifiable {
    case online, idle, dnd, invisible

    var id: String { rawValue }

    var label: String {
        switch self {
        case .online: return "Online"
        case .idle: return "Idle"
        case .dnd: return "Do Not Disturb"
        case .invisible: return "Invisible"
        }
    }
}

/// Discord's status marks, drawn from system symbols.
struct StatusDot: View {
    let status: PresenceStatus
    let ring: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .black))
            .foregroundStyle(color)
            .padding(2.5)
            .background(ring, in: Circle())
    }

    private var symbol: String {
        switch status {
        case .online: return "circle.fill"
        case .idle: return "moon.fill"
        case .dnd: return "minus.circle.fill"
        case .invisible: return "circle"
        }
    }

    private var color: Color {
        switch status {
        case .online: return Color(hex: "#23A55A")
        case .idle: return Color(hex: "#F0B232")
        case .dnd: return Color(hex: "#F23F43")
        case .invisible: return Color(hex: "#80848E")
        }
    }
}
