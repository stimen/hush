import Foundation
import Testing
@testable import Hush

@Suite("QueueStore")
@MainActor
struct QueueStoreTests {

    // MARK: - Fixtures

    private static func makeTrack(
        id: String,
        title: String,
        artist: String = "Biosphere",
        albumTitle: String = "Substrata",
        albumID: String = "album-substrata",
        trackNumber: Int
    ) -> Track {
        Track(
            id: id,
            url: URL(fileURLWithPath: "/Music/\(albumID)/\(trackNumber)_\(id).flac"),
            title: title,
            artist: artist,
            albumArtist: artist,
            albumTitle: albumTitle,
            albumID: albumID,
            trackNumber: trackNumber,
            discNumber: 1,
            year: 1997,
            genre: "Ambient",
            duration: 240,
            fileSize: 32_000_000,
            format: AudioFormatInfo(codec: "FLAC", sampleRate: 44_100, bitDepth: 16, channels: 2),
            artworkKey: "art-\(albumID)"
        )
    }

    private static func makeAlbum(
        id: String = "album-substrata",
        title: String = "Substrata",
        artist: String = "Biosphere",
        trackCount: Int = 5
    ) -> Album {
        let tracks = (1...trackCount).map { idx in
            makeTrack(
                id: "\(id)-t\(idx)",
                title: "\(title) Track \(idx)",
                artist: artist,
                albumTitle: title,
                albumID: id,
                trackNumber: idx
            )
        }
        return Album(
            id: id,
            title: title,
            artist: artist,
            year: 1997,
            genre: "Ambient",
            folderURL: URL(fileURLWithPath: "/Music/\(id)"),
            artworkKey: "art-\(id)",
            tracks: tracks
        )
    }

    // MARK: - Tests

    @Test func defaultEndBehaviorIsStop() {
        let store = QueueStore()
        #expect(store.endBehavior == .stop)
        #expect(store.nowPlaying == nil)
        #expect(store.manualUpNext.isEmpty)
        #expect(store.sourceUpcoming.isEmpty)
        #expect(store.source == nil)
        #expect(store.isShuffleEnabled == false)
        #expect(store.canGoNext == false)
        #expect(store.canGoPrevious == false)
    }

    @Test func playAlbumSetsNowPlayingSourceAndSourceUpcomingStrictlyFromAlbum() {
        let store = QueueStore()
        let substrata = Self.makeAlbum(id: "substrata", title: "Substrata", trackCount: 4)

        let started = store.playAlbum(substrata)

        #expect(started == substrata.tracks[0])
        #expect(store.nowPlaying == substrata.tracks[0])
        #expect(store.source == .album(id: "substrata", title: "Substrata"))
        #expect(store.source?.displayTitle == "FROM «SUBSTRATA»")
        #expect(store.sourceUpcoming == Array(substrata.tracks[1...]))
        #expect(store.sourceUpcoming.allSatisfy { $0.albumID == "substrata" })
        #expect(store.isShuffleEnabled == false)
    }

    @Test func playAlbumStartingAtSpecificTrackAndShuffled() {
        let store = QueueStore()
        let substrata = Self.makeAlbum(id: "substrata", title: "Substrata", trackCount: 6)

        // Starting at track 3 unshuffled
        let midStart = store.playAlbum(substrata, startingAt: substrata.tracks[2], shuffled: false)
        #expect(midStart == substrata.tracks[2])
        #expect(store.sourceUpcoming == [substrata.tracks[3], substrata.tracks[4], substrata.tracks[5]])

        // Starting at track 2 shuffled
        let shuffledStart = store.playAlbum(substrata, startingAt: substrata.tracks[1], shuffled: true)
        #expect(shuffledStart == substrata.tracks[1])
        #expect(store.isShuffleEnabled == true)
        #expect(store.source == .shuffledAlbum(id: "substrata", title: "Substrata"))
        #expect(store.source?.displayTitle == "FROM «SUBSTRATA» (SHUFFLED)")
        #expect(store.sourceUpcoming.count == 5)
        #expect(!store.sourceUpcoming.contains(substrata.tracks[1]))
        #expect(store.sourceUpcoming.allSatisfy { $0.albumID == "substrata" })
        #expect(Set(store.sourceUpcoming.map(\.id)) == Set(substrata.tracks.filter { $0.id != substrata.tracks[1].id }.map(\.id)))
    }

    @Test func manualUpNextPlaysBeforeSourceUpcomingWithoutPollutingSource() {
        let store = QueueStore()
        let substrata = Self.makeAlbum(id: "substrata", title: "Substrata", trackCount: 3)
        let foreign1 = Self.makeTrack(
            id: "foreign-1",
            title: "An Ending (Ascent)",
            artist: "Brian Eno",
            albumTitle: "Apollo",
            albumID: "album-apollo",
            trackNumber: 1
        )
        let foreign2 = Self.makeTrack(
            id: "foreign-2",
            title: "Deep Blue Day",
            artist: "Brian Eno",
            albumTitle: "Apollo",
            albumID: "album-apollo",
            trackNumber: 2
        )

        store.playAlbum(substrata)
        store.addToQueue(foreign2)
        store.playNext(foreign1)

        #expect(store.manualUpNext == [foreign1, foreign2])
        #expect(store.source?.displayTitle == "FROM «SUBSTRATA»")
        #expect(store.sourceUpcoming == [substrata.tracks[1], substrata.tracks[2]])
        #expect(store.sourceUpcoming.allSatisfy { $0.albumID == "substrata" })

        // First advance plays foreign1 from manualUpNext; sourceUpcoming remains untouched
        #expect(store.advanceToNext() == foreign1)
        #expect(store.manualUpNext == [foreign2])
        #expect(store.source?.displayTitle == "FROM «SUBSTRATA»")
        #expect(store.sourceUpcoming == [substrata.tracks[1], substrata.tracks[2]])

        // Second advance plays foreign2 from manualUpNext
        #expect(store.advanceToNext() == foreign2)
        #expect(store.manualUpNext.isEmpty)
        #expect(store.sourceUpcoming == [substrata.tracks[1], substrata.tracks[2]])

        // Third advance resumes sourceUpcoming honestly
        #expect(store.advanceToNext() == substrata.tracks[1])
        #expect(store.sourceUpcoming == [substrata.tracks[2]])
    }

    @Test func endBehaviorStopReturnsNilAfterLastTrack() {
        let store = QueueStore()
        let ep = Self.makeAlbum(id: "ep", title: "Silence EP", trackCount: 2)

        store.playAlbum(ep)
        #expect(store.endBehavior == .stop)
        #expect(store.advanceToNext() == ep.tracks[1])
        #expect(store.canGoNext == false)
        #expect(store.advanceToNext() == nil)
        #expect(store.nowPlaying == ep.tracks[1])
    }

    @Test func endBehaviorRepeatSourceRestartsAlbumAfterLastTrack() {
        let store = QueueStore()
        let ep = Self.makeAlbum(id: "ep", title: "Loop EP", trackCount: 2)

        store.playAlbum(ep)
        store.endBehavior = .repeatSource

        #expect(store.advanceToNext() == ep.tracks[1])
        #expect(store.canGoNext == true)

        let restarted = store.advanceToNext()
        #expect(restarted == ep.tracks[0])
        #expect(store.nowPlaying == ep.tracks[0])
        #expect(store.sourceUpcoming == [ep.tracks[1]])
        #expect(store.source == .album(id: "ep", title: "Loop EP"))
    }

    @Test func endBehaviorNextAlbumTransitionsHonestlyToNextAlbum() {
        let store = QueueStore()
        let album1 = Self.makeAlbum(id: "a1", title: "First Album", trackCount: 2)
        let album2 = Self.makeAlbum(id: "a2", title: "Second Album", trackCount: 3)

        store.playAlbum(album1)
        store.endBehavior = .nextAlbum

        #expect(store.advanceToNext() == album1.tracks[1])

        let transitioned = store.advanceToNext { currentID in
            #expect(currentID == "a1")
            return album2
        }

        #expect(transitioned == album2.tracks[0])
        #expect(store.nowPlaying == album2.tracks[0])
        #expect(store.source == .album(id: "a2", title: "Second Album"))
        #expect(store.source?.displayTitle == "FROM «SECOND ALBUM»")
        #expect(store.sourceUpcoming == [album2.tracks[1], album2.tracks[2]])

        // Exhaust album2 with provider returning nil
        #expect(store.advanceToNext() == album2.tracks[1])
        #expect(store.advanceToNext() == album2.tracks[2])
        #expect(store.advanceToNext(nextAlbumProvider: { _ in nil }) == nil)
    }

    @Test func moveRemoveJumpAndClearManualUpNext() {
        let store = QueueStore()
        let album = Self.makeAlbum(id: "a1", title: "Substrata", trackCount: 3)
        let m1 = Self.makeTrack(id: "m1", title: "Manual 1", albumTitle: "Other", albumID: "other", trackNumber: 1)
        let m2 = Self.makeTrack(id: "m2", title: "Manual 2", albumTitle: "Other", albumID: "other", trackNumber: 2)
        let m3 = Self.makeTrack(id: "m3", title: "Manual 3", albumTitle: "Other", albumID: "other", trackNumber: 3)

        store.playAlbum(album)
        store.addToQueue(m1)
        store.addToQueue(m2)
        store.addToQueue(m3)

        // Move m3 (index 2) to front (index 0)
        store.moveManualTracks(from: IndexSet(integer: 2), to: 0)
        #expect(store.manualUpNext == [m3, m1, m2])

        // Remove m1 (index 1)
        store.removeManualTrack(at: IndexSet(integer: 1))
        #expect(store.manualUpNext == [m3, m2])

        // Jump to m2 (index 1): skips m3, plays m2, preserves sourceUpcoming
        let jumped = store.jumpToManualTrack(at: 1)
        #expect(jumped == m2)
        #expect(store.nowPlaying == m2)
        #expect(store.manualUpNext.isEmpty)
        #expect(store.sourceUpcoming == [album.tracks[1], album.tracks[2]])

        // Add more and clear
        store.addToQueue(m1)
        store.addToQueue(m3)
        #expect(store.hasManualUpNext == true)
        store.clearManualUpNext()
        #expect(store.manualUpNext.isEmpty)
        #expect(store.hasManualUpNext == false)

        // Jump to source track 2 (index 1 in sourceUpcoming)
        let sourceJumped = store.jumpToSourceTrack(at: 1)
        #expect(sourceJumped == album.tracks[2])
        #expect(store.nowPlaying == album.tracks[2])
        #expect(store.sourceUpcoming.isEmpty)
    }

    @Test func stepToPreviousRestartsAfterThreeSecondsOrStepsBackWithinThreeSeconds() {
        let store = QueueStore()

        // Empty queue -> .none
        #expect(store.stepToPrevious(currentPlaybackTime: 0.0) == .none)

        let album = Self.makeAlbum(id: "a1", title: "Substrata", trackCount: 3)
        let foreign = Self.makeTrack(
            id: "f1",
            title: "Foreign",
            artist: "Other",
            albumTitle: "Other",
            albumID: "other",
            trackNumber: 1
        )

        store.playAlbum(album)

        // Empty history -> .restartCurrent
        #expect(store.stepToPrevious(currentPlaybackTime: 1.0) == .restartCurrent)

        // Advance to track 2
        store.advanceToNext()
        #expect(store.nowPlaying == album.tracks[1])

        // > 3.0s restarts current without losing history
        #expect(store.stepToPrevious(currentPlaybackTime: 3.1) == .restartCurrent)
        #expect(store.nowPlaying == album.tracks[1])
        #expect(store.history == [album.tracks[0]])

        // <= 3.0s steps back to track 1 and puts track 2 back at front of sourceUpcoming
        #expect(store.stepToPrevious(currentPlaybackTime: 3.0) == .playTrack(album.tracks[0]))
        #expect(store.nowPlaying == album.tracks[0])
        #expect(store.sourceUpcoming == [album.tracks[1], album.tracks[2]])

        // Play a manual track, then step back -> manual track returns to manualUpNext, not sourceUpcoming
        store.playNext(foreign)
        #expect(store.advanceToNext() == foreign)
        #expect(store.stepToPrevious(currentPlaybackTime: 0.5) == .playTrack(album.tracks[0]))
        #expect(store.manualUpNext == [foreign])
        #expect(store.sourceUpcoming == [album.tracks[1], album.tracks[2]])
    }

    @Test func toggleShuffleKeepsNowPlayingIntactAndOnlyShufflesCurrentAlbum() {
        let store = QueueStore()
        let album = Self.makeAlbum(id: "substrata", title: "Substrata", trackCount: 8)
        let foreign = Self.makeTrack(
            id: "foreign",
            title: "Foreign",
            artist: "Other",
            albumTitle: "Other",
            albumID: "other",
            trackNumber: 1
        )

        store.playAlbum(album, startingAt: album.tracks[1])
        store.addToQueue(foreign)

        let expectedUpcomingIDs = Set(album.tracks[2...].map(\.id))

        // Enable shuffle
        store.toggleShuffle()
        #expect(store.isShuffleEnabled == true)
        #expect(store.nowPlaying == album.tracks[1])
        #expect(store.source == .shuffledAlbum(id: "substrata", title: "Substrata"))
        #expect(store.source?.displayTitle == "FROM «SUBSTRATA» (SHUFFLED)")
        #expect(store.manualUpNext == [foreign])
        #expect(Set(store.sourceUpcoming.map(\.id)) == expectedUpcomingIDs)
        #expect(store.sourceUpcoming.allSatisfy { $0.albumID == "substrata" })

        // Disable shuffle -> restores original album order after nowPlaying
        store.toggleShuffle()
        #expect(store.isShuffleEnabled == false)
        #expect(store.nowPlaying == album.tracks[1])
        #expect(store.source == .album(id: "substrata", title: "Substrata"))
        #expect(store.source?.displayTitle == "FROM «SUBSTRATA»")
        #expect(store.manualUpNext == [foreign])
        #expect(store.sourceUpcoming == Array(album.tracks[2...]))
    }

    @Test func cycleEndBehaviorCyclesThroughAllModes() {
        let store = QueueStore()
        #expect(store.endBehavior == .stop)
        store.cycleEndBehavior()
        #expect(store.endBehavior == .repeatSource)
        store.cycleEndBehavior()
        #expect(store.endBehavior == .nextAlbum)
        store.cycleEndBehavior()
        #expect(store.endBehavior == .stop)
    }

    @Test func peekNextTrackFollowsManualThenSourceThenEndBehavior() {
        let store = QueueStore()
        let album = Self.makeAlbum(trackCount: 3)
        let foreign = Self.makeTrack(
            id: "foreign",
            title: "Foreign",
            artist: "Other",
            albumTitle: "Other",
            albumID: "other",
            trackNumber: 1
        )
        var changeCount = 0
        store.onQueueChanged = { changeCount += 1 }

        store.playAlbum(album)
        #expect(store.peekNextTrack() == album.tracks[1])

        store.playNext(foreign)
        #expect(store.peekNextTrack() == foreign)

        store.advanceToNext()
        store.advanceToNext()
        store.advanceToNext()
        #expect(store.nowPlaying == album.tracks[2])
        #expect(store.peekNextTrack() == nil)

        store.endBehavior = .repeatSource
        #expect(store.peekNextTrack() == album.tracks[0])
        #expect(changeCount > 0)
    }
}
