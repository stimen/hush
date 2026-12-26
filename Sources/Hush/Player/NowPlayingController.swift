import AppKit
import Foundation
@preconcurrency import MediaPlayer

/// Bridges macOS hardware media keys (F7/F8/F9, headphone remotes, Control Center / Now Playing)
/// with `PlayerStore` via `MPRemoteCommandCenter` and `MPNowPlayingInfoCenter`.
@MainActor
public final class NowPlayingController {
    public struct Callbacks {
        public let onPlay: @MainActor () -> Void
        public let onPause: @MainActor () -> Void
        public let onTogglePlayPause: @MainActor () -> Void
        public let onNextTrack: @MainActor () -> Void
        public let onPreviousTrack: @MainActor () -> Void
        public let onSeek: @MainActor (TimeInterval) -> Void

        public init(
            onPlay: @escaping @MainActor () -> Void,
            onPause: @escaping @MainActor () -> Void,
            onTogglePlayPause: @escaping @MainActor () -> Void,
            onNextTrack: @escaping @MainActor () -> Void,
            onPreviousTrack: @escaping @MainActor () -> Void,
            onSeek: @escaping @MainActor (TimeInterval) -> Void
        ) {
            self.onPlay = onPlay
            self.onPause = onPause
            self.onTogglePlayPause = onTogglePlayPause
            self.onNextTrack = onNextTrack
            self.onPreviousTrack = onPreviousTrack
            self.onSeek = onSeek
        }
    }

    private let callbacks: Callbacks
    private var commandTokens: [(MPRemoteCommand, Any)] = []
    private var artworkLoadTask: Task<Void, Never>?
    private var lastArtworkKey: String?
    private var lastArtworkRevision: Int = -1
    private var cachedMPArtwork: MPMediaItemArtwork?

    public init(callbacks: Callbacks) {
        self.callbacks = callbacks
        registerCommands()
    }

    public func teardown() {
        artworkLoadTask?.cancel()
        artworkLoadTask = nil
        for (command, token) in commandTokens {
            command.removeTarget(token)
        }
        commandTokens.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    public func update(
        track: Track?,
        isPlaying: Bool,
        elapsed: TimeInterval,
        duration: TimeInterval,
        canGoNext: Bool,
        canGoPrevious: Bool,
        artworkCache: ArtworkCache
    ) {
        let center = MPRemoteCommandCenter.shared()
        let hasTrack = track != nil
        center.playCommand.isEnabled = hasTrack
        center.pauseCommand.isEnabled = hasTrack
        center.togglePlayPauseCommand.isEnabled = hasTrack
        center.stopCommand.isEnabled = hasTrack
        center.nextTrackCommand.isEnabled = canGoNext
        center.previousTrackCommand.isEnabled = canGoPrevious
        center.changePlaybackPositionCommand.isEnabled = hasTrack && duration > 0

        let infoCenter = MPNowPlayingInfoCenter.default()

        guard let track else {
            artworkLoadTask?.cancel()
            artworkLoadTask = nil
            lastArtworkKey = nil
            lastArtworkRevision = -1
            cachedMPArtwork = nil
            infoCenter.nowPlayingInfo = nil
            infoCenter.playbackState = .stopped
            return
        }

        let revision = artworkCache.revision(forKey: track.artworkKey)
        let artworkChanged = (lastArtworkKey != track.artworkKey) || (lastArtworkRevision != revision)
        if artworkChanged {
            lastArtworkKey = track.artworkKey
            lastArtworkRevision = revision
            cachedMPArtwork = nil
            loadArtworkForNowPlaying(
                key: track.artworkKey,
                revision: revision,
                artworkCache: artworkCache
            )
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.albumTitle,
            MPMediaItemPropertyPlaybackDuration: max(0, duration),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, elapsed),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
        if let artwork = cachedMPArtwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }

        infoCenter.nowPlayingInfo = info
        infoCenter.playbackState = isPlaying ? .playing : .paused
    }

    // MARK: - Private Setup

    private func registerCommands() {
        let center = MPRemoteCommandCenter.shared()

        addCommand(center.togglePlayPauseCommand) { [weak self] _ in
            Task { @MainActor in
                self?.callbacks.onTogglePlayPause()
            }
            return .success
        }

        addCommand(center.playCommand) { [weak self] _ in
            Task { @MainActor in
                self?.callbacks.onPlay()
            }
            return .success
        }

        addCommand(center.pauseCommand) { [weak self] _ in
            Task { @MainActor in
                self?.callbacks.onPause()
            }
            return .success
        }

        addCommand(center.stopCommand) { [weak self] _ in
            Task { @MainActor in
                self?.callbacks.onPause()
            }
            return .success
        }

        addCommand(center.nextTrackCommand) { [weak self] _ in
            Task { @MainActor in
                self?.callbacks.onNextTrack()
            }
            return .success
        }

        addCommand(center.previousTrackCommand) { [weak self] _ in
            Task { @MainActor in
                self?.callbacks.onPreviousTrack()
            }
            return .success
        }

        addCommand(center.changePlaybackPositionCommand) { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let targetTime = positionEvent.positionTime
            Task { @MainActor in
                self?.callbacks.onSeek(targetTime)
            }
            return .success
        }
    }

    private func addCommand(
        _ command: MPRemoteCommand,
        handler: @escaping @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus
    ) {
        command.isEnabled = true
        let token = command.addTarget(handler: handler)
        commandTokens.append((command, token))
    }

    private func loadArtworkForNowPlaying(
        key: String,
        revision: Int,
        artworkCache: ArtworkCache
    ) {
        artworkLoadTask?.cancel()

        if let immediate = artworkCache.cachedImage(forKey: key, pixelSize: 512)
            ?? artworkCache.cachedImage(forKey: key, pixelSize: 440)
        {
            cachedMPArtwork = Self.makeMPArtwork(
                size: Self.normalizedSize(for: immediate),
                tiffData: immediate.tiffRepresentation
            )
            return
        }

        artworkLoadTask = Task { @MainActor [weak self] in
            let result = await artworkCache.loadImage(forKey: key, pixelSize: 512)
            guard !Task.isCancelled,
                  let self,
                  self.lastArtworkKey == key,
                  self.lastArtworkRevision == revision
            else {
                return
            }

            if let image = result.image {
                let mpArtwork = Self.makeMPArtwork(
                    size: Self.normalizedSize(for: image),
                    tiffData: image.tiffRepresentation
                )
                self.cachedMPArtwork = mpArtwork
                var currentInfo = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                currentInfo[MPMediaItemPropertyArtwork] = mpArtwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = currentInfo
            }
        }
    }

    private static func normalizedSize(for image: NSImage) -> NSSize {
        image.size.width > 0 && image.size.height > 0
            ? image.size
            : NSSize(width: 512, height: 512)
    }

    /// `nonisolated` so Swift 6 never injects a `@MainActor` executor assertion into the Obj-C
    /// `MPMediaItemArtwork` request handler, which MediaPlayer invokes on its private background queue.
    nonisolated internal static func makeMPArtwork(size: CGSize, tiffData: Data?) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: size) { _ in
            if let tiffData, let decoded = NSImage(data: tiffData) {
                return decoded
            }
            return NSImage(size: size)
        }
    }
}
