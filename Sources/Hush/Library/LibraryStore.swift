import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

@Observable
@MainActor
public final class LibraryStore {
    public enum AlbumSortOrder: String, CaseIterable, Identifiable, Sendable {
        case recentlyAdded
        case title
        case artist
        case year

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .recentlyAdded: return "Recently Added"
            case .title: return "Title"
            case .artist: return "Artist"
            case .year: return "Year"
            }
        }
    }

    public private(set) var folderURL: URL?
    public private(set) var scanState: ScanState = .empty
    public private(set) var albums: [Album] = []
    public private(set) var tracksByID: [String: Track] = [:]
    public private(set) var searchIndex: LibrarySearchIndex = .empty
    public var sortOrder: AlbumSortOrder = .recentlyAdded {
        didSet {
            if sortOrder != oldValue {
                rebuildSortedAlbums()
            }
        }
    }
    public var isCompactGrid: Bool = false
    public let artworkCache: ArtworkCache

    @ObservationIgnored private let bookmarkStore: BookmarkStore
    @ObservationIgnored private let cacheStore: LibraryCacheStore
    @ObservationIgnored private let customArtworkStore: CustomArtworkStore
    @ObservationIgnored private let scanner: LibraryScanner
    @ObservationIgnored private var albumsByID: [String: Album] = [:]
    @ObservationIgnored private var scannedArtworkSources: [String: ArtworkSource] = [:]
    @ObservationIgnored private var customArtworkAlbumIDs: Set<String> = []
    @ObservationIgnored private var cachedSortedAlbums: [Album] = []
    @ObservationIgnored private var cachedArtistCount: Int = 0
    @ObservationIgnored private var activeScanToken: UUID?
    @ObservationIgnored private var activeScanTask: Task<Void, Never>?
    @ObservationIgnored private var folderWatcher: LibraryFolderWatcher?
    @ObservationIgnored private let watcherDebounceInterval: TimeInterval

    public init(
        bookmarkStore: BookmarkStore? = nil,
        cacheStore: LibraryCacheStore = LibraryCacheStore(),
        artworkCache: ArtworkCache? = nil,
        customArtworkStore: CustomArtworkStore = CustomArtworkStore(),
        scanner: LibraryScanner = LibraryScanner(),
        watcherDebounceInterval: TimeInterval = 0.60
    ) {
        self.bookmarkStore = bookmarkStore ?? BookmarkStore()
        self.cacheStore = cacheStore
        self.artworkCache = artworkCache ?? ArtworkCache()
        self.customArtworkStore = customArtworkStore
        self.scanner = scanner
        self.watcherDebounceInterval = watcherDebounceInterval
    }

    public var artists: [LibraryArtistSummary] {
        searchIndex.artists
    }

    public var allTracks: [Track] {
        searchIndex.allTracks
    }

    public func search(_ query: String) -> LibrarySearchResults {
        searchIndex.search(query)
    }

    public func stopWatchingFolder() {
        folderWatcher?.stop()
        folderWatcher = nil
    }

    public var sortedAlbums: [Album] {
        cachedSortedAlbums
    }

    public var artistCount: Int {
        cachedArtistCount
    }

    private func rebuildSortedAlbums() {
        switch sortOrder {
        case .recentlyAdded:
            cachedSortedAlbums = albums.sorted {
                if $0.dateAdded != $1.dateAdded {
                    return $0.dateAdded > $1.dateAdded
                }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case .title:
            cachedSortedAlbums = albums.sorted {
                let cmp = $0.title.localizedStandardCompare($1.title)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.artist.localizedStandardCompare($1.artist) == .orderedAscending
            }
        case .artist:
            cachedSortedAlbums = albums.sorted {
                let cmp = $0.artist.localizedStandardCompare($1.artist)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                let y0 = $0.year ?? Int.max
                let y1 = $1.year ?? Int.max
                if y0 != y1 { return y0 < y1 }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case .year:
            cachedSortedAlbums = albums.sorted {
                let y0 = $0.year ?? Int.min
                let y1 = $1.year ?? Int.min
                if y0 != y1 { return y0 > y1 }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
    }

    public var displayFolderPath: String {
        guard let path = folderURL?.standardizedFileURL.path else {
            return ""
        }
        let home = NSHomeDirectory()
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    // MARK: - Lifecycle & Folder Selection

    public func restoreSavedLibrary() async {
        guard let restoredURL = bookmarkStore.restoreFolder() else {
            stopWatchingFolder()
            folderURL = nil
            applyAlbums([])
            scanState = .empty
            return
        }

        folderURL = restoredURL
        startWatchingFolder(restoredURL)
        let restoredPath = restoredURL.standardizedFileURL.path

        if let snapshot = await cacheStore.loadSnapshot(),
           snapshot.folderPath == restoredPath,
           !snapshot.albums.isEmpty
        {
            scannedArtworkSources = snapshot.artworkSources
            artworkCache.registerSources(snapshot.artworkSources)
            applyCustomArtworkOverrides(for: snapshot.albums)
            applyAlbums(snapshot.albums)
            scanState = .ready

            // Quietly refresh index in background without interrupting cached UI.
            await runScan(for: restoredURL, silent: true)
            return
        }

        await runScan(for: restoredURL, silent: false)
    }

    public func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Choose Music Folder"
        panel.message = "Select the local folder containing your music library."

        guard panel.runModal() == .OK, let selectedURL = panel.url else {
            return
        }

        Task {
            await loadFolder(selectedURL)
        }
    }

    public func loadFolder(_ url: URL) async {
        let standardized = url.standardizedFileURL
        if folderURL?.standardizedFileURL != standardized {
            bookmarkStore.stopAccessingIfNeeded()
        }
        bookmarkStore.saveFolder(standardized)
        folderURL = standardized
        startWatchingFolder(standardized)
        await runScan(for: standardized, silent: false)
    }

    public func rescan() async {
        guard let folderURL else { return }
        await runScan(for: folderURL, silent: false)
    }

    public func revealFolderInFinder() {
        guard let folderURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folderURL])
    }

    // MARK: - Custom Album Artwork (Never Modifies Original Music Files)

    public func hasArtwork(for album: Album) -> Bool {
        artworkCache.hasSource(forKey: album.artworkKey)
    }

    public func hasCustomArtwork(forAlbumID albumID: String) -> Bool {
        if let album = albumsByID[albumID] {
            _ = artworkCache.revision(forKey: album.artworkKey)
        }
        return customArtworkAlbumIDs.contains(albumID)
    }

    public func chooseCustomArtwork(for album: Album) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "Choose Artwork"
        panel.message = "Select a cover image for «\(album.title)». Stored in Hush cache without modifying your music files."

        guard panel.runModal() == .OK, let selectedURL = panel.url else {
            return
        }

        _ = setCustomArtwork(from: selectedURL, for: album)
    }

    @discardableResult
    public func setCustomArtwork(from imageURL: URL, for album: Album) -> Bool {
        guard let savedURL = try? customArtworkStore.saveCustomArtwork(from: imageURL, forAlbumID: album.id) else {
            return false
        }

        customArtworkAlbumIDs.insert(album.id)
        artworkCache.invalidateAndUpdateSource(.imageFile(savedURL), forKey: album.artworkKey)
        persistCurrentSnapshotIfPossible()
        return true
    }

    public func removeCustomArtwork(for album: Album) {
        customArtworkStore.removeCustomArtwork(forAlbumID: album.id)
        customArtworkAlbumIDs.remove(album.id)
        let originalSource = scannedArtworkSources[album.artworkKey]
        artworkCache.invalidateAndUpdateSource(originalSource, forKey: album.artworkKey)
        persistCurrentSnapshotIfPossible()
    }

    private func applyCustomArtworkOverrides(for targetAlbums: [Album]) {
        var foundCustomIDs: Set<String> = []
        for album in targetAlbums {
            if let customURL = customArtworkStore.customArtworkURL(forAlbumID: album.id) {
                foundCustomIDs.insert(album.id)
                artworkCache.registerSource(.imageFile(customURL), forKey: album.artworkKey)
            }
        }
        customArtworkAlbumIDs = foundCustomIDs
    }

    private func persistCurrentSnapshotIfPossible() {
        guard let folderURL else { return }
        let albumsSnapshot = albums
        let sourcesSnapshot = artworkCache.allSources()
        let cacheStore = self.cacheStore
        Task {
            await cacheStore.saveSnapshot(
                folderURL: folderURL,
                albums: albumsSnapshot,
                artworkSources: sourcesSnapshot
            )
        }
    }

    // MARK: - Track & Album Queries

    public func markTrackUnreadable(_ trackID: String) {
        guard var track = tracksByID[trackID], !track.isMissingOrUnreadable else {
            return
        }
        track.isMissingOrUnreadable = true
        tracksByID[trackID] = track

        if let albumIndex = albums.firstIndex(where: { $0.id == track.albumID }) {
            let oldAlbum = albums[albumIndex]
            let updatedTracks = oldAlbum.tracks.map { $0.id == trackID ? track : $0 }
            let updatedAlbum = Album(
                id: oldAlbum.id,
                title: oldAlbum.title,
                artist: oldAlbum.artist,
                year: oldAlbum.year,
                genre: oldAlbum.genre,
                folderURL: oldAlbum.folderURL,
                artworkKey: oldAlbum.artworkKey,
                tracks: updatedTracks,
                dateAdded: oldAlbum.dateAdded
            )
            albums[albumIndex] = updatedAlbum
            albumsByID[updatedAlbum.id] = updatedAlbum
        }
    }

    public func album(forID id: String) -> Album? {
        albumsByID[id]
    }

    public func otherAlbums(byArtist artist: String, excludingAlbumID: String) -> [Album] {
        albums
            .filter {
                $0.id != excludingAlbumID &&
                $0.artist.localizedCaseInsensitiveCompare(artist) == .orderedSame
            }
            .sorted {
                let y0 = $0.year ?? Int.max
                let y1 = $1.year ?? Int.max
                if y0 != y1 { return y0 < y1 }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
    }

    public func nextAlbum(after albumID: String) -> Album? {
        let ordered = sortedAlbums
        guard let index = ordered.firstIndex(where: { $0.id == albumID }) else {
            return nil
        }
        let nextIndex = ordered.index(after: index)
        guard nextIndex < ordered.endIndex else {
            return nil
        }
        return ordered[nextIndex]
    }

    // MARK: - Internal Scanning

    private func runScan(for url: URL, silent: Bool) async {
        activeScanTask?.cancel()
        let token = UUID()
        activeScanToken = token

        if !silent {
            scanState = .scanning(processed: 0, total: 0)
        }

        let scanner = self.scanner
        let cacheStore = self.cacheStore
        let task = Task { [weak self] in
            let result = await scanner.scan(
                folderURL: url,
                onProgress: { [weak self] processed, total in
                    guard !silent else { return }
                    Task { @MainActor [weak self] in
                        guard let self, self.activeScanToken == token else { return }
                        self.scanState = .scanning(processed: processed, total: total)
                    }
                },
                onPartialAlbums: { [weak self] partialAlbums, partialSources in
                    guard !silent else { return }
                    Task { @MainActor [weak self] in
                        guard let self, self.activeScanToken == token else { return }
                        self.scannedArtworkSources.merge(partialSources) { _, new in new }
                        self.artworkCache.registerSources(partialSources)
                        self.applyCustomArtworkOverrides(for: partialAlbums)
                        self.applyAlbums(partialAlbums)
                    }
                }
            )

            var mergedSources = result.artworkSources
            await MainActor.run { [weak self] in
                guard let self, self.activeScanToken == token, !Task.isCancelled else {
                    return
                }
                self.activeScanToken = nil
                self.scannedArtworkSources = result.artworkSources
                self.artworkCache.registerSources(result.artworkSources)
                self.applyCustomArtworkOverrides(for: result.albums)
                mergedSources = self.artworkCache.allSources()
                self.applyAlbums(result.albums)
                self.scanState = result.albums.isEmpty ? .empty : .ready
            }

            if !Task.isCancelled {
                await cacheStore.saveSnapshot(
                    folderURL: url,
                    albums: result.albums,
                    artworkSources: mergedSources
                )
            }
        }

        activeScanTask = task
        await task.value
    }

    private func applyAlbums(_ newAlbums: [Album]) {
        albums = newAlbums

        var newAlbumsByID: [String: Album] = [:]
        newAlbumsByID.reserveCapacity(newAlbums.count)

        var newTracksByID: [String: Track] = [:]
        for album in newAlbums {
            newAlbumsByID[album.id] = album
            for track in album.tracks {
                newTracksByID[track.id] = track
            }
        }

        albumsByID = newAlbumsByID
        tracksByID = newTracksByID
        cachedArtistCount = Set(newAlbums.map { $0.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }).count
        rebuildSortedAlbums()
        searchIndex = LibrarySearchIndex(albums: cachedSortedAlbums)
    }

    private func startWatchingFolder(_ url: URL) {
        stopWatchingFolder()
        let standardized = url.standardizedFileURL
        folderWatcher = LibraryFolderWatcher(
            folderURL: standardized,
            debounceInterval: watcherDebounceInterval
        ) { [weak self] changedPaths in
            guard let self else { return }
            Task { @MainActor [weak self] in
                await self?.runIncrementalScan(changedPaths: changedPaths)
            }
        }
    }

    public func runIncrementalScan(changedPaths: Set<String>) async {
        guard let folderURL else { return }
        // Avoid colliding with an in-progress explicit full scan.
        guard activeScanToken == nil else { return }

        let token = UUID()
        activeScanToken = token
        let existingAlbums = self.albums
        let existingSources = self.scannedArtworkSources
        let scanner = self.scanner
        let cacheStore = self.cacheStore

        let result = await scanner.scanIncremental(
            folderURL: folderURL,
            existingAlbums: existingAlbums,
            existingArtworkSources: existingSources,
            changedPaths: changedPaths
        )

        guard activeScanToken == token else { return }
        activeScanToken = nil

        scannedArtworkSources = result.artworkSources
        artworkCache.registerSources(result.artworkSources)
        applyCustomArtworkOverrides(for: result.albums)
        let mergedSources = artworkCache.allSources()
        applyAlbums(result.albums)
        scanState = result.albums.isEmpty ? .empty : .ready

        await cacheStore.saveSnapshot(
            folderURL: folderURL,
            albums: result.albums,
            artworkSources: mergedSources
        )
    }
}
