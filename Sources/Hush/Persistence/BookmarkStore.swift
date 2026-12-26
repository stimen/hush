import Foundation

/// Persists and restores the user's chosen local music folder URL using
/// Security-Scoped Bookmarks with graceful fallback for non-sandboxed runs (e.g. `swift run`).
@MainActor
public final class BookmarkStore {
    private let userDefaults: UserDefaults
    private let bookmarkKey: String
    private let fallbackPathKey: String

    private var activeAccessedURL: URL?
    private var isAccessingSecurityScopedResource = false

    public init(
        userDefaults: UserDefaults = .standard,
        keyPrefix: String = "hush.libraryFolder"
    ) {
        self.userDefaults = userDefaults
        self.bookmarkKey = "\(keyPrefix).bookmarkData"
        self.fallbackPathKey = "\(keyPrefix).fallbackPath"
    }

    public func saveFolder(_ url: URL) {
        let standardized = url.standardizedFileURL
        userDefaults.set(standardized.path, forKey: fallbackPathKey)

        if let securityScopedData = try? standardized.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            userDefaults.set(securityScopedData, forKey: bookmarkKey)
            return
        }

        if let standardData = try? standardized.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            userDefaults.set(standardData, forKey: bookmarkKey)
        }
    }

    public func restoreFolder() -> URL? {
        stopAccessingIfNeeded()

        if let data = userDefaults.data(forKey: bookmarkKey) {
            if let resolved = resolveBookmark(data: data, options: .withSecurityScope) {
                return activate(resolved)
            }
            if let resolved = resolveBookmark(data: data, options: []) {
                return activate(resolved)
            }
        }

        if let path = userDefaults.string(forKey: fallbackPathKey),
           !path.isEmpty,
           FileManager.default.fileExists(atPath: path)
        {
            return URL(fileURLWithPath: path, isDirectory: true)
        }

        return nil
    }

    public func clearFolder() {
        stopAccessingIfNeeded()
        userDefaults.removeObject(forKey: bookmarkKey)
        userDefaults.removeObject(forKey: fallbackPathKey)
    }

    public func stopAccessingIfNeeded() {
        if let activeAccessedURL, isAccessingSecurityScopedResource {
            activeAccessedURL.stopAccessingSecurityScopedResource()
        }
        activeAccessedURL = nil
        isAccessingSecurityScopedResource = false
    }

    private func resolveBookmark(data: Data, options: URL.BookmarkResolutionOptions) -> URL? {
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: options,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return nil
        }

        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }

        if isStale {
            saveFolder(url)
        }

        return url
    }

    private func activate(_ url: URL) -> URL {
        let didStart = url.startAccessingSecurityScopedResource()
        activeAccessedURL = url
        isAccessingSecurityScopedResource = didStart
        return url
    }
}
