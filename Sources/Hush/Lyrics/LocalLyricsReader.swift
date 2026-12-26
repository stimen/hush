import AVFoundation
import Foundation

/// Read-only loader for local lyrics attached to a track:
/// 1. Sidecar `.lrc` next to the audio file (`TrackName.lrc`)
/// 2. Embedded FLAC Vorbis comment (`SYNCEDLYRICS`, `LYRICS`, `UNSYNCEDLYRICS`)
/// 3. Embedded AVFoundation metadata (`AVAsset.lyrics` / ID3 / MP4 `©lyr`) for ALAC, M4A, MP3, AAC, WAV, AIFF
///
/// Strictly read-only: never modifies or creates files inside the user's music folder.
public enum LocalLyricsReader {
    /// Synchronously checks whether a sidecar `.lrc` file exists beside the audio file.
    public static func hasSidecarLRC(for trackURL: URL) -> Bool {
        let lrcURL = sidecarLRCURL(for: trackURL)
        return FileManager.default.fileExists(atPath: lrcURL.path)
    }

    public static func sidecarLRCURL(for trackURL: URL) -> URL {
        trackURL.deletingPathExtension().appendingPathExtension("lrc")
    }

    /// Reads local lyrics for the given track (off-main-actor safe).
    public static func readLocalLyrics(for track: Track) async -> LyricsDocument? {
        // 1. Sidecar `.lrc` beside the audio file
        let lrcURL = sidecarLRCURL(for: track.url)
        if let rawLRC = readTextFileWithEncodingFallback(at: lrcURL),
           let doc = LRCParser.parse(rawLRC, source: .sidecarLRC)
        {
            return doc
        }

        // 2. Embedded FLAC Vorbis comment (`LYRICS` / `SYNCEDLYRICS` / `UNSYNCEDLYRICS`)
        if track.url.pathExtension.lowercased() == "flac",
           let flacLyrics = FLACMetadataParser.extractLyrics(from: track.url),
           let doc = LRCParser.parse(flacLyrics, source: .embeddedTag)
        {
            return doc
        }

        // 3. Embedded AVAsset lyrics (ALAC / M4A / MP3 / AAC / AIFF / WAV)
        if let embedded = await readAVAssetLyrics(from: track.url),
           let doc = LRCParser.parse(embedded, source: .embeddedTag)
        {
            return doc
        }

        return nil
    }

    // MARK: - Private Helpers

    private static func readTextFileWithEncodingFallback(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            return nil
        }
        let encodings: [String.Encoding] = [
            .utf8,
            .unicode,
            .utf16LittleEndian,
            .utf16BigEndian,
            .windowsCP1251,
            .isoLatin1
        ]
        for encoding in encodings {
            if let text = String(data: data, encoding: encoding) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return nil
    }

    private static func readAVAssetLyrics(from url: URL) async -> String? {
        let asset = AVURLAsset(url: url)
        if let directLyrics = try? await asset.load(.lyrics) {
            let trimmed = directLyrics.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }

        if let metadata = try? await asset.load(.metadata) {
            for item in metadata {
                let keyString = (item.key as? String)?.lowercased() ?? ""
                let identifierRaw = item.identifier?.rawValue.lowercased() ?? ""
                if keyString.contains("lyr") || keyString.contains("uslt") || identifierRaw.contains("lyrics") {
                    if let stringValue = try? await item.load(.stringValue) {
                        let trimmed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            return trimmed
                        }
                    }
                }
            }
        }

        return nil
    }
}
