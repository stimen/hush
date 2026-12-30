import AppKit
import Foundation
import Observation

@Observable
@MainActor
public final class SoulseekStore {
    public enum Tab: String, CaseIterable, Identifiable, Sendable {
        case search
        case downloads
        case review
        case wishlist

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .search: return "Поиск"
            case .downloads: return "Загрузки"
            case .review: return "Проверить"
            case .wishlist: return "Wishlist"
            }
        }
    }

    public var selectedTab: Tab = .search
    public private(set) var engineState: SoulseekEngineState = .checking
    public var searchQuery: String = ""
    public var filters: SoulseekSearchFilters = SoulseekSearchFilters()
    public var releaseFilters: SoulseekReleaseFilterOptions = SoulseekReleaseFilterOptions()
    public var releaseSortOrder: SoulseekReleaseSortOrder = .smart
    public private(set) var rawResults: [SoulseekSearchFile] = []
    public var groupedResults: [SoulseekAlbumResult] {
        SoulseekResultGrouper.group(rawResults, filters: filters)
    }
    public var unfilteredRankedCount: Int {
        SoulseekSearchRanker.rank(
            rawResults,
            query: searchQuery,
            includeSingles: releaseFilters.includeSingles,
            filterOptions: SoulseekReleaseFilterOptions(
                includeSingles: releaseFilters.includeSingles,
                allowNonFLAC: releaseFilters.allowNonFLAC
            )
        ).allCards.count
    }
    public var rankedResults: SoulseekRankedResults {
        SoulseekSearchRanker.rank(
            rawResults,
            query: searchQuery,
            filterOptions: releaseFilters,
            sortOrder: releaseSortOrder
        )
    }

    public func resetReleaseFilters() {
        releaseFilters = SoulseekReleaseFilterOptions()
    }
    public private(set) var quarantineItems: [SoulseekQuarantineItem] = []
    public private(set) var duplicateConflicts: [SoulseekDuplicateConflict] = []
    public private(set) var recentImportReports: [SoulseekImportReport] = []
    public var reviewBadgeCount: Int {
        quarantineItems.count + duplicateConflicts.count
    }
    public private(set) var isSearching: Bool = false
    public private(set) var isLaunchingEngine: Bool = false
    public private(set) var transfers: [SoulseekTransfer] = []
    public var transferGroups: [SoulseekTransferGroup] {
        SoulseekTransferGroup.group(transfers)
    }
    public var activeTransferCount: Int {
        transfers.filter { $0.status.isActive }.count
    }
    public private(set) var wishlistItems: [String] = []
    public private(set) var wishlistIntervalSeconds: Int = 0
    public var newWishText: String = ""
    public private(set) var errorMessage: String?
    public private(set) var librarySyncNotice: String?
    public private(set) var queuedAlbumIDs: Set<String> = []

    private struct StagedDownload {
        let albumID: String
        let stagingURL: URL
        let edition: SoulseekEdition
        var imported: Bool
    }

    public let importer: SoulseekLibraryImporter
    @ObservationIgnored private let client: any SoulseekBridgeClientProtocol
    @ObservationIgnored private let libraryFolderProvider: @MainActor () -> URL?
    @ObservationIgnored private let onLibraryRescanNeeded: @MainActor () async -> Void
    @ObservationIgnored private let rescanDebounceNanoseconds: UInt64

    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var rescanTask: Task<Void, Never>?
    @ObservationIgnored private var activeSearchToken: Int?
    @ObservationIgnored private var knownFinishedKeys: Set<String> = []
    @ObservationIgnored private var hasSeededFinishedKeys: Bool = false
    @ObservationIgnored private var stagedDownloads: [String: StagedDownload] = [:]

    public init(
        client: any SoulseekBridgeClientProtocol = UnixSocketSoulseekBridgeClient(),
        libraryFolderProvider: @escaping @MainActor () -> URL? = { nil },
        onLibraryRescanNeeded: @escaping @MainActor () async -> Void = {},
        rescanDebounceNanoseconds: UInt64 = 1_500_000_000,
        importer: SoulseekLibraryImporter = SoulseekLibraryImporter()
    ) {
        self.client = client
        self.libraryFolderProvider = libraryFolderProvider
        self.onLibraryRescanNeeded = onLibraryRescanNeeded
        self.rescanDebounceNanoseconds = rescanDebounceNanoseconds
        self.importer = importer
        self.quarantineItems = importer.loadQuarantineItems()
    }

    // MARK: - Monitoring

    public func startMonitoring() {
        guard monitorTask == nil else { return }

        monitorTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self else { break }
                if tick == 0 || tick % 5 == 0 {
                    await self.refreshStatus()
                } else if case .connected = self.engineState {
                    await self.refreshTransfers()
                }
                tick += 1
                do {
                    try await Task.sleep(nanoseconds: 1_500_000_000)
                } catch {
                    break
                }
            }
        }
    }

    public func stopMonitoring() {
        monitorTask?.cancel()
        monitorTask = nil
        searchTask?.cancel()
        searchTask = nil
        rescanTask?.cancel()
        rescanTask = nil
    }

    // MARK: - Engine Status & Launch

    public func refreshStatus() async {
        do {
            let status = try await client.fetchStatus()
            if status.connected {
                engineState = .connected(status)
                errorMessage = nil
                await refreshTransfers()
                await refreshWishlist()
            } else {
                engineState = .offline(status)
                errorMessage = nil
            }
        } catch let error as SoulseekBridgeError {
            switch error {
            case .socketNotFound:
                let running = await client.isNicotineProcessRunning()
                if running {
                    engineState = .pluginNotEnabled
                } else {
                    engineState = .notRunning(isInstalled: client.isNicotineInstalled())
                }
            default:
                engineState = .error(error.localizedDescription)
            }
        } catch {
            engineState = .error(error.localizedDescription)
        }
    }

    public func launchEngineHeadless() async {
        guard !isLaunchingEngine else { return }
        isLaunchingEngine = true
        errorMessage = nil
        defer { isLaunchingEngine = false }

        do {
            try await client.launchNicotineHeadless()
        } catch {
            errorMessage = error.localizedDescription
            engineState = .error(error.localizedDescription)
            return
        }

        // Poll status for up to ~10 seconds until the bridge socket comes up.
        let maxAttempts = 20
        for _ in 0..<maxAttempts {
            if Task.isCancelled { return }
            await refreshStatus()
            switch engineState {
            case .connected, .offline:
                return
            default:
                do {
                    try await Task.sleep(nanoseconds: 500_000_000)
                } catch {
                    return
                }
            }
        }
    }

    // MARK: - Search

    public func submitSearch() async {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        await stopCurrentSearch()
        rawResults = []
        errorMessage = nil
        isSearching = true

        let tokenResponse: SoulseekSearchToken
        do {
            tokenResponse = try await client.startSearch(query: trimmed)
        } catch {
            isSearching = false
            errorMessage = error.localizedDescription
            return
        }

        let token = tokenResponse.token
        activeSearchToken = token

        searchTask = Task { [weak self] in
            guard let self else { return }
            var offset = 0
            let pageLimit = 500
            let maxIterations = 30 // 30 * 400ms = 12s

            for _ in 0..<maxIterations {
                if Task.isCancelled { break }
                do {
                    let page = try await self.client.fetchSearchResults(
                        token: token,
                        offset: offset,
                        limit: pageLimit
                    )
                    if !page.results.isEmpty {
                        self.rawResults.append(contentsOf: page.results)
                    }
                    offset = page.nextOffset
                } catch {
                    self.errorMessage = error.localizedDescription
                    break
                }

                do {
                    try await Task.sleep(nanoseconds: 400_000_000)
                } catch {
                    break
                }
            }

            if self.activeSearchToken == token {
                try? await self.client.stopSearch(token: token)
                self.activeSearchToken = nil
                self.isSearching = false
                self.searchTask = nil
            }
        }
    }

    public func stopCurrentSearch() async {
        searchTask?.cancel()
        searchTask = nil

        if let token = activeSearchToken {
            activeSearchToken = nil
            try? await client.stopSearch(token: token)
        }
        isSearching = false
    }

    // MARK: - Downloads & Transfers

    public func downloadAlbum(_ album: SoulseekAlbumResult) async {
        errorMessage = nil
        let destinationDir = libraryFolderProvider()?.standardizedFileURL.path
        let fileSpecs = album.files.map {
            SoulseekFolderFileSpec(virtualPath: $0.virtualPath, size: $0.size)
        }

        do {
            try await client.downloadFolder(
                username: album.username,
                folderPath: album.folderPath,
                destinationDir: destinationDir,
                files: fileSpecs
            )
            queuedAlbumIDs.insert(album.id)
            await refreshTransfers()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func downloadRelease(_ card: SoulseekReleaseCard, peer: SoulseekFolderEvaluation? = nil) async {
        errorMessage = nil
        let target = peer ?? card.bestPeer

        let stagingURL: URL
        do {
            stagingURL = try importer.stagingDirectory(forAlbumID: target.album.id)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        stagedDownloads[target.album.id] = StagedDownload(
            albumID: target.album.id,
            stagingURL: stagingURL,
            edition: target.edition,
            imported: false
        )

        let specs = target.album.files.map {
            SoulseekFolderFileSpec(virtualPath: $0.virtualPath, size: $0.size)
        }

        do {
            try await client.downloadFolder(
                username: target.album.username,
                folderPath: target.album.folderPath,
                destinationDir: stagingURL.path,
                files: specs
            )
            queuedAlbumIDs.insert(card.id)
            queuedAlbumIDs.insert(target.album.id)
            await refreshTransfers()
        } catch {
            stagedDownloads.removeValue(forKey: target.album.id)
            errorMessage = error.localizedDescription
        }
    }

    public func refreshTransfers() async {
        do {
            let fetched = try await client.fetchTransfers(activeOnly: false)
            transfers = fetched

            let finishedKeys = Set(fetched.filter { $0.status.isFinished }.map(\.key))
            if !hasSeededFinishedKeys {
                knownFinishedKeys = finishedKeys
                hasSeededFinishedKeys = true
            } else {
                let newlyFinished = finishedKeys.subtracting(knownFinishedKeys)
                if !newlyFinished.isEmpty {
                    knownFinishedKeys.formUnion(newlyFinished)
                    let stagedPrefixes = stagedDownloads.values.map { $0.stagingURL.path }
                    let nonStagedFinished = newlyFinished.filter { key in
                        guard let transfer = fetched.first(where: { $0.key == key }),
                              let folder = transfer.folderPath else {
                            return true
                        }
                        return !stagedPrefixes.contains(where: { folder.hasPrefix($0) })
                    }
                    if !nonStagedFinished.isEmpty {
                        scheduleLibraryRescan()
                    }
                }
            }

            checkStagedDownloadsForCompletion(in: fetched)
        } catch {
            // Keep existing list on transient poll failure.
            if errorMessage == nil {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func checkStagedDownloadsForCompletion(in fetched: [SoulseekTransfer]) {
        for (albumID, var staged) in stagedDownloads where !staged.imported {
            let prefix = staged.stagingURL.path
            let matching = fetched.filter { transfer in
                guard let folder = transfer.folderPath else { return false }
                return folder.hasPrefix(prefix)
            }
            guard !matching.isEmpty, matching.allSatisfy({ $0.status.isFinished }) else {
                continue
            }
            staged.imported = true
            stagedDownloads[albumID] = staged

            guard let libraryRoot = libraryFolderProvider() else { continue }
            let importer = self.importer
            let stagedURL = staged.stagingURL
            let edition = staged.edition

            Task { [weak self] in
                do {
                    let outcome = try await Task.detached(priority: .utility) {
                        try importer.importStagedFolder(
                            stagedURL: stagedURL,
                            libraryRootURL: libraryRoot,
                            editionHint: edition
                        )
                    }.value
                    self?.handleImportOutcome(outcome)
                } catch {
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func handleImportOutcome(_ outcome: SoulseekImportOutcome) {
        switch outcome {
        case .imported(let report):
            recentImportReports.insert(report, at: 0)
            scheduleLibraryRescan(notice: report.summaryLine)
        case .quarantined(let item):
            quarantineItems = importer.loadQuarantineItems()
            librarySyncNotice = "Отправлено в «Проверить»: \(item.displayName) — \(item.reason)"
        case .duplicateConflict(let conflict):
            if !duplicateConflicts.contains(where: { $0.stagedFolderPath == conflict.stagedFolderPath }) {
                duplicateConflicts.append(conflict)
            }
            librarySyncNotice = "Найден дубль: \(conflict.albumTitle) — выберите действие в «Проверить»"
        }
    }

    // MARK: - Review Actions

    public func resolveDuplicate(
        _ conflict: SoulseekDuplicateConflict,
        resolution: SoulseekDuplicateResolution
    ) async {
        guard let libraryRoot = libraryFolderProvider() else {
            errorMessage = "Не выбрана папка библиотеки"
            return
        }
        errorMessage = nil
        let importer = self.importer
        let stagedURL = URL(fileURLWithPath: conflict.stagedFolderPath)
        let edition = conflict.edition

        do {
            let outcome = try await Task.detached(priority: .utility) {
                try importer.importStagedFolder(
                    stagedURL: stagedURL,
                    libraryRootURL: libraryRoot,
                    editionHint: edition,
                    allowQuarantineOverride: true,
                    duplicateResolution: resolution
                )
            }.value
            duplicateConflicts.removeAll { $0.id == conflict.id }
            if resolution == .keepExisting {
                librarySyncNotice = "Оставлена версия в библиотеке: \(conflict.albumTitle)"
            } else {
                handleImportOutcome(outcome)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func importQuarantinedAnyway(_ item: SoulseekQuarantineItem) async {
        guard let libraryRoot = libraryFolderProvider() else {
            errorMessage = "Не выбрана папка библиотеки"
            return
        }
        errorMessage = nil
        let importer = self.importer
        let stagedURL = URL(fileURLWithPath: item.stagedFolderPath)
        let edition: SoulseekEdition = item.isVinyl ? .vinyl : .studio

        do {
            let outcome = try await Task.detached(priority: .utility) {
                try importer.importStagedFolder(
                    stagedURL: stagedURL,
                    libraryRootURL: libraryRoot,
                    editionHint: edition,
                    allowQuarantineOverride: true
                )
            }.value
            quarantineItems = importer.loadQuarantineItems()
            handleImportOutcome(outcome)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteQuarantined(_ item: SoulseekQuarantineItem) async {
        errorMessage = nil
        do {
            try importer.removeQuarantineItem(id: item.id)
            quarantineItems = importer.loadQuarantineItems()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func revealInFinder(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    public func pauseTransfer(_ transfer: SoulseekTransfer) async {
        await performTransferAction {
            try await self.client.pauseDownload(username: transfer.username, virtualPath: transfer.virtualPath)
        }
    }

    public func retryTransfer(_ transfer: SoulseekTransfer) async {
        await performTransferAction {
            try await self.client.retryDownload(username: transfer.username, virtualPath: transfer.virtualPath)
        }
    }

    public func cancelTransfer(_ transfer: SoulseekTransfer) async {
        await performTransferAction {
            try await self.client.cancelDownload(username: transfer.username, virtualPath: transfer.virtualPath)
        }
    }

    public func pauseGroup(_ group: SoulseekTransferGroup) async {
        errorMessage = nil
        for transfer in group.transfers where transfer.status.isActive {
            do {
                try await client.pauseDownload(username: transfer.username, virtualPath: transfer.virtualPath)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        await refreshTransfers()
    }

    public func cancelGroup(_ group: SoulseekTransferGroup) async {
        errorMessage = nil
        for transfer in group.transfers {
            do {
                try await client.cancelDownload(username: transfer.username, virtualPath: transfer.virtualPath)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        await refreshTransfers()
    }

    public func clearFinished() async {
        await performTransferAction {
            try await self.client.clearFinished()
        }
    }

    private func performTransferAction(_ action: () async throws -> Void) async {
        errorMessage = nil
        do {
            try await action()
            await refreshTransfers()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func scheduleLibraryRescan(notice: String = "Library updated with new Soulseek downloads") {
        rescanTask?.cancel()
        librarySyncNotice = notice
        let debounce = rescanDebounceNanoseconds
        let callback = onLibraryRescanNeeded
        rescanTask = Task { [weak self] in
            if debounce > 0 {
                do {
                    try await Task.sleep(nanoseconds: debounce)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }
            await callback()
            self?.rescanTask = nil
        }
    }

    // MARK: - Wishlist

    public func refreshWishlist() async {
        do {
            let snapshot = try await client.fetchWishlist()
            wishlistItems = snapshot.items
            wishlistIntervalSeconds = snapshot.interval
        } catch {
            if errorMessage == nil {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func addWish(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        errorMessage = nil
        do {
            let snapshot = try await client.addWish(query: trimmed)
            wishlistItems = snapshot.items
            wishlistIntervalSeconds = snapshot.interval
            if newWishText.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
                newWishText = ""
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func removeWish(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        errorMessage = nil
        do {
            let snapshot = try await client.removeWish(query: trimmed)
            wishlistItems = snapshot.items
            wishlistIntervalSeconds = snapshot.interval
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func searchWish(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searchQuery = trimmed
        selectedTab = .search
        await submitSearch()
    }
}
