import CoreAudio
import Foundation
import Testing
@testable import Hush

@Suite("Pure Audio & Bit-Perfect Verification Tests")
struct PureAudioTests {
    // MARK: - 1. Sample-Rate Selection Policy

    @Test("SampleRateSelectionPolicy selects exact native match for standard rates without upsampling")
    func sampleRateExactMatchForStandardRates() {
        let supportedRates: [Double] = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
        let ranges = supportedRates.map(AudioSampleRateRange.init(exact:))

        for sourceRate in supportedRates {
            let decision = SampleRateSelectionPolicy.selectTargetRate(
                for: sourceRate,
                availableRanges: ranges,
                currentDeviceRate: 48_000
            )
            #expect(decision.targetRate == sourceRate)
            #expect(decision.isExactMatch)
            #expect(!decision.requiresResampling)
            #expect(decision.reason == nil)
        }
    }

    @Test("SampleRateSelectionPolicy picks closest supported rate when native is unsupported")
    func sampleRateClosestFallbackWhenUnsupported() {
        let ranges48_96 = [
            AudioSampleRateRange(exact: 48_000),
            AudioSampleRateRange(exact: 96_000)
        ]

        // 44.1 kHz on 48/96-only device -> 48 kHz with resampling.
        let decision44_1 = SampleRateSelectionPolicy.selectTargetRate(
            for: 44_100,
            availableRanges: ranges48_96,
            currentDeviceRate: 96_000
        )
        #expect(decision44_1.targetRate == 48_000)
        #expect(!decision44_1.isExactMatch)
        #expect(decision44_1.requiresResampling)
        #expect(decision44_1.reason != nil)

        // 88.2 kHz on 48/96-only device -> 96 kHz with resampling.
        let decision88_2 = SampleRateSelectionPolicy.selectTargetRate(
            for: 88_200,
            availableRanges: ranges48_96,
            currentDeviceRate: 48_000
        )
        #expect(decision88_2.targetRate == 96_000)
        #expect(!decision88_2.isExactMatch)
        #expect(decision88_2.requiresResampling)
        #expect(decision88_2.reason != nil)
    }

    @Test("SampleRateSelectionPolicy handles empty availableRanges cleanly")
    func sampleRateEmptyRangesFallback() {
        let mismatch = SampleRateSelectionPolicy.selectTargetRate(
            for: 96_000,
            availableRanges: [],
            currentDeviceRate: 48_000
        )
        #expect(mismatch.targetRate == 48_000)
        #expect(!mismatch.isExactMatch)
        #expect(mismatch.requiresResampling)
        #expect(mismatch.reason != nil)

        let matching = SampleRateSelectionPolicy.selectTargetRate(
            for: 48_000,
            availableRanges: [],
            currentDeviceRate: 48_000
        )
        #expect(matching.targetRate == 48_000)
        #expect(matching.isExactMatch)
        #expect(!matching.requiresResampling)
        #expect(matching.reason == nil)
    }

    @Test("SampleRateSelectionPolicy handles continuous hardware sample-rate ranges")
    func sampleRateContinuousRanges() {
        // Full range contains 96 kHz exactly.
        let fullRange = [AudioSampleRateRange(minimum: 44_100, maximum: 192_000)]
        let exact = SampleRateSelectionPolicy.selectTargetRate(
            for: 96_000,
            availableRanges: fullRange,
            currentDeviceRate: 48_000
        )
        #expect(exact.targetRate == 96_000)
        #expect(exact.isExactMatch)
        #expect(!exact.requiresResampling)

        // Restricted range clamps both ends honestly with resampling required.
        let restrictedRange = [AudioSampleRateRange(minimum: 48_000, maximum: 96_000)]
        let below = SampleRateSelectionPolicy.selectTargetRate(
            for: 44_100,
            availableRanges: restrictedRange,
            currentDeviceRate: 48_000
        )
        #expect(below.targetRate == 48_000)
        #expect(!below.isExactMatch)
        #expect(below.requiresResampling)

        let above = SampleRateSelectionPolicy.selectTargetRate(
            for: 192_000,
            availableRanges: restrictedRange,
            currentDeviceRate: 96_000
        )
        #expect(above.targetRate == 96_000)
        #expect(!above.isExactMatch)
        #expect(above.requiresResampling)
    }

    // MARK: - 2. AudioPathDiagnostics Strict Bit-Perfect Invariants

    @Test("AudioPathDiagnostics allows Bit-Perfect only when every invariant holds for 16-bit and 24-bit integer sources")
    func diagnosticsAllowsBitPerfectFor16And24Bit() {
        for bitDepth in [16, 24] {
            let source = SourceAudioFormat(
                codec: "FLAC",
                sampleRate: 96_000,
                bitDepth: bitDepth,
                channels: 2,
                isFloatingPoint: false
            )
            let diag = AudioPathDiagnostics.evaluate(
                sourceFormat: source,
                deviceName: "Moondrop Dawn Pro 2",
                deviceUID: "mock-dawn-pro-2",
                deviceNominalSampleRate: 96_000,
                deviceActualSampleRate: 96_000,
                isDeviceSampleRateConfirmed: true,
                outputChannelCount: 2,
                isPureModeEnabled: true,
                isExclusiveRequested: true,
                hogStatus: .acquired(pid: getpid()),
                graphTopology: .directToOutput,
                isResampling: false,
                digitalVolume: 1.0,
                activeDSPDescriptions: []
            )
            #expect(diag.isBitPerfect)
            #expect(diag.status == .bitPerfect)
            #expect(diag.detailLine.contains("Bit-perfect"))
            #expect(diag.detailLine.contains("Exclusive"))
            #expect(diag.detailLine.contains("Unity volume"))
        }
    }

    @Test("AudioPathDiagnostics forbids Bit-Perfect when resampling is active")
    func diagnosticsForbidsBitPerfectWhenResampling() {
        let diag = makeBaselineBitPerfectDiagnostics(
            sourceFormat: SourceAudioFormat(codec: "FLAC", sampleRate: 44_100, bitDepth: 16, channels: 2),
            deviceNominalSampleRate: 48_000,
            isResampling: true
        )
        #expect(!diag.isBitPerfect)
        #expect(diag.status == .resampling)
        #expect(diag.detailLine.contains("44.1 → 48 kHz"))
    }

    @Test("AudioPathDiagnostics forbids Bit-Perfect when any DSP is active")
    func diagnosticsForbidsBitPerfectWithActiveDSP() {
        for dsp in [["EQ"], ["ReplayGain"]] {
            let diag = makeBaselineBitPerfectDiagnostics(activeDSPDescriptions: dsp)
            #expect(!diag.isBitPerfect)
            #expect(diag.status == .shared)
            #expect(diag.detailLine.contains("DSP:"))
        }
    }

    @Test("AudioPathDiagnostics forbids Bit-Perfect when digital volume is below unity")
    func diagnosticsForbidsBitPerfectWhenVolumeBelowUnity() {
        let diag = makeBaselineBitPerfectDiagnostics(digitalVolume: 0.82)
        #expect(!diag.isBitPerfect)
        #expect(diag.status == .shared)
        #expect(diag.detailLine.contains("Digital volume 82%"))
    }

    @Test("AudioPathDiagnostics forbids Bit-Perfect in Shared Mode (hog off)")
    func diagnosticsForbidsBitPerfectWhenHogOff() {
        let diag = makeBaselineBitPerfectDiagnostics(
            isExclusiveRequested: false,
            hogStatus: .off
        )
        #expect(!diag.isBitPerfect)
        #expect(diag.status == .pure)
        #expect(diag.detailLine.contains("Shared"))
    }

    @Test("AudioPathDiagnostics forbids Bit-Perfect when device sample rate readback is unconfirmed")
    func diagnosticsForbidsBitPerfectWhenRateUnconfirmed() {
        let diag = makeBaselineBitPerfectDiagnostics(isDeviceSampleRateConfirmed: false)
        #expect(!diag.isBitPerfect)
        #expect(diag.status == .shared)
        #expect(diag.statusNote?.contains("unconfirmed") == true)
    }

    @Test("AudioPathDiagnostics forbids Bit-Perfect with mixer graph topology")
    func diagnosticsForbidsBitPerfectWithMainMixer() {
        let diag = makeBaselineBitPerfectDiagnostics(graphTopology: .viaMainMixer)
        #expect(!diag.isBitPerfect)
        #expect(diag.status == .pure)
    }

    @Test("AudioPathDiagnostics forbids Bit-Perfect on channel count mismatch")
    func diagnosticsForbidsBitPerfectOnChannelMismatch() {
        let diag = makeBaselineBitPerfectDiagnostics(
            sourceFormat: SourceAudioFormat(codec: "WAV", sampleRate: 96_000, bitDepth: 24, channels: 1),
            outputChannelCount: 2
        )
        #expect(!diag.isBitPerfect)
        #expect(diag.status == .pure)
        #expect(diag.statusNote?.contains("1ch → 2ch") == true)
    }

    @Test("AudioPathDiagnostics forbids Bit-Perfect for 32-bit integer over Float32 graph")
    func diagnosticsForbidsBitPerfectFor32BitSource() {
        let diag = makeBaselineBitPerfectDiagnostics(
            sourceFormat: SourceAudioFormat(codec: "WAV", sampleRate: 96_000, bitDepth: 32, channels: 2)
        )
        #expect(!diag.isBitPerfect)
        #expect(diag.status == .pure)
        #expect(diag.statusNote?.contains("Float32") == true)
    }

    // MARK: - 3. MockCoreAudioBackend + CoreAudioDeviceMonitor

    @Test("CoreAudioDeviceMonitor lists mock devices, selects explicit UID, and tracks disconnect/reconnect")
    @MainActor
    func deviceMonitorSelectionAndDisconnectLifecycle() {
        let builtIn = MockCoreAudioBackend.makeBuiltInOutput()
        let dawn = MockCoreAudioBackend.makeDawnPro2()
        let backend = MockCoreAudioBackend(devices: [builtIn, dawn], defaultDeviceID: builtIn.deviceID)
        let monitor = CoreAudioDeviceMonitor(backend: backend)
        defer { monitor.stopMonitoring() }

        #expect(monitor.availableOutputDevices.count == 2)

        // Select explicit USB DAC UID.
        monitor.selectOutputDevice(uid: dawn.uid)
        #expect(monitor.selectedDeviceUID == dawn.uid)
        #expect(monitor.currentOutputDeviceName == dawn.name)
        #expect(!monitor.isSelectedDeviceDisconnected)

        // Unplug DAWN PRO2.
        backend.devices = [builtIn]
        backend.emit(.deviceListChanged)
        monitor.refreshDevices()
        #expect(monitor.isSelectedDeviceDisconnected)

        // Replug DAWN PRO2.
        backend.devices = [builtIn, dawn]
        backend.emit(.deviceListChanged)
        monitor.refreshDevices()
        #expect(!monitor.isSelectedDeviceDisconnected)
        #expect(monitor.currentOutputDeviceName == dawn.name)
    }

    // MARK: - 4. MockCoreAudioBackend Hog Mode & AudioEngine Lifecycle

    @Test("MockCoreAudioBackend hog acquire verifies readback, respects busy PID, and rejects virtual devices")
    func hogModeAcquireBusyAndUnsupported() {
        let dawn = MockCoreAudioBackend.makeDawnPro2()
        let virtualDevice = MockCoreAudioBackend.makeVirtualDevice()
        let backend = MockCoreAudioBackend(devices: [dawn, virtualDevice], defaultDeviceID: dawn.deviceID)

        // Acquire & verify readback.
        let acquired = backend.acquireHogMode(for: dawn.deviceID)
        #expect(acquired == .acquired(pid: backend.currentPID))
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == backend.currentPID)

        // Release clears our PID.
        backend.releaseHogMode(for: dawn.deviceID)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == -1)

        // Busy by another PID must NOT overwrite that PID.
        let otherPID: pid_t = 99_999
        backend.hogOwners = [dawn.deviceID: otherPID]
        let busyStatus = backend.acquireHogMode(for: dawn.deviceID)
        #expect(busyStatus == .busy(ownerPID: otherPID))
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == otherPID)

        // Virtual/aggregate device returns unsupported.
        let unsupported = backend.acquireHogMode(for: virtualDevice.deviceID)
        if case .unsupported = unsupported {
            // Expected.
        } else {
            Issue.record("Expected .unsupported for virtual device, got \(unsupported)")
        }
    }

    @Test("AudioEngine releases hog mode on toggle off, Pure Mode off, device switch, and shutdown")
    @MainActor
    func engineReleasesHogModeOnLifecycleTransitions() throws {
        let wavURL = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2)
        defer { try? FileManager.default.removeItem(at: wavURL) }

        let builtIn = MockCoreAudioBackend.makeBuiltInOutput()
        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 44_100)
        let backend = MockCoreAudioBackend(devices: [builtIn, dawn], defaultDeviceID: builtIn.deviceID)

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: true,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        _ = try engine.loadAndPlay(url: wavURL)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == backend.currentPID)

        // 1. Exclusive toggle off releases hog.
        engine.configurePureAudio(isPureModeEnabled: true, isExclusiveModeEnabled: false)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == -1)

        // Re-enable Exclusive -> re-acquires hog.
        engine.configurePureAudio(isPureModeEnabled: true, isExclusiveModeEnabled: true)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == backend.currentPID)

        // 2. Pure Mode off releases hog.
        engine.configurePureAudio(isPureModeEnabled: false, isExclusiveModeEnabled: false)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == -1)

        // Re-enable Pure + Exclusive -> re-acquires hog.
        engine.configurePureAudio(isPureModeEnabled: true, isExclusiveModeEnabled: true)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == backend.currentPID)

        // 3. Device switch releases hog on old device.
        engine.selectOutputDevice(uid: builtIn.uid, rememberedName: builtIn.name)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == -1)

        // Switch back to DAWN and shutdown.
        engine.selectOutputDevice(uid: dawn.uid, rememberedName: dawn.name)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == backend.currentPID)

        // 4. Shutdown releases hog.
        engine.shutdown()
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == -1)
    }

    @Test("AudioEngine handles hog busy by another PID without stealing ownership")
    @MainActor
    func engineStaysSharedWhenHogBusy() throws {
        let wavURL = try makeTemporaryWAV(sampleRate: 44_100, bitDepth: 16, channels: 2)
        defer { try? FileManager.default.removeItem(at: wavURL) }

        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 44_100)
        let otherPID: pid_t = 99_999
        let backend = MockCoreAudioBackend(
            devices: [dawn],
            defaultDeviceID: dawn.deviceID,
            hogOwners: [dawn.deviceID: otherPID]
        )

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: true,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        _ = try engine.loadAndPlay(url: wavURL)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == otherPID)
        #expect(!engine.diagnostics.isBitPerfect)
        #expect(engine.diagnostics.hogStatus == .busy(ownerPID: otherPID))
        #expect(engine.diagnostics.hogStatus.fallbackReason?.contains("\(otherPID)") == true)
    }

    @Test("AudioEngine handles sample-rate switch failure gracefully and reports resampling")
    @MainActor
    func engineHandlesSampleRateSwitchFailure() throws {
        let wavURL = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2)
        defer { try? FileManager.default.removeItem(at: wavURL) }

        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 44_100)
        let backend = MockCoreAudioBackend(devices: [dawn], defaultDeviceID: dawn.deviceID)
        backend.sampleRateSetError = .sampleRateChangeFailed(target: 96_000, actual: 44_100, status: -50)

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: true,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        _ = try engine.loadAndPlay(url: wavURL)
        #expect(!engine.diagnostics.isBitPerfect)
        #expect(engine.diagnostics.isResampling)
        #expect(engine.diagnostics.status == .resampling)
        #expect(!backend.sampleRateSetCalls.isEmpty)
    }

    @Test("AudioEngine pauses playback, releases hog, and surfaces disconnect notice when selected DAC unplugs")
    @MainActor
    func engineHandlesExplicitDACDisconnectDuringPlayback() throws {
        let wavURL = try makeTemporaryWAV(sampleRate: 44_100, bitDepth: 16, channels: 2)
        defer { try? FileManager.default.removeItem(at: wavURL) }

        let builtIn = MockCoreAudioBackend.makeBuiltInOutput()
        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 44_100)
        let backend = MockCoreAudioBackend(devices: [builtIn, dawn], defaultDeviceID: builtIn.deviceID)

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: true,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        _ = try engine.loadAndPlay(url: wavURL)
        #expect(engine.isPlaying)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == backend.currentPID)

        // Simulate unplugging DAWN PRO2.
        backend.devices = [builtIn]
        engine.handleHardwareEvent(.deviceListChanged)

        #expect(!engine.isPlaying)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == nil)
        #expect(engine.audioNotice?.isDeviceDisconnected == true)
    }

    // MARK: - Helpers

    private func makeBaselineBitPerfectDiagnostics(
        sourceFormat: SourceAudioFormat = SourceAudioFormat(
            codec: "FLAC",
            sampleRate: 96_000,
            bitDepth: 24,
            channels: 2,
            isFloatingPoint: false
        ),
        deviceNominalSampleRate: Double = 96_000,
        isDeviceSampleRateConfirmed: Bool = true,
        outputChannelCount: Int = 2,
        isPureModeEnabled: Bool = true,
        isExclusiveRequested: Bool = true,
        hogStatus: HogModeStatus = .acquired(pid: getpid()),
        graphTopology: AudioGraphTopology = .directToOutput,
        isResampling: Bool = false,
        digitalVolume: Float = 1.0,
        activeDSPDescriptions: [String] = []
    ) -> AudioPathDiagnostics {
        AudioPathDiagnostics.evaluate(
            sourceFormat: sourceFormat,
            deviceName: "Moondrop Dawn Pro 2",
            deviceUID: "mock-dawn-pro-2",
            deviceNominalSampleRate: deviceNominalSampleRate,
            deviceActualSampleRate: isDeviceSampleRateConfirmed ? deviceNominalSampleRate : nil,
            isDeviceSampleRateConfirmed: isDeviceSampleRateConfirmed,
            outputChannelCount: outputChannelCount,
            isPureModeEnabled: isPureModeEnabled,
            isExclusiveRequested: isExclusiveRequested,
            hogStatus: hogStatus,
            graphTopology: graphTopology,
            isResampling: isResampling,
            digitalVolume: digitalVolume,
            activeDSPDescriptions: activeDSPDescriptions
        )
    }

    @Test("AudioPathPopoverView.filteredOutputDevices hides CADefaultDeviceAggregate and keeps real devices")
    func outputPickerFiltersSystemAggregateDevices() {
        let builtIn = MockCoreAudioBackend.makeBuiltInOutput()
        let dawn = MockCoreAudioBackend.makeDawnPro2()
        let systemAggregate = AudioOutputDevice(
            deviceID: 500,
            uid: "CADefaultDeviceAggregate-12345-0",
            name: "CADefaultDeviceAggregate-12345-0",
            outputChannelCount: 2,
            transport: .virtualOrAggregate,
            nominalSampleRate: 48_000,
            supportedSampleRateRanges: [AudioSampleRateRange(exact: 48_000)]
        )
        let customAggregate = AudioOutputDevice(
            deviceID: 501,
            uid: "user-aggregate-0",
            name: "Studio Aggregate",
            outputChannelCount: 2,
            transport: .virtualOrAggregate,
            nominalSampleRate: 48_000,
            supportedSampleRateRanges: [AudioSampleRateRange(exact: 48_000)]
        )

        let filtered = AudioPathPopoverView.filteredOutputDevices([
            builtIn,
            systemAggregate,
            dawn,
            customAggregate
        ])

        #expect(filtered.count == 3)
        #expect(filtered.contains(where: { $0.uid == builtIn.uid }))
        #expect(filtered.contains(where: { $0.uid == dawn.uid }))
        #expect(filtered.contains(where: { $0.uid == customAggregate.uid }))
        #expect(!filtered.contains(where: { $0.name.hasPrefix("CADefaultDeviceAggregate") }))
    }

    /// Generates a tiny valid RIFF/WAVE PCM silence file (~0.05s) so `AVAudioFile`
    /// and `PureFileInspector` read real format metadata deterministically in < 5ms.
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
        data.reserveCapacity(Int(44 + dataSize))

        // RIFF header
        data.append(contentsOf: "RIFF".utf8)
        data.appendLittleEndian(chunkSize)
        data.append(contentsOf: "WAVE".utf8)

        // fmt subchunk
        data.append(contentsOf: "fmt ".utf8)
        data.appendLittleEndian(UInt32(16))        // PCM subchunk size
        data.appendLittleEndian(UInt16(1))         // AudioFormat = PCM
        data.appendLittleEndian(channels)
        data.appendLittleEndian(sampleRate)
        data.appendLittleEndian(byteRate)
        data.appendLittleEndian(blockAlign)
        data.appendLittleEndian(bitDepth)

        // data subchunk
        data.append(contentsOf: "data".utf8)
        data.appendLittleEndian(dataSize)
        data.append(Data(count: Int(dataSize)))

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-test-\(sampleRate)Hz-\(bitDepth)bit-\(UUID().uuidString).wav")
        try data.write(to: url)
        return url
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { bytes in
            append(contentsOf: bytes)
        }
    }
}
