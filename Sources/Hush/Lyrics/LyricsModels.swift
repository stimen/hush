import Foundation

/// A single line inside a `LyricsDocument`.
/// When `startTime` is non-nil, the line is time-synchronized (`.lrc` / Whisper) and clickable for seeking.
public struct LyricsLine: Identifiable, Hashable, Codable, Sendable {
    public let id: Int
    public let startTime: TimeInterval?
    public let text: String

    public init(id: Int, startTime: TimeInterval?, text: String) {
        self.id = id
        self.startTime = startTime
        self.text = text
    }
}

/// Honest origin of the currently displayed lyrics (Quiet Room v2 engineering honesty).
public enum LyricsSource: String, Codable, Sendable {
    case sidecarLRC
    case embeddedTag
    case lrclib
    case whisperNeural

    public var displayLabel: String {
        switch self {
        case .sidecarLRC:
            return "Local .lrc"
        case .embeddedTag:
            return "Embedded tag"
        case .lrclib:
            return "LRCLIB"
        case .whisperNeural:
            return "Whisper (Local)"
        }
    }

    /// Whether this lyrics document lives in Hush's own cache (`~/Library/Application Support/Hush/Lyrics/`)
    /// and can be safely cleared or regenerated without touching user music files.
    public var isCachedLocallyByHush: Bool {
        switch self {
        case .lrclib, .whisperNeural:
            return true
        case .sidecarLRC, .embeddedTag:
            return false
        }
    }
}

/// Parsed lyrics document ready for rendering inside Focus Mode.
public struct LyricsDocument: Equatable, Codable, Sendable {
    public let lines: [LyricsLine]
    public let isSynced: Bool
    public let source: LyricsSource
    public let rawText: String
    public let language: String?
    public let updatedAt: Date

    public init(
        lines: [LyricsLine],
        isSynced: Bool,
        source: LyricsSource,
        rawText: String,
        language: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.lines = lines
        self.isSynced = isSynced
        self.source = source
        self.rawText = rawText
        self.language = language
        self.updatedAt = updatedAt
    }

    public var isEmpty: Bool {
        lines.isEmpty
    }

    /// Returns the active line index for the given playback time using binary search (`O(log n)`).
    /// Applies a subtle 120ms look-ahead so line highlights settle naturally on the vocal entrance.
    public func activeLineIndex(at playbackTime: TimeInterval) -> Int? {
        guard isSynced, !lines.isEmpty else { return nil }
        let adjusted = playbackTime + 0.12

        var low = 0
        var high = lines.count - 1
        var match: Int?

        while low <= high {
            let mid = (low + high) / 2
            guard let start = lines[mid].startTime else {
                low = mid + 1
                continue
            }
            if start <= adjusted {
                match = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return match
    }
}

/// Supported on-device WhisperKit CoreML variants (run on Apple Silicon ANE / Metal).
public enum WhisperModelVariant: String, CaseIterable, Identifiable, Codable, Sendable {
    case largeV3Turbo = "openai_whisper-large-v3-v20240930_turbo_632MB"
    case small = "openai_whisper-small"
    case base = "openai_whisper-base"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .largeV3Turbo:
            return "Large v3 Turbo"
        case .small:
            return "Small"
        case .base:
            return "Base"
        }
    }

    public var approximateSizeLabel: String {
        switch self {
        case .largeV3Turbo:
            return "~630 MB"
        case .small:
            return "~460 MB"
        case .base:
            return "~145 MB"
        }
    }

    public var menuTitle: String {
        "\(displayName) (\(approximateSizeLabel))"
    }
}

/// Lyrics canvas typeface (DECISIONS.md #1: SF Pro or New York exclusively for Lyrics).
public enum LyricsFontStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case sfPro
    case newYork

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .sfPro:
            return "SF Pro"
        case .newYork:
            return "New York"
        }
    }
}

/// Observable loading / transcription state machine for Focus Mode Lyrics.
public enum LyricsLoadState: Equatable, Sendable {
    case idle
    case searchingLocal
    case searchingOnline
    case downloadingModel(progress: Double, variant: WhisperModelVariant)
    case preparingModel(variant: WhisperModelVariant)
    case transcribing(progress: Double, partialLines: [LyricsLine], variant: WhisperModelVariant)
    case loaded(LyricsDocument)
    case empty(isInstrumental: Bool)
    case failed(message: String)

    public var document: LyricsDocument? {
        if case .loaded(let doc) = self {
            return doc
        }
        return nil
    }

    public var isWorking: Bool {
        switch self {
        case .searchingLocal, .searchingOnline, .downloadingModel, .preparingModel, .transcribing:
            return true
        case .idle, .loaded, .empty, .failed:
            return false
        }
    }
}
