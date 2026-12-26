import Foundation

/// Active screen within the Editorial Vinyl Sleeve interface theme.
public enum EditorialVinylScreen: String, CaseIterable, Identifiable, Sendable, Hashable {
    case archive
    case sleeve
    case focus
    case lyrics
    case queue
    case soulseek

    public var id: String { rawValue }

    /// Clear, scannable uppercase navigation label (zero cryptic abbreviations).
    public var navigationLabel: String {
        switch self {
        case .archive: return "ARCHIVE"
        case .sleeve: return "ALBUM"
        case .focus: return "NOW PLAYING"
        case .lyrics: return "LYRICS"
        case .queue: return "QUEUE"
        case .soulseek: return "SOULSEEK"
        }
    }

    public func navigationLabel(l10n: HushStrings) -> String {
        switch self {
        case .archive: return l10n.navArchive
        case .sleeve: return l10n.navAlbum
        case .focus: return l10n.navNowPlaying
        case .lyrics: return l10n.navLyrics
        case .queue: return l10n.navQueue
        case .soulseek: return l10n.navSoulseek
        }
    }

    public var displayTitle: String {
        switch self {
        case .archive: return "Archive"
        case .sleeve: return "Album"
        case .focus: return "Now Playing"
        case .lyrics: return "Lyrics"
        case .queue: return "Queue"
        case .soulseek: return "Soulseek"
        }
    }

    /// Uniform-weight SF Symbol family for navigation chrome.
    public var systemImage: String {
        switch self {
        case .archive: return "square.grid.2x2"
        case .sleeve: return "opticaldisc"
        case .focus: return "waveform"
        case .lyrics: return "text.alignleft"
        case .queue: return "list.bullet"
        case .soulseek: return "arrow.down.circle"
        }
    }

    public var shortcutDigit: String {
        switch self {
        case .archive: return "1"
        case .sleeve: return "2"
        case .focus: return "3"
        case .lyrics: return "4"
        case .queue: return "5"
        case .soulseek: return "6"
        }
    }

    public var shortcutLabel: String {
        "⌘\(shortcutDigit)"
    }
}
