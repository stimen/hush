import Foundation

public struct NormalizedTrackTags: Equatable, Sendable {
    public var artist: String
    public var albumArtist: String
    public var album: String
    public var year: Int?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var title: String
    public var genre: String?

    public init(
        artist: String,
        albumArtist: String,
        album: String,
        year: Int? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        title: String,
        genre: String? = nil
    ) {
        self.artist = artist
        self.albumArtist = albumArtist
        self.album = album
        self.year = year
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.title = title
        self.genre = genre
    }
}

public enum FLACTagNormalizerError: Error, LocalizedError, Sendable {
    case invalidMagic
    case truncatedBlock
    case invalidBlockLength(Int)
    case missingStreamInfo
    case ioFailure(String)

    public var errorDescription: String? {
        switch self {
        case .invalidMagic:
            return "File does not start with a valid FLAC header."
        case .truncatedBlock:
            return "FLAC metadata block is truncated."
        case .invalidBlockLength(let length):
            return "FLAC metadata block length is out of range: \(length)."
        case .missingStreamInfo:
            return "FLAC file is missing a STREAMINFO block."
        case .ioFailure(let message):
            return "FLAC I/O error: \(message)"
        }
    }
}

/// Pure-Swift binary FLAC metadata normalizer.
/// Rewrites `VORBIS_COMMENT` and optional `PICTURE` blocks while preserving audio frames verbatim.
public enum FLACTagNormalizer {
    private static let flacMagic: [UInt8] = [0x66, 0x4C, 0x61, 0x43] // "fLaC"
    private static let vendorString = "Hush Normalizer"
    private static let maxBlockBytes = 0xFF_FFFF // 24-bit FLAC metadata block length limit (16 MiB - 1)
    private static let streamCopyChunkSize = 256 * 1024

    private static let preservedBlockTypes: Set<UInt8> = [
        0, // STREAMINFO
        2, // APPLICATION
        3, // SEEKTABLE
        5  // CUESHEET
    ]

    private static let spamSubstrings: [String] = [
        "www.",
        "http://",
        "https://",
        "downloaded from",
        "ripped by",
        ".ru",
        ".com",
        ".org"
    ]

    private static let shortUppercaseGenres: Set<String> = [
        "EDM", "IDM", "EBM", "OST", "MPB", "R&B", "DNB", "UKG", "SKA"
    ]

    private static let preservedLyricsKeys: Set<String> = [
        "LYRICS",
        "SYNCEDLYRICS",
        "UNSYNCEDLYRICS",
        "UNSYNCED LYRICS"
    ]

    // MARK: - Public Helpers

    public static func normalizeGenre(_ raw: String?) -> String? {
        guard let raw else { return nil }

        // Strip URLs and junk domain tokens.
        var cleaned = raw
        if let urlRegex = try? NSRegularExpression(
            pattern: #"(?i)(https?://\S+|www\.\S+|\b\S+\.(ru|com|org|net|info|io)\b)"#
        ) {
            let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
            cleaned = urlRegex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: " ")
        }

        // Remove control characters, trim whitespace, and collapse multiple spaces.
        cleaned = cleaned
            .components(separatedBy: .controlCharacters)
            .joined(separator: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-_/|")))

        guard !cleaned.isEmpty else { return nil }

        let words = cleaned.split(separator: " ").map { token -> String in
            normalizeGenreWord(String(token))
        }
        let result = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    public static func isSpamComment(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return spamSubstrings.contains { lowercased.contains($0) }
    }

    // MARK: - Metadata Rewrite

    /// Reads `sourceURL`, normalizes metadata blocks, and writes the result atomically to `destinationURL`.
    /// Never mutates `sourceURL` in place.
    public static func rewriteMetadata(
        sourceURL: URL,
        destinationURL: URL,
        tags: NormalizedTrackTags,
        coverJPEGData: Data?,
        coverDimensions: (width: Int, height: Int)?
    ) throws {
        let readHandle: FileHandle
        do {
            readHandle = try FileHandle(forReadingFrom: sourceURL)
        } catch {
            throw FLACTagNormalizerError.ioFailure(error.localizedDescription)
        }
        defer { try? readHandle.close() }

        guard let magicData = try readExact(from: readHandle, count: 4),
              magicData.elementsEqual(flacMagic)
        else {
            throw FLACTagNormalizerError.invalidMagic
        }

        var streamInfoBlock: Data?
        var otherPreservedBlocks: [(type: UInt8, payload: Data)] = []
        var preservedLyrics: [(key: String, value: String)] = []
        var existingFrontPicture: Data?
        var existingFallbackPicture: Data?

        while true {
            guard let blockHeader = try readExact(from: readHandle, count: 4) else {
                throw FLACTagNormalizerError.truncatedBlock
            }

            let b0 = blockHeader[blockHeader.startIndex]
            let b1 = blockHeader[blockHeader.startIndex + 1]
            let b2 = blockHeader[blockHeader.startIndex + 2]
            let b3 = blockHeader[blockHeader.startIndex + 3]

            let isLast = (b0 & 0x80) != 0
            let blockType = b0 & 0x7F
            let length = (Int(b1) << 16) | (Int(b2) << 8) | Int(b3)

            guard length >= 0, length <= maxBlockBytes else {
                throw FLACTagNormalizerError.invalidBlockLength(length)
            }

            if preservedBlockTypes.contains(blockType) {
                guard let payload = try readExact(from: readHandle, count: length) else {
                    throw FLACTagNormalizerError.truncatedBlock
                }
                if blockType == 0 {
                    streamInfoBlock = payload
                } else {
                    otherPreservedBlocks.append((type: blockType, payload: payload))
                }
            } else if blockType == 4 { // VORBIS_COMMENT
                guard let payload = try readExact(from: readHandle, count: length) else {
                    throw FLACTagNormalizerError.truncatedBlock
                }
                preservedLyrics.append(contentsOf: extractNonSpamLyrics(from: payload))
            } else if blockType == 6 { // PICTURE
                if coverJPEGData == nil {
                    guard let payload = try readExact(from: readHandle, count: length) else {
                        throw FLACTagNormalizerError.truncatedBlock
                    }
                    if let pictureType = readUInt32BE(payload, at: payload.startIndex) {
                        if pictureType == 3 && existingFrontPicture == nil {
                            existingFrontPicture = payload
                        } else if existingFallbackPicture == nil {
                            existingFallbackPicture = payload
                        }
                    } else if existingFallbackPicture == nil {
                        existingFallbackPicture = payload
                    }
                } else {
                    try skipBytes(in: readHandle, count: length)
                }
            } else {
                try skipBytes(in: readHandle, count: length)
            }

            if isLast {
                break
            }
        }

        guard let streamInfoBlock else {
            throw FLACTagNormalizerError.missingStreamInfo
        }

        // Assemble blocks in canonical order: STREAMINFO first, preserved blocks, VORBIS_COMMENT, PICTURE.
        var blocks: [(type: UInt8, payload: Data)] = [
            (type: 0, payload: streamInfoBlock)
        ]
        blocks.append(contentsOf: otherPreservedBlocks)

        let vorbisPayload = buildVorbisCommentPayload(tags: tags, preservedLyrics: preservedLyrics)
        guard vorbisPayload.count <= maxBlockBytes else {
            throw FLACTagNormalizerError.invalidBlockLength(vorbisPayload.count)
        }
        blocks.append((type: 4, payload: vorbisPayload))

        if let coverJPEGData, !coverJPEGData.isEmpty {
            let width = max(0, coverDimensions?.width ?? 0)
            let height = max(0, coverDimensions?.height ?? 0)
            let picturePayload = buildPicturePayload(
                jpegData: coverJPEGData,
                width: width,
                height: height
            )
            if picturePayload.count <= maxBlockBytes {
                blocks.append((type: 6, payload: picturePayload))
            }
        } else if let preservedPicture = existingFrontPicture ?? existingFallbackPicture {
            blocks.append((type: 6, payload: preservedPicture))
        }

        let audioStartOffset = try readHandle.offset()

        let fm = FileManager.default
        let destinationDir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)

        let tempURL = destinationDir.appendingPathComponent(".hush-tmp-\(UUID().uuidString).flac")
        guard fm.createFile(atPath: tempURL.path, contents: nil) else {
            throw FLACTagNormalizerError.ioFailure("Unable to create temporary file at \(tempURL.path)")
        }

        var movedToDestination = false
        defer {
            if !movedToDestination {
                try? fm.removeItem(at: tempURL)
            }
        }

        do {
            let writeHandle = try FileHandle(forWritingTo: tempURL)
            defer { try? writeHandle.close() }

            try writeHandle.write(contentsOf: Data(flacMagic))

            for (index, block) in blocks.enumerated() {
                let isLast = (index == blocks.count - 1)
                let length = block.payload.count
                let header: [UInt8] = [
                    (isLast ? 0x80 : 0x00) | (block.type & 0x7F),
                    UInt8((length >> 16) & 0xFF),
                    UInt8((length >> 8) & 0xFF),
                    UInt8(length & 0xFF)
                ]
                try writeHandle.write(contentsOf: Data(header))
                try writeHandle.write(contentsOf: block.payload)
            }

            try readHandle.seek(toOffset: audioStartOffset)
            while true {
                guard let chunk = try readHandle.read(upToCount: streamCopyChunkSize), !chunk.isEmpty else {
                    break
                }
                try writeHandle.write(contentsOf: chunk)
            }

            try writeHandle.synchronize()
        } catch let error as FLACTagNormalizerError {
            throw error
        } catch {
            throw FLACTagNormalizerError.ioFailure(error.localizedDescription)
        }

        do {
            if fm.fileExists(atPath: destinationURL.path) {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: destinationURL)
            }
            movedToDestination = true
        } catch {
            throw FLACTagNormalizerError.ioFailure(error.localizedDescription)
        }
    }

    // MARK: - Block Builders

    private static func buildVorbisCommentPayload(
        tags: NormalizedTrackTags,
        preservedLyrics: [(key: String, value: String)]
    ) -> Data {
        var entries: [String] = []
        entries.append("ARTIST=\(tags.artist)")
        entries.append("ALBUMARTIST=\(tags.albumArtist)")
        entries.append("ALBUM=\(tags.album)")
        entries.append("TITLE=\(tags.title)")

        if let year = tags.year, year > 0 {
            entries.append("DATE=\(year)")
        }
        if let trackNumber = tags.trackNumber, trackNumber > 0 {
            entries.append("TRACKNUMBER=\(trackNumber)")
        }
        if let discNumber = tags.discNumber, discNumber > 0 {
            entries.append("DISCNUMBER=\(discNumber)")
        }
        if let genre = normalizeGenre(tags.genre) {
            entries.append("GENRE=\(genre)")
        }

        for (key, value) in preservedLyrics {
            entries.append("\(key)=\(value)")
        }

        var payload = Data()
        let vendorData = Data(vendorString.utf8)
        appendUInt32LE(UInt32(vendorData.count), to: &payload)
        payload.append(vendorData)

        appendUInt32LE(UInt32(entries.count), to: &payload)
        for entry in entries {
            let entryData = Data(entry.utf8)
            appendUInt32LE(UInt32(entryData.count), to: &payload)
            payload.append(entryData)
        }

        return payload
    }

    private static func buildPicturePayload(
        jpegData: Data,
        width: Int,
        height: Int
    ) -> Data {
        let mimeData = Data("image/jpeg".utf8)
        var payload = Data()
        appendUInt32BE(3, to: &payload) // Front Cover
        appendUInt32BE(UInt32(mimeData.count), to: &payload)
        payload.append(mimeData)
        appendUInt32BE(0, to: &payload) // Empty description
        appendUInt32BE(UInt32(max(0, width)), to: &payload)
        appendUInt32BE(UInt32(max(0, height)), to: &payload)
        appendUInt32BE(24, to: &payload) // Color depth
        appendUInt32BE(0, to: &payload) // Non-indexed colors
        appendUInt32BE(UInt32(jpegData.count), to: &payload)
        payload.append(jpegData)
        return payload
    }

    // MARK: - Vorbis Lyrics Extraction

    private static func extractNonSpamLyrics(from payload: Data) -> [(key: String, value: String)] {
        let end = payload.endIndex
        var cursor = payload.startIndex

        guard let vendorLength = readUInt32LE(payload, at: cursor) else { return [] }
        cursor += 4
        let vendorCount = Int(vendorLength)
        guard vendorCount >= 0, cursor <= end - vendorCount else { return [] }
        cursor += vendorCount

        guard let commentCount = readUInt32LE(payload, at: cursor) else { return [] }
        cursor += 4

        var results: [(key: String, value: String)] = []
        var seenKeys: Set<String> = []

        for _ in 0..<commentCount {
            guard let itemLength = readUInt32LE(payload, at: cursor) else { break }
            cursor += 4
            let byteCount = Int(itemLength)
            guard byteCount >= 0, cursor <= end - byteCount else { break }
            let slice = payload[cursor..<(cursor + byteCount)]
            cursor += byteCount

            guard let entry = String(data: slice, encoding: .utf8),
                  let equalsIndex = entry.firstIndex(of: "=")
            else {
                continue
            }

            let rawKey = entry[..<equalsIndex].trimmingCharacters(in: .whitespaces).uppercased()
            guard preservedLyricsKeys.contains(rawKey) else { continue }

            let normalizedKey = (rawKey == "UNSYNCED LYRICS") ? "UNSYNCEDLYRICS" : rawKey
            let value = entry[entry.index(after: equalsIndex)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard !value.isEmpty,
                  !isSpamComment(value),
                  !seenKeys.contains(normalizedKey)
            else {
                continue
            }

            seenKeys.insert(normalizedKey)
            results.append((key: normalizedKey, value: value))
        }

        return results
    }

    // MARK: - Genre Casing

    private static func normalizeGenreWord(_ word: String) -> String {
        let upper = word.uppercased()
        if shortUppercaseGenres.contains(upper) {
            return upper
        }

        if word.contains("-") {
            return word.split(separator: "-", omittingEmptySubsequences: false)
                .map { normalizeGenreSegment(String($0)) }
                .joined(separator: "-")
        }

        if word.contains("/") {
            return word.split(separator: "/", omittingEmptySubsequences: false)
                .map { normalizeGenreSegment(String($0)) }
                .joined(separator: "/")
        }

        return normalizeGenreSegment(word)
    }

    private static func normalizeGenreSegment(_ segment: String) -> String {
        guard !segment.isEmpty else { return "" }
        let upper = segment.uppercased()
        if shortUppercaseGenres.contains(upper) {
            return upper
        }
        let lower = segment.lowercased()
        let first = lower.prefix(1).uppercased()
        let rest = lower.dropFirst()
        return first + rest
    }

    // MARK: - Binary Helpers

    private static func readExact(from handle: FileHandle, count: Int) throws -> Data? {
        if count == 0 { return Data() }
        guard let data = try handle.read(upToCount: count), data.count == count else {
            return nil
        }
        return data
    }

    private static func skipBytes(in handle: FileHandle, count: Int) throws {
        if count == 0 { return }
        let current = try handle.offset()
        try handle.seek(toOffset: current + UInt64(count))
    }

    private static func readUInt32LE(_ data: Data, at index: Int) -> UInt32? {
        guard index >= data.startIndex, index <= data.endIndex - 4 else { return nil }
        return UInt32(data[index])
            | (UInt32(data[index + 1]) << 8)
            | (UInt32(data[index + 2]) << 16)
            | (UInt32(data[index + 3]) << 24)
    }

    private static func readUInt32BE(_ data: Data, at index: Int) -> UInt32? {
        guard index >= data.startIndex, index <= data.endIndex - 4 else { return nil }
        return (UInt32(data[index]) << 24)
            | (UInt32(data[index + 1]) << 16)
            | (UInt32(data[index + 2]) << 8)
            | UInt32(data[index + 3])
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }

    private static func appendUInt32BE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }
}
