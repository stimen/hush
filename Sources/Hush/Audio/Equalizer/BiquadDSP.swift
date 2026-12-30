import AVFoundation
import AudioToolbox
import Foundation
import os

// MARK: - 64-Bit Biquad Coefficients & Analytical Frequency Response

/// Normalized 2nd-order IIR biquad coefficients (`a0 == 1.0`) in full `Double` precision.
/// Transfer function:
/// `H(z) = (b0 + b1*z^-1 + b2*z^-2) / (1 + a1*z^-1 + a2*z^-2)`
public struct BiquadCoefficients: Equatable, Sendable {
    public let b0: Double
    public let b1: Double
    public let b2: Double
    public let a1: Double
    public let a2: Double

    public static let identity = BiquadCoefficients(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)

    public init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.a1 = a1
        self.a2 = a2
    }

    /// Evaluates exact magnitude response in dB at frequency `hz` for `sampleRate`.
    public func magnitudeDB(at frequencyHz: Double, sampleRate: Double) -> Double {
        guard frequencyHz > 0, sampleRate > 0 else { return 0 }
        let omega = 2.0 * Double.pi * frequencyHz / sampleRate
        let cos1 = cos(omega)
        let sin1 = sin(omega)
        let cos2 = cos(2.0 * omega)
        let sin2 = sin(2.0 * omega)

        let numReal = b0 + b1 * cos1 + b2 * cos2
        let numImag = -(b1 * sin1 + b2 * sin2)
        let denReal = 1.0 + a1 * cos1 + a2 * cos2
        let denImag = -(a1 * sin1 + a2 * sin2)

        let numMagSq = numReal * numReal + numImag * numImag
        let denMagSq = max(denReal * denReal + denImag * denImag, 1e-30)
        let mag = sqrt(max(numMagSq / denMagSq, 1e-30))
        return 20.0 * log10(mag)
    }
}

/// Pure RBJ Audio EQ Cookbook coefficient generator & frequency-response evaluator in 64-bit `Double`.
public enum BiquadMath {
    /// Computes normalized biquad coefficients for `band` at `sampleRate`.
    /// Safely clamps filter frequency below Nyquist (`0.49 * sampleRate`) to guarantee stability at all rates.
    public static func coefficients(for band: EQBand, sampleRate: Double) -> BiquadCoefficients {
        guard band.isEnabled, sampleRate > 0 else { return .identity }
        if band.type.usesGain && abs(band.gainDB) < 0.0001 {
            return .identity
        }

        let nyquistSafeMax = max(20.0, sampleRate * 0.49)
        let freq = min(EqualizerLimits.clampFrequency(band.frequency), nyquistSafeMax)
        let q = EqualizerLimits.clampQ(band.q)
        let gainDB = EqualizerLimits.clampGain(band.gainDB)

        let omega = 2.0 * Double.pi * freq / sampleRate
        let sinW = sin(omega)
        let cosW = cos(omega)
        let alpha = sinW / (2.0 * q)
        let amp = pow(10.0, gainDB / 40.0)

        let b0: Double
        let b1: Double
        let b2: Double
        let a0: Double
        let a1: Double
        let a2: Double

        switch band.type {
        case .peak:
            b0 = 1.0 + alpha * amp
            b1 = -2.0 * cosW
            b2 = 1.0 - alpha * amp
            a0 = 1.0 + alpha / amp
            a1 = -2.0 * cosW
            a2 = 1.0 - alpha / amp

        case .lowShelf:
            // Cookbook Q-based shelf: alpha = sin(w0)/2 * sqrt((A + 1/A)*(1/S - 1) + 2)
            // Using Q directly via standard PEQ shelf parameterization: beta = sqrt(A) / Q
            let sqrtA = sqrt(amp)
            let twoSqrtAAlpha = 2.0 * sqrtA * alpha
            b0 = amp * ((amp + 1.0) - (amp - 1.0) * cosW + twoSqrtAAlpha)
            b1 = 2.0 * amp * ((amp - 1.0) - (amp + 1.0) * cosW)
            b2 = amp * ((amp + 1.0) - (amp - 1.0) * cosW - twoSqrtAAlpha)
            a0 = (amp + 1.0) + (amp - 1.0) * cosW + twoSqrtAAlpha
            a1 = -2.0 * ((amp - 1.0) + (amp + 1.0) * cosW)
            a2 = (amp + 1.0) + (amp - 1.0) * cosW - twoSqrtAAlpha

        case .highShelf:
            let sqrtA = sqrt(amp)
            let twoSqrtAAlpha = 2.0 * sqrtA * alpha
            b0 = amp * ((amp + 1.0) + (amp - 1.0) * cosW + twoSqrtAAlpha)
            b1 = -2.0 * amp * ((amp - 1.0) + (amp + 1.0) * cosW)
            b2 = amp * ((amp + 1.0) + (amp - 1.0) * cosW - twoSqrtAAlpha)
            a0 = (amp + 1.0) - (amp - 1.0) * cosW + twoSqrtAAlpha
            a1 = 2.0 * ((amp - 1.0) - (amp + 1.0) * cosW)
            a2 = (amp + 1.0) - (amp - 1.0) * cosW - twoSqrtAAlpha

        case .lowPass:
            b0 = (1.0 - cosW) * 0.5
            b1 = 1.0 - cosW
            b2 = (1.0 - cosW) * 0.5
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW
            a2 = 1.0 - alpha

        case .highPass:
            b0 = (1.0 + cosW) * 0.5
            b1 = -(1.0 + cosW)
            b2 = (1.0 + cosW) * 0.5
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW
            a2 = 1.0 - alpha

        case .notch:
            b0 = 1.0
            b1 = -2.0 * cosW
            b2 = 1.0
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW
            a2 = 1.0 - alpha

        case .bandPass:
            // Constant 0 dB peak gain band-pass.
            b0 = alpha
            b1 = 0.0
            b2 = -alpha
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW
            a2 = 1.0 - alpha

        case .allPass:
            b0 = 1.0 - alpha
            b1 = -2.0 * cosW
            b2 = 1.0 + alpha
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW
            a2 = 1.0 - alpha
        }

        guard abs(a0) > 1e-18 else { return .identity }
        let invA0 = 1.0 / a0
        return BiquadCoefficients(
            b0: b0 * invA0,
            b1: b1 * invA0,
            b2: b2 * invA0,
            a1: a1 * invA0,
            a2: a2 * invA0
        )
    }

    /// Evaluates combined magnitude response (dB) of `bands` + `preampDB` at `frequencyHz`.
    public static func combinedMagnitudeDB(
        bands: [EQBand],
        preampDB: Double = 0.0,
        at frequencyHz: Double,
        sampleRate: Double = 96_000
    ) -> Double {
        var total = preampDB
        for band in bands where band.isEnabled {
            let coeffs = coefficients(for: band, sampleRate: sampleRate)
            total += coeffs.magnitudeDB(at: frequencyHz, sampleRate: sampleRate)
        }
        return total
    }

    /// Computes automatic headroom preamp (`<= 0 dB`) to prevent digital clipping across the full audible band.
    /// Samples a dense 256-point logarithmic frequency grid from `10 Hz` to `min(24 kHz, 0.48 * sampleRate)`.
    public static func recommendedAutoPreampDB(
        bands: [EQBand],
        sampleRate: Double = 96_000
    ) -> Double {
        let activeBands = bands.filter(\.hasAudibleEffect)
        guard !activeBands.isEmpty else { return 0.0 }

        let compiled = activeBands.map { coefficients(for: $0, sampleRate: sampleRate) }
        let minF = 10.0
        let maxF = min(24_000.0, max(200.0, sampleRate * 0.48))
        let logMin = log10(minF)
        let logMax = log10(maxF)
        let gridSteps = 256

        var maxBoostDB = 0.0
        for i in 0...gridSteps {
            let t = Double(i) / Double(gridSteps)
            let freq = pow(10.0, logMin + (logMax - logMin) * t)
            var sumDB = 0.0
            for c in compiled {
                sumDB += c.magnitudeDB(at: freq, sampleRate: sampleRate)
            }
            if sumDB > maxBoostDB {
                maxBoostDB = sumDB
            }
        }

        // Also sample exact band center frequencies so ultra-high-Q peaks are never missed between grid points.
        for band in activeBands {
            let freq = min(max(band.frequency, minF), maxF)
            var sumDB = 0.0
            for c in compiled {
                sumDB += c.magnitudeDB(at: freq, sampleRate: sampleRate)
            }
            if sumDB > maxBoostDB {
                maxBoostDB = sumDB
            }
        }

        guard maxBoostDB > 0.01 else { return 0.0 }
        // Round down to nearest 0.1 dB for clean readout and slight safety headroom.
        let requiredAttenuation = -ceil(maxBoostDB * 10.0) / 10.0
        return EqualizerLimits.clampPreamp(requiredAttenuation)
    }
}

// MARK: - Stateful 64-Bit Transposed Direct Form II Cascade

/// Pure 64-bit (`Double`) multi-channel biquad cascade processor.
/// Supports arbitrary dynamic band counts, zipper-free preamp/bypass smoothing, and band-ID state preservation.
public final class ParametricEQProcessor: @unchecked Sendable {
    private struct FilterState {
        var bandID: UUID
        var coeffs: BiquadCoefficients
        var z1: Double = 0.0
        var z2: Double = 0.0
    }

    private struct CompiledBand: Sendable {
        let id: UUID
        let coeffs: BiquadCoefficients
    }

    private struct SnapshotBox: Sendable {
        var revision: UInt64 = 0
        var snapshot: EqualizerDSPSnapshot = .bypassed
    }

    private let snapshotLock = OSAllocatedUnfairLock<SnapshotBox>(initialState: SnapshotBox())

    // Owned exclusively by the audio render thread (or single-threaded test caller).
    private var appliedRevision: UInt64 = 0
    private var sampleRate: Double = 44_100
    private var channelStates: [[FilterState]] = []
    private var currentPreampLinear: Double = 1.0
    private var targetPreampLinear: Double = 1.0
    private var currentWetMix: Double = 0.0
    private var targetWetMix: Double = 0.0

    public init(sampleRate: Double = 44_100, channels: Int = 2) {
        self.sampleRate = max(sampleRate, 8_000)
        self.channelStates = Array(repeating: [], count: max(channels, 1))
    }

    /// Publishes a new EQ configuration snapshot from `@MainActor` (lock-free-safe short unfair lock).
    public func updateSnapshot(_ snapshot: EqualizerDSPSnapshot) {
        snapshotLock.withLock { box in
            box.snapshot = snapshot
            box.revision &+= 1
        }
    }

    /// Re-initializes channel state and sample rate (called on format change / audio unit allocateRenderResources).
    public func configure(sampleRate: Double, channels: Int) {
        self.sampleRate = max(sampleRate, 8_000)
        let chCount = max(channels, 1)
        self.channelStates = Array(repeating: [], count: chCount)
        self.appliedRevision = 0
        syncFromSnapshotIfNeeded(immediateRamp: true)
    }

    public func resetState() {
        for ch in channelStates.indices {
            for idx in channelStates[ch].indices {
                channelStates[ch][idx].z1 = 0.0
                channelStates[ch][idx].z2 = 0.0
            }
        }
    }

    /// Processes non-interleaved Float32 channel buffers in-place using 64-bit `Double` internal math.
    public func process(channels: [UnsafeMutablePointer<Float>], frameCount: Int) {
        guard frameCount > 0, !channels.isEmpty else { return }

        if channelStates.count != channels.count {
            channelStates = Array(repeating: [], count: channels.count)
            appliedRevision = 0
        }

        syncFromSnapshotIfNeeded(immediateRamp: false)

        // Fast bypass when wet mix has fully ramped to 0.
        if targetWetMix == 0.0 && currentWetMix <= 1e-6 {
            currentWetMix = 0.0
            return
        }

        // Smooth ramp over up to 64 samples (~1.4 ms @ 44.1 kHz) to eliminate clicks/zipper noise.
        let rampSamples = min(frameCount, 64)
        let wetStep = (targetWetMix - currentWetMix) / Double(rampSamples)
        let preampStep = (targetPreampLinear - currentPreampLinear) / Double(rampSamples)

        for ch in 0..<channels.count {
            let ptr = channels[ch]
            var wet = currentWetMix
            var preamp = currentPreampLinear

            for i in 0..<frameCount {
                if i < rampSamples {
                    wet += wetStep
                    preamp += preampStep
                } else if i == rampSamples {
                    wet = targetWetMix
                    preamp = targetPreampLinear
                }

                let dry = Double(ptr[i])
                var y = dry * preamp

                for b in 0..<channelStates[ch].count {
                    let c = channelStates[ch][b].coeffs
                    let x = y
                    let out = c.b0 * x + channelStates[ch][b].z1
                    channelStates[ch][b].z1 = c.b1 * x - c.a1 * out + channelStates[ch][b].z2
                    channelStates[ch][b].z2 = c.b2 * x - c.a2 * out
                    // Denormal protection
                    if abs(channelStates[ch][b].z1) < 1e-24 { channelStates[ch][b].z1 = 0.0 }
                    if abs(channelStates[ch][b].z2) < 1e-24 { channelStates[ch][b].z2 = 0.0 }
                    y = out
                }

                let mixed = dry * (1.0 - wet) + y * wet
                ptr[i] = Float(mixed)
            }
        }

        currentWetMix = targetWetMix
        currentPreampLinear = targetPreampLinear
    }

    private func syncFromSnapshotIfNeeded(immediateRamp: Bool) {
        let maybeSnapshot: (UInt64, EqualizerDSPSnapshot)? = snapshotLock.withLock { box in
            guard box.revision != appliedRevision else { return nil }
            return (box.revision, box.snapshot)
        }
        guard let (revision, snapshot) = maybeSnapshot else { return }
        appliedRevision = revision

        let isActive = snapshot.isProcessingActive
        targetWetMix = isActive ? 1.0 : 0.0
        targetPreampLinear = isActive ? pow(10.0, snapshot.preampDB / 20.0) : 1.0

        if immediateRamp {
            currentWetMix = targetWetMix
            currentPreampLinear = targetPreampLinear
        }

        let activeBands = snapshot.bands.filter(\.hasAudibleEffect)
        let compiled: [CompiledBand] = activeBands.map { band in
            CompiledBand(id: band.id, coeffs: BiquadMath.coefficients(for: band, sampleRate: sampleRate))
        }

        // Preserve filter delay state `z1`/`z2` for matching band IDs so live dragging never clicks.
        for ch in 0..<channelStates.count {
            let existingByID = Dictionary(uniqueKeysWithValues: channelStates[ch].map { ($0.bandID, $0) })
            channelStates[ch] = compiled.map { item in
                if var prev = existingByID[item.id] {
                    prev.coeffs = item.coeffs
                    return prev
                }
                return FilterState(bandID: item.id, coeffs: item.coeffs)
            }
        }
    }
}

// MARK: - In-Process AUAudioUnit Effect Node for AVAudioEngine

/// Custom in-process `AUAudioUnit` wrapping `ParametricEQProcessor` so `AudioEngine`
/// runs true 64-bit `Double` parametric EQ synchronously inside the `AVAudioEngine` graph.
public final class HushParametricEQAudioUnit: AUAudioUnit, @unchecked Sendable {
    public static let componentDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: 0x6870_6571, // 'hpeq'
        componentManufacturer: 0x4855_5348, // 'HUSH'
        componentFlags: 0,
        componentFlagsMask: 0
    )

    private static let registrationLock = OSAllocatedUnfairLock<Bool>(initialState: false)

    /// Idempotently registers `HushParametricEQAudioUnit` with CoreAudio's in-process component registry.
    public static func registerIfNeeded() {
        let shouldRegister: Bool = registrationLock.withLock { registered in
            guard !registered else { return false }
            registered = true
            return true
        }
        guard shouldRegister else { return }
        AUAudioUnit.registerSubclass(
            HushParametricEQAudioUnit.self,
            as: componentDescription,
            name: "Hush Parametric EQ",
            version: 1
        )
    }

    /// Synchronously instantiates an `AVAudioUnitEffect` backed by `HushParametricEQAudioUnit`.
    public static func makeAudioUnitNode() -> (node: AVAudioUnitEffect, unit: HushParametricEQAudioUnit)? {
        registerIfNeeded()
        let node = AVAudioUnitEffect(audioComponentDescription: componentDescription)
        guard let unit = node.auAudioUnit as? HushParametricEQAudioUnit else {
            return nil
        }
        return (node, unit)
    }

    public let processor = ParametricEQProcessor()

    private var inputBus: AUAudioUnitBus!
    private var outputBus: AUAudioUnitBus!
    private var _inputBusArray: AUAudioUnitBusArray!
    private var _outputBusArray: AUAudioUnitBusArray!

    public override init(
        componentDescription: AudioComponentDescription,
        options: AudioComponentInstantiationOptions = []
    ) throws {
        try super.init(componentDescription: componentDescription, options: options)

        let defaultFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        inputBus = try AUAudioUnitBus(format: defaultFormat)
        outputBus = try AUAudioUnitBus(format: defaultFormat)
        inputBus.maximumChannelCount = 8
        outputBus.maximumChannelCount = 8

        _inputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [inputBus])
        _outputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        maximumFramesToRender = 4096
    }

    public override var inputBusses: AUAudioUnitBusArray { _inputBusArray }
    public override var outputBusses: AUAudioUnitBusArray { _outputBusArray }

    public override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        let format = outputBus.format
        processor.configure(sampleRate: format.sampleRate, channels: Int(format.channelCount))
    }

    public override func deallocateRenderResources() {
        processor.resetState()
        super.deallocateRenderResources()
    }

    public override var internalRenderBlock: AUInternalRenderBlock {
        let eqProcessor = processor
        return { actionFlags, timestamp, frameCount, _, outputData, _, pullInputBlock in
            guard let pullInputBlock else {
                return kAudioUnitErr_NoConnection
            }

            var pullFlags = AudioUnitRenderActionFlags()
            let status = pullInputBlock(&pullFlags, timestamp, frameCount, 0, outputData)
            guard status == noErr else {
                return status
            }

            let bufferList = UnsafeMutableAudioBufferListPointer(outputData)
            var channelPointers: [UnsafeMutablePointer<Float>] = []
            channelPointers.reserveCapacity(bufferList.count)

            for buf in bufferList {
                if let rawData = buf.mData {
                    channelPointers.append(rawData.assumingMemoryBound(to: Float.self))
                }
            }

            if !channelPointers.isEmpty {
                eqProcessor.process(channels: channelPointers, frameCount: Int(frameCount))
            }

            return noErr
        }
    }
}
