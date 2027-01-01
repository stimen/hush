import AppKit
import Foundation
@preconcurrency import MediaPlayer
import Testing
@testable import Hush

@Suite("PlayerStore")
@MainActor
struct PlayerStoreTests {

    // MARK: - Fixtures

    private static func makeIsolatedDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "com.hush.tests.playerstore.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    private static func makeLibraryStore(
        defaults: UserDefaults,
        tempRoot: URL
    ) -> LibraryStore {
        let bookmarkStore = BookmarkStore(userDefaults: defaults, keyPrefix: "hush.test.libraryFolder")
        let cacheStore = LibraryCacheStore(
            indexURL: tempRoot.appendingPathComponent("library-index.json", isDirectory: false)
        )
        let artworkCache = ArtworkCache(
            diskDirectoryURL: tempRoot.appendingPathComponent("ArtworkCache", isDirectory: true)
        )
        return LibraryStore(
            bookmarkStore: bookmarkStore,
            cacheStore: cacheStore,
            artworkCache: artworkCache
        )
    }

    private static func makeTinyPCMData(durationSeconds: Double = 0.05) -> Data {
        let sampleRate = 44_100
        let channels = 2
        let bitsPerSample = 16
        let frameCount = max(1, Int(Double(sampleRate) * durationSeconds))
        let dataByteCount = frameCount * channels * (bitsPerSample / 8)
        let byteRate = sampleRate * channels * (bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)

        var data = Data()
        data.append(contentsOf: "RIFF".utf8)
        appendLittleEndian(UInt32(36 + dataByteCount), to: &data)
        data.append(contentsOf: "WAVE".utf8)

        data.append(contentsOf: "fmt ".utf8)
        appendLittleEndian(UInt32(16), to: &data)
        appendLittleEndian(UInt16(1), to: &data) // PCM
        appendLittleEndian(UInt16(channels), to: &data)
        appendLittleEndian(UInt32(sampleRate), to: &data)
        appendLittleEndian(UInt32(byteRate), to: &data)
        appendLittleEndian(UInt16(blockAlign), to: &data)
        appendLittleEndian(UInt16(bitsPerSample), to: &data)

        data.append(contentsOf: "data".utf8)
        appendLittleEndian(UInt32(dataByteCount), to: &data)
        data.append(Data(repeating: 0, count: dataByteCount))
        return data
    }

    private static func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { bytes in
            data.append(contentsOf: bytes)
        }
    }

    // MARK: - Tests

    @Test("Playing album with missing track files marks them unreadable, sets skipped banner, and stops cleanly")
    func playAlbumWithMissingFilesMarksUnreadableAndStopsCleanly() async throws {
        let (defaults, suiteName) = Self.makeIsolatedDefaults()
        let sandboxRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-playerstore-test-\(UUID().uuidString)", isDirectory: true)
        let musicRoot = sandboxRoot.appendingPathComponent("Music", isDirectory: true)
        let albumDir = musicRoot.appendingPathComponent("Test Artist/Missing Album", isDirectory: true)
        try FileManager.default.createDirectory(at: albumDir, withIntermediateDirectories: true)

        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: sandboxRoot)
        }

        let wavData = Self.makeTinyPCMData()
        let fileNames = ["01 - First.wav", "02 - Second.wav", "03 - Third.wav"]
        for name in fileNames {
            try wavData.write(to: albumDir.appendingPathComponent(name))
        }

        let libraryStore = Self.makeLibraryStore(defaults: defaults, tempRoot: sandboxRoot)
        await libraryStore.loadFolder(musicRoot)

        let scannedAlbum = try #require(libraryStore.albums.first)
        #expect(scannedAlbum.tracks.count == 3)

        // Delete the files on disk so every track URL becomes missing.
        try FileManager.default.removeItem(at: musicRoot)

        let queueStore = QueueStore()
        let preferences = HushPreferences(userDefaults: defaults)
        let deviceMonitor = CoreAudioDeviceMonitor()
        let playerStore = PlayerStore(
            libraryStore: libraryStore,
            queueStore: queueStore,
            audioEngine: AudioEngine(),
            deviceMonitor: deviceMonitor,
            preferences: preferences,
            enableSystemMediaControls: false
        )
        defer {
            deviceMonitor.stopMonitoring()
            playerStore.dismissSkippedBanner()
        }

        playerStore.playAlbum(scannedAlbum)

        #expect(!playerStore.isPlaying)
        #expect(playerStore.playbackAnchor == nil)
        #expect(playerStore.duration == 0)

        let banner = try #require(playerStore.skippedFileBanner)
        #expect(banner.fileName == "03 - Third.wav")
        #expect(banner.url.lastPathComponent == "03 - Third.wav")

        for track in scannedAlbum.tracks {
            let updatedTrack = try #require(libraryStore.tracksByID[track.id])
            #expect(updatedTrack.isMissingOrUnreadable)
        }

        let updatedAlbum = try #require(libraryStore.album(forID: scannedAlbum.id))
        let allUnreadable = updatedAlbum.tracks.allSatisfy(\.isMissingOrUnreadable)
        #expect(allUnreadable)
    }

    @Test("Playing entirely missing album with repeatSource stops cleanly without infinite loop")
    func missingAlbumWithRepeatSourceTerminatesSafely() {
        let (defaults, suiteName) = Self.makeIsolatedDefaults()
        let sandboxRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-playerstore-repeat-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: sandboxRoot, withIntermediateDirectories: true)

        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: sandboxRoot)
        }

        let missingTracks = (1...3).map { (index: Int) -> Track in
            Track(
                id: "missing-track-\(index)",
                url: sandboxRoot.appendingPathComponent("missing_\(index).flac"),
                title: "Missing \(index)",
                artist: "Ghost",
                albumArtist: "Ghost",
                albumTitle: "Void",
                albumID: "missing-album",
                trackNumber: index,
                duration: 180,
                artworkKey: "art-missing"
            )
        }
        let album = Album(
            id: "missing-album",
            title: "Void",
            artist: "Ghost",
            folderURL: sandboxRoot,
            artworkKey: "art-missing",
            tracks: missingTracks
        )

        let libraryStore = Self.makeLibraryStore(defaults: defaults, tempRoot: sandboxRoot)
        let queueStore = QueueStore()
        let preferences = HushPreferences(userDefaults: defaults)
        let deviceMonitor = CoreAudioDeviceMonitor()
        let playerStore = PlayerStore(
            libraryStore: libraryStore,
            queueStore: queueStore,
            audioEngine: AudioEngine(),
            deviceMonitor: deviceMonitor,
            preferences: preferences,
            enableSystemMediaControls: false
        )
        defer {
            deviceMonitor.stopMonitoring()
            playerStore.dismissSkippedBanner()
        }

        playerStore.setEndBehavior(.repeatSource)
        playerStore.playAlbum(album)

        #expect(!playerStore.isPlaying)
        #expect(playerStore.skippedFileBanner != nil)
    }

    @Test("setEndBehavior updates both queueStore.endBehavior and HushPreferences")
    func setEndBehaviorPersistsToQueueAndPreferences() {
        let (defaults, suiteName) = Self.makeIsolatedDefaults()
        let sandboxRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-playerstore-prefs-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: sandboxRoot, withIntermediateDirectories: true)

        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: sandboxRoot)
        }

        let preferences = HushPreferences(userDefaults: defaults)
        let libraryStore = Self.makeLibraryStore(defaults: defaults, tempRoot: sandboxRoot)
        let queueStore = QueueStore()
        let deviceMonitor = CoreAudioDeviceMonitor()
        let playerStore = PlayerStore(
            libraryStore: libraryStore,
            queueStore: queueStore,
            audioEngine: AudioEngine(),
            deviceMonitor: deviceMonitor,
            preferences: preferences,
            enableSystemMediaControls: false
        )
        defer {
            deviceMonitor.stopMonitoring()
        }

        #expect(playerStore.queueStore.endBehavior == .stop)
        #expect(preferences.queueEndBehavior == .stop)

        playerStore.setEndBehavior(.repeatSource)
        #expect(playerStore.queueStore.endBehavior == .repeatSource)
        #expect(preferences.queueEndBehavior == .repeatSource)

        // Verify persistence round-trip via UserDefaults.
        let reloadedPreferences = HushPreferences(userDefaults: defaults)
        #expect(reloadedPreferences.queueEndBehavior == .repeatSource)

        playerStore.setEndBehavior(.nextAlbum)
        #expect(playerStore.queueStore.endBehavior == .nextAlbum)
        #expect(preferences.queueEndBehavior == .nextAlbum)
    }

    @Test("Volume clamping and scrubbing state transitions behave deterministically")
    func volumeClampingAndScrubbingState() {
        let (defaults, suiteName) = Self.makeIsolatedDefaults()
        let sandboxRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-playerstore-state-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: sandboxRoot, withIntermediateDirectories: true)

        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: sandboxRoot)
        }

        let preferences = HushPreferences(userDefaults: defaults)
        let libraryStore = Self.makeLibraryStore(defaults: defaults, tempRoot: sandboxRoot)
        let queueStore = QueueStore()
        let deviceMonitor = CoreAudioDeviceMonitor()
        let playerStore = PlayerStore(
            libraryStore: libraryStore,
            queueStore: queueStore,
            audioEngine: AudioEngine(),
            deviceMonitor: deviceMonitor,
            preferences: preferences,
            enableSystemMediaControls: false
        )
        defer {
            deviceMonitor.stopMonitoring()
        }

        playerStore.setVolume(-0.2)
        #expect(playerStore.volume == 0)

        playerStore.setVolume(1.5)
        #expect(playerStore.volume == 1)

        playerStore.setVolume(0.65)
        #expect(playerStore.volume == 0.65)

        playerStore.beginScrubbing(to: 12)
        #expect(playerStore.isScrubbing)
        #expect(playerStore.scrubPreviewTime == 0) // duration is 0 when no track is loaded

        playerStore.endScrubbing(at: 12)
        #expect(!playerStore.isScrubbing)
    }

    @Test("Queue edits and seek refresh the prepared gapless next track")
    func queueEditsAndSeekRefreshPreparedGaplessNextTrack() async throws {
        let (defaults, suiteName) = Self.makeIsolatedDefaults()
        let sandboxRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-playerstore-gapless-\(UUID().uuidString)", isDirectory: true)
        let musicRoot = sandboxRoot.appendingPathComponent("Music", isDirectory: true)
        let albumDir = musicRoot.appendingPathComponent("Test Artist/Gapless Album", isDirectory: true)
        try FileManager.default.createDirectory(at: albumDir, withIntermediateDirectories: true)

        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: sandboxRoot)
        }

        let wavData = Self.makeTinyPCMData(durationSeconds: 1.0)
        for name in ["01 - First.wav", "02 - Second.wav", "03 - Third.wav"] {
            try wavData.write(to: albumDir.appendingPathComponent(name))
        }
        let playNextURL = sandboxRoot.appendingPathComponent("Play Next.wav")
        try wavData.write(to: playNextURL)

        let libraryStore = Self.makeLibraryStore(defaults: defaults, tempRoot: sandboxRoot)
        await libraryStore.loadFolder(musicRoot)
        let scannedAlbum = try #require(libraryStore.albums.first)
        #expect(scannedAlbum.tracks.count == 3)

        let queueStore = QueueStore()
        let preferences = HushPreferences(userDefaults: defaults)
        let deviceMonitor = CoreAudioDeviceMonitor()
        let audioEngine = AudioEngine()
        let playerStore = PlayerStore(
            libraryStore: libraryStore,
            queueStore: queueStore,
            audioEngine: audioEngine,
            deviceMonitor: deviceMonitor,
            preferences: preferences,
            enableSystemMediaControls: false
        )
        defer {
            playerStore.shutdownAudio()
            deviceMonitor.stopMonitoring()
        }

        playerStore.playAlbum(scannedAlbum)
        #expect(playerStore.isPlaying)
        await audioEngine.waitForPreparedNextTrackForTesting()
        #expect(audioEngine.preparedNextURLForTesting == scannedAlbum.tracks[1].url)
        #expect(audioEngine.hasPreScheduledNextTrackForTesting)

        playerStore.seek(to: 0.2)
        await audioEngine.waitForPreparedNextTrackForTesting()
        #expect(audioEngine.preScheduledNextURLForTesting == scannedAlbum.tracks[1].url)

        let playNextTrack = Track(
            id: "play-next",
            url: playNextURL,
            title: "Play Next",
            artist: "Test Artist",
            albumArtist: "Test Artist",
            albumTitle: "Gapless Album",
            albumID: scannedAlbum.id,
            trackNumber: 99,
            duration: 1.0,
            artworkKey: scannedAlbum.artworkKey
        )
        queueStore.playNext(playNextTrack)
        await audioEngine.waitForPreparedNextTrackForTesting()
        #expect(audioEngine.preparedNextURLForTesting == playNextURL)
        #expect(audioEngine.preScheduledNextURLForTesting == playNextURL)

        playerStore.nextTrack()
        #expect(playerStore.currentTrack?.id == playNextTrack.id)
        #expect(audioEngine.gaplessSeamlessTransitionCountForTesting == 0)
        #expect(playerStore.isPlaying)
    }

    @Test("NowPlayingController.makeMPArtwork request handler runs safely off the main thread")
    func nowPlayingArtworkHandlerIsNonisolatedOffMainThread() async {
        let sourceImage = NSImage(size: NSSize(width: 64, height: 64))
        sourceImage.lockFocus()
        NSColor.systemBlue.setFill()
        NSBezierPath.fill(NSRect(x: 0, y: 0, width: 64, height: 64))
        sourceImage.unlockFocus()

        let artwork = NowPlayingController.makeMPArtwork(
            size: sourceImage.size,
            tiffData: sourceImage.tiffRepresentation
        )

        // MediaPlayer invokes MPMediaItemArtwork's handler on its own private serial background queue
        // (`*/accessQueue`). Running on a detached background queue directly reproduces that call path
        // and verifies Swift 6 does not trap with `_dispatch_assert_queue_fail`.
        let renderedSize: CGSize? = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let image = artwork.image(at: CGSize(width: 64, height: 64))
                continuation.resume(returning: image?.size)
            }
        }

        #expect(renderedSize != nil)
        #expect((renderedSize?.width ?? 0) > 0)
        #expect((renderedSize?.height ?? 0) > 0)
    }
}
