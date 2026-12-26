import CryptoKit
import Foundation
import ImageIO

public enum CustomArtworkError: Error, LocalizedError, Sendable {
    case unreadableImage(URL)

    public var errorDescription: String? {
        switch self {
        case .unreadableImage(let url):
            return "Could not read image file: \(url.lastPathComponent)"
        }
    }
}

/// Persists user-chosen custom album covers inside Hush's own Application Support storage
/// (`~/Library/Application Support/Hush/CustomArtwork/`) without ever modifying music folders
/// or the user's original image files.
public struct CustomArtworkStore: Sendable {
    public let directoryURL: URL

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                    .appendingPathComponent("Library/Application Support", isDirectory: true)
            self.directoryURL = appSupport
                .appendingPathComponent("Hush", isDirectory: true)
                .appendingPathComponent("CustomArtwork", isDirectory: true)
        }
    }

    /// Validates that `imageURL` is a decodable image and copies its bytes into Hush's storage.
    public func saveCustomArtwork(from imageURL: URL, forAlbumID albumID: String) throws -> URL {
        let data = try Data(contentsOf: imageURL)
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
        else {
            throw CustomArtworkError.unreadableImage(imageURL)
        }

        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let destination = fileURL(forAlbumID: albumID)
        try data.write(to: destination, options: .atomic)
        return destination
    }

    public func customArtworkURL(forAlbumID albumID: String) -> URL? {
        let url = fileURL(forAlbumID: albumID)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func hasCustomArtwork(forAlbumID albumID: String) -> Bool {
        customArtworkURL(forAlbumID: albumID) != nil
    }

    public func removeCustomArtwork(forAlbumID albumID: String) {
        let url = fileURL(forAlbumID: albumID)
        try? FileManager.default.removeItem(at: url)
    }

    private func fileURL(forAlbumID albumID: String) -> URL {
        let digest = SHA256.hash(data: Data(albumID.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return directoryURL.appendingPathComponent("\(hex).img", isDirectory: false)
    }
}
