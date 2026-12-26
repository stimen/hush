import AppKit
import Foundation
import Observation
import SwiftUI

/// Coordinator for Focus Mode presentation, artwork crossfading (strictly keyed on `artworkKey`),
/// off-main-actor palette extraction, 4-second idle fade, and matched-geometry exit routing.
@Observable
@MainActor
public final class FocusModeStore {
    public private(set) var isPresented: Bool = false
    public private(set) var entryRoute: FocusEntryRoute = .miniPlayer
    public private(set) var activeArtworkKey: String?
    public private(set) var displayedArtworkImage: NSImage?
    public private(set) var previousArtworkImage: NSImage?
    public private(set) var crossfadeOpacity: Double = 1.0
    public private(set) var palette: AmbientPalette = .neutralDark
    public private(set) var isIdle: Bool = false
    public private(set) var showFirstTimeHint: Bool

    @ObservationIgnored private let preferences: HushPreferences
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored private var artworkLoadTask: Task<Void, Never>?
    @ObservationIgnored private var paletteTask: Task<Void, Never>?
    @ObservationIgnored private var crossfadeCleanupTask: Task<Void, Never>?

    private static let focusArtworkPixelSize: Int = 960

    public init(preferences: HushPreferences = .shared) {
        self.preferences = preferences
        self.showFirstTimeHint = !preferences.hasDismissedFocusHint
    }

    // MARK: - Presentation

    public func present(
        route: FocusEntryRoute,
        track: Track?,
        isPlaying: Bool,
        artworkCache: ArtworkCache
    ) {
        entryRoute = route
        isPresented = true
        isIdle = false
        showFirstTimeHint = !preferences.hasDismissedFocusHint

        let key = track?.artworkKey
        if key != activeArtworkKey || (key != nil && displayedArtworkImage == nil) {
            loadInitialArtworkAndPalette(forKey: key, artworkCache: artworkCache)
        }

        handlePlaybackStateChange(isPlaying: isPlaying)
    }

    public func dismiss() {
        isPresented = false
        cancelIdleTimer()
        isIdle = false
        previousArtworkImage = nil
        crossfadeOpacity = 1.0
    }

    // MARK: - Track & Artwork Transitions

    /// Updates displayed artwork and atmospheric palette only when `track?.artworkKey` changes.
    /// Same-album track changes (`track?.artworkKey == activeArtworkKey`) perform zero image or gradient changes.
    public func handleTrackChange(
        _ track: Track?,
        artworkCache: ArtworkCache,
        reduceMotion: Bool = false
    ) {
        let newKey = track?.artworkKey
        guard newKey != activeArtworkKey else {
            return
        }

        artworkLoadTask?.cancel()
        artworkLoadTask = nil
        paletteTask?.cancel()
        paletteTask = nil

        activeArtworkKey = newKey

        guard let newKey else {
            applyArtworkCrossfade(to: nil, reduceMotion: reduceMotion)
            palette = .neutralDark
            return
        }

        if let cached = artworkCache.cachedImage(forKey: newKey, pixelSize: Self.focusArtworkPixelSize) {
            applyArtworkCrossfade(to: cached, reduceMotion: reduceMotion)
            extractPaletteAsync(from: cached, forKey: newKey)
            return
        }

        artworkLoadTask = Task { @MainActor [weak self] in
            let result = await artworkCache.loadImage(forKey: newKey, pixelSize: Self.focusArtworkPixelSize)
            guard !Task.isCancelled, let self, self.activeArtworkKey == newKey else {
                return
            }

            self.applyArtworkCrossfade(to: result.image, reduceMotion: reduceMotion)
            if let image = result.image {
                self.extractPaletteAsync(from: image, forKey: newKey)
            } else {
                self.palette = .neutralDark
            }
        }
    }

    /// Forces a clean reload of artwork and ambient palette when the user uploads
    /// or removes custom cover art for the currently active track's album.
    public func reloadArtwork(
        for track: Track?,
        artworkCache: ArtworkCache,
        reduceMotion: Bool = false
    ) {
        guard let key = track?.artworkKey, !key.isEmpty else { return }
        guard activeArtworkKey == key || isPresented else { return }

        activeArtworkKey = key
        artworkLoadTask?.cancel()
        artworkLoadTask = Task { @MainActor [weak self] in
            let result = await artworkCache.loadImage(forKey: key, pixelSize: Self.focusArtworkPixelSize)
            guard !Task.isCancelled, let self, self.activeArtworkKey == key else {
                return
            }

            self.applyArtworkCrossfade(to: result.image, reduceMotion: reduceMotion)
            if let image = result.image {
                self.extractPaletteAsync(from: image, forKey: key)
            } else {
                self.palette = .neutralDark
            }
        }
    }

    // MARK: - Idle Fade & First-Time Hint

    public func registerUserActivity(isPlaying: Bool) {
        if isIdle {
            isIdle = false
        }
        restartIdleTimerIfNeeded(isPlaying: isPlaying)
    }

    public func handlePlaybackStateChange(isPlaying: Bool) {
        if !isPlaying {
            cancelIdleTimer()
            if isIdle {
                isIdle = false
            }
        } else {
            restartIdleTimerIfNeeded(isPlaying: true)
        }
    }

    public func dismissFirstTimeHint() {
        showFirstTimeHint = false
        preferences.hasDismissedFocusHint = true
    }

    // MARK: - Route Resolution

    /// Resolves the best Focus Mode entry route for keyboard shortcuts (`⌘E`):
    /// uses `.albumCell` if the currently playing album is open on Album Page
    /// or visibly inside the workspace viewport; otherwise `.miniPlayer`.
    public func resolveEntryRoute(
        currentAlbumID: String?,
        visibleAlbumIDs: Set<String>,
        selectedAlbumID: String?,
        cellAnchorRect: CGRect? = nil,
        visibleWorkspaceRect: CGRect? = nil
    ) -> FocusEntryRoute {
        guard let albumID = currentAlbumID else {
            return .miniPlayer
        }

        let isCellCandidate = selectedAlbumID == albumID
            || (selectedAlbumID == nil && visibleAlbumIDs.contains(albumID))
        guard isCellCandidate else {
            return .miniPlayer
        }

        if let cellAnchorRect, let visibleWorkspaceRect {
            guard isRectVisiblyInside(cellAnchorRect, viewport: visibleWorkspaceRect) else {
                return .miniPlayer
            }
        }

        return .albumCell(albumID: albumID)
    }

    /// Honest Esc return target:
    /// - If entered via Route B (`.miniPlayer`), always returns honestly to `.miniPlayer`.
    /// - If entered via Route A (`.albumCell`), returns to `.albumCell` only if the playing
    ///   album has not changed and its cell/cover is still visibly inside the viewport;
    ///   otherwise falls back to `.miniPlayer` so the artwork never flies into empty space.
    public func resolveExitRoute(
        currentAlbumID: String?,
        visibleAlbumIDs: Set<String>,
        selectedAlbumID: String?,
        cellAnchorRect: CGRect? = nil,
        visibleWorkspaceRect: CGRect? = nil
    ) -> FocusEntryRoute {
        guard case .albumCell(let entryAlbumID) = entryRoute,
              let albumID = currentAlbumID,
              albumID == entryAlbumID
        else {
            return .miniPlayer
        }

        let isCellCandidate = selectedAlbumID == albumID
            || (selectedAlbumID == nil && visibleAlbumIDs.contains(albumID))
        guard isCellCandidate else {
            return .miniPlayer
        }

        if let cellAnchorRect, let visibleWorkspaceRect {
            guard isRectVisiblyInside(cellAnchorRect, viewport: visibleWorkspaceRect) else {
                return .miniPlayer
            }
        }

        return .albumCell(albumID: albumID)
    }

    private func isRectVisiblyInside(_ rect: CGRect, viewport: CGRect) -> Bool {
        guard rect.width > 10, rect.height > 10 else {
            return false
        }
        let intersection = rect.intersection(viewport)
        let visibleFraction = (intersection.width * intersection.height)
            / max(1, rect.width * rect.height)
        return !intersection.isNull && visibleFraction >= 0.5
    }

    // MARK: - Private Helpers

    private func loadInitialArtworkAndPalette(forKey key: String?, artworkCache: ArtworkCache) {
        artworkLoadTask?.cancel()
        artworkLoadTask = nil
        paletteTask?.cancel()
        paletteTask = nil
        crossfadeCleanupTask?.cancel()
        crossfadeCleanupTask = nil

        activeArtworkKey = key
        previousArtworkImage = nil
        crossfadeOpacity = 1.0

        guard let key else {
            displayedArtworkImage = nil
            palette = .neutralDark
            return
        }

        if let highRes = artworkCache.cachedImage(forKey: key, pixelSize: Self.focusArtworkPixelSize) {
            displayedArtworkImage = highRes
            extractPaletteAsync(from: highRes, forKey: key)
            return
        }

        // Synchronously bridge from any smaller RAM-cached size (detail 512 / grid 440 / mini 128)
        // so the Focus Mode hero flight has an immediate image on frame 0 with zero flash.
        if let instantFallback = artworkCache.cachedImage(forKey: key, pixelSize: 512)
            ?? artworkCache.cachedImage(forKey: key, pixelSize: 440)
            ?? artworkCache.cachedImage(forKey: key, pixelSize: 240)
            ?? artworkCache.cachedImage(forKey: key, pixelSize: 128)
            ?? artworkCache.cachedImage(forKey: key, pixelSize: 44)
        {
            displayedArtworkImage = instantFallback
            extractPaletteAsync(from: instantFallback, forKey: key)
        } else {
            displayedArtworkImage = nil
            palette = .neutralDark
        }

        artworkLoadTask = Task { @MainActor [weak self] in
            let result = await artworkCache.loadImage(forKey: key, pixelSize: Self.focusArtworkPixelSize)
            guard !Task.isCancelled, let self, self.activeArtworkKey == key else {
                return
            }

            if let image = result.image {
                self.displayedArtworkImage = image
                self.crossfadeOpacity = 1.0
                self.extractPaletteAsync(from: image, forKey: key)
            } else if self.displayedArtworkImage == nil {
                self.palette = .neutralDark
            }
        }
    }

    private func applyArtworkCrossfade(to newImage: NSImage?, reduceMotion: Bool) {
        let fadeDuration = reduceMotion ? HushMotion.reduceMotionFade : HushMotion.artworkCrossfade
        let curve: Animation = reduceMotion
            ? .easeOut(duration: HushMotion.reduceMotionFade)
            : HushMotion.easeAmbient(duration: HushMotion.artworkCrossfade)

        previousArtworkImage = displayedArtworkImage
        displayedArtworkImage = newImage
        crossfadeOpacity = 0.0

        withAnimation(curve) {
            crossfadeOpacity = 1.0
        }

        crossfadeCleanupTask?.cancel()
        crossfadeCleanupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(fadeDuration + 0.05))
            guard !Task.isCancelled, let self else { return }
            self.previousArtworkImage = nil
            self.crossfadeCleanupTask = nil
        }
    }

    private func extractPaletteAsync(from image: NSImage, forKey key: String) {
        paletteTask?.cancel()

        var proposedRect = NSRect(
            x: 0,
            y: 0,
            width: max(1, image.size.width),
            height: max(1, image.size.height)
        )
        if let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) {
            paletteTask = Task.detached(priority: .userInitiated) { [cgImage] in
                let extracted = ArtworkPaletteExtractor.extractPalette(from: cgImage)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.activeArtworkKey == key else { return }
                    self.palette = extracted
                }
            }
        } else {
            palette = ArtworkPaletteExtractor.extractPalette(from: image)
        }
    }

    private func restartIdleTimerIfNeeded(isPlaying: Bool) {
        cancelIdleTimer()
        guard isPresented, isPlaying else { return }

        idleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(HushMotion.idleDelay))
            guard !Task.isCancelled, let self, self.isPresented else { return }
            self.isIdle = true
            self.idleTask = nil
        }
    }

    private func cancelIdleTimer() {
        idleTask?.cancel()
        idleTask = nil
    }
}
