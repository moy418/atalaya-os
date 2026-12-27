import SwiftUI

// MARK: - Appearance (Settings: System, Light, Dark)

/// The Library follows this setting; a session on a computer's screen is always dark.
enum AppearanceSetting: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
    static let storageKey = "appearance"
}

// MARK: - Colors and background

enum LibraryStyle {
    static let accent = Color(red: 0.30, green: 0.45, blue: 0.98)
    static let online = Color(red: 0.20, green: 0.75, blue: 0.45)

    /// Tile behind a computer's glyph, tinted by its system.
    static func tile(_ kind: HostKind, _ scheme: ColorScheme) -> LinearGradient {
        let dark = scheme == .dark
        let colors: [Color]
        switch kind {
        case .mac:
            colors = dark ? [Color(white: 0.32), Color(white: 0.16)] : [Color(white: 0.98), Color(white: 0.86)]
        case .linux:
            colors = dark ? [Color(red: 0.20, green: 0.27, blue: 0.55), Color(red: 0.10, green: 0.13, blue: 0.32)]
                          : [Color(red: 0.88, green: 0.91, blue: 1.0), Color(red: 0.74, green: 0.80, blue: 0.98)]
        case .windows:
            colors = dark ? [Color(red: 0.10, green: 0.35, blue: 0.62), Color(red: 0.05, green: 0.18, blue: 0.38)]
                          : [Color(red: 0.86, green: 0.94, blue: 1.0), Color(red: 0.70, green: 0.85, blue: 0.98)]
        }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    static func glyphColor(_ kind: HostKind, _ scheme: ColorScheme) -> Color {
        switch kind {
        case .mac: scheme == .dark ? Color(white: 0.92) : Color(white: 0.35)
        case .linux: scheme == .dark ? Color(red: 0.72, green: 0.80, blue: 1.0) : OS.linux
        case .windows: scheme == .dark ? Color(red: 0.62, green: 0.84, blue: 1.0) : OS.windows
        }
    }
}

/// Soft blue sky in light mode, deep night blue in dark mode, with a glow from the bottom corner.
struct LibraryBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            LinearGradient(colors: scheme == .dark
                           ? [Color(red: 0.04, green: 0.06, blue: 0.16), Color(red: 0.07, green: 0.11, blue: 0.30), Color(red: 0.16, green: 0.20, blue: 0.55)]
                           : [Color(red: 0.86, green: 0.91, blue: 0.99), Color(red: 0.72, green: 0.81, blue: 0.97), Color(red: 0.55, green: 0.62, blue: 0.95)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [LibraryStyle.accent.opacity(scheme == .dark ? 0.55 : 0.45), .clear],
                           center: .bottomTrailing, startRadius: 10, endRadius: 560)
            RadialGradient(colors: [Color.purple.opacity(scheme == .dark ? 0.30 : 0.18), .clear],
                           center: .bottomLeading, startRadius: 10, endRadius: 420)
        }
        .ignoresSafeArea()
    }
}

/// Glass card used by the Library grid and lists.
struct GlassCard: ViewModifier {
    var radius: CGFloat = 24
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(scheme == .dark ? 0.12 : 0.55), lineWidth: 1))
            .shadow(color: Color.black.opacity(scheme == .dark ? 0.25 : 0.08), radius: 12, y: 6)
    }
}
extension View { func glassCard(radius: CGFloat = 24) -> some View { modifier(GlassCard(radius: radius)) } }

/// A computer's glyph on its tile, with the system logo in the corner.
struct MachineGlyph: View {
    let machine: Machine
    var size: CGFloat = 96
    var showsBadge = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(LibraryStyle.tile(machine.kind, scheme))
                .overlay {
                    Image(systemName: machine.glyph)
                        .font(.system(size: size * 0.46, weight: .light))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(LibraryStyle.glyphColor(machine.kind, scheme))
                }
            if showsBadge {
                OSLogo(kind: machine.kind)
                    .frame(width: size * 0.26, height: size * 0.26)
                    .padding(size * 0.07)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// "Tailscale first", "Local", or a warning when the chosen route has no address.
struct RouteLabel: View {
    let machine: Machine
    let available: Bool
    var body: some View {
        Label {
            Text(available ? machine.route.label : "No address")
        } icon: {
            Image(systemName: available ? machine.route.icon : "exclamationmark.triangle.fill")
        }
        .font(.caption)
        .foregroundStyle(available ? Color.secondary : Color.orange)
        .lineLimit(1)
    }
}
