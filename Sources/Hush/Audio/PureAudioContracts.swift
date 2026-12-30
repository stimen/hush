import AudioToolbox
import CoreAudio
import Foundation

// MARK: - CoreAudio Hardware & Format Models

/// A nominal sample rate range reported by a CoreAudio output device
/// (`AudioValueRange`: `minimum == maximum` for discrete rates, or `minimum < maximum` for continuous ranges).
public struct AudioSampleRateRange: Equatable, Hashable, Codable, Sendable {
    public let minimum: Double
    public let maximum: Double

    public init(minimum: Double, maximum: Double) {
        self.minimum = min(minimum, maximum)
        self.maximum = max(minimum, maximum)
    }

    public init(exact rate: Double) {
        self.minimum = rate
        self.maximum = rate
    }

    public var isDiscrete: Bool {
        abs(maximum - minimum) < 0.5
    }

    public func contains(_ rate: Double, tolerance: Double = 1.0) -> Bool {
        rate >= (minimum - tolerance) && rate <= (maximum + tolerance)
    }
}

/// Transport classification for a CoreAudio output device.
public enum AudioDeviceTransport: String, Equatable, Codable, Sendable {
    case usb
    case builtIn
    case bluetooth
    case hdmiOrDisplayPort
    case airPlay
    case virtualOrAggregate
    case other

    public var supportsExclusiveHogMode: Bool {
        switch self {
        case .virtualOrAggregate, .airPlay:
            return false
        case .usb, .builtIn, .bluetooth, .hdmiOrDisplayPort, .other:
            return true
        }
    }
}

/// Snapshot describing an available CoreAudio output device.
public struct AudioOutputDevice: Identifiable, Equatable, Hashable, Sendable {
    public let deviceID: AudioDeviceID
    public let uid: String
    public let name: String
    public let outputChannelCount: Int
    public let transport: AudioDeviceTransport
    public let nominalSampleRate: Double
    public let actualSampleRate: Double?
    public let supportedSampleRateRanges: [AudioSampleRateRange]
    public let isDefaultOutput: Bool
    public let isAlive: Bool

    public var id: String { uid }

    public init(
        deviceID: AudioDeviceID,
        uid: String,
        name: String,
        outputChannelCount: Int,
        transport: AudioDeviceTransport,
        nominalSampleRate: Double,
        actualSampleRate: Double? = nil,
        supportedSampleRateRanges: [AudioSampleRateRange],
        isDefaultOutput: Bool = false,
        isAlive: Bool = true
    ) {
        self.deviceID = deviceID
        self.uid = uid
        self.name = name
        self.outputChannelCount = outputChannelCount
        self.transport = transport
        self.nominalSampleRate = nominalSampleRate
        self.actualSampleRate = actualSampleRate
        self.supportedSampleRateRanges = supportedSampleRateRanges
        self.isDefaultOutput = isDefaultOutput
        self.isAlive = isAlive
    }
}

/// True format read directly from the audio file stream (never guessed from filename or cache).
public struct SourceAudioFormat: Equatable, Sendable {
    public let codec: String
    public let sampleRate: Double
    public let bitDepth: Int
    public let channels: Int
    public let isFloatingPoint: Bool

    public init(
        codec: String,
        sampleRate: Double,
        bitDepth: Int,
        channels: Int,
        isFloatingPoint: Bool = false
    ) {
        self.codec = codec
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.channels = channels
        self.isFloatingPoint = isFloatingPoint
    }

    public var shortSummary: String {
        let rateText = AudioRateFormatting.formatKilohertz(sampleRate)
        if bitDepth > 0 {
            return "\(codec) \(bitDepth)-bit / \(rateText)"
        }
        return "\(codec) \(rateText)"
    }
}

// MARK: - Sample-Rate Selection Policy

/// Deterministic decision produced by `SampleRateSelectionPolicy.selectTargetRate`.
public struct SampleRateMatchDecision: Equatable, Sendable {
    public let targetRate: Double
    public let isExactMatch: Bool
    public let requiresResampling: Bool
    public let reason: String?

    public init(
        targetRate: Double,
        isExactMatch: Bool,
        requiresResampling: Bool,
        reason: String? = nil
    ) {
        self.targetRate = targetRate
        self.isExactMatch = isExactMatch
        self.requiresResampling = requiresResampling
        self.reason = reason
    }
}

/// Pure, hardware-agnostic policy for selecting the output device sample rate.
/// Never upsamples when the native rate is supported; source of truth is always the device's reported ranges.
public enum SampleRateSelectionPolicy {
    /// Standard audio clock rates used when probing continuous hardware ranges if native rate is outside the range.
    private static let standardFallbackRates: [Double] = [
        44_100, 48_000, 88_200, 96_000, 176_400, 192_000
    ]

    /// Selects the optimal nominal sample rate supported by the output device for `sourceRate`.
    /// Rules:
    /// 1. If the device supports `sourceRate` (within ±1 Hz) in any discrete or continuous range -> exact native rate (no upsampling, no resampling).
    /// 2. If `availableRanges` is empty -> fall back to `currentDeviceRate` (or `sourceRate` if unknown) and mark resampling if rates differ.
    /// 3. Otherwise choose the closest supported rate without needless extreme upsampling:
    ///    - Prefer integer multiples of `sourceRate` (e.g. 44.1 -> 88.2 over 48 if available? Actually closest rate first; among rates within small ratio or tie, prefer integer multiple >= sourceRate, then higher over lower to avoid downsampling loss).
    ///    - Concretely: evaluate candidate endpoints/rates from `availableRanges` (clamping `sourceRate` into continuous ranges), pick minimal log-ratio distance `|log2(candidate / sourceRate)|`, breaking ties by preferring integer multiples (`2x`, `4x`) and then `candidate > sourceRate` (avoid downsampling loss).
    public static func selectTargetRate(
        for sourceRate: Double,
        availableRanges: [AudioSampleRateRange],
        currentDeviceRate: Double
    ) -> SampleRateMatchDecision {
        guard sourceRate > 0 else {
            let safeRate = currentDeviceRate > 0 ? currentDeviceRate : 48_000
            return SampleRateMatchDecision(
                targetRate: safeRate,
                isExactMatch: false,
                requiresResampling: true,
                reason: "Invalid source sample rate"
            )
        }

        let validRanges = availableRanges.filter { $0.minimum > 0 && $0.maximum > 0 }
        guard !validRanges.isEmpty else {
            let fallback = currentDeviceRate > 0 ? currentDeviceRate : 48_000
            let exact = abs(fallback - sourceRate) < 1.0
            return SampleRateMatchDecision(
                targetRate: exact ? sourceRate : fallback,
                isExactMatch: exact,
                requiresResampling: !exact,
                reason: exact ? nil : "Device reported no sample rate list; keeping current rate"
            )
        }

        // 1. Exact native match always wins (zero upsampling, zero resampling).
        if validRanges.contains(where: { $0.contains(sourceRate, tolerance: 1.0) }) {
            return SampleRateMatchDecision(
                targetRate: sourceRate,
                isExactMatch: true,
                requiresResampling: false,
                reason: nil
            )
        }

        // 2. Collect concrete supported candidates from all ranges.
        var candidates: [Double] = []
        for range in validRanges {
            if range.isDiscrete {
                candidates.append(range.minimum)
            } else {
                // Continuous range: closest endpoint to sourceRate plus any standard rates inside the range.
                let clamped = min(max(sourceRate, range.minimum), range.maximum)
                candidates.append(clamped)
                candidates.append(range.minimum)
                candidates.append(range.maximum)
                for std in standardFallbackRates where range.contains(std, tolerance: 0.5) {
                    candidates.append(std)
                }
            }
        }

        // Deduplicate candidates within 0.5 Hz.
        var uniqueCandidates: [Double] = []
        for rate in candidates where rate > 0 {
            if !uniqueCandidates.contains(where: { abs($0 - rate) < 0.5 }) {
                uniqueCandidates.append(rate)
            }
        }

        guard let best = uniqueCandidates.min(by: { lhs, rhs in
            compareCandidates(lhs, rhs, sourceRate: sourceRate)
        }) else {
            let fallback = currentDeviceRate > 0 ? currentDeviceRate : 48_000
            return SampleRateMatchDecision(
                targetRate: fallback,
                isExactMatch: false,
                requiresResampling: abs(fallback - sourceRate) >= 1.0,
                reason: "No compatible sample rate candidate found"
            )
        }

        let exact = abs(best - sourceRate) < 1.0
        return SampleRateMatchDecision(
            targetRate: best,
            isExactMatch: exact,
            requiresResampling: !exact,
            reason: exact ? nil : "Native \(AudioRateFormatting.formatKilohertz(sourceRate)) unsupported by device"
        )
    }

    private static func compareCandidates(_ lhs: Double, _ rhs: Double, sourceRate: Double) -> Bool {
        let lhsDist = abs(log2(lhs / sourceRate))
        let rhsDist = abs(log2(rhs / sourceRate))

        if abs(lhsDist - rhsDist) > 1e-4 {
            return lhsDist < rhsDist
        }

        let lhsMultiple = isIntegerMultiple(lhs, of: sourceRate)
        let rhsMultiple = isIntegerMultiple(rhs, of: sourceRate)
        if lhsMultiple != rhsMultiple {
            return lhsMultiple
        }

        // Prefer avoiding downsampling loss on an exact distance tie.
        let lhsHigher = lhs >= sourceRate
        let rhsHigher = rhs >= sourceRate
        if lhsHigher != rhsHigher {
            return lhsHigher
        }

        return lhs < rhs
    }

    private static func isIntegerMultiple(_ candidate: Double, of source: Double) -> Bool {
        guard source > 0, candidate >= source else { return false }
        let ratio = candidate / source
        let nearest = ratio.rounded()
        return nearest >= 1 && abs(ratio - nearest) < 0.005
    }
}

// MARK: - Exclusive / Hog Mode & Audio Path Diagnostics

/// Result of attempting to acquire `kAudioDevicePropertyHogMode` on a CoreAudio device.
public enum HogModeStatus: Equatable, Sendable {
    case off
    case acquired(pid: pid_t)
    case busy(ownerPID: pid_t)
    case unsupported(reason: String)
    case failed(reason: String)

    public var isAcquired: Bool {
        if case .acquired = self { return true }
        return false
    }

    public var fallbackReason: String? {
        switch self {
        case .off, .acquired:
            return nil
        case .busy(let pid):
            return "Exclusive mode busy (another process, PID \(pid)) — using Shared Mode"
        case .unsupported(let reason):
            return "\(reason) — using Shared Mode"
        case .failed(let reason):
            return "Exclusive mode unavailable (\(reason)) — using Shared Mode"
        }
    }
}

/// Graph topology currently active inside `AudioEngine`.
public enum AudioGraphTopology: String, Equatable, Sendable {
    case directToOutput
    case viaEQToOutput
    case viaEQAndMixer
    case viaMainMixer
    case inactive

    public var label: String {
        switch self {
        case .directToOutput:
            return "Direct (no mixer)"
        case .viaEQToOutput:
            return "Direct + PEQ (64-bit)"
        case .viaEQAndMixer:
            return "Mixer + PEQ (64-bit)"
        case .viaMainMixer:
            return "Mixer graph"
        case .inactive:
            return "Idle"
        }
    }
}

/// Honest overall status of the audio signal path.
/// `.bitPerfect` is strictly guarded by `AudioPathDiagnostics.evaluate(...)` — never granted on assumption.
public enum AudioPathStatus: Equatable, Sendable {
    case inactive
    case bitPerfect
    case pure
    case dspActive
    case shared
    case resampling

    public var badgeLabel: String {
        switch self {
        case .inactive:
            return "Idle"
        case .bitPerfect:
            return "Bit-perfect"
        case .pure:
            return "Pure"
        case .dspActive:
            return "DSP / EQ Active"
        case .shared:
            return "Shared"
        case .resampling:
            return "Resampling"
        }
    }
}

/// Quiet non-modal audio status notice (e.g., selected DAC unplugged or hog fallback).
public struct AudioOutputNotice: Identifiable, Equatable, Sendable {
    public enum Severity: Equatable, Sendable {
        case info
        case warning
    }

    public let id: UUID
    public let message: String
    public let severity: Severity
    public let isDeviceDisconnected: Bool

    public init(
        id: UUID = UUID(),
        message: String,
        severity: Severity = .warning,
        isDeviceDisconnected: Bool = false
    ) {
        self.id = id
        self.message = message
        self.severity = severity
        self.isDeviceDisconnected = isDeviceDisconnected
    }

    /// Semantic equality ignoring transient `id: UUID` so repeated identical hardware notices
    /// do not re-trigger banners or `onAudioNotice` callbacks.
    public static func == (lhs: AudioOutputNotice, rhs: AudioOutputNotice) -> Bool {
        lhs.message == rhs.message
            && lhs.severity == rhs.severity
            && lhs.isDeviceDisconnected == rhs.isDeviceDisconnected
    }
}

/// Complete, honest telemetry snapshot of the active Hush audio signal path.
public struct AudioPathDiagnostics: Equatable, Sendable {
    public let sourceFormat: SourceAudioFormat?
    public let deviceName: String
    public let deviceUID: String?
    public let deviceNominalSampleRate: Double
    public let deviceActualSampleRate: Double?
    public let isDeviceSampleRateConfirmed: Bool
    public let outputChannelCount: Int
    public let isPureModeEnabled: Bool
    public let isExclusiveRequested: Bool
    public let hogStatus: HogModeStatus
    public let graphTopology: AudioGraphTopology
    public let isResampling: Bool
    public let resamplingFromRate: Double?
    public let resamplingToRate: Double?
    public let digitalVolume: Float
    public let activeDSPDescriptions: [String]
    public let status: AudioPathStatus
    public let statusNote: String?

    public var isDigitalVolumeUnity: Bool {
        abs(digitalVolume - 1.0) < 0.0005
    }

    public var isBitPerfect: Bool {
        status == .bitPerfect
    }

    public var isExclusiveActive: Bool {
        hogStatus.isAcquired
    }

    /// Primary headline for popover/diagnostics, e.g.:
    /// `FLAC 24-bit / 96 kHz → Moondrop Dawn Pro 2 96 kHz`
    public var headline: String {
        let rateText = deviceNominalSampleRate > 0
            ? AudioRateFormatting.formatKilohertz(deviceNominalSampleRate)
            : "—"
        if let sourceFormat {
            return "\(sourceFormat.shortSummary) → \(deviceName) \(rateText)"
        }
        return "\(deviceName) · \(rateText)"
    }

    /// Secondary honest summary line, e.g.:
    /// `Pure · Exclusive · Bit-perfect · No resampling · Unity volume`
    /// or `Shared · Resampling 44.1 → 48 kHz · Digital volume 82%`
    public var detailLine: String {
        var parts: [String] = []

        if isExclusiveActive {
            parts.append(isPureModeEnabled ? "Pure" : "Shared")
            parts.append("Exclusive")
            if isBitPerfect {
                parts.append("Bit-perfect")
            }
        } else {
            if isPureModeEnabled && !isResampling && isDigitalVolumeUnity && activeDSPDescriptions.isEmpty {
                parts.append("Pure")
            }
            parts.append("Shared")
        }

        if isResampling, let from = resamplingFromRate, let to = resamplingToRate {
            parts.append(
                "Resampling \(AudioRateFormatting.formatKilohertzNumber(from)) → \(AudioRateFormatting.formatKilohertz(to))"
            )
        } else if sourceFormat != nil {
            parts.append("No resampling")
        }

        if isDigitalVolumeUnity {
            parts.append("Unity volume")
        } else {
            let pct = Int((min(max(digitalVolume, 0), 1) * 100).rounded())
            parts.append("Digital volume \(pct)%")
        }

        if !activeDSPDescriptions.isEmpty {
            parts.append("DSP: \(activeDSPDescriptions.joined(separator: ", "))")
        }

        return parts.joined(separator: " · ")
    }

    public static let idle = AudioPathDiagnostics.evaluate(
        sourceFormat: nil,
        deviceName: "System Output",
        deviceUID: nil,
        deviceNominalSampleRate: 0,
        deviceActualSampleRate: nil,
        isDeviceSampleRateConfirmed: false,
        outputChannelCount: 2,
        isPureModeEnabled: true,
        isExclusiveRequested: false,
        hogStatus: .off,
        graphTopology: .inactive,
        isResampling: false,
        digitalVolume: 1.0,
        activeDSPDescriptions: []
    )

    /// Pure deterministic evaluator enforcing all strict Bit-Perfect invariants.
    /// `.bitPerfect` is ONLY returned when EVERY condition is simultaneously verified:
    /// - active source format present
    /// - `isPureModeEnabled == true`
    /// - zero active DSP
    /// - unity digital volume (`1.0`)
    /// - device sample rate confirmed via readback and matches source rate (`< 1 Hz`)
    /// - no resampling
    /// - Exclusive/Hog Mode acquired and confirmed via readback
    /// - direct graph (`directToOutput`) with matching channel count (no strange channel remapping)
    /// - integer bit depth `<= 24` (Float32 AVAudioEngine represents 16-bit and 24-bit int exactly, NOT 32-bit int)
    public static func evaluate(
        sourceFormat: SourceAudioFormat?,
        deviceName: String,
        deviceUID: String?,
        deviceNominalSampleRate: Double,
        deviceActualSampleRate: Double?,
        isDeviceSampleRateConfirmed: Bool,
        outputChannelCount: Int,
        isPureModeEnabled: Bool,
        isExclusiveRequested: Bool,
        hogStatus: HogModeStatus,
        graphTopology: AudioGraphTopology,
        isResampling: Bool,
        digitalVolume: Float,
        activeDSPDescriptions: [String] = [],
        extraNote: String? = nil,
        isOutputDeviceBound: Bool = true,
        activeGraphSampleRate: Double? = nil,
        activeGraphChannels: Int? = nil
    ) -> AudioPathDiagnostics {
        let clampedVolume = min(max(digitalVolume, 0), 1)
        let isUnity = abs(clampedVolume - 1.0) < 0.0005

        guard let sourceFormat else {
            return AudioPathDiagnostics(
                sourceFormat: nil,
                deviceName: deviceName,
                deviceUID: deviceUID,
                deviceNominalSampleRate: deviceNominalSampleRate,
                deviceActualSampleRate: deviceActualSampleRate,
                isDeviceSampleRateConfirmed: isDeviceSampleRateConfirmed,
                outputChannelCount: outputChannelCount,
                isPureModeEnabled: isPureModeEnabled,
                isExclusiveRequested: isExclusiveRequested,
                hogStatus: hogStatus,
                graphTopology: .inactive,
                isResampling: false,
                resamplingFromRate: nil,
                resamplingToRate: nil,
                digitalVolume: clampedVolume,
                activeDSPDescriptions: activeDSPDescriptions,
                status: .inactive,
                statusNote: extraNote ?? hogStatus.fallbackReason
            )
        }

        let rateMatches = deviceNominalSampleRate > 0 && abs(deviceNominalSampleRate - sourceFormat.sampleRate) < 1.0
        let graphRateMatches = activeGraphSampleRate.map { $0 > 0 && abs($0 - sourceFormat.sampleRate) < 1.0 } ?? true
        let graphChannelsMatch = activeGraphChannels.map { $0 > 0 && $0 == sourceFormat.channels } ?? true
        let effectiveResampling = isResampling || !rateMatches
        let channelsMatch = outputChannelCount > 0 && sourceFormat.channels == outputChannelCount
        let bitDepthExactInFloat32 = !sourceFormat.isFloatingPoint && sourceFormat.bitDepth > 0 && sourceFormat.bitDepth <= 24
        let noDSP = activeDSPDescriptions.isEmpty

        let canBeBitPerfect = isPureModeEnabled
            && noDSP
            && isUnity
            && isOutputDeviceBound
            && isDeviceSampleRateConfirmed
            && rateMatches
            && graphRateMatches
            && graphChannelsMatch
            && !effectiveResampling
            && hogStatus.isAcquired
            && graphTopology == .directToOutput
            && channelsMatch
            && bitDepthExactInFloat32

        let status: AudioPathStatus
        if canBeBitPerfect {
            status = .bitPerfect
        } else if effectiveResampling {
            status = .resampling
        } else if !noDSP {
            status = .dspActive
        } else if isPureModeEnabled && noDSP && isUnity && isOutputDeviceBound && rateMatches && graphRateMatches && isDeviceSampleRateConfirmed {
            status = .pure
        } else {
            status = .shared
        }

        var notes: [String] = []
        if let extraNote, !extraNote.isEmpty {
            notes.append(extraNote)
        }
        if let hogReason = hogStatus.fallbackReason {
            notes.append(hogReason)
        }
        if !isOutputDeviceBound {
            notes.append("Output device binding unconfirmed")
        }
        if !graphRateMatches || !graphChannelsMatch {
            notes.append("Audio graph format mismatch")
        }
        if sourceFormat.bitDepth > 24 && isPureModeEnabled && !effectiveResampling {
            notes.append("\(sourceFormat.bitDepth)-bit source over Float32 graph (exact up to 24-bit int)")
        }
        if !channelsMatch && outputChannelCount > 0 {
            notes.append("Channel mapping \(sourceFormat.channels)ch → \(outputChannelCount)ch")
        }
        if !isDeviceSampleRateConfirmed && isPureModeEnabled {
            notes.append("Device sample rate unconfirmed via readback")
        }

        let combinedNote = notes.isEmpty ? nil : notes.joined(separator: " · ")

        return AudioPathDiagnostics(
            sourceFormat: sourceFormat,
            deviceName: deviceName,
            deviceUID: deviceUID,
            deviceNominalSampleRate: deviceNominalSampleRate,
            deviceActualSampleRate: deviceActualSampleRate,
            isDeviceSampleRateConfirmed: isDeviceSampleRateConfirmed,
            outputChannelCount: outputChannelCount,
            isPureModeEnabled: isPureModeEnabled,
            isExclusiveRequested: isExclusiveRequested,
            hogStatus: hogStatus,
            graphTopology: graphTopology,
            isResampling: effectiveResampling,
            resamplingFromRate: effectiveResampling ? sourceFormat.sampleRate : nil,
            resamplingToRate: effectiveResampling ? (deviceNominalSampleRate > 0 ? deviceNominalSampleRate : nil) : nil,
            digitalVolume: clampedVolume,
            activeDSPDescriptions: activeDSPDescriptions,
            status: status,
            statusNote: combinedNote
        )
    }
}

// MARK: - Formatting Helpers

public enum AudioRateFormatting {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// Formats Hz as `"44.1 kHz"`, `"48 kHz"`, `"96 kHz"`, `"192 kHz"`.
    public static func formatKilohertz(_ hz: Double) -> String {
        "\(formatKilohertzNumber(hz)) kHz"
    }

    public static func formatKilohertzNumber(_ hz: Double) -> String {
        guard hz > 0 else { return "0" }
        let khz = hz / 1_000.0
        if abs(khz.rounded() - khz) < 0.01 {
            return "\(Int(khz.rounded()))"
        }
        return String(format: "%.1f", locale: posixLocale, khz)
    }
}

// MARK: - CoreAudio Hardware Abstraction Protocol (Testability & HAL Isolation)

/// Hardware events surfaced by `CoreAudioBackendProtocol` (always safe to deliver off-main-actor).
public enum CoreAudioHardwareEvent: Sendable {
    case deviceListChanged
    case defaultOutputDeviceChanged
    case deviceSampleRateChanged(deviceID: AudioDeviceID, newRate: Double)
    case deviceHogModeChanged(deviceID: AudioDeviceID, ownerPID: pid_t)
    case deviceAliveChanged(deviceID: AudioDeviceID, isAlive: Bool)
}

/// Errors thrown by CoreAudio hardware operations.
public enum CoreAudioBackendError: Error, LocalizedError, Equatable, Sendable {
    case deviceNotFound(String)
    case sampleRateChangeFailed(target: Double, actual: Double, status: OSStatus)
    case sampleRateConfirmationTimedOut(target: Double, actual: Double)

    public var errorDescription: String? {
        switch self {
        case .deviceNotFound(let id):
            return "Audio output device not found (\(id))."
        case .sampleRateChangeFailed(let target, let actual, let status):
            return "Failed to switch device sample rate to \(AudioRateFormatting.formatKilohertz(target)) (current \(AudioRateFormatting.formatKilohertz(actual)), OSStatus \(status))."
        case .sampleRateConfirmationTimedOut(let target, let actual):
            return "Timed out waiting for \(AudioRateFormatting.formatKilohertz(target)) confirmation (device at \(AudioRateFormatting.formatKilohertz(actual)))."
        }
    }
}

/// Protocol abstracting macOS CoreAudio HAL queries, sample-rate switching, and Hog Mode
/// so `AudioEngine` and `CoreAudioDeviceMonitor` can be exhaustively unit-tested with a Mock backend
/// without touching any real DAC hardware.
public protocol CoreAudioBackendProtocol: AnyObject, Sendable {
    /// Lists all active output-capable CoreAudio devices.
    func outputDevices() -> [AudioOutputDevice]

    /// Returns the current macOS system default output device, if available.
    func defaultOutputDevice() -> AudioOutputDevice?

    /// Resolves a specific output device by persistent CoreAudio UID.
    func device(forUID uid: String) -> AudioOutputDevice?

    /// Resolves an output device by live `AudioDeviceID`.
    func device(forID deviceID: AudioDeviceID) -> AudioOutputDevice?

    /// Queries the live nominal sample rate (`kAudioDevicePropertyNominalSampleRate`).
    func nominalSampleRate(for deviceID: AudioDeviceID) -> Double?

    /// Queries the live actual sample rate (`kAudioDevicePropertyActualSampleRate`), if supported by the driver.
    func actualSampleRate(for deviceID: AudioDeviceID) -> Double?

    /// Queries available nominal sample rate ranges (`kAudioDevicePropertyAvailableNominalSampleRates`).
    func availableSampleRateRanges(for deviceID: AudioDeviceID) -> [AudioSampleRateRange]

    /// Indicates whether `setNominalSampleRate` should be awaited asynchronously off `@MainActor`.
    /// Production `CoreAudioHALBackend` returns `true` so hardware clock switches never block the UI thread.
    var requiresAsyncSampleRateSwitch: Bool { get }

    /// Sets `kAudioDevicePropertyNominalSampleRate` and waits for CoreAudio listener / readback confirmation
    /// up to `timeout`. Returns the confirmed nominal sample rate read back from the device.
    func setNominalSampleRate(_ rate: Double, for deviceID: AudioDeviceID, timeout: TimeInterval) throws -> Double

    /// Asynchronously sets `kAudioDevicePropertyNominalSampleRate` off `@MainActor` without blocking any thread,
    /// waiting for CoreAudio listener / readback confirmation up to `timeout`.
    func setNominalSampleRateAsync(_ rate: Double, for deviceID: AudioDeviceID, timeout: TimeInterval) async throws -> Double

    /// Reads current hog-mode owner PID (`-1` means unowned / shared).
    func hogModeOwnerPID(for deviceID: AudioDeviceID) -> pid_t?

    /// Attempts to acquire `kAudioDevicePropertyHogMode` for `currentPID` and verifies via readback.
    /// Never force-steals if already owned by another PID.
    func acquireHogMode(for deviceID: AudioDeviceID) -> HogModeStatus

    /// Releases `kAudioDevicePropertyHogMode` if currently owned by this process.
    /// Returns `true` when hog ownership is confirmed released (or was not owned by this process).
    @discardableResult
    func releaseHogMode(for deviceID: AudioDeviceID) -> Bool

    /// Registers a callback for hardware topology, default device, sample rate, hog, and alive changes.
    /// Returns an opaque cancellation token; pass to `removeHardwareListener`.
    func addHardwareListener(_ handler: @escaping @Sendable (CoreAudioHardwareEvent) -> Void) -> UUID

    /// Starts watching per-device properties (sample rate, hog mode, alive) on the given active device.
    func watchDevice(_ deviceID: AudioDeviceID?)

    /// Associates a watched device with a specific listener token so multiple consumers
    /// (e.g. `AudioEngine` and `CoreAudioDeviceMonitor`) do not clobber each other's device listeners.
    func watchDevice(_ deviceID: AudioDeviceID?, for token: UUID)

    /// Binds an AUHAL output `AudioUnit` to `deviceID` and confirms the binding via readback.
    func bindOutputUnit(_ audioUnit: AudioUnit?, to deviceID: AudioDeviceID) -> Bool

    /// Removes a previously registered hardware listener.
    func removeHardwareListener(_ token: UUID)
}

public extension CoreAudioBackendProtocol {
    var requiresAsyncSampleRateSwitch: Bool { false }

    func setNominalSampleRateAsync(_ rate: Double, for deviceID: AudioDeviceID, timeout: TimeInterval) async throws -> Double {
        try setNominalSampleRate(rate, for: deviceID, timeout: timeout)
    }

    func watchDevice(_ deviceID: AudioDeviceID?, for token: UUID) {
        watchDevice(deviceID)
    }
}
