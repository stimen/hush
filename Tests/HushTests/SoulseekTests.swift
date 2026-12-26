import Foundation
import Testing
@testable import Hush

// MARK: - Test Mock

private final class MockSoulseekBridgeClient: SoulseekBridgeClientProtocol, @unchecked Sendable {
    struct DownloadFolderCall: Equatable, Sendable {
        let username: String
        let folderPath: String
        let destinationDir: String?
        let files: [SoulseekFolderFileSpec]
    }

    struct TransferActionCall: Equatable, Sendable {
        let username: String
        let virtualPath: String
    }

    private let lock = NSLock()

    private var _statusResult: Result<SoulseekStatus, Error> = .success(
        SoulseekStatus(
            bridgeVersion: "1.0.0",
            nicotineVersion: "3.3.0",
            connected: true,
            loginStatus: "online",
            username: "hush_user",
            sharing: SoulseekSharingStatus(
                initialized: true,
                rescanning: false,
                sharedFiles: 42,
                sharedFolders: 3
            ),
            defaultDownloadDir: "/Users/test/Downloads"
        )
    )
    private var _transfersResult: Result<[SoulseekTransfer], Error> = .success([])
    private var _wishlistSnapshot: SoulseekWishlistSnapshot = SoulseekWishlistSnapshot(items: [], interval: 7200)
    private var _isProcessRunning: Bool = false
    private var _isInstalled: Bool = true
    private var _downloadFolderCalls: [DownloadFolderCall] = []
    private var _pausedCalls: [TransferActionCall] = []
    private var _retriedCalls: [TransferActionCall] = []
    private var _cancelledCalls: [TransferActionCall] = []
    private var _clearFinishedCount: Int = 0
    private var _addedWishes: [String] = []
    private var _removedWishes: [String] = []
    private var _searchTokenCounter: Int = 100
    private var _searchResults: [SoulseekSearchFile] = []

    var statusResult: Result<SoulseekStatus, Error> {
        get { withLock { _statusResult } }
        set { withLock { _statusResult = newValue } }
    }

    var transfers: [SoulseekTransfer] {
        get { withLock { (try? _transfersResult.get()) ?? [] } }
        set { withLock { _transfersResult = .success(newValue) } }
    }

    var wishlistSnapshot: SoulseekWishlistSnapshot {
        get { withLock { _wishlistSnapshot } }
        set { withLock { _wishlistSnapshot = newValue } }
    }

    var isProcessRunning: Bool {
        get { withLock { _isProcessRunning } }
        set { withLock { _isProcessRunning = newValue } }
    }

    var isInstalled: Bool {
        get { withLock { _isInstalled } }
        set { withLock { _isInstalled = newValue } }
    }

    var downloadFolderCalls: [DownloadFolderCall] {
        withLock { _downloadFolderCalls }
    }

    var pausedCalls: [TransferActionCall] {
        withLock { _pausedCalls }
    }

    var retriedCalls: [TransferActionCall] {
        withLock { _retriedCalls }
    }

    var cancelledCalls: [TransferActionCall] {
        withLock { _cancelledCalls }
    }

    var clearFinishedCount: Int {
        withLock { _clearFinishedCount }
    }

    var addedWishes: [String] {
        withLock { _addedWishes }
    }

    var removedWishes: [String] {
        withLock { _removedWishes }
    }

    private func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    func fetchStatus() async throws -> SoulseekStatus {
        try withLock { try _statusResult.get() }
    }

    func startSearch(query: String) async throws -> SoulseekSearchToken {
        withLock {
            _searchTokenCounter += 1
            return SoulseekSearchToken(token: _searchTokenCounter, query: query, transmitted: "ok")
        }
    }

    func fetchSearchResults(token: Int, offset: Int, limit: Int) async throws -> SoulseekSearchPage {
        withLock {
            SoulseekSearchPage(
                token: token,
                total: _searchResults.count,
                nextOffset: _searchResults.count,
                results: Array(_searchResults.dropFirst(offset).prefix(limit))
            )
        }
    }

    func stopSearch(token: Int) async throws {}

    func downloadFile(username: String, virtualPath: String, destinationDir: String?, size: Int64) async throws {}

    func downloadFolder(
        username: String,
        folderPath: String,
        destinationDir: String?,
        files: [SoulseekFolderFileSpec]
    ) async throws {
        withLock {
            _downloadFolderCalls.append(
                DownloadFolderCall(
                    username: username,
                    folderPath: folderPath,
                    destinationDir: destinationDir,
                    files: files
                )
            )
        }
    }

    func fetchTransfers(activeOnly: Bool) async throws -> [SoulseekTransfer] {
        try withLock {
            let all = try _transfersResult.get()
            return activeOnly ? all.filter { $0.status.isActive } : all
        }
    }

    func pauseDownload(username: String, virtualPath: String) async throws {
        withLock {
            _pausedCalls.append(TransferActionCall(username: username, virtualPath: virtualPath))
        }
    }

    func retryDownload(username: String, virtualPath: String) async throws {
        withLock {
            _retriedCalls.append(TransferActionCall(username: username, virtualPath: virtualPath))
        }
    }

    func cancelDownload(username: String, virtualPath: String) async throws {
        withLock {
            _cancelledCalls.append(TransferActionCall(username: username, virtualPath: virtualPath))
        }
    }

    func clearFinished() async throws {
        withLock {
            _clearFinishedCount += 1
        }
    }

    func fetchWishlist() async throws -> SoulseekWishlistSnapshot {
        withLock { _wishlistSnapshot }
    }

    func addWish(query: String) async throws -> SoulseekWishlistSnapshot {
        withLock {
            _addedWishes.append(query)
            if !_wishlistSnapshot.items.contains(query) {
                _wishlistSnapshot = SoulseekWishlistSnapshot(
                    items: _wishlistSnapshot.items + [query],
                    interval: _wishlistSnapshot.interval
                )
            }
            return _wishlistSnapshot
        }
    }

    func removeWish(query: String) async throws -> SoulseekWishlistSnapshot {
        withLock {
            _removedWishes.append(query)
            _wishlistSnapshot = SoulseekWishlistSnapshot(
                items: _wishlistSnapshot.items.filter { $0 != query },
                interval: _wishlistSnapshot.interval
            )
            return _wishlistSnapshot
        }
    }

    func isNicotineProcessRunning() async -> Bool {
        withLock { _isProcessRunning }
    }

    func isNicotineInstalled() -> Bool {
        withLock { _isInstalled }
    }

    func launchNicotineHeadless() async throws {}
}

// MARK: - Helpers

private func makeStatus(
    connected: Bool,
    loginStatus: String = "online",
    sharedFiles: Int = 42,
    sharedFolders: Int = 3
) -> SoulseekStatus {
    SoulseekStatus(
        bridgeVersion: "1.0.0",
        nicotineVersion: "3.3.0",
        connected: connected,
        loginStatus: loginStatus,
        username: "hush_user",
        sharing: SoulseekSharingStatus(
            initialized: true,
            rescanning: false,
            sharedFiles: sharedFiles,
            sharedFolders: sharedFolders
        ),
        defaultDownloadDir: "/Users/test/Downloads"
    )
}

private func makeFile(
    username: String = "peer_a",
    freeSlots: Bool = true,
    uploadSpeed: Int = 100_000,
    queueLength: Int = 0,
    virtualPath: String,
    size: Int64 = 30_000_000,
    bitrate: Int? = 1000,
    duration: Int? = 240,
    vbr: Bool? = false,
    sampleRate: Int? = 44_100,
    bitDepth: Int? = 16,
    locked: Bool = false
) -> SoulseekSearchFile {
    SoulseekSearchFile(
        username: username,
        freeSlots: freeSlots,
        uploadSpeed: uploadSpeed,
        queueLength: queueLength,
        virtualPath: virtualPath,
        size: size,
        bitrate: bitrate,
        duration: duration,
        vbr: vbr,
        sampleRate: sampleRate,
        bitDepth: bitDepth,
        locked: locked
    )
}

private func makeTransfer(
    key: String,
    username: String = "peer_a",
    virtualPath: String,
    folderPath: String? = nil,
    statusRaw: String,
    size: Int64 = 1000,
    transferredBytes: Int64 = 0,
    progress: Double = 0,
    speed: Int64 = 0,
    timeLeft: Int = 0,
    queuePosition: Int = 0,
    localPath: String? = nil
) -> SoulseekTransfer {
    SoulseekTransfer(
        key: key,
        username: username,
        virtualPath: virtualPath,
        folderPath: folderPath,
        statusRaw: statusRaw,
        size: size,
        transferredBytes: transferredBytes,
        progress: progress,
        speed: speed,
        timeLeft: timeLeft,
        queuePosition: queuePosition,
        localPath: localPath
    )
}

// MARK: - 1. Bridge NDJSON Response Parsing

@Suite("SoulseekBridgeResponseParser")
struct SoulseekBridgeResponseParserTests {
    @Test("Decodes status envelope with empty sharing")
    func statusEmptySharing() throws {
        let json = """
        {
          "id": "req-1",
          "ok": true,
          "result": {
            "bridge_version": "0.1.0",
            "nicotine_version": "3.3.4",
            "connected": true,
            "login_status": "online",
            "username": "alice",
            "sharing": {
              "initialized": true,
              "rescanning": false,
              "shared_files": 0,
              "shared_folders": 0
            },
            "default_download_dir": "/Users/alice/Downloads"
          }
        }
        """

        let status = try SoulseekBridgeResponseParser.decode(SoulseekStatus.self, from: Data(json.utf8))
        #expect(status.bridgeVersion == "0.1.0")
        #expect(status.nicotineVersion == "3.3.4")
        #expect(status.connected == true)
        #expect(status.loginStatus == "online")
        #expect(status.username == "alice")
        #expect(status.sharing.sharedFiles == 0)
        #expect(status.sharing.isEmpty == true)
        #expect(status.defaultDownloadDir == "/Users/alice/Downloads")
    }

    @Test("Decodes status envelope with populated sharing")
    func statusNonEmptySharing() throws {
        let json = """
        {
          "id": "req-2",
          "ok": true,
          "result": {
            "bridge_version": "0.1.0",
            "nicotine_version": "3.3.4",
            "connected": true,
            "login_status": "online",
            "username": "bob",
            "sharing": {
              "initialized": true,
              "rescanning": false,
              "shared_files": 42,
              "shared_folders": 5
            },
            "default_download_dir": "/Users/bob/Music"
          }
        }
        """

        let status = try SoulseekBridgeResponseParser.decode(SoulseekStatus.self, from: Data(json.utf8))
        #expect(status.sharing.sharedFiles == 42)
        #expect(status.sharing.sharedFolders == 5)
        #expect(status.sharing.isEmpty == false)
    }

    @Test("Decodes search_results envelope with full and partial FLAC attributes")
    func searchResultsFullAndPartial() throws {
        let json = """
        {
          "id": "req-3",
          "ok": true,
          "result": {
            "token": 77,
            "total": 2,
            "next_offset": 2,
            "results": [
              {
                "username": "lossless_peer",
                "free_slots": true,
                "upload_speed": 2500000,
                "queue_length": 0,
                "virtual_path": "@@music\\\\Boards of Canada\\\\Music Has the Right to Children\\\\01 Wildlife Analysis.flac",
                "size": 45678901,
                "bitrate": 2800,
                "duration": 240,
                "vbr": false,
                "sample_rate": 96000,
                "bit_depth": 24,
                "locked": false
              },
              {
                "username": "partial_peer",
                "free_slots": false,
                "upload_speed": 500000,
                "queue_length": 3,
                "virtual_path": "@@music\\\\Boards of Canada\\\\Geogaddi\\\\01 Ready Lets Go.flac",
                "size": 12345678,
                "locked": true
              }
            ]
          }
        }
        """

        let page = try SoulseekBridgeResponseParser.decode(SoulseekSearchPage.self, from: Data(json.utf8))
        #expect(page.token == 77)
        #expect(page.total == 2)
        #expect(page.nextOffset == 2)
        #expect(page.results.count == 2)

        let full = page.results[0]
        #expect(full.bitDepth == 24)
        #expect(full.sampleRate == 96000)
        #expect(full.bitrate == 2800)
        #expect(full.duration == 240)
        #expect(full.vbr == false)
        #expect(full.isFLAC == true)
        #expect(full.locked == false)

        let partial = page.results[1]
        #expect(partial.bitDepth == nil)
        #expect(partial.sampleRate == nil)
        #expect(partial.bitrate == nil)
        #expect(partial.duration == nil)
        #expect(partial.vbr == nil)
        #expect(partial.locked == true)
        #expect(partial.freeSlots == false)
    }

    @Test("Decodes transfers envelope with all fields")
    func transfersEnvelope() throws {
        let json = """
        {
          "id": "req-4",
          "ok": true,
          "result": {
            "transfers": [
              {
                "key": "peer_a|@@flac\\\\Artist\\\\Album\\\\01 Track.flac",
                "username": "peer_a",
                "virtual_path": "@@flac\\\\Artist\\\\Album\\\\01 Track.flac",
                "folder_path": "@@flac\\\\Artist\\\\Album",
                "status": "Transferring",
                "size": 40000000,
                "transferred_bytes": 20000000,
                "progress": 0.5,
                "speed": 1024000,
                "time_left": 20,
                "queue_position": 2,
                "local_path": "/Users/test/Music/Artist/Album/01 Track.flac"
              }
            ]
          }
        }
        """

        let transfers = try SoulseekBridgeResponseParser.decodeTransfers(from: Data(json.utf8))
        #expect(transfers.count == 1)
        let transfer = transfers[0]
        #expect(transfer.username == "peer_a")
        #expect(transfer.status == .transferring)
        #expect(transfer.queuePosition == 2)
        #expect(transfer.localPath == "/Users/test/Music/Artist/Album/01 Track.flac")
        #expect(transfer.progress == 0.5)
        #expect(transfer.transferredBytes == 20_000_000)
        #expect(transfer.size == 40_000_000)
    }

    @Test("Throws bridgeError for error envelope")
    func errorEnvelopeThrows() {
        let json = #"{"id":"req-5","ok":false,"error":"Not connected to Soulseek"}"#

        #expect(throws: SoulseekBridgeResponseParseError.bridgeError("Not connected to Soulseek")) {
            _ = try SoulseekBridgeResponseParser.decode(SoulseekStatus.self, from: Data(json.utf8))
        }
        #expect(throws: SoulseekBridgeResponseParseError.bridgeError("Not connected to Soulseek")) {
            try SoulseekBridgeResponseParser.decodeAck(from: Data(json.utf8))
        }
    }

    @Test("Throws invalidEnvelope for malformed JSON")
    func malformedJSONThrows() {
        let bad = Data("{not valid json".utf8)
        do {
            _ = try SoulseekBridgeResponseParser.decode(SoulseekStatus.self, from: bad)
            Issue.record("Expected invalidEnvelope error")
        } catch let error as SoulseekBridgeResponseParseError {
            if case .invalidEnvelope = error {
                // expected
            } else {
                Issue.record("Unexpected parse error: \(error)")
            }
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }
}

// MARK: - 2. Album Grouping & Filtering

@Suite("SoulseekResultGrouper & Filters")
struct SoulseekGroupingAndFilterTests {
    @Test("Groups by username and folderPath separately")
    func groupsByUserAndFolder() {
        let files = [
            makeFile(username: "user1", virtualPath: "@@lib\\Artist\\AlbumA\\01.flac"),
            makeFile(username: "user1", virtualPath: "@@lib\\Artist\\AlbumA\\02.flac"),
            makeFile(username: "user2", virtualPath: "@@lib\\Artist\\AlbumA\\01.flac"),
            makeFile(username: "user1", virtualPath: "@@lib\\Artist\\AlbumB\\01.flac")
        ]

        let albums = SoulseekResultGrouper.group(files, filters: SoulseekSearchFilters(flacOnly: true))
        #expect(albums.count == 3)

        let user1AlbumA = albums.first { $0.username == "user1" && $0.folderPath.hasSuffix("AlbumA") }
        let user2AlbumA = albums.first { $0.username == "user2" && $0.folderPath.hasSuffix("AlbumA") }
        let user1AlbumB = albums.first { $0.username == "user1" && $0.folderPath.hasSuffix("AlbumB") }

        #expect(user1AlbumA?.files.count == 2)
        #expect(user2AlbumA?.files.count == 1)
        #expect(user1AlbumB?.files.count == 1)
    }

    @Test("Deduplicates duplicate username and virtualPath entries")
    func deduplicatesFiles() {
        let path = "@@lib\\Artist\\Album\\01 Track.flac"
        let files = [
            makeFile(username: "peer", virtualPath: path, size: 100),
            makeFile(username: "peer", virtualPath: path, size: 100),
            makeFile(username: "peer", virtualPath: "@@lib\\Artist\\Album\\02 Track.flac", size: 200)
        ]

        let albums = SoulseekResultGrouper.group(files, filters: SoulseekSearchFilters())
        #expect(albums.count == 1)
        #expect(albums[0].files.count == 2)
        #expect(albums[0].totalSize == 300)
    }

    @Test("Filters flacOnly, minBitDepth, minSampleRate, freeSlotOnly, and hideLocked")
    func appliesFilters() {
        let files = [
            makeFile(username: "p1", freeSlots: true, virtualPath: "@@a\\Art\\Alb\\hi.flac", sampleRate: 96_000, bitDepth: 24),
            makeFile(username: "p2", freeSlots: true, virtualPath: "@@a\\Art\\Alb\\cd.flac", sampleRate: 44_100, bitDepth: 16),
            makeFile(username: "p3", freeSlots: true, virtualPath: "@@a\\Art\\Alb\\lossy.mp3", sampleRate: 44_100, bitDepth: 16),
            makeFile(username: "p4", freeSlots: true, virtualPath: "@@a\\Art\\Alb\\cover.jpg", sampleRate: nil, bitDepth: nil),
            makeFile(username: "p5", freeSlots: true, virtualPath: "@@a\\Art\\Alb\\sheet.cue", sampleRate: nil, bitDepth: nil),
            makeFile(username: "p6", freeSlots: false, virtualPath: "@@a\\Art\\Alb\\busy.flac", sampleRate: 96_000, bitDepth: 24),
            makeFile(username: "p7", freeSlots: true, virtualPath: "@@a\\Art\\Alb\\locked.flac", sampleRate: 96_000, bitDepth: 24, locked: true)
        ]

        // flacOnly excludes mp3, jpg, cue (and hideLocked defaults to true)
        let flacOnly = SoulseekResultGrouper.group(files, filters: SoulseekSearchFilters(flacOnly: true, hideLocked: true))
        #expect(Set(flacOnly.map(\.username)) == Set(["p1", "p2", "p6"]))

        // minBitDepth: 24 filters out 16-bit
        let hiBitDepth = SoulseekResultGrouper.group(files, filters: SoulseekSearchFilters(flacOnly: true, minBitDepth: 24, hideLocked: true))
        #expect(Set(hiBitDepth.map(\.username)) == Set(["p1", "p6"]))

        // minSampleRate: 96000 filters out 44.1kHz
        let hiRate = SoulseekResultGrouper.group(files, filters: SoulseekSearchFilters(flacOnly: true, minSampleRate: 96_000, hideLocked: true))
        #expect(Set(hiRate.map(\.username)) == Set(["p1", "p6"]))

        // freeSlotOnly excludes busy peer
        let freeOnly = SoulseekResultGrouper.group(files, filters: SoulseekSearchFilters(flacOnly: true, minBitDepth: 24, minSampleRate: 96_000, freeSlotOnly: true, hideLocked: true))
        #expect(freeOnly.map(\.username) == ["p1"])

        // hideLocked: false includes locked FLAC peer
        let includeLocked = SoulseekResultGrouper.group(files, filters: SoulseekSearchFilters(flacOnly: true, minBitDepth: 24, minSampleRate: 96_000, freeSlotOnly: true, hideLocked: false))
        #expect(Set(includeLocked.map(\.username)) == Set(["p1", "p7"]))
    }

    @Test("Sorts albums deterministically by free slots, queue length, bit depth, and sample rate")
    func deterministicSorting() {
        let files = [
            // Busy, queue 0
            makeFile(username: "busy", freeSlots: false, queueLength: 0, virtualPath: "@@a\\Art\\Busy\\01.flac", sampleRate: 96_000, bitDepth: 24),
            // Free, queue 5
            makeFile(username: "free_q5", freeSlots: true, queueLength: 5, virtualPath: "@@a\\Art\\Q5\\01.flac", sampleRate: 96_000, bitDepth: 24),
            // Free, queue 1, 16/44.1
            makeFile(username: "free_q1_16", freeSlots: true, queueLength: 1, virtualPath: "@@a\\Art\\Q1_16\\01.flac", sampleRate: 44_100, bitDepth: 16),
            // Free, queue 1, 24/48
            makeFile(username: "free_q1_24_48", freeSlots: true, queueLength: 1, virtualPath: "@@a\\Art\\Q1_24_48\\01.flac", sampleRate: 48_000, bitDepth: 24),
            // Free, queue 1, 24/96
            makeFile(username: "free_q1_24_96", freeSlots: true, queueLength: 1, virtualPath: "@@a\\Art\\Q1_24_96\\01.flac", sampleRate: 96_000, bitDepth: 24)
        ]

        let sorted = SoulseekResultGrouper.group(files, filters: SoulseekSearchFilters())
        #expect(sorted.map(\.username) == [
            "free_q1_24_96",
            "free_q1_24_48",
            "free_q1_16",
            "free_q5",
            "busy"
        ])
    }

    @Test("Formats formatBadge and strips @@ prefix in displayFolderName")
    func formatBadgeAndDisplayFolderName() {
        let hiRes = SoulseekAlbumResult(
            username: "p1",
            folderPath: "@@share\\Music\\Aphex Twin\\Syro",
            files: [makeFile(virtualPath: "@@share\\Music\\Aphex Twin\\Syro\\01.flac", sampleRate: 96_000, bitDepth: 24)]
        )
        #expect(hiRes.formatBadge == "FLAC · 24bit/96kHz")
        #expect(hiRes.displayFolderName == "Aphex Twin / Syro")

        let cd = SoulseekAlbumResult(
            username: "p2",
            folderPath: "@@music\\Selected Ambient Works",
            files: [makeFile(virtualPath: "@@music\\Selected Ambient Works\\01.flac", sampleRate: 44_100, bitDepth: 16)]
        )
        #expect(cd.formatBadge == "FLAC · 16bit/44.1kHz")
        #expect(cd.displayFolderName == "Selected Ambient Works")

        let plain = SoulseekAlbumResult(
            username: "p3",
            folderPath: "Artist/Album",
            files: [makeFile(virtualPath: "Artist/Album/01.flac", sampleRate: nil, bitDepth: nil)]
        )
        #expect(plain.formatBadge == "FLAC")
        #expect(plain.displayFolderName == "Artist / Album")
    }
}

// MARK: - 3. Transfer Status Mapping & Grouping

@Suite("SoulseekTransferStatus & Grouping")
struct SoulseekTransferTests {
    @Test("Maps known and unknown raw status strings")
    func statusMapping() {
        #expect(SoulseekTransferStatus(rawStatus: "Queued") == .queued)
        #expect(SoulseekTransferStatus(rawStatus: "Getting status") == .gettingStatus)
        #expect(SoulseekTransferStatus(rawStatus: "Transferring") == .transferring)
        #expect(SoulseekTransferStatus(rawStatus: "Paused") == .paused)
        #expect(SoulseekTransferStatus(rawStatus: "Finished") == .finished)
        #expect(SoulseekTransferStatus(rawStatus: "User logged off") == .userLoggedOff)
        #expect(SoulseekTransferStatus(rawStatus: "Connection closed") == .failed("Connection closed"))
        #expect(SoulseekTransferStatus(rawStatus: "Upload denied") == .failed("Upload denied"))
    }

    @Test("Groups transfers by album folder and computes aggregate metrics")
    func transferGroupingAndMetrics() {
        let transfers = [
            makeTransfer(
                key: "t1",
                username: "peer_a",
                virtualPath: "@@flac\\Artist\\Album\\01.flac",
                folderPath: "@@flac\\Artist\\Album",
                statusRaw: "Finished",
                size: 1000,
                transferredBytes: 1000,
                progress: 1.0,
                speed: 0,
                queuePosition: 0
            ),
            makeTransfer(
                key: "t2",
                username: "peer_a",
                virtualPath: "@@flac\\Artist\\Album\\02.flac",
                folderPath: "@@flac\\Artist\\Album",
                statusRaw: "Transferring",
                size: 1000,
                transferredBytes: 500,
                progress: 0.5,
                speed: 2048,
                queuePosition: 0
            ),
            makeTransfer(
                key: "t3",
                username: "peer_a",
                virtualPath: "@@flac\\Artist\\Album\\03.flac",
                folderPath: "@@flac\\Artist\\Album",
                statusRaw: "Queued",
                size: 2000,
                transferredBytes: 0,
                progress: 0.0,
                speed: 9999, // ignored because not transferring
                queuePosition: 4
            ),
            makeTransfer(
                key: "t4",
                username: "peer_b",
                virtualPath: "@@flac\\Other\\Done\\01.flac",
                folderPath: "@@flac\\Other\\Done",
                statusRaw: "Finished",
                size: 500,
                transferredBytes: 500,
                progress: 1.0,
                speed: 0,
                queuePosition: 0
            )
        ]

        let groups = SoulseekTransferGroup.group(transfers)
        #expect(groups.count == 2)

        // Active group sorted before finished group.
        let active = groups[0]
        #expect(active.username == "peer_a")
        #expect(active.displayTitle == "Artist / Album")
        #expect(active.completedCount == 1)
        #expect(active.activeCount == 2)
        #expect(active.allFinished == false)
        #expect(active.minQueuePosition == 4)
        #expect(active.totalSize == 4000)
        #expect(active.transferredBytes == 1500)
        #expect(active.progress == 0.375)
        #expect(active.totalSpeed == 2048)

        let finished = groups[1]
        #expect(finished.username == "peer_b")
        #expect(finished.completedCount == 1)
        #expect(finished.activeCount == 0)
        #expect(finished.allFinished == true)
        #expect(finished.progress == 1.0)
        #expect(finished.minQueuePosition == 0)
    }
}

// MARK: - 4. Store State Machine

@Suite("SoulseekStore State Machine")
@MainActor
struct SoulseekStoreTests {
    @Test("Detects all engine states accurately")
    func engineStateDetection() async {
        let client = MockSoulseekBridgeClient()
        let store = SoulseekStore(client: client, rescanDebounceNanoseconds: 20_000_000)

        // .connected
        let onlineStatus = makeStatus(connected: true, loginStatus: "online", sharedFiles: 12)
        client.statusResult = .success(onlineStatus)
        await store.refreshStatus()
        #expect(store.engineState == .connected(onlineStatus))

        // .offline
        let offlineStatus = makeStatus(connected: false, loginStatus: "disconnected", sharedFiles: 12)
        client.statusResult = .success(offlineStatus)
        await store.refreshStatus()
        #expect(store.engineState == .offline(offlineStatus))

        // .pluginNotEnabled (socketNotFound + process running)
        client.statusResult = .failure(SoulseekBridgeError.socketNotFound)
        client.isProcessRunning = true
        await store.refreshStatus()
        #expect(store.engineState == .pluginNotEnabled)

        // .notRunning(isInstalled: true)
        client.isProcessRunning = false
        client.isInstalled = true
        await store.refreshStatus()
        #expect(store.engineState == .notRunning(isInstalled: true))

        // .notRunning(isInstalled: false)
        client.isInstalled = false
        await store.refreshStatus()
        #expect(store.engineState == .notRunning(isInstalled: false))
    }

    @Test("downloadAlbum forwards library folder path and file specs and records queuedAlbumIDs")
    func downloadAlbumForwardsSpecs() async {
        let client = MockSoulseekBridgeClient()
        let libraryURL = URL(fileURLWithPath: "/Users/test/Music/HushLibrary")
        let store = SoulseekStore(
            client: client,
            libraryFolderProvider: { libraryURL },
            rescanDebounceNanoseconds: 20_000_000
        )

        let f1 = makeFile(username: "peer_a", virtualPath: "@@lib\\Artist\\Album\\01.flac", size: 1000)
        let f2 = makeFile(username: "peer_a", virtualPath: "@@lib\\Artist\\Album\\02.flac", size: 2000)
        let album = SoulseekAlbumResult(username: "peer_a", folderPath: "@@lib\\Artist\\Album", files: [f1, f2])

        await store.downloadAlbum(album)

        #expect(store.queuedAlbumIDs.contains(album.id))
        #expect(client.downloadFolderCalls.count == 1)
        let call = client.downloadFolderCalls[0]
        #expect(call.username == "peer_a")
        #expect(call.folderPath == "@@lib\\Artist\\Album")
        #expect(call.destinationDir == libraryURL.standardizedFileURL.path)
        #expect(call.files == [
            SoulseekFolderFileSpec(virtualPath: f1.virtualPath, size: 1000),
            SoulseekFolderFileSpec(virtualPath: f2.virtualPath, size: 2000)
        ])
    }

    @Test("Triggers library rescan only when a new transfer transitions to finished")
    func autoRescanTrigger() async throws {
        let client = MockSoulseekBridgeClient()
        var rescanCount = 0
        let store = SoulseekStore(
            client: client,
            onLibraryRescanNeeded: {
                rescanCount += 1
            },
            rescanDebounceNanoseconds: 20_000_000
        )

        let alreadyFinished = makeTransfer(
            key: "done_1",
            virtualPath: "@@lib\\Art\\Alb\\01.flac",
            statusRaw: "Finished",
            size: 100,
            transferredBytes: 100,
            progress: 1.0
        )
        let inProgress = makeTransfer(
            key: "active_2",
            virtualPath: "@@lib\\Art\\Alb\\02.flac",
            statusRaw: "Transferring",
            size: 100,
            transferredBytes: 50,
            progress: 0.5
        )

        // Initial load seeds finished keys -> MUST NOT trigger rescan.
        client.transfers = [alreadyFinished, inProgress]
        await store.refreshTransfers()
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(rescanCount == 0)
        #expect(store.librarySyncNotice == nil)

        // Subsequent refresh where active_2 transitions to Finished -> MUST trigger rescan.
        let newlyFinished = makeTransfer(
            key: "active_2",
            virtualPath: "@@lib\\Art\\Alb\\02.flac",
            statusRaw: "Finished",
            size: 100,
            transferredBytes: 100,
            progress: 1.0
        )
        client.transfers = [alreadyFinished, newlyFinished]
        await store.refreshTransfers()
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(rescanCount == 1)
        #expect(store.librarySyncNotice != nil)

        // Repeating the same finished snapshot MUST NOT trigger another rescan.
        await store.refreshTransfers()
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(rescanCount == 1)
    }

    @Test("Forwards pause, retry, cancel, and clearFinished to bridge client")
    func transferActionsForwardToClient() async {
        let client = MockSoulseekBridgeClient()
        let store = SoulseekStore(client: client, rescanDebounceNanoseconds: 20_000_000)

        let transfer = makeTransfer(
            key: "t1",
            username: "peer_z",
            virtualPath: "@@lib\\Artist\\Album\\01.flac",
            statusRaw: "Transferring"
        )

        await store.pauseTransfer(transfer)
        await store.retryTransfer(transfer)
        await store.cancelTransfer(transfer)
        await store.clearFinished()

        let expectedCall = MockSoulseekBridgeClient.TransferActionCall(
            username: "peer_z",
            virtualPath: "@@lib\\Artist\\Album\\01.flac"
        )
        #expect(client.pausedCalls == [expectedCall])
        #expect(client.retriedCalls == [expectedCall])
        #expect(client.cancelledCalls == [expectedCall])
        #expect(client.clearFinishedCount == 1)
    }

    @Test("Wishlist add and remove update wishlistItems")
    func wishlistAddAndRemove() async {
        let client = MockSoulseekBridgeClient()
        let store = SoulseekStore(client: client, rescanDebounceNanoseconds: 20_000_000)

        store.newWishText = "Burial Untrue FLAC"
        await store.addWish("Burial Untrue FLAC")
        #expect(store.wishlistItems == ["Burial Untrue FLAC"])
        #expect(store.wishlistIntervalSeconds == 7200)
        #expect(store.newWishText == "")
        #expect(client.addedWishes == ["Burial Untrue FLAC"])

        await store.removeWish("Burial Untrue FLAC")
        #expect(store.wishlistItems.isEmpty)
        #expect(client.removedWishes == ["Burial Untrue FLAC"])
    }
}
