import AVFoundation
import CoreAudio
import CoreMedia
import CryptoKit
import Foundation

public struct ScanResult: Sendable {
    public let albums: [Album]
    public let artworkSources: [String: ArtworkSource]

    public init(albums: [Album], artworkSources: [String: ArtworkSource]) {
        self.albums = albums
        self.artworkSources = artworkSources
    }
}

/// Asynchronous local audio library scanner.
/// Supports FLAC (via pure-Swift `FLACMetadataParser`) and ALAC/M4A/WAV/AIFF/MP3/AAC (via `AVURLAsset`),
/// plus folder cover art fallback and deterministic album/artwork grouping.
public actor LibraryScanner {
    public static let supportedExtensions: Set<String> = [
        "flac", "alac", "m4a", "wav", "aiff", "aif", "mp3", "aac"
    ]

    private static let folderCoverNames: [String] = [
        "cover.jpg", "cover.jpeg", "cover.png",
        "folder.jpg", "folder.png",
        "front.jpg", "front.png",
        "album.jpg", "album.png"
    ]

    public init() {}

    public func scan(
        folderURL: URL,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil,
        onPartialAlbums: (@Sendable ([Album], [String: ArtworkSource]) -> Void)? = nil
    ) async -> ScanResult {
        let rootURL = folderURL.standardizedFileURL
        let discoveredFiles = Self.enumerateAudioFiles(in: rootURL)
        let total = discoveredFiles.count

        onProgress?(0, total)
        guard total > 0 else {
            return ScanResult(albums: [], artworkSources: [:])
        }

        // Precompute folder cover fallback per unique parent directory.
        let uniqueFolders = Set(discoveredFiles.map { $0.url.deletingLastPathComponent().standardizedFileURL })
        var folderCovers: [URL: FolderCover] = [:]
        folderCovers.reserveCapacity(uniqueFolders.count)
        for dir in uniqueFolders {
            if Task.isCancelled { break }
            if let cover = Self.findFolderCover(in: dir) {
                folderCovers[dir] = cover
            }
        }

        var scannedTracks: [ScannedTrack] = []
        scannedTracks.reserveCapacity(total)

        let maxConcurrency = 6
        var nextIndex = 0
        var lastProgressAt = ContinuousClock.now
        var emittedPartial = false

        await withTaskGroup(of: ScannedTrack?.self) { group in
            let initialCount = min(maxConcurrency, total)
            for _ in 0 ..< initialCount {
                let item = discoveredFiles[nextIndex]
                nextIndex += 1
                let cover = folderCovers[item.url.deletingLastPathComponent().standardizedFileURL]
                group.addTask {
                    await Self.scanSingleFile(item, rootURL: rootURL, folderCover: cover)
                }
            }

            while let result = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }

                if let scanned = result {
                    scannedTracks.append(scanned)
                }

                let processed = scannedTracks.count
                let now = ContinuousClock.now
                if processed == total || processed % 16 == 0 || (now - lastProgressAt) >= .milliseconds(50) {
                    lastProgressAt = now
                    onProgress?(processed, total)
                }

                if !emittedPartial, onPartialAlbums != nil, nextIndex < total {
                    let distinctAlbumCount = Set(scannedTracks.map(\.albumID)).count
                    if distinctAlbumCount >= 20 {
                        emittedPartial = true
                        let partial = Self.buildScanResult(from: scannedTracks)
                        onPartialAlbums?(partial.albums, partial.artworkSources)
                    }
                }

                if nextIndex < total {
                    let item = discoveredFiles[nextIndex]
                    nextIndex += 1
                    let cover = folderCovers[item.url.deletingLastPathComponent().standardizedFileURL]
                    group.addTask {
                        await Self.scanSingleFile(item, rootURL: rootURL, folderCover: cover)
                    }
                }
            }
        }

        if Task.isCancelled {
            return ScanResult(albums: [], artworkSources: [:])
        }

        onProgress?(total, total)
        return Self.buildScanResult(from: scannedTracks)
    }

    /// Incremental scan powered by `FSEvents`: reuses already-indexed `Track` records for untouched
    /// files (`fileSize` match and parent folder not dirty) and parses only newly added or modified files.
    public func scanIncremental(
        folderURL: URL,
        existingAlbums: [Album],
        existingArtworkSources: [String: ArtworkSource],
        changedPaths: Set<String>
    ) async -> ScanResult {
        let rootURL = folderURL.standardizedFileURL
        let discoveredFiles = Self.enumerateAudioFiles(in: rootURL)
        guard !discoveredFiles.isEmpty else {
            return ScanResult(albums: [], artworkSources: [:])
        }

        var existingTracksByPath: [String: (track: Track, albumDateAdded: Date, albumArtworkKey: String)] = [:]
        for album in existingAlbums {
            for track in album.tracks {
                existingTracksByPath[track.url.standardizedFileURL.path] = (track, album.dateAdded, album.artworkKey)
            }
        }

        var dirtyPaths: Set<String> = []
        var dirtyDirectories: Set<String> = []
        for rawPath in changedPaths {
            let stdPath = URL(fileURLWithPath: rawPath).standardizedFileURL.path
            dirtyPaths.insert(stdPath)
            let parentPath = URL(fileURLWithPath: stdPath).deletingLastPathComponent().standardizedFileURL.path
            dirtyDirectories.insert(parentPath)
        }

        let uniqueFolders = Set(discoveredFiles.map { $0.url.deletingLastPathComponent().standardizedFileURL })
        var folderCovers: [URL: FolderCover] = [:]
        folderCovers.reserveCapacity(uniqueFolders.count)
        for dir in uniqueFolders {
            if Task.isCancelled { break }
            if let cover = Self.findFolderCover(in: dir) {
                folderCovers[dir] = cover
            }
        }

        var reusedTracks: [ScannedTrack] = []
        var filesToRescan: [DiscoveredFile] = []
        reusedTracks.reserveCapacity(discoveredFiles.count)

        for file in discoveredFiles {
            let filePath = file.url.standardizedFileURL.path
            let parentDir = file.url.deletingLastPathComponent().standardizedFileURL
            let parentPath = parentDir.path

            let isDirectlyDirty = dirtyPaths.contains(filePath)
                || dirtyDirectories.contains(parentPath)
                || dirtyPaths.contains(where: { parentPath.hasPrefix($0 + "/") || parentPath == $0 })

            if !isDirectlyDirty,
               let cached = existingTracksByPath[filePath],
               !cached.track.isMissingOrUnreadable,
               cached.track.fileSize == file.fileSize
            {
                let track = cached.track
                let cover = folderCovers[parentDir]
                let existingArtSource = existingArtworkSources[track.artworkKey]
                let isEmbedded: Bool
                if let existingArtSource {
                    switch existingArtSource {
                    case .embeddedFLAC, .embeddedAVAsset:
                        isEmbedded = true
                    case .imageFile:
                        isEmbedded = false
                    }
                } else {
                    isEmbedded = false
                }

                reusedTracks.append(
                    ScannedTrack(
                        trackID: track.id,
                        url: track.url,
                        title: track.title,
                        artist: track.artist,
                        albumArtist: track.albumArtist,
                        albumTitle: track.albumTitle,
                        albumID: track.albumID,
                        trackNumber: track.trackNumber,
                        discNumber: track.discNumber,
                        year: track.year,
                        genre: track.genre,
                        duration: track.duration,
                        fileSize: file.fileSize,
                        format: track.format,
                        dateAdded: file.dateAdded,
                        folderURL: parentDir,
                        isMissingOrUnreadable: false,
                        embeddedArtworkKey: isEmbedded ? track.artworkKey : nil,
                        embeddedArtworkSource: isEmbedded ? existingArtSource : nil,
                        folderCoverKey: cover?.key,
                        folderCoverSource: cover?.source
                    )
                )
            } else {
                filesToRescan.append(file)
            }
        }

        if !filesToRescan.isEmpty {
            let maxConcurrency = 6
            var nextIndex = 0
            let totalRescan = filesToRescan.count

            await withTaskGroup(of: ScannedTrack?.self) { group in
                let initialCount = min(maxConcurrency, totalRescan)
                for _ in 0..<initialCount {
                    let item = filesToRescan[nextIndex]
                    nextIndex += 1
                    let cover = folderCovers[item.url.deletingLastPathComponent().standardizedFileURL]
                    group.addTask {
                        await Self.scanSingleFile(item, rootURL: rootURL, folderCover: cover)
                    }
                }

                while let result = await group.next() {
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    if let scanned = result {
                        reusedTracks.append(scanned)
                    }
                    if nextIndex < totalRescan {
                        let item = filesToRescan[nextIndex]
                        nextIndex += 1
                        let cover = folderCovers[item.url.deletingLastPathComponent().standardizedFileURL]
                        group.addTask {
                            await Self.scanSingleFile(item, rootURL: rootURL, folderCover: cover)
                        }
                    }
                }
            }
        }

        if Task.isCancelled {
            return ScanResult(albums: existingAlbums, artworkSources: existingArtworkSources)
        }

        return Self.buildScanResult(from: reusedTracks)
    }

    // MARK: - File Enumeration

    private struct DiscoveredFile: Sendable {
        let url: URL
        let fileSize: Int64
        let dateAdded: Date
    }

    private struct FolderCover: Sendable {
        let key: String
        let source: ArtworkSource
    }

    private struct ScannedTrack: Sendable {
        let trackID: String
        let url: URL
        let title: String
        let artist: String
        let albumArtist: String
        let albumTitle: String
        let albumID: String
        let trackNumber: Int?
        let discNumber: Int?
        let year: Int?
        let genre: String?
        let duration: TimeInterval
        let fileSize: Int64
        let format: AudioFormatInfo
        let dateAdded: Date
        let folderURL: URL
        let isMissingOrUnreadable: Bool
        let embeddedArtworkKey: String?
        let embeddedArtworkSource: ArtworkSource?
        let folderCoverKey: String?
        let folderCoverSource: ArtworkSource?
    }

    private static func enumerateAudioFiles(in rootURL: URL) -> [DiscoveredFile] {
        let keys: [URLResourceKey] = [
            .isRegularFileKey,
            .fileSizeKey,
            .creationDateKey,
            .contentModificationDateKey
        ]

        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        var results: [DiscoveredFile] = []
        while let element = enumerator.nextObject() as? URL {
            let ext = element.pathExtension.lowercased()
            guard supportedExtensions.contains(ext) else { continue }

            let values = try? element.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile != false else { continue }

            let fileSize = Int64(values?.fileSize ?? 0)
            let dateAdded = values?.creationDate ?? values?.contentModificationDate ?? Date()
            results.append(DiscoveredFile(
                url: element.standardizedFileURL,
                fileSize: fileSize,
                dateAdded: dateAdded
            ))
        }

        results.sort { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
        return results
    }

    private static func findFolderCover(in directory: URL) -> FolderCover? {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var byLowerName: [String: URL] = [:]
        for entry in entries {
            let lower = entry.lastPathComponent.lowercased()
            if byLowerName[lower] == nil {
                byLowerName[lower] = entry
            }
        }

        for candidate in folderCoverNames {
            if let coverURL = byLowerName[candidate],
               let data = try? Data(contentsOf: coverURL, options: [.mappedIfSafe]),
               !data.isEmpty
            {
                let key = FLACMetadataParser.sha256ArtworkKey(for: data)
                return FolderCover(key: key, source: .imageFile(coverURL.standardizedFileURL))
            }
        }
        return nil
    }

    // MARK: - Single File Parsing

    private static func scanSingleFile(
        _ file: DiscoveredFile,
        rootURL: URL,
        folderCover: FolderCover?
    ) async -> ScannedTrack? {
        if Task.isCancelled { return nil }

        let url = file.url
        let ext = url.pathExtension.lowercased()
        let parentFolder = url.deletingLastPathComponent().standardizedFileURL
        let trackID = deterministicID(prefix: "trk", input: url.path)

        var parsedTitle: String?
        var parsedArtist: String?
        var parsedAlbumArtist: String?
        var parsedAlbum: String?
        var parsedTrackNumber: Int?
        var parsedDiscNumber: Int?
        var parsedYear: Int?
        var parsedGenre: String?
        var duration: TimeInterval = 0
        var format = AudioFormatInfo(codec: ext.uppercased())
        var embeddedKey: String?
        var embeddedSource: ArtworkSource?
        var unreadable = false

        if ext == "flac", let flac = FLACMetadataParser.parse(url: url) {
            parsedTitle = flac.title
            parsedArtist = flac.artist
            parsedAlbumArtist = flac.albumArtist
            parsedAlbum = flac.album
            parsedTrackNumber = flac.trackNumber
            parsedDiscNumber = flac.discNumber
            parsedYear = flac.year
            parsedGenre = flac.genre
            duration = flac.duration
            format = AudioFormatInfo(
                codec: "FLAC",
                sampleRate: flac.sampleRate > 0 ? flac.sampleRate : nil,
                bitDepth: flac.bitDepth > 0 ? flac.bitDepth : nil,
                channels: flac.channels > 0 ? flac.channels : nil
            )
            if let pictureHash = flac.pictureHash {
                embeddedKey = pictureHash
                embeddedSource = .embeddedFLAC(url)
            }
        } else {
            let avResult = await parseWithAVAsset(url: url, fileExtension: ext)
            parsedTitle = avResult.title
            parsedArtist = avResult.artist
            parsedAlbumArtist = avResult.albumArtist
            parsedAlbum = avResult.album
            parsedTrackNumber = avResult.trackNumber
            parsedDiscNumber = avResult.discNumber
            parsedYear = avResult.year
            parsedGenre = avResult.genre
            duration = avResult.duration
            format = avResult.format
            embeddedKey = avResult.embeddedArtworkKey
            embeddedSource = avResult.embeddedArtworkSource
            unreadable = avResult.unreadable
        }

        // Apply deterministic fallbacks for missing tags.
        let filenameParsed = parseFilename(url.deletingPathExtension().lastPathComponent)
        let title = nonEmpty(parsedTitle) ?? filenameParsed.title
        let trackNumber = parsedTrackNumber ?? filenameParsed.trackNumber

        let hasExplicitAlbum = nonEmpty(parsedAlbum) != nil
        let albumTitle = nonEmpty(parsedAlbum)
            ?? nonEmpty(parentFolder.lastPathComponent)
            ?? "Unknown Album"

        let fallbackArtist = inferArtistFromGrandparent(
            parentFolder: parentFolder,
            rootURL: rootURL
        )
        let artist = nonEmpty(parsedArtist)
            ?? nonEmpty(parsedAlbumArtist)
            ?? fallbackArtist
            ?? "Unknown Artist"

        let albumArtist = nonEmpty(parsedAlbumArtist)
            ?? nonEmpty(parsedArtist)
            ?? fallbackArtist
            ?? "Unknown Artist"

        let normAlbumArtist = albumArtist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normAlbumTitle = albumTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let groupInput: String
        if hasExplicitAlbum && normAlbumArtist != "unknown artist" {
            groupInput = "\(normAlbumArtist)||\(normAlbumTitle)"
        } else {
            groupInput = "\(normAlbumArtist)||\(normAlbumTitle)||\(parentFolder.path)"
        }
        let albumID = deterministicID(prefix: "alb", input: groupInput)

        return ScannedTrack(
            trackID: trackID,
            url: url,
            title: title,
            artist: artist,
            albumArtist: albumArtist,
            albumTitle: albumTitle,
            albumID: albumID,
            trackNumber: trackNumber,
            discNumber: parsedDiscNumber,
            year: parsedYear,
            genre: nonEmpty(parsedGenre),
            duration: duration,
            fileSize: file.fileSize,
            format: format,
            dateAdded: file.dateAdded,
            folderURL: parentFolder,
            isMissingOrUnreadable: unreadable,
            embeddedArtworkKey: embeddedKey,
            embeddedArtworkSource: embeddedSource,
            folderCoverKey: folderCover?.key,
            folderCoverSource: folderCover?.source
        )
    }

    // MARK: - AVAsset Fallback

    private struct AVParsedMetadata {
        var title: String?
        var artist: String?
        var albumArtist: String?
        var album: String?
        var trackNumber: Int?
        var discNumber: Int?
        var year: Int?
        var genre: String?
        var duration: TimeInterval = 0
        var format: AudioFormatInfo
        var embeddedArtworkKey: String?
        var embeddedArtworkSource: ArtworkSource?
        var unreadable: Bool = false
    }

    private static func parseWithAVAsset(url: URL, fileExtension: String) async -> AVParsedMetadata {
        let asset = AVURLAsset(url: url)
        var result = AVParsedMetadata(format: AudioFormatInfo(codec: fileExtension.uppercased()))

        let commonMetadata = (try? await asset.load(.commonMetadata)) ?? []
        let allMetadata = (try? await asset.load(.metadata)) ?? []
        let cmDuration = try? await asset.load(.duration)
        let tracks = (try? await asset.load(.tracks)) ?? []

        if let cmDuration {
            let seconds = CMTimeGetSeconds(cmDuration)
            if seconds.isFinite && seconds > 0 {
                result.duration = seconds
            }
        }

        if let audioTrack = tracks.first(where: { $0.mediaType == .audio }),
           let descriptions = try? await audioTrack.load(.formatDescriptions),
           let firstDesc = descriptions.first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(firstDesc)?.pointee
        {
            let sampleRate = asbd.mSampleRate > 0 ? Int(asbd.mSampleRate.rounded()) : nil
            let channels = asbd.mChannelsPerFrame > 0 ? Int(asbd.mChannelsPerFrame) : nil
            let codec = resolveCodecName(formatID: asbd.mFormatID, fileExtension: fileExtension)
            let bitDepth = resolveBitDepth(asbd: asbd, codec: codec)
            result.format = AudioFormatInfo(
                codec: codec,
                sampleRate: sampleRate,
                bitDepth: bitDepth,
                channels: channels
            )
        } else if result.duration == 0 && tracks.isEmpty {
            result.unreadable = true
        }

        for item in commonMetadata {
            switch item.commonKey {
            case .commonKeyTitle:
                if result.title == nil {
                    result.title = try? await item.load(.stringValue)
                }
            case .commonKeyArtist:
                if result.artist == nil {
                    result.artist = try? await item.load(.stringValue)
                }
            case .commonKeyAlbumName:
                if result.album == nil {
                    result.album = try? await item.load(.stringValue)
                }
            case .commonKeyType:
                if result.genre == nil {
                    result.genre = try? await item.load(.stringValue)
                }
            case .commonKeyCreationDate:
                if result.year == nil, let str = try? await item.load(.stringValue) {
                    result.year = extractYear(from: str)
                }
            case .commonKeyArtwork:
                if result.embeddedArtworkKey == nil,
                   let data = try? await item.load(.dataValue),
                   !data.isEmpty
                {
                    result.embeddedArtworkKey = FLACMetadataParser.sha256ArtworkKey(for: data)
                    result.embeddedArtworkSource = .embeddedAVAsset(url)
                }
            default:
                break
            }
        }

        for item in allMetadata {
            let id = item.identifier
            if id == .iTunesMetadataAlbumArtist || id == .id3MetadataBand {
                if result.albumArtist == nil {
                    result.albumArtist = try? await item.load(.stringValue)
                }
            } else if id == .iTunesMetadataTrackNumber || id == .id3MetadataTrackNumber {
                if result.trackNumber == nil {
                    result.trackNumber = await extractTrackOrDiscNumber(from: item)
                }
            } else if id == .iTunesMetadataDiscNumber || id == .id3MetadataPartOfASet {
                if result.discNumber == nil {
                    result.discNumber = await extractTrackOrDiscNumber(from: item)
                }
            } else if id == .iTunesMetadataUserGenre || id == .id3MetadataContentType {
                if result.genre == nil {
                    result.genre = try? await item.load(.stringValue)
                }
            } else if id == .iTunesMetadataReleaseDate || id == .id3MetadataYear || id == .id3MetadataRecordingTime {
                if result.year == nil, let str = try? await item.load(.stringValue) {
                    result.year = extractYear(from: str)
                }
            }
        }

        return result
    }

    private static func extractTrackOrDiscNumber(from item: AVMetadataItem) async -> Int? {
        if let str = try? await item.load(.stringValue), !str.isEmpty {
            let head = str.split(separator: "/", maxSplits: 1).first
                .map { $0.trimmingCharacters(in: .whitespaces) } ?? str
            if let num = Int(head), num > 0 {
                return num
            }
        }
        if let num = try? await item.load(.numberValue) {
            let intVal = num.intValue
            return intVal > 0 ? intVal : nil
        }
        if let data = try? await item.load(.dataValue), data.count >= 4 {
            // MP4/iTunes trkn/disk binary payload: [0x00, 0x00, number_hi, number_lo, ...]
            let base = data.startIndex
            let value = (Int(data[base + 2]) << 8) | Int(data[base + 3])
            return value > 0 ? value : nil
        }
        return nil
    }

    private static func resolveCodecName(formatID: AudioFormatID, fileExtension: String) -> String {
        switch formatID {
        case kAudioFormatAppleLossless:
            return "ALAC"
        case kAudioFormatLinearPCM:
            return (fileExtension == "aiff" || fileExtension == "aif") ? "AIFF" : "WAV"
        case kAudioFormatMPEGLayer3:
            return "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2:
            return "AAC"
        case kAudioFormatFLAC:
            return "FLAC"
        default:
            return fileExtension.uppercased()
        }
    }

    private static func resolveBitDepth(asbd: AudioStreamBasicDescription, codec: String) -> Int? {
        if asbd.mBitsPerChannel > 0 {
            return Int(asbd.mBitsPerChannel)
        }
        if codec == "ALAC" {
            // Apple Lossless stores source bit depth in mFormatFlags (1=16, 2=20, 3=24, 4=32).
            switch asbd.mFormatFlags {
            case 1: return 16
            case 2: return 20
            case 3: return 24
            case 4: return 32
            default: return nil
            }
        }
        return nil
    }

    // MARK: - Album Grouping & Artwork Key Invariant

    private static func buildScanResult(from scannedTracks: [ScannedTrack]) -> ScanResult {
        var grouped: [String: [ScannedTrack]] = [:]
        for item in scannedTracks {
            grouped[item.albumID, default: []].append(item)
        }

        var albums: [Album] = []
        albums.reserveCapacity(grouped.count)
        var artworkSources: [String: ArtworkSource] = [:]

        for (albumID, rawItems) in grouped {
            let sortedItems = rawItems.sorted { lhs, rhs in
                let lDisc = lhs.discNumber ?? 1
                let rDisc = rhs.discNumber ?? 1
                if lDisc != rDisc { return lDisc < rDisc }

                let lTrack = lhs.trackNumber ?? Int.max
                let rTrack = rhs.trackNumber ?? Int.max
                if lTrack != rTrack { return lTrack < rTrack }

                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }

            guard let first = sortedItems.first else { continue }

            // Determine dominant embedded artwork hash or folder cover fallback for the album.
            let (albumArtworkKey, albumArtworkSource) = resolveAlbumArtwork(
                albumID: albumID,
                items: sortedItems
            )
            if let albumArtworkSource {
                artworkSources[albumArtworkKey] = albumArtworkSource
            }

            var tracks: [Track] = []
            tracks.reserveCapacity(sortedItems.count)

            for item in sortedItems {
                let finalArtworkKey: String
                if let embeddedKey = item.embeddedArtworkKey, embeddedKey != albumArtworkKey {
                    finalArtworkKey = embeddedKey
                    if let embeddedSource = item.embeddedArtworkSource {
                        artworkSources[embeddedKey] = embeddedSource
                    }
                } else {
                    finalArtworkKey = albumArtworkKey
                }

                tracks.append(Track(
                    id: item.trackID,
                    url: item.url,
                    title: item.title,
                    artist: item.artist,
                    albumArtist: item.albumArtist,
                    albumTitle: item.albumTitle,
                    albumID: albumID,
                    trackNumber: item.trackNumber,
                    discNumber: item.discNumber,
                    year: item.year,
                    genre: item.genre,
                    duration: item.duration,
                    fileSize: item.fileSize,
                    format: item.format,
                    artworkKey: finalArtworkKey,
                    isMissingOrUnreadable: item.isMissingOrUnreadable
                ))
            }

            let albumYear = sortedItems.compactMap(\.year).first
            let albumGenre = sortedItems.compactMap(\.genre).first
            let dateAdded = sortedItems.map(\.dateAdded).max() ?? Date()

            albums.append(Album(
                id: albumID,
                title: first.albumTitle,
                artist: first.albumArtist,
                year: albumYear,
                genre: albumGenre,
                folderURL: first.folderURL,
                artworkKey: albumArtworkKey,
                tracks: tracks,
                dateAdded: dateAdded
            ))
        }

        albums.sort { $0.dateAdded > $1.dateAdded }
        return ScanResult(albums: albums, artworkSources: artworkSources)
    }

    private static func resolveAlbumArtwork(
        albumID: String,
        items: [ScannedTrack]
    ) -> (key: String, source: ArtworkSource?) {
        var counts: [String: Int] = [:]
        var sourceByHash: [String: ArtworkSource] = [:]
        var order: [String] = []

        for item in items {
            if let key = item.embeddedArtworkKey {
                if counts[key] == nil {
                    order.append(key)
                    if let source = item.embeddedArtworkSource {
                        sourceByHash[key] = source
                    }
                }
                counts[key, default: 0] += 1
            }
        }

        if let dominant = order.max(by: { (counts[$0] ?? 0) < (counts[$1] ?? 0) }) {
            return (dominant, sourceByHash[dominant])
        }

        for item in items {
            if let folderKey = item.folderCoverKey, let folderSource = item.folderCoverSource {
                return (folderKey, folderSource)
            }
        }

        return ("noart_\(albumID)", nil)
    }

    // MARK: - String & Path Helpers

    private static func parseFilename(_ rawName: String) -> (trackNumber: Int?, title: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip leading "01 - " or "01. " or "01-" track number prefixes.
        let pattern = #"^(\d{1,3})\s*(?:-\s*|\.\s+)(.+)$"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let numRange = Range(match.range(at: 1), in: trimmed),
           let titleRange = Range(match.range(at: 2), in: trimmed)
        {
            let number = Int(trimmed[numRange])
            let cleanTitle = String(trimmed[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanTitle.isEmpty {
                return (number, cleanTitle)
            }
        }
        return (nil, trimmed.isEmpty ? "Untitled" : trimmed)
    }

    private static func inferArtistFromGrandparent(parentFolder: URL, rootURL: URL) -> String? {
        let grandparent = parentFolder.deletingLastPathComponent().standardizedFileURL
        let rootPath = rootURL.standardizedFileURL.path
        let grandparentPath = grandparent.path

        guard grandparentPath != rootPath,
              grandparentPath.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
        else {
            return nil
        }

        return nonEmpty(grandparent.lastPathComponent)
    }

    private static func extractYear(from string: String) -> Int? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix4 = trimmed.prefix(4)
        if prefix4.count == 4, prefix4.allSatisfy(\.isNumber), let year = Int(prefix4) {
            return year
        }
        return nil
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }

    private static func deterministicID(prefix: String, input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        let hex = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        return "\(prefix)_\(hex)"
    }
}
