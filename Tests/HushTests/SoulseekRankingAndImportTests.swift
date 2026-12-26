import AppKit
import Foundation
import Testing
@testable import Hush

// MARK: - Suite 1: SoulseekSearchRanker Tests

@Suite("SoulseekSearchRanker Tests")
struct SoulseekSearchRankerTests {
    @Test("Studio ranks above Vinyl by default in separate sections, never mixed")
    func studioAboveVinylByDefault() {
        let studioFiles = makeAlbumFiles(
            username: "peer_studio",
            folder: "@@music\\ATL - Марабу (2015) [FLAC]",
            tracks: 3,
            sampleRate: 44_100,
            bitDepth: 16,
            duration: 200,
            sizePerTrack: 25_000_000,
            freeSlots: true,
            uploadSpeed: 500_000
        )
        let vinylFiles = makeAlbumFiles(
            username: "peer_vinyl",
            folder: "@@music\\ATL - Марабу (2015) [Vinyl Rip] [FLAC]",
            tracks: 3,
            sampleRate: 48_000,
            bitDepth: 24,
            duration: 200,
            sizePerTrack: 35_000_000,
            freeSlots: true,
            uploadSpeed: 900_000
        )

        let ranked = SoulseekSearchRanker.rank(
            studioFiles + vinylFiles,
            query: "ATL Марабу FLAC"
        )

        #expect(ranked.primarySectionTitle == "Студийные релизы")
        #expect(ranked.secondarySectionTitle == "Виниловые рипы")
        #expect(ranked.primaryCards.count == 1)
        #expect(ranked.secondaryCards.count == 1)
        #expect(ranked.primaryCards.allSatisfy { $0.edition == .studio })
        #expect(ranked.secondaryCards.allSatisfy { $0.edition == .vinyl })

        let vinylCard = ranked.secondaryCards[0]
        #expect(vinylCard.edition == .vinyl)
        #expect(vinylCard.edition.badge == "Vinyl")
    }

    @Test("Vinyl query flips section order so Vinyl is primary and Studio is secondary")
    func vinylQueryFlipsSectionOrder() {
        let studioFiles = makeAlbumFiles(
            username: "peer_studio",
            folder: "@@music\\ATL - Марабу (2015) [FLAC]",
            tracks: 3,
            sampleRate: 44_100,
            bitDepth: 16,
            duration: 200,
            sizePerTrack: 25_000_000,
            freeSlots: true,
            uploadSpeed: 500_000
        )
        let vinylFiles = makeAlbumFiles(
            username: "peer_vinyl",
            folder: "@@music\\ATL - Марабу (2015) [Vinyl Rip] [FLAC]",
            tracks: 3,
            sampleRate: 96_000,
            bitDepth: 24,
            duration: 200,
            sizePerTrack: 65_000_000,
            freeSlots: true,
            uploadSpeed: 500_000
        )

        let ranked = SoulseekSearchRanker.rank(
            studioFiles + vinylFiles,
            query: "ATL Марабу vinyl"
        )

        #expect(ranked.intent.prefersVinyl)
        #expect(ranked.primarySectionTitle == "Виниловые рипы")
        #expect(ranked.secondarySectionTitle == "Студийные релизы")
        #expect(ranked.primaryCards.count == 1)
        #expect(ranked.secondaryCards.count == 1)
        #expect(ranked.primaryCards[0].edition == .vinyl)
        #expect(ranked.secondaryCards[0].edition == .studio)
    }

    @Test("Heavy 24/96 is penalized when lighter complete 16/44.1 or 24/48 exists")
    func heavyHiResPenalizedWhenLighterExists() {
        let cd16 = makeAlbumFiles(
            username: "peer_cd",
            folder: "@@music\\ATL - Марабу (2015) [16-44.1]",
            tracks: 3,
            sampleRate: 44_100,
            bitDepth: 16,
            duration: 200,
            sizePerTrack: 25_000_000,
            freeSlots: true,
            uploadSpeed: 400_000
        )
        let sweet24 = makeAlbumFiles(
            username: "peer_2448",
            folder: "@@music\\ATL - Марабу (2015) [24-48]",
            tracks: 3,
            sampleRate: 48_000,
            bitDepth: 24,
            duration: 200,
            sizePerTrack: 40_000_000,
            freeSlots: true,
            uploadSpeed: 300_000
        )
        let heavy96 = makeAlbumFiles(
            username: "peer_96",
            folder: "@@music\\ATL - Марабу (2015) [24-96]",
            tracks: 3,
            sampleRate: 96_000,
            bitDepth: 24,
            duration: 200,
            sizePerTrack: 65_000_000,
            freeSlots: true,
            uploadSpeed: 900_000
        )

        let ranked = SoulseekSearchRanker.rank(
            heavy96 + cd16 + sweet24,
            query: "ATL Марабу FLAC"
        )

        // 16/44.1 (25 MB/track) and 24/48 (40 MB/track) have distinct size fingerprints
        // so both appear as .sweetSpot cards ranked above the penalized 24/96 card.
        #expect(ranked.primaryCards.count == 3)
        #expect(ranked.primaryCards[0].bestPeer.weightTier == .sweetSpot)
        #expect(ranked.primaryCards[1].bestPeer.weightTier == .sweetSpot)
        let bottomCard = ranked.primaryCards[2]
        #expect(bottomCard.bestPeer.weightTier == .heavy)
        #expect(bottomCard.bestPeer.hasLighterAlternative)
        #expect(bottomCard.explanationLine.contains("есть версия легче"))
    }

    @Test("Heavy 24/96 without lighter alternative is shown cleanly without lighter-version hint")
    func heavyHiResWithoutLighterAlternative() {
        let heavy96 = makeAlbumFiles(
            username: "peer_96",
            folder: "@@music\\ATL - Марабу (2015) [24-96]",
            tracks: 3,
            sampleRate: 96_000,
            bitDepth: 24,
            duration: 200,
            sizePerTrack: 65_000_000,
            freeSlots: true,
            uploadSpeed: 500_000
        )

        let ranked = SoulseekSearchRanker.rank(heavy96, query: "ATL Марабу FLAC")

        #expect(ranked.primaryCards.count == 1)
        let card = ranked.primaryCards[0]
        #expect(card.bestPeer.weightTier == .heavy)
        #expect(card.bestPeer.hasLighterAlternative == false)
        #expect(!card.explanationLine.contains("есть версия легче"))
    }

    @Test("Explicit 24/96 query does not penalize heavy 24/96 release")
    func explicitHiResQueryDoesNotPenalizeHeavy() {
        let cd16 = makeAlbumFiles(
            username: "peer_cd",
            folder: "@@music\\ATL - Марабу (2015) [16-44.1]",
            tracks: 3,
            sampleRate: 44_100,
            bitDepth: 16,
            duration: 200,
            sizePerTrack: 25_000_000,
            freeSlots: true,
            uploadSpeed: 200_000
        )
        let heavy96 = makeAlbumFiles(
            username: "peer_96",
            folder: "@@music\\ATL - Марабу (2015) [24-96]",
            tracks: 3,
            sampleRate: 96_000,
            bitDepth: 24,
            duration: 200,
            sizePerTrack: 65_000_000,
            freeSlots: true,
            uploadSpeed: 900_000
        )

        let ranked = SoulseekSearchRanker.rank(
            cd16 + heavy96,
            query: "ATL Марабу 24/96"
        )

        #expect(ranked.intent.prefersHiRes)
        #expect(ranked.primaryCards.count == 2)
        #expect(ranked.primaryCards[0].bestPeer.weightTier == .heavy)
    }

    @Test("Incomplete album missing track 03 is flagged and ranked below complete album")
    func incompleteAlbumFlaggedAndDemoted() {
        let complete = makeAlbumFiles(
            username: "peer_complete",
            folder: "@@music\\ATL - Марабу (2015) [FLAC]",
            trackNumbers: [1, 2, 3, 4],
            sampleRate: 44_100,
            bitDepth: 16,
            duration: 200,
            sizePerTrack: 25_000_000,
            freeSlots: false,
            queueLength: 5,
            uploadSpeed: 100_000
        )
        let incomplete = makeAlbumFiles(
            username: "peer_incomplete",
            folder: "@@music\\ATL - Марабу (2015) [FLAC]",
            trackNumbers: [1, 2, 4],
            sampleRate: 44_100,
            bitDepth: 16,
            duration: 200,
            sizePerTrack: 25_000_000,
            freeSlots: true,
            queueLength: 0,
            uploadSpeed: 900_000
        )

        let ranked = SoulseekSearchRanker.rank(
            incomplete + complete,
            query: "ATL Марабу FLAC"
        )

        #expect(ranked.primaryCards.count == 2)
        #expect(ranked.primaryCards[0].isIncomplete == false)

        let incompleteCard = ranked.primaryCards[1]
        #expect(incompleteCard.isIncomplete)
        #expect(incompleteCard.bestPeer.missingTrackNumbers == [3])
        #expect(incompleteCard.explanationLine.contains("Неполный"))
    }

    @Test("Suspicious transcode and fake hi-res upscale are flagged, demoted, and not deleted")
    func suspiciousTranscodeAndUpscaleDetection() {
        let verified = makeAlbumFiles(
            username: "peer_good",
            folder: "@@music\\Artist - Good Album [FLAC]",
            tracks: 2,
            sampleRate: 44_100,
            bitDepth: 16,
            duration: 200,
            sizePerTrack: 25_000_000, // 1000 kbps
            freeSlots: true,
            uploadSpeed: 500_000
        )
        // Tiny FLAC: 5 MB for 200s => 200 kbps (< 320 kbps)
        let tinyTranscode = makeAlbumFiles(
            username: "peer_tiny",
            folder: "@@music\\Artist - Tiny Transcode [FLAC]",
            tracks: 2,
            sampleRate: 44_100,
            bitDepth: 16,
            duration: 200,
            sizePerTrack: 5_000_000,
            freeSlots: true,
            uploadSpeed: 900_000
        )
        // Fake hi-res 24/192: 22.5 MB for 200s => 900 kbps (< 1400 kbps)
        let fakeHiRes = makeAlbumFiles(
            username: "peer_upscale",
            folder: "@@music\\Artist - Fake HiRes [24-192]",
            tracks: 2,
            sampleRate: 192_000,
            bitDepth: 24,
            duration: 200,
            sizePerTrack: 22_500_000,
            freeSlots: true,
            uploadSpeed: 900_000
        )

        let ranked = SoulseekSearchRanker.rank(
            tinyTranscode + fakeHiRes + verified,
            query: "Artist FLAC"
        )

        // All 3 remain visible (not deleted), verified ranks first.
        #expect(ranked.primaryCards.count == 3)
        #expect(ranked.primaryCards[0].honesty == .verified)

        let tinyCard = ranked.primaryCards.first { $0.displayTitle.contains("Tiny Transcode") }
        let fakeCard = ranked.primaryCards.first { $0.displayTitle.contains("Fake HiRes") }

        #expect(tinyCard != nil)
        if case .suspicious = tinyCard?.honesty {
            #expect(tinyCard?.explanationLine.contains("Подозрительный источник") == true)
        } else {
            Issue.record("Expected tiny FLAC to be marked suspicious")
        }

        #expect(fakeCard != nil)
        if case .suspicious = fakeCard?.honesty {
            #expect(fakeCard?.explanationLine.contains("Подозрительный источник") == true)
        } else {
            Issue.record("Expected fake hi-res FLAC to be marked suspicious")
        }
    }

    @Test("Unconfirmed format is marked unconfirmed, ranked below verified, and kept available")
    func unconfirmedFormatDemotedButAvailable() {
        let verified = makeAlbumFiles(
            username: "peer_verified",
            folder: "@@music\\Artist - Verified [FLAC]",
            tracks: 2,
            sampleRate: 44_100,
            bitDepth: 16,
            duration: 200,
            sizePerTrack: 25_000_000,
            freeSlots: true,
            uploadSpeed: 200_000
        )
        let unconfirmed = makeAlbumFiles(
            username: "peer_unconfirmed",
            folder: "@@music\\Artist - Unconfirmed [FLAC]",
            tracks: 2,
            sampleRate: nil,
            bitDepth: nil,
            duration: 200,
            sizePerTrack: 25_000_000,
            freeSlots: true,
            uploadSpeed: 999_000
        )

        let ranked = SoulseekSearchRanker.rank(
            unconfirmed + verified,
            query: "Artist FLAC"
        )

        #expect(ranked.primaryCards.count == 2)
        #expect(ranked.primaryCards[0].honesty == .verified)
        #expect(ranked.primaryCards[1].honesty == .unconfirmed)
        #expect(ranked.primaryCards[1].explanationLine.contains("Формат не подтверждён"))
    }

    @Test("Identical release from 5 peers collapses into 1 card preferring freeSlots over speed")
    func fivePeersCollapsePreferringFreeSlots() {
        var allFiles: [SoulseekSearchFile] = []

        // 4 busy peers with 10x higher upload speed
        for index in 1...4 {
            allFiles.append(contentsOf: makeAlbumFiles(
                username: "busy_\(index)",
                folder: "@@music\\ATL - Марабу (2015) [FLAC]",
                tracks: 3,
                sampleRate: 44_100,
                bitDepth: 16,
                duration: 200,
                sizePerTrack: 25_000_000,
                freeSlots: false,
                queueLength: 1,
                uploadSpeed: 10_000_000
            ))
        }

        // 1 free-slot peer with 10x lower upload speed
        allFiles.append(contentsOf: makeAlbumFiles(
            username: "free_peer",
            folder: "@@music\\ATL - Марабу (2015) [FLAC]",
            tracks: 3,
            sampleRate: 44_100,
            bitDepth: 16,
            duration: 200,
            sizePerTrack: 25_000_000,
            freeSlots: true,
            queueLength: 0,
            uploadSpeed: 1_000_000
        ))

        let ranked = SoulseekSearchRanker.rank(allFiles, query: "ATL Марабу FLAC")

        #expect(ranked.primaryCards.count == 1)
        let card = ranked.primaryCards[0]
        #expect(card.totalPeerCount == 5)
        #expect(card.bestPeer.album.username == "free_peer")
        #expect(card.bestPeer.album.freeSlots)
    }

    @Test("Hard filter excludes MP3, locked files, and single-track folders unless requested")
    func hardFilterExcludesMP3LockedAndSingles() {
        let mp3Album = [
            SoulseekSearchFile(
                username: "peer_mp3",
                freeSlots: true,
                uploadSpeed: 500_000,
                queueLength: 0,
                virtualPath: "@@music\\Artist - MP3 Album\\01 One.mp3",
                size: 8_000_000,
                bitrate: 320,
                duration: 200
            ),
            SoulseekSearchFile(
                username: "peer_mp3",
                freeSlots: true,
                uploadSpeed: 500_000,
                queueLength: 0,
                virtualPath: "@@music\\Artist - MP3 Album\\02 Two.mp3",
                size: 8_000_000,
                bitrate: 320,
                duration: 200
            )
        ]

        let lockedAlbum = [
            SoulseekSearchFile(
                username: "peer_locked",
                freeSlots: true,
                uploadSpeed: 500_000,
                queueLength: 0,
                virtualPath: "@@music\\Artist - Locked Album\\01 One.flac",
                size: 25_000_000,
                duration: 200,
                sampleRate: 44_100,
                bitDepth: 16,
                locked: true
            ),
            SoulseekSearchFile(
                username: "peer_locked",
                freeSlots: true,
                uploadSpeed: 500_000,
                queueLength: 0,
                virtualPath: "@@music\\Artist - Locked Album\\02 Two.flac",
                size: 25_000_000,
                duration: 200,
                sampleRate: 44_100,
                bitDepth: 16,
                locked: true
            )
        ]

        let singleTrack = [
            SoulseekSearchFile(
                username: "peer_single",
                freeSlots: true,
                uploadSpeed: 500_000,
                queueLength: 0,
                virtualPath: "@@music\\Artist - One Off\\01 Only Track.flac",
                size: 25_000_000,
                duration: 200,
                sampleRate: 44_100,
                bitDepth: 16
            )
        ]

        let all = mp3Album + lockedAlbum + singleTrack

        let defaultRanked = SoulseekSearchRanker.rank(all, query: "Artist FLAC")
        #expect(defaultRanked.isEmpty)

        let querySingleRanked = SoulseekSearchRanker.rank(all, query: "Artist single")
        #expect(querySingleRanked.primaryCards.count == 1)

        let cyrillicSingleRanked = SoulseekSearchRanker.rank(all, query: "Artist трек")
        #expect(cyrillicSingleRanked.primaryCards.count == 1)

        let explicitSingleRanked = SoulseekSearchRanker.rank(
            all,
            query: "Artist FLAC",
            includeSingles: true
        )
        #expect(explicitSingleRanked.primaryCards.count == 1)
    }

    @Test("ATL скальпель with different folder names collapses by tracklist fingerprint and picks 17.7 MB/s free-slot peer")
    func collapsesByTracklistFingerprintAndPrefersSpeedOverFolderCleanliness() {
        // 4 peers sharing the exact same 3-track release under completely different folder names,
        // with small size/duration differences (embedded cover / FLAC compression level).
        let fastPeer = [
            SoulseekSearchFile(
                username: "fast_17mb",
                freeSlots: true,
                uploadSpeed: 17_700_000, // 17.7 MB/s
                queueLength: 0,
                virtualPath: "@@slsk\\messy_unsorted_dl\\2024_ATL_Skalpel_WEB\\01 - Intro.flac",
                size: 18_420_000,
                bitrate: 960,
                duration: 153,
                sampleRate: 44_100,
                bitDepth: 16
            ),
            SoulseekSearchFile(
                username: "fast_17mb",
                freeSlots: true,
                uploadSpeed: 17_700_000,
                queueLength: 0,
                virtualPath: "@@slsk\\messy_unsorted_dl\\2024_ATL_Skalpel_WEB\\02 - Скальпель.flac",
                size: 24_110_000,
                bitrate: 980,
                duration: 196,
                sampleRate: 44_100,
                bitDepth: 16
            ),
            SoulseekSearchFile(
                username: "fast_17mb",
                freeSlots: true,
                uploadSpeed: 17_700_000,
                queueLength: 0,
                virtualPath: "@@slsk\\messy_unsorted_dl\\2024_ATL_Skalpel_WEB\\03 - Финал.flac",
                size: 21_050_000,
                bitrate: 950,
                duration: 177,
                sampleRate: 44_100,
                bitDepth: 16
            ),
            // Junk file in fast peer's folder — speed must still beat folder cleanliness inside the card
            SoulseekSearchFile(
                username: "fast_17mb",
                freeSlots: true,
                uploadSpeed: 17_700_000,
                queueLength: 0,
                virtualPath: "@@slsk\\messy_unsorted_dl\\2024_ATL_Skalpel_WEB\\readme.txt",
                size: 512
            )
        ]

        let cleanSlowPeer = [
            SoulseekSearchFile(
                username: "clean_slow",
                freeSlots: true,
                uploadSpeed: 1_200_000, // 1.2 MB/s, cleaner folder + cover.jpg
                queueLength: 0,
                virtualPath: "Music\\ATL\\Скальпель (2024)\\01 Intro.flac",
                size: 18_550_000, // +130 KB (cover art in tag)
                bitrate: 965,
                duration: 154, // +1s rounding
                sampleRate: 44_100,
                bitDepth: 16
            ),
            SoulseekSearchFile(
                username: "clean_slow",
                freeSlots: true,
                uploadSpeed: 1_200_000,
                queueLength: 0,
                virtualPath: "Music\\ATL\\Скальпель (2024)\\02 Скальпель.flac",
                size: 24_240_000,
                bitrate: 985,
                duration: 196,
                sampleRate: 44_100,
                bitDepth: 16
            ),
            SoulseekSearchFile(
                username: "clean_slow",
                freeSlots: true,
                uploadSpeed: 1_200_000,
                queueLength: 0,
                virtualPath: "Music\\ATL\\Скальпель (2024)\\03 Финал.flac",
                size: 21_180_000,
                bitrate: 955,
                duration: 176,
                sampleRate: 44_100,
                bitDepth: 16
            ),
            SoulseekSearchFile(
                username: "clean_slow",
                freeSlots: true,
                uploadSpeed: 1_200_000,
                queueLength: 0,
                virtualPath: "Music\\ATL\\Скальпель (2024)\\cover.jpg",
                size: 400_000
            )
        ]

        let thirdPeer = [
            SoulseekSearchFile(
                username: "russian_archive",
                freeSlots: true,
                uploadSpeed: 4_500_000,
                queueLength: 0,
                virtualPath: "@@lossless\\Хип-Хоп\\ATL - Скальпель [2024] [FLAC]\\01. Intro.flac",
                size: 18_390_000,
                bitrate: 958,
                duration: 153,
                sampleRate: 44_100,
                bitDepth: 16
            ),
            SoulseekSearchFile(
                username: "russian_archive",
                freeSlots: true,
                uploadSpeed: 4_500_000,
                queueLength: 0,
                virtualPath: "@@lossless\\Хип-Хоп\\ATL - Скальпель [2024] [FLAC]\\02. Скальпель.flac",
                size: 24_080_000,
                bitrate: 979,
                duration: 197,
                sampleRate: 44_100,
                bitDepth: 16
            ),
            SoulseekSearchFile(
                username: "russian_archive",
                freeSlots: true,
                uploadSpeed: 4_500_000,
                queueLength: 0,
                virtualPath: "@@lossless\\Хип-Хоп\\ATL - Скальпель [2024] [FLAC]\\03. Финал.flac",
                size: 21_010_000,
                bitrate: 948,
                duration: 177,
                sampleRate: 44_100,
                bitDepth: 16
            )
        ]

        let busySuperFastPeer = [
            SoulseekSearchFile(
                username: "busy_50mb",
                freeSlots: false,
                uploadSpeed: 50_000_000,
                queueLength: 8,
                virtualPath: "@@vault\\Skalpel_FLAC\\01_Intro.flac",
                size: 18_420_000,
                bitrate: 960,
                duration: 153,
                sampleRate: 44_100,
                bitDepth: 16
            ),
            SoulseekSearchFile(
                username: "busy_50mb",
                freeSlots: false,
                uploadSpeed: 50_000_000,
                queueLength: 8,
                virtualPath: "@@vault\\Skalpel_FLAC\\02_Skalpel.flac",
                size: 24_110_000,
                bitrate: 980,
                duration: 196,
                sampleRate: 44_100,
                bitDepth: 16
            ),
            SoulseekSearchFile(
                username: "busy_50mb",
                freeSlots: false,
                uploadSpeed: 50_000_000,
                queueLength: 8,
                virtualPath: "@@vault\\Skalpel_FLAC\\03_Final.flac",
                size: 21_050_000,
                bitrate: 950,
                duration: 177,
                sampleRate: 44_100,
                bitDepth: 16
            )
        ]

        let ranked = SoulseekSearchRanker.rank(
            cleanSlowPeer + thirdPeer + busySuperFastPeer + fastPeer,
            query: "ATL скальпель"
        )

        #expect(ranked.primaryCards.count == 1)
        let card = ranked.primaryCards[0]
        #expect(card.totalPeerCount == 4)
        #expect(card.alternativePeers.count == 3)
        #expect(card.bestPeer.album.username == "fast_17mb")
        #expect(card.bestPeer.album.uploadSpeed == 17_700_000)
        // Alternative peers ordered: russian_archive (4.5 MB/s free) -> clean_slow (1.2 MB/s free) -> busy_50mb (no free slot)
        #expect(card.alternativePeers.map(\.album.username) == ["russian_archive", "clean_slow", "busy_50mb"])
    }

    // MARK: - Helpers

    private func makeAlbumFiles(
        username: String,
        folder: String,
        tracks: Int,
        sampleRate: Int?,
        bitDepth: Int?,
        duration: Int,
        sizePerTrack: Int64,
        freeSlots: Bool,
        queueLength: Int = 0,
        uploadSpeed: Int
    ) -> [SoulseekSearchFile] {
        makeAlbumFiles(
            username: username,
            folder: folder,
            trackNumbers: Array(1...tracks),
            sampleRate: sampleRate,
            bitDepth: bitDepth,
            duration: duration,
            sizePerTrack: sizePerTrack,
            freeSlots: freeSlots,
            queueLength: queueLength,
            uploadSpeed: uploadSpeed
        )
    }

    private func makeAlbumFiles(
        username: String,
        folder: String,
        trackNumbers: [Int],
        sampleRate: Int?,
        bitDepth: Int?,
        duration: Int,
        sizePerTrack: Int64,
        freeSlots: Bool,
        queueLength: Int = 0,
        uploadSpeed: Int
    ) -> [SoulseekSearchFile] {
        trackNumbers.map { num in
            let fileName = String(format: "%02d Track %02d.flac", num, num)
            return SoulseekSearchFile(
                username: username,
                freeSlots: freeSlots,
                uploadSpeed: uploadSpeed,
                queueLength: queueLength,
                virtualPath: "\(folder)\\\(fileName)",
                size: sizePerTrack,
                duration: duration,
                sampleRate: sampleRate,
                bitDepth: bitDepth
            )
        }
    }
}

// MARK: - Suite 2: FLACTagNormalizer & SoulseekLibraryImporter Tests

@Suite("FLACTagNormalizer & SoulseekLibraryImporter Tests")
struct SoulseekLibraryImporterTests {
    @Test("Happy-path canonical import normalizes Cyrillic tags, strips spam, embeds cover, and writes canonical paths")
    func happyPathCanonicalImport() throws {
        let sandbox = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox.root) }

        let staged = sandbox.staging.appendingPathComponent("raw-marabu", isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)

        let tracks: [(number: Int, title: String, file: String)] = [
            (1, "Удобрением", "01 - Удобрением.flac"),
            (2, "Марабу", "02 - Марабу.flac"),
            (3, "Искра", "03 - Искра.flac")
        ]
        for track in tracks {
            let flacData = makeSyntheticFLAC(
                sampleRate: 44_100,
                bitDepth: 16,
                durationSeconds: 50,
                targetBitrateKbps: 1000,
                comments: [
                    "ARTIST=ATL",
                    "ALBUMARTIST=ATL",
                    "ALBUM=Марабу",
                    "TITLE=\(track.title)",
                    "TRACKNUMBER=\(track.number)",
                    "DATE=2015",
                    "GENRE=hip-hop www.piratesite.ru",
                    "COMMENT=Downloaded from www.piratesite.ru",
                    "LYRICS=Чистый текст трека"
                ]
            )
            try flacData.write(to: staged.appendingPathComponent(track.file))
        }

        let coverData = try makeValidJPEG(width: 200, height: 200)
        try coverData.write(to: staged.appendingPathComponent("cover.jpg"))

        let importer = SoulseekLibraryImporter(
            stagingRootURL: sandbox.staging,
            quarantineRootURL: sandbox.quarantine
        )
        let outcome = try importer.importStagedFolder(
            stagedURL: staged,
            libraryRootURL: sandbox.library
        )

        guard case .imported(let report) = outcome else {
            Issue.record("Expected .imported outcome, got \(outcome)")
            return
        }

        let expectedAlbumDir = sandbox.library.appendingPathComponent("ATL/Марабу (2015)", isDirectory: true)
        #expect(report.destinationPath == expectedAlbumDir.path)
        #expect(report.trackCount == 3)
        #expect(report.hasCover)
        #expect(report.summaryLine.contains("Марабу добавлен"))

        let fm = FileManager.default
        let track1URL = expectedAlbumDir.appendingPathComponent("01 Удобрением.flac")
        let track2URL = expectedAlbumDir.appendingPathComponent("02 Марабу.flac")
        let track3URL = expectedAlbumDir.appendingPathComponent("03 Искра.flac")
        let coverURL = expectedAlbumDir.appendingPathComponent("cover.jpg")

        #expect(fm.fileExists(atPath: track1URL.path))
        #expect(fm.fileExists(atPath: track2URL.path))
        #expect(fm.fileExists(atPath: track3URL.path))
        #expect(fm.fileExists(atPath: coverURL.path))

        let parsed = try #require(FLACMetadataParser.parse(url: track1URL))
        #expect(parsed.artist == "ATL")
        #expect(parsed.albumArtist == "ATL")
        #expect(parsed.album == "Марабу")
        #expect(parsed.title == "Удобрением")
        #expect(parsed.year == 2015)
        #expect(parsed.trackNumber == 1)
        #expect(parsed.hasPicture)
        #expect(parsed.genre == "Hip-Hop")
        #expect(FLACTagNormalizer.isSpamComment("www.piratesite.ru"))
        #expect(!FLACTagNormalizer.isSpamComment("Чистый текст трека"))
        #expect(FLACTagNormalizer.normalizeGenre("hip-hop www.piratesite.ru") == "Hip-Hop")
    }

    @Test("Vinyl edition imports into separate [Vinyl] folder leaving Studio folder untouched")
    func vinylEditionUsesSeparateFolder() throws {
        let sandbox = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox.root) }

        let importer = SoulseekLibraryImporter(
            stagingRootURL: sandbox.staging,
            quarantineRootURL: sandbox.quarantine
        )

        // First import Studio edition
        let studioStaged = sandbox.staging.appendingPathComponent("studio-marabu", isDirectory: true)
        try writeSimpleAlbum(to: studioStaged, artist: "ATL", album: "Марабу", year: 2015, titles: ["Удобрением", "Марабу"])
        let studioOutcome = try importer.importStagedFolder(
            stagedURL: studioStaged,
            libraryRootURL: sandbox.library,
            editionHint: .studio
        )
        guard case .imported(let studioReport) = studioOutcome else {
            Issue.record("Expected studio .imported outcome, got \(studioOutcome)")
            return
        }

        let studioDir = URL(fileURLWithPath: studioReport.destinationPath, isDirectory: true)
        let originalTrack1Bytes = try Data(contentsOf: studioDir.appendingPathComponent("01 Удобрением.flac"))

        // Second import Vinyl edition (distinct audio master)
        let vinylStaged = sandbox.staging.appendingPathComponent("vinyl-marabu", isDirectory: true)
        try writeSimpleAlbum(
            to: vinylStaged,
            artist: "ATL",
            album: "Марабу",
            year: 2015,
            titles: ["Удобрением", "Марабу"],
            payloadByte: 0xBB
        )
        let vinylOutcome = try importer.importStagedFolder(
            stagedURL: vinylStaged,
            libraryRootURL: sandbox.library,
            editionHint: .vinyl
        )
        guard case .imported(let vinylReport) = vinylOutcome else {
            Issue.record("Expected vinyl .imported outcome, got \(vinylOutcome)")
            return
        }

        let expectedVinylDir = sandbox.library.appendingPathComponent("ATL/Марабу (2015) [Vinyl]", isDirectory: true)
        #expect(vinylReport.destinationPath == expectedVinylDir.path)
        #expect(FileManager.default.fileExists(atPath: studioDir.path))
        #expect(FileManager.default.fileExists(atPath: expectedVinylDir.path))
        #expect(try Data(contentsOf: studioDir.appendingPathComponent("01 Удобрением.flac")) == originalTrack1Bytes)
    }

    @Test("Multi-disc album creates CD1 and CD2 subdirectories")
    func multiDiscLayoutCreatesCDSubfolders() throws {
        let sandbox = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox.root) }

        let staged = sandbox.staging.appendingPathComponent("multidisc", isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)

        let entries: [(disc: Int, track: Int, title: String)] = [
            (1, 1, "Intro"),
            (2, 1, "Outro")
        ]
        for entry in entries {
            let flacData = makeSyntheticFLAC(
                sampleRate: 44_100,
                bitDepth: 16,
                durationSeconds: 10,
                targetBitrateKbps: 1000,
                comments: [
                    "ARTIST=Artist",
                    "ALBUMARTIST=Artist",
                    "ALBUM=Double Album",
                    "TITLE=\(entry.title)",
                    "DISCNUMBER=\(entry.disc)",
                    "TRACKNUMBER=\(entry.track)",
                    "DATE=2020"
                ]
            )
            try flacData.write(to: staged.appendingPathComponent("\(entry.disc)-0\(entry.track) \(entry.title).flac"))
        }

        let importer = SoulseekLibraryImporter(
            stagingRootURL: sandbox.staging,
            quarantineRootURL: sandbox.quarantine
        )
        let outcome = try importer.importStagedFolder(
            stagedURL: staged,
            libraryRootURL: sandbox.library
        )

        guard case .imported(let report) = outcome else {
            Issue.record("Expected .imported outcome, got \(outcome)")
            return
        }

        let albumDir = URL(fileURLWithPath: report.destinationPath, isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: albumDir.appendingPathComponent("CD1/01 Intro.flac").path))
        #expect(FileManager.default.fileExists(atPath: albumDir.appendingPathComponent("CD2/01 Outro.flac").path))
    }

    @Test("Album without cover imports cleanly with Без обложки in summaryLine")
    func missingCoverImportsCleanly() throws {
        let sandbox = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox.root) }

        let staged = sandbox.staging.appendingPathComponent("no-cover", isDirectory: true)
        try writeSimpleAlbum(to: staged, artist: "ATL", album: "Без обложки", year: 2016, titles: ["Один", "Два"])

        let importer = SoulseekLibraryImporter(
            stagingRootURL: sandbox.staging,
            quarantineRootURL: sandbox.quarantine
        )
        let outcome = try importer.importStagedFolder(
            stagedURL: staged,
            libraryRootURL: sandbox.library
        )

        guard case .imported(let report) = outcome else {
            Issue.record("Expected .imported outcome, got \(outcome)")
            return
        }

        #expect(report.hasCover == false)
        #expect(report.summaryLine.contains("Без обложки"))
    }

    @Test("Incomplete album missing track 02 is quarantined and persisted")
    func incompleteAlbumQuarantined() throws {
        let sandbox = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox.root) }

        let staged = sandbox.staging.appendingPathComponent("incomplete-album", isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)

        for (num, title) in [(1, "Первый"), (3, "Третий")] {
            let flacData = makeSyntheticFLAC(
                sampleRate: 44_100,
                bitDepth: 16,
                durationSeconds: 10,
                targetBitrateKbps: 1000,
                comments: [
                    "ARTIST=ATL",
                    "ALBUMARTIST=ATL",
                    "ALBUM=Марабу",
                    "TITLE=\(title)",
                    "TRACKNUMBER=\(num)",
                    "DATE=2015"
                ]
            )
            try flacData.write(to: staged.appendingPathComponent(String(format: "%02d %@.flac", num, title)))
        }

        let importer = SoulseekLibraryImporter(
            stagingRootURL: sandbox.staging,
            quarantineRootURL: sandbox.quarantine
        )
        let outcome = try importer.importStagedFolder(
            stagedURL: staged,
            libraryRootURL: sandbox.library
        )

        guard case .quarantined(let item) = outcome else {
            Issue.record("Expected .quarantined outcome, got \(outcome)")
            return
        }

        #expect(item.reason.contains("02"))
        let libraryContents = try FileManager.default.contentsOfDirectory(atPath: sandbox.library.path)
        #expect(libraryContents.isEmpty)

        let persisted = importer.loadQuarantineItems()
        #expect(persisted.count == 1)
        #expect(persisted[0].id == item.id)
    }

    @Test("Corrupt FLAC file is quarantined and leaves library untouched")
    func corruptFLACQuarantined() throws {
        let sandbox = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox.root) }

        let staged = sandbox.staging.appendingPathComponent("corrupt-album", isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        try Data("NOT_A_VALID_FLAC_FILE".utf8).write(to: staged.appendingPathComponent("01 Broken.flac"))

        let importer = SoulseekLibraryImporter(
            stagingRootURL: sandbox.staging,
            quarantineRootURL: sandbox.quarantine
        )
        let outcome = try importer.importStagedFolder(
            stagedURL: staged,
            libraryRootURL: sandbox.library
        )

        guard case .quarantined = outcome else {
            Issue.record("Expected .quarantined outcome, got \(outcome)")
            return
        }

        let libraryContents = try FileManager.default.contentsOfDirectory(atPath: sandbox.library.path)
        #expect(libraryContents.isEmpty)
        #expect(importer.loadQuarantineItems().count == 1)
    }

    @Test("Duplicate conflict detection and keepExisting, replaceExisting, keepBothEditions resolutions")
    func duplicateConflictAndAllResolutions() throws {
        let sandbox = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox.root) }

        let importer = SoulseekLibraryImporter(
            stagingRootURL: sandbox.staging,
            quarantineRootURL: sandbox.quarantine
        )

        // Initial import
        let firstStaged = sandbox.staging.appendingPathComponent("dup-first", isDirectory: true)
        try writeSimpleAlbum(to: firstStaged, artist: "ATL", album: "Марабу", year: 2015, titles: ["Удобрением", "Марабу"])
        let firstOutcome = try importer.importStagedFolder(
            stagedURL: firstStaged,
            libraryRootURL: sandbox.library
        )
        guard case .imported(let firstReport) = firstOutcome else {
            Issue.record("Expected initial .imported outcome, got \(firstOutcome)")
            return
        }

        let existingDir = URL(fileURLWithPath: firstReport.destinationPath, isDirectory: true)
        let originalTrack1Bytes = try Data(contentsOf: existingDir.appendingPathComponent("01 Удобрением.flac"))

        // Copy exact normalized files into staging so hashes match identically
        let exactDupStaged = sandbox.staging.appendingPathComponent("dup-exact", isDirectory: true)
        try FileManager.default.copyItem(at: existingDir, to: exactDupStaged)

        let conflictOutcome = try importer.importStagedFolder(
            stagedURL: exactDupStaged,
            libraryRootURL: sandbox.library
        )
        guard case .duplicateConflict(let conflict) = conflictOutcome else {
            Issue.record("Expected .duplicateConflict outcome, got \(conflictOutcome)")
            return
        }

        #expect(conflict.isIdenticalByHash)
        #expect(conflict.existingFolderPath == existingDir.path)
        #expect(try Data(contentsOf: existingDir.appendingPathComponent("01 Удобрением.flac")) == originalTrack1Bytes)

        // Resolution 1: keepExisting preserves original and cleans staged copy
        let keepOutcome = try importer.importStagedFolder(
            stagedURL: exactDupStaged,
            libraryRootURL: sandbox.library,
            duplicateResolution: .keepExisting
        )
        guard case .imported = keepOutcome else {
            Issue.record("Expected .imported for keepExisting, got \(keepOutcome)")
            return
        }
        #expect(!FileManager.default.fileExists(atPath: exactDupStaged.path))
        #expect(try Data(contentsOf: existingDir.appendingPathComponent("01 Удобрением.flac")) == originalTrack1Bytes)

        // Resolution 2: replaceExisting replaces existing folder cleanly
        let replaceStaged = sandbox.staging.appendingPathComponent("dup-replace", isDirectory: true)
        try writeSimpleAlbum(
            to: replaceStaged,
            artist: "ATL",
            album: "Марабу",
            year: 2015,
            titles: ["Удобрением", "Марабу"],
            sampleRate: 48_000,
            bitDepth: 24
        )
        let replaceOutcome = try importer.importStagedFolder(
            stagedURL: replaceStaged,
            libraryRootURL: sandbox.library,
            duplicateResolution: .replaceExisting
        )
        guard case .imported(let replaceReport) = replaceOutcome else {
            Issue.record("Expected .imported for replaceExisting, got \(replaceOutcome)")
            return
        }
        #expect(replaceReport.destinationPath == existingDir.path)
        let replacedMeta = try #require(FLACMetadataParser.parse(url: existingDir.appendingPathComponent("01 Удобрением.flac")))
        #expect(replacedMeta.sampleRate == 48_000)

        // Resolution 3: keepBothEditions creates a distinct second folder without deleting the original
        let bothStaged = sandbox.staging.appendingPathComponent("dup-both", isDirectory: true)
        try writeSimpleAlbum(
            to: bothStaged,
            artist: "ATL",
            album: "Марабу",
            year: 2015,
            titles: ["Удобрением", "Марабу"],
            sampleRate: 44_100,
            bitDepth: 16
        )
        let bothOutcome = try importer.importStagedFolder(
            stagedURL: bothStaged,
            libraryRootURL: sandbox.library,
            duplicateResolution: .keepBothEditions
        )
        guard case .imported(let bothReport) = bothOutcome else {
            Issue.record("Expected .imported for keepBothEditions, got \(bothOutcome)")
            return
        }
        #expect(bothReport.destinationPath != existingDir.path)
        #expect(FileManager.default.fileExists(atPath: existingDir.path))
        #expect(FileManager.default.fileExists(atPath: bothReport.destinationPath))
    }

    // MARK: - Helpers

    private struct Sandbox {
        let root: URL
        let staging: URL
        let quarantine: URL
        let library: URL
    }

    private func makeSandbox() throws -> Sandbox {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-slsk-import-test-\(UUID().uuidString)", isDirectory: true)
        let staging = root.appendingPathComponent("staging", isDirectory: true)
        let quarantine = root.appendingPathComponent("quarantine", isDirectory: true)
        let library = root.appendingPathComponent("library", isDirectory: true)
        for dir in [staging, quarantine, library] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return Sandbox(root: root, staging: staging, quarantine: quarantine, library: library)
    }

    private func writeSimpleAlbum(
        to folder: URL,
        artist: String,
        album: String,
        year: Int,
        titles: [String],
        sampleRate: Int = 44_100,
        bitDepth: Int = 16,
        payloadByte: UInt8 = 0xAA
    ) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, title) in titles.enumerated() {
            let trackNumber = index + 1
            let data = makeSyntheticFLAC(
                sampleRate: sampleRate,
                bitDepth: bitDepth,
                durationSeconds: 10,
                targetBitrateKbps: 1000,
                comments: [
                    "ARTIST=\(artist)",
                    "ALBUMARTIST=\(artist)",
                    "ALBUM=\(album)",
                    "TITLE=\(title)",
                    "TRACKNUMBER=\(trackNumber)",
                    "DATE=\(year)"
                ],
                payloadByte: payloadByte
            )
            try data.write(to: folder.appendingPathComponent(String(format: "%02d %@.flac", trackNumber, title)))
        }
    }

    private func makeSyntheticFLAC(
        sampleRate: Int,
        channels: Int = 2,
        bitDepth: Int,
        durationSeconds: Int,
        targetBitrateKbps: Int,
        comments: [String],
        payloadByte: UInt8 = 0xAA
    ) -> Data {
        var buffer = Data("fLaC".utf8)

        let totalSamples = UInt64(sampleRate) * UInt64(max(1, durationSeconds))
        var streamInfo = Data(count: 34)
        let packed: UInt64 = (UInt64(sampleRate) << 44)
            | (UInt64(max(0, channels - 1)) << 41)
            | (UInt64(max(0, bitDepth - 1)) << 36)
            | totalSamples
        for i in 0..<8 {
            streamInfo[10 + i] = UInt8((packed >> (56 - i * 8)) & 0xFF)
        }
        appendBlockHeader(type: 0, isLast: false, length: 34, to: &buffer)
        buffer.append(streamInfo)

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

        let desiredTotalBytes = max(buffer.count, (durationSeconds * targetBitrateKbps * 1000) / 8)
        let audioPayloadSize = desiredTotalBytes - buffer.count
        if audioPayloadSize > 0 {
            buffer.append(Data(repeating: payloadByte, count: audioPayloadSize))
        }

        return buffer
    }

    private func makeValidJPEG(width: Int, height: Int) throws -> Data {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "HushTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()

        guard let jpegData = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else {
            throw NSError(domain: "HushTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode JPEG"])
        }
        return jpegData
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
}
