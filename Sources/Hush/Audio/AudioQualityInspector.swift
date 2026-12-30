import Accelerate
import AVFoundation
import Foundation

/// Non-alarmist offline audio authenticity & mastering quality verdict.
public enum AudioQualityVerdict: Equatable, Sendable, Codable {
    /// Lossless container whose high-frequency bandwidth and bit depth match its header claims.
    case authenticLossless
    /// Lossless container exhibiting a steep brickwall low-pass cutoff typical of MP3/AAC transcodes (`<= 20.0 kHz`).
    case suspectedTranscode(cutoffKHz: Double)
    /// Hi-Res (`>= 88.2 kHz`) lossless container with an ultrasonic brickwall cutoff around `20–24.5 kHz` (`44.1/48 kHz` upsample).
    case suspectedUpsample(cutoffKHz: Double, claimedRateKHz: Double)
    /// 24-bit lossless container whose lower 8 bits are permanently zero (`16-bit` padded into `24-bit`).
    case paddedBitDepth(effectiveBits: Int, claimedBits: Int)
    /// Native lossy codec (`MP3`, `AAC`, `Opus`, `OGG`) — reported honestly without a fake-lossless warning.
    case nativeLossy
    /// Too short, silent, or undecodable for spectral classification.
    case inconclusive

    public var isSuspicious: Bool {
        switch self {
        case .suspectedTranscode, .suspectedUpsample, .paddedBitDepth:
            return true
        case .authenticLossless, .nativeLossy, .inconclusive:
            return false
        }
    }

    public func shortBadge(isRU: Bool) -> String {
        switch self {
        case .authenticLossless:
            return isRU ? "ЧИСТЫЙ LOSSLESS" : "CLEAN LOSSLESS"
        case .suspectedTranscode(let cutoff):
            let khz = String(format: "%.1f", cutoff)
            return isRU ? "ТРАНСКОД · СРЕЗ \(khz) KHZ" : "TRANSCODE · \(khz) KHZ CUT"
        case .suspectedUpsample(let cutoff, _):
            let khz = String(format: "%.1f", cutoff)
            return isRU ? "АПСЕМПЛ · СРЕЗ \(khz) KHZ" : "UPSAMPLE · \(khz) KHZ CUT"
        case .paddedBitDepth(let effective, let claimed):
            return isRU ? "\(effective)-BIT В \(claimed)-BIT" : "\(effective)-BIT IN \(claimed)-BIT"
        case .nativeLossy:
            return "LOSSY"
        case .inconclusive:
            return isRU ? "МАЛО ДАННЫХ" : "INCONCLUSIVE"
        }
    }

    public func explanation(isRU: Bool) -> String {
        switch self {
        case .authenticLossless:
            return isRU
                ? "Спектр и эффективная битность соответствуют заявленному lossless-формату."
                : "Spectral bandwidth and effective bit depth match the claimed lossless container."
        case .suspectedTranscode(let cutoff):
            let khz = String(format: "%.1f", cutoff)
            return isRU
                ? "Резкий спектральный срез около \(khz) kHz — вероятно, перекодировано из lossy (MP3/AAC)."
                : "Steep spectral brickwall cutoff near \(khz) kHz — likely transcoded from a lossy source."
        case .suspectedUpsample(let cutoff, let claimed):
            let cutStr = String(format: "%.1f", cutoff)
            let claimStr = claimed.truncatingRemainder(dividingBy: 1) == 0
                ? String(Int(claimed))
                : String(format: "%.1f", claimed)
            return isRU
                ? "Ультразвуковой диапазон пуст выше \(cutStr) kHz при частоте \(claimStr) kHz (признак апсемпла 44.1/48 kHz)."
                : "Ultrasonic band is empty above \(cutStr) kHz inside a \(claimStr) kHz container (upsampled 44.1/48 kHz signature)."
        case .paddedBitDepth(let effective, let claimed):
            return isRU
                ? "Младшие биты пустые: реальная разрядность \(effective)-bit внутри \(claimed)-bit контейнера."
                : "Least-significant bits are zero-padded: effective \(effective)-bit audio inside a \(claimed)-bit container."
        case .nativeLossy:
            return isRU
                ? "Исходный lossy-формат (без маскировки под lossless)."
                : "Native lossy format (not disguised as lossless)."
        case .inconclusive:
            return isRU
                ? "Сигнал слишком короткий или тихий для достоверной спектральной оценки."
                : "Audio signal is too short or quiet for reliable spectral classification."
        }
    }
}

/// Per-file offline DSP quality report produced by `AudioQualityInspector`.
public struct AudioQualityReport: Identifiable, Equatable, Sendable, Codable {
    public var id: String { fileURL.path }
    public let fileURL: URL
    public let fileName: String
    public let codec: String
    public let sampleRate: Double
    public let claimedBitDepth: Int
    public let effectiveBitDepth: Int?
    public let channels: Int
    public let duration: TimeInterval
    public let estimatedBandwidthHz: Double?
    public let dynamicRangeDR: Int?
    public let peakDBFS: Double?
    public let rmsDBFS: Double?
    public let clippedSamples: Int
    public let verdict: AudioQualityVerdict

    public var drBadge: String? {
        guard let dr = dynamicRangeDR else { return nil }
        return String(format: "DR%02d", dr)
    }

    public func compactSummary(isRU: Bool) -> String {
        var parts: [String] = [verdict.shortBadge(isRU: isRU)]
        if let drBadge {
            parts.append(drBadge)
        }
        if let bw = estimatedBandwidthHz, bw > 0 {
            parts.append(String(format: "%.1f kHz", bw / 1000.0))
        }
        if let peak = peakDBFS {
            parts.append(String(format: "Peak %.1f dB", peak))
        }
        return parts.joined(separator: " · ")
    }

    public init(
        fileURL: URL,
        fileName: String,
        codec: String,
        sampleRate: Double,
        claimedBitDepth: Int,
        effectiveBitDepth: Int?,
        channels: Int,
        duration: TimeInterval,
        estimatedBandwidthHz: Double?,
        dynamicRangeDR: Int?,
        peakDBFS: Double?,
        rmsDBFS: Double?,
        clippedSamples: Int,
        verdict: AudioQualityVerdict
    ) {
        self.fileURL = fileURL
        self.fileName = fileName
        self.codec = codec
        self.sampleRate = sampleRate
        self.claimedBitDepth = claimedBitDepth
        self.effectiveBitDepth = effectiveBitDepth
        self.channels = channels
        self.duration = duration
        self.estimatedBandwidthHz = estimatedBandwidthHz
        self.dynamicRangeDR = dynamicRangeDR
        self.peakDBFS = peakDBFS
        self.rmsDBFS = rmsDBFS
        self.clippedSamples = clippedSamples
        self.verdict = verdict
    }
}

/// Summary report across an entire album or staged download folder.
public struct AlbumQualityReport: Equatable, Sendable {
    public let folderURL: URL
    public let trackReports: [AudioQualityReport]
    public let averageDR: Int?
    public let suspiciousCount: Int

    public var overallVerdict: AudioQualityVerdict {
        if let transcode = trackReports.first(where: {
            if case .suspectedTranscode = $0.verdict { return true }
            return false
        }) {
            return transcode.verdict
        }
        if let upsample = trackReports.first(where: {
            if case .suspectedUpsample = $0.verdict { return true }
            return false
        }) {
            return upsample.verdict
        }
        if let padded = trackReports.first(where: {
            if case .paddedBitDepth = $0.verdict { return true }
            return false
        }) {
            return padded.verdict
        }
        if trackReports.contains(where: { $0.verdict == .authenticLossless }) {
            return .authenticLossless
        }
        if trackReports.contains(where: { $0.verdict == .nativeLossy }) {
            return .nativeLossy
        }
        return .inconclusive
    }

    public init(folderURL: URL, trackReports: [AudioQualityReport]) {
        self.folderURL = folderURL
        self.trackReports = trackReports
        let drs = trackReports.compactMap(\.dynamicRangeDR)
        if !drs.isEmpty {
            let sum = drs.reduce(0, +)
            self.averageDR = Int((Double(sum) / Double(drs.count)).rounded())
        } else {
            self.averageDR = nil
        }
        self.suspiciousCount = trackReports.filter { $0.verdict.isSuspicious }.count
    }
}

/// Deterministic, non-destructive offline DSP audio quality & fake-lossless inspector.
/// Uses `Accelerate` (`vDSP`) Welch-averaged Hann FFT for brickwall spectral cutoff detection,
/// 24-bit LSB activity analysis for 16-in-24 padding detection, and crest Dynamic Range (`DR`) scoring.
public enum AudioQualityInspector {
    private static let losslessCodecs: Set<String> = ["FLAC", "WAV", "AIFF", "ALAC", "PCM", "CAF"]
    private static let fftSize: Int = 4096
    private static let log2N: vDSP_Length = 12
    private static let hopSize: Int = 2048

    /// Inspects a single audio file off-main-actor without modifying it.
    public static func inspectFile(at url: URL) -> AudioQualityReport {
        let fileName = url.lastPathComponent
        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: url)
        } catch {
            return AudioQualityReport(
                fileURL: url,
                fileName: fileName,
                codec: url.pathExtension.uppercased(),
                sampleRate: 0,
                claimedBitDepth: 0,
                effectiveBitDepth: nil,
                channels: 0,
                duration: 0,
                estimatedBandwidthHz: nil,
                dynamicRangeDR: nil,
                peakDBFS: nil,
                rmsDBFS: nil,
                clippedSamples: 0,
                verdict: .inconclusive
            )
        }

        let sourceFormat = PureFileInspector.inspect(url: url, audioFile: audioFile)
        let processingFormat = audioFile.processingFormat
        let sampleRate = sourceFormat.sampleRate > 0 ? sourceFormat.sampleRate : processingFormat.sampleRate
        let channels = max(1, Int(processingFormat.channelCount))
        let totalFrames = audioFile.length
        let duration = sampleRate > 0 ? Double(totalFrames) / sampleRate : 0
        let isLossless = losslessCodecs.contains(sourceFormat.codec.uppercased())

        guard totalFrames >= AVAudioFramePosition(fftSize), sampleRate >= 8_000 else {
            return AudioQualityReport(
                fileURL: url,
                fileName: fileName,
                codec: sourceFormat.codec,
                sampleRate: sampleRate,
                claimedBitDepth: sourceFormat.bitDepth,
                effectiveBitDepth: nil,
                channels: channels,
                duration: duration,
                estimatedBandwidthHz: nil,
                dynamicRangeDR: nil,
                peakDBFS: nil,
                rmsDBFS: nil,
                clippedSamples: 0,
                verdict: isLossless ? .inconclusive : .nativeLossy
            )
        }

        // Sample up to 8 distributed windows of 16,384 frames (avoiding silent 0–8% intro & 92–100% tail when long).
        let chunkFrames: AVAudioFrameCount = AVAudioFrameCount(min(AVAudioFramePosition(16_384), totalFrames))
        let maxWindows = 8
        let windowStarts = distributedWindowStarts(
            totalFrames: totalFrames,
            chunkFrames: AVAudioFramePosition(chunkFrames),
            maxWindows: maxWindows
        )

        guard let buffer = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: chunkFrames),
              let fftSetup = vDSP_create_fftsetup(log2N, FFTRadix(kFFTRadix2))
        else {
            return AudioQualityReport(
                fileURL: url,
                fileName: fileName,
                codec: sourceFormat.codec,
                sampleRate: sampleRate,
                claimedBitDepth: sourceFormat.bitDepth,
                effectiveBitDepth: nil,
                channels: channels,
                duration: duration,
                estimatedBandwidthHz: nil,
                dynamicRangeDR: nil,
                peakDBFS: nil,
                rmsDBFS: nil,
                clippedSamples: 0,
                verdict: .inconclusive
            )
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        let halfN = fftSize / 2
        var hannWindow = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&hannWindow, vDSP_Length(fftSize), Int32(vDSP_HANN_DENORM))

        var accumulatedPower = [Double](repeating: 0, count: halfN)
        var activeFFTCount = 0

        var globalPeak: Float = 0
        var totalSumSquares: Double = 0
        var totalAnalyzedSamples: Int = 0
        var clippedCount: Int = 0
        var blockRMSValues: [Double] = []
        var blockPeakValues: [Double] = []

        // 24-bit LSB activity counters (`2^23 = 8,388,608` exact float mantissa scaling).
        let check24BitPadding = isLossless && !sourceFormat.isFloatingPoint && sourceFormat.bitDepth == 24
        var nonZero24Samples = 0
        var nonZeroLow8BitsSamples = 0

        var monoScratch = [Float](repeating: 0, count: Int(chunkFrames))
        var windowedScratch = [Float](repeating: 0, count: fftSize)
        var splitReal = [Float](repeating: 0, count: halfN)
        var splitImag = [Float](repeating: 0, count: halfN)
        var magSquared = [Float](repeating: 0, count: halfN)

        for startFrame in windowStarts {
            audioFile.framePosition = startFrame
            buffer.frameLength = 0
            do {
                try audioFile.read(into: buffer, frameCount: chunkFrames)
            } catch {
                continue
            }

            let framesRead = Int(buffer.frameLength)
            guard framesRead >= fftSize, let channelData = buffer.floatChannelData else { continue }

            let analyzedChannels = min(channels, 2)

            // 1. Dynamic range, peak, clipping, and 24-bit LSB check across read channels.
            var chunkPeak: Float = 0
            var chunkEnergySum: Double = 0

            for ch in 0..<analyzedChannels {
                let ptr = channelData[ch]
                var chPeak: Float = 0
                vDSP_maxmgv(ptr, 1, &chPeak, vDSP_Length(framesRead))
                if chPeak > chunkPeak { chunkPeak = chPeak }
                if chPeak > globalPeak { globalPeak = chPeak }

                var chMeanSq: Float = 0
                vDSP_measqv(ptr, 1, &chMeanSq, vDSP_Length(framesRead))
                chunkEnergySum += Double(chMeanSq) * Double(framesRead)

                for i in 0..<framesRead {
                    let s = ptr[i]
                    if abs(s) >= 0.99995 {
                        clippedCount += 1
                    }
                    if check24BitPadding && abs(s) > 1e-6 {
                        let scaled = Int64((Double(s) * 8_388_608.0).rounded())
                        if scaled != 0 {
                            nonZero24Samples += 1
                            if (scaled & 0xFF) != 0 {
                                nonZeroLow8BitsSamples += 1
                            }
                        }
                    }
                }
            }

            let chunkSamples = framesRead * analyzedChannels
            totalSumSquares += chunkEnergySum
            totalAnalyzedSamples += chunkSamples

            let chunkRMS = sqrt(chunkEnergySum / Double(max(1, chunkSamples)))
            if chunkRMS > 1e-5 {
                blockRMSValues.append(chunkRMS)
                blockPeakValues.append(Double(chunkPeak))
            }

            // 2. Mix down to mono for Welch spectral estimation.
            if analyzedChannels == 2 {
                var half: Float = 0.5
                vDSP_vasm(channelData[0], 1, channelData[1], 1, &half, &monoScratch, 1, vDSP_Length(framesRead))
            } else {
                memcpy(&monoScratch, channelData[0], framesRead * MemoryLayout<Float>.size)
            }

            var offset = 0
            while offset + fftSize <= framesRead {
                monoScratch.withUnsafeBufferPointer { monoPtr in
                    let sliceBase = monoPtr.baseAddress! + offset
                    var sliceMeanSq: Float = 0
                    vDSP_measqv(sliceBase, 1, &sliceMeanSq, vDSP_Length(fftSize))
                    // Skip near-silent slices (< -65 dBFS) so silence doesn't wash out spectral knees.
                    guard sliceMeanSq > 3.16e-7 else { return }

                    vDSP_vmul(sliceBase, 1, hannWindow, 1, &windowedScratch, 1, vDSP_Length(fftSize))

                    splitReal.withUnsafeMutableBufferPointer { realPtr in
                        splitImag.withUnsafeMutableBufferPointer { imagPtr in
                            var splitComplex = DSPSplitComplex(
                                realp: realPtr.baseAddress!,
                                imagp: imagPtr.baseAddress!
                            )
                            windowedScratch.withUnsafeBytes { rawBytes in
                                let complexPtr = rawBytes.bindMemory(to: DSPComplex.self).baseAddress!
                                vDSP_ctoz(complexPtr, 2, &splitComplex, 1, vDSP_Length(halfN))
                            }
                            vDSP_fft_zrip(fftSetup, &splitComplex, 1, log2N, FFTDirection(FFT_FORWARD))
                            vDSP_zvmags(&splitComplex, 1, &magSquared, 1, vDSP_Length(halfN))
                        }
                    }

                    for bin in 1..<halfN {
                        accumulatedPower[bin] += Double(magSquared[bin])
                    }
                    activeFFTCount += 1
                }
                offset += hopSize
            }
        }

        // Compute Peak, RMS, and Crest DR score.
        let peakDBFS: Double? = globalPeak > 1e-9 ? 20.0 * log10(Double(globalPeak)) : nil
        let overallRMS = totalAnalyzedSamples > 0 ? sqrt(totalSumSquares / Double(totalAnalyzedSamples)) : 0
        let rmsDBFS: Double? = overallRMS > 1e-9 ? 20.0 * log10(overallRMS) : nil
        let drScore = computeDynamicRangeDR(blockRMS: blockRMSValues, blockPeaks: blockPeakValues)

        // Effective bit depth.
        let effectiveBits: Int?
        let isZeroPadded24: Bool
        if check24BitPadding && nonZero24Samples >= 2_048 {
            let ratio = Double(nonZeroLow8BitsSamples) / Double(nonZero24Samples)
            if ratio < 0.002 {
                effectiveBits = 16
                isZeroPadded24 = true
            } else {
                effectiveBits = 24
                isZeroPadded24 = false
            }
        } else if sourceFormat.bitDepth > 0 {
            effectiveBits = sourceFormat.bitDepth
            isZeroPadded24 = false
        } else {
            effectiveBits = nil
            isZeroPadded24 = false
        }

        guard activeFFTCount > 0 else {
            let fallbackVerdict: AudioQualityVerdict = isLossless
                ? (isZeroPadded24 ? .paddedBitDepth(effectiveBits: 16, claimedBits: 24) : .inconclusive)
                : .nativeLossy
            return AudioQualityReport(
                fileURL: url,
                fileName: fileName,
                codec: sourceFormat.codec,
                sampleRate: sampleRate,
                claimedBitDepth: sourceFormat.bitDepth,
                effectiveBitDepth: effectiveBits,
                channels: channels,
                duration: duration,
                estimatedBandwidthHz: nil,
                dynamicRangeDR: drScore,
                peakDBFS: peakDBFS,
                rmsDBFS: rmsDBFS,
                clippedSamples: clippedCount,
                verdict: fallbackVerdict
            )
        }

        // Convert accumulated FFT power to normalized dB per bin (`0 dB` = `fftSize^2 / 4`).
        let normScale = 1.0 / (Double(activeFFTCount) * Double(fftSize) * Double(fftSize) * 0.25)
        var binDB = [Double](repeating: -140.0, count: halfN)
        for bin in 1..<halfN {
            let p = accumulatedPower[bin] * normScale
            binDB[bin] = p > 1e-14 ? 10.0 * log10(p) : -140.0
        }

        let binHz = sampleRate / Double(fftSize)
        let spectral = classifySpectrum(
            binDB: binDB,
            binHz: binHz,
            sampleRate: sampleRate,
            isLossless: isLossless
        )

        let finalVerdict: AudioQualityVerdict
        if !isLossless {
            finalVerdict = .nativeLossy
        } else if spectral.verdict != .authenticLossless {
            finalVerdict = spectral.verdict
        } else if isZeroPadded24 {
            finalVerdict = .paddedBitDepth(effectiveBits: 16, claimedBits: 24)
        } else {
            finalVerdict = .authenticLossless
        }

        return AudioQualityReport(
            fileURL: url,
            fileName: fileName,
            codec: sourceFormat.codec,
            sampleRate: sampleRate,
            claimedBitDepth: sourceFormat.bitDepth,
            effectiveBitDepth: effectiveBits,
            channels: channels,
            duration: duration,
            estimatedBandwidthHz: spectral.bandwidthHz,
            dynamicRangeDR: drScore,
            peakDBFS: peakDBFS,
            rmsDBFS: rmsDBFS,
            clippedSamples: clippedCount,
            verdict: finalVerdict
        )
    }

    /// Inspects up to `maxTracks` audio files inside an album or staging directory.
    public static func inspectFolder(at folderURL: URL, maxTracks: Int = 6) -> AlbumQualityReport {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return AlbumQualityReport(folderURL: folderURL, trackReports: [])
        }

        var audioURLs: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let ext = url.pathExtension.lowercased()
            if LibraryScanner.supportedExtensions.contains(ext) {
                audioURLs.append(url.standardizedFileURL)
            }
        }
        audioURLs.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        let sampled: [URL]
        if audioURLs.count <= maxTracks || maxTracks <= 0 {
            sampled = audioURLs
        } else {
            var picks: [URL] = []
            let step = Double(audioURLs.count - 1) / Double(max(1, maxTracks - 1))
            for i in 0..<maxTracks {
                let idx = min(audioURLs.count - 1, Int((Double(i) * step).rounded()))
                picks.append(audioURLs[idx])
            }
            sampled = picks
        }

        let reports = sampled.map { inspectFile(at: $0) }
        return AlbumQualityReport(folderURL: folderURL, trackReports: reports)
    }

    // MARK: - Spectral Classification

    private static func classifySpectrum(
        binDB: [Double],
        binHz: Double,
        sampleRate: Double,
        isLossless: Bool
    ) -> (bandwidthHz: Double, verdict: AudioQualityVerdict) {
        let nyquist = sampleRate * 0.5
        let safeTopHz = nyquist * 0.95

        func bandAverageDB(from lowHz: Double, to highHz: Double) -> Double {
            let b0 = max(1, Int((lowHz / binHz).rounded(.down)))
            let b1 = min(binDB.count - 1, Int((highHz / binHz).rounded(.up)))
            guard b1 >= b0 else { return -140.0 }
            // Average in linear power domain so narrow spikes and noise floors behave physically.
            var linearSum = 0.0
            for b in b0...b1 {
                linearSum += pow(10.0, binDB[b] / 10.0)
            }
            let meanLinear = linearSum / Double(b1 - b0 + 1)
            return meanLinear > 1e-14 ? 10.0 * log10(meanLinear) : -140.0
        }

        let midRefDB = bandAverageDB(from: 1_200, to: min(7_500, safeTopHz))
        guard midRefDB > -95.0 else {
            return (0, .inconclusive)
        }

        // Estimate upper -60 dB bandwidth relative to mid-band reference (scanning downward from Nyquist).
        let floorThreshold = max(-108.0, midRefDB - 58.0)
        var estimatedBW = safeTopHz
        let stepHz = 250.0
        var probeHz = safeTopHz
        while probeHz >= 4_000 {
            let subDB = bandAverageDB(from: max(1_000, probeHz - stepHz), to: probeHz)
            if subDB >= floorThreshold {
                estimatedBW = probeHz
                break
            }
            probeHz -= stepHz
        }

        guard isLossless else {
            return (estimatedBW, .nativeLossy)
        }

        // 1. Check for lossy brickwall transcode cutoff between 13.5 kHz and 19.25 kHz
        // (respecting Redbook CD's 20.0 kHz passband / anti-aliasing transition zone).
        if nyquist >= 21_500 {
            let maxCheckCutoff = 19_250.0
            var candidateHz = 13_500.0
            while candidateHz <= maxCheckCutoff {
                let belowDB = bandAverageDB(from: candidateHz - 1_400, to: candidateHz - 200)
                let stopHigh = min(21_400.0, safeTopHz)
                if stopHigh - (candidateHz + 600) >= 1_200.0 {
                    let aboveDB = bandAverageDB(from: candidateHz + 600, to: stopHigh)
                    let drop = belowDB - aboveDB
                    // Steep brickwall cliff (>= 22 dB across ~1 kHz) from active treble into a dead stopband shelf.
                    if belowDB >= midRefDB - 38.0,
                       belowDB >= -84.0,
                       drop >= 22.0,
                       aboveDB <= midRefDB - 35.0,
                       aboveDB <= -78.0
                    {
                        return (candidateHz, .suspectedTranscode(cutoffKHz: candidateHz / 1000.0))
                    }
                }
                candidateHz += 250.0
            }
        }

        // 2. Check for Fake Hi-Res upsample (`88.2 / 96 / 176.4 / 192 kHz` container with brickwall at `20.5–24.8 kHz`).
        if sampleRate >= 88_200 {
            let audibleTrebleDB = bandAverageDB(from: 13_000, to: 20_000)
            let ultrasonicTop = min(42_000.0, safeTopHz)
            if ultrasonicTop > 26_500 {
                let ultrasonicDB = bandAverageDB(from: 25_500, to: ultrasonicTop)
                let drop = audibleTrebleDB - ultrasonicDB
                // Locate steepest localized brickwall cliff between 20.5 and 24.8 kHz (~0.18 octave span).
                var cliffHz = 22_050.0
                var bestDrop = -Double.infinity
                var scanHz = 20_500.0
                while scanHz <= 24_750.0 {
                    let lo = bandAverageDB(from: scanHz - 1_400, to: scanHz - 200)
                    let hi = bandAverageDB(from: scanHz + 700, to: min(scanHz + 3_200, ultrasonicTop))
                    if lo - hi > bestDrop {
                        bestDrop = lo - hi
                        cliffHz = scanHz
                    }
                    scanHz += 250.0
                }

                if audibleTrebleDB >= midRefDB - 38.0,
                   audibleTrebleDB >= -84.0,
                   drop >= 22.0,
                   bestDrop >= 18.0,
                   ultrasonicDB <= midRefDB - 32.0,
                   ultrasonicDB <= -76.0
                {
                    return (
                        cliffHz,
                        .suspectedUpsample(
                            cutoffKHz: cliffHz / 1000.0,
                            claimedRateKHz: sampleRate / 1000.0
                        )
                    )
                }
            }
        }

        return (estimatedBW, .authenticLossless)
    }

    // MARK: - Dynamic Range & Window Helpers

    private static func computeDynamicRangeDR(blockRMS: [Double], blockPeaks: [Double]) -> Int? {
        guard !blockRMS.isEmpty, blockRMS.count == blockPeaks.count else { return nil }
        let sortedRMS = blockRMS.sorted(by: >)
        let topCount = max(1, Int(ceil(Double(sortedRMS.count) * 0.20)))
        var rmsSqSum = 0.0
        for i in 0..<topCount {
            rmsSqSum += sortedRMS[i] * sortedRMS[i]
        }
        let top20RMS = sqrt(rmsSqSum / Double(topCount))
        guard top20RMS > 1e-7 else { return nil }

        let sortedPeaks = blockPeaks.sorted(by: >)
        let referencePeak = sortedPeaks.count >= 2 ? sortedPeaks[1] : sortedPeaks[0]
        guard referencePeak > top20RMS else { return 1 }

        let dr = 20.0 * log10(referencePeak / top20RMS)
        return max(1, min(30, Int(dr.rounded())))
    }

    private static func distributedWindowStarts(
        totalFrames: AVAudioFramePosition,
        chunkFrames: AVAudioFramePosition,
        maxWindows: Int
    ) -> [AVAudioFramePosition] {
        let usableSpan = totalFrames - chunkFrames
        guard usableSpan > 0 else { return [0] }

        // Trim 8% intro/outro when file is at least 4x chunk length.
        let margin = totalFrames >= chunkFrames * 4 ? AVAudioFramePosition(Double(totalFrames) * 0.08) : 0
        let startMin = min(margin, usableSpan)
        let startMax = max(startMin, usableSpan - margin)
        let span = startMax - startMin

        if span < chunkFrames || maxWindows <= 1 {
            return [startMin]
        }

        let count = min(maxWindows, max(1, Int(span / chunkFrames) + 1))
        if count == 1 { return [startMin] }

        var positions: [AVAudioFramePosition] = []
        positions.reserveCapacity(count)
        for i in 0..<count {
            let frac = Double(i) / Double(count - 1)
            positions.append(startMin + AVAudioFramePosition(Double(span) * frac))
        }
        return positions
    }
}
