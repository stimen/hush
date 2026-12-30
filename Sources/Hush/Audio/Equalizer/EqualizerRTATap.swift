import Accelerate
import AVFoundation
import Foundation
import os

/// Optional, lightweight Real-Time Analyzer (RTA) spectrum processor using Accelerate `vDSP` FFT.
/// **OFF by default** to honor Hush's silence principle; tap is installed only while the user
/// explicitly enables RTA inside the Equalizer tab.
public final class EqualizerRTATap: @unchecked Sendable {
    public static let binCount: Int = 48
    public static let fftSize: Int = 2_048

    private let log2n: vDSP_Length
    private let fftSetup: FFTSetup?
    private let window: [Float]
    private let lock = OSAllocatedUnfairLock<[Float]>(initialState: Array(repeating: -96.0, count: binCount))
    private let minIntervalSeconds: TimeInterval = 1.0 / 30.0
    private var lastEmitHostTime: TimeInterval = 0

    public init() {
        self.log2n = vDSP_Length(log2(Double(Self.fftSize)))
        self.fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
        var hann = [Float](repeating: 0, count: Self.fftSize)
        vDSP_hann_window(&hann, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))
        self.window = hann
    }

    deinit {
        if let fftSetup {
            vDSP_destroy_fftsetup(fftSetup)
        }
    }

    /// Returns the latest 48 log-spaced dBFS spectrum values (`-96...0 dB`) covering `20 Hz – 20 kHz`.
    public func latestBins() -> [Float] {
        lock.withLock { $0 }
    }

    public func reset() {
        lock.withLock { bins in
            for i in bins.indices {
                bins[i] = -96.0
            }
        }
    }

    /// Processes an incoming `AVAudioPCMBuffer` from an `AVAudioNode` tap (runs on audio tap queue).
    public func ingest(buffer: AVAudioPCMBuffer, onUpdate: @escaping @Sendable ([Float]) -> Void) {
        let now = CACurrentMediaTime()
        guard now - lastEmitHostTime >= minIntervalSeconds else { return }
        lastEmitHostTime = now

        guard let fftSetup,
              let channelData = buffer.floatChannelData,
              buffer.frameLength > 0 else {
            return
        }

        let sampleRate = buffer.format.sampleRate
        guard sampleRate > 0 else { return }

        let count = min(Int(buffer.frameLength), Self.fftSize)
        let channels = Int(buffer.format.channelCount)
        var mono = [Float](repeating: 0, count: Self.fftSize)

        if channels >= 2 {
            let left = channelData[0]
            let right = channelData[1]
            for i in 0..<count {
                mono[i] = 0.5 * (left[i] + right[i])
            }
        } else {
            let ch0 = channelData[0]
            for i in 0..<count {
                mono[i] = ch0[i]
            }
        }

        // Apply Hann window
        vDSP_vmul(mono, 1, window, 1, &mono, 1, vDSP_Length(Self.fftSize))

        let halfN = Self.fftSize / 2
        var real = [Float](repeating: 0, count: halfN)
        var imag = [Float](repeating: 0, count: halfN)
        var magnitudes = [Float](repeating: 0, count: halfN)

        real.withUnsafeMutableBufferPointer { realPtr in
            imag.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                mono.withUnsafeBytes { rawBytes in
                    let complexPtr = rawBytes.bindMemory(to: DSPComplex.self)
                    vDSP_ctoz(complexPtr.baseAddress!, 2, &split, 1, vDSP_Length(halfN))
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &magnitudes, 1, vDSP_Length(halfN))
            }
        }

        let scale = 1.0 / Float(Self.fftSize * Self.fftSize)
        let logMin = log10(20.0)
        let logMax = log10(min(20_000.0, sampleRate * 0.49))
        let binHz = sampleRate / Double(Self.fftSize)

        var computed = [Float](repeating: -96.0, count: Self.binCount)
        for b in 0..<Self.binCount {
            let t0 = Double(b) / Double(Self.binCount)
            let t1 = Double(b + 1) / Double(Self.binCount)
            let f0 = pow(10.0, logMin + (logMax - logMin) * t0)
            let f1 = pow(10.0, logMin + (logMax - logMin) * t1)
            let k0 = max(1, min(halfN - 1, Int(floor(f0 / binHz))))
            let k1 = max(k0, min(halfN - 1, Int(ceil(f1 / binHz))))

            var peakMagSq: Float = 0
            for k in k0...k1 {
                if magnitudes[k] > peakMagSq {
                    peakMagSq = magnitudes[k]
                }
            }

            let power = max(peakMagSq * scale, 1e-12)
            let db = max(-96.0, min(0.0, 10.0 * log10f(power) + 12.0))
            computed[b] = db
        }

        let computedSnapshot = computed
        let smoothed: [Float] = lock.withLock { prev in
            for i in 0..<Self.binCount {
                let target = computedSnapshot[i]
                // Fast attack, smooth decay for calm editorial readability.
                prev[i] = target > prev[i]
                    ? (prev[i] * 0.35 + target * 0.65)
                    : (prev[i] * 0.78 + target * 0.22)
            }
            return prev
        }

        onUpdate(smoothed)
    }
}
