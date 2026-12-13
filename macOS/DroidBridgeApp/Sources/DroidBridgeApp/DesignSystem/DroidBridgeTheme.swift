import AppKit
import SwiftUI

public enum AppearancePreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case dark
    case system
    case light

    public static let storageKey = "com.droidbridge.macos.appearancePreference"
    public static let defaultValue: AppearancePreference = .dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .dark:
            return "Dark (Default)"
        case .system:
            return "System"
        case .light:
            return "Light"
        }
    }

    public var preferredColorScheme: ColorScheme? {
        switch self {
        case .dark:
            return .dark
        case .system:
            return nil
        case .light:
            return .light
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .dark:
            return NSAppearance(named: .darkAqua)
        case .system:
            return nil
        case .light:
            return NSAppearance(named: .aqua)
        }
    }
}

public struct DroidBridgePalette: Equatable, Sendable {
    public let background: Color
    public let surface: Color
    public let navigationSurface: Color
    public let elevatedSurface: Color
    public let primaryAccent: Color
    public let onPrimary: Color
    public let primaryText: Color
    public let secondaryText: Color
    public let tertiaryText: Color
    public let border: Color
    public let selectedSurface: Color
    public let disabledSurface: Color
    public let disabledText: Color
    public let progressTrack: Color
    public let mutedGold: Color
    public let success: Color
    public let warning: Color
    public let error: Color

    /// Mandatory Production Dark Palette (Specification v1.0)
    public static let dark = DroidBridgePalette(
        background: Color(hex: 0x191B18),
        surface: Color(hex: 0x282B24),
        navigationSurface: Color(hex: 0x131512),
        elevatedSurface: Color(hex: 0x30342B),
        primaryAccent: Color(hex: 0xC2CB9C),
        onPrimary: Color(hex: 0x191B18),
        primaryText: Color(hex: 0xEEEBDD),
        secondaryText: Color(hex: 0xB0B2A6),
        tertiaryText: Color(hex: 0x858A7E),
        border: Color(hex: 0x393D34),
        selectedSurface: Color(hex: 0x363D2E),
        disabledSurface: Color(hex: 0x292C26),
        disabledText: Color(hex: 0x777B71),
        progressTrack: Color(hex: 0x34392F),
        mutedGold: Color(hex: 0xC8A675),
        success: Color(hex: 0x8DBB87),
        warning: Color(hex: 0xD4B078),
        error: Color(hex: 0xD98680)
    )

    /// Approved Light Palette with WCAG-AA contrast-checked semantic tokens
    public static let light = DroidBridgePalette(
        background: Color(hex: 0xF4F3EB),
        surface: Color(hex: 0xE9EBE1),
        navigationSurface: Color(hex: 0xE2E5DA),
        elevatedSurface: Color(hex: 0xF7F7EF),
        primaryAccent: Color(hex: 0x505E38),
        onPrimary: Color(hex: 0xF7F7EF),
        primaryText: Color(hex: 0x24271F),
        secondaryText: Color(hex: 0x606557),
        tertiaryText: Color(hex: 0x696E5F),
        border: Color(hex: 0xCDD1C3),
        selectedSurface: Color(hex: 0xDCE2CE),
        disabledSurface: Color(hex: 0xE2E4DB),
        disabledText: Color(hex: 0x7A7F71),
        progressTrack: Color(hex: 0xD5DACB),
        mutedGold: Color(hex: 0x8F6B36),
        success: Color(hex: 0x396836),
        warning: Color(hex: 0x875D20),
        error: Color(hex: 0xA4403A)
    )

    public static func forColorScheme(_ scheme: ColorScheme) -> DroidBridgePalette {
        scheme == .light ? .light : .dark
    }
}

public enum DroidBridgeSpacing {
    public static let xxs: CGFloat = 4
    public static let xs: CGFloat = 8
    public static let sm: CGFloat = 12
    public static let md: CGFloat = 16
    public static let lg: CGFloat = 24
    public static let xl: CGFloat = 32
}

public enum DroidBridgeRadius {
    public static let control: CGFloat = 6
    public static let panel: CGFloat = 8
    public static let card: CGFloat = 10
}

public enum DroidBridgeHexTokens {
    public static let darkHexMap: [String: UInt32] = [
        "Background": 0x191B18,
        "Surface": 0x282B24,
        "Navigation Surface": 0x131512,
        "Elevated Surface": 0x30342B,
        "Primary Accent": 0xC2CB9C,
        "On Primary": 0x191B18,
        "Primary Text": 0xEEEBDD,
        "Secondary Text": 0xB0B2A6,
        "Tertiary Text": 0x858A7E,
        "Border / Divider": 0x393D34,
        "Selected Surface": 0x363D2E,
        "Disabled Surface": 0x292C26,
        "Disabled Text": 0x777B71,
        "Progress Track": 0x34392F,
        "Muted Gold": 0xC8A675,
        "Success": 0x8DBB87,
        "Warning": 0xD4B078,
        "Error": 0xD98680
    ]

    public static let lightHexMap: [String: UInt32] = [
        "Background": 0xF4F3EB,
        "Surface": 0xE9EBE1,
        "Navigation Surface": 0xE2E5DA,
        "Primary Accent": 0x505E38,
        "On Primary": 0xF7F7EF,
        "Primary Text": 0x24271F,
        "Secondary Text": 0x606557,
        "Border": 0xCDD1C3
    ]
}

public extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}

private struct DroidBridgePaletteKey: EnvironmentKey {
    static let defaultValue: DroidBridgePalette = .dark
}

public extension EnvironmentValues {
    var dbPalette: DroidBridgePalette {
        get { self[DroidBridgePaletteKey.self] }
        set { self[DroidBridgePaletteKey.self] = newValue }
    }
}

public struct DroidBridgePrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dbPalette) private var palette

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .foregroundStyle(isEnabled ? palette.onPrimary : palette.disabledText)
            .padding(.horizontal, DroidBridgeSpacing.sm)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                    .fill(
                        isEnabled
                            ? (configuration.isPressed ? palette.primaryAccent.opacity(0.86) : palette.primaryAccent)
                            : palette.disabledSurface
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                    .stroke(isEnabled ? Color.clear : palette.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous))
    }
}

public struct DroidBridgeSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dbPalette) private var palette

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .foregroundStyle(isEnabled ? palette.primaryText : palette.disabledText)
            .padding(.horizontal, DroidBridgeSpacing.sm)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                    .fill(
                        isEnabled
                            ? (configuration.isPressed ? palette.selectedSurface : palette.elevatedSurface)
                            : palette.disabledSurface
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                    .stroke(palette.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous))
    }
}

public struct DroidBridgeLinearProgressView: View {
    public let fractionCompleted: Double
    @Environment(\.dbPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(fractionCompleted: Double) {
        self.fractionCompleted = min(1.0, max(0.0, fractionCompleted))
    }

    public var body: some View {
        GeometryReader { proxy in
            let width = max(0, proxy.size.width)
            let fillWidth = width * CGFloat(fractionCompleted)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(palette.progressTrack)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(palette.primaryAccent)
                    .frame(width: fillWidth)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: fractionCompleted)
            }
        }
        .frame(height: 6)
        .accessibilityValue(Text("\(Int((fractionCompleted * 100).rounded())) percent"))
    }
}
