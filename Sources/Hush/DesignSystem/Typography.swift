import SwiftUI

/// Quiet Room v2 typography tokens using strictly SF Pro and SF Mono.
public enum HushFont {
    /// 26pt Semibold SF Pro Display (tracking: -0.025em / -0.65pt) — Focus Mode track title.
    public static let focusTitle = Font.system(size: 26, weight: .semibold, design: .default)

    /// 28pt Semibold SF Pro Display (tracking: -0.02em / -0.56pt) — Screen and Album Page titles.
    public static let pageTitle = Font.system(size: 28, weight: .semibold, design: .default)

    /// 18pt Semibold SF Pro Display (tracking: -0.015em / -0.27pt) — Queue and section headings.
    public static let sectionTitle = Font.system(size: 18, weight: .semibold, design: .default)

    /// 14pt Medium SF Pro Text (tracking: -0.005em / -0.07pt) — Album card and tracklist titles.
    public static let uiTitle = Font.system(size: 14, weight: .medium, design: .default)

    /// 13pt Regular SF Pro Text (tracking: 0) — Artist names, sidebar items, metadata.
    public static let uiBody = Font.system(size: 13, weight: .regular, design: .default)

    /// 13pt Medium SF Pro Text (tracking: 0) — Mini-player track title, interactive labels.
    public static let uiBodyMedium = Font.system(size: 13, weight: .medium, design: .default)

    /// 11pt Semibold SF Pro Text (tracking: +0.06em / +0.66pt) — Uppercase sidebar and Queue section caps.
    public static let uiSectionCap = Font.system(size: 11, weight: .semibold, design: .default)

    /// 12pt Medium SF Mono with tabular figures (tracking: +0.01em / +0.12pt) — Timecodes and audio badges.
    public static let monoTech = Font.system(size: 12, weight: .medium, design: .monospaced).monospacedDigit()

    /// 21pt Medium SF Pro Text or New York (tracking: -0.01em / -0.21pt) — Focus Mode Lyrics canvas.
    public static func lyricsBody(style: LyricsFontStyle) -> Font {
        switch style {
        case .sfPro:
            return Font.system(size: 21, weight: .medium, design: .default)
        case .newYork:
            return Font.system(size: 21, weight: .medium, design: .serif)
        }
    }
}

/// Named Quiet Room v2 text styles combining font, tracking, and tabular numerals.
public enum HushTextStyle: Sendable {
    case focusTitle
    case pageTitle
    case sectionTitle
    case uiTitle
    case uiBody
    case uiBodyMedium
    case uiSectionCap
    case monoTech

    public var font: Font {
        switch self {
        case .focusTitle: return HushFont.focusTitle
        case .pageTitle: return HushFont.pageTitle
        case .sectionTitle: return HushFont.sectionTitle
        case .uiTitle: return HushFont.uiTitle
        case .uiBody: return HushFont.uiBody
        case .uiBodyMedium: return HushFont.uiBodyMedium
        case .uiSectionCap: return HushFont.uiSectionCap
        case .monoTech: return HushFont.monoTech
        }
    }

    public var tracking: CGFloat {
        switch self {
        case .focusTitle: return -0.65   // -0.025em @ 26pt
        case .pageTitle: return -0.56    // -0.020em @ 28pt
        case .sectionTitle: return -0.27 // -0.015em @ 18pt
        case .uiTitle: return -0.07      // -0.005em @ 14pt
        case .uiBody: return 0
        case .uiBodyMedium: return 0
        case .uiSectionCap: return 0.66  // +0.060em @ 11pt
        case .monoTech: return 0.12      // +0.010em @ 12pt
        }
    }

    public var usesTabularDigits: Bool {
        self == .monoTech
    }
}

private struct HushTextStyleModifier: ViewModifier {
    let style: HushTextStyle

    func body(content: Content) -> some View {
        if style.usesTabularDigits {
            content
                .font(style.font)
                .tracking(style.tracking)
                .monospacedDigit()
        } else {
            content
                .font(style.font)
                .tracking(style.tracking)
        }
    }
}

public extension View {
    /// Applies a Quiet Room v2 `HushTextStyle` (font, tracking, and tabular numerals where required).
    func hushTextStyle(_ style: HushTextStyle) -> some View {
        modifier(HushTextStyleModifier(style: style))
    }

    func hushFocusTitle() -> some View { hushTextStyle(.focusTitle) }
    func hushPageTitle() -> some View { hushTextStyle(.pageTitle) }
    func hushSectionTitle() -> some View { hushTextStyle(.sectionTitle) }
    func hushUITitle() -> some View { hushTextStyle(.uiTitle) }
    func hushUIBody() -> some View { hushTextStyle(.uiBody) }
    func hushUIBodyMedium() -> some View { hushTextStyle(.uiBodyMedium) }
    func hushUISectionCap() -> some View { hushTextStyle(.uiSectionCap) }
    func hushMonoTech() -> some View { hushTextStyle(.monoTech) }

    /// Applies SF Mono with tabular digits for numeric counters, track numbers, and timecodes.
    func hushMonoDigits(size: CGFloat = 12, weight: Font.Weight = .medium, tracking: CGFloat = 0.12) -> some View {
        font(.system(size: size, weight: weight, design: .monospaced).monospacedDigit())
            .tracking(tracking)
            .monospacedDigit()
    }
}

/// Deterministic formatting utilities for playback timecodes, album durations, and file sizes.
public enum TimeFormatting {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// Formats a playback duration into `"m:ss"` or `"h:mm:ss"` (e.g. `"2:14"`, `"1:02:05"`).
    public static func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "0:00" }
        let totalSeconds = max(0, Int(seconds.rounded(.down)))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", locale: posixLocale, hours, minutes, secs)
        }
        return String(format: "%d:%02d", locale: posixLocale, minutes, secs)
    }

    /// Formats remaining playback time with a leading minus sign (e.g. `"-2:21"`).
    public static func formatRemaining(current: TimeInterval, total: TimeInterval) -> String {
        guard current.isFinite, total.isFinite else { return "-0:00" }
        let clampedTotal = max(0, Int(total.rounded(.down)))
        let clampedCurrent = min(clampedTotal, max(0, Int(current.rounded(.down))))
        let remaining = max(0, clampedTotal - clampedCurrent)
        return "-\(formatTime(TimeInterval(remaining)))"
    }

    /// Formats total album duration in minutes and hours (e.g. `"57 min"`, `"1 hr 12 min"`).
    public static func formatAlbumDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0 min" }
        let totalMinutes = max(1, Int((seconds / 60.0).rounded()))
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60

        if hours > 0 && minutes > 0 {
            return "\(hours) hr \(minutes) min"
        } else if hours > 0 {
            return "\(hours) hr"
        }
        return "\(minutes) min"
    }

    /// Formats byte counts using decimal (base-1000) units matching macOS Finder (e.g. `"1.14 GB"`).
    public static func formatFileSize(_ bytes: Int64) -> String {
        let clamped = max(0, bytes)
        let value = Double(clamped)

        if clamped < 1_000 {
            return "\(clamped) B"
        } else if clamped < 1_000_000 {
            let kb = Int((value / 1_000.0).rounded())
            return "\(kb) KB"
        } else if clamped < 1_000_000_000 {
            return String(format: "%.1f MB", locale: posixLocale, value / 1_000_000.0)
        } else {
            return String(format: "%.2f GB", locale: posixLocale, value / 1_000_000_000.0)
        }
    }
}
