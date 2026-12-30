import AVFoundation
import CoreAudio
import Foundation
import Testing
@testable import Hush

/// Hardware-free mock implementing `HardwarePEQDeviceProtocol` for deterministic DAC read/write testing.
final class MockHardwarePEQDevice: HardwarePEQDeviceProtocol, @unchecked Sendable {
    private let lock = NSLock()
    let capabilities: HardwarePEQCapabilities
    private var _connected: Bool
    private var _slots: [HardwarePEQSlot]
    private var _writtenSlots: [HardwarePEQSlot] = []
    private var _writeError: Error?

    init(
        capabilities: HardwarePEQCapabilities = .moondropDawnPro2,
        connected: Bool = true,
        initialSlots: [HardwarePEQSlot] = []
    ) {
        self.capabilities = capabilities
        self._connected = connected
        self._slots = initialSlots
    }

    var writtenSlots: [HardwarePEQSlot] {
        lock.withLock { _writtenSlots }
    }

    var writeError: Error? {
        get { lock.withLock { _writeError } }
        set { lock.withLock { _writeError = newValue } }
    }

    func isConnected() -> Bool {
        lock.withLock { _connected }
    }

    func matches(coreAudioDevice: AudioOutputDevice) -> Bool {
        coreAudioDevice.name.lowercased().contains("dawn")
    }

    func readSlots() async throws -> [HardwarePEQSlot] {
        try lock.withLock {
            guard _connected else {
                throw HardwarePEQError.deviceNotConnected(capabilities.deviceModelName)
            }
            return _slots
        }
    }

    func writeSlot(_ slot: HardwarePEQSlot) async throws {
        let issues = capabilities.validate(bands: slot.bands, preampDB: slot.preampDB)
        guard issues.isEmpty else {
            throw HardwarePEQError.incompatibleCurve(issues.map(\.summary))
        }
        try lock.withLock {
            guard _connected else {
                throw HardwarePEQError.deviceNotConnected(capabilities.deviceModelName)
            }
            if let error = _writeError {
                throw error
            }
            _writtenSlots.append(slot)
            if let idx = _slots.firstIndex(where: { $0.slotIndex == slot.slotIndex }) {
                _slots[idx] = slot
            } else {
                _slots.append(slot)
            }
        }
    }
}

@Suite("Parametric Equalizer & Dawn Pro 2 Hardware PEQ Tests")
struct EqualizerTests {
    // MARK: - 1. 64-Bit Biquad Frequency Response & Stability

    @Test("BiquadMath produces accurate magnitude responses for Peak, Shelves, Notch, Pass, and All-Pass filters")
    func biquadFrequencyResponseAccuracy() {
        let sr = 96_000.0

        // Peak +6 dB @ 1 kHz
        let peak = EQBand(type: .peak, frequency: 1_000, gainDB: 6.0, q: 1.414)
        let peakCoeffs = BiquadMath.coefficients(for: peak, sampleRate: sr)
        #expect(abs(peakCoeffs.magnitudeDB(at: 1_000, sampleRate: sr) - 6.0) < 0.05)
        #expect(abs(peakCoeffs.magnitudeDB(at: 20, sampleRate: sr)) < 0.15)
        #expect(abs(peakCoeffs.magnitudeDB(at: 20_000, sampleRate: sr)) < 0.15)

        // Low Shelf +5 dB @ 100 Hz
        let lowShelf = EQBand(type: .lowShelf, frequency: 100, gainDB: 5.0, q: 0.707)
        let lsCoeffs = BiquadMath.coefficients(for: lowShelf, sampleRate: sr)
        #expect(abs(lsCoeffs.magnitudeDB(at: 20, sampleRate: sr) - 5.0) < 0.35)
        #expect(abs(lsCoeffs.magnitudeDB(at: 10_000, sampleRate: sr)) < 0.1)

        // High Shelf -4 dB @ 8 kHz
        let highShelf = EQBand(type: .highShelf, frequency: 8_000, gainDB: -4.0, q: 0.707)
        let hsCoeffs = BiquadMath.coefficients(for: highShelf, sampleRate: sr)
        #expect(abs(hsCoeffs.magnitudeDB(at: 100, sampleRate: sr)) < 0.1)
        #expect(hsCoeffs.magnitudeDB(at: 20_000, sampleRate: sr) < -3.0)

        // Notch @ 2 kHz cuts deeply at center and stays ~0 dB away from center
        let notch = EQBand(type: .notch, frequency: 2_000, gainDB: 0, q: 4.0)
        let notchCoeffs = BiquadMath.coefficients(for: notch, sampleRate: sr)
        #expect(notchCoeffs.magnitudeDB(at: 2_000, sampleRate: sr) < -40.0)
        #expect(abs(notchCoeffs.magnitudeDB(at: 100, sampleRate: sr)) < 0.1)

        // All-Pass maintains flat 0 dB magnitude across the spectrum
        let allPass = EQBand(type: .allPass, frequency: 1_000, gainDB: 0, q: 1.0)
        let apCoeffs = BiquadMath.coefficients(for: allPass, sampleRate: sr)
        for freq in [30.0, 250.0, 1_000.0, 4_000.0, 16_000.0] {
            #expect(abs(apCoeffs.magnitudeDB(at: freq, sampleRate: sr)) < 0.01)
        }

        // Stability near Nyquist (24 kHz band on 44.1 kHz stream must clamp safely without NaN/Inf)
        let highBand = EQBand(type: .peak, frequency: 24_000, gainDB: 12.0, q: 10.0)
        let safeCoeffs = BiquadMath.coefficients(for: highBand, sampleRate: 44_100)
        #expect(safeCoeffs.b0.isFinite && safeCoeffs.a1.isFinite && safeCoeffs.a2.isFinite)
    }

    @Test("ParametricEQProcessor amplifies 1 kHz sine accurately in 64-bit Double and supports unlimited bands cleanly")
    func processorTimeDomainAccuracyAndUnlimitedBands() {
        let sr = 48_000.0
        let frameCount = 4_096
        let processor = ParametricEQProcessor(sampleRate: sr, channels: 2)

        let boostBand = EQBand(type: .peak, frequency: 1_000, gainDB: 6.0, q: 1.414)
        processor.updateSnapshot(
            EqualizerDSPSnapshot(isEnabled: true, mode: .full, preampDB: 0.0, bands: [boostBand])
        )

        var left = [Float](repeating: 0, count: frameCount)
        var right = [Float](repeating: 0, count: frameCount)
        for i in 0..<frameCount {
            let sample = Float(0.2 * sin(2.0 * Double.pi * 1_000.0 * Double(i) / sr))
            left[i] = sample
            right[i] = sample
        }
        let dryRMS = rms(of: Array(left[1_024..<frameCount]))

        left.withUnsafeMutableBufferPointer { lPtr in
            right.withUnsafeMutableBufferPointer { rPtr in
                processor.process(channels: [lPtr.baseAddress!, rPtr.baseAddress!], frameCount: frameCount)
            }
        }

        let wetRMS = rms(of: Array(left[1_024..<frameCount]))
        let measuredGainDB = 20.0 * log10(wetRMS / dryRMS)
        #expect(abs(measuredGainDB - 6.0) < 0.25)

        // Unlimited bands (16 bands simultaneously) must stay finite with zero NaN/Inf.
        let sixteenBands: [EQBand] = (0..<16).map { (i: Int) -> EQBand in
            let filterType: EQFilterType
            switch i % 3 {
            case 0: filterType = .peak
            case 1: filterType = .lowShelf
            default: filterType = .highShelf
            }
            let freq = 40.0 * pow(1.45, Double(i))
            let gain: Double = (i % 2 == 0) ? 1.5 : -1.5
            return EQBand(type: filterType, frequency: freq, gainDB: gain, q: 1.8)
        }
        processor.updateSnapshot(
            EqualizerDSPSnapshot(isEnabled: true, mode: .full, preampDB: -3.0, bands: sixteenBands)
        )
        left.withUnsafeMutableBufferPointer { lPtr in
            right.withUnsafeMutableBufferPointer { rPtr in
                processor.process(channels: [lPtr.baseAddress!, rPtr.baseAddress!], frameCount: frameCount)
            }
        }
        let leftAllFinite = left.allSatisfy(\.isFinite)
        let rightAllFinite = right.allSatisfy(\.isFinite)
        #expect(leftAllFinite)
        #expect(rightAllFinite)
    }

    // MARK: - 2. Auto Preamp Headroom Protection

    @Test("Auto Preamp calculates negative headroom preventing digital clipping and returns 0 dB for cut-only curves")
    func autoPreampAntiClipping() {
        // LowShelf at 160 Hz (+6 dB) reaches full +6 dB below 60 Hz, constructively stacking with Peak at 50 Hz (+3 dB) to ~+8.7 dB.
        let boosted = [
            EQBand(type: .lowShelf, frequency: 160, gainDB: 6.0, q: 0.71),
            EQBand(type: .peak, frequency: 50, gainDB: 3.0, q: 1.4)
        ]
        let autoPreamp = BiquadMath.recommendedAutoPreampDB(bands: boosted, sampleRate: 96_000)
        #expect(autoPreamp <= -8.0)

        // Peak combined magnitude across spectrum with auto preamp applied must stay <= 0.05 dB.
        for freq in [20.0, 50.0, 60.0, 100.0, 160.0, 250.0, 1_000.0, 8_000.0, 16_000.0] {
            let combined = BiquadMath.combinedMagnitudeDB(bands: boosted, preampDB: autoPreamp, at: freq, sampleRate: 96_000)
            #expect(combined <= 0.05)
        }

        // Cut-only curve requires 0 dB preamp (never boosts).
        let cutOnly = [EQBand(type: .peak, frequency: 3_000, gainDB: -4.5, q: 1.5)]
        #expect(BiquadMath.recommendedAutoPreampDB(bands: cutOnly, sampleRate: 96_000) == 0.0)
    }

    // MARK: - 3. AutoEQ / Equalizer APO (.txt) Round-Trip

    @Test("AutoEQPresetCodec round-trips Equalizer APO .txt presets without losing preamp, frequency, gain, Q, or filter types")
    func autoEQRoundTrip() throws {
        let sampleAPO = """
        # Moondrop Dawn Pro 2 + IEM AutoEQ
        Preamp: -6.4 dB
        Filter 1: ON LSC Fc 105 Hz Gain 5.5 dB Q 0.70
        Filter 2: ON PK Fc 185 Hz Gain -2.3 dB Q 1.41
        Filter 3: OFF HSC Fc 10000 Hz Gain 1.8 dB Q 0.71
        Filter 4: ON HPQ Fc 25 Hz Q 0.71
        Filter 5: ON NO Fc 6200 Hz Q 5.0
        """

        let parsed = try AutoEQPresetCodec.parse(sampleAPO)
        #expect(abs(parsed.preampDB - (-6.4)) < 0.01)
        #expect(parsed.bands.count == 5)
        #expect(parsed.bands[0].type == .lowShelf && parsed.bands[0].isEnabled)
        #expect(parsed.bands[1].type == .peak && abs(parsed.bands[1].gainDB - (-2.3)) < 0.01)
        #expect(parsed.bands[2].type == .highShelf && !parsed.bands[2].isEnabled)
        #expect(parsed.bands[3].type == .highPass && abs(parsed.bands[3].frequency - 25.0) < 0.01)
        #expect(parsed.bands[4].type == .notch && abs(parsed.bands[4].q - 5.0) < 0.01)

        let exported = AutoEQPresetCodec.export(name: "Dawn Pro 2", preampDB: parsed.preampDB, bands: parsed.bands)
        let reparsed = try AutoEQPresetCodec.parse(exported)

        #expect(abs(reparsed.preampDB - parsed.preampDB) < 0.01)
        #expect(reparsed.bands.count == parsed.bands.count)
        for (lhs, rhs) in zip(parsed.bands, reparsed.bands) {
            #expect(lhs.isEnabled == rhs.isEnabled)
            #expect(lhs.type == rhs.type)
            #expect(abs(lhs.frequency - rhs.frequency) < 0.05)
            #expect(abs(lhs.gainDB - rhs.gainDB) < 0.02)
            #expect(abs(lhs.q - rhs.q) < 0.01)
        }
    }

    // MARK: - 4. Dawn Pro 2 Hardware Validation, Packet Codec & Auto-Bypass to Bit-Perfect

    @Test("HardwarePEQCapabilities validates Dawn Pro 2 chip limits and USB HID packet codec round-trips")
    func dawnPro2ValidationAndPacketCodec() throws {
        let caps = HardwarePEQCapabilities.moondropDawnPro2

        let invalidBands: [EQBand] = (0..<11).map { (i: Int) -> EQBand in
            let type: EQFilterType = (i == 0) ? .allPass : .peak
            let freq: Double = (i == 1) ? 12.0 : (1_000.0 + Double(i) * 100.0)
            let gain: Double = (i == 2) ? 18.0 : 2.0
            let q: Double = (i == 3) ? 25.0 : 1.0
            return EQBand(type: type, frequency: freq, gainDB: gain, q: q)
        }
        let issues = caps.validate(bands: invalidBands, preampDB: -18.0)
        #expect(issues.contains { if case .tooManyBands = $0 { return true }; return false })
        #expect(issues.contains { if case .preampOutOfRange = $0 { return true }; return false })
        #expect(issues.contains { if case .unsupportedFilterType = $0 { return true }; return false })
        #expect(issues.contains { if case .frequencyOutOfRange = $0 { return true }; return false })
        #expect(issues.contains { if case .gainOutOfRange = $0 { return true }; return false })
        #expect(issues.contains { if case .qOutOfRange = $0 { return true }; return false })

        let fitted = caps.fitted(preampDB: -18.0, bands: invalidBands)
        #expect(caps.validate(bands: fitted.bands, preampDB: fitted.preampDB).isEmpty)

        // Packet encode/decode round-trip (Walkplay / Moondrop Dawn Pro 2 0x4B format)
        let original = EQBand(isEnabled: true, type: .lowShelf, frequency: 105, gainDB: -3.25, q: 0.75)
        let packet = MoondropDawnPro2HardwarePEQDriver.encodeBandWriteReport(slotIndex: 9, bandIndex: 2, band: original)
        #expect(packet[0] == 0x4B)
        #expect(packet[2] == 0x09)
        #expect(packet[5] == 2)
        #expect(packet[36] == 9)
        let decoded = try #require(MoondropDawnPro2HardwarePEQDriver.decodeBandReadReport(packet))
        #expect(decoded.isEnabled == original.isEnabled)
        #expect(decoded.type == original.type)
        #expect(abs(decoded.frequency - original.frequency) < 1.0)
        #expect(abs(decoded.gainDB - original.gainDB) < 0.02)
        #expect(abs(decoded.q - original.q) < 0.02)

        // Verify Q30 IIR biquad bytes match real Dawn Pro 2 (fw 1.5) hardware capture bit-for-bit
        let hwBand0 = EQBand(isEnabled: true, type: .peak, frequency: 40, gainDB: 4.5, q: 0.5)
        let hwIIR = MoondropDawnPro2HardwarePEQDriver.encodeHardwareBiquadBytes(for: hwBand0)
        let expectedIIR: [UInt8] = [
            0x1c, 0x6d, 0x16, 0x40,
            0x0e, 0x30, 0x42, 0x80,
            0x86, 0x7f, 0xa7, 0x3f,
            0xf2, 0xcf, 0xbd, 0x7f,
            0x5e, 0x13, 0x42, 0xc0
        ]
        #expect(hwIIR == expectedIIR)
    }

    @Test("Enabling PEQ keeps Pure + Exclusive active with DSP / EQ Active badge, and Write to DAC auto-bypasses back to Bit-Perfect")
    @MainActor
    func equalizerAudioEngineStatusAndHardwareWriteAutoBypass() async throws {
        let wav96 = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2)
        let tempStorage = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-eq-test-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: wav96)
            try? FileManager.default.removeItem(at: tempStorage)
        }

        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 96_000)
        let builtIn = MockCoreAudioBackend.makeBuiltInOutput()
        let backend = MockCoreAudioBackend(devices: [builtIn, dawn], defaultDeviceID: builtIn.deviceID)

        let existingSlot = HardwarePEQSlot(
            slotIndex: 0,
            name: "Dawn Slot 1",
            preampDB: -2.0,
            bands: [EQBand(type: .lowShelf, frequency: 90, gainDB: 2.0, q: 0.71)],
            isActive: true
        )
        let mockDAC = MockHardwarePEQDevice(connected: true, initialSlots: [existingSlot])
        let eqStore = EqualizerStore(storageURL: tempStorage, hardwareDriver: mockDAC)

        // Silence invariant: RTA must default to OFF.
        #expect(!eqStore.isRTAEnabled)

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: true,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        eqStore.onSnapshotChanged = { snapshot in
            engine.applyEqualizerSnapshot(snapshot)
        }
        eqStore.bindToOutputDevice(uid: dawn.uid, name: dawn.name, device: dawn)

        // 1. Baseline: EQ bypassed -> pure Bit-perfect.
        _ = try engine.loadAndPlay(url: wav96)
        #expect(engine.diagnostics.isBitPerfect)
        #expect(engine.diagnostics.status == .bitPerfect)

        // 2. Enable software PEQ with active bands -> Pure + Exclusive stay ON, status honestly reports DSP / EQ Active.
        eqStore.applyPreset(id: "builtin.dawn_pro2_reference")
        eqStore.setEnabled(true)

        #expect(engine.isPureModeEnabled)
        #expect(engine.isExclusiveModeEnabled)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == backend.currentPID)
        #expect(!engine.diagnostics.isBitPerfect)
        #expect(engine.diagnostics.status == .dspActive)
        #expect(engine.diagnostics.status.badgeLabel == "DSP / EQ Active")
        #expect(engine.diagnostics.graphTopology == .viaEQToOutput)
        #expect(engine.diagnostics.detailLine.contains("Exclusive"))
        #expect(engine.diagnostics.detailLine.contains("DSP:"))

        // 3. Write to DAC hardware -> verifies write, auto-bypasses software EQ, and restores Bit-perfect!
        let wrote = await eqStore.writeCurrentCurveToHardwareDAC()
        #expect(wrote)
        #expect(mockDAC.writtenSlots.count == 1)
        #expect(!eqStore.profile.isEnabled)
        #expect(eqStore.profile.hardwareActivePresetName != nil)
        #expect(engine.diagnostics.isBitPerfect)
        #expect(engine.diagnostics.status == .bitPerfect)
        #expect(engine.diagnostics.graphTopology == .directToOutput)

        // 4. Per-device UID binding & JSON persistence round-trip.
        eqStore.bindToOutputDevice(uid: builtIn.uid, name: builtIn.name, device: builtIn)
        eqStore.setMode(.simple)
        eqStore.setSimpleBandGain(at: 0, gainDB: 4.5)
        eqStore.setEnabled(true)

        let reloaded = EqualizerStore(storageURL: tempStorage, hardwareDriver: mockDAC)
        reloaded.bindToOutputDevice(uid: builtIn.uid, name: builtIn.name, device: builtIn)
        #expect(reloaded.profile.isEnabled)
        #expect(reloaded.profile.mode == .simple)
        #expect(abs(reloaded.profile.simpleBands[0].gainDB - 4.5) < 0.01)

        reloaded.bindToOutputDevice(uid: dawn.uid, name: dawn.name, device: dawn)
        #expect(!reloaded.profile.isEnabled)
        #expect(reloaded.profile.hardwareActivePresetName != nil)

        // 5. Read slots from hardware DAC.
        await eqStore.readSlotsFromHardwareDAC()
        #expect(!eqStore.hardwareSlots.isEmpty)
        #expect(eqStore.profile.mode == .full)
    }

    // MARK: - Helpers

    private func rms(of samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let sumSq = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
        return sqrt(sumSq / Double(samples.count))
    }

    private func makeTemporaryWAV(
        sampleRate: UInt32,
        bitDepth: UInt16,
        channels: UInt16,
        durationSeconds: Double = 0.05
    ) throws -> URL {
        let bytesPerSample = UInt32(bitDepth / 8)
        let blockAlign = UInt16(UInt32(channels) * bytesPerSample)
        let byteRate = sampleRate * UInt32(blockAlign)
        let frameCount = max(UInt32((Double(sampleRate) * durationSeconds).rounded()), 1)
        let dataSize = frameCount * UInt32(blockAlign)
        let chunkSize = 36 + dataSize

        var data = Data()
        data.append(contentsOf: "RIFF".utf8)
        appendLE(chunkSize, to: &data)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(UInt32(16), to: &data)
        appendLE(UInt16(1), to: &data)
        appendLE(channels, to: &data)
        appendLE(sampleRate, to: &data)
        appendLE(byteRate, to: &data)
        appendLE(blockAlign, to: &data)
        appendLE(bitDepth, to: &data)
        data.append(contentsOf: "data".utf8)
        appendLE(dataSize, to: &data)
        data.append(Data(count: Int(dataSize)))

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-eq-wav-\(UUID().uuidString).wav")
        try data.write(to: url)
        return url
    }

    private func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}
