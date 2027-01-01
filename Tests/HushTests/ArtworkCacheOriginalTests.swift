import AppKit
import Foundation
import Testing
@testable import Hush

@Suite("ArtworkCache Original Cover Tests")
@MainActor
struct ArtworkCacheOriginalTests {
    @Test("loadOriginalImage keeps native pixel dimensions above the 960 thumbnail ceiling")
    func originalArtworkPreservesNativeDimensions() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-artwork-original-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let coverURL = tempRoot.appendingPathComponent("cover-1400.png")
        try Self.writeSolidPNG(width: 1400, height: 1400, at: coverURL)

        let cache = ArtworkCache(diskDirectoryURL: tempRoot.appendingPathComponent("Cache", isDirectory: true))
        cache.registerSource(.imageFile(coverURL), forKey: "album_original")

        let thumbnail = await cache.loadImage(forKey: "album_original", pixelSize: 960)
        let thumbnailImage = try #require(thumbnail.image)
        let thumbnailSize = Self.pixelSize(of: thumbnailImage)
        #expect(max(thumbnailSize.width, thumbnailSize.height) <= 960)

        let original = await cache.loadOriginalImage(forKey: "album_original")
        let originalImage = try #require(original.image)
        #expect(original.pixelWidth == 1400)
        #expect(original.pixelHeight == 1400)
        #expect(original.wasFromMemory == false)

        let cached = try #require(cache.cachedOriginalImage(forKey: "album_original"))
        #expect(cached === originalImage || Self.pixelSize(of: cached).width == 1400)

        let second = await cache.loadOriginalImage(forKey: "album_original")
        #expect(second.wasFromMemory == true)
        #expect(second.pixelWidth == 1400)
        #expect(second.pixelHeight == 1400)
    }

    @Test("invalidateAndUpdateSource drops the cached original cover")
    func invalidationClearsOriginalArtwork() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-artwork-original-invalidate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let coverURL = tempRoot.appendingPathComponent("cover.png")
        try Self.writeSolidPNG(width: 1200, height: 1200, at: coverURL)

        let cache = ArtworkCache(diskDirectoryURL: tempRoot.appendingPathComponent("Cache", isDirectory: true))
        cache.registerSource(.imageFile(coverURL), forKey: "album_invalidate")
        _ = await cache.loadOriginalImage(forKey: "album_invalidate")
        #expect(cache.cachedOriginalImage(forKey: "album_invalidate") != nil)

        cache.invalidateAndUpdateSource(.imageFile(coverURL), forKey: "album_invalidate")
        #expect(cache.cachedOriginalImage(forKey: "album_invalidate") == nil)
    }

    private static func writeSolidPNG(width: Int, height: Int, at url: URL) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            Issue.record("Failed to create bitmap context")
            return
        }
        context.setFillColor(CGColor(red: 0.82, green: 0.18, blue: 0.12, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let cgImage = context.makeImage() else {
            Issue.record("Failed to make CGImage")
            return
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            Issue.record("Failed to encode PNG")
            return
        }
        try png.write(to: url)
    }

    private static func pixelSize(of image: NSImage) -> (width: Int, height: Int) {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return (cgImage.width, cgImage.height)
        }
        return (Int(image.size.width.rounded()), Int(image.size.height.rounded()))
    }
}
