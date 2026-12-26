import SwiftUI

/// Color extension supporting hexadecimal integer and string initialization.
public extension Color {
    /// Creates a `Color` from a 24-bit RGB hex value (e.g. `0x121415`) and optional alpha.
    init(hex: UInt, alpha: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    /// Creates a `Color` from a hex string such as `"#121415"`, `"121415"`, or `"#121415CC"`.
    init(hex: String) {
        let sanitized = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")

        var value: UInt64 = 0
        Scanner(string: sanitized).scanHexInt64(&value)

        switch sanitized.count {
        case 8:
            let red = Double((value >> 24) & 0xFF) / 255.0
            let green = Double((value >> 16) & 0xFF) / 255.0
            let blue = Double((value >> 8) & 0xFF) / 255.0
            let alpha = Double(value & 0xFF) / 255.0
            self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
        case 6:
            self.init(hex: UInt(value), alpha: 1.0)
        default:
            self.init(.sRGB, red: 0, green: 0, blue: 0, opacity: 1)
        }
    }
}

/// Complete Quiet Room v2 color palette definition.
/// Structured to support both Dark (Stage 1 primary) and Daylight Room Light (Stage 2 placeholder).
public struct HushPalette: Sendable {
    public let bgCanvas: Color
    public let bgSidebarFallback: Color
    public let bgSurface: Color
    public let bgSurfaceHover: Color
    public let bgSurfacePressed: Color
    public let bgRowPressed: Color
    public let bgChromeGlass: Color

    public let borderHairline: Color
    public let borderStrong: Color

    public let textPrimary: Color
    public let textSecondary: Color
    public let textTertiary: Color

    public let accentPrimary: Color
    public let accentPrimaryHover: Color
    public let accentPrimaryPressed: Color
    public let accentOnFill: Color
    public let accentSubtleBg: Color

    public let statusWarning: Color
    public let statusError: Color

    public let artworkPlaceholder: Color

    public init(
        bgCanvas: Color,
        bgSidebarFallback: Color,
        bgSurface: Color,
        bgSurfaceHover: Color,
        bgSurfacePressed: Color,
        bgRowPressed: Color,
        bgChromeGlass: Color,
        borderHairline: Color,
        borderStrong: Color,
        textPrimary: Color,
        textSecondary: Color,
        textTertiary: Color,
        accentPrimary: Color,
        accentPrimaryHover: Color,
        accentPrimaryPressed: Color,
        accentOnFill: Color,
        accentSubtleBg: Color,
        statusWarning: Color,
        statusError: Color,
        artworkPlaceholder: Color
    ) {
        self.bgCanvas = bgCanvas
        self.bgSidebarFallback = bgSidebarFallback
        self.bgSurface = bgSurface
        self.bgSurfaceHover = bgSurfaceHover
        self.bgSurfacePressed = bgSurfacePressed
        self.bgRowPressed = bgRowPressed
        self.bgChromeGlass = bgChromeGlass
        self.borderHairline = borderHairline
        self.borderStrong = borderStrong
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.textTertiary = textTertiary
        self.accentPrimary = accentPrimary
        self.accentPrimaryHover = accentPrimaryHover
        self.accentPrimaryPressed = accentPrimaryPressed
        self.accentOnFill = accentOnFill
        self.accentSubtleBg = accentSubtleBg
        self.statusWarning = statusWarning
        self.statusError = statusError
        self.artworkPlaceholder = artworkPlaceholder
    }

    /// Quiet Room v2 Dark palette (Stage 1 MVP default).
    public static let dark = HushPalette(
        bgCanvas: Color(hex: 0x121415),
        bgSidebarFallback: Color(hex: 0x0E1011),
        bgSurface: Color(hex: 0x1A1C1E),
        bgSurfaceHover: Color(hex: 0x222528),
        bgSurfacePressed: Color(hex: 0x2A2E32),
        bgRowPressed: Color(hex: 0x282C30),
        bgChromeGlass: Color(.sRGB, red: 22.0 / 255.0, green: 24.0 / 255.0, blue: 26.0 / 255.0, opacity: 0.82),
        borderHairline: Color.white.opacity(0.08),
        borderStrong: Color.white.opacity(0.14),
        textPrimary: Color(hex: 0xECEEEF),
        textSecondary: Color(hex: 0xA2A8AE),
        textTertiary: Color(hex: 0x848B92),
        accentPrimary: Color(hex: 0x8EB4D0),
        accentPrimaryHover: Color(hex: 0x9BBFD9),
        accentPrimaryPressed: Color(hex: 0x7FA1BA),
        accentOnFill: Color(hex: 0x0B1720),
        accentSubtleBg: Color(.sRGB, red: 142.0 / 255.0, green: 180.0 / 255.0, blue: 208.0 / 255.0, opacity: 0.14),
        statusWarning: Color(hex: 0xD4A359),
        statusError: Color(hex: 0xE07A7A),
        artworkPlaceholder: Color(hex: 0x1A1C1E)
    )

    /// Daylight Room Light palette placeholder reserved for Stage 2.
    public static let light = HushPalette(
        bgCanvas: Color(hex: 0xF4F4F2),
        bgSidebarFallback: Color(hex: 0xEAEAE7),
        bgSurface: Color(hex: 0xFFFFFF),
        bgSurfaceHover: Color(hex: 0xE8E8E5),
        bgSurfacePressed: Color(hex: 0xDCDCD9),
        bgRowPressed: Color(hex: 0xDFDFDC),
        bgChromeGlass: Color(.sRGB, red: 244.0 / 255.0, green: 244.0 / 255.0, blue: 242.0 / 255.0, opacity: 0.84),
        borderHairline: Color.black.opacity(0.08),
        borderStrong: Color.black.opacity(0.15),
        textPrimary: Color(hex: 0x16181A),
        textSecondary: Color(hex: 0x52585E),
        textTertiary: Color(hex: 0x666D74),
        accentPrimary: Color(hex: 0x355C77),
        accentPrimaryHover: Color(hex: 0x2D4F67),
        accentPrimaryPressed: Color(hex: 0x254257),
        accentOnFill: Color(hex: 0xFFFFFF),
        accentSubtleBg: Color(.sRGB, red: 53.0 / 255.0, green: 92.0 / 255.0, blue: 119.0 / 255.0, opacity: 0.11),
        statusWarning: Color(hex: 0x9A6B1E),
        statusError: Color(hex: 0xB83232),
        artworkPlaceholder: Color(hex: 0xE4E4E1)
    )
}

/// Active Dark-first Quiet Room v2 color tokens (WCAG AA verified).
public enum HushColors {
    public static let bgCanvas = HushPalette.dark.bgCanvas
    public static let bgSidebarFallback = HushPalette.dark.bgSidebarFallback
    public static let bgSurface = HushPalette.dark.bgSurface
    public static let bgSurfaceHover = HushPalette.dark.bgSurfaceHover
    public static let bgSurfacePressed = HushPalette.dark.bgSurfacePressed
    public static let bgRowPressed = HushPalette.dark.bgRowPressed
    public static let bgChromeGlass = HushPalette.dark.bgChromeGlass

    public static let borderHairline = HushPalette.dark.borderHairline
    public static let borderStrong = HushPalette.dark.borderStrong

    public static let textPrimary = HushPalette.dark.textPrimary
    public static let textSecondary = HushPalette.dark.textSecondary
    public static let textTertiary = HushPalette.dark.textTertiary

    public static let accentPrimary = HushPalette.dark.accentPrimary
    public static let accentPrimaryHover = HushPalette.dark.accentPrimaryHover
    public static let accentPrimaryPressed = HushPalette.dark.accentPrimaryPressed
    public static let accentOnFill = HushPalette.dark.accentOnFill
    public static let accentSubtleBg = HushPalette.dark.accentSubtleBg

    public static let statusWarning = HushPalette.dark.statusWarning
    public static let statusError = HushPalette.dark.statusError

    public static let artworkPlaceholder = HushPalette.dark.artworkPlaceholder

    /// Quiet inline banner surface for skipped/unreadable files (SPEC Section 3.12).
    public static let bannerSurface = Color(hex: 0x1E2022)
    public static let statusErrorBorder = Color(.sRGB, red: 224.0 / 255.0, green: 122.0 / 255.0, blue: 122.0 / 255.0, opacity: 0.35)
    public static let focusPlayFill = Color.white.opacity(0.10)
}

/// Structural layout constants from Quiet Room v2 SPEC.
public enum HushLayout {
    public static let gridStep: CGFloat = 8
    public static let microStep: CGFloat = 4

    public static let contentHorizontalPadding: CGFloat = 28
    public static let gridColumnSpacing: CGFloat = 24
    public static let gridRowSpacing: CGFloat = 28
    public static let sectionSpacing: CGFloat = 32

    public static let controlCornerRadius: CGFloat = 8
    public static let popoverCornerRadius: CGFloat = 10
    public static let badgeCornerRadius: CGFloat = 6

    public static let toolbarHeight: CGFloat = 52
    public static let miniPlayerHeight: CGFloat = 76
    public static let sidebarDefaultWidth: CGFloat = 220
    public static let sidebarMinWidth: CGFloat = 200
    public static let sidebarMaxWidth: CGFloat = 260
    public static let sidebarAutoCollapseWidth: CGFloat = 860
    public static let albumDetailMaxWidth: CGFloat = 920
    public static let queuePanelWidth: CGFloat = 340
}
