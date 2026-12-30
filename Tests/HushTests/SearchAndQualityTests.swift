import Foundation
import Testing
@testable import Hush

@Suite("Instant Search (<16ms), FSEvents, Fake-Lossless DSP & Soulseek Filters")
struct SearchAndQualityTests {

    // MARK: - 1. 10,500-Track Instant Search (`< 16 ms`) & Artist Aggregation

    @Test("LibrarySearchIndex searches 10,500 tracks across English, Cyrillic (ё/е), and 24/96 format tokens in < 16 ms")
    func instantSearchUnder16MillisecondsOn10kTracks() {
        var albums: [Album] = []
        albums.reserveCapacity(1_050)

        let artistsPool = [
            "Floating Points", "Кино", "Ёлка", "Burial", "Aphex Twin",
            "Boards of Canada", "Autechre", "Bicep", "Four Tet", "Дельфин"
        ]
        let genresPool = ["Electronic, IDM", "Post-Punk", "Ambient", "Techno", "Trip-Hop"]

        for albumIdx in 0..<1_050 {
            let artist = artistsPool[albumIdx % artistsPool.count]
            let isSpecialCrush = (albumIdx == 420)
            let isSpecialKino = (albumIdx == 777)
            let isSpecialYolka = (albumIdx == 888)

            let albumTitle: String
            let albumArtist: String
            let sampleRate: Int
            let bitDepth: Int

            if isSpecialCrush {
                albumArtist = "Floating Points"
                albumTitle = "Crush"
                sampleRate = 96_000
                bitDepth = 24
            } else if isSpecialKino {
                albumArtist = "Кино"
                albumTitle = "Группа крови"
                sampleRate = 44_100
                bitDepth = 16
            } else if isSpecialYolka {
                albumArtist = "Ёлка"
                albumTitle = "Город обмана"
                sampleRate = 48_000
                bitDepth = 24
            } else {
                albumArtist = "\(artist) #\(albumIdx / 10)"
                albumTitle = "Catalog Pressing Vol \(albumIdx)"
                sampleRate = (albumIdx % 25 == 0) ? 96_000 : 44_100
                bitDepth = (albumIdx % 25 == 0) ? 24 : 16
            }

            var tracks: [Track] = []
            tracks.reserveCapacity(10)
            let albID = "alb_\(albumIdx)"

            for t in 1...10 {
                let trackTitle: String
                if isSpecialCrush && t == 3 {
                    trackTitle = "LesAlpx"
                } else if isSpecialKino && t == 1 {
                    trackTitle = "Группа крови"
                } else if isSpecialYolka && t == 2 {
                    trackTitle = "Прованс на ёлке"
                } else {
                    trackTitle = "Movement \(t) (\(albumIdx))"
                }

                tracks.append(
                    Track(
                        id: "trk_\(albumIdx)_\(t)",
                        url: URL(fileURLWithPath: "/tmp/lib/\(albID)/\(t).flac"),
                        title: trackTitle,
                        artist: albumArtist,
                        albumArtist: albumArtist,
                        albumTitle: albumTitle,
                        albumID: albID,
                        trackNumber: t,
                        discNumber: 1,
                        year: 1988 + (albumIdx % 38),
                        genre: genresPool[albumIdx % genresPool.count],
                        duration: 215,
                        fileSize: 32_000_000,
                        format: AudioFormatInfo(codec: "FLAC", sampleRate: sampleRate, bitDepth: bitDepth, channels: 2),
                        artworkKey: "art_\(albumIdx)"
                    )
                )
            }

            albums.append(
                Album(
                    id: albID,
                    title: albumTitle,
                    artist: albumArtist,
                    year: 1988 + (albumIdx % 38),
                    genre: genresPool[albumIdx % genresPool.count],
                    folderURL: URL(fileURLWithPath: "/tmp/lib/\(albID)"),
                    artworkKey: "art_\(albumIdx)",
                    tracks: tracks
                )
            )
        }

        let index = LibrarySearchIndex(albums: albums)
        #expect(index.allTracks.count == 10_500)
        #expect(!index.artists.isEmpty)

        // Warm-up & verify multi-token English prefix search ("floa lesa") < 16 ms
        let clock = ContinuousClock()

        let t0 = clock.now
        let crushHits = index.search("floa lesa")
        let elapsedCrush = clock.now - t0
        #expect(elapsedCrush < .milliseconds(16))
        #expect(crushHits.tracks.first?.title == "LesAlpx")
        #expect(crushHits.albums.first?.title == "Crush")

        // Cyrillic + `ё -> е` normalization ("елка прованс") < 16 ms
        let t1 = clock.now
        let yolkaHits = index.search("елка прованс")
        let elapsedYolka = clock.now - t1
        #expect(elapsedYolka < .milliseconds(16))
        #expect(yolkaHits.tracks.first?.title == "Прованс на ёлке")
        #expect(yolkaHits.artists.contains(where: { $0.name == "Ёлка" }))

        // Format token search ("floating 24/96") < 16 ms
        let t2 = clock.now
        let formatHits = index.search("floating 24/96")
        let elapsedFormat = clock.now - t2
        #expect(elapsedFormat < .milliseconds(16))
        #expect(formatHits.albums.contains(where: { $0.title == "Crush" }))
    }

    // MARK: - 2. Incremental FSEvents Folder Watcher & Incremental Scanner

    @Test("LibraryStore incremental FSEvents watcher detects newly added and removed FLAC folders automatically")
    @MainActor
    func fsEventsIncrementalWatcherUpdatesLibraryStore() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-fsevents-\(UUID().uuidString)", isDirectory: true)
        let musicRoot = sandbox.appendingPathComponent("Music", isDirectory: true)
        let album1Dir = musicRoot.appendingPathComponent("Burial/Untrue", isDirectory: true)
        let indexURL = sandbox.appendingPathComponent("library-index.json")

        try FileManager.default.createDirectory(at: album1Dir, withIntermediateDirectories: true)
        let suiteName = "hush.fsevents.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))

        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: sandbox)
        }

        try makeMinimalFLAC(title: "Archangel", artist: "Burial", album: "Untrue", trackNumber: 1)
            .write(to: album1Dir.appendingPathComponent("01 Archangel.flac"))

        let store = LibraryStore(
            bookmarkStore: BookmarkStore(userDefaults: defaults),
            cacheStore: LibraryCacheStore(indexURL: indexURL),
            watcherDebounceInterval: 0.08
        )
        defer { store.stopWatchingFolder() }

        await store.loadFolder(musicRoot)
        #expect(store.albums.count == 1)
        #expect(store.artists.count == 1)

        // Add a 2nd album on disk WITHOUT calling `store.rescan()` — FSEvents must trigger incremental scan.
        let album2Dir = musicRoot.appendingPathComponent("Four Tet/There Is Love in You", isDirectory: true)
        try FileManager.default.createDirectory(at: album2Dir, withIntermediateDirectories: true)
        try makeMinimalFLAC(title: "Angel Echoes", artist: "Four Tet", album: "There Is Love in You", trackNumber: 1)
            .write(to: album2Dir.appendingPathComponent("01 Angel Echoes.flac"))

        // Poll up to 2.5s for macOS FSEvents delivery + incremental scan completion.
        var detectedAddition = false
        for _ in 0..<50 {
            if store.albums.count == 2 {
                detectedAddition = true
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(detectedAddition)
        #expect(store.search("Angel Echoes").tracks.count == 1)

        // Remove the 2nd album on disk and verify incremental deletion.
        try FileManager.default.removeItem(at: musicRoot.appendingPathComponent("Four Tet", isDirectory: true))
        var detectedRemoval = false
        for _ in 0..<50 {
            if store.albums.count == 1 {
                detectedRemoval = true
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(detectedRemoval)
    }

    // MARK: - 3. Offline Fake-Lossless DSP Inspector (Authentic vs 16kHz Transcode vs 96kHz Upsample vs 16-in-24 Padded)

    @Test("AudioQualityInspector distinguishes authentic lossless, 16 kHz MP3 transcodes, 96 kHz fake upsamples, and zero-padded 16-in-24 files")
    func fakeLosslessDSPDetectionAccuracy() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-quality-dsp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // A. Genuine 44.1 kHz / 16-bit lossless broadband signal up to 21.2 kHz
        let genuine44URL = dir.appendingPathComponent("genuine_44_16.wav")
        try writeSyntheticMultiToneWAV(
            to: genuine44URL,
            sampleRate: 44_100,
            bitDepth: 16,
            zeroPadLow8Bits: false,
            maxToneHz: 21_200
        )
        let genuine44Report = AudioQualityInspector.inspectFile(at: genuine44URL)
        #expect(genuine44Report.verdict == .authenticLossless)
        #expect((genuine44Report.dynamicRangeDR ?? 0) >= 6)
        #expect((genuine44Report.estimatedBandwidthHz ?? 0) >= 20_000)

        // B. Fake lossless transcode: 44.1 kHz / 16-bit WAV brickwalled at 15.8 kHz (MP3 128 signature)
        let transcodeURL = dir.appendingPathComponent("fake_mp3_128_transcode.wav")
        try writeSyntheticMultiToneWAV(
            to: transcodeURL,
            sampleRate: 44_100,
            bitDepth: 16,
            zeroPadLow8Bits: false,
            maxToneHz: 15_600
        )
        let transcodeReport = AudioQualityInspector.inspectFile(at: transcodeURL)
        if case .suspectedTranscode(let cutoffKHz) = transcodeReport.verdict {
            #expect(cutoffKHz >= 15.0 && cutoffKHz <= 17.5)
        } else {
            Issue.record("Expected .suspectedTranscode, got \(transcodeReport.verdict)")
        }

        // C. Fake Hi-Res upsample: 96 kHz / 24-bit WAV brickwalled at 21.5 kHz (44.1 kHz source upsampled to 96 kHz)
        let upsample96URL = dir.appendingPathComponent("fake_96_upsample.wav")
        try writeSyntheticMultiToneWAV(
            to: upsample96URL,
            sampleRate: 96_000,
            bitDepth: 24,
            zeroPadLow8Bits: false,
            maxToneHz: 21_400
        )
        let upsampleReport = AudioQualityInspector.inspectFile(at: upsample96URL)
        if case .suspectedUpsample(let cutoffKHz, let claimedKHz) = upsampleReport.verdict {
            #expect(claimedKHz == 96.0)
            #expect(cutoffKHz >= 20.5 && cutoffKHz <= 24.8)
        } else {
            Issue.record("Expected .suspectedUpsample, got \(upsampleReport.verdict)")
        }

        // D. Genuine 96 kHz / 24-bit Hi-Res extending to 40 kHz with true 24-bit LSBs
        let genuine96URL = dir.appendingPathComponent("genuine_96_24.wav")
        try writeSyntheticMultiToneWAV(
            to: genuine96URL,
            sampleRate: 96_000,
            bitDepth: 24,
            zeroPadLow8Bits: false,
            maxToneHz: 40_000
        )
        let genuine96Report = AudioQualityInspector.inspectFile(at: genuine96URL)
        #expect(genuine96Report.verdict == .authenticLossless)
        #expect(genuine96Report.effectiveBitDepth == 24)

        // E. Zero-padded 16-bit audio stored in a 24-bit / 44.1 kHz WAV container
        let padded24URL = dir.appendingPathComponent("padded_16_in_24.wav")
        try writeSyntheticMultiToneWAV(
            to: padded24URL,
            sampleRate: 44_100,
            bitDepth: 24,
            zeroPadLow8Bits: true,
            maxToneHz: 21_200
        )
        let paddedReport = AudioQualityInspector.inspectFile(at: padded24URL)
        #expect(paddedReport.verdict == .paddedBitDepth(effectiveBits: 16, claimedBits: 24))
        #expect(paddedReport.effectiveBitDepth == 16)
    }

    // MARK: - 4. Soulseek Upgraded Heuristics, Sample-Rate/Clean/Slot Filters & Sorting

    @Test("SoulseekSearchRanker filters by sample rate, free slot, verified clean, edition, singles, and sorts accurately")
    func soulseekFiltersAndSorting() {
        let cdFree = makeSlskAlbum(
            user: "peer_cd_free",
            folder: "@@music\\Floating Points - Crush (2019) [Remastered] [FLAC]",
            tracks: 4,
            rate: 44_100,
            depth: 16,
            sizePerTrack: 24_000_000,
            freeSlots: true,
            speed: 1_200_000
        )
        let studio24BusyFast = makeSlskAlbum(
            user: "peer_2448_busy",
            folder: "@@music\\Floating Points - Crush (2019) [24-48] [WEB]",
            tracks: 4,
            rate: 48_000,
            depth: 24,
            sizePerTrack: 38_000_000,
            freeSlots: false,
            queue: 12,
            speed: 15_000_000
        )
        let hiRes96Free = makeSlskAlbum(
            user: "peer_96_free",
            folder: "@@music\\Floating Points - Crush (2019) [24-96]",
            tracks: 4,
            rate: 96_000,
            depth: 24,
            sizePerTrack: 72_000_000,
            freeSlots: true,
            speed: 4_500_000
        )
        let vinylNeedleDrop = makeSlskAlbum(
            user: "peer_vinyl",
            folder: "@@music\\Floating Points - Crush (2019) [Needledrop 24-96]",
            tracks: 4,
            rate: 96_000,
            depth: 24,
            sizePerTrack: 70_000_000,
            freeSlots: true,
            speed: 3_000_000
        )
        let suspicious24BitLowBitrate = makeSlskAlbum(
            user: "peer_fake24",
            folder: "@@music\\Floating Points - Crush [Fake 24bit]",
            tracks: 4,
            rate: 48_000,
            depth: 24,
            sizePerTrack: 10_000_000, // 400 kbps < 480 kbps threshold for 24-bit!
            freeSlots: true,
            speed: 9_000_000
        )
        let singleTrack = makeSlskAlbum(
            user: "peer_single",
            folder: "@@music\\Floating Points - LesAlpx Single",
            tracks: 1,
            rate: 44_100,
            depth: 16,
            sizePerTrack: 26_000_000,
            freeSlots: true,
            speed: 2_000_000
        )

        let allFiles = cdFree + studio24BusyFast + hiRes96Free + vinylNeedleDrop + suspicious24BitLowBitrate + singleTrack

        // 1. Needledrop detected as Vinyl, Remastered tag detected, fake 24-bit marked suspicious
        let defaultRanked = SoulseekSearchRanker.rank(allFiles, query: "Floating Points Crush")
        #expect(defaultRanked.secondaryCards.count == 1)
        #expect(defaultRanked.secondaryCards[0].edition == .vinyl)
        #expect(defaultRanked.primaryCards.contains(where: { $0.releaseTag == "REMASTER" }))
        let fake24Card = defaultRanked.primaryCards.first(where: { $0.displayTitle.contains("Fake 24bit") })
        if case .suspicious = fake24Card?.honesty {
            // expected
        } else {
            Issue.record("Expected 400 kbps 24-bit FLAC to be flagged suspicious")
        }

        // 2. Sample rate filter: exact 96 kHz
        let only96 = SoulseekSearchRanker.rank(
            allFiles,
            query: "Floating Points Crush",
            filterOptions: SoulseekReleaseFilterOptions(sampleRateFilter: .rate96)
        )
        #expect(only96.allCards.count == 2) // studio 96 + vinyl 96
        #expect(only96.allCards.allSatisfy { $0.bestPeer.album.maxSampleRate == 96_000 })

        // 3. Free Slot + Verified Clean + Studio Only filter
        let cleanFreeStudio = SoulseekSearchRanker.rank(
            allFiles,
            query: "Floating Points Crush",
            filterOptions: SoulseekReleaseFilterOptions(
                editionFilter: .studioOnly,
                freeSlotOnly: true,
                verifiedCleanOnly: true
            )
        )
        #expect(cleanFreeStudio.secondaryCards.isEmpty)
        #expect(cleanFreeStudio.primaryCards.count == 2) // cdFree + hiRes96Free (busy 24/48 and suspicious 24-bit excluded!)
        #expect(cleanFreeStudio.primaryCards.allSatisfy { $0.bestPeer.album.freeSlots && $0.honesty == .verified })

        // 4. Include Singles toggle
        let withSingles = SoulseekSearchRanker.rank(
            allFiles,
            query: "Floating Points Crush",
            filterOptions: SoulseekReleaseFilterOptions(sampleRateFilter: .cd16_44, includeSingles: true)
        )
        #expect(withSingles.primaryCards.count == 2) // cdFree + singleTrack

        // 5. Sort Orders: Peer Speed, Sample Rate Desc, Size Compact, Size Largest
        let bySpeed = SoulseekSearchRanker.rank(
            allFiles,
            query: "Floating Points Crush",
            sortOrder: .peerSpeed
        )
        #expect(bySpeed.primaryCards.first?.bestPeer.album.username == "peer_2448_busy")

        let byRate = SoulseekSearchRanker.rank(
            allFiles,
            query: "Floating Points Crush",
            filterOptions: SoulseekReleaseFilterOptions(verifiedCleanOnly: true),
            sortOrder: .sampleRateDesc
        )
        #expect(byRate.primaryCards.first?.bestPeer.album.maxSampleRate == 96_000)

        let byCompact = SoulseekSearchRanker.rank(
            allFiles,
            query: "Floating Points Crush",
            filterOptions: SoulseekReleaseFilterOptions(verifiedCleanOnly: true),
            sortOrder: .sizeCompact
        )
        #expect(byCompact.primaryCards.first?.bestPeer.album.username == "peer_cd_free")
    }

    // MARK: - Helpers

    private func makeSlskAlbum(
        user: String,
        folder: String,
        tracks: Int,
        rate: Int,
        depth: Int,
        sizePerTrack: Int64,
        freeSlots: Bool,
        queue: Int = 0,
        speed: Int
    ) -> [SoulseekSearchFile] {
        (1...tracks).map { idx in
            SoulseekSearchFile(
                username: user,
                freeSlots: freeSlots,
                uploadSpeed: speed,
                queueLength: queue,
                virtualPath: "\(folder)\\\(String(format: "%02d", idx)) Track \(idx).flac",
                size: sizePerTrack,
                duration: 200,
                sampleRate: rate,
                bitDepth: depth
            )
        }
    }

    private func makeMinimalFLAC(title: String, artist: String, album: String, trackNumber: Int) -> Data {
        var buffer = Data("fLaC".utf8)
        var streamInfo = Data(count: 34)
        let packed: UInt64 = (UInt64(44_100) << 44)
            | (UInt64(1) << 41)
            | (UInt64(15) << 36)
            | UInt64(44_100 * 10)
        for i in 0..<8 {
            streamInfo[10 + i] = UInt8((packed >> (56 - i * 8)) & 0xFF)
        }
        buffer.append(0x00)
        buffer.append(contentsOf: [0x00, 0x00, 34])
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
        appendLE32(UInt32(vendor.count), to: &vorbis)
        vorbis.append(vendor)
        appendLE32(UInt32(comments.count), to: &vorbis)
        for c in comments {
            let b = Data(c.utf8)
            appendLE32(UInt32(b.count), to: &vorbis)
            vorbis.append(b)
        }
        buffer.append(0x84)
        buffer.append(UInt8((vorbis.count >> 16) & 0xFF))
        buffer.append(UInt8((vorbis.count >> 8) & 0xFF))
        buffer.append(UInt8(vorbis.count & 0xFF))
        buffer.append(vorbis)
        return buffer
    }

    private func appendLE32(_ val: UInt32, to data: inout Data) {
        data.append(UInt8(val & 0xFF))
        data.append(UInt8((val >> 8) & 0xFF))
        data.append(UInt8((val >> 16) & 0xFF))
        data.append(UInt8((val >> 24) & 0xFF))
    }

    /// Writes a valid uncompressed 16-bit or 24-bit PCM stereo `.wav` containing dense harmonic tones
    /// from `250 Hz` up to `maxToneHz` with dynamic envelope modulation for realistic `DR` & FFT spectrum.
    private func writeSyntheticMultiToneWAV(
        to url: URL,
        sampleRate: Int,
        bitDepth: Int,
        zeroPadLow8Bits: Bool,
        maxToneHz: Double
    ) throws {
        let channels = 2
        let totalFrames = sampleRate // 1.0 second (plenty of 4096-pt FFT frames at 44.1 / 96 kHz)
        let bytesPerSample = bitDepth / 8
        let blockAlign = channels * bytesPerSample
        let dataByteCount = totalFrames * blockAlign

        // Build dense comb of frequencies from 300 Hz up to maxToneHz every 450 Hz.
        var freqs: [Double] = []
        var f = 300.0
        while f <= min(maxToneHz, Double(sampleRate) * 0.485) {
            freqs.append(f)
            f += 450.0
        }

        // Pre-scan peak amplitude or scale safely by 1 / sqrt(N) * 0.22 so the signal NEVER clips (zero harmonic splatter above maxToneHz!).
        let safeGain = 0.22 / sqrt(Double(max(1, freqs.count)))

        var pcmBytes = Data(capacity: dataByteCount)
        let srDouble = Double(sampleRate)

        for frame in 0..<totalFrames {
            let t = Double(frame) / srDouble
            // Dynamic envelope (0.35 ... 0.90) so crest DR is realistic (~10 dB) while strictly < 1.0 peak.
            let env = 0.35 + 0.55 * (0.5 + 0.5 * sin(2.0 * .pi * 3.0 * t))
            var sum = 0.0
            for (k, freq) in freqs.enumerated() {
                let phase = Double((k * 137) % 360) * (.pi / 180.0)
                let weight = 1.0 / pow(1.0 + freq / 12_000.0, 0.25)
                sum += weight * sin(2.0 * .pi * freq * t + phase)
            }
            let normalized = max(-0.98, min(0.98, sum * safeGain * env))

            for ch in 0..<channels {
                let sampleVal = ch == 0 ? normalized : normalized * 0.985
                if bitDepth == 16 {
                    let s16 = Int16(max(-32_767.0, min(32_767.0, (sampleVal * 32_767.0).rounded())))
                    let u16 = UInt16(bitPattern: s16)
                    pcmBytes.append(UInt8(u16 & 0xFF))
                    pcmBytes.append(UInt8((u16 >> 8) & 0xFF))
                } else {
                    var s24 = Int32(max(-8_388_607.0, min(8_388_607.0, (sampleVal * 8_388_607.0).rounded())))
                    if zeroPadLow8Bits {
                        s24 &= ~Int32(0xFF)
                    }
                    let u32 = UInt32(bitPattern: s24)
                    pcmBytes.append(UInt8(u32 & 0xFF))
                    pcmBytes.append(UInt8((u32 >> 8) & 0xFF))
                    pcmBytes.append(UInt8((u32 >> 16) & 0xFF))
                }
            }
        }

        var wav = Data()
        wav.append(contentsOf: "RIFF".utf8)
        appendLE32(UInt32(36 + dataByteCount), to: &wav)
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8)
        appendLE32(16, to: &wav) // PCM fmt chunk size
        wav.append(contentsOf: [0x01, 0x00]) // AudioFormat = 1 (PCM)
        wav.append(contentsOf: [UInt8(channels & 0xFF), 0x00])
        appendLE32(UInt32(sampleRate), to: &wav)
        appendLE32(UInt32(sampleRate * blockAlign), to: &wav)
        wav.append(contentsOf: [UInt8(blockAlign & 0xFF), 0x00])
        wav.append(contentsOf: [UInt8(bitDepth & 0xFF), 0x00])
        wav.append(contentsOf: "data".utf8)
        appendLE32(UInt32(dataByteCount), to: &wav)
        wav.append(pcmBytes)

        try wav.write(to: url, options: .atomic)
    }
}
