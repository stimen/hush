import AppKit
import Foundation
import Observation

/// Notice displayed when playback skips a missing or unreadable local audio file.
public struct SkippedFileNotice: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let fileName: String
    public let url: URL

    public init(id: UUID = UUID(), fileName: String, url: URL) {
        self.id = id
        self.fileName = fileName
        self.url = url
    }
}

/// Central playback coordinator binding `LibraryStore`, `QueueStore`, `AudioEngine`,
/// `CoreAudioDeviceMonitor`, and `HushPreferences` for Stage 1 MVP.
@Observable
@MainActor
public final class PlayerStore {
    public let libraryStore: LibraryStore
    public let queueStore: QueueStore
    public let audioEngine: AudioEngine
    public let deviceMonitor: CoreAudioDeviceMonitor
    public let equalizerStore: EqualizerStore

    public private(set) var isPlaying: Bool = false
    public var currentTrack: Track? { queueStore.nowPlaying }
    public private(set) var duration: TimeInterval = 0
    public private(set) var volume: Float = 0.85
    public var outputDeviceName: String { deviceMonitor.currentOutputDeviceName }
    public private(set) var playbackAnchor: PlaybackAnchor?
    public private(set) var isScrubbing: Bool = false
    public private(set) var scrubPreviewTime: TimeInterval = 0
    public private(set) var skippedFileBanner: SkippedFileNotice?
    public private(set) var isPureModeEnabled: Bool = true
    public private(set) var isExclusiveModeEnabled: Bool = false
    public private(set) var audioDiagnostics: AudioPathDiagnostics = .idle
    public private(set) var audioNotice: AudioOutputNotice?

    public var availableOutputDevices: [AudioOutputDevice] { deviceMonitor.availableOutputDevices }
    public var selectedOutputDeviceUID: String? { deviceMonitor.selectedDeviceUID }
    public var isSelectedDeviceDisconnected: Bool { deviceMonitor.isSelectedDeviceDisconnected }

    @ObservationIgnored private let preferences: HushPreferences
    @ObservationIgnored private var nowPlayingController: NowPlayingController?
    @ObservationIgnored private var bannerDismissTask: Task<Void, Never>?
    @ObservationIgnored private var hasLoadedCurrentTrack: Bool = false
    @ObservationIgnored private let maxConsecutiveSkipAttempts: Int = 32

    public init(
        libraryStore: LibraryStore,
        queueStore: QueueStore,
        audioEngine: AudioEngine = AudioEngine(),
        deviceMonitor: CoreAudioDeviceMonitor = CoreAudioDeviceMonitor(),
        equalizerStore: EqualizerStore = EqualizerStore(),
        preferences: HushPreferences = .shared,
        enableSystemMediaControls: Bool = true
    ) {
        self.libraryStore = libraryStore
        self.queueStore = queueStore
        self.audioEngine = audioEngine
        self.deviceMonitor = deviceMonitor
        self.equalizerStore = equalizerStore
        self.preferences = preferences

        self.queueStore.endBehavior = preferences.queueEndBehavior
        self.isPureModeEnabled = preferences.isPureModeEnabled
        self.isExclusiveModeEnabled = preferences.isExclusiveModeEnabled

        self.deviceMonitor.selectOutputDevice(
            uid: preferences.selectedOutputDeviceUID,
            rememberedName: preferences.selectedOutputDeviceName
        )
        if self.audioEngine.selectedDeviceUID != preferences.selectedOutputDeviceUID {
            self.audioEngine.selectOutputDevice(
                uid: preferences.selectedOutputDeviceUID,
                rememberedName: preferences.selectedOutputDeviceName
            )
        }
        if self.audioEngine.isPureModeEnabled != preferences.isPureModeEnabled
            || self.audioEngine.isExclusiveModeEnabled != preferences.isExclusiveModeEnabled
        {
            self.audioEngine.configurePureAudio(
                isPureModeEnabled: preferences.isPureModeEnabled,
                isExclusiveModeEnabled: preferences.isExclusiveModeEnabled
            )
        }

        self.equalizerStore.onSnapshotChanged = { [weak self] snapshot in
            self?.audioEngine.applyEqualizerSnapshot(snapshot)
        }
        self.equalizerStore.onRTAToggled = { [weak self] enabled in
            self?.audioEngine.setRTAEnabled(enabled)
        }
        self.audioEngine.onRTABinsUpdated = { [weak self] bins in
            self?.equalizerStore.updateRTABins(bins)
        }
        self.equalizerStore.bindToOutputDevice(
            uid: preferences.selectedOutputDeviceUID,
            name: self.deviceMonitor.currentOutputDeviceName,
            device: self.deviceMonitor.activeOutputDevice
        )
        self.audioEngine.applyEqualizerSnapshot(self.equalizerStore.currentSnapshot)

        self.volume = audioEngine.volume
        self.audioDiagnostics = audioEngine.diagnostics
        self.audioNotice = audioEngine.audioNotice

        // `AudioEngine` registers its own hardware listener directly on the backend,
        // so do not forward `deviceMonitor.onHardwareEvent` into `audioEngine` again.

        self.audioEngine.onTrackFinished = { [weak self] in
            self?.handleTrackFinished()
        }
        self.audioEngine.onDiagnosticsChanged = { [weak self] diagnostics in
            guard let self else { return }
            if self.audioDiagnostics != diagnostics {
                self.audioDiagnostics = diagnostics
            }
            if let rate = diagnostics.sourceFormat?.sampleRate, rate > 0 {
                self.equalizerStore.updateCurrentSampleRate(rate)
            }
        }
        self.audioEngine.onAudioNotice = { [weak self] notice in
            guard let self else { return }
            if self.audioNotice != notice {
                self.audioNotice = notice
            }
        }
        self.audioEngine.onStateChanged = { [weak self] in
            guard let self else { return }
            let nextPlaying = self.audioEngine.isPlaying
            let nextVolume = self.audioEngine.volume
            let nextAnchor = self.audioEngine.anchor
            let nextDiagnostics = self.audioEngine.diagnostics
            let nextNotice = self.audioEngine.audioNotice

            if self.isPlaying != nextPlaying {
                self.isPlaying = nextPlaying
            }
            if self.volume != nextVolume {
                self.volume = nextVolume
            }
            if self.playbackAnchor != nextAnchor {
                self.playbackAnchor = nextAnchor
            }
            if self.audioDiagnostics != nextDiagnostics {
                self.audioDiagnostics = nextDiagnostics
            }
            if self.audioNotice != nextNotice {
                self.audioNotice = nextNotice
            }
            self.syncNowPlaying()
        }

        self.queueStore.onQueueChanged = { [weak self] in
            self?.refreshGaplessPreparedTrack()
        }

        if enableSystemMediaControls {
            self.nowPlayingController = NowPlayingController(
                callbacks: NowPlayingController.Callbacks(
                    onPlay: { [weak self] in self?.play() },
                    onPause: { [weak self] in self?.pause() },
                    onTogglePlayPause: { [weak self] in self?.togglePlayPause() },
                    onNextTrack: { [weak self] in self?.nextTrack() },
                    onPreviousTrack: { [weak self] in self?.previousTrack() },
                    onSeek: { [weak self] time in self?.seek(to: time) }
                )
            )
            syncNowPlaying()
        }
    }

    public func playAlbum(_ album: Album, startingAt track: Track? = nil, shuffled: Bool = false) {
        guard queueStore.playAlbum(album, startingAt: track, shuffled: shuffled) != nil else {
            return
        }
        startPlayingCurrentTrackWithSkipFallback(intent: .replace)
    }

    public func playTracks(
        _ tracks: [Track],
        startingAt track: Track? = nil,
        sourceID: String,
        sourceTitle: String,
        shuffled: Bool = false
    ) {
        guard queueStore.playTracks(
            tracks,
            startingAt: track,
            sourceID: sourceID,
            sourceTitle: sourceTitle,
            shuffled: shuffled
        ) != nil else {
            return
        }
        startPlayingCurrentTrackWithSkipFallback(intent: .replace)
    }

    public func play() {
        guard !isPlaying, currentTrack != nil else { return }
        if hasLoadedCurrentTrack {
            audioEngine.resume()
            isPlaying = audioEngine.isPlaying
            playbackAnchor = audioEngine.anchor
            refreshGaplessPreparedTrack()
            syncNowPlaying()
        } else {
            startPlayingCurrentTrackWithSkipFallback(intent: .replace)
        }
    }

    public func pause() {
        guard isPlaying else { return }
        audioEngine.pause()
        isPlaying = audioEngine.isPlaying
        playbackAnchor = audioEngine.anchor
        syncNowPlaying()
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    public func nextTrack() {
        guard queueStore.advanceToNext(nextAlbumProvider: { [weak self] albumID in
            self?.libraryStore.nextAlbum(after: albumID)
        }) != nil else {
            return
        }
        startPlayingCurrentTrackWithSkipFallback(intent: .replace)
    }

    public func previousTrack() {
        let result = queueStore.stepToPrevious(currentPlaybackTime: currentTime())
        switch result {
        case .restartCurrent:
            if hasLoadedCurrentTrack {
                seek(to: 0)
            } else if currentTrack != nil {
                startPlayingCurrentTrackWithSkipFallback(intent: .replace)
            }
        case .playTrack:
            startPlayingCurrentTrackWithSkipFallback(intent: .replace)
        case .none:
            break
        }
    }

    public func seek(to time: TimeInterval) {
        let clamped = clampTime(time)
        audioEngine.seek(to: clamped)
        isPlaying = audioEngine.isPlaying
        playbackAnchor = audioEngine.anchor
        refreshGaplessPreparedTrack()
        syncNowPlaying()
    }

    public func beginScrubbing(to time: TimeInterval) {
        if !isScrubbing {
            isScrubbing = true
        }
        let clamped = clampTime(time)
        if scrubPreviewTime != clamped {
            scrubPreviewTime = clamped
        }
    }

    public func updateScrubbing(to time: TimeInterval) {
        let clamped = clampTime(time)
        if scrubPreviewTime != clamped {
            scrubPreviewTime = clamped
        }
    }

    public func endScrubbing(at time: TimeInterval) {
        let target = clampTime(time)
        if scrubPreviewTime != target {
            scrubPreviewTime = target
        }
        if isScrubbing {
            isScrubbing = false
        }
        seek(to: target)
    }

    public func setVolume(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        audioEngine.setVolume(clamped)
        let nextVolume = audioEngine.volume
        let nextDiagnostics = audioEngine.diagnostics
        if volume != nextVolume {
            volume = nextVolume
        }
        if audioDiagnostics != nextDiagnostics {
            audioDiagnostics = nextDiagnostics
        }
    }

    public func setPureMode(_ enabled: Bool) {
        isPureModeEnabled = enabled
        preferences.isPureModeEnabled = enabled
        audioEngine.configurePureAudio(
            isPureModeEnabled: enabled,
            isExclusiveModeEnabled: isExclusiveModeEnabled
        )
        volume = audioEngine.volume
        audioDiagnostics = audioEngine.diagnostics
        audioNotice = audioEngine.audioNotice
    }

    public func setExclusiveMode(_ enabled: Bool) {
        isExclusiveModeEnabled = enabled
        preferences.isExclusiveModeEnabled = enabled
        audioEngine.configurePureAudio(
            isPureModeEnabled: isPureModeEnabled,
            isExclusiveModeEnabled: enabled
        )
        volume = audioEngine.volume
        audioDiagnostics = audioEngine.diagnostics
        audioNotice = audioEngine.audioNotice
    }

    public func selectOutputDevice(uid: String?, name: String? = nil) {
        preferences.selectedOutputDeviceUID = uid
        preferences.selectedOutputDeviceName = name
        deviceMonitor.selectOutputDevice(uid: uid, rememberedName: name)
        audioEngine.selectOutputDevice(uid: uid, rememberedName: name ?? deviceMonitor.rememberedSelectedDeviceName)
        equalizerStore.bindToOutputDevice(
            uid: uid,
            name: name ?? deviceMonitor.currentOutputDeviceName,
            device: deviceMonitor.activeOutputDevice
        )
        audioDiagnostics = audioEngine.diagnostics
        audioNotice = audioEngine.audioNotice
    }

    public func dismissAudioNotice() {
        audioEngine.clearNotice()
        audioNotice = nil
    }

    public func shutdownAudio() {
        audioEngine.shutdown()
        deviceMonitor.stopMonitoring()
    }

    public func playManualTrack(at index: Int) {
        guard queueStore.jumpToManualTrack(at: index) != nil else { return }
        startPlayingCurrentTrackWithSkipFallback(intent: .replace)
    }

    public func playSourceTrack(at index: Int) {
        guard queueStore.jumpToSourceTrack(at: index) != nil else { return }
        startPlayingCurrentTrackWithSkipFallback(intent: .replace)
    }

    public func currentTime() -> TimeInterval {
        if isScrubbing {
            return scrubPreviewTime
        }
        return audioEngine.currentTime()
    }

    public func revealSkippedFileInFinder() {
        guard let banner = skippedFileBanner else { return }
        NSWorkspace.shared.activateFileViewerSelecting([banner.url])
    }

    public func dismissSkippedBanner() {
        bannerDismissTask?.cancel()
        bannerDismissTask = nil
        skippedFileBanner = nil
    }

    public func setEndBehavior(_ behavior: QueueEndBehavior) {
        queueStore.endBehavior = behavior
        preferences.queueEndBehavior = behavior
        refreshGaplessPreparedTrack()
        syncNowPlaying()
    }

    public func syncNowPlaying() {
        nowPlayingController?.update(
            track: currentTrack,
            isPlaying: isPlaying,
            elapsed: currentTime(),
            duration: duration,
            canGoNext: queueStore.canGoNext,
            canGoPrevious: queueStore.canGoPrevious,
            artworkCache: libraryStore.artworkCache
        )
    }

    // MARK: - Private Helpers

    private func handleTrackFinished() {
        hasLoadedCurrentTrack = false
        if queueStore.advanceToNext(nextAlbumProvider: { [weak self] albumID in
            self?.libraryStore.nextAlbum(after: albumID)
        }) != nil {
            startPlayingCurrentTrackWithSkipFallback(intent: .naturalContinuation)
        } else {
            isPlaying = audioEngine.isPlaying
            playbackAnchor = audioEngine.anchor
            syncNowPlaying()
        }
    }

    private func startPlayingCurrentTrackWithSkipFallback(intent: TrackLoadIntent) {
        var skipAttempts = 0
        var loadIntent = intent

        while let track = queueStore.nowPlaying {
            do {
                let info = try audioEngine.loadAndPlay(url: track.url, intent: loadIntent)
                duration = info.duration
                isPlaying = audioEngine.isPlaying
                playbackAnchor = audioEngine.anchor
                audioDiagnostics = audioEngine.diagnostics
                audioNotice = audioEngine.audioNotice
                hasLoadedCurrentTrack = true
                refreshGaplessPreparedTrack()
                syncNowPlaying()
                return
            } catch let error as AudioEngineError {
                switch error {
                case .fileMissing, .unreadableFile:
                    libraryStore.markTrackUnreadable(track.id)
                    showSkippedBanner(for: track)

                    skipAttempts += 1
                    if skipAttempts >= maxConsecutiveSkipAttempts {
                        stopCleanlyAfterFailure()
                        return
                    }

                    guard queueStore.advanceToNext(nextAlbumProvider: { [weak self] albumID in
                        self?.libraryStore.nextAlbum(after: albumID)
                    }) != nil else {
                        stopCleanlyAfterFailure()
                        return
                    }
                    loadIntent = .replace

                case .deviceDisconnected:
                    // Keep the current track intact; do not mark unreadable or skip.
                    // Clear `hasLoadedCurrentTrack` so `play()` after reconnect loads the newly selected track instead of resuming a stale one.
                    hasLoadedCurrentTrack = false
                    audioEngine.pause()
                    isPlaying = false
                    playbackAnchor = audioEngine.anchor
                    audioDiagnostics = audioEngine.diagnostics
                    audioNotice = audioEngine.audioNotice
                    syncNowPlaying()
                    return

                case .engineStartFailed:
                    stopCleanlyAfterFailure()
                    return
                }
            } catch {
                stopCleanlyAfterFailure()
                return
            }
        }

        stopCleanlyAfterFailure()
    }

    private func stopCleanlyAfterFailure() {
        audioEngine.stop()
        isPlaying = false
        duration = 0
        playbackAnchor = nil
        hasLoadedCurrentTrack = false
        syncNowPlaying()
    }

    private func showSkippedBanner(for track: Track) {
        bannerDismissTask?.cancel()

        let notice = SkippedFileNotice(
            id: UUID(),
            fileName: track.url.lastPathComponent,
            url: track.url
        )
        skippedFileBanner = notice

        let noticeID = notice.id
        bannerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            if self.skippedFileBanner?.id == noticeID {
                self.skippedFileBanner = nil
                self.bannerDismissTask = nil
            }
        }
    }

    private func clampTime(_ time: TimeInterval) -> TimeInterval {
        guard duration > 0, time.isFinite else { return 0 }
        return min(max(time, 0), duration)
    }

    /// Keep the engine's prepared/pre-scheduled next file aligned with the live queue.
    private func refreshGaplessPreparedTrack() {
        guard hasLoadedCurrentTrack,
              let current = currentTrack,
              audioEngine.currentFileURL == current.url else {
            return
        }
        audioEngine.prepareGaplessNextTrack(url: upcomingGaplessURL())
    }

    private func upcomingGaplessURL() -> URL? {
        let nextAlbumFirstTrack: Track? = {
            guard queueStore.endBehavior == .nextAlbum,
                  queueStore.manualUpNext.isEmpty,
                  queueStore.sourceUpcoming.isEmpty,
                  !queueStore.isShuffleEnabled,
                  let albumID = queueStore.source?.albumID ?? queueStore.nowPlaying?.albumID else {
                return nil
            }
            return libraryStore.nextAlbum(after: albumID)?.tracks.first
        }()
        return queueStore.peekNextTrack(nextAlbumFirstTrack: nextAlbumFirstTrack)?.url
    }
}
