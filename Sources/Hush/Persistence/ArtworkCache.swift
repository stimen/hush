import AppKit
import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

public enum ArtworkSource: Hashable, Codable, Sendable {
    case embeddedFLAC(URL)
    case embeddedAVAsset(URL)
    case imageFile(URL)
}

/// Native file facts for a cover or extra album scan shown in the lightbox.
public struct ArtworkFileFacts: Equatable, Sendable {
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let byteCount: Int
    public let formatLabel: String
    public let isEmbedded: Bool

    public init(
        pixelWidth: Int,
        pixelHeight: Int,
        byteCount: Int,
        formatLabel: String,
        isEmbedded: Bool
    ) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.byteCount = byteCount
        self.formatLabel = formatLabel
        self.isEmbedded = isEmbedded
    }
}

/// Two-level artwork cache:
/// - Level 1: RAM `NSCache` keyed by `"\(artworkKey)_\(pixelSize)"` for synchronous 0 ms lookup.
/// - Level 2: Disk thumbnail cache in `~/Library/Caches/Hush/Artwork/` decoded & downscaled off-main-actor.
@Observable
@MainActor
public final class ArtworkCache {
    public private(set) var revisionByKey: [String: Int] = [:]

    @ObservationIgnored private let memoryCache = NSCache<NSString, NSImage>()
    @ObservationIgnored private let diskDirectoryURL: URL
    @ObservationIgnored private var sourcesByKey: [String: ArtworkSource] = [:]
    @ObservationIgnored private var inFlightLoads: [String: Task<CGImage?, Never>] = [:]
    @ObservationIgnored private var cachedPixelSizesByKey: [String: Set<Int>] = [:]
    @ObservationIgnored private var digestHexByKey: [String: String] = [:]
    @ObservationIgnored private let decodeLimiter = ArtworkDecodeLimiter(maxConcurrent: 6)

    private static let standardPixelSizes: [Int] = [44, 120, 128, 240, 440, 512, 960]
    /// Safety cap for original-artwork decode on the cover inspect screen.
    public static let originalPixelSizeCap: Int = 4096
    private static let originalCacheToken = "original"

    public init(diskDirectoryURL: URL? = nil) {
        if let diskDirectoryURL {
            self.diskDirectoryURL = diskDirectoryURL
        } else {
            let cachesRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.diskDirectoryURL = cachesRoot
                .appendingPathComponent("Hush", isDirectory: true)
                .appendingPathComponent("Artwork", isDirectory: true)
        }

        memoryCache.countLimit = 600
        memoryCache.totalCostLimit = 256 * 1024 * 1024
    }

    public func registerSource(_ source: ArtworkSource, forKey key: String) {
        sourcesByKey[key] = source
    }

    public func registerSources(_ sources: [String: ArtworkSource]) {
        for (key, source) in sources {
            sourcesByKey[key] = source
        }
    }

    public func source(forKey key: String) -> ArtworkSource? {
        sourcesByKey[key]
    }

    public func hasSource(forKey key: String) -> Bool {
        _ = revisionByKey[key]
        return sourcesByKey[key] != nil
    }

    public func revision(forKey key: String) -> Int {
        revisionByKey[key] ?? 0
    }

    public func allSources() -> [String: ArtworkSource] {
        sourcesByKey
    }

    /// Atomically replaces (or clears) the artwork source for `key`, purges stale RAM & disk
    /// thumbnails, and bumps `revisionByKey[key]` so every live view refreshes immediately.
    public func invalidateAndUpdateSource(_ source: ArtworkSource?, forKey key: String) {
        let prefix = "\(key)_"
        for (cacheKey, task) in inFlightLoads where cacheKey.hasPrefix(prefix) {
            task.cancel()
            inFlightLoads[cacheKey] = nil
        }

        let sizesToPurge = Set(Self.standardPixelSizes).union(cachedPixelSizesByKey[key] ?? [])
        cachedPixelSizesByKey[key] = nil

        for size in sizesToPurge {
            memoryCache.removeObject(forKey: Self.memoryKey(forKey: key, pixelSize: size))
            let diskURL = cachedDiskURL(forKey: key, pixelSize: size)
            try? FileManager.default.removeItem(at: diskURL)
        }
        memoryCache.removeObject(forKey: Self.originalMemoryKey(forKey: key))

        if let source {
            sourcesByKey[key] = source
        } else {
            sourcesByKey.removeValue(forKey: key)
        }

        revisionByKey[key, default: 0] += 1
    }

    public func clearMemory() {
        memoryCache.removeAllObjects()
        cachedPixelSizesByKey.removeAll()
    }

    public func clearAll() {
        inFlightLoads.values.forEach { $0.cancel() }
        inFlightLoads.removeAll()
        memoryCache.removeAllObjects()
        cachedPixelSizesByKey.removeAll()
        sourcesByKey.removeAll()
        revisionByKey.removeAll()
        digestHexByKey.removeAll()
        let dir = diskDirectoryURL
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    /// Synchronous 0 ms lookup in RAM cache.
    public func cachedImage(forKey key: String, pixelSize: Int) -> NSImage? {
        let clampedSize = max(1, pixelSize)
        return memoryCache.object(forKey: Self.memoryKey(forKey: key, pixelSize: clampedSize))
    }

    /// Loads artwork from RAM (`wasFromMemory: true`) or decodes/downscales from disk cache or source off-main-actor (`wasFromMemory: false`).
    public func loadImage(forKey key: String, pixelSize: Int) async -> (image: NSImage?, wasFromMemory: Bool) {
        let clampedSize = max(1, pixelSize)
        let cacheKey = Self.memoryKey(forKey: key, pixelSize: clampedSize)
        let cacheKeyString = cacheKey as String

        if let memImage = memoryCache.object(forKey: cacheKey) {
            return (memImage, true)
        }

        if let existingTask = inFlightLoads[cacheKeyString] {
            let cgImage = await existingTask.value
            if let cgImage {
                let nsImage = Self.makeNSImage(from: cgImage)
                memoryCache.setObject(nsImage, forKey: cacheKey, cost: Self.estimatedCost(for: cgImage))
                cachedPixelSizesByKey[key, default: []].insert(clampedSize)
                return (nsImage, false)
            }
            return (nil, false)
        }

        let source = sourcesByKey[key]
        let diskURL = cachedDiskURL(forKey: key, pixelSize: clampedSize)
        let limiter = self.decodeLimiter

        let task = Task.detached(priority: .userInitiated) { () -> CGImage? in
            await limiter.acquire()
            defer { Task { await limiter.release() } }
            guard !Task.isCancelled else { return nil }
            return await Self.decodeAndCacheThumbnail(
                source: source,
                diskURL: diskURL,
                pixelSize: clampedSize
            )
        }
        inFlightLoads[cacheKeyString] = task

        let cgImage = await task.value
        inFlightLoads[cacheKeyString] = nil

        guard !Task.isCancelled, let cgImage else {
            return (nil, false)
        }

        // Re-check in case another caller populated RAM while awaiting.
        if let memImage = memoryCache.object(forKey: cacheKey) {
            return (memImage, false)
        }

        let nsImage = Self.makeNSImage(from: cgImage)
        memoryCache.setObject(nsImage, forKey: cacheKey, cost: Self.estimatedCost(for: cgImage))
        cachedPixelSizesByKey[key, default: []].insert(clampedSize)
        return (nsImage, false)
    }

    /// Synchronous RAM lookup for the original (uncropped, uncapped-to-960) cover.
    public func cachedOriginalImage(forKey key: String) -> NSImage? {
        memoryCache.object(forKey: Self.originalMemoryKey(forKey: key))
    }

    /// Pixel dimensions of a cached original cover, if present in RAM.
    public func cachedOriginalPixelSize(forKey key: String) -> (width: Int, height: Int)? {
        guard let image = cachedOriginalImage(forKey: key) else { return nil }
        return Self.pixelSize(of: image)
    }

    /// Loads the source cover at native resolution (capped at `originalPixelSizeCap`).
    /// Originals stay in RAM only and are never written to the recompressed disk thumbnail cache.
    public func loadOriginalImage(forKey key: String) async -> (image: NSImage?, pixelWidth: Int, pixelHeight: Int, wasFromMemory: Bool) {
        let cacheKey = Self.originalMemoryKey(forKey: key)
        let cacheKeyString = cacheKey as String

        if let memImage = memoryCache.object(forKey: cacheKey) {
            let size = Self.pixelSize(of: memImage)
            return (memImage, size.width, size.height, true)
        }

        if let existingTask = inFlightLoads[cacheKeyString] {
            let cgImage = await existingTask.value
            if let cgImage {
                let nsImage = Self.makeNSImage(from: cgImage)
                memoryCache.setObject(nsImage, forKey: cacheKey, cost: Self.estimatedCost(for: cgImage))
                return (nsImage, cgImage.width, cgImage.height, false)
            }
            return (nil, 0, 0, false)
        }

        let source = sourcesByKey[key]
        let limiter = self.decodeLimiter

        let task = Task.detached(priority: .userInitiated) { () -> CGImage? in
            await limiter.acquire()
            defer { Task { await limiter.release() } }
            guard !Task.isCancelled else { return nil }
            return await Self.decodeOriginalArtwork(source: source)
        }
        inFlightLoads[cacheKeyString] = task

        let cgImage = await task.value
        inFlightLoads[cacheKeyString] = nil

        guard !Task.isCancelled, let cgImage else {
            return (nil, 0, 0, false)
        }

        if let memImage = memoryCache.object(forKey: cacheKey) {
            let size = Self.pixelSize(of: memImage)
            return (memImage, size.width, size.height, false)
        }

        let nsImage = Self.makeNSImage(from: cgImage)
        memoryCache.setObject(nsImage, forKey: cacheKey, cost: Self.estimatedCost(for: cgImage))
        return (nsImage, cgImage.width, cgImage.height, false)
    }

    /// File facts for the original cover: dimensions, byte size, container format, embedded vs file.
    public func loadOriginalFacts(forKey key: String) async -> ArtworkFileFacts? {
        guard let source = sourcesByKey[key] else { return nil }
        return await Self.readArtworkFacts(from: source)
    }

    /// Loads an arbitrary scan file (back cover, booklet page) at native resolution.
    public func loadOriginalImage(fromFile url: URL) async -> (image: NSImage?, facts: ArtworkFileFacts?) {
        let source = ArtworkSource.imageFile(url)
        guard let facts = await Self.readArtworkFacts(from: source) else {
            return (nil, nil)
        }
        guard let rawData = await Self.loadRawArtworkData(from: source),
              let cgImage = Self.decodeOriginalData(rawData)
        else {
            return (nil, facts)
        }
        return (Self.makeNSImage(from: cgImage), facts)
    }

    // MARK: - Helpers

    private static func memoryKey(forKey key: String, pixelSize: Int) -> NSString {
        "\(key)_\(pixelSize)" as NSString
    }

    private static func originalMemoryKey(forKey key: String) -> NSString {
        "\(key)_\(originalCacheToken)" as NSString
    }

    private static func pixelSize(of image: NSImage) -> (width: Int, height: Int) {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return (cgImage.width, cgImage.height)
        }
        return (Int(image.size.width.rounded()), Int(image.size.height.rounded()))
    }

    private static func makeNSImage(from cgImage: CGImage) -> NSImage {
        NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    private static func estimatedCost(for cgImage: CGImage) -> Int {
        cgImage.bytesPerRow * cgImage.height
    }

    private func cachedDiskURL(forKey key: String, pixelSize: Int) -> URL {
        let hex: String
        if let existing = digestHexByKey[key] {
            hex = existing
        } else {
            let digest = SHA256.hash(data: Data(key.utf8))
            let computed = digest.map { String(format: "%02x", $0) }.joined()
            digestHexByKey[key] = computed
            hex = computed
        }
        return diskDirectoryURL.appendingPathComponent("\(hex)_\(pixelSize).img", isDirectory: false)
    }

    private static func diskCacheURL(directory: URL, key: String, pixelSize: Int) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(hex)_\(pixelSize).img", isDirectory: false)
    }

    private static func decodeAndCacheThumbnail(
        source: ArtworkSource?,
        diskURL: URL,
        pixelSize: Int
    ) async -> CGImage? {
        if Task.isCancelled { return nil }

        // 1. Check disk thumbnail cache first.
        if let diskData = try? Data(contentsOf: diskURL),
           let diskImage = decodeFullImage(from: diskData)
        {
            return diskImage
        }

        guard let source else { return nil }
        if Task.isCancelled { return nil }

        // 2. Load raw artwork bytes from source.
        guard let rawData = await loadRawArtworkData(from: source), !rawData.isEmpty else {
            return nil
        }
        if Task.isCancelled { return nil }

        // 3. Downscale using ImageIO thumbnail generation.
        guard let thumbnail = createThumbnail(from: rawData, maxPixelSize: pixelSize) else {
            return nil
        }
        if Task.isCancelled { return nil }

        // 4. Persist thumbnail to disk cache.
        saveThumbnailToDisk(thumbnail, at: diskURL)
        return thumbnail
    }

    private static func decodeOriginalArtwork(source: ArtworkSource?) async -> CGImage? {
        if Task.isCancelled { return nil }
        guard let source else { return nil }
        guard let rawData = await loadRawArtworkData(from: source), !rawData.isEmpty else {
            return nil
        }
        if Task.isCancelled { return nil }

        guard let imageSource = CGImageSourceCreateWithData(rawData as CFData, nil) else {
            return nil
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let maxSide = max(width, height)

        if maxSide > originalPixelSizeCap {
            return createThumbnail(from: rawData, maxPixelSize: originalPixelSizeCap)
        }
        return decodeFullImage(from: rawData)
    }

    private static func decodeOriginalData(_ data: Data) -> CGImage? {
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        if max(width, height) > originalPixelSizeCap {
            return createThumbnail(from: data, maxPixelSize: originalPixelSizeCap)
        }
        return decodeFullImage(from: data)
    }

    private static func readArtworkFacts(from source: ArtworkSource) async -> ArtworkFileFacts? {
        guard let rawData = await loadRawArtworkData(from: source), !rawData.isEmpty else {
            return nil
        }
        guard let imageSource = CGImageSourceCreateWithData(rawData as CFData, nil) else {
            return nil
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let uti = CGImageSourceGetType(imageSource) as String?
        let isEmbedded: Bool
        switch source {
        case .embeddedFLAC, .embeddedAVAsset:
            isEmbedded = true
        case .imageFile:
            isEmbedded = false
        }
        return ArtworkFileFacts(
            pixelWidth: width,
            pixelHeight: height,
            byteCount: rawData.count,
            formatLabel: formatLabel(forUTI: uti),
            isEmbedded: isEmbedded
        )
    }

    private static func formatLabel(forUTI uti: String?) -> String {
        guard let uti = uti?.lowercased() else { return "IMAGE" }
        if uti.contains("jpeg") || uti.contains("jpg") { return "JPEG" }
        if uti.contains("png") { return "PNG" }
        if uti.contains("webp") { return "WEBP" }
        if uti.contains("tiff") { return "TIFF" }
        if uti.contains("gif") { return "GIF" }
        if uti.contains("heic") || uti.contains("heif") { return "HEIC" }
        return "IMAGE"
    }

    private static func loadRawArtworkData(from source: ArtworkSource) async -> Data? {
        switch source {
        case .embeddedFLAC(let url):
            return FLACMetadataParser.extractPictureData(from: url)
        case .imageFile(let url):
            return try? Data(contentsOf: url, options: [.mappedIfSafe])
        case .embeddedAVAsset(let url):
            let asset = AVURLAsset(url: url)
            guard let metadata = try? await asset.load(.commonMetadata) else {
                return nil
            }
            for item in metadata where item.commonKey == .commonKeyArtwork {
                if let data = try? await item.load(.dataValue), !data.isEmpty {
                    return data
                }
            }
            return nil
        }
    }

    private static func decodeFullImage(from data: Data) -> CGImage? {
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateImageAtIndex(imageSource, 0, options as CFDictionary)
    }

    private static func createThumbnail(from data: Data, maxPixelSize: Int) -> CGImage? {
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let thumb = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) {
            return thumb
        }
        return decodeFullImage(from: data)
    }

    private static func saveThumbnailToDisk(_ image: CGImage, at url: URL) {
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let alpha = image.alphaInfo
        let hasAlpha = alpha == .first || alpha == .last || alpha == .premultipliedFirst || alpha == .premultipliedLast
        let typeIdentifier = (hasAlpha ? UTType.png : UTType.jpeg).identifier as CFString

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, typeIdentifier, 1, nil) else {
            return
        }
        let properties: [CFString: Any] = hasAlpha
            ? [:]
            : [kCGImageDestinationLossyCompressionQuality: 0.88]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)

        guard CGImageDestinationFinalize(destination) else {
            return
        }
        try? (output as Data).write(to: url, options: .atomic)
    }
}

private actor ArtworkDecodeLimiter {
    private let maxConcurrent: Int
    private var activeCount: Int = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(maxConcurrent: Int) {
        self.maxConcurrent = max(1, maxConcurrent)
    }

    func acquire() async {
        if activeCount < maxConcurrent {
            activeCount += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        } else {
            activeCount = max(0, activeCount - 1)
        }
    }
}
