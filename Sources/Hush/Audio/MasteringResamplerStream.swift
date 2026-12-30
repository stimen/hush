import AVFoundation
import Foundation
import os

/// Off-realtime-thread streaming sample-rate converter using Apple's Mastering
/// `AVAudioConverter` algorithm (`AVSampleRateConverterAlgorithm_Mastering`, Float32).
/// Reads source frames from a dedicated `AVAudioFile` handle on a private serial background queue
/// and keeps up to 3 converted buffers in flight on `AVAudioPlayerNode` with atomic generation
/// guarding and synchronous cancellation drainage.
internal final class MasteringResamplerStream: @unchecked Sendable {
    static let defaultChunkFrames: AVAudioFrameCount = 16_384
    static let maxInFlightBuffers: Int = 3
    private static let maxSingleReadFrames: AVAudioFramePosition = 262_144
    private static let maxPrimingIterations: Int = 32

    private struct AtomicControlState: Sendable {
        var activeGeneration: UInt64 = 0
        var isCancelled: Bool = true
    }

    let outputFormat: AVAudioFormat
    let sourceSampleRate: Double
    let targetSampleRate: Double

    /// Dedicated file handle so background reads never race with `AudioEngine.currentFile`.
    private let file: AVAudioFile
    private let playerNode: AVAudioPlayerNode
    private let sourceFormat: AVAudioFormat
    private let converter: AVAudioConverter
    private let chunkFrames: AVAudioFrameCount
    private let onFinished: @Sendable (UInt64) -> Void
    private let queue = DispatchQueue(label: "com.hush.audio.resampler", qos: .userInitiated)
    private let controlState = OSAllocatedUnfairLock<AtomicControlState>(initialState: AtomicControlState())

    // Guarded exclusively by `queue`.
    private var reachedEOF: Bool = false
    private var inFlightBuffers: Int = 0
    private var hasNotifiedFinished: Bool = false
    private var totalOutputFramesProduced: AVAudioFramePosition = 0

    init?(
        file: AVAudioFile,
        playerNode: AVAudioPlayerNode,
        targetSampleRate: Double,
        chunkFrames: AVAudioFrameCount = MasteringResamplerStream.defaultChunkFrames,
        onFinished: @escaping @Sendable (UInt64) -> Void
    ) {
        let dedicatedFile = (try? AVAudioFile(forReading: file.url)) ?? file
        let srcFormat = dedicatedFile.processingFormat
        guard srcFormat.sampleRate > 0,
              targetSampleRate > 0,
              srcFormat.channelCount > 0,
              let outFormat = AVAudioFormat(
                  standardFormatWithSampleRate: targetSampleRate,
                  channels: srcFormat.channelCount
              ),
              let audioConverter = AVAudioConverter(from: srcFormat, to: outFormat) else {
            return nil
        }

        // Preserve full precision with Apple's Mastering SRC algorithm (Float32 pipeline).
        audioConverter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        audioConverter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
        audioConverter.dither = false

        self.file = dedicatedFile
        self.playerNode = playerNode
        self.sourceFormat = srcFormat
        self.outputFormat = outFormat
        self.converter = audioConverter
        self.sourceSampleRate = srcFormat.sampleRate
        self.targetSampleRate = targetSampleRate
        self.chunkFrames = max(chunkFrames, 1_024)
        self.onFinished = onFinished
    }

    /// Starts streaming from `startFrame` on the private background queue.
    /// Immediately updates the atomic generation token so any superseded run stops scheduling buffers.
    func start(fromFrame startFrame: AVAudioFramePosition, generation: UInt64) {
        controlState.withLock { state in
            state.activeGeneration = generation
            state.isCancelled = false
        }

        queue.async { [weak self] in
            guard let self, self.isGenerationActive(generation) else { return }
            self.reachedEOF = false
            self.inFlightBuffers = 0
            self.hasNotifiedFinished = false
            self.totalOutputFramesProduced = 0

            let clampedStart = min(max(0, startFrame), self.file.length)
            self.file.framePosition = clampedStart
            self.converter.reset()

            if clampedStart >= self.file.length {
                self.reachedEOF = true
                self.notifyFinishedIfNeeded(generation: generation)
                return
            }

            self.pumpBuffers(generation: generation)
        }
    }

    /// Cancels background feeding atomically and drains any in-flight work on `queue`
    /// so no stale `scheduleBuffer` call can execute after this method returns.
    func cancelAndWait() {
        controlState.withLock { state in
            state.isCancelled = true
            state.activeGeneration &+= 1
        }

        queue.sync {
            self.inFlightBuffers = 0
            self.reachedEOF = false
            self.hasNotifiedFinished = false
        }
    }

    /// Cancels background feeding atomically and drains any in-flight work on `queue`.
    func cancel() {
        cancelAndWait()
    }

    /// Test helper returning total resampled frames produced in the current/last run.
    internal func producedOutputFramesForTesting() -> AVAudioFramePosition {
        queue.sync { totalOutputFramesProduced }
    }

    /// Test helper allowing synchronous verification of full conversion output without audio hardware.
    internal func convertAllFramesForTesting(fromFrame startFrame: AVAudioFramePosition = 0) -> (frames: AVAudioFramePosition, buffers: Int) {
        let generation: UInt64 = 1
        controlState.withLock { state in
            state.activeGeneration = generation
            state.isCancelled = false
        }
        return queue.sync {
            self.reachedEOF = false
            self.inFlightBuffers = 0
            self.hasNotifiedFinished = false
            self.totalOutputFramesProduced = 0
            self.file.framePosition = min(max(0, startFrame), self.file.length)
            self.converter.reset()

            var frames: AVAudioFramePosition = 0
            var buffers = 0
            while let buffer = self.produceNextConvertedBuffer(generation: generation) {
                frames += AVAudioFramePosition(buffer.frameLength)
                buffers += 1
            }
            self.totalOutputFramesProduced = frames
            return (frames, buffers)
        }
    }

    // MARK: - Serial Queue Internals

    private func isGenerationActive(_ generation: UInt64) -> Bool {
        controlState.withLock { !$0.isCancelled && $0.activeGeneration == generation }
    }

    private func pumpBuffers(generation: UInt64) {
        while isGenerationActive(generation) && !reachedEOF && inFlightBuffers < Self.maxInFlightBuffers {
            guard let outputBuffer = produceNextConvertedBuffer(generation: generation) else {
                guard isGenerationActive(generation) else { return }
                reachedEOF = true
                if inFlightBuffers == 0 {
                    notifyFinishedIfNeeded(generation: generation)
                }
                return
            }

            // Re-verify atomic generation right before touching `playerNode` to prevent stale buffers after cancel/reset.
            guard isGenerationActive(generation) else { return }

            totalOutputFramesProduced += AVAudioFramePosition(outputBuffer.frameLength)
            inFlightBuffers += 1
            playerNode.scheduleBuffer(outputBuffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
                guard let self, self.isGenerationActive(generation) else { return }
                self.queue.async { [weak self] in
                    guard let self, self.isGenerationActive(generation) else {
                        return
                    }
                    self.inFlightBuffers = max(0, self.inFlightBuffers - 1)
                    if self.reachedEOF {
                        if self.inFlightBuffers == 0 {
                            self.notifyFinishedIfNeeded(generation: generation)
                        }
                    } else {
                        self.pumpBuffers(generation: generation)
                    }
                }
            }
        }
    }

    private func produceNextConvertedBuffer(generation: UInt64) -> AVAudioPCMBuffer? {
        let ratio = targetSampleRate / sourceSampleRate
        let outCapacity = AVAudioFrameCount(max(ceil(Double(chunkFrames) * ratio) + 1_024, 1_024))

        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outCapacity) else {
            return nil
        }

        // Mastering FIR filters may require multiple input chunks before emitting output frames
        // (e.g. high downsample ratios like 192 kHz -> 44.1 kHz). Keep feeding while not at EOF.
        for _ in 0..<Self.maxPrimingIterations {
            guard isGenerationActive(generation) else { return nil }

            outBuffer.frameLength = 0
            var didHitEOF = false
            var conversionError: NSError?
            var providedInput = false

            let inputBlock: AVAudioConverterInputBlock = { [weak self] requestedFrames, outStatus in
                guard let self, self.isGenerationActive(generation) else {
                    outStatus.pointee = .endOfStream
                    return nil
                }

                // Deliver one chunk per convert call so buffer cadence stays bounded and responsive to cancel/seek.
                if providedInput {
                    outStatus.pointee = .noDataNow
                    return nil
                }

                let remaining = self.file.length - self.file.framePosition
                if remaining <= 0 {
                    didHitEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }

                let desiredRead = min(
                    max(AVAudioFramePosition(requestedFrames), AVAudioFramePosition(self.chunkFrames)),
                    Self.maxSingleReadFrames
                )
                let framesToRead = AVAudioFrameCount(min(desiredRead, remaining))
                guard framesToRead > 0,
                      let inBuffer = AVAudioPCMBuffer(pcmFormat: self.sourceFormat, frameCapacity: framesToRead) else {
                    outStatus.pointee = .endOfStream
                    return nil
                }

                do {
                    try self.file.read(into: inBuffer, frameCount: framesToRead)
                } catch {
                    didHitEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }

                if inBuffer.frameLength == 0 {
                    didHitEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }

                providedInput = true
                outStatus.pointee = .haveData
                return inBuffer
            }

            let status = converter.convert(to: outBuffer, error: &conversionError, withInputFrom: inputBlock)

            if conversionError != nil {
                return nil
            }

            switch status {
            case .haveData, .inputRanDry:
                if outBuffer.frameLength > 0 {
                    return outBuffer
                }
                if didHitEOF {
                    return drainConverterTail(capacity: outCapacity)
                }
                // Filter is still priming; loop to provide the next input chunk instead of falsely hitting EOF.
                continue

            case .endOfStream:
                return outBuffer.frameLength > 0 ? outBuffer : nil

            case .error:
                return nil

            @unknown default:
                return outBuffer.frameLength > 0 ? outBuffer : nil
            }
        }

        return nil
    }

    private func drainConverterTail(capacity: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        let tailCapacity = max(capacity, chunkFrames)
        guard let tailBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: tailCapacity) else {
            return nil
        }
        var conversionError: NSError?
        let status = converter.convert(to: tailBuffer, error: &conversionError) { _, outStatus in
            outStatus.pointee = .endOfStream
            return nil
        }
        guard conversionError == nil,
              status != .error,
              tailBuffer.frameLength > 0 else {
            return nil
        }
        return tailBuffer
    }

    private func notifyFinishedIfNeeded(generation: UInt64) {
        guard !hasNotifiedFinished, isGenerationActive(generation) else { return }
        hasNotifiedFinished = true
        onFinished(generation)
    }
}
