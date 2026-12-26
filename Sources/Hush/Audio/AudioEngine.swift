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

    private let backend: CoreAudioBackendProtocol
    private let cleanupToken: EngineCleanupToken
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let generationGuard = PlaybackGenerationGuard()
    private let isInternalReconfigure = OSAllocatedUnfairLock<Bool>(initialState: false)
    private var configChangeObserver: NotificationObserverToken?
    private var recoveryTask: Task<Void, Never>?
    private var recoveryAttempts: Int = 0
    private let maxRecoveryAttempts: Int = 2

    private var rememberedDeviceName: String?
    private var activeDeviceID: AudioDeviceID?
    private var activeDeviceSnapshot: AudioOutputDevice?
    private var currentHogStatus: HogModeStatus = .off
    private var currentGraphTopology: AudioGraphTopology = .inactive
    private var activeGraphSampleRate: Double = 0
    private var activeGraphChannels: Int = 0
    private var activeIsResampling: Bool = false
    private var activeResamplingTargetRate: Double?
    private var isDeviceSampleRateConfirmed: Bool = false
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

    // Pre-opened next file for same-rate gapless transitions.
    private var preparedNextURL: URL?
    private var preparedNextFile: AVAudioFile?
    private var preparedNextSourceFormat: SourceAudioFormat?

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

        if let initialDevice = resolveTargetDevice() {
            activeDeviceID = initialDevice.deviceID
            activeDeviceSnapshot = initialDevice
            backend.watchDevice(initialDevice.deviceID)
        } else {
            backend.watchDevice(nil)
        }

        let token = backend.addHardwareListener { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleHardwareEvent(event)
            }
        }
        cleanupToken.setHardwareListenerToken(token)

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
        if !shouldHoldHog {
            releaseCurrentHogMode()
        } else if let device = resolveTargetDevice() {
            acquireHogIfNeeded(for: device)
        }

        if currentFile != nil {
            reconfigureCurrentTrack(preservePosition: true, reason: nil)
        } else {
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
            backend.watchDevice(nil)
            activeDeviceID = nil
            activeDeviceSnapshot = nil
            isDeviceSampleRateConfirmed = false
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
        backend.watchDevice(targetDevice.deviceID)

        if currentFile != nil {
            reconfigureCurrentTrack(preservePosition: true, reason: nil)
        } else {
            bindOutputDeviceUnit(targetDevice.deviceID)
            if isPureModeEnabled && isExclusiveModeEnabled {
                acquireHogIfNeeded(for: targetDevice)
            }
            refreshDiagnostics()
        }
        onStateChanged?()
    }

    public func prepareGaplessNextTrack(url: URL?) {
        guard let url else {
            clearPreparedNextTrack()
            return
        }
        guard preparedNextURL != url else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            clearPreparedNextTrack()
            return
        }
        guard !activeIsResampling, let currentSource = currentSourceFormat else {
            clearPreparedNextTrack()
            return
        }
        do {
            let nextFile = try AVAudioFile(forReading: url)
            let nextFormat = PureFileInspector.inspect(url: url, audioFile: nextFile)
            if abs(nextFormat.sampleRate - currentSource.sampleRate) < 0.5
                && nextFormat.channels == currentSource.channels {
                preparedNextURL = url
                preparedNextFile = nextFile
                preparedNextSourceFormat = nextFormat
            } else {
                clearPreparedNextTrack()
            }
        } catch {
            clearPreparedNextTrack()
        }
    }

    public func handleHardwareEvent(_ event: CoreAudioHardwareEvent) {
        switch event {
        case .deviceListChanged:
            handleDeviceTopologyChanged()

        case .defaultOutputDeviceChanged:
            if selectedDeviceUID == nil {
                if let newDefault = backend.defaultOutputDevice() {
                    let oldID = activeDeviceID
                    if oldID != newDefault.deviceID {
                        releaseCurrentHogMode()
                        activeDeviceID = newDefault.deviceID
                        activeDeviceSnapshot = newDefault
                        backend.watchDevice(newDefault.deviceID)
                        if currentFile != nil {
                            reconfigureCurrentTrack(preservePosition: true, reason: nil)
                        } else {
                            refreshDiagnostics()
                        }
                        onStateChanged?()
                    }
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
            if let source = currentSourceFormat {
                let matches = abs(newRate - source.sampleRate) < 1.0
                isDeviceSampleRateConfirmed = true
                if !matches && !activeIsResampling {
                    lastExtraNote = "Device sample rate changed externally to \(AudioRateFormatting.formatKilohertz(newRate))"
                } else {
                    lastExtraNote = nil
                }
            }
            refreshDiagnostics()
            onStateChanged?()

        case .deviceHogModeChanged(let deviceID, let ownerPID):
            guard deviceID == activeDeviceID else { return }
            let myPID = getpid()
            if ownerPID == myPID {
                currentHogStatus = .acquired(pid: myPID)
                cleanupToken.setHeldHogDeviceID(deviceID)
            } else if ownerPID == -1 || ownerPID == 0 {
                if currentHogStatus.isAcquired {
                    cleanupToken.setHeldHogDeviceID(nil)
                }
                currentHogStatus = .off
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
        generationGuard.advance()
        cancelActiveResampler()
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

    // MARK: - Playback API (Preserved)

    @discardableResult
    public func loadAndPlay(url: URL) throws -> AudioLoadedInfo {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AudioEngineError.fileMissing(url)
        }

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
            && !desiredNeedsResampling
            && !activeIsResampling
            && activeResampler == nil
            && currentGraphTopology == desiredTopology
            && activeGraphChannels == channels
            && abs(activeGraphSampleRate - sampleRate) < 0.5
            && abs(currentDeviceRate - sampleRate) < 1.0

        let trackDuration = Double(totalFrames) / sampleRate
        let generation = generationGuard.advance()

        isInternalReconfigure.withLock { $0 = true }
        defer { isInternalReconfigure.withLock { $0 = false } }

        cancelActiveResampler()

        if canTakeGaplessFastPath {
            // Same sample rate, channel count, device, and topology: swap on the running playerNode without tearing down engine/clock.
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
            seekFrameOffset = 0
            pausedTime = 0
            duration = trackDuration
            hasScheduledSegment = true

            scheduleFullFile(audioFile, generation: generation)
            playerNode.play()

            isPlaying = true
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

        // Full path: sample rate change, device switch, topology change, or cold start.
        playerNode.stop()
        playerNode.reset()

        let previousDeviceID = activeDeviceID
        if previousDeviceID != targetDevice.deviceID {
            releaseCurrentHogMode()
        }

        let needsSampleRateSwitch = isPureModeEnabled
            && abs(currentDeviceRate - rateDecision.targetRate) >= 1.0
        if (needsSampleRateSwitch || previousDeviceID != targetDevice.deviceID || desiredTopology != currentGraphTopology) && engine.isRunning {
            engine.stop()
        }

        activeDeviceID = targetDevice.deviceID
        activeDeviceSnapshot = targetDevice
        backend.watchDevice(targetDevice.deviceID)

        var resolvedRate = currentDeviceRate
        var rateConfirmed = false
        var actualNeedsResampling = desiredNeedsResampling
        var extraNote = rateDecision.reason

        if !isPureModeEnabled {
            // Outside Pure Mode, never alter the hardware device clock — honestly report resampling if rates differ.
            resolvedRate = currentDeviceRate
            rateConfirmed = currentDeviceRate > 0
            actualNeedsResampling = currentDeviceRate > 0 && abs(currentDeviceRate - sampleRate) >= 1.0
            extraNote = actualNeedsResampling ? "Pure Mode disabled — keeping device rate" : nil
        } else if !desiredNeedsResampling {
            if abs(currentDeviceRate - rateDecision.targetRate) < 1.0 {
                resolvedRate = currentDeviceRate
                rateConfirmed = true
            } else {
                do {
                    resolvedRate = try backend.setNominalSampleRate(
                        rateDecision.targetRate,
                        for: targetDevice.deviceID,
                        timeout: 1.5
                    )
                    rateConfirmed = abs(resolvedRate - sampleRate) < 1.0
                    if !rateConfirmed {
                        actualNeedsResampling = true
                        extraNote = "Device stayed at \(AudioRateFormatting.formatKilohertz(resolvedRate)) — resampling"
                    }
                } catch {
                    resolvedRate = backend.nominalSampleRate(for: targetDevice.deviceID) ?? currentDeviceRate
                    rateConfirmed = false
                    actualNeedsResampling = abs(resolvedRate - sampleRate) >= 1.0
                    extraNote = error.localizedDescription
                }
            }
        } else if abs(currentDeviceRate - rateDecision.targetRate) >= 1.0 {
            do {
                resolvedRate = try backend.setNominalSampleRate(
                    rateDecision.targetRate,
                    for: targetDevice.deviceID,
                    timeout: 1.5
                )
                rateConfirmed = true
            } catch {
                resolvedRate = backend.nominalSampleRate(for: targetDevice.deviceID) ?? currentDeviceRate
                rateConfirmed = false
            }
        } else {
            resolvedRate = currentDeviceRate
            rateConfirmed = true
        }

        if let refreshed = backend.device(forID: targetDevice.deviceID) {
            activeDeviceSnapshot = refreshed
        }

        // Refresh AUHAL output node format after a real hardware device or sample-rate switch.
        if (needsSampleRateSwitch || previousDeviceID != targetDevice.deviceID) && (backend is CoreAudioHALBackend) {
            if engine.isRunning {
                engine.stop()
            }
            engine.reset()
        }
        bindOutputDeviceUnit(targetDevice.deviceID)

        var finalTopology = computeDesiredTopology(
            sourceChannels: channels,
            outputChannels: targetDevice.outputChannelCount,
            needsResampling: actualNeedsResampling
        )

        if isPureModeEnabled && isExclusiveModeEnabled {
            acquireHogIfNeeded(for: targetDevice)
        } else {
            releaseCurrentHogMode()
        }

        let resamplerTargetRate = resolvedRate > 0 ? resolvedRate : sampleRate
        let resampler: MasteringResamplerStream?
        if actualNeedsResampling {
            resampler = createResampler(file: audioFile, targetSampleRate: resamplerTargetRate)
        } else {
            resampler = nil
        }

        let connectionFormat = resampler?.outputFormat ?? processingFormat
        connectGraph(topology: finalTopology, format: connectionFormat)

        do {
            try startEngineIfNeeded()
        } catch {
            // If direct player -> outputNode start fails (e.g. driver format quirk), fall back honestly to mainMixerNode.
            if finalTopology == .directToOutput {
                finalTopology = .viaMainMixer
                connectGraph(topology: .viaMainMixer, format: connectionFormat)
                do {
                    try startEngineIfNeeded()
                } catch let fallbackError {
                    releaseCurrentHogMode()
                    cancelActiveResampler()
                    resetPlaybackState()
                    refreshDiagnostics()
                    throw AudioEngineError.engineStartFailed(fallbackError.localizedDescription)
                }
            } else {
                releaseCurrentHogMode()
                cancelActiveResampler()
                resetPlaybackState()
                refreshDiagnostics()
                throw AudioEngineError.engineStartFailed(error.localizedDescription)
            }
        }

        currentURL = url
        currentFile = audioFile
        currentSourceFormat = sourceFormat
        currentSampleRate = sampleRate
        currentTotalFrames = totalFrames
        seekFrameOffset = 0
        pausedTime = 0
        duration = trackDuration
        hasScheduledSegment = true
        activeIsResampling = actualNeedsResampling && resampler != nil
        activeResamplingTargetRate = activeIsResampling ? resamplerTargetRate : nil
        activeGraphSampleRate = connectionFormat.sampleRate
        activeGraphChannels = Int(connectionFormat.channelCount)
        isDeviceSampleRateConfirmed = rateConfirmed
        lastExtraNote = extraNote
        activeResampler = resampler

        if let resampler {
            resampler.start(fromFrame: 0, generation: generation)
        } else {
            scheduleFullFile(audioFile, generation: generation)
        }
        playerNode.play()

        isPlaying = true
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

    public func pause() {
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
    }

    public func stop() {
        generationGuard.advance()
        cancelActiveResampler()
        playerNode.stop()
        playerNode.reset()
        resetPlaybackState()
        refreshDiagnostics()
    }

    public func seek(to time: TimeInterval) {
        guard let file = currentFile, currentSampleRate > 0, currentTotalFrames > 0 else { return }

        let clamped = clampTime(time)
        let wasPlaying = isPlaying
        let generation = generationGuard.advance()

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
                isPlaying = false
            }
        } else {
            isPlaying = false
        }

        anchor = PlaybackAnchor(
            hostTime: CACurrentMediaTime(),
            trackTime: clamped,
            isPlaying: isPlaying
        )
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

        let playedSamples = max(0, playerTime.sampleTime)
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
        return backend.defaultOutputDevice()
    }

    private func computeDesiredTopology(
        sourceChannels: Int,
        outputChannels: Int,
        needsResampling: Bool
    ) -> AudioGraphTopology {
        let isUnity = abs(volume - 1.0) < 0.0005
        if isPureModeEnabled && isUnity && !needsResampling && outputChannels > 0 && sourceChannels == outputChannels {
            return .directToOutput
        }
        return .viaMainMixer
    }

    private func connectGraph(topology: AudioGraphTopology, format: AVAudioFormat) {
        let isMockBackend = !(backend is CoreAudioHALBackend)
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
        switch topology {
        case .directToOutput:
            engine.disconnectNodeOutput(engine.mainMixerNode)
            engine.connect(playerNode, to: engine.outputNode, format: format)
        case .viaMainMixer, .inactive:
            // Always reconnect mainMixerNode -> outputNode in case we just left directToOutput.
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
            engine.connect(playerNode, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.pan = 0
            applyMixerVolume(volume)
        }
        currentGraphTopology = topology
    }

    private func bindOutputDeviceUnit(_ deviceID: AudioDeviceID) {
        // Never bind a mock AudioDeviceID onto the host Mac's live AUHAL output unit.
        guard backend is CoreAudioHALBackend else { return }
        guard let audioUnit = engine.outputNode.audioUnit else { return }
        var id = deviceID
        let status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &id,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        _ = status
    }

    private func acquireHogIfNeeded(for device: AudioOutputDevice) {
        if case .acquired = currentHogStatus, cleanupToken.heldHogDeviceID() == device.deviceID {
            return
        }
        if let previousHogID = cleanupToken.heldHogDeviceID(), previousHogID != device.deviceID {
            backend.releaseHogMode(for: previousHogID)
            cleanupToken.setHeldHogDeviceID(nil)
        }
        let status = backend.acquireHogMode(for: device.deviceID)
        currentHogStatus = status
        if status.isAcquired {
            cleanupToken.setHeldHogDeviceID(device.deviceID)
        } else {
            cleanupToken.setHeldHogDeviceID(nil)
        }
    }

    private func releaseCurrentHogMode() {
        if let hogDeviceID = cleanupToken.heldHogDeviceID() {
            backend.releaseHogMode(for: hogDeviceID)
            cleanupToken.setHeldHogDeviceID(nil)
        }
        currentHogStatus = .off
    }

    private func createResampler(file: AVAudioFile, targetSampleRate: Double) -> MasteringResamplerStream? {
        let guardRef = generationGuard
        return MasteringResamplerStream(
            file: file,
            playerNode: playerNode,
            targetSampleRate: targetSampleRate
        ) { [weak self, guardRef] generation in
            guard guardRef.isCurrent(generation) else { return }
            Task { @MainActor [weak self, guardRef] in
                guard let self, guardRef.isCurrent(generation) else { return }
                self.handlePlaybackCompleted(for: generation)
            }
        }
    }

    private func cancelActiveResampler() {
        activeResampler?.cancel()
        activeResampler = nil
    }

    private func clearPreparedNextTrack() {
        preparedNextURL = nil
        preparedNextFile = nil
        preparedNextSourceFormat = nil
    }

    private func startEngineIfNeeded() throws {
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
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
            liveNominalRate = backend.nominalSampleRate(for: device.deviceID) ?? device.nominalSampleRate
        } else {
            liveNominalRate = 0
        }
        let liveActualRate = device.flatMap { backend.actualSampleRate(for: $0.deviceID) }
        let deviceName = device?.name ?? rememberedDeviceName ?? "System Output"
        let deviceUID = device?.uid ?? selectedDeviceUID
        let outputChannels = device?.outputChannelCount ?? 2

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
            activeDSPDescriptions: [],
            extraNote: lastExtraNote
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

    private func finishPlaybackFromEnd() {
        cancelActiveResampler()
        hasScheduledSegment = false
        isPlaying = false
        pausedTime = duration
        anchor = PlaybackAnchor(
            hostTime: CACurrentMediaTime(),
            trackTime: duration,
            isPlaying: false
        )
        onTrackFinished?()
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
            if let newDefault = backend.defaultOutputDevice() {
                if activeDeviceID != newDefault.deviceID {
                    releaseCurrentHogMode()
                    activeDeviceID = newDefault.deviceID
                    activeDeviceSnapshot = newDefault
                    backend.watchDevice(newDefault.deviceID)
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
            }
        }
    }

    private func handleSelectedDeviceDisconnected(name: String) {
        let wasPlaying = isPlaying
        if wasPlaying {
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
        releaseCurrentHogMode()
        activeDeviceID = nil
        activeDeviceSnapshot = nil
        isDeviceSampleRateConfirmed = false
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
        backend.watchDevice(device.deviceID)
        clearNoticeInternal()
        bindOutputDeviceUnit(device.deviceID)
        if currentFile != nil {
            reconfigureCurrentTrack(preservePosition: true, reason: nil)
        } else {
            if isPureModeEnabled && isExclusiveModeEnabled {
                acquireHogIfNeeded(for: device)
            }
            refreshDiagnostics()
        }
        onStateChanged?()
    }

    private func reconfigureCurrentTrack(preservePosition: Bool, reason: String?) {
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

        let resumeTime = preservePosition ? currentTime() : 0
        let wasPlaying = isPlaying
        let generation = generationGuard.advance()

        isInternalReconfigure.withLock { $0 = true }
        defer { isInternalReconfigure.withLock { $0 = false } }

        cancelActiveResampler()
        playerNode.stop()
        playerNode.reset()

        if engine.isRunning {
            engine.stop()
        }

        activeDeviceID = targetDevice.deviceID
        activeDeviceSnapshot = targetDevice
        bindOutputDeviceUnit(targetDevice.deviceID)

        let liveRanges = backend.availableSampleRateRanges(for: targetDevice.deviceID)
        let effectiveRanges = liveRanges.isEmpty ? targetDevice.supportedSampleRateRanges : liveRanges
        let currentDeviceRate = backend.nominalSampleRate(for: targetDevice.deviceID) ?? targetDevice.nominalSampleRate
        let rateDecision = SampleRateSelectionPolicy.selectTargetRate(
            for: sourceFormat.sampleRate,
            availableRanges: effectiveRanges,
            currentDeviceRate: currentDeviceRate
        )

        var resolvedRate = currentDeviceRate
        var rateConfirmed = false
        var actualNeedsResampling = rateDecision.requiresResampling
        var extraNote = reason ?? rateDecision.reason

        if !rateDecision.requiresResampling {
            if abs(currentDeviceRate - rateDecision.targetRate) < 1.0 {
                resolvedRate = currentDeviceRate
                rateConfirmed = true
            } else {
                do {
                    resolvedRate = try backend.setNominalSampleRate(
                        rateDecision.targetRate,
                        for: targetDevice.deviceID,
                        timeout: 1.5
                    )
                    rateConfirmed = abs(resolvedRate - sourceFormat.sampleRate) < 1.0
                    if !rateConfirmed {
                        actualNeedsResampling = true
                        extraNote = "Device stayed at \(AudioRateFormatting.formatKilohertz(resolvedRate)) — resampling"
                    }
                } catch {
                    resolvedRate = backend.nominalSampleRate(for: targetDevice.deviceID) ?? currentDeviceRate
                    rateConfirmed = false
                    actualNeedsResampling = abs(resolvedRate - sourceFormat.sampleRate) >= 1.0
                    extraNote = error.localizedDescription
                }
            }
        } else {
            rateConfirmed = abs(currentDeviceRate - rateDecision.targetRate) < 1.0
        }

        if let refreshed = backend.device(forID: targetDevice.deviceID) {
            activeDeviceSnapshot = refreshed
        }

        if isPureModeEnabled && isExclusiveModeEnabled {
            acquireHogIfNeeded(for: targetDevice)
        } else {
            releaseCurrentHogMode()
        }

        let topology = computeDesiredTopology(
            sourceChannels: sourceFormat.channels,
            outputChannels: targetDevice.outputChannelCount,
            needsResampling: actualNeedsResampling
        )

        let resamplerTargetRate = resolvedRate > 0 ? resolvedRate : sourceFormat.sampleRate
        let resampler = actualNeedsResampling
            ? createResampler(file: file, targetSampleRate: resamplerTargetRate)
            : nil
        let connectionFormat = resampler?.outputFormat ?? file.processingFormat

        connectGraph(topology: topology, format: connectionFormat)

        let rawStartFrame = AVAudioFramePosition(resumeTime * currentSampleRate)
        let startFrame = min(max(0, rawStartFrame), currentTotalFrames)
        let remainingFrames = currentTotalFrames - startFrame

        seekFrameOffset = startFrame
        pausedTime = resumeTime
        activeIsResampling = actualNeedsResampling && resampler != nil
        activeResamplingTargetRate = activeIsResampling ? resamplerTargetRate : nil
        activeGraphSampleRate = connectionFormat.sampleRate
        activeGraphChannels = Int(connectionFormat.channelCount)
        isDeviceSampleRateConfirmed = rateConfirmed
        lastExtraNote = extraNote
        activeResampler = resampler

        guard remainingFrames > 0 else {
            hasScheduledSegment = false
            isPlaying = false
            anchor = PlaybackAnchor(
                hostTime: CACurrentMediaTime(),
                trackTime: duration,
                isPlaying: false
            )
            refreshDiagnostics()
            if wasPlaying {
                onTrackFinished?()
            }
            return
        }

        hasScheduledSegment = true
        if let resampler {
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
                recoveryAttempts = 0
            } catch {
                releaseCurrentHogMode()
                isPlaying = false
            }
        } else {
            isPlaying = false
        }

        anchor = PlaybackAnchor(
            hostTime: CACurrentMediaTime(),
            trackTime: resumeTime,
            isPlaying: isPlaying
        )
        refreshDiagnostics()
    }

    // MARK: - AVAudioEngineConfigurationChange Recovery

    private func observeConfigurationChanges() {
        let reconfigureLock = isInternalReconfigure
        configChangeObserver = NotificationObserverToken(
            name: .AVAudioEngineConfigurationChange,
            object: engine
        ) { [weak self, reconfigureLock] in
            guard !reconfigureLock.withLock({ $0 }) else { return }
            Task { @MainActor [weak self] in
                self?.scheduleConfigurationChangeRecovery()
            }
        }
    }

    private func scheduleConfigurationChangeRecovery() {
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
        guard !isInternalReconfigure.withLock({ $0 }) else { return }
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
            isInternalReconfigure.withLock { $0 = true }
            defer { isInternalReconfigure.withLock { $0 = false } }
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
