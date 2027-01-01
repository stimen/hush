import Foundation
import SwiftUI

/// Semantic flat archival print palette for the Hush Editorial Vinyl Sleeve theme.
/// Supports both warm archival Light (`#F3EFE6`) and matte vinyl Dark (`#141311`) surfaces
/// with zero gradients, zero drop shadows, and zero pure black/white values.
public struct EditorialVinylPalette: Equatable, Sendable {
    public let isDark: Bool

    // Surfaces
    public let canvas: Color
    public let surfaceDim: Color
    public let surfaceElevated: Color

    // Left Obi-Strip Rail
    public let obiBackground: Color
    public let obiBorder: Color
    public let obiTextPrimary: Color
    public let obiTextMuted: Color
    public let obiHairline: Color
    public let obiSurfaceHighlight: Color

    // Typography
    public let textPrimary: Color
    public let textSecondary: Color
    public let textMuted: Color

    // Borders & Rules
    public let borderPrimary: Color
    public let borderHairline: Color

    // Controls & Inverted Elements
    public let controlFill: Color
    public let controlFillHover: Color
    public let controlOnFill: Color

    // Artwork & Scrubber
    public let artworkStage: Color
    public let artworkPlaceholder: Color
    public let artworkPlaceholderStroke: Color
    public let scrubberFill: Color

    // Accent Marker
    public let vermilion: Color
    public let onVermilion: Color
    public let vermilionPausedOpacity: Double

    public static let light = EditorialVinylPalette(
        isDark: false,
        canvas: Color(hex: 0xF3EFE6),
        surfaceDim: Color(hex: 0xE6E2D9),
        surfaceElevated: Color(hex: 0xFEFCF8),
        obiBackground: Color(hex: 0x141311),
        obiBorder: Color(hex: 0x2A2927),
        obiTextPrimary: Color(hex: 0xF4F1EA),
        obiTextMuted: Color(hex: 0x9C988F),
        obiHairline: Color(hex: 0x2A2927),
        obiSurfaceHighlight: Color(hex: 0x22211F),
        textPrimary: Color(hex: 0x141311),
        textSecondary: Color(hex: 0x484740),
        textMuted: Color(hex: 0x605E58),
        borderPrimary: Color(hex: 0x141311),
        borderHairline: Color(hex: 0x141311, alpha: 0.20),
        controlFill: Color(hex: 0x141311),
        controlFillHover: Color(hex: 0x2E2C28),
        controlOnFill: Color(hex: 0xF3EFE6),
        artworkStage: Color(hex: 0xECE8DF),
        artworkPlaceholder: Color(hex: 0xE6E2D9),
        artworkPlaceholderStroke: Color(hex: 0x141311, alpha: 0.24),
        scrubberFill: Color(hex: 0x141311),
        vermilion: Color(hex: 0xD9381E),
        onVermilion: Color(hex: 0xFEFCF8),
        vermilionPausedOpacity: 0.30
    )

    public static let dark = EditorialVinylPalette(
        isDark: true,
        canvas: Color(hex: 0x141311),
        surfaceDim: Color(hex: 0x1C1B18),
        surfaceElevated: Color(hex: 0x1E1D1A),
        obiBackground: Color(hex: 0x0A0A09),
        obiBorder: Color(hex: 0x2B2A26),
        obiTextPrimary: Color(hex: 0xEFECE4),
        obiTextMuted: Color(hex: 0x8A867D),
        obiHairline: Color(hex: 0x2B2A26),
        obiSurfaceHighlight: Color(hex: 0x22211E),
        textPrimary: Color(hex: 0xEFECE4),
        textSecondary: Color(hex: 0xB5B1A7),
        textMuted: Color(hex: 0x858178),
        borderPrimary: Color(hex: 0x3D3B35),
        borderHairline: Color(hex: 0xEFECE4, alpha: 0.12),
        controlFill: Color(hex: 0xEFECE4),
        controlFillHover: Color(hex: 0xD9D5CC),
        controlOnFill: Color(hex: 0x141311),
        artworkStage: Color(hex: 0x0D0D0C),
        artworkPlaceholder: Color(hex: 0x1F1E1B),
        artworkPlaceholderStroke: Color(hex: 0x3D3B35),
        scrubberFill: Color(hex: 0xEFECE4),
        vermilion: Color(hex: 0xE5482E),
        onVermilion: Color(hex: 0xFEFCF8),
        vermilionPausedOpacity: 0.45
    )

    public static func resolved(
        for appearance: EditorialAppearance,
        systemColorScheme: ColorScheme
    ) -> EditorialVinylPalette {
        appearance.isDark(for: systemColorScheme) ? .dark : .light
    }
}

private struct EditorialPaletteKey: EnvironmentKey {
    static let defaultValue: EditorialVinylPalette = .light
}

public extension EnvironmentValues {
    var editorialPalette: EditorialVinylPalette {
        get { self[EditorialPaletteKey.self] }
        set { self[EditorialPaletteKey.self] = newValue }
    }
}

/// `true` while the Archive catalog `ScrollView` is tracking, interacting, or decelerating.
/// Hover chrome and artwork fades stay frozen so the grid does not flash under a stationary cursor.
private struct EditorialArchiveIsScrollingKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    var editorialArchiveIsScrolling: Bool {
        get { self[EditorialArchiveIsScrollingKey.self] }
        set { self[EditorialArchiveIsScrollingKey.self] = newValue }
    }
}

/// Strict 4pt / 8pt editorial spacing grid, 2-level rule hierarchy, and razor-sharp 0pt geometry tokens.
public enum EditorialVinylSpacing {
    public static let gutterXS: CGFloat = 4
    public static let gutterSM: CGFloat = 8
    public static let gutterMD: CGFloat = 16
    public static let gutterLG: CGFloat = 24
    public static let gutterXL: CGFloat = 32
    public static let section: CGFloat = 48
    public static let pageMargin: CGFloat = 32
    /// Wide enough for clear horizontal navigation labels (`ARCHIVE`, `NOW PLAYING`, `НАСТРОЙКИ`) without truncation.
    public static let obiWidth: CGFloat = 176
    /// Persistent full-width unified top window bar height.
    public static let topBarHeight: CGFloat = 36
    /// Persistent full-width global bottom player bar height.
    public static let globalBarHeight: CGFloat = 60
    /// Primary structural boundary rule (`1.5pt`, matte black).
    public static let borderPrimary: CGFloat = 1.5
    /// Secondary internal grid rule (`1pt`, 18% opacity matte black).
    public static let borderSecondary: CGFloat = 1.0
    public static let cornerRadius: CGFloat = 0
}

/// Deterministic archival catalog, LP side, genre normalization, duration, and DAC signal formatting utilities.
public enum EditorialVinylFormatting {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// Formats an archival Hush pressing catalog number such as `"HSH-004"`.
    public static func catalogCode(for album: Album?, fallbackIndex: Int = 1) -> String {
        guard album != nil || fallbackIndex > 0 else {
            return "HSH-000"
        }
        let number = max(1, fallbackIndex)
        return String(format: "HSH-%03d", locale: posixLocale, number)
    }

    /// Resolves an album's 1-based archive pressing catalog number from the ordered album list.
    public static func catalogCode(albumID: String?, in albums: [Album]) -> String {
        guard let albumID,
              let index = albums.firstIndex(where: { $0.id == albumID })
        else {
            return "HSH-000"
        }
        return catalogCode(for: albums[index], fallbackIndex: index + 1)
    }

    /// Splits a raw `Genre` tag by commas and semicolons, trims whitespace, collapses repeated
    /// spaces/hyphens, uppercases, and deduplicates so `"Hip Hop"` and `"Hip-Hop"` collapse into one tag.
    public static func normalizedGenres(from rawGenre: String?) -> [String] {
        guard let rawGenre else { return [] }
        let delimiters = CharacterSet(charactersIn: ",;")
        let rawParts = rawGenre.components(separatedBy: delimiters)

        var seenKeys: Set<String> = []
        var result: [String] = []
        for part in rawParts {
            guard let display = canonicalGenreDisplay(part) else { continue }
            let key = genreDedupKey(display)
            if !key.isEmpty && seenKeys.insert(key).inserted {
                result.append(display)
            }
        }
        return result
    }

    /// Extracts a sorted, deduplicated list of normalized uppercase genre chips across a set of albums.
    /// Collapses hyphen/space variants (`"HIP HOP"` / `"HIP-HOP"`) and redundant `"MUSIC"` suffixes
    /// (`"AMBIENT"` / `"AMBIENT MUSIC"`) strictly at chip-catalog level without mutating raw track metadata.
    public static func normalizedGenreCatalog(from albums: [Album]) -> [String] {
        var displayByKey: [String: String] = [:]

        for album in albums {
            for genre in normalizedGenres(from: album.genre) {
                let chipDisplay = canonicalGenreChipDisplay(genre)
                let key = genreDedupKey(chipDisplay)
                guard !key.isEmpty else { continue }
                if let existing = displayByKey[key] {
                    // Prefer the cleaner hyphenated form when both `"HIP HOP"` and `"HIP-HOP"` exist,
                    // or the shorter canonical form when one has a redundant suffix.
                    if (!existing.contains("-") && chipDisplay.contains("-"))
                        || chipDisplay.count < existing.count
                    {
                        displayByKey[key] = chipDisplay
                    }
                } else {
                    displayByKey[key] = chipDisplay
                }
            }
        }

        return displayByKey.values.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    /// Canonical deduplication key collapsing spaces, hyphens, underscores, case, conjunction variants
    /// (`"DRUM & BASS"` == `"DRUM AND BASS"`, `"R&B"` == `"RNB"`), and redundant trailing `"MUSIC"`
    /// (`"AMBIENT"` == `"AMBIENT MUSIC"`).
    public static func genreDedupKey(_ genre: String) -> String {
        let stripped = canonicalGenreChipDisplay(genre)
            .replacingOccurrences(of: " AND ", with: " N ")
            .replacingOccurrences(of: "&", with: " N ")
            .replacingOccurrences(of: "'N'", with: " N ")
        var scalars: [UnicodeScalar] = []
        scalars.reserveCapacity(stripped.unicodeScalars.count)
        for scalar in stripped.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                scalars.append(scalar)
            }
        }
        return String(String.UnicodeScalarView(scalars))
    }

    /// Display form for genre filter chips only (never mutates stored track tags or search tokens).
    /// Strips redundant trailing `" MUSIC"` when preceded by a genre word (e.g. `"AMBIENT MUSIC"` -> `"AMBIENT"`).
    public static func canonicalGenreChipDisplay(_ genre: String) -> String {
        let normalized = canonicalGenreDisplay(genre) ?? genre.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let suffix = " MUSIC"
        if normalized.count > suffix.count && normalized.hasSuffix(suffix) {
            let trimmed = String(normalized.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return normalized
    }

    /// Returns whether an album's parsed genres match a selected normalized genre chip.
    public static func albumMatchesGenre(_ album: Album, selectedGenre: String) -> Bool {
        let targetKey = genreDedupKey(selectedGenre)
        guard !targetKey.isEmpty else { return true }
        return normalizedGenres(from: album.genre).contains { genreDedupKey($0) == targetKey }
    }

    /// Computes the vinyl pressing side label (`"SIDE A"`, `"SIDE B"`, etc.) for a track within its album.
    public static func sideLabel(for track: Track?, in albumTracks: [Track]) -> String {
        guard let track else { return "SIDE A" }

        let distinctDiscs = Set(albumTracks.compactMap(\.discNumber))
        let hasMultipleDiscs = distinctDiscs.count > 1 || (track.discNumber ?? 1) > 1
        if hasMultipleDiscs {
            let disc = max(1, track.discNumber ?? 1)
            return "SIDE \(sideLetter(forDisc: disc))"
        }

        guard albumTracks.count > 1,
              let index = albumTracks.firstIndex(where: { $0.id == track.id })
        else {
            return "SIDE A"
        }

        let splitIndex = (albumTracks.count + 1) / 2
        return index < splitIndex ? "SIDE A" : "SIDE B"
    }

    /// Formats a vinyl ledger side/track position code such as `"A1"`, `"A3"`, `"B1"`.
    public static func sideTrackCode(for track: Track, index: Int, totalCount: Int) -> String {
        let safeIndex = max(0, index)
        if let disc = track.discNumber, disc > 1 {
            let number = max(1, track.trackNumber ?? (safeIndex + 1))
            return "\(sideLetter(forDisc: disc))\(number)"
        }

        let safeTotal = max(1, totalCount)
        let splitIndex = max(1, (safeTotal + 1) / 2)
        if safeIndex < splitIndex {
            return "A\(safeIndex + 1)"
        } else {
            return "B\((safeIndex - splitIndex) + 1)"
        }
    }

    /// Formats a zero-padded two-digit index (`"01"`, `"02"`, `"12"`).
    public static func zeroPaddedIndex(_ number: Int) -> String {
        String(format: "%02d", locale: posixLocale, max(0, number))
    }

    /// Formats playback and track durations with leading zero minutes (`"04:18"`, `"01:02:05"`).
    public static func formatEditorialDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let totalSeconds = Int(seconds.rounded(.down))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60

        if hours > 0 {
            return String(format: "%02d:%02d:%02d", locale: posixLocale, hours, minutes, secs)
        }
        return String(format: "%02d:%02d", locale: posixLocale, minutes, secs)
    }

    /// Formats the compact obi-strip DAC sample rate readout (e.g. `"DAC 96 kHz"`).
    public static func obiDACLabel(diagnostics: AudioPathDiagnostics, track: Track?) -> String {
        let rate: Double?
        if diagnostics.deviceNominalSampleRate > 0 {
            rate = diagnostics.deviceNominalSampleRate
        } else if let sourceRate = diagnostics.sourceFormat?.sampleRate, sourceRate > 0 {
            rate = sourceRate
        } else if let trackRate = track?.format.sampleRate, trackRate > 0 {
            rate = Double(trackRate)
        } else {
            rate = nil
        }

        if let rate {
            return "DAC \(AudioRateFormatting.formatKilohertz(rate))"
        }
        return "DAC STANDBY"
    }

    /// Formats the technical signal specification readout (e.g. `"96 kHz / 24-BIT"`).
    public static func signalSpec(diagnostics: AudioPathDiagnostics, track: Track?) -> String {
        let rate: Double?
        if let sourceRate = diagnostics.sourceFormat?.sampleRate, sourceRate > 0 {
            rate = sourceRate
        } else if diagnostics.deviceNominalSampleRate > 0 {
            rate = diagnostics.deviceNominalSampleRate
        } else if let trackRate = track?.format.sampleRate, trackRate > 0 {
            rate = Double(trackRate)
        } else {
            rate = nil
        }

        let bitDepth: Int?
        if let sourceBits = diagnostics.sourceFormat?.bitDepth, sourceBits > 0 {
            bitDepth = sourceBits
        } else if let trackBits = track?.format.bitDepth, trackBits > 0 {
            bitDepth = trackBits
        } else {
            bitDepth = nil
        }

        if let rate, let bitDepth {
            return "\(AudioRateFormatting.formatKilohertz(rate)) / \(bitDepth)-BIT"
        } else if let rate {
            return "\(AudioRateFormatting.formatKilohertz(rate)) / PCM"
        } else if let codec = track?.format.codec, !codec.isEmpty {
            return codec.uppercased()
        }
        return "PCM · STANDBY"
    }

    /// Formats a compact archival resolution badge for sleeve cards (e.g. `"24/96"`, `"16/44.1"`).
    public static func resolutionBadge(for format: AudioFormatInfo?) -> String {
        guard let format else { return "PCM" }

        if let bitDepth = format.bitDepth, bitDepth > 0,
           let sampleRate = format.sampleRate, sampleRate > 0
        {
            let khz = AudioRateFormatting.formatKilohertzNumber(Double(sampleRate))
            return "\(bitDepth)/\(khz)"
        }

        if let sampleRate = format.sampleRate, sampleRate > 0 {
            return AudioRateFormatting.formatKilohertz(Double(sampleRate))
        }

        let codec = format.codec.trimmingCharacters(in: .whitespacesAndNewlines)
        return codec.isEmpty ? "PCM" : codec.uppercased()
    }

    // MARK: - Private Helpers

    private static func canonicalGenreDisplay(_ raw: String) -> String? {
        let trimmed = raw
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let tokens = trimmed
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return nil }

        let collapsedSpaces = tokens.joined(separator: " ")
        let normalizedHyphens = collapsedSpaces
            .replacingOccurrences(of: " - ", with: "-")
            .replacingOccurrences(of: " -", with: "-")
            .replacingOccurrences(of: "- ", with: "-")
            .uppercased()
        return normalizedHyphens.isEmpty ? nil : normalizedHyphens
    }

    private static func sideLetter(forDisc disc: Int) -> String {
        let clamped = max(1, disc)
        if clamped <= 26, let scalar = UnicodeScalar(64 + clamped) {
            return String(scalar)
        }
        return "\(clamped)"
    }
}
