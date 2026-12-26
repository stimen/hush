import CryptoKit
import Foundation

/// Persistent local disk cache for fetched (LRCLIB) and neural-transcribed (Whisper) lyrics.
/// Stores JSON documents under `~/Library/Application Support/Hush/Lyrics/` — strictly read-only
/// with respect to the user's music library folder.
public final class LyricsCacheStore: @unchecked Sendable {
    public let directoryURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()
    private var cachedFileNames: Set<String>

    public init(directoryURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.directoryURL = appSupport
                .appendingPathComponent("Hush", isDirectory: true)
                .appendingPathComponent("Lyrics", isDirectory: true)
        }

        try? fileManager.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)

        let existing = (try? fileManager.contentsOfDirectory(atPath: self.directoryURL.path)) ?? []
        self.cachedFileNames = Set(existing)
    }

    public static func cacheKey(for track: Track) -> String {
        let canonical = "\(track.url.standardizedFileURL.path)|\(track.title)|\(track.artist)"
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func hasCachedLyrics(for track: Track) -> Bool {
        let filename = "\(Self.cacheKey(for: track)).json"
        return lock.withLock { cachedFileNames.contains(filename) }
    }

    public func load(for track: Track) -> LyricsDocument? {
        let key = Self.cacheKey(for: track)
        let url = fileURL(forCacheKey: key)
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(LyricsDocument.self, from: data)
    }

    public func save(_ document: LyricsDocument, for track: Track) {
        let key = Self.cacheKey(for: track)
        let url = fileURL(forCacheKey: key)
        try? fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        guard let data = try? JSONEncoder().encode(document) else {
            return
        }
        try? data.write(to: url, options: .atomic)
        lock.withLock {
            _ = cachedFileNames.insert(url.lastPathComponent)
        }
    }

    public func remove(for track: Track) {
        let key = Self.cacheKey(for: track)
        let url = fileURL(forCacheKey: key)
        try? fileManager.removeItem(at: url)
        lock.withLock {
            _ = cachedFileNames.remove(url.lastPathComponent)
        }
    }

    private func fileURL(forCacheKey key: String) -> URL {
        directoryURL.appendingPathComponent("\(key).json", isDirectory: false)
    }
}
