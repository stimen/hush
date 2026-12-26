import Foundation
import Testing
@preconcurrency import WhisperKit
@testable import Hush

@Suite("Lyrics & Neural Transcription")
struct LyricsTests {

    @Test("LRCParser parses multi-timestamps, offset, extended tags, and rounds-trip formats")
    func lrcParserHandlesFullSpec() {
        let raw = """
        [ar:Biosphere]
        [ti:Poa Alpina]
        [offset:500]
        [00:10.50][01:00.00] Silent snow <00:11.20> falls gently
        [00:20:25] Second line
        [00:35] Third line without decimals
        """

        let doc = LRCParser.parse(raw, source: .sidecarLRC)
        #expect(doc != nil)
        guard let doc else { return }

        #expect(doc.isSynced)
        #expect(doc.source == .sidecarLRC)
        #expect(doc.lines.count == 4)

        // Offset +500ms shifts timestamps 0.5s earlier
        #expect(abs((doc.lines[0].startTime ?? -1) - 10.0) < 0.01)
        #expect(doc.lines[0].text == "Silent snow falls gently")

        #expect(abs((doc.lines[1].startTime ?? -1) - 19.75) < 0.01)
        #expect(doc.lines[1].text == "Second line")

        #expect(abs((doc.lines[2].startTime ?? -1) - 34.5) < 0.01)
        #expect(doc.lines[2].text == "Third line without decimals")

        #expect(abs((doc.lines[3].startTime ?? -1) - 59.5) < 0.01)
        #expect(doc.lines[3].text == "Silent snow falls gently")

        // Active line binary search
        #expect(doc.activeLineIndex(at: 5.0) == nil)
        #expect(doc.activeLineIndex(at: 10.0) == 0)
        #expect(doc.activeLineIndex(at: 25.0) == 1)
        #expect(doc.activeLineIndex(at: 62.0) == 3)

        // Canonical LRC round-trip
        let formatted = LRCParser.formatLRC(lines: doc.lines)
        let reparsed = LRCParser.parse(formatted, source: .whisperNeural)
        #expect(reparsed?.isSynced == true)
        #expect(reparsed?.lines.count == 4)
        #expect(reparsed?.lines[0].text == "Silent snow falls gently")
    }

    @Test("LRCParser preserves unsynced plain lyrics and stanza breaks")
    func plainUnsyncedLyrics() {
        let raw = """
        First verse line one
        First verse line two

        Chorus line one
        """
        let doc = LRCParser.parse(raw, source: .embeddedTag)
        #expect(doc != nil)
        guard let doc else { return }

        #expect(!doc.isSynced)
        #expect(doc.lines.count == 4)
        #expect(doc.lines[2].text.isEmpty)
        #expect(doc.lines[3].text == "Chorus line one")
        #expect(doc.activeLineIndex(at: 10) == nil)
    }

    @Test("FLACMetadataParser.extractLyrics reads Cyrillic LYRICS Vorbis comments")
    func flacEmbeddedLyricsExtraction() {
        let flacData = Self.makeSyntheticFLACWithVorbisComments([
            "TITLE=Тихая комната",
            "ARTIST=Кино",
            "LYRICS=[00:05.00] Белый снег, серый лёд"
        ])

        let extracted = FLACMetadataParser.extractLyrics(from: flacData)
        #expect(extracted == "[00:05.00] Белый снег, серый лёд")

        let doc = extracted.flatMap { LRCParser.parse($0, source: .embeddedTag) }
        #expect(doc?.isSynced == true)
        #expect(doc?.lines.first?.text == "Белый снег, серый лёд")
    }

    @Test("LocalLyricsReader reads sidecar .lrc and LyricsCacheStore caches without touching music folder")
    func sidecarAndCachePersistence() async {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-lyrics-test-\(UUID().uuidString)", isDirectory: true)
        let musicDir = tempRoot.appendingPathComponent("Music", isDirectory: true)
        let cacheDir = tempRoot.appendingPathComponent("Cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: musicDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let audioURL = musicDir.appendingPathComponent("01_Track.flac")
        let sidecarURL = musicDir.appendingPathComponent("01_Track.lrc")
        try? Data("dummy".utf8).write(to: audioURL)
        try? Data("[00:03.20] Hello from sidecar".utf8).write(to: sidecarURL)

        let track = Track(
            id: "track-1",
            url: audioURL,
            title: "Track",
            artist: "Artist",
            albumArtist: "Artist",
            albumTitle: "Album",
            albumID: "album-1",
            trackNumber: 1,
            duration: 210,
            artworkKey: "art-1"
        )

        #expect(LocalLyricsReader.hasSidecarLRC(for: audioURL))
        let localDoc = await LocalLyricsReader.readLocalLyrics(for: track)
        #expect(localDoc?.source == .sidecarLRC)
        #expect(localDoc?.lines.first?.text == "Hello from sidecar")

        // Cache store persistence round-trip
        let cacheStore = LyricsCacheStore(directoryURL: cacheDir)
        let whisperDoc = LyricsDocument(
            lines: [LyricsLine(id: 0, startTime: 4.5, text: "Transcribed line")],
            isSynced: true,
            source: .whisperNeural,
            rawText: "[00:04.50] Transcribed line",
            language: "en"
        )
        cacheStore.save(whisperDoc, for: track)
        #expect(cacheStore.hasCachedLyrics(for: track))

        let reloaded = cacheStore.load(for: track)
        #expect(reloaded == whisperDoc)

        cacheStore.remove(for: track)
        #expect(!cacheStore.hasCachedLyrics(for: track))
    }

    @Test("LRCLIBClient cleans remaster titles, ranks synced matches, and flags instrumentals")
    func lrclibMatchingLogic() {
        #expect(LRCLIBClient.cleanQueryTitle("Substrata (2020 Remaster)") == "Substrata")
        #expect(LRCLIBClient.cleanQueryTitle("Midnight City (Remastered)") == "Midnight City")

        let entries: [LRCLIBClient.APIEntry] = [
            .init(trackName: "Midnight City", artistName: "M83", duration: 243, instrumental: false, plainLyrics: "Waiting in a car", syncedLyrics: nil),
            .init(trackName: "Midnight City", artistName: "M83", duration: 244, instrumental: false, plainLyrics: nil, syncedLyrics: "[00:25.00] Waiting in a car"),
            .init(trackName: "Midnight City", artistName: "M83", duration: 480, instrumental: false, plainLyrics: nil, syncedLyrics: "[00:01.00] Extended remix")
        ]

        let best = LRCLIBClient.pickBestMatch(
            from: entries,
            expectedTitle: "Midnight City",
            expectedArtist: "M83",
            expectedDuration: 243
        )
        #expect(best?.syncedLyrics == "[00:25.00] Waiting in a car")

        let instrumentalEntry = LRCLIBClient.APIEntry(
            trackName: "Poa Alpina",
            artistName: "Biosphere",
            duration: 250,
            instrumental: true,
            plainLyrics: nil,
            syncedLyrics: nil
        )
        #expect(LRCLIBClient.resolveEntry(instrumentalEntry) == .instrumental)
    }

    @Test("WhisperLyricsTranscriber filters music hallucinations, strips special tokens, and caps loops")
    func whisperSegmentCleaning() {
        let segments: [TranscriptionSegment] = [
            TranscriptionSegment(id: 0, start: 1.0, end: 3.0, text: " [Music] ", avgLogprob: -0.3, noSpeechProb: 0.1),
            TranscriptionSegment(id: 1, start: 4.2, end: 7.0, text: "<|4.20|> Waiting in a car <|7.00|>", avgLogprob: -0.2, noSpeechProb: 0.05),
            TranscriptionSegment(id: 2, start: 8.0, end: 10.0, text: "Silent noise", avgLogprob: -1.4, noSpeechProb: 0.90),
            TranscriptionSegment(id: 3, start: 12.0, end: 14.0, text: "Loop line", avgLogprob: -0.2, noSpeechProb: 0.05),
            TranscriptionSegment(id: 4, start: 14.0, end: 16.0, text: "Loop line", avgLogprob: -0.2, noSpeechProb: 0.05),
            TranscriptionSegment(id: 5, start: 16.0, end: 18.0, text: "Loop line", avgLogprob: -0.2, noSpeechProb: 0.05),
            TranscriptionSegment(id: 6, start: 18.0, end: 20.0, text: "Loop line", avgLogprob: -0.2, noSpeechProb: 0.05)
        ]

        let lines = WhisperLyricsTranscriber.buildLyricsLines(from: segments)
        #expect(lines.count == 3)
        #expect(lines[0].text == "Waiting in a car")
        #expect(abs((lines[0].startTime ?? -1) - 4.2) < 0.01)
        #expect(lines[1].text == "Loop line")
        #expect(lines[2].text == "Loop line")
    }

    // MARK: - Synthetic FLAC Helper

    private static func makeSyntheticFLACWithVorbisComments(_ comments: [String]) -> Data {
        var data = Data([0x66, 0x4C, 0x61, 0x43]) // "fLaC"

        // Block 0: STREAMINFO (34 bytes, not last)
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x22])
        var streamInfo = Data(repeating: 0, count: 34)
        // Pack 44100 Hz, 2ch, 16-bit, 441000 samples into bytes 10..<18
        let packed: UInt64 = (44100 << 44) | (1 << 41) | (15 << 36) | 441000
        for i in 0 ..< 8 {
            streamInfo[10 + i] = UInt8((packed >> UInt64((7 - i) * 8)) & 0xFF)
        }
        data.append(streamInfo)

        // Block 4: VORBIS_COMMENT (last block: 0x80 | 4 = 0x84)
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

        let len = vorbis.count
        data.append(contentsOf: [
            0x84,
            UInt8((len >> 16) & 0xFF),
            UInt8((len >> 8) & 0xFF),
            UInt8(len & 0xFF)
        ])
        data.append(vorbis)
        return data
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}
