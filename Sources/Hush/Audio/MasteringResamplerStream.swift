import AVFoundation
import Foundation

/// Off-realtime-thread streaming sample-rate converter using Apple's Mastering
/// `AVAudioConverter` algorithm (`AVSampleRateConverterAlgorithm_Mastering`, Float32).
/// Reads source frames on a private serial background queue and keeps up to 3 converted
/// buffers in flight on `AVAudioPlayerNode` with strict generation-token guarding.
internal final class MasteringResamplerStream: @unchecked Sendable {
    static let defaultChunkFrames: AVAudioFrameCount = 16_384
    static let maxInFlightBuffers: Int = 3

    let outputFormat: AVAudioFormat
    let sourceSampleRate: Double
    let targetSampleRate: Double

    private let file: AVAudioFile
    private let playerNode: AVAudioPlayerNode
    private let sourceFormat: AVAudioFormat
    private let converter: AVAudioConverter
    private let chunkFrames: AVAudioFrameCount
    private let onFinished: @Sendable (UInt64) -> Void
    private let queue = DispatchQueue(label: "com.hush.audio.resampler", qos: .userInitiated)

    // Guarded exclusively by `queue`.
    private var activeGeneration: UInt64 = 0
    private var isCancelled: Bool = true
    private var reachedEOF: Bool = false
    private var inFlightBuffers: Int = 0
    private var hasNotifiedFinished: Bool = false

    init?(
        file: AVAudioFile,
        playerNode: AVAudioPlayerNode,
        targetSampleRate: Double,
        chunkFrames: AVAudioFrameCount = MasteringResamplerStream.defaultChunkFrames,
        onFinished: @escaping @Sendable (UInt64) -> Void
    ) {
        let srcFormat = file.processingFormat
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

        self.file = file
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
    /// Any prior stream run is automatically invalidated by the new `generation` token.
    func start(fromFrame startFrame: AVAudioFramePosition, generation: UInt64) {
        queue.async { [weak self] in
            guard let self else { return }
            self.activeGeneration = generation
            self.isCancelled = false
            self.reachedEOF = false
            self.inFlightBuffers = 0
            self.hasNotifiedFinished = false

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

    /// Cancels background feeding and prevents any stale completion callbacks from firing.
    func cancel() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isCancelled = true
            self.activeGeneration &+= 1
            self.inFlightBuffers = 0
        }
    }

    // MARK: - Serial Queue Internals

    private func pumpBuffers(generation: UInt64) {
        while !isCancelled && activeGeneration == generation && !reachedEOF && inFlightBuffers < Self.maxInFlightBuffers {
            guard let outputBuffer = produceNextConvertedBuffer() else {
                reachedEOF = true
                if inFlightBuffers == 0 {
                    notifyFinishedIfNeeded(generation: generation)
                }
                return
            }

            inFlightBuffers += 1
            playerNode.scheduleBuffer(outputBuffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
                guard let self else { return }
                self.queue.async { [weak self] in
                    guard let self,
                          !self.isCancelled,
                          self.activeGeneration == generation else {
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

    private func produceNextConvertedBuffer() -> AVAudioPCMBuffer? {
        let ratio = targetSampleRate / sourceSampleRate
        let outCapacity = AVAudioFrameCount(max(ceil(Double(chunkFrames) * ratio) + 1_024, 1_024))

        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outCapacity) else {
            return nil
        }

        var didHitEOF = false
        var conversionError: NSError?
        var providedInput = false

        let inputBlock: AVAudioConverterInputBlock = { [weak self] requestedFrames, outStatus in
            guard let self else {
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

            let framesToRead = AVAudioFrameCount(
                min(
                    AVAudioFramePosition(max(requestedFrames, self.chunkFrames)),
                    min(AVAudioFramePosition(self.chunkFrames), remaining)
                )
            )
            guard let inBuffer = AVAudioPCMBuffer(pcmFormat: self.sourceFormat, frameCapacity: framesToRead) else {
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

        if let conversionError {
            _ = conversionError
            return nil
        }

        switch status {
        case .haveData, .inputRanDry:
            if outBuffer.frameLength > 0 {
                return outBuffer
            }
            if didHitEOF {
                return drainConverterTail()
            }
            return nil

        case .endOfStream:
            return outBuffer.frameLength > 0 ? outBuffer : nil

        case .error:
            return nil

        @unknown default:
            return outBuffer.frameLength > 0 ? outBuffer : nil
        }
    }

    private func drainConverterTail() -> AVAudioPCMBuffer? {
        guard let tailBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: chunkFrames) else {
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
        guard !hasNotifiedFinished, !isCancelled, activeGeneration == generation else { return }
        hasNotifiedFinished = true
        onFinished(generation)
    }
}
