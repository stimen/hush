import CryptoKit
import Foundation

public struct FLACMetadata: Sendable, Equatable {
    public var sampleRate: Int
    public var channels: Int
    public var bitDepth: Int
    public var totalSamples: UInt64
    public var duration: TimeInterval

    public var title: String?
    public var artist: String?
    public var albumArtist: String?
    public var album: String?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var year: Int?
    public var genre: String?

    public var pictureHash: String?
    public var hasPicture: Bool { pictureHash != nil }

    public init(
        sampleRate: Int = 0,
        channels: Int = 0,
        bitDepth: Int = 0,
        totalSamples: UInt64 = 0,
        duration: TimeInterval = 0,
        title: String? = nil,
        artist: String? = nil,
        albumArtist: String? = nil,
        album: String? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        year: Int? = nil,
        genre: String? = nil,
        pictureHash: String? = nil
    ) {
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitDepth = bitDepth
        self.totalSamples = totalSamples
        self.duration = duration
        self.title = title
        self.artist = artist
        self.albumArtist = albumArtist
        self.album = album
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.year = year
        self.genre = genre
        self.pictureHash = pictureHash
    }
}

/// Fast pure-Swift binary metadata parser for local `.flac` files.
/// Reads `STREAMINFO` (0), `VORBIS_COMMENT` (4), and `PICTURE` (6) blocks without decoding audio frames.
public enum FLACMetadataParser {
    private static let magic: [UInt8] = [0x66, 0x4C, 0x61, 0x43] // "fLaC"
    private static let id3Prefix: [UInt8] = [0x49, 0x44, 0x33]   // "ID3"
    private static let maxBlockBytes = 64 * 1024 * 1024
    private static let maxStackedID3Tags = 4

    public static func parse(data: Data) -> FLACMetadata? {
        var reader = DataReader(data: data)
        return parse(from: &reader)
    }

    public static func parse(url: URL) -> FLACMetadata? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        var reader = FileReader(handle: handle)
        return parse(from: &reader)
    }

    public static func extractPictureData(from data: Data) -> Data? {
        var reader = DataReader(data: data)
        return extractPicture(from: &reader)
    }

    public static func extractPictureData(from url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        var reader = FileReader(handle: handle)
        return extractPicture(from: &reader)
    }

    public static func extractLyrics(from data: Data) -> String? {
        var reader = DataReader(data: data)
        return extractLyricsBlock(from: &reader)
    }

    public static func extractLyrics(from url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        var reader = FileReader(handle: handle)
        return extractLyricsBlock(from: &reader)
    }

    public static func sha256ArtworkKey(for imageData: Data) -> String {
        let digest = SHA256.hash(data: imageData)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "art_\(hex)"
    }

    // MARK: - Core Block Traversal

    /// Advances past any leading ID3v2 tag(s) prepended to a FLAC file and verifies the `fLaC` marker.
    private static func advanceToFLACMagic<R: BlockReader>(in reader: inout R) -> Bool {
        for _ in 0 ... maxStackedID3Tags {
            guard let header = reader.readBytes(4) else {
                return false
            }
            if header.elementsEqual(magic) {
                return true
            }
            if header.prefix(3).elementsEqual(id3Prefix) {
                // ID3v2 header is 10 bytes total: "ID3" (3) + version (2) + flags (1) + synchsafe size (4).
                // We already consumed 4 bytes ("ID3" + major version); read the remaining 6 bytes.
                guard let tail = reader.readBytes(6) else {
                    return false
                }
                let base = tail.startIndex
                let flags = tail[base + 1]
                let s0 = tail[base + 2]
                let s1 = tail[base + 3]
                let s2 = tail[base + 4]
                let s3 = tail[base + 5]
                guard ((s0 | s1 | s2 | s3) & 0x80) == 0 else {
                    return false
                }
                let payloadSize = (Int(s0) << 21) | (Int(s1) << 14) | (Int(s2) << 7) | Int(s3)
                let footerSize = (flags & 0x10) != 0 ? 10 : 0
                let skipTotal = payloadSize + footerSize
                guard skipTotal >= 0, skipTotal <= maxBlockBytes, reader.skip(skipTotal) else {
                    return false
                }
                continue
            }
            return false
        }
        return false
    }

    private static func parse<R: BlockReader>(from reader: inout R) -> FLACMetadata? {
        guard advanceToFLACMagic(in: &reader) else {
            return nil
        }

        var metadata = FLACMetadata()
        var hasStreamInfo = false
        var bestPictureType: UInt32?

        while let blockHeader = reader.readBytes(4) {
            let b0 = blockHeader[blockHeader.startIndex]
            let b1 = blockHeader[blockHeader.startIndex + 1]
            let b2 = blockHeader[blockHeader.startIndex + 2]
            let b3 = blockHeader[blockHeader.startIndex + 3]

            let isLast = (b0 & 0x80) != 0
            let blockType = b0 & 0x7F
            let length = (Int(b1) << 16) | (Int(b2) << 8) | Int(b3)

            guard length >= 0, length <= maxBlockBytes else {
                break
            }

            switch blockType {
            case 0: // STREAMINFO
                guard let payload = reader.readBytes(length) else { return nil }
                if let streamInfo = parseStreamInfo(payload) {
                    metadata.sampleRate = streamInfo.sampleRate
                    metadata.channels = streamInfo.channels
                    metadata.bitDepth = streamInfo.bitDepth
                    metadata.totalSamples = streamInfo.totalSamples
                    metadata.duration = streamInfo.duration
                    hasStreamInfo = true
                }

            case 4: // VORBIS_COMMENT
                guard let payload = reader.readBytes(length) else { break }
                parseVorbisComment(payload, into: &metadata)

            case 6: // PICTURE
                guard let payload = reader.readBytes(length) else { break }
                if let picture = parsePicture(payload) {
                    // Prefer picture type 3 (Front Cover); otherwise keep first valid picture.
                    if picture.type == 3 || bestPictureType == nil {
                        metadata.pictureHash = sha256ArtworkKey(for: picture.data)
                        bestPictureType = picture.type
                    }
                }

            default:
                if !reader.skip(length) {
                    return hasStreamInfo ? metadata : nil
                }
            }

            if isLast {
                break
            }
        }

        return hasStreamInfo ? metadata : nil
    }

    private static func extractPicture<R: BlockReader>(from reader: inout R) -> Data? {
        guard advanceToFLACMagic(in: &reader) else {
            return nil
        }

        var fallbackPicture: Data?

        while let blockHeader = reader.readBytes(4) {
            let b0 = blockHeader[blockHeader.startIndex]
            let b1 = blockHeader[blockHeader.startIndex + 1]
            let b2 = blockHeader[blockHeader.startIndex + 2]
            let b3 = blockHeader[blockHeader.startIndex + 3]

            let isLast = (b0 & 0x80) != 0
            let blockType = b0 & 0x7F
            let length = (Int(b1) << 16) | (Int(b2) << 8) | Int(b3)

            guard length >= 0, length <= maxBlockBytes else {
                break
            }

            if blockType == 6 {
                guard let payload = reader.readBytes(length) else { break }
                if let picture = parsePicture(payload) {
                    if picture.type == 3 {
                        return picture.data
                    }
                    if fallbackPicture == nil {
                        fallbackPicture = picture.data
                    }
                }
            } else {
                if !reader.skip(length) {
                    break
                }
            }

            if isLast {
                break
            }
        }

        return fallbackPicture
    }

    private static func extractLyricsBlock<R: BlockReader>(from reader: inout R) -> String? {
        guard advanceToFLACMagic(in: &reader) else {
            return nil
        }

        while let blockHeader = reader.readBytes(4) {
            let b0 = blockHeader[blockHeader.startIndex]
            let b1 = blockHeader[blockHeader.startIndex + 1]
            let b2 = blockHeader[blockHeader.startIndex + 2]
            let b3 = blockHeader[blockHeader.startIndex + 3]

            let isLast = (b0 & 0x80) != 0
            let blockType = b0 & 0x7F
            let length = (Int(b1) << 16) | (Int(b2) << 8) | Int(b3)

            guard length >= 0, length <= maxBlockBytes else {
                break
            }

            if blockType == 4 {
                guard let payload = reader.readBytes(length) else { break }
                if let lyrics = parseLyricsFromVorbisComment(payload) {
                    return lyrics
                }
            } else {
                if !reader.skip(length) {
                    break
                }
            }

            if isLast {
                break
            }
        }

        return nil
    }

    private static func parseLyricsFromVorbisComment(_ payload: Data) -> String? {
        let end = payload.endIndex
        var cursor = payload.startIndex

        guard let vendorLength = readUInt32LE(payload, at: cursor) else { return nil }
        cursor += 4

        let vendorCount = Int(vendorLength)
        guard vendorCount >= 0, cursor <= end - vendorCount else { return nil }
        cursor += vendorCount

        guard let commentCount = readUInt32LE(payload, at: cursor) else { return nil }
        cursor += 4

        var unsyncedFallback: String?

        for _ in 0 ..< commentCount {
            guard let itemLength = readUInt32LE(payload, at: cursor) else { break }
            cursor += 4

            let byteCount = Int(itemLength)
            guard byteCount >= 0, cursor <= end - byteCount else { break }
            let slice = payload[cursor ..< cursor + byteCount]
            cursor += byteCount

            guard let comment = String(data: slice, encoding: .utf8),
                  let equalsIndex = comment.firstIndex(of: "=")
            else {
                continue
            }

            let key = comment[..<equalsIndex].trimmingCharacters(in: .whitespaces).uppercased()
            let value = comment[comment.index(after: equalsIndex)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }

            switch key {
            case "SYNCEDLYRICS", "LYRICS":
                return value
            case "UNSYNCEDLYRICS", "UNSYNCED LYRICS":
                if unsyncedFallback == nil {
                    unsyncedFallback = value
                }
            default:
                break
            }
        }

        return unsyncedFallback
    }

    // MARK: - Block Decoders

    private struct StreamInfo {
        let sampleRate: Int
        let channels: Int
        let bitDepth: Int
        let totalSamples: UInt64
        let duration: TimeInterval
    }

    private static func parseStreamInfo(_ payload: Data) -> StreamInfo? {
        guard payload.count >= 34 else { return nil }
        let base = payload.startIndex

        var packed: UInt64 = 0
        for i in 10 ..< 18 {
            packed = (packed << 8) | UInt64(payload[base + i])
        }

        let sampleRate = Int((packed >> 44) & 0xFFFFF)
        let channels = Int((packed >> 41) & 0x07) + 1
        let bitDepth = Int((packed >> 36) & 0x1F) + 1
        let totalSamples = packed & 0x0F_FFFF_FFFF

        let duration: TimeInterval = (sampleRate > 0 && totalSamples > 0)
            ? Double(totalSamples) / Double(sampleRate)
            : 0

        return StreamInfo(
            sampleRate: sampleRate,
            channels: channels,
            bitDepth: bitDepth,
            totalSamples: totalSamples,
            duration: duration
        )
    }

    private static func parseVorbisComment(_ payload: Data, into metadata: inout FLACMetadata) {
        let end = payload.endIndex
        var cursor = payload.startIndex

        guard let vendorLength = readUInt32LE(payload, at: cursor) else { return }
        cursor += 4

        let vendorCount = Int(vendorLength)
        guard vendorCount >= 0, cursor <= end - vendorCount else { return }
        cursor += vendorCount

        guard let commentCount = readUInt32LE(payload, at: cursor) else { return }
        cursor += 4

        for _ in 0 ..< commentCount {
            guard let itemLength = readUInt32LE(payload, at: cursor) else { break }
            cursor += 4

            let byteCount = Int(itemLength)
            guard byteCount >= 0, cursor <= end - byteCount else { break }
            let slice = payload[cursor ..< cursor + byteCount]
            cursor += byteCount

            guard let comment = String(data: slice, encoding: .utf8),
                  let equalsIndex = comment.firstIndex(of: "=")
            else {
                continue
            }

            let rawKey = comment[..<equalsIndex]
            let rawValue = comment[comment.index(after: equalsIndex)...]
            let key = rawKey.trimmingCharacters(in: .whitespaces).uppercased()
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }

            switch key {
            case "TITLE":
                if metadata.title == nil { metadata.title = value }
            case "ARTIST":
                if metadata.artist == nil { metadata.artist = value }
            case "ALBUMARTIST", "ALBUM ARTIST":
                if metadata.albumArtist == nil { metadata.albumArtist = value }
            case "ALBUM":
                if metadata.album == nil { metadata.album = value }
            case "TRACKNUMBER":
                if metadata.trackNumber == nil {
                    metadata.trackNumber = parseSlashLeadingInt(value)
                }
            case "DISCNUMBER":
                if metadata.discNumber == nil {
                    metadata.discNumber = parseSlashLeadingInt(value)
                }
            case "DATE", "YEAR":
                if metadata.year == nil {
                    metadata.year = parseYear(value)
                }
            case "GENRE":
                if metadata.genre == nil { metadata.genre = value }
            default:
                break
            }
        }
    }

    private struct ParsedPicture {
        let type: UInt32
        let data: Data
    }

    private static func parsePicture(_ payload: Data) -> ParsedPicture? {
        let end = payload.endIndex
        var cursor = payload.startIndex

        guard let pictureType = readUInt32BE(payload, at: cursor) else { return nil }
        cursor += 4

        guard let mimeLength = readUInt32BE(payload, at: cursor) else { return nil }
        cursor += 4
        guard cursor <= end - Int(mimeLength) else { return nil }
        cursor += Int(mimeLength)

        guard let descLength = readUInt32BE(payload, at: cursor) else { return nil }
        cursor += 4
        guard cursor <= end - Int(descLength) else { return nil }
        cursor += Int(descLength)

        // width (4) + height (4) + depth (4) + indexedColors (4) = 16 bytes
        guard cursor <= end - 16 else { return nil }
        cursor += 16

        guard let dataLength = readUInt32BE(payload, at: cursor) else { return nil }
        cursor += 4

        let byteCount = Int(dataLength)
        guard byteCount > 0, cursor <= end - byteCount else { return nil }
        let imageData = Data(payload[cursor ..< cursor + byteCount])

        return ParsedPicture(type: pictureType, data: imageData)
    }

    // MARK: - Primitives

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

    private static func parseSlashLeadingInt(_ value: String) -> Int? {
        let head = value.split(separator: "/", maxSplits: 1).first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? value
        return Int(head)
    }

    private static func parseYear(_ value: String) -> Int? {
        let digits = value.prefix(4)
        if digits.count == 4, digits.allSatisfy(\.isNumber), let year = Int(digits) {
            return year
        }
        return nil
    }
}

// MARK: - Streaming / Memory Readers

private protocol BlockReader {
    mutating func readBytes(_ count: Int) -> Data?
    mutating func skip(_ count: Int) -> Bool
}

private struct DataReader: BlockReader {
    let data: Data
    var cursor: Int

    init(data: Data) {
        self.data = data
        self.cursor = data.startIndex
    }

    mutating func readBytes(_ count: Int) -> Data? {
        guard count >= 0, cursor <= data.endIndex - count else { return nil }
        let slice = data[cursor ..< cursor + count]
        cursor += count
        return slice
    }

    mutating func skip(_ count: Int) -> Bool {
        guard count >= 0, cursor <= data.endIndex - count else { return false }
        cursor += count
        return true
    }
}

private struct FileReader: BlockReader {
    let handle: FileHandle

    mutating func readBytes(_ count: Int) -> Data? {
        guard count >= 0 else { return nil }
        if count == 0 { return Data() }
        guard let data = try? handle.read(upToCount: count), data.count == count else {
            return nil
        }
        return data
    }

    mutating func skip(_ count: Int) -> Bool {
        guard count >= 0 else { return false }
        if count == 0 { return true }
        guard let currentOffset = try? handle.offset() else { return false }
        do {
            try handle.seek(toOffset: currentOffset + UInt64(count))
            return true
        } catch {
            return false
        }
    }
}
