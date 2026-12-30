import AppKit
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Import Models

public struct SoulseekImportReport: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let albumTitle: String
    public let artist: String
    public let trackCount: Int
    public let formatSummary: String
    public let hasCover: Bool
    public let destinationPath: String
    public let tagMismatches: [String]
    public let qualitySummary: String?
    public let qualityWarnings: [String]

    public var summaryLine: String {
        let coverPart = hasCover ? "обложка есть" : "Без обложки"
        if let qualitySummary, !qualitySummary.isEmpty {
            return "\(albumTitle) добавлен: \(trackCount) треков, \(formatSummary), \(coverPart) · \(qualitySummary)"
        }
        return "\(albumTitle) добавлен: \(trackCount) треков, \(formatSummary), \(coverPart)"
    }

    public init(
        id: UUID = UUID(),
        albumTitle: String,
        artist: String,
        trackCount: Int,
        formatSummary: String,
        hasCover: Bool,
        destinationPath: String,
        tagMismatches: [String] = [],
        qualitySummary: String? = nil,
        qualityWarnings: [String] = []
    ) {
        self.id = id
        self.albumTitle = albumTitle
        self.artist = artist
        self.trackCount = trackCount
        self.formatSummary = formatSummary
        self.hasCover = hasCover
        self.destinationPath = destinationPath
        self.tagMismatches = tagMismatches
        self.qualitySummary = qualitySummary
        self.qualityWarnings = qualityWarnings
    }
}

public struct SoulseekQuarantineItem: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let stagedFolderPath: String
    public let displayName: String
    public let reason: String
    public let isVinyl: Bool
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        stagedFolderPath: String,
        displayName: String,
        reason: String,
        isVinyl: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.stagedFolderPath = stagedFolderPath
        self.displayName = displayName
        self.reason = reason
        self.isVinyl = isVinyl
        self.createdAt = createdAt
    }
}

public struct SoulseekDuplicateConflict: Identifiable, Equatable, Sendable {
    public let id: String
    public let stagedFolderPath: String
    public let existingFolderPath: String
    public let albumTitle: String
    public let artist: String
    public let edition: SoulseekEdition
    public let incomingSummary: String
    public let existingSummary: String
    public let isIdenticalByHash: Bool

    public init(
        id: String = UUID().uuidString,
        stagedFolderPath: String,
        existingFolderPath: String,
        albumTitle: String,
        artist: String,
        edition: SoulseekEdition,
        incomingSummary: String,
        existingSummary: String,
        isIdenticalByHash: Bool
    ) {
        self.id = id
        self.stagedFolderPath = stagedFolderPath
        self.existingFolderPath = existingFolderPath
        self.albumTitle = albumTitle
        self.artist = artist
        self.edition = edition
        self.incomingSummary = incomingSummary
        self.existingSummary = existingSummary
        self.isIdenticalByHash = isIdenticalByHash
    }
}

public enum SoulseekDuplicateResolution: Sendable {
    case keepExisting
    case replaceExisting
    case keepBothEditions
}

public enum SoulseekImportOutcome: Equatable, Sendable {
    case imported(SoulseekImportReport)
    case quarantined(SoulseekQuarantineItem)
    case duplicateConflict(SoulseekDuplicateConflict)
}

// MARK: - Canonical Path & Filename Formatting

public enum SoulseekPathFormatter {
    private static let forbiddenChars = CharacterSet(charactersIn: "/\\:*?\"<>|")

    public static func sanitizeComponent(_ raw: String) -> String {
        var scalars: [UnicodeScalar] = []
        scalars.reserveCapacity(raw.unicodeScalars.count)

        for scalar in raw.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) {
                scalars.append(" ")
            } else if forbiddenChars.contains(scalar) {
                scalars.append("-")
            } else {
                scalars.append(scalar)
            }
        }

        let replaced = String(String.UnicodeScalarView(scalars))
        let collapsed = replaced
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var trimmed = collapsed
        while trimmed.hasSuffix(".") {
            trimmed.removeLast()
        }
        trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)

        return trimmed.isEmpty ? "Unknown" : trimmed
    }

    public static func albumFolderName(
        album: String,
        year: Int?,
        edition: SoulseekEdition,
        disambiguator: String? = nil
    ) -> String {
        var name = sanitizeComponent(album)
        if let year, year > 0 {
            name += " (\(year))"
        }
        if edition == .vinyl {
            name += " [Vinyl]"
        }
        if let disambiguator {
            let trimmed = sanitizeComponent(disambiguator)
            if !trimmed.isEmpty, trimmed != "Unknown" {
                if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                    name += " \(trimmed)"
                } else {
                    name += " [\(trimmed)]"
                }
            }
        }
        return name
    }

    public static func trackFileName(trackNumber: Int?, title: String) -> String {
        let safeTitle = sanitizeComponent(title)
        if let trackNumber, trackNumber > 0 {
            return String(format: "%02d %@.flac", trackNumber, safeTitle)
        }
        return "\(safeTitle).flac"
    }

    public static func discFolderName(discNumber: Int) -> String {
        "CD\(discNumber)"
    }

    static func parseTrackFromFilename(_ fileName: String) -> (discNumber: Int?, trackNumber: Int?, title: String) {
        let baseName = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Pattern: "1-01 - Title" or "1-01 Title"
        if let regex = try? NSRegularExpression(pattern: #"^(\d+)[-–](\d{1,3})\s*[-–._)]*\s*(.+)$"#),
           let match = regex.firstMatch(in: baseName, range: NSRange(baseName.startIndex..<baseName.endIndex, in: baseName)),
           let discRange = Range(match.range(at: 1), in: baseName),
           let trackRange = Range(match.range(at: 2), in: baseName),
           let titleRange = Range(match.range(at: 3), in: baseName) {
            return (
                discNumber: Int(baseName[discRange]),
                trackNumber: Int(baseName[trackRange]),
                title: String(baseName[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        // Pattern: "01 - Title", "01. Title", "01 Title"
        if let regex = try? NSRegularExpression(pattern: #"^(\d{1,3})\s*[-–._)]+\s*(.+)$|^(\d{1,3})\s+(.+)$"#),
           let match = regex.firstMatch(in: baseName, range: NSRange(baseName.startIndex..<baseName.endIndex, in: baseName)) {
            if let numRange = Range(match.range(at: 1), in: baseName),
               let titleRange = Range(match.range(at: 2), in: baseName) {
                return (
                    discNumber: nil,
                    trackNumber: Int(baseName[numRange]),
                    title: String(baseName[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
            if let numRange = Range(match.range(at: 3), in: baseName),
               let titleRange = Range(match.range(at: 4), in: baseName) {
                return (
                    discNumber: nil,
                    trackNumber: Int(baseName[numRange]),
                    title: String(baseName[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
        }

        return (discNumber: nil, trackNumber: nil, title: baseName)
    }
}

// MARK: - Cover Art Inspection

public enum SoulseekCoverInspector {
    public struct SelectedCover: Equatable, Sendable {
        public let jpegData: Data
        public let width: Int
        public let height: Int
        public let sourceDescription: String
    }

    private struct Candidate {
        let data: Data
        let width: Int
        let height: Int
        let isJPEG: Bool
        let isFolderImage: Bool
        let sourceDescription: String

        var area: Int { width * height }
        var isSquare: Bool {
            guard height > 0 else { return false }
            let ratio = Double(width) / Double(height)
            return ratio >= 0.90 && ratio <= 1.10
        }
        var isHighResSquare: Bool {
            isSquare && width >= 1000 && height >= 1000
        }
    }

    private static let preferredBaseNames = ["cover", "folder", "front"]
    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png"]

    public static func selectBestCover(in folderURL: URL, flacURLs: [URL]) -> SelectedCover? {
        var candidates: [Candidate] = []

        // 1. Inspect folder cover/folder/front images.
        let folderImages = collectCoverImages(in: folderURL)
        for imageURL in folderImages {
            guard let data = try? Data(contentsOf: imageURL),
                  let info = inspectImage(data: data)
            else {
                continue
            }
            candidates.append(
                Candidate(
                    data: data,
                    width: info.width,
                    height: info.height,
                    isJPEG: info.isJPEG,
                    isFolderImage: true,
                    sourceDescription: imageURL.lastPathComponent
                )
            )
        }

        // 2. Inspect embedded FLAC PICTURE blocks (sample up to 4 tracks to stay fast).
        var seenHashes: Set<String> = []
        for flacURL in flacURLs.prefix(4) {
            guard let data = FLACMetadataParser.extractPictureData(from: flacURL),
                  !data.isEmpty
            else {
                continue
            }
            let key = FLACMetadataParser.sha256ArtworkKey(for: data)
            guard !seenHashes.contains(key) else { continue }
            seenHashes.insert(key)

            guard let info = inspectImage(data: data) else { continue }
            candidates.append(
                Candidate(
                    data: data,
                    width: info.width,
                    height: info.height,
                    isJPEG: info.isJPEG,
                    isFolderImage: false,
                    sourceDescription: "embedded:\(flacURL.lastPathComponent)"
                )
            )
        }

        guard let best = candidates.max(by: { lhs, rhs in
            if lhs.isHighResSquare != rhs.isHighResSquare {
                return !lhs.isHighResSquare
            }
            if lhs.area != rhs.area {
                return lhs.area < rhs.area
            }
            if lhs.isSquare != rhs.isSquare {
                return !lhs.isSquare
            }
            if lhs.isFolderImage != rhs.isFolderImage {
                return !lhs.isFolderImage
            }
            return false
        }) else {
            return nil
        }

        let jpegData: Data
        if best.isJPEG {
            jpegData = best.data
        } else if let converted = convertToJPEG(best.data) {
            jpegData = converted
        } else {
            return nil
        }

        return SelectedCover(
            jpegData: jpegData,
            width: best.width,
            height: best.height,
            sourceDescription: best.sourceDescription
        )
    }

    private static func collectCoverImages(in folderURL: URL) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var results: [URL] = []
        for case let url as URL in enumerator {
            let ext = url.pathExtension.lowercased()
            guard imageExtensions.contains(ext) else { continue }

            let stem = url.deletingPathExtension().lastPathComponent.lowercased()
            if preferredBaseNames.contains(where: { stem.hasPrefix($0) }) {
                results.append(url)
            }
        }
        return results.sorted { $0.path < $1.path }
    }

    private static func inspectImage(data: Data) -> (width: Int, height: Int, isJPEG: Bool)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else {
            return nil
        }

        let uti = CGImageSourceGetType(source) as String?
        let isJPEG = (uti == UTType.jpeg.identifier)
        return (width: width, height: height, isJPEG: isJPEG)
    }

    private static func convertToJPEG(_ data: Data) -> Data? {
        guard let image = NSImage(data: data),
              let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData)
        else {
            return nil
        }
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
    }
}

// MARK: - Importer

public final class SoulseekLibraryImporter: Sendable {
    public let stagingRootURL: URL
    public let quarantineRootURL: URL
    private let quarantineIndexURL: URL

    private struct ParsedTrack {
        let sourceURL: URL
        let fileSize: Int64
        let metadata: FLACMetadata
        let discNumber: Int
        let explicitDiscNumber: Int?
        let trackNumber: Int?
        let title: String
        let artist: String
        let albumArtist: String
        let album: String
        let year: Int?
        let genre: String?
    }

    public init(stagingRootURL: URL? = nil, quarantineRootURL: URL? = nil) {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support", isDirectory: true)

        let hushDir = appSupport.appendingPathComponent("Hush", isDirectory: true)
        self.stagingRootURL = stagingRootURL
            ?? hushDir.appendingPathComponent("SoulseekStaging", isDirectory: true)
        self.quarantineRootURL = quarantineRootURL
            ?? hushDir.appendingPathComponent("SoulseekQuarantine", isDirectory: true)
        self.quarantineIndexURL = self.quarantineRootURL
            .appendingPathComponent("quarantine.json", isDirectory: false)
    }

    public func stagingDirectory(forAlbumID id: String) throws -> URL {
        let safeID = SoulseekPathFormatter.sanitizeComponent(id)
        let dir = stagingRootURL.appendingPathComponent(safeID, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public func importStagedFolder(
        stagedURL: URL,
        libraryRootURL: URL,
        editionHint: SoulseekEdition = .studio,
        allowQuarantineOverride: Bool = false,
        duplicateResolution: SoulseekDuplicateResolution? = nil
    ) throws -> SoulseekImportOutcome {
        let fm = FileManager.default
        let flacURLs = collectFLACFiles(in: stagedURL)

        guard !flacURLs.isEmpty else {
            let item = try moveToQuarantine(
                stagedURL: stagedURL,
                displayName: stagedURL.lastPathComponent,
                reason: "В папке нет FLAC-файлов",
                edition: editionHint
            )
            return .quarantined(item)
        }

        // Parse and validate every FLAC file.
        var rawParsed: [(url: URL, size: Int64, metadata: FLACMetadata)] = []
        rawParsed.reserveCapacity(flacURLs.count)

        for url in flacURLs {
            guard let metadata = FLACMetadataParser.parse(url: url),
                  metadata.sampleRate > 0
            else {
                let item = try moveToQuarantine(
                    stagedURL: stagedURL,
                    displayName: stagedURL.lastPathComponent,
                    reason: "Повреждённый FLAC-файл: \(url.lastPathComponent)",
                    edition: editionHint
                )
                return .quarantined(item)
            }

            let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
            rawParsed.append((url: url, size: fileSize, metadata: metadata))
        }

        // Resolve canonical album-level artist, album, year, genre, format.
        let albumArtist = mostCommonNonEmpty(rawParsed.compactMap { $0.metadata.albumArtist })
            ?? mostCommonNonEmpty(rawParsed.compactMap { $0.metadata.artist })
            ?? "Unknown Artist"
        let albumTitle = mostCommonNonEmpty(rawParsed.compactMap { $0.metadata.album })
            ?? SoulseekPathFormatter.sanitizeComponent(stagedURL.lastPathComponent)
        let albumYear = rawParsed.compactMap { $0.metadata.year }.first { $0 > 0 }
        let albumGenre = rawParsed.compactMap { FLACTagNormalizer.normalizeGenre($0.metadata.genre) }.first

        // Build track list and record filename/tag title mismatches.
        var tracks: [ParsedTrack] = []
        var tagMismatches: [String] = []
        tracks.reserveCapacity(rawParsed.count)

        for entry in rawParsed {
            let fileInfo = SoulseekPathFormatter.parseTrackFromFilename(entry.url.lastPathComponent)
            let discNumber = entry.metadata.discNumber ?? fileInfo.discNumber ?? 1
            let trackNumber = entry.metadata.trackNumber ?? fileInfo.trackNumber
            let tagTitle = entry.metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = (tagTitle?.isEmpty == false) ? tagTitle! : fileInfo.title
            let trackArtist = entry.metadata.artist?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedArtist = (trackArtist?.isEmpty == false) ? trackArtist! : albumArtist
            let resolvedGenre = FLACTagNormalizer.normalizeGenre(entry.metadata.genre) ?? albumGenre

            if let tagTitle, !tagTitle.isEmpty,
               titlesClearlyDisagree(tagTitle: tagTitle, fileTitle: fileInfo.title) {
                let label = trackNumber.map { String(format: "%02d", $0) } ?? entry.url.lastPathComponent
                tagMismatches.append("Трек \(label): тег «\(tagTitle)» ≠ файл «\(fileInfo.title)»")
            }

            tracks.append(
                ParsedTrack(
                    sourceURL: entry.url,
                    fileSize: entry.size,
                    metadata: entry.metadata,
                    discNumber: max(1, discNumber),
                    explicitDiscNumber: entry.metadata.discNumber ?? fileInfo.discNumber,
                    trackNumber: trackNumber,
                    title: resolvedTitle.isEmpty ? "Untitled" : resolvedTitle,
                    artist: resolvedArtist,
                    albumArtist: albumArtist,
                    album: albumTitle,
                    year: entry.metadata.year ?? albumYear,
                    genre: resolvedGenre
                )
            )
        }

        // Verification checks (skipped when user explicitly overrides quarantine).
        if !allowQuarantineOverride {
            if let gapReason = findTrackNumberingGapReason(in: tracks) {
                let item = try moveToQuarantine(
                    stagedURL: stagedURL,
                    displayName: albumTitle,
                    reason: gapReason,
                    edition: editionHint
                )
                return .quarantined(item)
            }

            if let bitrateReason = findSuspiciousBitrateReason(in: tracks) {
                let item = try moveToQuarantine(
                    stagedURL: stagedURL,
                    displayName: albumTitle,
                    reason: bitrateReason,
                    edition: editionHint
                )
                return .quarantined(item)
            }
        }

        let formatSummary = buildFormatSummary(from: rawParsed.map(\.metadata))
        let isMultiDisc = Set(tracks.map(\.discNumber)).count > 1

        let safeArtist = SoulseekPathFormatter.sanitizeComponent(albumArtist)
        let artistFolderURL = libraryRootURL.appendingPathComponent(safeArtist, isDirectory: true)
        let baseAlbumFolderName = SoulseekPathFormatter.albumFolderName(
            album: albumTitle,
            year: albumYear,
            edition: editionHint
        )
        var destinationURL = artistFolderURL.appendingPathComponent(baseAlbumFolderName, isDirectory: true)

        // Duplicate detection (skipped when caller already supplied a resolution).
        if duplicateResolution == nil {
            let incomingHashes = computeSortedAudioHashes(for: flacURLs)
            if let conflict = detectDuplicate(
                stagedURL: stagedURL,
                artistFolderURL: artistFolderURL,
                canonicalDestinationURL: destinationURL,
                albumTitle: albumTitle,
                artist: albumArtist,
                edition: editionHint,
                incomingFormatSummary: formatSummary,
                incomingTrackCount: tracks.count,
                incomingHashes: incomingHashes
            ) {
                return .duplicateConflict(conflict)
            }
        }

        // Apply explicit duplicate resolution if requested.
        if let duplicateResolution {
            switch duplicateResolution {
            case .keepExisting:
                let existingFiles = collectFLACFiles(in: destinationURL)
                let existingMetas = existingFiles.compactMap { FLACMetadataParser.parse(url: $0) }
                let existingFormat = buildFormatSummary(from: existingMetas)
                let existingHasCover = fm.fileExists(atPath: destinationURL.appendingPathComponent("cover.jpg").path)
                    || existingMetas.contains(where: \.hasPicture)

                try? fm.removeItem(at: stagedURL)
                removeQuarantineRecordsMatching(path: stagedURL.path)

                return .imported(
                    SoulseekImportReport(
                        albumTitle: albumTitle,
                        artist: albumArtist,
                        trackCount: existingFiles.count,
                        formatSummary: existingFormat,
                        hasCover: existingHasCover,
                        destinationPath: destinationURL.path,
                        tagMismatches: []
                    )
                )

            case .replaceExisting:
                break // destinationURL stays canonical; replaced atomically below.

            case .keepBothEditions:
                let disambiguator = buildQualityDisambiguator(from: rawParsed.map(\.metadata))
                destinationURL = findAvailableEditionFolderURL(
                    artistFolderURL: artistFolderURL,
                    album: albumTitle,
                    year: albumYear,
                    edition: editionHint,
                    baseDisambiguator: disambiguator
                )
            }
        }

        // Cover inspection & normalization.
        let selectedCover = SoulseekCoverInspector.selectBestCover(in: stagedURL, flacURLs: flacURLs)
        let coverDimensions = selectedCover.map { (width: $0.width, height: $0.height) }

        // Build complete normalized album in a temporary sibling folder before moving into place.
        try fm.createDirectory(at: artistFolderURL, withIntermediateDirectories: true)
        let tempAlbumURL = artistFolderURL.appendingPathComponent(".hush-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempAlbumURL, withIntermediateDirectories: true)

        var movedAlbum = false
        defer {
            if !movedAlbum {
                try? fm.removeItem(at: tempAlbumURL)
            }
        }

        let sortedTracks = tracks.sorted { lhs, rhs in
            if lhs.discNumber != rhs.discNumber { return lhs.discNumber < rhs.discNumber }
            let lt = lhs.trackNumber ?? Int.max
            let rt = rhs.trackNumber ?? Int.max
            if lt != rt { return lt < rt }
            return lhs.sourceURL.lastPathComponent < rhs.sourceURL.lastPathComponent
        }

        for track in sortedTracks {
            let targetDir: URL
            if isMultiDisc {
                targetDir = tempAlbumURL.appendingPathComponent(
                    SoulseekPathFormatter.discFolderName(discNumber: track.discNumber),
                    isDirectory: true
                )
                try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            } else {
                targetDir = tempAlbumURL
            }

            let fileName = SoulseekPathFormatter.trackFileName(
                trackNumber: track.trackNumber,
                title: track.title
            )
            let targetFileURL = targetDir.appendingPathComponent(fileName, isDirectory: false)

            let normalizedTags = NormalizedTrackTags(
                artist: track.artist,
                albumArtist: track.albumArtist,
                album: track.album,
                year: track.year,
                trackNumber: track.trackNumber,
                discNumber: isMultiDisc ? track.discNumber : track.explicitDiscNumber,
                title: track.title,
                genre: track.genre
            )

            try FLACTagNormalizer.rewriteMetadata(
                sourceURL: track.sourceURL,
                destinationURL: targetFileURL,
                tags: normalizedTags,
                coverJPEGData: selectedCover?.jpegData,
                coverDimensions: coverDimensions
            )
        }

        if let selectedCover {
            let coverURL = tempAlbumURL.appendingPathComponent("cover.jpg", isDirectory: false)
            try selectedCover.jpegData.write(to: coverURL, options: .atomic)
        }

        // Move normalized album into canonical destination.
        if fm.fileExists(atPath: destinationURL.path) {
            if duplicateResolution == .replaceExisting {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: tempAlbumURL)
            } else {
                let disambiguator = buildQualityDisambiguator(from: rawParsed.map(\.metadata))
                destinationURL = findAvailableEditionFolderURL(
                    artistFolderURL: artistFolderURL,
                    album: albumTitle,
                    year: albumYear,
                    edition: editionHint,
                    baseDisambiguator: disambiguator
                )
                try fm.moveItem(at: tempAlbumURL, to: destinationURL)
            }
        } else {
            try fm.moveItem(at: tempAlbumURL, to: destinationURL)
        }
        movedAlbum = true

        // Clean up staging folder ONLY after all destination files succeeded.
        try? fm.removeItem(at: stagedURL)
        removeQuarantineRecordsMatching(path: stagedURL.path)

        // Non-destructive DSP audio quality inspection on the imported destination folder.
        let qualityCheck = AudioQualityInspector.inspectFolder(at: destinationURL, maxTracks: 3)
        let qualitySummary: String?
        if qualityCheck.overallVerdict != .inconclusive {
            var parts = [qualityCheck.overallVerdict.shortBadge(isRU: true)]
            if let avgDR = qualityCheck.averageDR {
                parts.append(String(format: "DR%02d", avgDR))
            }
            qualitySummary = parts.joined(separator: " · ")
        } else {
            qualitySummary = nil
        }
        let qualityWarnings = qualityCheck.trackReports
            .filter { $0.verdict.isSuspicious }
            .map { "\($0.fileName): \($0.verdict.explanation(isRU: true))" }

        let report = SoulseekImportReport(
            albumTitle: albumTitle,
            artist: albumArtist,
            trackCount: sortedTracks.count,
            formatSummary: formatSummary,
            hasCover: selectedCover != nil,
            destinationPath: destinationURL.path,
            tagMismatches: tagMismatches,
            qualitySummary: qualitySummary,
            qualityWarnings: qualityWarnings
        )
        return .imported(report)
    }

    // MARK: - Quarantine Persistence

    public func loadQuarantineItems() -> [SoulseekQuarantineItem] {
        guard let data = try? Data(contentsOf: quarantineIndexURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([SoulseekQuarantineItem].self, from: data)) ?? []
    }

    public func removeQuarantineItem(id: String) throws {
        var items = loadQuarantineItems()
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            return
        }
        let removed = items.remove(at: index)
        try saveQuarantineItems(items)

        let folderURL = URL(fileURLWithPath: removed.stagedFolderPath)
        if folderURL.path.hasPrefix(quarantineRootURL.path),
           FileManager.default.fileExists(atPath: folderURL.path) {
            try? FileManager.default.removeItem(at: folderURL)
        }
    }

    private func moveToQuarantine(
        stagedURL: URL,
        displayName: String,
        reason: String,
        edition: SoulseekEdition
    ) throws -> SoulseekQuarantineItem {
        let fm = FileManager.default
        try fm.createDirectory(at: quarantineRootURL, withIntermediateDirectories: true)

        let destinationPath: String
        if stagedURL.path.hasPrefix(quarantineRootURL.path) {
            destinationPath = stagedURL.path
        } else {
            let id = UUID().uuidString
            let safeName = SoulseekPathFormatter.sanitizeComponent(stagedURL.lastPathComponent)
            let targetURL = quarantineRootURL.appendingPathComponent("\(safeName)-\(id.prefix(8))", isDirectory: true)
            do {
                try fm.moveItem(at: stagedURL, to: targetURL)
                destinationPath = targetURL.path
            } catch {
                destinationPath = stagedURL.path
            }
        }

        let item = SoulseekQuarantineItem(
            stagedFolderPath: destinationPath,
            displayName: displayName,
            reason: reason,
            isVinyl: edition == .vinyl,
            createdAt: Date()
        )

        var items = loadQuarantineItems()
        items.removeAll { $0.stagedFolderPath == destinationPath }
        items.insert(item, at: 0)
        try saveQuarantineItems(items)

        return item
    }

    private func saveQuarantineItems(_ items: [SoulseekQuarantineItem]) throws {
        try FileManager.default.createDirectory(at: quarantineRootURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(items)
        try data.write(to: quarantineIndexURL, options: .atomic)
    }

    private func removeQuarantineRecordsMatching(path: String) {
        var items = loadQuarantineItems()
        let beforeCount = items.count
        items.removeAll { $0.stagedFolderPath == path }
        if items.count != beforeCount {
            try? saveQuarantineItems(items)
        }
    }

    // MARK: - Verification Checks

    private func findTrackNumberingGapReason(in tracks: [ParsedTrack]) -> String? {
        let grouped = Dictionary(grouping: tracks, by: \.discNumber)
        let sortedDiscs = grouped.keys.sorted()
        var discReports: [String] = []

        for disc in sortedDiscs {
            let numbers = Set(grouped[disc, default: []].compactMap(\.trackNumber).filter { $0 > 0 })
            guard let maxTrack = numbers.max(), maxTrack > 0 else { continue }
            let missing = (1...maxTrack).filter { !numbers.contains($0) }
            guard !missing.isEmpty else { continue }

            let missingText = missing.map { String(format: "%02d", $0) }.joined(separator: ", ")
            if sortedDiscs.count > 1 {
                discReports.append("CD\(disc): \(missingText)")
            } else {
                discReports.append(missingText)
            }
        }

        guard !discReports.isEmpty else { return nil }
        return "Неполный альбом: пропущены треки \(discReports.joined(separator: "; "))"
    }

    private func findSuspiciousBitrateReason(in tracks: [ParsedTrack]) -> String? {
        for track in tracks {
            let duration = track.metadata.duration
            guard duration >= 45.0, track.fileSize > 0 else { continue }

            let bitrateKbps = (Double(track.fileSize) * 8.0) / duration / 1000.0
            if bitrateKbps < 320.0 {
                return "Подозрительный источник: битрейт не соответствует FLAC (\(Int(bitrateKbps)) kbps)"
            }

            if track.metadata.sampleRate >= 96_000 && track.metadata.bitDepth >= 24 && bitrateKbps < 1400.0 {
                let rateText = formatSampleRate(track.metadata.sampleRate)
                return "Подозрительный источник: битрейт не соответствует FLAC \(track.metadata.bitDepth)/\(rateText) (\(Int(bitrateKbps)) kbps)"
            }
        }
        return nil
    }

    // MARK: - Duplicate Detection

    private func detectDuplicate(
        stagedURL: URL,
        artistFolderURL: URL,
        canonicalDestinationURL: URL,
        albumTitle: String,
        artist: String,
        edition: SoulseekEdition,
        incomingFormatSummary: String,
        incomingTrackCount: Int,
        incomingHashes: [String]
    ) -> SoulseekDuplicateConflict? {
        let fm = FileManager.default
        let incomingSummary = formatSummaryLine(
            format: incomingFormatSummary,
            trackCount: incomingTrackCount,
            edition: edition
        )

        // (a) Check canonical destination folder.
        if fm.fileExists(atPath: canonicalDestinationURL.path) {
            let existingFiles = collectFLACFiles(in: canonicalDestinationURL)
            if !existingFiles.isEmpty {
                let existingHashes = computeSortedAudioHashes(for: existingFiles)
                let existingMetas = existingFiles.compactMap { FLACMetadataParser.parse(url: $0) }
                let existingEdition: SoulseekEdition = canonicalDestinationURL.lastPathComponent.contains("[Vinyl]") ? .vinyl : .studio
                let existingSummary = formatSummaryLine(
                    format: buildFormatSummary(from: existingMetas),
                    trackCount: existingFiles.count,
                    edition: existingEdition
                )

                return SoulseekDuplicateConflict(
                    stagedFolderPath: stagedURL.path,
                    existingFolderPath: canonicalDestinationURL.path,
                    albumTitle: albumTitle,
                    artist: artist,
                    edition: edition,
                    incomingSummary: incomingSummary,
                    existingSummary: existingSummary,
                    isIdenticalByHash: !incomingHashes.isEmpty && incomingHashes == existingHashes
                )
            }
        }

        // (b) Check sibling album folders under the artist directory for identical audio hashes.
        guard !incomingHashes.isEmpty,
              let siblingFolders = try? fm.contentsOfDirectory(
                  at: artistFolderURL,
                  includingPropertiesForKeys: [.isDirectoryKey],
                  options: [.skipsHiddenFiles]
              )
        else {
            return nil
        }

        for folder in siblingFolders where folder.path != canonicalDestinationURL.path {
            let isDir = (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }

            let existingFiles = collectFLACFiles(in: folder)
            guard existingFiles.count == incomingHashes.count else { continue }

            let existingHashes = computeSortedAudioHashes(for: existingFiles)
            if existingHashes == incomingHashes {
                let existingMetas = existingFiles.compactMap { FLACMetadataParser.parse(url: $0) }
                let existingEdition: SoulseekEdition = folder.lastPathComponent.contains("[Vinyl]") ? .vinyl : .studio
                let existingSummary = formatSummaryLine(
                    format: buildFormatSummary(from: existingMetas),
                    trackCount: existingFiles.count,
                    edition: existingEdition
                )

                return SoulseekDuplicateConflict(
                    stagedFolderPath: stagedURL.path,
                    existingFolderPath: folder.path,
                    albumTitle: albumTitle,
                    artist: artist,
                    edition: edition,
                    incomingSummary: incomingSummary,
                    existingSummary: existingSummary,
                    isIdenticalByHash: true
                )
            }
        }

        return nil
    }

    private func computeSortedAudioHashes(for urls: [URL]) -> [String] {
        urls.compactMap { sha256Hex(ofFileAt: $0) }.sorted()
    }

    private func sha256Hex(ofFileAt url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        // Skip FLAC metadata blocks so identical audio matches regardless of tag/cover normalization.
        let audioOffset = flacAudioFramesOffset(handle: handle)
        try? handle.seek(toOffset: audioOffset)

        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func flacAudioFramesOffset(handle: FileHandle) -> UInt64 {
        guard let magic = try? handle.read(upToCount: 4),
              magic.count == 4,
              magic[0] == 0x66, magic[1] == 0x4C, magic[2] == 0x61, magic[3] == 0x43
        else {
            return 0
        }

        var offset: UInt64 = 4
        while let header = try? handle.read(upToCount: 4), header.count == 4 {
            let isLast = (header[0] & 0x80) != 0
            let length = UInt64(header[1]) << 16 | UInt64(header[2]) << 8 | UInt64(header[3])
            offset += 4 + length
            if isLast {
                return offset
            }
            do {
                try handle.seek(toOffset: offset)
            } catch {
                return 0
            }
        }
        return 0
    }

    // MARK: - Utilities

    private func collectFLACFiles(in rootURL: URL) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var files: [URL] = []
        for case let url as URL in enumerator {
            guard url.pathExtension.lowercased() == "flac" else { continue }
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? true
            if isFile {
                files.append(url)
            }
        }
        return files.sorted { $0.path < $1.path }
    }

    private func findAvailableEditionFolderURL(
        artistFolderURL: URL,
        album: String,
        year: Int?,
        edition: SoulseekEdition,
        baseDisambiguator: String
    ) -> URL {
        let fm = FileManager.default
        let primaryName = SoulseekPathFormatter.albumFolderName(
            album: album,
            year: year,
            edition: edition,
            disambiguator: baseDisambiguator
        )
        let primaryURL = artistFolderURL.appendingPathComponent(primaryName, isDirectory: true)
        if !fm.fileExists(atPath: primaryURL.path) {
            return primaryURL
        }

        for index in 2...99 {
            let candidateName = SoulseekPathFormatter.albumFolderName(
                album: album,
                year: year,
                edition: edition,
                disambiguator: "\(baseDisambiguator) \(index)"
            )
            let candidateURL = artistFolderURL.appendingPathComponent(candidateName, isDirectory: true)
            if !fm.fileExists(atPath: candidateURL.path) {
                return candidateURL
            }
        }

        return artistFolderURL.appendingPathComponent(
            SoulseekPathFormatter.albumFolderName(
                album: album,
                year: year,
                edition: edition,
                disambiguator: UUID().uuidString.prefix(6).description
            ),
            isDirectory: true
        )
    }

    private func mostCommonNonEmpty(_ values: [String]) -> String? {
        var counts: [String: Int] = [:]
        var firstOrder: [String] = []

        for raw in values {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if counts[trimmed] == nil {
                firstOrder.append(trimmed)
                counts[trimmed] = 0
            }
            counts[trimmed, default: 0] += 1
        }

        return firstOrder.max { (counts[$0] ?? 0) < (counts[$1] ?? 0) }
    }

    private func buildFormatSummary(from metas: [FLACMetadata]) -> String {
        guard let first = metas.first(where: { $0.sampleRate > 0 }) else {
            return "FLAC"
        }
        let bitDepth = metas.map(\.bitDepth).max() ?? first.bitDepth
        let sampleRate = metas.map(\.sampleRate).max() ?? first.sampleRate
        return "FLAC \(bitDepth)/\(formatSampleRate(sampleRate))"
    }

    private func buildQualityDisambiguator(from metas: [FLACMetadata]) -> String {
        let bitDepth = metas.map(\.bitDepth).max() ?? 16
        let sampleRate = metas.map(\.sampleRate).max() ?? 44_100
        return "\(bitDepth)-\(formatSampleRate(sampleRate))"
    }

    private func formatSampleRate(_ sampleRate: Int) -> String {
        if sampleRate % 1000 == 0 {
            return "\(sampleRate / 1000)"
        }
        let khz = Double(sampleRate) / 1000.0
        return String(format: "%.1f", khz)
    }

    private func formatSummaryLine(format: String, trackCount: Int, edition: SoulseekEdition) -> String {
        let editionLabel = edition == .vinyl ? "Vinyl" : "Studio"
        return "\(format), \(trackCount) треков, \(editionLabel)"
    }

    private func titlesClearlyDisagree(tagTitle: String, fileTitle: String) -> Bool {
        let normTag = normalizeForComparison(tagTitle)
        let normFile = normalizeForComparison(fileTitle)
        guard !normTag.isEmpty, !normFile.isEmpty else { return false }
        if normTag == normFile { return false }
        if normTag.contains(normFile) || normFile.contains(normTag) { return false }
        return true
    }

    private func normalizeForComparison(_ value: String) -> String {
        value.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
