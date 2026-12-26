import Foundation

public struct AudioFormatInfo: Hashable, Codable, Sendable {
    public let codec: String
    public let sampleRate: Int?
    public let bitDepth: Int?
    public let channels: Int?

    public init(
        codec: String,
        sampleRate: Int? = nil,
        bitDepth: Int? = nil,
        channels: Int? = nil
    ) {
        self.codec = codec
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.channels = channels
    }

    /// Compact summary for Album Page metadata line, e.g. "FLAC 24/96"
    public var compactBadge: String {
        var parts = [codec.uppercased()]
        if let bitDepth, let sampleRate {
            let khz = formatSampleRateKHz(sampleRate)
            parts.append("\(bitDepth)/\(khz)")
        } else if let sampleRate {
            let khz = formatSampleRateKHz(sampleRate)
            parts.append("\(khz) kHz")
        }
        return parts.joined(separator: " ")
    }

    /// Detailed badge for Focus Mode top capsule, e.g. "FLAC · 24-bit / 96 kHz"
    public var focusModeBadge: String {
        let upper = codec.uppercased()
        if let bitDepth, let sampleRate {
            return "\(upper) · \(bitDepth)-bit / \(formatSampleRateKHz(sampleRate)) kHz"
        } else if let sampleRate {
            return "\(upper) · \(formatSampleRateKHz(sampleRate)) kHz"
        }
        return upper
    }

    private func formatSampleRateKHz(_ hz: Int) -> String {
        let khz = Double(hz) / 1000.0
        if khz.truncatingRemainder(dividingBy: 1) == 0 {
            return String(Int(khz))
        }
        return String(format: "%.1f", khz)
    }
}

public struct Track: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let url: URL
    public let title: String
    public let artist: String
    public let albumArtist: String
    public let albumTitle: String
    public let albumID: String
    public let trackNumber: Int?
    public let discNumber: Int?
    public let year: Int?
    public let genre: String?
    public let duration: TimeInterval
    public let fileSize: Int64
    public let format: AudioFormatInfo
    /// Stable identifier for artwork identity.
    /// Tracks within the same album sharing cover art MUST have the exact same artworkKey
    /// so Focus Mode never crossfades or re-extracts gradients when switching tracks in the same album.
    public let artworkKey: String
    public var isMissingOrUnreadable: Bool

    public init(
        id: String,
        url: URL,
        title: String,
        artist: String,
        albumArtist: String,
        albumTitle: String,
        albumID: String,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        year: Int? = nil,
        genre: String? = nil,
        duration: TimeInterval = 0,
        fileSize: Int64 = 0,
        format: AudioFormatInfo = AudioFormatInfo(codec: "FLAC"),
        artworkKey: String,
        isMissingOrUnreadable: Bool = false
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.artist = artist
        self.albumArtist = albumArtist
        self.albumTitle = albumTitle
        self.albumID = albumID
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.year = year
        self.genre = genre
        self.duration = duration
        self.fileSize = fileSize
        self.format = format
        self.artworkKey = artworkKey
        self.isMissingOrUnreadable = isMissingOrUnreadable
    }
}

public struct Album: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let year: Int?
    public let genre: String?
    public let folderURL: URL
    public let artworkKey: String
    public let tracks: [Track]
    public let dateAdded: Date

    public init(
        id: String,
        title: String,
        artist: String,
        year: Int? = nil,
        genre: String? = nil,
        folderURL: URL,
        artworkKey: String,
        tracks: [Track],
        dateAdded: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.year = year
        self.genre = genre
        self.folderURL = folderURL
        self.artworkKey = artworkKey
        self.tracks = tracks
        self.dateAdded = dateAdded
    }

    public var trackCount: Int { tracks.count }

    public var totalDuration: TimeInterval {
        tracks.reduce(0) { $0 + $1.duration }
    }

    public var totalFileSize: Int64 {
        tracks.reduce(0) { $0 + $1.fileSize }
    }

    public var primaryFormatSummary: String? {
        tracks.first?.format.compactBadge
    }

    public var dominantCodec: String {
        tracks.first?.format.codec.uppercased() ?? "AUDIO"
    }
}

public enum QueueSource: Equatable, Hashable, Codable, Sendable {
    case album(id: String, title: String)
    case shuffledAlbum(id: String, title: String)

    public var displayTitle: String {
        switch self {
        case .album(_, let title):
            return "FROM «\(title.uppercased())»"
        case .shuffledAlbum(_, let title):
            return "FROM «\(title.uppercased())» (SHUFFLED)"
        }
    }

    public var albumID: String {
        switch self {
        case .album(let id, _), .shuffledAlbum(let id, _):
            return id
        }
    }
}

public enum QueueEndBehavior: String, CaseIterable, Codable, Sendable, Identifiable {
    case stop
    case repeatSource
    case nextAlbum

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .stop: return "Stop"
        case .repeatSource: return "Repeat"
        case .nextAlbum: return "Next Album"
        }
    }
}

public enum FocusEntryRoute: Equatable, Sendable {
    case albumCell(albumID: String)
    case miniPlayer
}

public enum ScanState: Equatable, Sendable {
    case empty
    case scanning(processed: Int, total: Int)
    case ready
    case error(String)
}
