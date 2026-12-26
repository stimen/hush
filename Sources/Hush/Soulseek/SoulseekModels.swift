import Foundation

// MARK: - Bridge Status

public struct SoulseekSharingStatus: Equatable, Sendable, Decodable {
    public let initialized: Bool
    public let rescanning: Bool
    public let sharedFiles: Int
    public let sharedFolders: Int

    public var isEmpty: Bool {
        initialized && !rescanning && sharedFiles == 0
    }

    public init(
        initialized: Bool,
        rescanning: Bool,
        sharedFiles: Int,
        sharedFolders: Int
    ) {
        self.initialized = initialized
        self.rescanning = rescanning
        self.sharedFiles = sharedFiles
        self.sharedFolders = sharedFolders
    }

    private enum CodingKeys: String, CodingKey {
        case initialized
        case rescanning
        case sharedFiles = "shared_files"
        case sharedFolders = "shared_folders"
    }
}

public struct SoulseekStatus: Equatable, Sendable, Decodable {
    public let bridgeVersion: String
    public let nicotineVersion: String
    public let connected: Bool
    public let loginStatus: String
    public let username: String
    public let sharing: SoulseekSharingStatus
    public let defaultDownloadDir: String

    public init(
        bridgeVersion: String,
        nicotineVersion: String,
        connected: Bool,
        loginStatus: String,
        username: String,
        sharing: SoulseekSharingStatus,
        defaultDownloadDir: String
    ) {
        self.bridgeVersion = bridgeVersion
        self.nicotineVersion = nicotineVersion
        self.connected = connected
        self.loginStatus = loginStatus
        self.username = username
        self.sharing = sharing
        self.defaultDownloadDir = defaultDownloadDir
    }

    private enum CodingKeys: String, CodingKey {
        case bridgeVersion = "bridge_version"
        case nicotineVersion = "nicotine_version"
        case connected
        case loginStatus = "login_status"
        case username
        case sharing
        case defaultDownloadDir = "default_download_dir"
    }
}

public enum SoulseekEngineState: Equatable, Sendable {
    case checking
    case connected(SoulseekStatus)
    case offline(SoulseekStatus)
    case pluginNotEnabled
    case notRunning(isInstalled: Bool)
    case error(String)
}

// MARK: - Search

public struct SoulseekSearchToken: Equatable, Sendable, Decodable {
    public let token: Int
    public let query: String
    public let transmitted: String

    public init(token: Int, query: String, transmitted: String) {
        self.token = token
        self.query = query
        self.transmitted = transmitted
    }
}

public struct SoulseekSearchFile: Identifiable, Equatable, Sendable, Decodable {
    public let username: String
    public let freeSlots: Bool
    public let uploadSpeed: Int
    public let queueLength: Int
    public let virtualPath: String
    public let size: Int64
    public let bitrate: Int?
    public let duration: Int?
    public let vbr: Bool?
    public let sampleRate: Int?
    public let bitDepth: Int?
    public let locked: Bool

    public var id: String { "\(username)|\(virtualPath)" }

    public var folderPath: String {
        SoulseekPathHelpers.parentDirectory(of: virtualPath)
    }

    public var fileName: String {
        SoulseekPathHelpers.lastComponent(of: virtualPath)
    }

    public var fileExtension: String {
        let name = fileName
        guard let dotIndex = name.lastIndex(of: "."), dotIndex < name.index(before: name.endIndex) else {
            return ""
        }
        return name[name.index(after: dotIndex)...].lowercased()
    }

    public var isFLAC: Bool {
        fileExtension == "flac"
    }

    public var isAudioFile: Bool {
        SoulseekSearchFile.audioExtensions.contains(fileExtension)
    }

    private static let audioExtensions: Set<String> = [
        "flac", "wav", "aiff", "aif", "alac", "m4a",
        "mp3", "ogg", "opus", "ape", "wv", "dsf", "dff"
    ]

    public init(
        username: String,
        freeSlots: Bool,
        uploadSpeed: Int,
        queueLength: Int,
        virtualPath: String,
        size: Int64,
        bitrate: Int? = nil,
        duration: Int? = nil,
        vbr: Bool? = nil,
        sampleRate: Int? = nil,
        bitDepth: Int? = nil,
        locked: Bool = false
    ) {
        self.username = username
        self.freeSlots = freeSlots
        self.uploadSpeed = uploadSpeed
        self.queueLength = queueLength
        self.virtualPath = virtualPath
        self.size = size
        self.bitrate = bitrate
        self.duration = duration
        self.vbr = vbr
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.locked = locked
    }

    private enum CodingKeys: String, CodingKey {
        case username
        case freeSlots = "free_slots"
        case uploadSpeed = "upload_speed"
        case queueLength = "queue_length"
        case virtualPath = "virtual_path"
        case size
        case bitrate
        case duration
        case vbr
        case sampleRate = "sample_rate"
        case bitDepth = "bit_depth"
        case locked
    }
}

public struct SoulseekSearchPage: Equatable, Sendable, Decodable {
    public let token: Int
    public let total: Int
    public let nextOffset: Int
    public let results: [SoulseekSearchFile]

    public init(
        token: Int,
        total: Int,
        nextOffset: Int,
        results: [SoulseekSearchFile]
    ) {
        self.token = token
        self.total = total
        self.nextOffset = nextOffset
        self.results = results
    }

    private enum CodingKeys: String, CodingKey {
        case token
        case total
        case nextOffset = "next_offset"
        case results
    }
}

public struct SoulseekSearchFilters: Equatable, Sendable {
    public var flacOnly: Bool = true
    public var minBitDepth: Int? = nil
    public var minSampleRate: Int? = nil
    public var freeSlotOnly: Bool = false
    public var hideLocked: Bool = true

    public init(
        flacOnly: Bool = true,
        minBitDepth: Int? = nil,
        minSampleRate: Int? = nil,
        freeSlotOnly: Bool = false,
        hideLocked: Bool = true
    ) {
        self.flacOnly = flacOnly
        self.minBitDepth = minBitDepth
        self.minSampleRate = minSampleRate
        self.freeSlotOnly = freeSlotOnly
        self.hideLocked = hideLocked
    }

    public func matches(_ file: SoulseekSearchFile) -> Bool {
        if !file.isAudioFile {
            return false
        }
        if flacOnly && !file.isFLAC {
            return false
        }
        if hideLocked && file.locked {
            return false
        }
        if freeSlotOnly && !file.freeSlots {
            return false
        }
        if let minBitDepth {
            guard let depth = file.bitDepth, depth >= minBitDepth else {
                return false
            }
        }
        if let minSampleRate {
            guard let rate = file.sampleRate, rate >= minSampleRate else {
                return false
            }
        }
        return true
    }
}

// MARK: - Album Grouping

public struct SoulseekAlbumResult: Identifiable, Equatable, Sendable {
    public let id: String
    public let username: String
    public let folderPath: String
    public let displayFolderName: String
    public let files: [SoulseekSearchFile]
    public let totalSize: Int64
    public let freeSlots: Bool
    public let uploadSpeed: Int
    public let queueLength: Int
    public let maxBitDepth: Int?
    public let maxSampleRate: Int?
    public let dominantBitrate: Int?
    public let hasFLAC: Bool
    public let isLocked: Bool

    public var formatBadge: String {
        if hasFLAC {
            var specParts: [String] = []
            if let depth = maxBitDepth, depth > 0 {
                specParts.append("\(depth)bit")
            }
            if let rate = maxSampleRate, rate > 0 {
                specParts.append(SoulseekFormatHelpers.formatSampleRate(rate))
            }
            if specParts.isEmpty {
                return "FLAC"
            }
            return "FLAC · \(specParts.joined(separator: "/"))"
        }

        if let dominantBitrate, dominantBitrate > 0 {
            return "\(dominantBitrate) kbps"
        }

        let extensions = Set(files.map(\.fileExtension).filter { !$0.isEmpty })
        if extensions.count == 1, let only = extensions.first {
            return only.uppercased()
        }
        return "Audio"
    }

    public init(
        username: String,
        folderPath: String,
        files: [SoulseekSearchFile]
    ) {
        let sortedFiles = files.sorted {
            $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending
        }
        self.id = "\(username)|\(folderPath)"
        self.username = username
        self.folderPath = folderPath
        self.displayFolderName = SoulseekPathHelpers.displayFolderName(for: folderPath)
        self.files = sortedFiles
        self.totalSize = sortedFiles.reduce(0) { $0 + max(0, $1.size) }
        self.freeSlots = sortedFiles.contains(where: \.freeSlots)
        self.uploadSpeed = sortedFiles.map(\.uploadSpeed).max() ?? 0
        self.queueLength = sortedFiles.map(\.queueLength).min() ?? 0
        self.maxBitDepth = sortedFiles.compactMap(\.bitDepth).max()
        self.maxSampleRate = sortedFiles.compactMap(\.sampleRate).max()
        self.hasFLAC = sortedFiles.contains(where: \.isFLAC)
        self.isLocked = !sortedFiles.isEmpty && sortedFiles.allSatisfy(\.locked)

        let bitrates = sortedFiles.compactMap(\.bitrate).filter { $0 > 0 }
        if !bitrates.isEmpty {
            var counts: [Int: Int] = [:]
            for rate in bitrates {
                counts[rate, default: 0] += 1
            }
            self.dominantBitrate = counts.max { lhs, rhs in
                if lhs.value != rhs.value {
                    return lhs.value < rhs.value
                }
                return lhs.key < rhs.key
            }?.key
        } else {
            self.dominantBitrate = nil
        }
    }
}

public enum SoulseekResultGrouper {
    public static func group(
        _ files: [SoulseekSearchFile],
        filters: SoulseekSearchFilters
    ) -> [SoulseekAlbumResult] {
        var seenFileIDs: Set<String> = []
        var grouped: [String: (username: String, folderPath: String, files: [SoulseekSearchFile])] = [:]

        for file in files {
            guard seenFileIDs.insert(file.id).inserted else { continue }
            guard filters.matches(file) else { continue }

            let folder = file.folderPath
            let key = "\(file.username)|\(folder)"
            if var existing = grouped[key] {
                existing.files.append(file)
                grouped[key] = existing
            } else {
                grouped[key] = (file.username, folder, [file])
            }
        }

        let albums = grouped.values.map {
            SoulseekAlbumResult(username: $0.username, folderPath: $0.folderPath, files: $0.files)
        }

        return albums.sorted { lhs, rhs in
            if lhs.freeSlots != rhs.freeSlots {
                return lhs.freeSlots && !rhs.freeSlots
            }
            if lhs.queueLength != rhs.queueLength {
                return lhs.queueLength < rhs.queueLength
            }
            let lhsDepth = lhs.maxBitDepth ?? 0
            let rhsDepth = rhs.maxBitDepth ?? 0
            if lhsDepth != rhsDepth {
                return lhsDepth > rhsDepth
            }
            let lhsRate = lhs.maxSampleRate ?? 0
            let rhsRate = rhs.maxSampleRate ?? 0
            if lhsRate != rhsRate {
                return lhsRate > rhsRate
            }
            if lhs.files.count != rhs.files.count {
                return lhs.files.count > rhs.files.count
            }
            if lhs.uploadSpeed != rhs.uploadSpeed {
                return lhs.uploadSpeed > rhs.uploadSpeed
            }
            return lhs.displayFolderName.localizedStandardCompare(rhs.displayFolderName) == .orderedAscending
        }
    }
}

// MARK: - Transfers

public enum SoulseekTransferStatus: Equatable, Sendable {
    case queued
    case gettingStatus
    case transferring
    case paused
    case finished
    case userLoggedOff
    case failed(String)

    public init(rawStatus: String) {
        switch rawStatus {
        case "Queued":
            self = .queued
        case "Getting status":
            self = .gettingStatus
        case "Transferring":
            self = .transferring
        case "Paused":
            self = .paused
        case "Finished":
            self = .finished
        case "User logged off":
            self = .userLoggedOff
        default:
            self = .failed(rawStatus)
        }
    }

    public var isFinished: Bool {
        if case .finished = self {
            return true
        }
        return false
    }

    public var isActive: Bool {
        switch self {
        case .queued, .gettingStatus, .transferring:
            return true
        case .paused, .finished, .userLoggedOff, .failed:
            return false
        }
    }

    public var displayLabel: String {
        switch self {
        case .queued:
            return "Queued"
        case .gettingStatus:
            return "Connecting"
        case .transferring:
            return "Downloading"
        case .paused:
            return "Paused"
        case .finished:
            return "Finished"
        case .userLoggedOff:
            return "Peer Offline"
        case .failed(let reason):
            return reason.isEmpty ? "Failed" : reason
        }
    }
}

public struct SoulseekTransfer: Identifiable, Equatable, Sendable, Decodable {
    public let key: String
    public let username: String
    public let virtualPath: String
    public let folderPath: String?
    public let statusRaw: String
    public let size: Int64
    public let transferredBytes: Int64
    public let progress: Double
    public let speed: Int64
    public let timeLeft: Int
    public let queuePosition: Int
    public let localPath: String?

    public var id: String { key }

    public var status: SoulseekTransferStatus {
        SoulseekTransferStatus(rawStatus: statusRaw)
    }

    public var fileName: String {
        SoulseekPathHelpers.lastComponent(of: virtualPath)
    }

    public var groupKey: String {
        let folder = folderPath?.isEmpty == false
            ? folderPath!
            : SoulseekPathHelpers.parentDirectory(of: virtualPath)
        return "\(username)|\(folder)"
    }

    public init(
        key: String,
        username: String,
        virtualPath: String,
        folderPath: String? = nil,
        statusRaw: String,
        size: Int64,
        transferredBytes: Int64,
        progress: Double,
        speed: Int64,
        timeLeft: Int,
        queuePosition: Int,
        localPath: String? = nil
    ) {
        self.key = key
        self.username = username
        self.virtualPath = virtualPath
        self.folderPath = folderPath
        self.statusRaw = statusRaw
        self.size = size
        self.transferredBytes = transferredBytes
        self.progress = progress
        self.speed = speed
        self.timeLeft = timeLeft
        self.queuePosition = queuePosition
        self.localPath = localPath
    }

    private enum CodingKeys: String, CodingKey {
        case key
        case username
        case virtualPath = "virtual_path"
        case folderPath = "folder_path"
        case statusRaw = "status"
        case size
        case transferredBytes = "transferred_bytes"
        case progress
        case speed
        case timeLeft = "time_left"
        case queuePosition = "queue_position"
        case localPath = "local_path"
    }
}

public struct SoulseekTransferGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let username: String
    public let displayTitle: String
    public let folderPath: String
    public let transfers: [SoulseekTransfer]
    public let totalSize: Int64
    public let transferredBytes: Int64
    public let progress: Double
    public let totalSpeed: Int64
    public let completedCount: Int
    public let activeCount: Int
    public let minQueuePosition: Int
    public let allFinished: Bool

    public init(
        id: String,
        username: String,
        folderPath: String,
        transfers: [SoulseekTransfer]
    ) {
        let sorted = transfers.sorted {
            $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending
        }
        self.id = id
        self.username = username
        self.folderPath = folderPath
        self.displayTitle = SoulseekPathHelpers.displayFolderName(for: folderPath)
        self.transfers = sorted
        let total = sorted.reduce(Int64(0)) { $0 + max(0, $1.size) }
        let transferred = sorted.reduce(Int64(0)) { $0 + max(0, $1.transferredBytes) }
        self.totalSize = total
        self.transferredBytes = transferred
        let finished = sorted.filter { $0.status.isFinished }.count
        self.completedCount = finished
        self.activeCount = sorted.filter { $0.status.isActive }.count
        self.allFinished = !sorted.isEmpty && finished == sorted.count
        if allFinished {
            self.progress = 1.0
        } else if total > 0 {
            self.progress = min(1.0, max(0.0, Double(transferred) / Double(total)))
        } else if !sorted.isEmpty {
            let avg = sorted.reduce(0.0) { $0 + $1.progress } / Double(sorted.count)
            self.progress = min(1.0, max(0.0, avg))
        } else {
            self.progress = 0.0
        }
        self.totalSpeed = sorted.reduce(Int64(0)) { sum, item in
            item.status == .transferring ? sum + max(0, item.speed) : sum
        }
        let positiveQueues = sorted.map(\.queuePosition).filter { $0 > 0 }
        self.minQueuePosition = positiveQueues.min() ?? 0
    }

    public static func group(_ transfers: [SoulseekTransfer]) -> [SoulseekTransferGroup] {
        var buckets: [String: (username: String, folderPath: String, items: [SoulseekTransfer])] = [:]

        for transfer in transfers {
            let folder = transfer.folderPath?.isEmpty == false
                ? transfer.folderPath!
                : SoulseekPathHelpers.parentDirectory(of: transfer.virtualPath)
            let key = "\(transfer.username)|\(folder)"
            if var existing = buckets[key] {
                existing.items.append(transfer)
                buckets[key] = existing
            } else {
                buckets[key] = (transfer.username, folder, [transfer])
            }
        }

        let groups = buckets.map { key, value in
            SoulseekTransferGroup(
                id: key,
                username: value.username,
                folderPath: value.folderPath,
                transfers: value.items
            )
        }

        return groups.sorted { lhs, rhs in
            if lhs.allFinished != rhs.allFinished {
                return !lhs.allFinished && rhs.allFinished
            }
            if lhs.activeCount != rhs.activeCount {
                return lhs.activeCount > rhs.activeCount
            }
            if lhs.totalSpeed != rhs.totalSpeed {
                return lhs.totalSpeed > rhs.totalSpeed
            }
            return lhs.displayTitle.localizedStandardCompare(rhs.displayTitle) == .orderedAscending
        }
    }
}

// MARK: - Wishlist

public struct SoulseekWishlistSnapshot: Equatable, Sendable, Decodable {
    public let items: [String]
    public let interval: Int

    public init(items: [String], interval: Int) {
        self.items = items
        self.interval = interval
    }
}

// MARK: - NDJSON Response Parser

public enum SoulseekBridgeResponseParser {
    private struct Envelope<Payload: Decodable>: Decodable {
        let id: String?
        let ok: Bool
        let result: Payload?
        let error: String?
    }

    private struct TransfersPayload: Decodable {
        let transfers: [SoulseekTransfer]
    }

    public static func decode<T: Decodable>(
        _ type: T.Type,
        from lineData: Data
    ) throws -> T {
        let decoder = JSONDecoder()
        let envelope: Envelope<T>
        do {
            envelope = try decoder.decode(Envelope<T>.self, from: lineData)
        } catch {
            throw SoulseekBridgeResponseParseError.invalidEnvelope(error.localizedDescription)
        }

        if !envelope.ok {
            throw SoulseekBridgeResponseParseError.bridgeError(envelope.error ?? "Unknown bridge error")
        }

        guard let result = envelope.result else {
            throw SoulseekBridgeResponseParseError.missingResult
        }

        return result
    }

    public static func decodeAck(from lineData: Data) throws {
        struct EmptyResult: Decodable {}
        struct AckEnvelope: Decodable {
            let ok: Bool
            let error: String?
        }

        let decoder = JSONDecoder()
        let envelope: AckEnvelope
        do {
            envelope = try decoder.decode(AckEnvelope.self, from: lineData)
        } catch {
            throw SoulseekBridgeResponseParseError.invalidEnvelope(error.localizedDescription)
        }

        if !envelope.ok {
            throw SoulseekBridgeResponseParseError.bridgeError(envelope.error ?? "Unknown bridge error")
        }
    }

    public static func decodeTransfers(from lineData: Data) throws -> [SoulseekTransfer] {
        try decode(TransfersPayload.self, from: lineData).transfers
    }
}

public enum SoulseekBridgeResponseParseError: Error, LocalizedError, Equatable, Sendable {
    case invalidEnvelope(String)
    case missingResult
    case bridgeError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEnvelope(let detail):
            return "Invalid response from Soulseek bridge: \(detail)"
        case .missingResult:
            return "Soulseek bridge returned an empty result"
        case .bridgeError(let message):
            return message
        }
    }
}

// MARK: - Path & Format Helpers

enum SoulseekPathHelpers {
    static func parentDirectory(of path: String) -> String {
        guard let sepIndex = path.lastIndex(where: { $0 == "\\" || $0 == "/" }) else {
            return ""
        }
        if sepIndex == path.startIndex {
            return ""
        }
        return String(path[..<sepIndex])
    }

    static func lastComponent(of path: String) -> String {
        guard let sepIndex = path.lastIndex(where: { $0 == "\\" || $0 == "/" }) else {
            return path
        }
        let next = path.index(after: sepIndex)
        guard next < path.endIndex else {
            return ""
        }
        return String(path[next...])
    }

    static func displayFolderName(for folderPath: String) -> String {
        let rawSegments = folderPath
            .split(whereSeparator: { $0 == "\\" || $0 == "/" })
            .map(String.init)
            .filter { !$0.isEmpty }

        let cleaned: [String]
        if let first = rawSegments.first, first.hasPrefix("@@") {
            cleaned = Array(rawSegments.dropFirst())
        } else {
            cleaned = rawSegments
        }

        if cleaned.isEmpty {
            return folderPath.isEmpty ? "Downloads" : folderPath
        }
        if cleaned.count == 1 {
            return cleaned[0]
        }
        return cleaned.suffix(2).joined(separator: " / ")
    }
}

enum SoulseekFormatHelpers {
    static func formatSampleRate(_ hz: Int) -> String {
        if hz % 1000 == 0 {
            return "\(hz / 1000)kHz"
        }
        let khz = Double(hz) / 1000.0
        return String(format: "%.1fkHz", khz)
    }
}
