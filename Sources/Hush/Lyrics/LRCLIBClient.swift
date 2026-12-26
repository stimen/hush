import Foundation

/// Outcome of an LRCLIB online lookup.
public enum LRCLIBLookupResult: Equatable, Sendable {
    case found(LyricsDocument)
    case instrumental
    case notFound
}

/// Lightweight client for the free, open-source LRCLIB lyrics database (`https://lrclib.net`).
/// Never uploads audio files — sends only track metadata (artist, title, album, duration).
public struct LRCLIBClient: Sendable {
    public struct APIEntry: Decodable, Sendable {
        public let id: Int?
        public let trackName: String?
        public let artistName: String?
        public let albumName: String?
        public let duration: Double?
        public let instrumental: Bool?
        public let plainLyrics: String?
        public let syncedLyrics: String?

        public init(
            id: Int? = nil,
            trackName: String? = nil,
            artistName: String? = nil,
            albumName: String? = nil,
            duration: Double? = nil,
            instrumental: Bool? = nil,
            plainLyrics: String? = nil,
            syncedLyrics: String? = nil
        ) {
            self.id = id
            self.trackName = trackName
            self.artistName = artistName
            self.albumName = albumName
            self.duration = duration
            self.instrumental = instrumental
            self.plainLyrics = plainLyrics
            self.syncedLyrics = syncedLyrics
        }
    }

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 6.0
            config.timeoutIntervalForResource = 8.0
            config.httpAdditionalHeaders = [
                "User-Agent": "Hush/1.0.0 (https://github.com/stimen/hush)"
            ]
            self.session = URLSession(configuration: config)
        }
    }

    /// Queries LRCLIB by exact track metadata first (`/api/get`), then falls back to cleaned `/api/search`.
    public func lookup(track: Track) async throws -> LRCLIBLookupResult {
        let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let album = track.albumTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !title.isEmpty else { return .notFound }

        // 1. Exact lookup via /api/get
        if let exact = try await fetchExact(
            artist: artist,
            title: title,
            album: album,
            duration: track.duration
        ) {
            let resolved = Self.resolveEntry(exact)
            if resolved != .notFound {
                return resolved
            }
        }

        // 2. Fallback search via /api/search with cleaned title (strips "(Remastered)", "(2020 Remaster)", etc.)
        let cleanedTitle = Self.cleanQueryTitle(title)
        let cleanedArtist = Self.cleanQueryArtist(artist)
        let candidates = try await search(trackName: cleanedTitle, artistName: cleanedArtist)
        if let best = Self.pickBestMatch(
            from: candidates,
            expectedTitle: cleanedTitle,
            expectedArtist: cleanedArtist,
            expectedDuration: track.duration
        ) {
            return Self.resolveEntry(best)
        }

        return .notFound
    }

    // MARK: - Pure Matching & Resolution (unit-testable)

    public static func resolveEntry(_ entry: APIEntry) -> LRCLIBLookupResult {
        if let synced = entry.syncedLyrics,
           let doc = LRCParser.parse(synced, source: .lrclib)
        {
            return .found(doc)
        }
        if let plain = entry.plainLyrics,
           let doc = LRCParser.parse(plain, source: .lrclib)
        {
            return .found(doc)
        }
        if entry.instrumental == true {
            return .instrumental
        }
        return .notFound
    }

    public static func pickBestMatch(
        from entries: [APIEntry],
        expectedTitle: String,
        expectedArtist: String,
        expectedDuration: TimeInterval
    ) -> APIEntry? {
        let normalizedTitle = expectedTitle.lowercased()
        let normalizedArtist = expectedArtist.lowercased()

        let scored: [(entry: APIEntry, score: Double)] = entries.compactMap { entry in
            let hasLyrics = !(entry.syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                || !(entry.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let isInstrumental = entry.instrumental == true
            guard hasLyrics || isInstrumental else { return nil }

            // Reject large duration mismatches (> 10s) when duration is known.
            if expectedDuration > 5, let candidateDuration = entry.duration, candidateDuration > 5 {
                let delta = abs(candidateDuration - expectedDuration)
                if delta > 10.0 {
                    return nil
                }
            }

            var score: Double = 0
            if let synced = entry.syncedLyrics, !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                score += 40
            } else if hasLyrics {
                score += 18
            } else if isInstrumental {
                score += 5
            }

            let entryTitle = Self.cleanQueryTitle(entry.trackName ?? "").lowercased()
            let entryArtist = Self.cleanQueryArtist(entry.artistName ?? "").lowercased()

            if entryTitle == normalizedTitle {
                score += 30
            } else if entryTitle.contains(normalizedTitle) || normalizedTitle.contains(entryTitle) {
                score += 12
            } else {
                return nil
            }

            if !normalizedArtist.isEmpty {
                if entryArtist == normalizedArtist {
                    score += 25
                } else if entryArtist.contains(normalizedArtist) || normalizedArtist.contains(entryArtist) {
                    score += 12
                }
            }

            if expectedDuration > 5, let candidateDuration = entry.duration, candidateDuration > 5 {
                let delta = abs(candidateDuration - expectedDuration)
                score += max(0, 10 - delta)
            }

            return (entry, score)
        }

        return scored.max(by: { $0.score < $1.score })?.entry
    }

    public static func cleanQueryTitle(_ title: String) -> String {
        var result = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"\s*[\(\[]\s*(?:\d{4}\s+)?remaster(?:ed)?(?:\s+\d{4})?\s*[\)\]]"#,
            #"\s*[\(\[]\s*(?:deluxe|bonus|explicit|clean|radio edit|album version|original mix)[^\)\]]*[\)\]]"#,
            #"\s*-\s*(?:\d{4}\s+)?remaster(?:ed)?(?:\s+version)?$"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func cleanQueryArtist(_ artist: String) -> String {
        let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased() == "unknown artist" {
            return ""
        }
        return trimmed
    }

    // MARK: - HTTP Requests

    private func fetchExact(
        artist: String,
        title: String,
        album: String,
        duration: TimeInterval
    ) async throws -> APIEntry? {
        guard !artist.isEmpty, artist.lowercased() != "unknown artist" else {
            return nil
        }

        var components = URLComponents(string: "https://lrclib.net/api/get")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "track_name", value: title)
        ]
        if !album.isEmpty && album.lowercased() != "unknown album" {
            items.append(URLQueryItem(name: "album_name", value: album))
        }
        if duration > 1 {
            items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded()))))
        }
        components.queryItems = items

        guard let url = components.url else { return nil }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 404 {
            return nil
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            return nil
        }
        return try? JSONDecoder().decode(APIEntry.self, from: data)
    }

    private func search(trackName: String, artistName: String) async throws -> [APIEntry] {
        guard !trackName.isEmpty else { return [] }
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "track_name", value: trackName)
        ]
        if !artistName.isEmpty {
            items.append(URLQueryItem(name: "artist_name", value: artistName))
        }
        components.queryItems = items

        guard let url = components.url else { return [] }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse,
              (200 ..< 300).contains(http.statusCode)
        else {
            return []
        }
        return (try? JSONDecoder().decode([APIEntry].self, from: data)) ?? []
    }
}
