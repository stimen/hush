import AppKit
import SwiftUI

/// Async-decoding artwork view backed by `ArtworkCache`.
///
/// - Checks RAM `NSCache` synchronously for immediate 0 ms display without flash.
/// - Decodes and downscales off-main-actor via `.task(id:)` when not yet in RAM.
/// - Fades newly decoded covers in over 140 ms `easeOut` (`0 ms` for RAM hits or Reduce Motion).
@MainActor
public struct CachedArtworkView: View {
    public let artworkKey: String
    public let artworkCache: ArtworkCache
    public let size: CGFloat?
    public let pixelSize: Int
    public let cornerRadius: CGFloat?
    public let shadow: ArtworkShadowStyle

    @State private var loadedImage: NSImage?
    @State private var loadedTaskID: String?
    @State private var wasFromMemory: Bool = true

    public init(
        artworkKey: String,
        artworkCache: ArtworkCache,
        size: CGFloat? = nil,
        pixelSize: Int = 512,
        cornerRadius: CGFloat? = nil,
        shadow: ArtworkShadowStyle = .none
    ) {
        self.artworkKey = artworkKey
        self.artworkCache = artworkCache
        self.size = size
        self.pixelSize = pixelSize
        self.cornerRadius = cornerRadius
        self.shadow = shadow
    }

    public var body: some View {
        let revision = artworkCache.revision(forKey: artworkKey)
        let taskID = "\(artworkKey)_\(pixelSize)_\(revision)"
        let isLoadedForCurrentKey = loadedTaskID == taskID
        let syncMemoryImage = isLoadedForCurrentKey
            ? nil
            : artworkCache.cachedImage(forKey: artworkKey, pixelSize: pixelSize)
        let resolvedImage = isLoadedForCurrentKey ? loadedImage : syncMemoryImage
        let animateAppearance = isLoadedForCurrentKey ? !wasFromMemory : false

        ArtworkView(
            image: resolvedImage,
            size: size,
            cornerRadius: cornerRadius,
            shadow: shadow,
            animateAppearance: animateAppearance
        )
        .task(id: taskID) {
            if let cached = artworkCache.cachedImage(forKey: artworkKey, pixelSize: pixelSize) {
                if loadedTaskID != taskID || loadedImage !== cached {
                    wasFromMemory = true
                    loadedTaskID = taskID
                    loadedImage = cached
                }
                return
            }

            let result = await artworkCache.loadImage(forKey: artworkKey, pixelSize: pixelSize)
            guard !Task.isCancelled else { return }

            wasFromMemory = result.wasFromMemory
            loadedTaskID = taskID
            loadedImage = result.image
        }
    }
}
