import Darwin
import Foundation

public enum SoulseekBridgeError: Error, LocalizedError, Equatable, Sendable {
    case socketNotFound
    case connectionFailed(String)
    case timeout
    case invalidResponse(String)
    case bridgeError(String)
    case nicotineNotInstalled
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .socketNotFound:
            return "Nicotine+ Hush Bridge socket was not found."
        case .connectionFailed(let message):
            return "Failed to connect to Soulseek bridge: \(message)"
        case .timeout:
            return "Timed out waiting for Soulseek bridge response."
        case .invalidResponse(let message):
            return "Invalid Soulseek bridge response: \(message)"
        case .bridgeError(let message):
            return message
        case .nicotineNotInstalled:
            return "Nicotine+ is not installed at /Applications/Nicotine+.app."
        case .launchFailed(let message):
            return "Failed to launch Nicotine+: \(message)"
        }
    }
}

public struct SoulseekFolderFileSpec: Equatable, Sendable, Encodable {
    public let virtualPath: String
    public let size: Int64

    public init(virtualPath: String, size: Int64) {
        self.virtualPath = virtualPath
        self.size = size
    }

    private enum CodingKeys: String, CodingKey {
        case virtualPath = "virtual_path"
        case size
    }
}

public protocol SoulseekBridgeClientProtocol: Sendable {
    func fetchStatus() async throws -> SoulseekStatus
    func startSearch(query: String) async throws -> SoulseekSearchToken
    func fetchSearchResults(token: Int, offset: Int, limit: Int) async throws -> SoulseekSearchPage
    func stopSearch(token: Int) async throws
    func downloadFile(username: String, virtualPath: String, destinationDir: String?, size: Int64) async throws
    func downloadFolder(username: String, folderPath: String, destinationDir: String?, files: [SoulseekFolderFileSpec]) async throws
    func fetchTransfers(activeOnly: Bool) async throws -> [SoulseekTransfer]
    func pauseDownload(username: String, virtualPath: String) async throws
    func retryDownload(username: String, virtualPath: String) async throws
    func cancelDownload(username: String, virtualPath: String) async throws
    func clearFinished() async throws
    func fetchWishlist() async throws -> SoulseekWishlistSnapshot
    func addWish(query: String) async throws -> SoulseekWishlistSnapshot
    func removeWish(query: String) async throws -> SoulseekWishlistSnapshot
    func isNicotineProcessRunning() async -> Bool
    func isNicotineInstalled() -> Bool
    func launchNicotineHeadless() async throws
}

public final class UnixSocketSoulseekBridgeClient: SoulseekBridgeClientProtocol, Sendable {
    public static let defaultSocketPath: String = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/nicotine/hush_bridge.sock")
            .path
    }()

    public static let defaultNicotineAppPath = "/Applications/Nicotine+.app/Contents/MacOS/Nicotine+"

    public let socketPath: String
    public let nicotineAppPath: String
    public let timeoutSeconds: TimeInterval

    public init(
        socketPath: String = UnixSocketSoulseekBridgeClient.defaultSocketPath,
        nicotineAppPath: String = UnixSocketSoulseekBridgeClient.defaultNicotineAppPath,
        timeoutSeconds: TimeInterval = 5.0
    ) {
        self.socketPath = socketPath
        self.nicotineAppPath = nicotineAppPath
        self.timeoutSeconds = max(0.5, timeoutSeconds)
    }

    // MARK: - Bridge RPCs

    public func fetchStatus() async throws -> SoulseekStatus {
        let data = try await sendRequest(method: "status", params: [:])
        return try decode(SoulseekStatus.self, from: data)
    }

    public func startSearch(query: String) async throws -> SoulseekSearchToken {
        let data = try await sendRequest(method: "search", params: ["query": query])
        return try decode(SoulseekSearchToken.self, from: data)
    }

    public func fetchSearchResults(token: Int, offset: Int, limit: Int) async throws -> SoulseekSearchPage {
        let data = try await sendRequest(
            method: "search_results",
            params: [
                "token": token,
                "offset": offset,
                "limit": limit
            ]
        )
        return try decode(SoulseekSearchPage.self, from: data)
    }

    public func stopSearch(token: Int) async throws {
        let data = try await sendRequest(method: "stop_search", params: ["token": token])
        try decodeAck(from: data)
    }

    public func downloadFile(
        username: String,
        virtualPath: String,
        destinationDir: String?,
        size: Int64
    ) async throws {
        var params: [String: Any] = [
            "username": username,
            "virtual_path": virtualPath,
            "size": size
        ]
        if let destinationDir, !destinationDir.isEmpty {
            params["destination_dir"] = destinationDir
        }
        let data = try await sendRequest(method: "download_file", params: params)
        try decodeAck(from: data)
    }

    public func downloadFolder(
        username: String,
        folderPath: String,
        destinationDir: String?,
        files: [SoulseekFolderFileSpec]
    ) async throws {
        var params: [String: Any] = [
            "username": username,
            "folder_path": folderPath
        ]
        if let destinationDir, !destinationDir.isEmpty {
            params["destination_dir"] = destinationDir
        }
        if !files.isEmpty {
            params["files"] = files.map { spec in
                [
                    "virtual_path": spec.virtualPath,
                    "size": spec.size
                ] as [String: Any]
            }
        }
        let data = try await sendRequest(method: "download_folder", params: params)
        try decodeAck(from: data)
    }

    public func fetchTransfers(activeOnly: Bool) async throws -> [SoulseekTransfer] {
        let data = try await sendRequest(
            method: "transfers",
            params: ["active_only": activeOnly]
        )
        do {
            return try SoulseekBridgeResponseParser.decodeTransfers(from: data)
        } catch let error as SoulseekBridgeResponseParseError {
            throw mapParseError(error)
        }
    }

    public func pauseDownload(username: String, virtualPath: String) async throws {
        let data = try await sendRequest(
            method: "pause_download",
            params: [
                "username": username,
                "virtual_path": virtualPath
            ]
        )
        try decodeAck(from: data)
    }

    public func retryDownload(username: String, virtualPath: String) async throws {
        let data = try await sendRequest(
            method: "retry_download",
            params: [
                "username": username,
                "virtual_path": virtualPath
            ]
        )
        try decodeAck(from: data)
    }

    public func cancelDownload(username: String, virtualPath: String) async throws {
        let data = try await sendRequest(
            method: "cancel_download",
            params: [
                "username": username,
                "virtual_path": virtualPath
            ]
        )
        try decodeAck(from: data)
    }

    public func clearFinished() async throws {
        let data = try await sendRequest(method: "clear_finished", params: [:])
        try decodeAck(from: data)
    }

    public func fetchWishlist() async throws -> SoulseekWishlistSnapshot {
        let data = try await sendRequest(method: "wishlist_list", params: [:])
        return try decode(SoulseekWishlistSnapshot.self, from: data)
    }

    public func addWish(query: String) async throws -> SoulseekWishlistSnapshot {
        let data = try await sendRequest(method: "wishlist_add", params: ["query": query])
        return try decode(SoulseekWishlistSnapshot.self, from: data)
    }

    public func removeWish(query: String) async throws -> SoulseekWishlistSnapshot {
        let data = try await sendRequest(method: "wishlist_remove", params: ["query": query])
        return try decode(SoulseekWishlistSnapshot.self, from: data)
    }

    // MARK: - Process Management

    public func isNicotineInstalled() -> Bool {
        FileManager.default.isExecutableFile(atPath: nicotineAppPath)
    }

    public func isNicotineProcessRunning() async -> Bool {
        await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
            process.arguments = ["-f", "Nicotine+.app/Contents/MacOS/Nicotine+"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                return process.terminationStatus == 0
            } catch {
                return false
            }
        }.value
    }

    public func launchNicotineHeadless() async throws {
        guard isNicotineInstalled() else {
            throw SoulseekBridgeError.nicotineNotInstalled
        }
        if await isNicotineProcessRunning() {
            return
        }

        let appPath = nicotineAppPath
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: appPath)
            process.arguments = ["--headless"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                throw SoulseekBridgeError.launchFailed(error.localizedDescription)
            }
        }.value
    }

    // MARK: - Decoding Helpers

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try SoulseekBridgeResponseParser.decode(type, from: data)
        } catch let error as SoulseekBridgeResponseParseError {
            throw mapParseError(error)
        }
    }

    private func decodeAck(from data: Data) throws {
        do {
            try SoulseekBridgeResponseParser.decodeAck(from: data)
        } catch let error as SoulseekBridgeResponseParseError {
            throw mapParseError(error)
        }
    }

    private func mapParseError(_ error: SoulseekBridgeResponseParseError) -> SoulseekBridgeError {
        switch error {
        case .bridgeError(let message):
            return .bridgeError(message)
        case .invalidEnvelope(let detail):
            return .invalidResponse(detail)
        case .missingResult:
            return .invalidResponse("Missing result payload")
        }
    }

    // MARK: - Unix Domain Socket Transport

    private func sendRequest(method: String, params: [String: Any]) async throws -> Data {
        let requestID = UUID().uuidString
        let payload: [String: Any] = [
            "id": requestID,
            "method": method,
            "params": params
        ]
        var encoded = try JSONSerialization.data(withJSONObject: payload, options: [])
        encoded.append(0x0A) // '\n'

        let path = socketPath
        let timeout = timeoutSeconds
        return try await Task.detached(priority: .userInitiated) {
            try Self.performSocketRoundTrip(socketPath: path, payload: encoded, timeoutSeconds: timeout)
        }.value
    }

    private static func performSocketRoundTrip(
        socketPath: String,
        payload: Data,
        timeoutSeconds: TimeInterval
    ) throws -> Data {
        guard FileManager.default.fileExists(atPath: socketPath) else {
            throw SoulseekBridgeError.socketNotFound
        }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw SoulseekBridgeError.connectionFailed(errnoString(errno))
        }
        defer { Darwin.close(fd) }

        var tv = timeval(
            tv_sec: Int(timeoutSeconds),
            tv_usec: Int32((timeoutSeconds.truncatingRemainder(dividingBy: 1.0)) * 1_000_000)
        )
        _ = withUnsafePointer(to: &tv) { ptr in
            Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
        }
        _ = withUnsafePointer(to: &tv) { ptr in
            Darwin.setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            throw SoulseekBridgeError.connectionFailed("Socket path exceeds maximum length")
        }

        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuffer in
            pathBytes.withUnsafeBytes { src in
                rawBuffer.copyBytes(from: src)
            }
        }

        let connectResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectResult == 0 else {
            let err = errno
            if err == ENOENT || err == ECONNREFUSED {
                throw SoulseekBridgeError.socketNotFound
            }
            if err == EAGAIN || err == EWOULDBLOCK || err == ETIMEDOUT {
                throw SoulseekBridgeError.timeout
            }
            throw SoulseekBridgeError.connectionFailed(errnoString(err))
        }

        try writeAll(fd: fd, data: payload)
        return try readLine(fd: fd)
    }

    private static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var totalWritten = 0
            while totalWritten < rawBuffer.count {
                let written = Darwin.write(fd, base.advanced(by: totalWritten), rawBuffer.count - totalWritten)
                if written < 0 {
                    let err = errno
                    if err == EINTR {
                        continue
                    }
                    if err == EAGAIN || err == EWOULDBLOCK || err == ETIMEDOUT {
                        throw SoulseekBridgeError.timeout
                    }
                    throw SoulseekBridgeError.connectionFailed(errnoString(err))
                }
                totalWritten += written
            }
        }
    }

    private static func readLine(fd: Int32) throws -> Data {
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)

        while true {
            let bytesRead = Darwin.read(fd, &buffer, buffer.count)
            if bytesRead < 0 {
                let err = errno
                if err == EINTR {
                    continue
                }
                if err == EAGAIN || err == EWOULDBLOCK || err == ETIMEDOUT {
                    throw SoulseekBridgeError.timeout
                }
                throw SoulseekBridgeError.connectionFailed(errnoString(err))
            }
            if bytesRead == 0 {
                break
            }
            if let newlineIndex = buffer[..<bytesRead].firstIndex(of: 0x0A) {
                result.append(contentsOf: buffer[..<newlineIndex])
                break
            }
            result.append(contentsOf: buffer[..<bytesRead])
        }

        guard !result.isEmpty else {
            throw SoulseekBridgeError.invalidResponse("Empty response from bridge")
        }
        return result
    }

    private static func errnoString(_ code: Int32) -> String {
        String(cString: Darwin.strerror(code))
    }
}
