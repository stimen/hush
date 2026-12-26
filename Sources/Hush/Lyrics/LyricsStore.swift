import Foundation
import Observation

/// Coordinates Focus Mode Lyrics state (`⌘L`) across the 3-tier resolution pipeline:
/// 1. Local sidecar `.lrc` / embedded FLAC or AVAsset `LYRICS` tags (instant, offline)
/// 2. Hush disk cache (`~/Library/Application Support/Hush/Lyrics/`) (instant, offline)
/// 3. Online LRCLIB lookup (`https://lrclib.net`) -> cached locally
/// 4. On-device WhisperKit CoreML neural transcription on Apple Silicon -> cached locally
@Observable
@MainActor
public final class LyricsStore {
    public private(set) var isLyricsVisible: Bool = false
    public private(set) var state: LyricsLoadState = .idle
    public private(set) var activeTrackID: String?
    public private(set) var cacheRevision: Int = 0

    public var fontStyle: LyricsFontStyle {
        didSet {
            preferences.lyricsFontStyle = fontStyle
        }
    }

    public var whisperVariant: WhisperModelVariant {
        didSet {
            preferences.whisperModelVariant = whisperVariant
        }
    }

    @ObservationIgnored private let cacheStore: LyricsCacheStore
    @ObservationIgnored private let lrclibClient: LRCLIBClient
    @ObservationIgnored private let whisperTranscriber: WhisperLyricsTranscriber
    @ObservationIgnored private let preferences: HushPreferences
    @ObservationIgnored private var activeTask: Task<Void, Never>?
    @ObservationIgnored private var activeTrack: Track?

    public init(
        cacheStore: LyricsCacheStore = LyricsCacheStore(),
        lrclibClient: LRCLIBClient = LRCLIBClient(),
        whisperTranscriber: WhisperLyricsTranscriber = WhisperLyricsTranscriber(),
        preferences: HushPreferences = .shared
    ) {
        self.cacheStore = cacheStore
        self.lrclibClient = lrclibClient
        self.whisperTranscriber = whisperTranscriber
        self.preferences = preferences
        self.fontStyle = preferences.lyricsFontStyle
        self.whisperVariant = preferences.whisperModelVariant
    }

    // MARK: - Visibility & Track Binding

    public func toggleVisibility(for track: Track?) {
        setVisible(!isLyricsVisible, for: track)
    }

    public func setVisible(_ visible: Bool, for track: Track?) {
        isLyricsVisible = visible
        if visible {
            loadLyricsIfNeeded(for: track)
        }
    }

    public func handleTrackChange(_ track: Track?) {
        guard track?.id != activeTrackID else { return }
        activeTask?.cancel()
        activeTask = nil
        activeTrack = track
        activeTrackID = track?.id
        state = .idle

        if isLyricsVisible {
            loadLyrics(for: track, forceOnlineRefresh: false)
        }
    }

    public func hasQuickLocalOrCachedLyrics(for track: Track) -> Bool {
        LocalLyricsReader.hasSidecarLRC(for: track.url) || cacheStore.hasCachedLyrics(for: track)
    }

    // MARK: - Tier 1 -> 2 -> 3 Automatic Resolution

    public func loadLyricsIfNeeded(for track: Track?) {
        if track?.id == activeTrackID {
            switch state {
            case .loaded, .searchingLocal, .searchingOnline, .downloadingModel, .preparingModel, .transcribing:
                return
            case .idle, .empty, .failed:
                break
            }
        }
        loadLyrics(for: track, forceOnlineRefresh: false)
    }

    public func refreshFromLRCLIB(for track: Track?) {
        loadLyrics(for: track, forceOnlineRefresh: true)
    }

    private func loadLyrics(for track: Track?, forceOnlineRefresh: Bool) {
        activeTask?.cancel()
        activeTask = nil
        activeTrack = track
        activeTrackID = track?.id

        guard let track else {
            state = .idle
            return
        }

        let targetID = track.id
        let cache = cacheStore
        let client = lrclibClient

        state = forceOnlineRefresh ? .searchingOnline : .searchingLocal

        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }

            if !forceOnlineRefresh {
                // Tier 1: Local sidecar .lrc or embedded FLAC/AVAsset tag
                let localDoc = await Task.detached(priority: .userInitiated) {
                    await LocalLyricsReader.readLocalLyrics(for: track)
                }.value

                guard !Task.isCancelled, self.activeTrackID == targetID else { return }
                if let localDoc {
                    self.state = .loaded(localDoc)
                    return
                }

                // Tier 2: Persistent Hush disk cache (LRCLIB or previous Whisper run)
                let cachedDoc = await Task.detached(priority: .userInitiated) {
                    cache.load(for: track)
                }.value

                guard !Task.isCancelled, self.activeTrackID == targetID else { return }
                if let cachedDoc {
                    self.state = .loaded(cachedDoc)
                    return
                }
            }

            // Tier 3: Online LRCLIB database (free, fast, no API key)
            self.state = .searchingOnline
            do {
                let result = try await client.lookup(track: track)
                guard !Task.isCancelled, self.activeTrackID == targetID else { return }

                switch result {
                case .found(let doc):
                    cache.save(doc, for: track)
                    self.cacheRevision += 1
                    self.state = .loaded(doc)
                case .instrumental:
                    self.state = .empty(isInstrumental: true)
                case .notFound:
                    self.state = .empty(isInstrumental: false)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.activeTrackID == targetID else { return }
                // Offline or transient network error: fall back cleanly to empty state so Whisper button is ready.
                self.state = .empty(isInstrumental: false)
            }
        }
    }

    // MARK: - Tier 4: On-Device WhisperKit Neural Transcription

    public func transcribeWithWhisper(for track: Track?) {
        guard let track else { return }

        activeTask?.cancel()
        activeTask = nil
        activeTrack = track
        activeTrackID = track.id

        let targetID = track.id
        let variant = whisperVariant
        let transcriber = whisperTranscriber
        let cache = cacheStore

        state = .preparingModel(variant: variant)

        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }

            do {
                let document = try await transcriber.transcribe(
                    track: track,
                    variant: variant,
                    onProgress: { [weak self] progress in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeTrackID == targetID else { return }
                            switch progress {
                            case .downloadingModel(let fraction, let modelVariant):
                                self.state = .downloadingModel(progress: fraction, variant: modelVariant)
                            case .preparingModel(let modelVariant):
                                self.state = .preparingModel(variant: modelVariant)
                            case .transcribing(let fraction, let partialLines, let modelVariant):
                                self.state = .transcribing(
                                    progress: fraction,
                                    partialLines: partialLines,
                                    variant: modelVariant
                                )
                            }
                        }
                    }
                )

                guard !Task.isCancelled, self.activeTrackID == targetID else { return }
                cache.save(document, for: track)
                self.cacheRevision += 1
                self.state = .loaded(document)
            } catch is CancellationError {
                return
            } catch let whisperError as WhisperTranscriptionError {
                guard !Task.isCancelled, self.activeTrackID == targetID else { return }
                switch whisperError {
                case .noVocalsDetected:
                    self.state = .empty(isInstrumental: true)
                case .cancelled:
                    self.state = .empty(isInstrumental: false)
                case .fileMissing:
                    self.state = .failed(message: whisperError.localizedDescription)
                }
            } catch {
                guard !Task.isCancelled, self.activeTrackID == targetID else { return }
                self.state = .failed(message: error.localizedDescription)
            }
        }
    }

    public func cancelActiveOperation() {
        activeTask?.cancel()
        activeTask = nil
        if state.isWorking {
            state = .empty(isInstrumental: false)
        }
    }

    public func clearCachedLyrics(for track: Track?) {
        guard let track else { return }
        cacheStore.remove(for: track)
        cacheRevision += 1
        loadLyrics(for: track, forceOnlineRefresh: false)
    }

    public func isWhisperModelDownloaded(_ variant: WhisperModelVariant) async -> Bool {
        await whisperTranscriber.isModelDownloaded(variant)
    }
}
