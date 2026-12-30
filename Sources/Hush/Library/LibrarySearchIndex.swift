import Foundation

/// Aggregated artist summary for the Editorial Vinyl `Artists` Master-Detail view and instant search.
public struct LibraryArtistSummary: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let albums: [Album]
    public let tracks: [Track]
    public let artworkKey: String?
    public let totalDuration: TimeInterval
    public let genres: [String]

    public var albumCount: Int { albums.count }
    public var trackCount: Int { tracks.count }

    public init(
        id: String,
        name: String,
        albums: [Album],
        tracks: [Track],
        artworkKey: String?,
        totalDuration: TimeInterval,
        genres: [String]
    ) {
        self.id = id
        self.name = name
        self.albums = albums
        self.tracks = tracks
        self.artworkKey = artworkKey
        self.totalDuration = totalDuration
        self.genres = genres
    }
}

/// Unified instant search results across Albums, Artists, and Tracks.
public struct LibrarySearchResults: Equatable, Sendable {
    public let query: String
    public let albums: [Album]
    public let artists: [LibraryArtistSummary]
    public let tracks: [Track]
    public let albumIDs: Set<String>
    public let artistIDs: Set<String>
    public let trackIDs: Set<String>

    public var isEmpty: Bool {
        albums.isEmpty && artists.isEmpty && tracks.isEmpty
    }

    public init(
        query: String,
        albums: [Album],
        artists: [LibraryArtistSummary],
        tracks: [Track]
    ) {
        self.query = query
        self.albums = albums
        self.artists = artists
        self.tracks = tracks
        self.albumIDs = Set(albums.map(\.id))
        self.artistIDs = Set(artists.map(\.id))
        self.trackIDs = Set(tracks.map(\.id))
    }
}

/// High-speed in-memory vocabulary & prefix inverted index targeting `< 16 ms` (typically `< 2 ms`)
/// instant search across 10,000+ local lossless tracks, albums, and artists.
public struct LibrarySearchIndex: Sendable {
    public static let empty = LibrarySearchIndex(albums: [])

    public let albums: [Album]
    public let artists: [LibraryArtistSummary]
    public let allTracks: [Track]

    private struct TrackRecord: Sendable {
        let track: Track
        let albumIndex: Int
        let artistIndex: Int
        let foldedTitle: String
        let foldedArtist: String
        let foldedAlbum: String
    }

    private let trackRecords: [TrackRecord]
    private let artistIndexByID: [String: Int]
    private let albumIndexByID: [String: Int]

    /// Unique normalized words mapped to sorted, deduplicated `trackRecords` indices.
    private let wordToTrackIndices: [String: [Int]]
    /// First-2-character prefix mapped to unique vocabulary words for `O(1)` prefix narrowing.
    private let prefix2ToWords: [String: [String]]
    /// First-1-character prefix mapped to unique vocabulary words for single-letter instant queries.
    private let prefix1ToWords: [Character: [String]]
    /// Full unique word list for rare mid-word substring fallback (`~3k–8k` unique words on 10k tracks).
    private let allUniqueWords: [String]

    public init(albums: [Album]) {
        self.albums = albums

        if albums.isEmpty {
            self.artists = []
            self.allTracks = []
            self.trackRecords = []
            self.artistIndexByID = [:]
            self.albumIndexByID = [:]
            self.wordToTrackIndices = [:]
            self.prefix2ToWords = [:]
            self.prefix1ToWords = [:]
            self.allUniqueWords = []
            return
        }

        // 1. Group albums & tracks into normalized Artist summaries.
        struct ArtistAccumulator {
            var displayNames: [String: Int] = [:]
            var firstDisplay: String
            var albums: [Album] = []
            var genreSet: Set<String> = []
            var genres: [String] = []
        }

        var artistBuckets: [String: ArtistAccumulator] = [:]
        var albumIdxMap: [String: Int] = [:]
        albumIdxMap.reserveCapacity(albums.count)

        for (idx, album) in albums.enumerated() {
            albumIdxMap[album.id] = idx
            let rawArtist = album.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let display = rawArtist.isEmpty ? "Unknown Artist" : rawArtist
            let key = Self.foldSearchText(display)
            let artistKey = key.isEmpty ? "unknown artist" : key

            var acc = artistBuckets[artistKey] ?? ArtistAccumulator(firstDisplay: display)
            acc.displayNames[display, default: 0] += 1
            acc.albums.append(album)
            for genre in EditorialVinylFormatting.normalizedGenres(from: album.genre) {
                let gKey = EditorialVinylFormatting.genreDedupKey(genre)
                if acc.genreSet.insert(gKey).inserted {
                    acc.genres.append(genre)
                }
            }
            artistBuckets[artistKey] = acc
        }

        var builtArtists: [LibraryArtistSummary] = []
        builtArtists.reserveCapacity(artistBuckets.count)

        for (artistKey, acc) in artistBuckets {
            let bestName = acc.displayNames.max { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value < rhs.value }
                return lhs.key.count < rhs.key.count
            }?.key ?? acc.firstDisplay

            let sortedAlbums = acc.albums.sorted { lhs, rhs in
                let y0 = lhs.year ?? Int.min
                let y1 = rhs.year ?? Int.min
                if y0 != y1 { return y0 > y1 }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }

            let artistTracks = sortedAlbums.flatMap(\.tracks)
            let totalDuration = artistTracks.reduce(0.0) { $0 + $1.duration }
            let coverKey = sortedAlbums.first(where: { !$0.artworkKey.hasPrefix("noart_") })?.artworkKey
                ?? sortedAlbums.first?.artworkKey

            builtArtists.append(
                LibraryArtistSummary(
                    id: artistKey,
                    name: bestName,
                    albums: sortedAlbums,
                    tracks: artistTracks,
                    artworkKey: coverKey,
                    totalDuration: totalDuration,
                    genres: acc.genres
                )
            )
        }

        builtArtists.sort {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        self.artists = builtArtists

        var artistIdxMap: [String: Int] = [:]
        artistIdxMap.reserveCapacity(builtArtists.count)
        for (idx, artist) in builtArtists.enumerated() {
            artistIdxMap[artist.id] = idx
        }
        self.artistIndexByID = artistIdxMap
        self.albumIndexByID = albumIdxMap

        // 2. Build flat track table + inverted unique-word postings.
        let totalTrackCount = albums.reduce(0) { $0 + $1.tracks.count }
        var flatTracks: [Track] = []
        flatTracks.reserveCapacity(totalTrackCount)

        var records: [TrackRecord] = []
        records.reserveCapacity(totalTrackCount)

        var postings: [String: [Int]] = [:]
        postings.reserveCapacity(min(16_384, max(256, totalTrackCount)))

        for (albumIdx, album) in albums.enumerated() {
            let albumArtistKey = Self.foldSearchText(album.artist.trimmingCharacters(in: .whitespacesAndNewlines))
            let resolvedArtistKey = albumArtistKey.isEmpty ? "unknown artist" : albumArtistKey
            let fallbackArtistIdx = artistIdxMap[resolvedArtistKey] ?? 0
            let foldedAlbumTitle = Self.foldSearchText(album.title)
            let albumGenreTokens = Self.tokenizeFolded(Self.foldSearchText(album.genre ?? ""))
            let albumYearToken = album.year.map { String($0) }

            for track in album.tracks {
                let recordIndex = records.count
                flatTracks.append(track)

                let foldedTitle = Self.foldSearchText(track.title)
                let foldedTrackArtist = Self.foldSearchText(track.artist)
                let trackArtistIdx = artistIdxMap[foldedTrackArtist] ?? fallbackArtistIdx

                records.append(
                    TrackRecord(
                        track: track,
                        albumIndex: albumIdx,
                        artistIndex: trackArtistIdx,
                        foldedTitle: foldedTitle,
                        foldedArtist: foldedTrackArtist,
                        foldedAlbum: foldedAlbumTitle
                    )
                )

                var trackTokens: Set<String> = []
                for token in Self.tokenizeFolded(foldedTitle) { trackTokens.insert(token) }
                for token in Self.tokenizeFolded(foldedTrackArtist) { trackTokens.insert(token) }
                for token in Self.tokenizeFolded(foldedAlbumTitle) { trackTokens.insert(token) }
                for token in albumGenreTokens { trackTokens.insert(token) }
                if !albumArtistKey.isEmpty {
                    for token in Self.tokenizeFolded(albumArtistKey) { trackTokens.insert(token) }
                }
                if let y = track.year.map({ String($0) }) ?? albumYearToken {
                    trackTokens.insert(y)
                }
                let foldedFormat = Self.foldSearchText(track.format.compactBadge)
                for token in Self.tokenizeFolded(foldedFormat) { trackTokens.insert(token) }
                if let sr = track.format.sampleRate {
                    let khz = sr % 1000 == 0 ? "\(sr / 1000)" : String(format: "%.1f", Double(sr) / 1000.0)
                    trackTokens.insert(khz)
                    trackTokens.insert("\(khz)khz")
                    if let bd = track.format.bitDepth {
                        trackTokens.insert("\(bd)")
                        trackTokens.insert("\(bd)bit")
                        trackTokens.insert("\(bd)/\(khz)")
                    }
                }

                for token in trackTokens where !token.isEmpty {
                    postings[token, default: []].append(recordIndex)
                }
            }
        }

        self.allTracks = flatTracks
        self.trackRecords = records
        self.wordToTrackIndices = postings

        var p2: [String: [String]] = [:]
        var p1: [Character: [String]] = [:]
        var vocab: [String] = []
        vocab.reserveCapacity(postings.count)

        for word in postings.keys {
            vocab.append(word)
            if let first = word.first {
                p1[first, default: []].append(word)
            }
            if word.count >= 2 {
                let key2 = String(word.prefix(2))
                p2[key2, default: []].append(word)
            }
        }

        self.prefix2ToWords = p2
        self.prefix1ToWords = p1
        self.allUniqueWords = vocab
    }

    // MARK: - Instant Search (`< 16 ms` on 10k+ tracks)

    public func search(_ rawQuery: String) -> LibrarySearchResults {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trackRecords.isEmpty else {
            return LibrarySearchResults(query: trimmed, albums: albums, artists: artists, tracks: allTracks)
        }

        let foldedQuery = Self.foldSearchText(trimmed)
        // Preserve slash tokens like "24/96" if present, while also splitting normal words.
        var queryTokens = Self.tokenizeQuery(foldedQuery)
        if queryTokens.isEmpty, !foldedQuery.isEmpty {
            queryTokens = [foldedQuery]
        }

        var intersectedIndices: [Int]? = nil

        for token in queryTokens {
            let matchingIndices = matchingTrackIndices(forToken: token)
            if matchingIndices.isEmpty {
                return LibrarySearchResults(query: trimmed, albums: [], artists: [], tracks: [])
            }
            if let current = intersectedIndices {
                let next = Self.intersectSorted(current, matchingIndices)
                if next.isEmpty {
                    return LibrarySearchResults(query: trimmed, albums: [], artists: [], tracks: [])
                }
                intersectedIndices = next
            } else {
                intersectedIndices = matchingIndices
            }
        }

        guard let matchedIndices = intersectedIndices, !matchedIndices.isEmpty else {
            return LibrarySearchResults(query: trimmed, albums: [], artists: [], tracks: [])
        }

        // Score & rank matched tracks, and collect unique matched Album & Artist indices.
        let primaryToken = queryTokens[0]
        var scoredTracks: [(index: Int, score: Int)] = []
        scoredTracks.reserveCapacity(matchedIndices.count)

        var albumScores: [Int: Int] = [:]
        var artistScores: [Int: Int] = [:]

        for idx in matchedIndices {
            let rec = trackRecords[idx]
            var trackScore = 10
            var albumBonus = 5
            var artistBonus = 5

            if rec.foldedTitle.hasPrefix(foldedQuery) {
                trackScore += 120
            } else if rec.foldedTitle.hasPrefix(primaryToken) {
                trackScore += 75
            } else if rec.foldedTitle.contains(foldedQuery) {
                trackScore += 50
            }

            if rec.foldedArtist.hasPrefix(foldedQuery) {
                trackScore += 60
                artistBonus += 120
            } else if rec.foldedArtist.contains(primaryToken) {
                trackScore += 30
                artistBonus += 60
            }

            if rec.foldedAlbum.hasPrefix(foldedQuery) {
                trackScore += 55
                albumBonus += 120
            } else if rec.foldedAlbum.contains(primaryToken) {
                trackScore += 25
                albumBonus += 60
            }

            scoredTracks.append((idx, trackScore))
            albumScores[rec.albumIndex] = max(albumScores[rec.albumIndex] ?? 0, albumBonus + trackScore / 4)
            artistScores[rec.artistIndex] = max(artistScores[rec.artistIndex] ?? 0, artistBonus + trackScore / 4)
        }

        scoredTracks.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.index < rhs.index
        }

        let sortedAlbumIndices = albumScores.keys.sorted { lhs, rhs in
            let s0 = albumScores[lhs] ?? 0
            let s1 = albumScores[rhs] ?? 0
            if s0 != s1 { return s0 > s1 }
            return lhs < rhs
        }

        let sortedArtistIndices = artistScores.keys.sorted { lhs, rhs in
            let s0 = artistScores[lhs] ?? 0
            let s1 = artistScores[rhs] ?? 0
            if s0 != s1 { return s0 > s1 }
            return lhs < rhs
        }

        let matchedTracks = scoredTracks.map { trackRecords[$0.index].track }
        let matchedAlbums = sortedAlbumIndices.map { albums[$0] }
        let matchedArtists = sortedArtistIndices.compactMap { $0 < artists.count ? artists[$0] : nil }

        return LibrarySearchResults(
            query: trimmed,
            albums: matchedAlbums,
            artists: matchedArtists,
            tracks: matchedTracks
        )
    }

    // MARK: - Vocabulary Lookup Helpers

    private func matchingTrackIndices(forToken token: String) -> [Int] {
        guard !token.isEmpty else { return [] }

        // 1. Exact vocabulary hit (e.g. "24/96", "flac", "1988") combined with prefix hits.
        var matchingWords: [String] = []

        if token.count >= 2 {
            let key2 = String(token.prefix(2))
            if let candidates = prefix2ToWords[key2] {
                for word in candidates where word.hasPrefix(token) {
                    matchingWords.append(word)
                }
            }
            // Fallback to mid-word substring over the compact unique vocabulary if no word starts with `token`.
            if matchingWords.isEmpty {
                for word in allUniqueWords where word.contains(token) {
                    matchingWords.append(word)
                }
            }
        } else if let first = token.first {
            if let candidates = prefix1ToWords[first] {
                matchingWords = candidates
            }
        }

        guard !matchingWords.isEmpty else { return [] }
        if matchingWords.count == 1, let only = wordToTrackIndices[matchingWords[0]] {
            return only
        }

        var unionSet: [Int] = []
        var seen = Set<Int>()
        for word in matchingWords {
            guard let list = wordToTrackIndices[word] else { continue }
            for idx in list where seen.insert(idx).inserted {
                unionSet.append(idx)
            }
        }
        unionSet.sort()
        return unionSet
    }

    private static func intersectSorted(_ lhs: [Int], _ rhs: [Int]) -> [Int] {
        var result: [Int] = []
        result.reserveCapacity(min(lhs.count, rhs.count))
        var i = 0
        var j = 0
        while i < lhs.count && j < rhs.count {
            let a = lhs[i]
            let b = rhs[j]
            if a == b {
                result.append(a)
                i += 1
                j += 1
            } else if a < b {
                i += 1
            } else {
                j += 1
            }
        }
        return result
    }

    // MARK: - Fast Unicode Case + Cyrillic `ё -> е` + Diacritic Folding

    public static func foldSearchText(_ input: String) -> String {
        guard !input.isEmpty else { return "" }
        // Fast path for pure ASCII strings (avoids Foundation ICU folding overhead).
        var isPureASCII = true
        for byte in input.utf8 where byte >= 0x80 {
            isPureASCII = false
            break
        }
        if isPureASCII {
            var bytes = Array(input.utf8)
            for i in 0..<bytes.count {
                let b = bytes[i]
                if b >= 65 && b <= 90 {
                    bytes[i] = b + 32
                }
            }
            return String(decoding: bytes, as: UTF8.self)
        }

        let lowered = input
            .lowercased()
            .replacingOccurrences(of: "ё", with: "е")
        return lowered.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static func tokenizeFolded(_ folded: String) -> [String] {
        guard !folded.isEmpty else { return [] }
        return folded.split { ch in
            !(ch.isLetter || ch.isNumber || ch == "/" || ch == ".")
        }.map { token -> String in
            token.trimmingCharacters(in: CharacterSet(charactersIn: "./"))
        }.filter { !$0.isEmpty }
    }

    private static func tokenizeQuery(_ foldedQuery: String) -> [String] {
        foldedQuery.split { ch in
            ch.isWhitespace || ch == "-" || ch == "–" || ch == "—" || ch == "," || ch == ";"
        }.map { raw -> String in
            raw.trimmingCharacters(in: .punctuationCharacters.subtracting(CharacterSet(charactersIn: "/.")))
        }.filter { !$0.isEmpty }
    }
}
