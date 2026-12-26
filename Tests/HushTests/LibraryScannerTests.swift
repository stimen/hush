import AppKit
import Foundation
import Testing
@testable import Hush

@Suite("FLAC Metadata Parser & Library Scanner")
struct LibraryScannerTests {
    @Test("Parses synthetic FLAC with STREAMINFO, Cyrillic Vorbis comments, and PICTURE")
    func parsesSyntheticFLACBuffer() throws {
        let fakeJPEG = Data([
            0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10,
            0x4A, 0x46, 0x49, 0x46, 0x00, 0x01,
            0x11, 0x22, 0x33, 0x44, 0xFF, 0xD9
        ])

        let flacData = makeSyntheticFLAC(
            sampleRate: 96_000,
            channels: 2,
            bitDepth: 24,
            totalSamples: 960_000,
            comments: [
                "TITLE=Ночной Дозор",
                "ARTIST=Кино",
                "ALBUM=Группа крови",
                "TRACKNUMBER=04/11",
                "DATE=1997"
            ],
            pictureBytes: fakeJPEG
        )

        let parsed = try #require(FLACMetadataParser.parse(data: flacData))
        #expect(parsed.sampleRate == 96_000)
        #expect(parsed.bitDepth == 24)
        #expect(parsed.channels == 2)
        #expect(parsed.totalSamples == 960_000)
        #expect(parsed.duration == 10.0)

        #expect(parsed.title == "Ночной Дозор")
        #expect(parsed.artist == "Кино")
        #expect(parsed.album == "Группа крови")
        #expect(parsed.trackNumber == 4)
        #expect(parsed.year == 1997)

        let expectedHash = FLACMetadataParser.sha256ArtworkKey(for: fakeJPEG)
        #expect(parsed.pictureHash == expectedHash)
        #expect(parsed.hasPicture)

        // Parsing the same data again produces the exact same picture hash.
        let secondParse = try #require(FLACMetadataParser.parse(data: flacData))
        #expect(secondParse.pictureHash == parsed.pictureHash)

        // Extracting picture bytes yields exact original payload.
        let extractedPicture = try #require(FLACMetadataParser.extractPictureData(from: flacData))
        #expect(extractedPicture == fakeJPEG)
    }

    @Test("Scanning folder with two FLACs produces 1 sorted Album sharing identical artworkKey")
    func scansTemporaryFolderIntoSingleAlbum() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-scanner-test-\(UUID().uuidString)", isDirectory: true)
        let albumDir = tempRoot.appendingPathComponent("Кино/Группа крови", isDirectory: true)
        try FileManager.default.createDirectory(at: albumDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: tempRoot)
        }

        let sharedCover = Data([0xFF, 0xD8, 0xFF, 0xE0, 0xAA, 0xBB, 0xCC, 0xDD, 0xFF, 0xD9])

        let track2Data = makeSyntheticFLAC(
            sampleRate: 44_100,
            channels: 2,
            bitDepth: 16,
            totalSamples: 441_000,
            comments: [
                "TITLE=Закрой за мной дверь",
                "ARTIST=Кино",
                "ALBUMARTIST=Кино",
                "ALBUM=Группа крови",
                "TRACKNUMBER=02/11",
                "DATE=1988"
            ],
            pictureBytes: sharedCover
        )

        let track1Data = makeSyntheticFLAC(
            sampleRate: 44_100,
            channels: 2,
            bitDepth: 16,
            totalSamples: 441_000,
            comments: [
                "TITLE=Группа крови",
                "ARTIST=Кино",
                "ALBUMARTIST=Кино",
                "ALBUM=Группа крови",
                "TRACKNUMBER=01/11",
                "DATE=1988"
            ],
            pictureBytes: sharedCover
        )

        try track2Data.write(to: albumDir.appendingPathComponent("02 - Track Two.flac"))
        try track1Data.write(to: albumDir.appendingPathComponent("01 - Track One.flac"))

        let scanner = LibraryScanner()
        let result = await scanner.scan(folderURL: tempRoot)

        #expect(result.albums.count == 1)
        let album = try #require(result.albums.first)
        #expect(album.title == "Группа крови")
        #expect(album.artist == "Кино")
        #expect(album.year == 1988)
        #expect(album.tracks.count == 2)

        #expect(album.tracks[0].trackNumber == 1)
        #expect(album.tracks[0].title == "Группа крови")
        #expect(album.tracks[1].trackNumber == 2)
        #expect(album.tracks[1].title == "Закрой за мной дверь")

        // Critical invariant: all tracks in the album share the exact same artworkKey.
        #expect(album.tracks[0].artworkKey == album.artworkKey)
        #expect(album.tracks[1].artworkKey == album.artworkKey)
        #expect(album.tracks[0].artworkKey == album.tracks[1].artworkKey)
        #expect(result.artworkSources[album.artworkKey] != nil)
    }

    // MARK: - Synthetic FLAC Builder

    private func makeSyntheticFLAC(
        sampleRate: Int,
        channels: Int,
        bitDepth: Int,
        totalSamples: UInt64,
        comments: [String],
        pictureBytes: Data
    ) -> Data {
        var buffer = Data([0x66, 0x4C, 0x61, 0x43]) // "fLaC"

        // 1. STREAMINFO (type 0, not last)
        var streamInfo = Data(count: 10) // min/max block & frame sizes
        let packed: UInt64 =
            (UInt64(sampleRate & 0xFFFFF) << 44) |
            (UInt64((channels - 1) & 0x07) << 41) |
            (UInt64((bitDepth - 1) & 0x1F) << 36) |
            (totalSamples & 0x0F_FFFF_FFFF)
        appendUInt64BE(packed, to: &streamInfo)
        streamInfo.append(Data(count: 16)) // MD5
        appendBlockHeader(type: 0, isLast: false, length: streamInfo.count, to: &buffer)
        buffer.append(streamInfo)

        // 2. VORBIS_COMMENT (type 4, not last)
        var vorbis = Data()
        let vendor = Data("HushTest".utf8)
        appendUInt32LE(UInt32(vendor.count), to: &vorbis)
        vorbis.append(vendor)
        appendUInt32LE(UInt32(comments.count), to: &vorbis)
        for comment in comments {
            let bytes = Data(comment.utf8)
            appendUInt32LE(UInt32(bytes.count), to: &vorbis)
            vorbis.append(bytes)
        }
        appendBlockHeader(type: 4, isLast: false, length: vorbis.count, to: &buffer)
        buffer.append(vorbis)

        // 3. PICTURE (type 6, last)
        var picture = Data()
        appendUInt32BE(3, to: &picture) // Front Cover
        let mime = Data("image/jpeg".utf8)
        appendUInt32BE(UInt32(mime.count), to: &picture)
        picture.append(mime)
        appendUInt32BE(0, to: &picture) // description length
        appendUInt32BE(500, to: &picture) // width
        appendUInt32BE(500, to: &picture) // height
        appendUInt32BE(24, to: &picture) // depth
        appendUInt32BE(0, to: &picture) // colors
        appendUInt32BE(UInt32(pictureBytes.count), to: &picture)
        picture.append(pictureBytes)
        appendBlockHeader(type: 6, isLast: true, length: picture.count, to: &buffer)
        buffer.append(picture)

        return buffer
    }

    @Test("Custom artwork saves to app cache without modifying music folder and survives rescan")
    @MainActor
    func customArtworkSavesToCacheWithoutTouchingMusicAndSurvivesRescan() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-custom-art-\(UUID().uuidString)", isDirectory: true)
        let musicDir = sandbox.appendingPathComponent("Music/Squarepusher/Ultravisitor", isDirectory: true)
        let cacheDir = sandbox.appendingPathComponent("Caches/Artwork", isDirectory: true)
        let customDir = sandbox.appendingPathComponent("AppSupport/CustomArtwork", isDirectory: true)
        let indexURL = sandbox.appendingPathComponent("AppSupport/library-index.json")
        let pickedImageURL = sandbox.appendingPathComponent("Downloads/ultravisitor.png")

        try FileManager.default.createDirectory(at: musicDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pickedImageURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let suiteName = "hush.customart.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))

        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: sandbox)
        }

        // Create a valid FLAC without any embedded PICTURE block.
        let flacNoArt = makeSyntheticFLACWithoutPicture(
            title: "Ultravisitor",
            artist: "Squarepusher",
            album: "Ultravisitor",
            trackNumber: "01/15"
        )
        let trackURL = musicDir.appendingPathComponent("01_Ultravisitor.flac")
        try flacNoArt.write(to: trackURL)

        // Create a valid PNG image on disk outside the music folder.
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 32,
            pixelsHigh: 32,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(srgbRed: 0.2, green: 0.65, blue: 0.85, alpha: 1.0).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 32, height: 32)).fill()
        NSGraphicsContext.restoreGraphicsState()
        let pngData = try #require(rep.representation(using: .png, properties: [:]))
        try pngData.write(to: pickedImageURL)

        let artworkCache = ArtworkCache(diskDirectoryURL: cacheDir)
        let customStore = CustomArtworkStore(directoryURL: customDir)
        let libraryStore = LibraryStore(
            bookmarkStore: BookmarkStore(userDefaults: defaults),
            cacheStore: LibraryCacheStore(indexURL: indexURL),
            artworkCache: artworkCache,
            customArtworkStore: customStore
        )

        await libraryStore.loadFolder(sandbox.appendingPathComponent("Music", isDirectory: true))
        let album = try #require(libraryStore.albums.first)
        #expect(album.title == "Ultravisitor")
        #expect(libraryStore.hasArtwork(for: album) == false)
        #expect(libraryStore.hasCustomArtwork(forAlbumID: album.id) == false)
        #expect(artworkCache.revision(forKey: album.artworkKey) == 0)

        // Upload custom cover
        let saved = libraryStore.setCustomArtwork(from: pickedImageURL, for: album)
        #expect(saved == true)
        #expect(libraryStore.hasArtwork(for: album) == true)
        #expect(libraryStore.hasCustomArtwork(forAlbumID: album.id) == true)
        #expect(artworkCache.revision(forKey: album.artworkKey) == 1)

        // Music folder MUST remain untouched (still only the original FLAC file, identical bytes)
        let musicFolderContents = try FileManager.default.contentsOfDirectory(atPath: musicDir.path)
        #expect(musicFolderContents == ["01_Ultravisitor.flac"])
        #expect(try Data(contentsOf: trackURL) == flacNoArt)

        // Deleting original picked file from Downloads must NOT break the cached cover
        try FileManager.default.removeItem(at: pickedImageURL)
        let loaded = await artworkCache.loadImage(forKey: album.artworkKey, pixelSize: 440)
        #expect(loaded.image != nil)

        // Rescanning the library MUST preserve the custom cover
        await libraryStore.rescan()
        let rescannedAlbum = try #require(libraryStore.album(forID: album.id))
        #expect(libraryStore.hasArtwork(for: rescannedAlbum) == true)
        #expect(libraryStore.hasCustomArtwork(forAlbumID: rescannedAlbum.id) == true)

        // Removing custom cover cleanly reverts to no-art and bumps revision
        libraryStore.removeCustomArtwork(for: rescannedAlbum)
        #expect(libraryStore.hasArtwork(for: rescannedAlbum) == false)
        #expect(libraryStore.hasCustomArtwork(forAlbumID: rescannedAlbum.id) == false)
        #expect(artworkCache.revision(forKey: rescannedAlbum.artworkKey) == 2)
    }

    private func makeSyntheticFLACWithoutPicture(
        title: String,
        artist: String,
        album: String,
        trackNumber: String
    ) -> Data {
        var buffer = Data("fLaC".utf8)
        var streamInfo = Data(count: 34)
        let packed: UInt64 = (UInt64(44_100) << 44)
            | (UInt64(1) << 41)
            | (UInt64(15) << 36)
            | UInt64(44_100 * 5)
        for i in 0..<8 {
            streamInfo[10 + i] = UInt8((packed >> (56 - i * 8)) & 0xFF)
        }
        appendBlockHeader(type: 0, isLast: false, length: 34, to: &buffer)
        buffer.append(streamInfo)

        let comments = [
            "TITLE=\(title)",
            "ARTIST=\(artist)",
            "ALBUMARTIST=\(artist)",
            "ALBUM=\(album)",
            "TRACKNUMBER=\(trackNumber)"
        ]
        var vorbis = Data()
        let vendor = Data("HushTest".utf8)
        appendUInt32LE(UInt32(vendor.count), to: &vorbis)
        vorbis.append(vendor)
        appendUInt32LE(UInt32(comments.count), to: &vorbis)
        for comment in comments {
            let bytes = Data(comment.utf8)
            appendUInt32LE(UInt32(bytes.count), to: &vorbis)
            vorbis.append(bytes)
        }
        appendBlockHeader(type: 4, isLast: true, length: vorbis.count, to: &buffer)
        buffer.append(vorbis)
        return buffer
    }

    private func appendBlockHeader(type: UInt8, isLast: Bool, length: Int, to data: inout Data) {
        let firstByte = (isLast ? 0x80 : 0x00) | (type & 0x7F)
        data.append(firstByte)
        data.append(UInt8((length >> 16) & 0xFF))
        data.append(UInt8((length >> 8) & 0xFF))
        data.append(UInt8(length & 0xFF))
    }

    private func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }

    private func appendUInt32BE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }

    private func appendUInt64BE(_ value: UInt64, to data: inout Data) {
        for shift in stride(from: 56, through: 0, by: -8) {
            data.append(UInt8((value >> shift) & 0xFF))
        }
    }
}
