import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation
import QuartzCore
import os

public enum AudioEngineError: Error, LocalizedError, Sendable, Equatable {
    case fileMissing(URL)
    case unreadableFile(URL, String)
    case engineStartFailed(String)
    case deviceDisconnected(String)

    public var errorDescription: String? {
        switch self {
        case .fileMissing(let url):
            return "Audio file not found: \(url.lastPathComponent)"
        case .unreadableFile(let url, let reason):
            return "Could not read audio file \(url.lastPathComponent): \(reason)"
        case .engineStartFailed(let reason):
            return "Audio engine failed to start: \(reason)"
        case .deviceDisconnected(let name):
            return "«\(name)» disconnected — playback paused"
        }
    }
}

public struct PlaybackAnchor: Equatable, Sendable {
    public let hostTime: TimeInterval
    public let trackTime: TimeInterval
    public let isPlaying: Bool

    public init(hostTime: TimeInterval, trackTime: TimeInterval, isPlaying: Bool) {
        self.hostTime = hostTime
        self.trackTime = trackTime
        self.isPlaying = isPlaying
    }
}

public struct AudioLoadedInfo: Equatable, Sendable {
    public let duration: TimeInterval
    public let sampleRate: Double
    public let channels: Int

    public init(duration: TimeInterval, sampleRate: Double, channels: Int) {
        self.duration = duration
        self.sampleRate = sampleRate
        self.channels = channels
    }
}

/// Why `loadAndPlay` is starting a file. Natural continuation may keep a pre-scheduled
/// same-format tail running; replace always stops the node and starts the requested file.
public enum TrackLoadIntent: Equatable, Sendable {
    /// Manual Next, Previous, album start, or queue jump. The listener interrupted playback.
    case replace
    /// The current track ended on its own. Promote a matching pre-scheduled tail when possible.
    case naturalContinuation
}

/// Thread-safe monotonic generation guard used to invalidate stale `AVAudioPlayerNode` completions.
internal final class PlaybackGenerationGuard: Sendable {
    private let state = OSAllocatedUnfairLock<UInt64>(initialState: 0)

    var current: UInt64 {
        state.withLock { $0 }
    }

    @discardableResult
    func advance() -> UInt64 {
        state.withLock { value in
            value &+= 1
            return value
        }
    }

    func isCurrent(_ generation: UInt64) -> Bool {
        state.withLock { $0 == generation }
    }
}

/// Thread-safe cleanup tracker so `AudioEngine.deinit` can deterministically release
/// CoreAudio Hog Mode and hardware listeners without touching `@MainActor` state.
private final class EngineCleanupToken: Sendable {
    private struct State: Sendable {
        var heldHogDeviceID: AudioDeviceID?
        var hardwareListenerToken: UUID?
    }

    let backend: CoreAudioBackendProtocol
    private let state = OSAllocatedUnfairLock<State>(initialState: State())

    init(backend: CoreAudioBackendProtocol) {
        self.backend = backend
    }

    func setHeldHogDeviceID(_ deviceID: AudioDeviceID?) {
        state.withLock { $0.heldHogDeviceID = deviceID }
    }

    func heldHogDeviceID() -> AudioDeviceID? {
        state.withLock { $0.heldHogDeviceID }
    }

    func setHardwareListenerToken(_ token: UUID?) {
        state.withLock { $0.hardwareListenerToken = token }
    }

    func releaseAll() {
        let snapshot = state.withLock { current -> State in
            let copy = current
            current.heldHogDeviceID = nil
            current.hardwareListenerToken = nil
            return copy
        }
        if let deviceID = snapshot.heldHogDeviceID {
            backend.releaseHogMode(for: deviceID)
        }
        if let token = snapshot.hardwareListenerToken {
            backend.removeHardwareListener(token)
        }
    }

    deinit {
        releaseAll()
    }
}

@MainActor
public final class AudioEngine {
    public private(set) var isPlaying: Bool = false
    public private(set) var duration: TimeInterval = 0
    public private(set) var volume: Float
    public private(set) var anchor: PlaybackAnchor?

    public private(set) var isPureModeEnabled: Bool
    public private(set) var isExclusiveModeEnabled: Bool
    public private(set) var selectedDeviceUID: String?
    public private(set) var diagnostics: AudioPathDiagnostics = .idle
    public private(set) var audioNotice: AudioOutputNotice?

    public var onTrackFinished: (@MainActor () -> Void)?
    public var onDiagnosticsChanged: (@MainActor (AudioPathDiagnostics) -> Void)?
    public var onAudioNotice: (@MainActor (AudioOutputNotice?) -> Void)?
    public var onStateChanged: (@MainActor () -> Void)?
    public var onRTABinsUpdated: (@MainActor ([Float]) -> Void)?

    private struct ReconfigureSuppressionState: Sendable {
        var inProgress: Bool = false
        var suppressUntilHostTime: TimeInterval = 0
    }

    private struct PreparedPipelineStage {
        let file: AVAudioFile
        let sourceFormat: SourceAudioFormat
        let sampleRate: Double
        let channels: Int
        let targetDevice: AudioOutputDevice
        let previousDeviceID: AudioDeviceID?
        let currentDeviceRate: Double
        let rateDecision: SampleRateMatchDecision
        let overrideReason: String?
        let allowHardwareRateSwitch: Bool
        let needsHardwareRateSwitch: Bool
        let targetHardwareRate: Double
    }

    private struct RateResolutionResult {
        let resolvedRate: Double
        let rateConfirmed: Bool
        let actualNeedsResampling: Bool
        let extraNote: String?
        let attemptedRateSwitch: Bool
    }

    private struct TrackPipelineConfig {
        let resolvedRate: Double
        let rateConfirmed: Bool
        let isOutputDeviceBound: Bool
        let actualNeedsResampling: Bool
        let resampler: MasteringResamplerStream?
        let resamplerTargetRate: Double
        let connectionFormat: AVAudioFormat
        let finalTopology: AudioGraphTopology
        let extraNote: String?
    }

    private struct PreparedTrackPayload: @unchecked Sendable {
        let url: URL
        let file: AVAudioFile
        let format: SourceAudioFormat
    }

    private struct PreScheduledGaplessTrack {
        let scheduleID: UUID
        let url: URL
        let file: AVAudioFile
        let sourceFormat: SourceAudioFormat
        let sampleRate: Double
        let channels: Int
        let totalFrames: AVAudioFramePosition
        let duration: TimeInterval
    }

    private let backend: CoreAudioBackendProtocol
    private let cleanupToken: EngineCleanupToken
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var eqEffectNode: AVAudioUnitEffect?
    private var eqAudioUnit: HushParametricEQAudioUnit?
    private var equalizerSnapshot: EqualizerDSPSnapshot = .bypassed
    private var isRTAEnabled: Bool = false
    private var rtaTapNode: AVAudioNode?
    private let rtaTap = EqualizerRTATap()
    private let generationGuard = PlaybackGenerationGuard()
    private let reconfigureSuppression = OSAllocatedUnfairLock<ReconfigureSuppressionState>(initialState: ReconfigureSuppressionState())
    private var hardwareListenerToken: UUID?
    private var configChangeObserver: NotificationObserverToken?
    private var recoveryTask: Task<Void, Never>?
    private var rateSwitchTask: Task<Void, Never>?
    private var prepareNextTask: Task<Void, Never>?
    private var pendingPlayAfterRateSwitch: Bool = false
    private var recoveryAttempts: Int = 0
    private let maxRecoveryAttempts: Int = 2

    internal var internalReconfigureSuppressionWindow: TimeInterval = 0.25
    internal private(set) var reconfigureCountForTesting: Int = 0
    internal var isAVAudioEngineRunningForTesting: Bool { engine.isRunning }
    internal var hasActiveResamplerForTesting: Bool { activeResampler != nil }
    internal var hasScheduledSegmentForTesting: Bool { hasScheduledSegment }
    internal var heldHogDeviceIDForTesting: AudioDeviceID? { cleanupToken.heldHogDeviceID() }
    internal var preparedNextURLForTesting: URL? { preparedNextURL }
    internal var hasPreScheduledNextTrackForTesting: Bool { preScheduledNextTrack != nil }
    internal var preScheduledNextURLForTesting: URL? { preScheduledNextTrack?.url }
    public var currentFileURL: URL? { currentURL }
    internal func waitForPreparedNextTrackForTesting() async {
        await prepareNextTask?.value
    }
    internal func waitForRateSwitchForTesting() async {
        await rateSwitchTask?.value
    }
    internal func waitForConfigurationRecoveryForTesting() async {
        await recoveryTask?.value
    }
    internal private(set) var gaplessSeamlessTransitionCountForTesting: Int = 0
    internal var gaplessPlayerSampleTimeOriginForTesting: AVAudioFramePosition { gaplessPlayerSampleTimeOrigin }
    internal var startEngineOverrideForTesting: (() throws -> Void)?
    internal var resamplerFactoryForTesting: (
        (AVAudioFile, AVAudioPlayerNode, Double, @escaping @Sendable (UInt64) -> Void) -> MasteringResamplerStream?
    )?

    private var rememberedDeviceName: String?
    private var activeDeviceID: AudioDeviceID?
    private var lastConfiguredDeviceID: AudioDeviceID?
    private var activeDeviceSnapshot: AudioOutputDevice?
    private var currentHogStatus: HogModeStatus = .off
    private var currentGraphTopology: AudioGraphTopology = .inactive
    private var activeGraphSampleRate: Double = 0
    private var activeGraphChannels: Int = 0
    private var activeIsResampling: Bool = false
    private var activeResamplingTargetRate: Double?
    private var isDeviceSampleRateConfirmed: Bool = false
    private var isOutputDeviceBound: Bool = false
    private var lastExtraNote: String?

    private var currentURL: URL?
    private var currentFile: AVAudioFile?
    private var currentSourceFormat: SourceAudioFormat?
    private var currentSampleRate: Double = 44_100
    private var currentTotalFrames: AVAudioFramePosition = 0
    private var seekFrameOffset: AVAudioFramePosition = 0
    private var pausedTime: TimeInterval = 0
    private var hasScheduledSegment: Bool = false
    private var activeResampler: MasteringResamplerStream?

    // Pre-opened and optionally pre-scheduled next file for same-rate sample-accurate gapless transitions.
    private var preparedNextURL: URL?
    private var preparedNextFile: AVAudioFile?
    private var preparedNextSourceFormat: SourceAudioFormat?
    private var preScheduledNextTrack: PreScheduledGaplessTrack?
    private var pendingSeamlessTransition: PreScheduledGaplessTrack?
    private var activePromotedScheduleID: UUID?
    private var gaplessPlayerSampleTimeOrigin: AVAudioFramePosition = 0
    private var currentTrackScheduledFrames: AVAudioFramePosition = 0
    /// When true, `seek(to:)` rebuilds the current remainder without putting the old tail back.
    private var suppressGaplessTailRestore: Bool = false

    internal var currentGeneration: UInt64 {
        generationGuard.current
    }

    public init(
        backend: CoreAudioBackendProtocol = CoreAudioHALBackend.shared,
        isPureModeEnabled: Bool = true,
        isExclusiveModeEnabled: Bool = false,
        selectedDeviceUID: String? = nil,
        rememberedDeviceName: String? = nil
    ) {
        self.backend = backend
        self.cleanupToken = EngineCleanupToken(backend: backend)
        self.isPureModeEnabled = isPureModeEnabled
        self.isExclusiveModeEnabled = isExclusiveModeEnabled
        self.selectedDeviceUID = selectedDeviceUID
        self.rememberedDeviceName = rememberedDeviceName
        self.volume = isPureModeEnabled ? 1.0 : 0.85

        engine.attach(playerNode)
        engine.connect(playerNode, to: engine.mainMixerNode, format: nil)
        currentGraphTopology = .viaMainMixer
        applyMixerVolume(volume)

        let token = backend.addHardwareListener { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleHardwareEvent(event)
            }
        }
        hardwareListenerToken = token
        cleanupToken.setHardwareListenerToken(token)

        if let initialDevice = resolveTargetDevice() {
            activeDeviceID = initialDevice.deviceID
            activeDeviceSnapshot = initialDevice
            watchActiveDevice(initialDevice.deviceID)
        } else {
            watchActiveDevice(nil)
        }

        observeConfigurationChanges()
        refreshDiagnostics()
    }

    // MARK: - Public Pure Audio Configuration API

    public func configurePureAudio(isPureModeEnabled: Bool, isExclusiveModeEnabled: Bool) {
        let pureTransitionedToOn = !self.isPureModeEnabled && isPureModeEnabled
        self.isPureModeEnabled = isPureModeEnabled
        self.isExclusiveModeEnabled = isExclusiveModeEnabled

        if pureTransitionedToOn {
            volume = 1.0
        }

        let shouldHoldHog = isPureModeEnabled && isExclusiveModeEnabled
        if currentFile != nil {
            // Stop engine cleanly before acquiring/releasing hog and switching sample rate inside the unified pipeline.
            reconfigureCurrentTrack(preservePosition: true, reason: nil)
        } else {
            if !shouldHoldHog {
                releaseCurrentHogMode()
            } else if let device = resolveTargetDevice() {
                acquireHogIfNeeded(for: device)
            }
            applyMixerVolume(volume)
            refreshDiagnostics()
        }
        onStateChanged?()
    }

    public func selectOutputDevice(uid: String?, rememberedName: String? = nil) {
        // Release hog mode on the old device BEFORE switching.
        releaseCurrentHogMode()

        selectedDeviceUID = uid
        if let rememberedName, !rememberedName.isEmpty {
            rememberedDeviceName = rememberedName
        } else if let uid, let found = backend.device(forUID: uid) {
            rememberedDeviceName = found.name
        } else if uid == nil {
            rememberedDeviceName = nil
        }

        // Switching device explicitly clears any prior disconnect notice for an old device.
        clearNoticeInternal()

        guard let targetDevice = resolveTargetDevice() else {
            watchActiveDevice(nil)
            activeDeviceID = nil
            lastConfiguredDeviceID = nil
            activeDeviceSnapshot = nil
            isDeviceSampleRateConfirmed = false
            isOutputDeviceBound = false
            if isPlaying {
                pause()
            }
            if let uid {
                let name = rememberedDeviceName ?? uid
                setNotice(
                    AudioOutputNotice(
                        message: "«\(name)» disconnected — playback paused",
                        severity: .warning,
                        isDeviceDisconnected: true
                    )
                )
            }
            refreshDiagnostics()
            onStateChanged?()
            return
        }

        rememberedDeviceName = targetDevice.name
        activeDeviceID = targetDevice.deviceID
        activeDeviceSnapshot = targetDevice
        watchActiveDevice(targetDevice.deviceID)

        if currentFile != nil {
            reconfigureCurrentTrack(preservePosition: true, reason: nil)
        } else {
            isOutputDeviceBound = bindOutputDeviceUnit(targetDevice.deviceID)
            lastConfiguredDeviceID = isOutputDeviceBound ? targetDevice.deviceID : nil
            if isPureModeEnabled && isExclusiveModeEnabled {
                acquireHogIfNeeded(for: targetDevice)
            }
            refreshDiagnostics()
        }
        onStateChanged?()
    }

    /// Keep the next file sitting on the same `playerNode` tail as the current track
    /// until the junction. Same URL re-schedules after seek/reconfigure; a new URL
    /// drops a stale tail before opening the replacement file.
    public func prepareGaplessNextTrack(url: URL?) {
        if let url, preparedNextURL == url, preparedNextFile != nil {
            tryPreSchedulePreparedNextTrack()
            return
        }

        if preScheduledNextTrack != nil, preScheduledNextTrack?.url != url {
            dropGaplessTailKeepingCurrentPosition()
        }
        clearPreparedNextTrack()

        guard let url else {
            return
        }

        guard !activeIsResampling, let currentSource = currentSourceFormat else {
            return
        }

        let expectedGeneration = generationGuard.current
        let expectedCurrentURL = currentURL
        let expectedSampleRate = currentSource.sampleRate
        let expectedChannels = currentSource.channels

        // Perform file existence check, AVAudioFile open, and FLAC header inspection off `@MainActor`.
        prepareNextTask = Task { @MainActor [weak self] in
            let payload: PreparedTrackPayload? = await Task.detached(priority: .utility) { () -> PreparedTrackPayload? in
                guard !Task.isCancelled else { return nil }
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                do {
                    let nextFile = try AVAudioFile(forReading: url)
                    guard !Task.isCancelled else { return nil }
                    let nextFormat = PureFileInspector.inspect(url: url, audioFile: nextFile)
                    return PreparedTrackPayload(url: url, file: nextFile, format: nextFormat)
                } catch {
                    return nil
                }
            }.value

            guard let self,
                  !Task.isCancelled,
                  self.generationGuard.isCurrent(expectedGeneration),
                  self.currentURL == expectedCurrentURL,
                  !self.activeIsResampling else {
                return
            }

            self.prepareNextTask = nil
            guard let payload else { return }

            let nextFormat = payload.format
            let nextProcessing = payload.file.processingFormat
            guard abs(nextFormat.sampleRate - expectedSampleRate) < 0.5,
                  nextFormat.channels == expectedChannels,
                  abs(nextProcessing.sampleRate - expectedSampleRate) < 0.5,
                  Int(nextProcessing.channelCount) == expectedChannels,
                  payload.file.length > 0 else {
                return
            }

            self.preparedNextURL = payload.url
            self.preparedNextFile = payload.file
            self.preparedNextSourceFormat = nextFormat
            self.didPrepareGaplessNextTrack()
        }
    }

    public func handleHardwareEvent(_ event: CoreAudioHardwareEvent) {
        switch event {
        case .deviceListChanged:
            handleDeviceTopologyChanged()

        case .defaultOutputDeviceChanged:
            if selectedDeviceUID == nil {
                if let newDefault = backend.defaultOutputDevice(), newDefault.isAlive {
                    let oldID = activeDeviceID
                    if oldID != newDefault.deviceID {
                        releaseCurrentHogMode()
                        activeDeviceID = newDefault.deviceID
                        activeDeviceSnapshot = newDefault
                        watchActiveDevice(newDefault.deviceID)
                        clearNoticeInternal()
                        if currentFile != nil {
                            reconfigureCurrentTrack(preservePosition: true, reason: nil)
                        } else {
                            refreshDiagnostics()
                        }
                        onStateChanged?()
                    }
                } else {
                    handleNoOutputDeviceAvailable()
                }
            } else {
                handleDeviceTopologyChanged()
            }

        case .deviceAliveChanged(let deviceID, let isAlive):
            if let uid = selectedDeviceUID {
                let target = backend.device(forUID: uid)
                if activeDeviceID == deviceID || target?.deviceID == deviceID {
                    if !isAlive {
                        handleSelectedDeviceDisconnected(name: target?.name ?? rememberedDeviceName ?? uid)
                    } else if let target {
                        handleSelectedDeviceReconnected(device: target)
                    }
                }
            } else if activeDeviceID == deviceID && !isAlive {
                handleDeviceTopologyChanged()
            }

        case .deviceSampleRateChanged(let deviceID, let newRate):
            guard deviceID == activeDeviceID else { return }
            if let refreshed = backend.device(forID: deviceID) {
                activeDeviceSnapshot = refreshed
            }
            guard newRate > 0 else {
                isDeviceSampleRateConfirmed = false
                if currentSourceFormat != nil {
                    lastExtraNote = "Device sample rate unavailable"
                }
                refreshDiagnostics()
                onStateChanged?()
                return
            }

            if isReconfigureSuppressed() {
                refreshDiagnostics()
                onStateChanged?()
                return
            }

            if let source = currentSourceFormat, currentFile != nil {
                let graphMatchesRate: Bool
                if activeIsResampling {
                    graphMatchesRate = activeResamplingTargetRate.map { abs($0 - newRate) < 1.0 } ?? false
                } else {
                    graphMatchesRate = abs(newRate - source.sampleRate) < 1.0
                        && abs(activeGraphSampleRate - newRate) < 1.0
                }

                if !graphMatchesRate {
                    let note: String? = abs(newRate - source.sampleRate) < 1.0
                        ? nil
                        : "Device sample rate changed externally to \(AudioRateFormatting.formatKilohertz(newRate))"
                    // Adapt graph / resampler honestly to the external clock without fighting the external app.
                    reconfigureCurrentTrack(
                        preservePosition: true,
                        reason: note,
                        allowHardwareRateSwitch: false
                    )
                    onStateChanged?()
                    return
                }

                isDeviceSampleRateConfirmed = true
                lastExtraNote = nil
            }
            refreshDiagnostics()
            onStateChanged?()

        case .deviceHogModeChanged(let deviceID, let ownerPID):
            guard deviceID == activeDeviceID else { return }
            let myPID = getpid()
            if ownerPID == myPID {
                currentHogStatus = .acquired(pid: myPID)
                cleanupToken.setHeldHogDeviceID(deviceID)
                lastExtraNote = nil
            } else if ownerPID == -1 || ownerPID == 0 {
                let hadHog = currentHogStatus.isAcquired
                let wasBusy: Bool
                if case .busy = currentHogStatus {
                    wasBusy = true
                } else {
                    wasBusy = false
                }
                if hadHog {
                    cleanupToken.setHeldHogDeviceID(nil)
                }
                currentHogStatus = .off

                if isPureModeEnabled && isExclusiveModeEnabled {
                    if isPlaying, let device = activeDeviceSnapshot ?? resolveTargetDevice() {
                        // Attempt to re-acquire Exclusive Mode when Hog becomes free during active playback.
                        let reacquired = backend.acquireHogMode(for: device.deviceID)
                        currentHogStatus = reacquired
                        if reacquired.isAcquired {
                            cleanupToken.setHeldHogDeviceID(device.deviceID)
                            lastExtraNote = nil
                        } else if case .off = reacquired {
                            lastExtraNote = "Exclusive Mode released externally — using Shared Mode"
                        } else {
                            lastExtraNote = hadHog ? "Exclusive Mode released externally" : nil
                        }
                    } else if hadHog || wasBusy {
                        lastExtraNote = "Exclusive Mode released externally — using Shared Mode"
                    } else {
                        lastExtraNote = "Exclusive Mode inactive — using Shared Mode"
                    }
                }
            } else {
                if currentHogStatus.isAcquired {
                    cleanupToken.setHeldHogDeviceID(nil)
                }
                currentHogStatus = .busy(ownerPID: ownerPID)
            }
            refreshDiagnostics()
            onStateChanged?()
        }
    }

    public func shutdown() {
        recoveryTask?.cancel()
        recoveryTask = nil
        cancelRateSwitchTask(releaseSuppression: true)
        generationGuard.advance()
        cancelActiveResampler()
        removeRTATapIfInstalled()
        resetGaplessSchedulingState()
        playerNode.stop()
        playerNode.reset()
        if engine.isRunning {
            engine.stop()
        }
        releaseCurrentHogMode()
        clearPreparedNextTrack()
        resetPlaybackState()
        refreshDiagnostics()
        onStateChanged?()
    }

    public func clearNotice() {
        clearNoticeInternal()
    }

    // MARK: - Equalizer & Optional RTA Control

    /// Applies an immutable 64-bit parametric EQ snapshot from `EqualizerStore`.
    /// Live parameter drags while EQ is active take effect immediately with zero engine restart;
    /// toggling EQ active/bypass cleanly inserts or removes the PEQ node from the audio graph
    /// while preserving Pure Mode and Exclusive/Hog Mode.
    public func applyEqualizerSnapshot(_ snapshot: EqualizerDSPSnapshot) {
        let wasActive = equalizerSnapshot.isProcessingActive
        let isNowActive = snapshot.isProcessingActive
        equalizerSnapshot = snapshot
        eqAudioUnit?.processor.updateSnapshot(snapshot)

        if wasActive != isNowActive, currentFile != nil {
            reconfigureCurrentTrack(preservePosition: true, reason: nil)
            onStateChanged?()
            return
        }

        refreshDiagnostics()
        onStateChanged?()
    }

    /// Enables or disables the optional post-EQ RTA spectrum tap (OFF by default).
    public func setRTAEnabled(_ enabled: Bool) {
        guard isRTAEnabled != enabled else { return }
        isRTAEnabled = enabled
        if enabled {
            installRTATapIfNeeded()
        } else {
            removeRTATapIfInstalled()
            rtaTap.reset()
        }
    }

    // MARK: - Playback API (Preserved)

    @discardableResult
    public func loadAndPlay(url: URL, intent: TrackLoadIntent = .naturalContinuation) throws -> AudioLoadedInfo {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AudioEngineError.fileMissing(url)
        }

        // Case 1 — natural gapless: the current track ended, and the matching same-format
        // file is already rendering from the pre-scheduled tail. Update bookkeeping only.
        if intent == .naturalContinuation,
           let seamless = pendingSeamlessTransition,
           seamless.url == url,
           engine.isRunning,
           activeResampler == nil,
           !activeIsResampling,
           isOutputDeviceBound,
           abs(seamless.sampleRate - activeGraphSampleRate) < 0.5,
           seamless.channels == activeGraphChannels,
           let targetDevice = resolveTargetDevice(),
           activeDeviceID == targetDevice.deviceID {
            _ = generationGuard.advance()
            pendingSeamlessTransition = nil
            preScheduledNextTrack = nil
            clearPreparedNextTrack()

            gaplessPlayerSampleTimeOrigin += currentTrackScheduledFrames
            currentTrackScheduledFrames = seamless.totalFrames
            activePromotedScheduleID = seamless.scheduleID

            activeDeviceSnapshot = targetDevice
            isDeviceSampleRateConfirmed = true
            lastExtraNote = nil

            currentURL = seamless.url
            currentFile = seamless.file
            currentSourceFormat = seamless.sourceFormat
            currentSampleRate = seamless.sampleRate
            currentTotalFrames = seamless.totalFrames
            seekFrameOffset = 0
            pausedTime = 0
            duration = seamless.duration
            hasScheduledSegment = true
            isPlaying = true
            recoveryAttempts = 0
            gaplessSeamlessTransitionCountForTesting += 1

            anchor = PlaybackAnchor(
                hostTime: CACurrentMediaTime(),
                trackTime: 0,
                isPlaying: true
            )

            refreshDiagnostics()
            onStateChanged?()

            return AudioLoadedInfo(
                duration: seamless.duration,
                sampleRate: seamless.sampleRate,
                channels: seamless.channels
            )
        }

        // Case 2 — manual replace, or natural end without a usable tail: do not keep
        // any pre-scheduled audio. Same-rate files take the fast path below; a sample-rate
        // change falls through to Case 3, the full hardware/graph pipeline.
        pendingSeamlessTransition = nil

        // Reuse pre-opened same-rate file when available.
        let audioFile: AVAudioFile
        let sourceFormat: SourceAudioFormat
        if preparedNextURL == url, let cachedFile = preparedNextFile, let cachedFormat = preparedNextSourceFormat {
            audioFile = cachedFile
            sourceFormat = cachedFormat
            clearPreparedNextTrack()
        } else {
            clearPreparedNextTrack()
            do {
                audioFile = try AVAudioFile(forReading: url)
            } catch {
                throw AudioEngineError.unreadableFile(url, error.localizedDescription)
            }
            sourceFormat = PureFileInspector.inspect(url: url, audioFile: audioFile)
        }

        let processingFormat = audioFile.processingFormat
        let sampleRate = sourceFormat.sampleRate > 0 ? sourceFormat.sampleRate : processingFormat.sampleRate
        let channels = sourceFormat.channels > 0 ? sourceFormat.channels : Int(processingFormat.channelCount)
        let totalFrames = audioFile.length

        guard sampleRate > 0, channels > 0, totalFrames > 0 else {
            throw AudioEngineError.unreadableFile(url, "Audio stream has invalid format or zero length")
        }

        // Never silently jump to MacBook speakers when an explicit DAC is selected and missing.
        guard let targetDevice = resolveTargetDevice() else {
            let name = rememberedDeviceName ?? selectedDeviceUID ?? "Output device"
            if isPlaying {
                pause()
            }
            releaseCurrentHogMode()
            setNotice(
                AudioOutputNotice(
                    message: "«\(name)» disconnected — playback paused",
                    severity: .warning,
                    isDeviceDisconnected: true
                )
            )
            refreshDiagnostics()
            throw AudioEngineError.deviceDisconnected(name)
        }

        clearNoticeInternal()
        rememberedDeviceName = targetDevice.name

        let liveRanges = backend.availableSampleRateRanges(for: targetDevice.deviceID)
        let effectiveRanges = liveRanges.isEmpty ? targetDevice.supportedSampleRateRanges : liveRanges
        let currentDeviceRate = backend.nominalSampleRate(for: targetDevice.deviceID) ?? targetDevice.nominalSampleRate
        let rateDecision = SampleRateSelectionPolicy.selectTargetRate(
            for: sampleRate,
            availableRanges: effectiveRanges,
            currentDeviceRate: currentDeviceRate
        )

        let desiredNeedsResampling = rateDecision.requiresResampling
        let desiredTopology = computeDesiredTopology(
            sourceChannels: channels,
            outputChannels: targetDevice.outputChannelCount,
            needsResampling: desiredNeedsResampling
        )

        let canTakeGaplessFastPath = engine.isRunning
            && activeDeviceID == targetDevice.deviceID
            && isOutputDeviceBound
            && !desiredNeedsResampling
            && !activeIsResampling
            && activeResampler == nil
            && currentGraphTopology == desiredTopology
            && activeGraphChannels == channels
            && abs(activeGraphSampleRate - sampleRate) < 0.5
            && abs(processingFormat.sampleRate - sampleRate) < 0.5
            && Int(processingFormat.channelCount) == channels
            && abs(currentDeviceRate - sampleRate) < 1.0

        let trackDuration = Double(totalFrames) / sampleRate
        let generation = generationGuard.advance()

        beginInternalReconfigure()
        let suppressionWindow = canTakeGaplessFastPath ? 0.05 : internalReconfigureSuppressionWindow
        var handedOffSuppression = false
        defer {
            if !handedOffSuppression {
                endInternalReconfigure(suppressionWindow: suppressionWindow)
            }
        }

        if canTakeGaplessFastPath {
            cancelRateSwitchTask(releaseSuppression: false)
            cancelActiveResampler()
            resetGaplessSchedulingState()
            // Case 2: same sample rate, but this is a replace or a missed tail. Restart the node
            // on the running engine. This is an ordinary switch, not a gapless junction.
            playerNode.stop()
            playerNode.reset()

            activeDeviceSnapshot = targetDevice
            isDeviceSampleRateConfirmed = true
            lastExtraNote = nil

            currentURL = url
            currentFile = audioFile
            currentSourceFormat = sourceFormat
            currentSampleRate = sampleRate
            currentTotalFrames = totalFrames
            currentTrackScheduledFrames = totalFrames
            seekFrameOffset = 0
            pausedTime = 0
            duration = trackDuration
            hasScheduledSegment = true

            scheduleFullFile(audioFile, generation: generation)
            playerNode.play()

            isPlaying = true
            recoveryAttempts = 0
            anchor = PlaybackAnchor(
                hostTime: CACurrentMediaTime(),
                trackTime: 0,
                isPlaying: true
            )

            refreshDiagnostics()
            onStateChanged?()

            return AudioLoadedInfo(
                duration: trackDuration,
                sampleRate: sampleRate,
                channels: channels
            )
        }

        // Case 3 — sample rate, channel count, device, or topology changed: stop the graph,
        // switch the DAC clock if needed, and start cleanly. A short pause here is required.
        let stage = preparePipelineStage(
            file: audioFile,
            sourceFormat: sourceFormat,
            sampleRate: sampleRate,
            channels: channels,
            targetDevice: targetDevice,
            previousDeviceID: lastConfiguredDeviceID ?? activeDeviceID,
            overrideReason: nil,
            allowHardwareRateSwitch: true
        )

        if stage.needsHardwareRateSwitch && backend.requiresAsyncSampleRateSwitch {
            // Keep `@MainActor` responsive while awaiting CoreAudio sample-rate confirmation off-main-actor.
            currentURL = url
            currentFile = audioFile
            currentSourceFormat = sourceFormat
            currentSampleRate = sampleRate
            currentTotalFrames = totalFrames
            seekFrameOffset = 0
            pausedTime = 0
            duration = trackDuration
            hasScheduledSegment = false
            isPlaying = false
            isDeviceSampleRateConfirmed = false
            pendingPlayAfterRateSwitch = true
            anchor = PlaybackAnchor(
                hostTime: CACurrentMediaTime(),
                trackTime: 0,
                isPlaying: false
            )
            refreshDiagnostics()

            handedOffSuppression = true
            let backendRef = backend
            let guardRef = generationGuard
            let targetRate = stage.targetHardwareRate
            let deviceID = stage.targetDevice.deviceID

            rateSwitchTask = Task { @MainActor [weak self] in
                let switchResult: Result<Double, Error>
                do {
                    let confirmed = try await backendRef.setNominalSampleRateAsync(targetRate, for: deviceID, timeout: 1.5)
                    switchResult = .success(confirmed)
                } catch {
                    switchResult = .failure(error)
                }

                guard let self, !Task.isCancelled, guardRef.isCurrent(generation) else {
                    return
                }

                self.rateSwitchTask = nil
                let shouldPlay = self.pendingPlayAfterRateSwitch
                self.pendingPlayAfterRateSwitch = false
                defer {
                    self.endInternalReconfigure(suppressionWindow: self.internalReconfigureSuppressionWindow)
                }

                let rateResult = self.resolveRateResult(stage: stage, switchResult: switchResult)
                do {
                    let pipeline = try self.finalizePipelineStage(
                        stage: stage,
                        rateResult: rateResult,
                        shouldStartEngine: shouldPlay
                    )
                    self.commitLoadedTrackPipeline(
                        pipeline,
                        url: url,
                        file: audioFile,
                        sourceFormat: sourceFormat,
                        sampleRate: sampleRate,
                        totalFrames: totalFrames,
                        trackDuration: trackDuration,
                        generation: generation,
                        shouldPlay: shouldPlay
                    )
                } catch {
                    self.resetPlaybackState()
                    self.refreshDiagnostics()
                    self.onStateChanged?()
                }
            }

            return AudioLoadedInfo(
                duration: trackDuration,
                sampleRate: sampleRate,
                channels: channels
            )
        }

        let rateResult = resolveRateImmediately(for: stage)
        let pipeline: TrackPipelineConfig
        do {
            pipeline = try finalizePipelineStage(
                stage: stage,
                rateResult: rateResult,
                shouldStartEngine: true
            )
        } catch {
            resetPlaybackState()
            refreshDiagnostics()
            throw error
        }

        commitLoadedTrackPipeline(
            pipeline,
            url: url,
            file: audioFile,
            sourceFormat: sourceFormat,
            sampleRate: sampleRate,
            totalFrames: totalFrames,
            trackDuration: trackDuration,
            generation: generation,
            shouldPlay: true
        )

        return AudioLoadedInfo(
            duration: trackDuration,
            sampleRate: sampleRate,
            channels: channels
        )
    }

    public func pause() {
        if rateSwitchTask != nil {
            pendingPlayAfterRateSwitch = false
        }
        guard isPlaying else { return }
        let captured = currentTime()
        pausedTime = captured
        playerNode.pause()
        isPlaying = false
        anchor = PlaybackAnchor(
            hostTime: CACurrentMediaTime(),
            trackTime: captured,
            isPlaying: false
        )
    }

    public func resume() {
        if rateSwitchTask != nil {
            pendingPlayAfterRateSwitch = true
            return
        }
        guard !isPlaying, let file = currentFile else { return }

        if selectedDeviceUID != nil, resolveTargetDevice() == nil {
            let name = rememberedDeviceName ?? selectedDeviceUID ?? "Output device"
            setNotice(
                AudioOutputNotice(
                    message: "«\(name)» disconnected — playback paused",
                    severity: .warning,
                    isDeviceDisconnected: true
                )
            )
            refreshDiagnostics()
            return
        }

        if !hasScheduledSegment {
            if pausedTime >= duration, duration > 0 {
                finishPlaybackFromEnd()
                return
            }

            let generation = generationGuard.advance()
            let clamped = clampTime(pausedTime)
            let startFrame = min(max(0, AVAudioFramePosition(clamped * currentSampleRate)), currentTotalFrames)
            let remaining = currentTotalFrames - startFrame
            guard remaining > 0 else {
                finishPlaybackFromEnd()
                return
            }

            seekFrameOffset = startFrame
            resetGaplessSchedulingState()
            currentTrackScheduledFrames = remaining
            hasScheduledSegment = true
            if let resampler = activeResampler {
                resampler.start(fromFrame: startFrame, generation: generation)
            } else {
                scheduleSegment(
                    file: file,
                    startingFrame: startFrame,
                    frameCount: clampedFrameCount(remaining),
                    generation: generation
                )
            }
        }

        do {
            try startEngineIfNeeded()
        } catch {
            activeResampler?.cancelAndWait()
            playerNode.stop()
            playerNode.reset()
            hasScheduledSegment = false
            isPlaying = false
            let time = clampTime(pausedTime)
            anchor = PlaybackAnchor(
                hostTime: CACurrentMediaTime(),
                trackTime: time,
                isPlaying: false
            )
            setNotice(
                AudioOutputNotice(
                    message: "Audio engine failed to start: \(error.localizedDescription)",
                    severity: .warning,
                    isDeviceDisconnected: false
                )
            )
            refreshDiagnostics()
            onStateChanged?()
            return
        }

        playerNode.play()
        isPlaying = true
        let time = clampTime(pausedTime)
        anchor = PlaybackAnchor(
            hostTime: CACurrentMediaTime(),
            trackTime: time,
            isPlaying: true
        )
        tryPreSchedulePreparedNextTrack()
    }

    public func stop() {
        cancelRateSwitchTask(releaseSuppression: true)
        generationGuard.advance()
        cancelActiveResampler()
        removeRTATapIfInstalled()
        clearPreparedNextTrack()
        resetGaplessSchedulingState()
        playerNode.stop()
        playerNode.reset()
        if engine.isRunning {
            engine.stop()
        }
        releaseCurrentHogMode()
        resetPlaybackState()
        refreshDiagnostics()
        onStateChanged?()
    }

    public func seek(to time: TimeInterval) {
        guard let file = currentFile, currentSampleRate > 0, currentTotalFrames > 0 else { return }

        let clamped = clampTime(time)
        let wasPlaying = isPlaying
        cancelRateSwitchTask(releaseSuppression: true)
        let generation = generationGuard.advance()

        // Synchronously drain any in-flight resampler buffer production before resetting `playerNode`.
        activeResampler?.cancel()
        resetGaplessSchedulingState()
        playerNode.stop()
        playerNode.reset()

        let rawStartFrame = AVAudioFramePosition(clamped * currentSampleRate)
        let startFrame = min(max(0, rawStartFrame), currentTotalFrames)
        let remainingFrames = currentTotalFrames - startFrame

        seekFrameOffset = startFrame
        pausedTime = clamped

        guard remainingFrames > 0 else {
            cancelActiveResampler()
            hasScheduledSegment = false
            isPlaying = false
            anchor = PlaybackAnchor(
                hostTime: CACurrentMediaTime(),
                trackTime: duration,
                isPlaying: false
            )
            if wasPlaying {
                onTrackFinished?()
            }
            return
        }

        hasScheduledSegment = true
        currentTrackScheduledFrames = remainingFrames
        if let resampler = activeResampler {
            resampler.start(fromFrame: startFrame, generation: generation)
        } else {
            scheduleSegment(
                file: file,
                startingFrame: startFrame,
                frameCount: clampedFrameCount(remainingFrames),
                generation: generation
            )
        }

        if wasPlaying {
            do {
                try startEngineIfNeeded()
                playerNode.play()
                isPlaying = true
            } catch {
                activeResampler?.cancelAndWait()
                playerNode.stop()
                playerNode.reset()
                hasScheduledSegment = false
                isPlaying = false
                setNotice(
                    AudioOutputNotice(
                        message: "Audio engine failed to start: \(error.localizedDescription)",
                        severity: .warning,
                        isDeviceDisconnected: false
                    )
                )
                refreshDiagnostics()
                onStateChanged?()
            }
        } else {
            isPlaying = false
        }

        anchor = PlaybackAnchor(
            hostTime: CACurrentMediaTime(),
            trackTime: clamped,
            isPlaying: isPlaying
        )

        // Seek rebuilds `playerNode`, so the next file must be placed back on the tail.
        if hasScheduledSegment, isPlaying, !suppressGaplessTailRestore {
            tryPreSchedulePreparedNextTrack()
        }
    }

    public func setVolume(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        let wasUnity = abs(volume - 1.0) < 0.0005
        let isNowUnity = abs(clamped - 1.0) < 0.0005
        volume = clamped

        if isPureModeEnabled && currentFile != nil && wasUnity != isNowUnity {
            let outputChannels = activeDeviceSnapshot?.outputChannelCount ?? 2
            let desiredTopology = computeDesiredTopology(
                sourceChannels: currentSourceFormat?.channels ?? activeGraphChannels,
                outputChannels: outputChannels,
                needsResampling: activeIsResampling
            )
            if desiredTopology != currentGraphTopology {
                reconfigureCurrentTrack(preservePosition: true, reason: nil)
                return
            }
        }

        applyMixerVolume(clamped)
        refreshDiagnostics()
    }

    public func currentTime() -> TimeInterval {
        guard isPlaying else {
            return clampTime(pausedTime)
        }

        guard let nodeTime = playerNode.lastRenderTime,
              nodeTime.isSampleTimeValid,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime),
              currentSampleRate > 0 else {
            return fallbackAnchorTime()
        }

        let playedSamples = max(0, playerTime.sampleTime - gaplessPlayerSampleTimeOrigin)
        let playerSampleRate = playerTime.sampleRate > 0 ? playerTime.sampleRate : currentSampleRate
        let elapsedSeconds = (Double(seekFrameOffset) / currentSampleRate) + (Double(playedSamples) / playerSampleRate)
        return clampTime(elapsedSeconds)
    }

    // MARK: - Graph & CoreAudio Helpers

    private func resolveTargetDevice() -> AudioOutputDevice? {
        if let uid = selectedDeviceUID {
            guard let device = backend.device(forUID: uid), device.isAlive else {
                return nil
            }
            return device
        }
        guard let device = backend.defaultOutputDevice(), device.isAlive else {
            return nil
        }
        return device
    }

    private func computeDesiredTopology(
        sourceChannels: Int,
        outputChannels: Int,
        needsResampling: Bool
    ) -> AudioGraphTopology {
        let isUnity = abs(volume - 1.0) < 0.0005
        let wantsEQ = equalizerSnapshot.isProcessingActive
        let canBypassMixer = isPureModeEnabled && isUnity && !needsResampling && outputChannels > 0 && sourceChannels == outputChannels
        if canBypassMixer {
            return wantsEQ ? .viaEQToOutput : .directToOutput
        }
        return wantsEQ ? .viaEQAndMixer : .viaMainMixer
    }

    @discardableResult
    private func ensureEQNodeAttached() -> AVAudioUnitEffect? {
        if let existing = eqEffectNode {
            eqAudioUnit?.processor.updateSnapshot(equalizerSnapshot)
            return existing
        }
        guard let created = HushParametricEQAudioUnit.makeAudioUnitNode() else {
            return nil
        }
        created.unit.processor.updateSnapshot(equalizerSnapshot)
        engine.attach(created.node)
        eqEffectNode = created.node
        eqAudioUnit = created.unit
        return created.node
    }

    private func removeRTATapIfInstalled() {
        if let node = rtaTapNode {
            node.removeTap(onBus: 0)
            rtaTapNode = nil
        }
    }

    private func installRTATapIfNeeded() {
        guard isRTAEnabled, engine.isRunning, backend is CoreAudioHALBackend else { return }
        removeRTATapIfInstalled()

        let candidateNode: AVAudioNode
        switch currentGraphTopology {
        case .viaEQToOutput:
            candidateNode = eqEffectNode ?? playerNode
        case .viaEQAndMixer, .viaMainMixer:
            candidateNode = engine.mainMixerNode
        case .directToOutput:
            candidateNode = playerNode
        case .inactive:
            return
        }

        let format = candidateNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }

        let tap = rtaTap
        candidateNode.installTap(onBus: 0, bufferSize: AVAudioFrameCount(EqualizerRTATap.fftSize), format: format) { [weak self] buffer, _ in
            tap.ingest(buffer: buffer) { [weak self] bins in
                Task { @MainActor [weak self] in
                    self?.onRTABinsUpdated?(bins)
                }
            }
        }
        rtaTapNode = candidateNode
    }

    private func connectGraph(topology: AudioGraphTopology, format: AVAudioFormat) {
        let isMockBackend = !(backend is CoreAudioHALBackend)
        removeRTATapIfInstalled()
        if engine.isRunning && (currentGraphTopology != topology || isMockBackend) {
            engine.stop()
        }
        if isMockBackend {
            let renderFormat = AVAudioFormat(
                standardFormatWithSampleRate: format.sampleRate,
                channels: format.channelCount
            ) ?? format
            try? engine.enableManualRenderingMode(.offline, format: renderFormat, maximumFrameCount: 4096)
        }
        engine.disconnectNodeOutput(playerNode)
        if let eqNode = eqEffectNode {
            engine.disconnectNodeOutput(eqNode)
        }
        switch topology {
        case .directToOutput:
            engine.disconnectNodeOutput(engine.mainMixerNode)
            engine.connect(playerNode, to: engine.outputNode, format: format)
        case .viaEQToOutput:
            if let eqNode = ensureEQNodeAttached() {
                engine.disconnectNodeOutput(engine.mainMixerNode)
                engine.connect(playerNode, to: eqNode, format: format)
                engine.connect(eqNode, to: engine.outputNode, format: format)
            } else {
                engine.disconnectNodeOutput(engine.mainMixerNode)
                engine.connect(playerNode, to: engine.outputNode, format: format)
            }
        case .viaEQAndMixer:
            if let eqNode = ensureEQNodeAttached() {
                engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
                engine.connect(playerNode, to: eqNode, format: format)
                engine.connect(eqNode, to: engine.mainMixerNode, format: format)
            } else {
                engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
                engine.connect(playerNode, to: engine.mainMixerNode, format: format)
            }
            engine.mainMixerNode.pan = 0
            applyMixerVolume(volume)
        case .viaMainMixer, .inactive:
            // Always reconnect mainMixerNode -> outputNode in case we just left directToOutput.
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
            engine.connect(playerNode, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.pan = 0
            applyMixerVolume(volume)
        }
        currentGraphTopology = topology
    }

    @discardableResult
    private func bindOutputDeviceUnit(_ deviceID: AudioDeviceID) -> Bool {
        let audioUnit: AudioUnit? = (backend is CoreAudioHALBackend) ? engine.outputNode.audioUnit : nil
        return backend.bindOutputUnit(audioUnit, to: deviceID)
    }

    private func watchActiveDevice(_ deviceID: AudioDeviceID?) {
        if let token = hardwareListenerToken {
            backend.watchDevice(deviceID, for: token)
        } else {
            backend.watchDevice(deviceID)
        }
    }

    private func beginInternalReconfigure() {
        recoveryTask?.cancel()
        recoveryTask = nil
        reconfigureSuppression.withLock { state in
            state.inProgress = true
        }
    }

    private func endInternalReconfigure(suppressionWindow: TimeInterval) {
        let now = CACurrentMediaTime()
        reconfigureSuppression.withLock { state in
            state.inProgress = false
            state.suppressUntilHostTime = max(state.suppressUntilHostTime, now + max(0, suppressionWindow))
        }
    }

    private func isReconfigureSuppressed() -> Bool {
        let now = CACurrentMediaTime()
        return reconfigureSuppression.withLock { state in
            state.inProgress || now < state.suppressUntilHostTime
        }
    }

    private func cancelRateSwitchTask(releaseSuppression: Bool) {
        rateSwitchTask?.cancel()
        rateSwitchTask = nil
        pendingPlayAfterRateSwitch = false
        if releaseSuppression {
            endInternalReconfigure(suppressionWindow: 0)
        }
    }

    /// Stage 1 of the unified hardware + graph configuration pipeline:
    /// cancels active resampler/rate switch, stops player/engine, updates device watch,
    /// acquires/releases Exclusive Hog Mode BEFORE touching hardware sample rate, and computes the sample-rate plan.
    private func preparePipelineStage(
        file: AVAudioFile,
        sourceFormat: SourceAudioFormat,
        sampleRate: Double,
        channels: Int,
        targetDevice: AudioOutputDevice,
        previousDeviceID: AudioDeviceID?,
        overrideReason: String?,
        allowHardwareRateSwitch: Bool
    ) -> PreparedPipelineStage {
        cancelRateSwitchTask(releaseSuppression: false)
        cancelActiveResampler()
        resetGaplessSchedulingState()
        playerNode.stop()
        playerNode.reset()

        if previousDeviceID != targetDevice.deviceID {
            releaseCurrentHogMode()
        }

        if engine.isRunning {
            engine.stop()
        }

        activeDeviceID = targetDevice.deviceID
        activeDeviceSnapshot = targetDevice
        watchActiveDevice(targetDevice.deviceID)

        // Acquire/release Hog Mode BEFORE switching sample rate so macOS/other apps cannot hijack the clock mid-switch.
        if isPureModeEnabled && isExclusiveModeEnabled {
            acquireHogIfNeeded(for: targetDevice)
        } else {
            releaseCurrentHogMode()
        }

        let liveRanges = backend.availableSampleRateRanges(for: targetDevice.deviceID)
        let effectiveRanges = liveRanges.isEmpty ? targetDevice.supportedSampleRateRanges : liveRanges
        let currentDeviceRate = backend.nominalSampleRate(for: targetDevice.deviceID) ?? targetDevice.nominalSampleRate
        let rateDecision = SampleRateSelectionPolicy.selectTargetRate(
            for: sampleRate,
            availableRanges: effectiveRanges,
            currentDeviceRate: currentDeviceRate
        )

        let needsHardwareRateSwitch = isPureModeEnabled
            && allowHardwareRateSwitch
            && abs(currentDeviceRate - rateDecision.targetRate) >= 1.0

        return PreparedPipelineStage(
            file: file,
            sourceFormat: sourceFormat,
            sampleRate: sampleRate,
            channels: channels,
            targetDevice: targetDevice,
            previousDeviceID: previousDeviceID,
            currentDeviceRate: currentDeviceRate,
            rateDecision: rateDecision,
            overrideReason: overrideReason,
            allowHardwareRateSwitch: allowHardwareRateSwitch,
            needsHardwareRateSwitch: needsHardwareRateSwitch,
            targetHardwareRate: rateDecision.targetRate
        )
    }

    private func resolveRateImmediately(for stage: PreparedPipelineStage) -> RateResolutionResult {
        if !isPureModeEnabled || !stage.allowHardwareRateSwitch {
            let currentRate = stage.currentDeviceRate
            let needsResampling = currentRate > 0 && abs(currentRate - stage.sampleRate) >= 1.0
            let defaultNote: String? = if !isPureModeEnabled {
                needsResampling ? "Pure Mode disabled — keeping device rate" : nil
            } else {
                nil
            }
            return RateResolutionResult(
                resolvedRate: currentRate,
                rateConfirmed: currentRate > 0,
                actualNeedsResampling: needsResampling,
                extraNote: stage.overrideReason ?? defaultNote,
                attemptedRateSwitch: false
            )
        }

        if !stage.needsHardwareRateSwitch {
            return RateResolutionResult(
                resolvedRate: stage.currentDeviceRate,
                rateConfirmed: stage.currentDeviceRate > 0,
                actualNeedsResampling: stage.rateDecision.requiresResampling,
                extraNote: stage.overrideReason ?? stage.rateDecision.reason,
                attemptedRateSwitch: false
            )
        }

        let switchResult: Result<Double, Error>
        do {
            let rate = try backend.setNominalSampleRate(
                stage.targetHardwareRate,
                for: stage.targetDevice.deviceID,
                timeout: 1.5
            )
            switchResult = .success(rate)
        } catch {
            switchResult = .failure(error)
        }
        return resolveRateResult(stage: stage, switchResult: switchResult)
    }

    private func resolveRateResult(
        stage: PreparedPipelineStage,
        switchResult: Result<Double, Error>
    ) -> RateResolutionResult {
        var resolvedRate = stage.currentDeviceRate
        var rateConfirmed = false
        var actualNeedsResampling = stage.rateDecision.requiresResampling
        var extraNote = stage.overrideReason ?? stage.rateDecision.reason

        if !stage.rateDecision.requiresResampling {
            switch switchResult {
            case .success(let rate):
                resolvedRate = rate
                rateConfirmed = abs(resolvedRate - stage.sampleRate) < 1.0
                if !rateConfirmed {
                    actualNeedsResampling = true
                    extraNote = "Device stayed at \(AudioRateFormatting.formatKilohertz(resolvedRate)) — resampling"
                }
            case .failure(let error):
                resolvedRate = backend.nominalSampleRate(for: stage.targetDevice.deviceID) ?? stage.currentDeviceRate
                rateConfirmed = false
                actualNeedsResampling = abs(resolvedRate - stage.sampleRate) >= 1.0
                extraNote = error.localizedDescription
            }
        } else {
            switch switchResult {
            case .success(let rate):
                resolvedRate = rate
                rateConfirmed = abs(resolvedRate - stage.targetHardwareRate) < 1.0
            case .failure:
                resolvedRate = backend.nominalSampleRate(for: stage.targetDevice.deviceID) ?? stage.currentDeviceRate
                rateConfirmed = false
            }
        }

        return RateResolutionResult(
            resolvedRate: resolvedRate,
            rateConfirmed: rateConfirmed,
            actualNeedsResampling: actualNeedsResampling,
            extraNote: extraNote,
            attemptedRateSwitch: true
        )
    }

    /// Stage 2 of the unified pipeline: refreshes device snapshot, resets AUHAL on hardware rate/device switch,
    /// binds output unit with readback confirmation, configures resampler/graph, and starts engine with `.directToOutput -> .viaMainMixer` fallback.
    private func finalizePipelineStage(
        stage: PreparedPipelineStage,
        rateResult: RateResolutionResult,
        shouldStartEngine: Bool
    ) throws -> TrackPipelineConfig {
        let targetDevice = stage.targetDevice
        var extraNote = rateResult.extraNote

        if let refreshed = backend.device(forID: targetDevice.deviceID) {
            activeDeviceSnapshot = refreshed
        }

        // Refresh AUHAL output node format after a real hardware device or sample-rate switch BEFORE binding.
        if (rateResult.attemptedRateSwitch || stage.previousDeviceID != targetDevice.deviceID) && (backend is CoreAudioHALBackend) {
            if engine.isRunning {
                engine.stop()
            }
            engine.reset()
        }
        let isBound = bindOutputDeviceUnit(targetDevice.deviceID)
        lastConfiguredDeviceID = isBound ? targetDevice.deviceID : nil

        let resamplerTargetRate = rateResult.resolvedRate > 0 ? rateResult.resolvedRate : stage.sampleRate
        let resampler: MasteringResamplerStream?
        if rateResult.actualNeedsResampling {
            resampler = createResampler(file: stage.file, targetSampleRate: resamplerTargetRate)
            if resampler == nil {
                let note = "Software resampler unavailable — falling back to system conversion"
                extraNote = extraNote.map { "\($0) · \(note)" } ?? note
            }
        } else {
            resampler = nil
        }

        var finalTopology = computeDesiredTopology(
            sourceChannels: stage.channels,
            outputChannels: targetDevice.outputChannelCount,
            needsResampling: rateResult.actualNeedsResampling
        )
        let connectionFormat = resampler?.outputFormat ?? stage.file.processingFormat
        connectGraph(topology: finalTopology, format: connectionFormat)

        if shouldStartEngine {
            do {
                try startEngineIfNeeded()
            } catch {
                // If direct output start fails (e.g. driver format quirk), fall back honestly to mixer graph.
                if finalTopology == .directToOutput || finalTopology == .viaEQToOutput {
                    finalTopology = (finalTopology == .viaEQToOutput) ? .viaEQAndMixer : .viaMainMixer
                    connectGraph(topology: finalTopology, format: connectionFormat)
                    do {
                        try startEngineIfNeeded()
                    } catch let fallbackError {
                        releaseCurrentHogMode()
                        resampler?.cancelAndWait()
                        throw AudioEngineError.engineStartFailed(fallbackError.localizedDescription)
                    }
                } else {
                    releaseCurrentHogMode()
                    resampler?.cancelAndWait()
                    throw AudioEngineError.engineStartFailed(error.localizedDescription)
                }
            }
        }

        return TrackPipelineConfig(
            resolvedRate: rateResult.resolvedRate,
            rateConfirmed: rateResult.rateConfirmed,
            isOutputDeviceBound: isBound,
            actualNeedsResampling: rateResult.actualNeedsResampling,
            resampler: resampler,
            resamplerTargetRate: resamplerTargetRate,
            connectionFormat: connectionFormat,
            finalTopology: finalTopology,
            extraNote: extraNote
        )
    }

    private func commitLoadedTrackPipeline(
        _ pipeline: TrackPipelineConfig,
        url: URL,
        file: AVAudioFile,
        sourceFormat: SourceAudioFormat,
        sampleRate: Double,
        totalFrames: AVAudioFramePosition,
        trackDuration: TimeInterval,
        generation: UInt64,
        shouldPlay: Bool
    ) {
        currentURL = url
        currentFile = file
        currentSourceFormat = sourceFormat
        currentSampleRate = sampleRate
        currentTotalFrames = totalFrames
        seekFrameOffset = 0
        pausedTime = 0
        duration = trackDuration
        activeIsResampling = pipeline.actualNeedsResampling
        activeResamplingTargetRate = pipeline.actualNeedsResampling ? pipeline.resamplerTargetRate : nil
        activeGraphSampleRate = pipeline.connectionFormat.sampleRate
        activeGraphChannels = Int(pipeline.connectionFormat.channelCount)
        isDeviceSampleRateConfirmed = pipeline.rateConfirmed
        isOutputDeviceBound = pipeline.isOutputDeviceBound
        lastExtraNote = pipeline.extraNote
        activeResampler = pipeline.resampler

        if shouldPlay {
            hasScheduledSegment = true
            currentTrackScheduledFrames = totalFrames
            if let resampler = pipeline.resampler {
                resampler.start(fromFrame: 0, generation: generation)
            } else {
                scheduleFullFile(file, generation: generation)
            }
            playerNode.play()
            isPlaying = true
            recoveryAttempts = 0
        } else {
            hasScheduledSegment = false
            isPlaying = false
        }

        anchor = PlaybackAnchor(
            hostTime: CACurrentMediaTime(),
            trackTime: 0,
            isPlaying: isPlaying
        )

        refreshDiagnostics()
        onStateChanged?()
    }

    private func commitReconfiguredTrackPipeline(
        _ pipeline: TrackPipelineConfig,
        file: AVAudioFile,
        resumeTime: TimeInterval,
        startFrame: AVAudioFramePosition,
        remainingFrames: AVAudioFramePosition,
        generation: UInt64,
        shouldPlay: Bool
    ) {
        seekFrameOffset = startFrame
        pausedTime = resumeTime
        activeIsResampling = pipeline.actualNeedsResampling
        activeResamplingTargetRate = pipeline.actualNeedsResampling ? pipeline.resamplerTargetRate : nil
        activeGraphSampleRate = pipeline.connectionFormat.sampleRate
        activeGraphChannels = Int(pipeline.connectionFormat.channelCount)
        isDeviceSampleRateConfirmed = pipeline.rateConfirmed
        isOutputDeviceBound = pipeline.isOutputDeviceBound
        lastExtraNote = pipeline.extraNote
        activeResampler = pipeline.resampler

        guard remainingFrames > 0 else {
            cancelActiveResampler()
            hasScheduledSegment = false
            isPlaying = false
            anchor = PlaybackAnchor(
                hostTime: CACurrentMediaTime(),
                trackTime: duration,
                isPlaying: false
            )
            refreshDiagnostics()
            if shouldPlay {
                onTrackFinished?()
            }
            return
        }

        if shouldPlay {
            hasScheduledSegment = true
            currentTrackScheduledFrames = remainingFrames
            if let resampler = pipeline.resampler {
                resampler.start(fromFrame: startFrame, generation: generation)
            } else {
                scheduleSegment(
                    file: file,
                    startingFrame: startFrame,
                    frameCount: clampedFrameCount(remainingFrames),
                    generation: generation
                )
            }
            playerNode.play()
            isPlaying = true
            recoveryAttempts = 0
            tryPreSchedulePreparedNextTrack()
        } else {
            hasScheduledSegment = false
            isPlaying = false
        }

        anchor = PlaybackAnchor(
            hostTime: CACurrentMediaTime(),
            trackTime: resumeTime,
            isPlaying: isPlaying
        )
        refreshDiagnostics()
    }

    private func acquireHogIfNeeded(for device: AudioOutputDevice) {
        if case .acquired = currentHogStatus, cleanupToken.heldHogDeviceID() == device.deviceID {
            return
        }
        if let previousHogID = cleanupToken.heldHogDeviceID(), previousHogID != device.deviceID {
            if backend.releaseHogMode(for: previousHogID) {
                cleanupToken.setHeldHogDeviceID(nil)
            }
        }
        let status = backend.acquireHogMode(for: device.deviceID)
        currentHogStatus = status
        if status.isAcquired {
            cleanupToken.setHeldHogDeviceID(device.deviceID)
        } else if cleanupToken.heldHogDeviceID() == device.deviceID {
            cleanupToken.setHeldHogDeviceID(nil)
        }
    }

    private func releaseCurrentHogMode() {
        if let hogDeviceID = cleanupToken.heldHogDeviceID() {
            let released = backend.releaseHogMode(for: hogDeviceID)
            if released {
                cleanupToken.setHeldHogDeviceID(nil)
                currentHogStatus = .off
            } else {
                // Retain heldHogDeviceID so subsequent release/shutdown/deinit retries until confirmed.
                currentHogStatus = .acquired(pid: getpid())
            }
        } else {
            currentHogStatus = .off
        }
    }

    private func createResampler(file: AVAudioFile, targetSampleRate: Double) -> MasteringResamplerStream? {
        let guardRef = generationGuard
        let completion: @Sendable (UInt64) -> Void = { [weak self, guardRef] generation in
            guard guardRef.isCurrent(generation) else { return }
            Task { @MainActor [weak self, guardRef] in
                guard let self, guardRef.isCurrent(generation) else { return }
                self.handlePlaybackCompleted(for: generation)
            }
        }
        if let factory = resamplerFactoryForTesting {
            return factory(file, playerNode, targetSampleRate, completion)
        }
        return MasteringResamplerStream(
            file: file,
            playerNode: playerNode,
            targetSampleRate: targetSampleRate,
            onFinished: completion
        )
    }

    private func cancelActiveResampler() {
        activeResampler?.cancelAndWait()
        activeResampler = nil
    }

    private func clearPreparedNextTrack() {
        prepareNextTask?.cancel()
        prepareNextTask = nil
        preparedNextURL = nil
        preparedNextFile = nil
        preparedNextSourceFormat = nil
    }

    /// Rebuild the current remainder so a stale pre-scheduled next file cannot play at the junction.
    private func dropGaplessTailKeepingCurrentPosition() {
        guard currentFile != nil else {
            preScheduledNextTrack = nil
            pendingSeamlessTransition = nil
            return
        }
        suppressGaplessTailRestore = true
        defer { suppressGaplessTailRestore = false }
        let time = isPlaying ? currentTime() : pausedTime
        seek(to: time)
    }

    private func resetGaplessSchedulingState() {
        preScheduledNextTrack = nil
        pendingSeamlessTransition = nil
        activePromotedScheduleID = nil
        gaplessPlayerSampleTimeOrigin = 0
        currentTrackScheduledFrames = 0
    }

    private func didPrepareGaplessNextTrack() {
        tryPreSchedulePreparedNextTrack()
    }

    private func tryPreSchedulePreparedNextTrack() {
        guard preScheduledNextTrack == nil,
              pendingSeamlessTransition == nil,
              isPlaying,
              engine.isRunning,
              hasScheduledSegment,
              !activeIsResampling,
              activeResampler == nil,
              rateSwitchTask == nil,
              isOutputDeviceBound,
              let nextURL = preparedNextURL,
              let nextFile = preparedNextFile,
              let nextFormat = preparedNextSourceFormat,
              let currentSource = currentSourceFormat,
              nextFile.length > 0 else {
            return
        }

        let nextSampleRate = nextFormat.sampleRate > 0 ? nextFormat.sampleRate : nextFile.processingFormat.sampleRate
        let nextChannels = nextFormat.channels > 0 ? nextFormat.channels : Int(nextFile.processingFormat.channelCount)
        guard abs(nextSampleRate - currentSource.sampleRate) < 0.5,
              nextChannels == currentSource.channels,
              abs(nextFile.processingFormat.sampleRate - activeGraphSampleRate) < 0.5,
              Int(nextFile.processingFormat.channelCount) == activeGraphChannels else {
            return
        }

        let scheduleID = UUID()
        let nextTotalFrames = nextFile.length
        let nextDuration = Double(nextTotalFrames) / nextSampleRate

        playerNode.scheduleFile(nextFile, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handlePreScheduledTrackCompleted(scheduleID: scheduleID)
            }
        }

        preScheduledNextTrack = PreScheduledGaplessTrack(
            scheduleID: scheduleID,
            url: nextURL,
            file: nextFile,
            sourceFormat: nextFormat,
            sampleRate: nextSampleRate,
            channels: nextChannels,
            totalFrames: nextTotalFrames,
            duration: nextDuration
        )
    }

    private func handlePreScheduledTrackCompleted(scheduleID: UUID) {
        guard activePromotedScheduleID == scheduleID, isPlaying else { return }
        activePromotedScheduleID = nil
        finishPlaybackFromEnd()
    }

    private func startEngineIfNeeded() throws {
        if let override = startEngineOverrideForTesting {
            try override()
            return
        }
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
        if isRTAEnabled {
            installRTATapIfNeeded()
        }
    }

    private func applyMixerVolume(_ linearValue: Float) {
        if isPureModeEnabled {
            engine.mainMixerNode.outputVolume = linearValue
        } else {
            // Gentle perceptual curve for comfortable low-volume listening.
            engine.mainMixerNode.outputVolume = powf(linearValue, 1.5)
        }
    }

    private func clampTime(_ time: TimeInterval) -> TimeInterval {
        guard duration > 0 else { return 0 }
        return min(max(time, 0), duration)
    }

    private func clampedFrameCount(_ frames: AVAudioFramePosition) -> AVAudioFrameCount {
        AVAudioFrameCount(min(max(frames, 1), AVAudioFramePosition(UInt32.max)))
    }

    private func fallbackAnchorTime() -> TimeInterval {
        if let anchor, anchor.isPlaying {
            let elapsed = anchor.trackTime + max(0, CACurrentMediaTime() - anchor.hostTime)
            return clampTime(elapsed)
        }
        return clampTime(pausedTime)
    }

    private func resetPlaybackState() {
        currentURL = nil
        currentFile = nil
        currentSourceFormat = nil
        currentSampleRate = 44_100
        currentTotalFrames = 0
        seekFrameOffset = 0
        pausedTime = 0
        duration = 0
        isPlaying = false
        hasScheduledSegment = false
        activeIsResampling = false
        activeResamplingTargetRate = nil
        activeGraphSampleRate = 0
        activeGraphChannels = 0
        lastExtraNote = nil
        anchor = nil
    }

    private func refreshDiagnostics() {
        let device = activeDeviceSnapshot ?? resolveTargetDevice()
        let liveNominalRate: Double
        if let device {
            liveNominalRate = backend.nominalSampleRate(for: device.deviceID) ?? 0
        } else {
            liveNominalRate = 0
        }
        let liveActualRate = device.flatMap { backend.actualSampleRate(for: $0.deviceID) }
        let deviceName = device?.name ?? rememberedDeviceName ?? "System Output"
        let deviceUID = device?.uid ?? selectedDeviceUID
        let outputChannels = device?.outputChannelCount ?? 2

        let activeDSPs: [String] = equalizerSnapshot.dspDescription.map { [$0] } ?? []
        let combinedExtraNote: String? = {
            if !equalizerSnapshot.isProcessingActive, let hwPreset = equalizerSnapshot.hardwareActivePresetName {
                let hwNote = "Hardware DAC EQ: \(hwPreset)"
                if let lastExtraNote, !lastExtraNote.isEmpty {
                    return "\(lastExtraNote) · \(hwNote)"
                }
                return hwNote
            }
            return lastExtraNote
        }()

        let updated = AudioPathDiagnostics.evaluate(
            sourceFormat: currentSourceFormat,
            deviceName: deviceName,
            deviceUID: deviceUID,
            deviceNominalSampleRate: liveNominalRate,
            deviceActualSampleRate: liveActualRate,
            isDeviceSampleRateConfirmed: isDeviceSampleRateConfirmed,
            outputChannelCount: outputChannels,
            isPureModeEnabled: isPureModeEnabled,
            isExclusiveRequested: isPureModeEnabled && isExclusiveModeEnabled,
            hogStatus: currentHogStatus,
            graphTopology: currentFile == nil ? .inactive : currentGraphTopology,
            isResampling: activeIsResampling,
            digitalVolume: volume,
            activeDSPDescriptions: activeDSPs,
            extraNote: combinedExtraNote,
            isOutputDeviceBound: currentFile == nil ? true : isOutputDeviceBound,
            activeGraphSampleRate: currentFile == nil ? nil : activeGraphSampleRate,
            activeGraphChannels: currentFile == nil ? nil : activeGraphChannels
        )

        if updated != diagnostics {
            diagnostics = updated
            onDiagnosticsChanged?(updated)
        }
    }

    private func setNotice(_ notice: AudioOutputNotice) {
        if audioNotice != notice {
            audioNotice = notice
            onAudioNotice?(notice)
        }
    }

    private func clearNoticeInternal() {
        if audioNotice != nil {
            audioNotice = nil
            onAudioNotice?(nil)
        }
    }

    // MARK: - Scheduling

    private func scheduleFullFile(_ file: AVAudioFile, generation: UInt64) {
        let guardRef = generationGuard
        playerNode.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { [weak self, guardRef] _ in
            guard guardRef.isCurrent(generation) else { return }
            Task { @MainActor [weak self, guardRef] in
                guard let self, guardRef.isCurrent(generation) else { return }
                self.handlePlaybackCompleted(for: generation)
            }
        }
    }

    private func scheduleSegment(
        file: AVAudioFile,
        startingFrame: AVAudioFramePosition,
        frameCount: AVAudioFrameCount,
        generation: UInt64
    ) {
        let guardRef = generationGuard
        playerNode.scheduleSegment(
            file,
            startingFrame: startingFrame,
            frameCount: frameCount,
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self, guardRef] _ in
            guard guardRef.isCurrent(generation) else { return }
            Task { @MainActor [weak self, guardRef] in
                guard let self, guardRef.isCurrent(generation) else { return }
                self.handlePlaybackCompleted(for: generation)
            }
        }
    }

    private func handlePlaybackCompleted(for generation: UInt64) {
        guard generationGuard.isCurrent(generation), isPlaying else { return }
        finishPlaybackFromEnd()
    }

    internal func finishPlaybackFromEndForTesting() {
        finishPlaybackFromEnd()
    }

    private func finishPlaybackFromEnd() {
        cancelRateSwitchTask(releaseSuppression: false)
        cancelActiveResampler()

        // Offer seamless gapless promotion only if the pre-scheduled track still matches the current prepared next URL.
        if let candidate = preScheduledNextTrack, candidate.url == preparedNextURL {
            pendingSeamlessTransition = candidate
        } else {
            pendingSeamlessTransition = nil
        }
        preScheduledNextTrack = nil

        hasScheduledSegment = false
        isPlaying = false
        pausedTime = duration
        anchor = PlaybackAnchor(
            hostTime: CACurrentMediaTime(),
            trackTime: duration,
            isPlaying: false
        )
        let generationAtFinish = generationGuard.current
        onTrackFinished?()

        // If `onTrackFinished` did not promote the pre-scheduled next track (e.g. `QueueEndBehavior.stop`
        // or queue changed), flush `playerNode` so the pre-scheduled audio cannot continue playing.
        if pendingSeamlessTransition != nil {
            pendingSeamlessTransition = nil
            resetGaplessSchedulingState()
            playerNode.stop()
            playerNode.reset()
        }

        // If `onTrackFinished` did not start a next track (e.g. `QueueEndBehavior.stop` or no handler),
        // stop `AVAudioEngine` and release Exclusive Hog Mode so we never hold the DAC idle.
        if !isPlaying && rateSwitchTask == nil && generationGuard.isCurrent(generationAtFinish) {
            if engine.isRunning {
                engine.stop()
            }
            releaseCurrentHogMode()
            refreshDiagnostics()
            onStateChanged?()
        }
    }

    // MARK: - Device Disconnect / Reconnect & Reconfigure

    private func handleDeviceTopologyChanged() {
        if let uid = selectedDeviceUID {
            if let target = backend.device(forUID: uid), target.isAlive {
                let wasDisconnected = audioNotice?.isDeviceDisconnected == true
                if wasDisconnected || activeDeviceID != target.deviceID {
                    handleSelectedDeviceReconnected(device: target)
                } else {
                    activeDeviceSnapshot = target
                    refreshDiagnostics()
                }
            } else {
                handleSelectedDeviceDisconnected(name: rememberedDeviceName ?? uid)
            }
        } else {
            if let newDefault = backend.defaultOutputDevice(), newDefault.isAlive {
                clearNoticeInternal()
                if activeDeviceID != newDefault.deviceID {
                    releaseCurrentHogMode()
                    activeDeviceID = newDefault.deviceID
                    activeDeviceSnapshot = newDefault
                    watchActiveDevice(newDefault.deviceID)
                    if currentFile != nil {
                        reconfigureCurrentTrack(preservePosition: true, reason: nil)
                    } else {
                        refreshDiagnostics()
                    }
                    onStateChanged?()
                } else {
                    activeDeviceSnapshot = newDefault
                    refreshDiagnostics()
                }
            } else {
                handleNoOutputDeviceAvailable()
            }
        }
    }

    private func handleNoOutputDeviceAvailable() {
        cancelRateSwitchTask(releaseSuppression: true)
        generationGuard.advance()
        if isPlaying {
            let captured = currentTime()
            pausedTime = captured
            isPlaying = false
            anchor = PlaybackAnchor(
                hostTime: CACurrentMediaTime(),
                trackTime: captured,
                isPlaying: false
            )
        }
        cancelActiveResampler()
        resetGaplessSchedulingState()
        playerNode.stop()
        playerNode.reset()
        if engine.isRunning {
            engine.stop()
        }
        hasScheduledSegment = false
        releaseCurrentHogMode()
        watchActiveDevice(nil)
        activeDeviceID = nil
        lastConfiguredDeviceID = nil
        activeDeviceSnapshot = nil
        isDeviceSampleRateConfirmed = false
        isOutputDeviceBound = false
        setNotice(
            AudioOutputNotice(
                message: "No audio output device available — playback paused",
                severity: .warning,
                isDeviceDisconnected: true
            )
        )
        refreshDiagnostics()
        onStateChanged?()
    }

    private func handleSelectedDeviceDisconnected(name: String) {
        cancelRateSwitchTask(releaseSuppression: true)
        generationGuard.advance()
        let wasPlaying = isPlaying
        if wasPlaying {
            let captured = currentTime()
            pausedTime = captured
            isPlaying = false
            anchor = PlaybackAnchor(
                hostTime: CACurrentMediaTime(),
                trackTime: captured,
                isPlaying: false
            )
        }
        cancelActiveResampler()
        resetGaplessSchedulingState()
        playerNode.stop()
        playerNode.reset()
        if engine.isRunning {
            engine.stop()
        }
        hasScheduledSegment = false
        releaseCurrentHogMode()
        watchActiveDevice(nil)
        activeDeviceID = nil
        lastConfiguredDeviceID = nil
        activeDeviceSnapshot = nil
        isDeviceSampleRateConfirmed = false
        isOutputDeviceBound = false
        setNotice(
            AudioOutputNotice(
                message: "«\(name)» disconnected — playback paused",
                severity: .warning,
                isDeviceDisconnected: true
            )
        )
        refreshDiagnostics()
        onStateChanged?()
    }

    private func handleSelectedDeviceReconnected(device: AudioOutputDevice) {
        rememberedDeviceName = device.name
        activeDeviceID = device.deviceID
        activeDeviceSnapshot = device
        watchActiveDevice(device.deviceID)
        clearNoticeInternal()
        if currentFile != nil {
            reconfigureCurrentTrack(preservePosition: true, reason: nil)
        } else {
            isOutputDeviceBound = bindOutputDeviceUnit(device.deviceID)
            lastConfiguredDeviceID = isOutputDeviceBound ? device.deviceID : nil
            if isPureModeEnabled && isExclusiveModeEnabled {
                acquireHogIfNeeded(for: device)
            }
            refreshDiagnostics()
        }
        onStateChanged?()
    }

    private func reconfigureCurrentTrack(
        preservePosition: Bool,
        reason: String?,
        allowHardwareRateSwitch: Bool = true
    ) {
        guard let file = currentFile,
              let sourceFormat = currentSourceFormat,
              currentSampleRate > 0,
              currentTotalFrames > 0 else {
            refreshDiagnostics()
            return
        }

        guard let targetDevice = resolveTargetDevice() else {
            handleSelectedDeviceDisconnected(name: rememberedDeviceName ?? selectedDeviceUID ?? "Output device")
            return
        }

        reconfigureCountForTesting += 1

        let resumeTime = preservePosition ? currentTime() : 0
        let wasPlaying = isPlaying
        let previousDeviceID = lastConfiguredDeviceID ?? activeDeviceID
        let generation = generationGuard.advance()

        let rawStartFrame = AVAudioFramePosition(resumeTime * currentSampleRate)
        let startFrame = min(max(0, rawStartFrame), currentTotalFrames)
        let remainingFrames = currentTotalFrames - startFrame

        beginInternalReconfigure()
        var handedOffSuppression = false
        defer {
            if !handedOffSuppression {
                endInternalReconfigure(suppressionWindow: internalReconfigureSuppressionWindow)
            }
        }

        let stage = preparePipelineStage(
            file: file,
            sourceFormat: sourceFormat,
            sampleRate: sourceFormat.sampleRate > 0 ? sourceFormat.sampleRate : currentSampleRate,
            channels: sourceFormat.channels > 0 ? sourceFormat.channels : Int(file.processingFormat.channelCount),
            targetDevice: targetDevice,
            previousDeviceID: previousDeviceID,
            overrideReason: reason,
            allowHardwareRateSwitch: allowHardwareRateSwitch
        )

        let desiredPlay = wasPlaying && remainingFrames > 0
        if stage.needsHardwareRateSwitch && backend.requiresAsyncSampleRateSwitch {
            seekFrameOffset = startFrame
            pausedTime = resumeTime
            hasScheduledSegment = false
            isPlaying = false
            isDeviceSampleRateConfirmed = false
            pendingPlayAfterRateSwitch = desiredPlay
            anchor = PlaybackAnchor(
                hostTime: CACurrentMediaTime(),
                trackTime: resumeTime,
                isPlaying: false
            )
            refreshDiagnostics()

            handedOffSuppression = true
            let backendRef = backend
            let guardRef = generationGuard
            let targetRate = stage.targetHardwareRate
            let deviceID = stage.targetDevice.deviceID

            rateSwitchTask = Task { @MainActor [weak self] in
                let switchResult: Result<Double, Error>
                do {
                    let confirmed = try await backendRef.setNominalSampleRateAsync(targetRate, for: deviceID, timeout: 1.5)
                    switchResult = .success(confirmed)
                } catch {
                    switchResult = .failure(error)
                }

                guard let self, !Task.isCancelled, guardRef.isCurrent(generation) else {
                    return
                }

                self.rateSwitchTask = nil
                let shouldPlay = self.pendingPlayAfterRateSwitch
                self.pendingPlayAfterRateSwitch = false
                defer {
                    self.endInternalReconfigure(suppressionWindow: self.internalReconfigureSuppressionWindow)
                }

                let rateResult = self.resolveRateResult(stage: stage, switchResult: switchResult)
                do {
                    let pipeline = try self.finalizePipelineStage(
                        stage: stage,
                        rateResult: rateResult,
                        shouldStartEngine: shouldPlay
                    )
                    self.commitReconfiguredTrackPipeline(
                        pipeline,
                        file: file,
                        resumeTime: resumeTime,
                        startFrame: startFrame,
                        remainingFrames: remainingFrames,
                        generation: generation,
                        shouldPlay: shouldPlay
                    )
                    self.onStateChanged?()
                } catch {
                    self.activeResampler = nil
                    self.hasScheduledSegment = false
                    self.isPlaying = false
                    self.isOutputDeviceBound = false
                    self.pausedTime = resumeTime
                    self.anchor = PlaybackAnchor(
                        hostTime: CACurrentMediaTime(),
                        trackTime: resumeTime,
                        isPlaying: false
                    )
                    self.refreshDiagnostics()
                    self.onStateChanged?()
                }
            }
            return
        }

        let rateResult = resolveRateImmediately(for: stage)
        let pipeline: TrackPipelineConfig
        do {
            pipeline = try finalizePipelineStage(
                stage: stage,
                rateResult: rateResult,
                shouldStartEngine: desiredPlay
            )
        } catch {
            activeResampler = nil
            hasScheduledSegment = false
            isPlaying = false
            isOutputDeviceBound = false
            pausedTime = resumeTime
            anchor = PlaybackAnchor(
                hostTime: CACurrentMediaTime(),
                trackTime: resumeTime,
                isPlaying: false
            )
            refreshDiagnostics()
            return
        }

        commitReconfiguredTrackPipeline(
            pipeline,
            file: file,
            resumeTime: resumeTime,
            startFrame: startFrame,
            remainingFrames: remainingFrames,
            generation: generation,
            shouldPlay: desiredPlay
        )
    }

    // MARK: - AVAudioEngineConfigurationChange Recovery

    internal func simulateConfigurationChangeNotificationForTesting() {
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
    }

    private func observeConfigurationChanges() {
        let suppression = reconfigureSuppression
        configChangeObserver = NotificationObserverToken(
            name: .AVAudioEngineConfigurationChange,
            object: engine
        ) { [weak self, suppression] in
            let now = CACurrentMediaTime()
            let suppressed = suppression.withLock { state in
                state.inProgress || now < state.suppressUntilHostTime
            }
            guard !suppressed else { return }
            Task { @MainActor [weak self] in
                self?.scheduleConfigurationChangeRecovery()
            }
        }
    }

    private func scheduleConfigurationChangeRecovery() {
        guard !isReconfigureSuppressed() else { return }
        recoveryTask?.cancel()
        recoveryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(80))
            } catch {
                return
            }
            guard let self else { return }
            self.handleEngineConfigurationChange()
        }
    }

    private func handleEngineConfigurationChange() {
        guard !isReconfigureSuppressed() else { return }
        guard recoveryAttempts < maxRecoveryAttempts else {
            isPlaying = false
            releaseCurrentHogMode()
            setNotice(
                AudioOutputNotice(
                    message: "Audio output configuration changed repeatedly — playback paused",
                    severity: .warning,
                    isDeviceDisconnected: false
                )
            )
            refreshDiagnostics()
            onStateChanged?()
            return
        }
        recoveryAttempts += 1

        if selectedDeviceUID != nil, resolveTargetDevice() == nil {
            handleSelectedDeviceDisconnected(name: rememberedDeviceName ?? selectedDeviceUID ?? "Output device")
            return
        }

        guard currentFile != nil, currentSampleRate > 0, currentTotalFrames > 0 else {
            beginInternalReconfigure()
            defer { endInternalReconfigure(suppressionWindow: internalReconfigureSuppressionWindow) }
            engine.disconnectNodeOutput(playerNode)
            engine.connect(playerNode, to: engine.mainMixerNode, format: nil)
            currentGraphTopology = .viaMainMixer
            applyMixerVolume(volume)
            refreshDiagnostics()
            recoveryAttempts = 0
            return
        }

        reconfigureCurrentTrack(preservePosition: true, reason: nil)
        onStateChanged?()
    }
}

/// Releases a `NotificationCenter` block observer automatically on `deinit`.
private final class NotificationObserverToken: @unchecked Sendable {
    private let lock = NSLock()
    private var observer: NSObjectProtocol?

    init(name: Notification.Name, object: AnyObject, handler: @escaping @Sendable () -> Void) {
        let token = NotificationCenter.default.addObserver(
            forName: name,
            object: object,
            queue: nil
        ) { _ in
            handler()
        }
        lock.withLock { observer = token }
    }

    deinit {
        let token = lock.withLock { () -> NSObjectProtocol? in
            let current = observer
            observer = nil
            return current
        }
        if let token {
            NotificationCenter.default.removeObserver(token)
        }
    }
}
