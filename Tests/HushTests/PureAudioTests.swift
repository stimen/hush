import AVFoundation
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
            #expect(diag.status == .dspActive)
            #expect(diag.status.badgeLabel == "DSP / EQ Active")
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

    // MARK: - 5. Audit Regression Tests (T1–T8: C1–C5, H1, H3)

    @Test("T1 (C2): reconfigureCurrentTrack with Pure Mode disabled never switches hardware sample rate")
    @MainActor
    func reconfigureWithPureModeDisabledNeverSwitchesHardwareRate() async throws {
        let wav96 = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2)
        defer { try? FileManager.default.removeItem(at: wav96) }

        let builtIn = MockCoreAudioBackend.makeBuiltInOutput(nominalSampleRate: 48_000)
        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 44_100)
        let backend = MockCoreAudioBackend(devices: [builtIn, dawn], defaultDeviceID: builtIn.deviceID)

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: false,
            isExclusiveModeEnabled: false,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        _ = try engine.loadAndPlay(url: wav96)
        #expect(backend.sampleRateSetCalls.isEmpty)
        #expect(engine.diagnostics.status == .resampling)

        // Trigger reconfigure via device switches, configurePureAudio, and an external configuration change.
        engine.selectOutputDevice(uid: builtIn.uid, rememberedName: builtIn.name)
        engine.selectOutputDevice(uid: dawn.uid, rememberedName: dawn.name)
        engine.configurePureAudio(isPureModeEnabled: false, isExclusiveModeEnabled: false)

        engine.internalReconfigureSuppressionWindow = 0
        try await Task.sleep(for: .milliseconds(20))
        engine.simulateConfigurationChangeNotificationForTesting()
        try await Task.sleep(for: .milliseconds(160))

        #expect(backend.sampleRateSetCalls.isEmpty)
        #expect(backend.nominalSampleRate(for: dawn.deviceID) == 44_100)
        #expect(engine.diagnostics.status == .resampling)
        #expect(!engine.diagnostics.isBitPerfect)
    }

    @Test("T2 (C2): reconfigureCurrentTrack switches hardware to nearest supported rate when resampling is required")
    @MainActor
    func reconfigureWithUnsupportedRateSwitchesToNearestSupportedRate() throws {
        let wav88_2 = try makeTemporaryWAV(sampleRate: 88_200, bitDepth: 24, channels: 2)
        defer { try? FileManager.default.removeItem(at: wav88_2) }

        let builtIn48_96 = MockCoreAudioBackend.makeBuiltInOutput(
            nominalSampleRate: 48_000,
            supportedRates: [48_000, 96_000]
        )
        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 88_200)
        let backend = MockCoreAudioBackend(devices: [builtIn48_96, dawn], defaultDeviceID: builtIn48_96.deviceID)

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: false,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        _ = try engine.loadAndPlay(url: wav88_2)
        #expect(engine.diagnostics.status == .pure)

        backend.resetCallLogs()
        // Switching to a [48, 96]-only device currently at 48 kHz must switch hardware to 96 kHz and resample 88.2 -> 96.
        engine.selectOutputDevice(uid: builtIn48_96.uid, rememberedName: builtIn48_96.name)

        #expect(backend.sampleRateSetCalls.contains { $0.deviceID == builtIn48_96.deviceID && abs($0.rate - 96_000) < 1.0 })
        #expect(backend.nominalSampleRate(for: builtIn48_96.deviceID) == 96_000)
        #expect(engine.diagnostics.status == .resampling)
        #expect(engine.diagnostics.resamplingToRate == 96_000)
    }

    @Test("T3 (C1): rapid resampler seek and format/channel switches never crash or fire stale completions")
    @MainActor
    func resamplerCancelAndRapidSeekOrTrackSwitchNeverCrashesOrStales() async throws {
        let wav44Stereo = try makeTemporaryWAV(sampleRate: 44_100, bitDepth: 16, channels: 2, durationSeconds: 0.35)
        let wav96Stereo = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2, durationSeconds: 0.35)
        let wav48Mono = try makeTemporaryWAV(sampleRate: 48_000, bitDepth: 16, channels: 1, durationSeconds: 0.35)
        defer {
            try? FileManager.default.removeItem(at: wav44Stereo)
            try? FileManager.default.removeItem(at: wav96Stereo)
            try? FileManager.default.removeItem(at: wav48Mono)
        }

        let builtIn = MockCoreAudioBackend.makeBuiltInOutput(
            nominalSampleRate: 48_000,
            supportedRates: [48_000, 96_000]
        )
        let backend = MockCoreAudioBackend(devices: [builtIn], defaultDeviceID: builtIn.deviceID)

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: false,
            selectedDeviceUID: builtIn.uid,
            rememberedDeviceName: builtIn.name
        )
        defer { engine.shutdown() }

        var finishedCount = 0
        engine.onTrackFinished = {
            finishedCount += 1
        }

        var lastGeneration = engine.currentGeneration
        let urls = [wav44Stereo, wav96Stereo, wav48Mono]

        for iteration in 0..<20 {
            let url = urls[iteration % urls.count]
            _ = try engine.loadAndPlay(url: url)
            #expect(engine.currentGeneration > lastGeneration)
            lastGeneration = engine.currentGeneration

            // Exercise rapid seeks during active resampling and direct playback.
            engine.seek(to: 0.05)
            engine.seek(to: 0.15)
            engine.seek(to: 0.02)
            #expect(engine.currentGeneration > lastGeneration)
            lastGeneration = engine.currentGeneration
        }

        // Load final deterministic track and allow any stray async tasks to settle.
        _ = try engine.loadAndPlay(url: wav96Stereo)
        try await Task.sleep(for: .milliseconds(40))

        #expect(finishedCount == 0)
        #expect(engine.isPlaying)
        #expect(engine.diagnostics.sourceFormat?.sampleRate == 96_000)
        #expect(engine.diagnostics.sourceFormat?.channels == 2)
    }

    @Test("T4 (C4): MasteringResamplerStream handles 192 kHz -> 44.1 kHz high downsample without premature EOF")
    func resamplerHighDownsampleRatioDoesNotTerminateEarly() throws {
        let short192 = try makeTemporaryWAV(sampleRate: 192_000, bitDepth: 24, channels: 2, durationSeconds: 0.05)
        let longer192 = try makeTemporaryWAV(sampleRate: 192_000, bitDepth: 24, channels: 2, durationSeconds: 0.5)
        defer {
            try? FileManager.default.removeItem(at: short192)
            try? FileManager.default.removeItem(at: longer192)
        }

        let dummyNode = AVAudioPlayerNode()

        for (url, duration) in [(short192, 0.05), (longer192, 0.5)] {
            let file = try AVAudioFile(forReading: url)
            let maybeStream = MasteringResamplerStream(
                file: file,
                playerNode: dummyNode,
                targetSampleRate: 44_100,
                chunkFrames: 1_024,
                onFinished: { _ in }
            )
            let stream = try #require(maybeStream)

            let result = stream.convertAllFramesForTesting(fromFrame: 0)
            let expectedFrames = Int((duration * 44_100.0).rounded())

            #expect(result.buffers > 0)
            // Mastering FIR priming + tail must produce close to the full converted frame count (not truncate early).
            #expect(result.frames >= AVAudioFramePosition(Double(expectedFrames) * 0.90))
            #expect(result.frames <= AVAudioFramePosition(Double(expectedFrames) * 1.15) + 128)
        }
    }

    @Test("T5 (C3): internal sample-rate switch suppresses delayed AVAudioEngineConfigurationChange loop")
    @MainActor
    func internalRateSwitchSuppressesDelayedConfigurationChangeLoop() async throws {
        let wav96 = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2, durationSeconds: 2.0)
        defer { try? FileManager.default.removeItem(at: wav96) }

        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 44_100)
        let backend = MockCoreAudioBackend(devices: [dawn], defaultDeviceID: dawn.deviceID)

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: true,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        engine.internalReconfigureSuppressionWindow = 0.45

        _ = try engine.loadAndPlay(url: wav96)
        #expect(engine.isPlaying)
        #expect(engine.reconfigureCountForTesting == 0)

        // Simulate delayed asynchronous CoreAudio notifications triggered by our own clock/hog switch.
        engine.simulateConfigurationChangeNotificationForTesting()
        try await Task.sleep(for: .milliseconds(15))
        engine.simulateConfigurationChangeNotificationForTesting()

        // Wait past the 80 ms debounce window while verifying no spurious reconfigure happened.
        try await Task.sleep(for: .milliseconds(120))
        await engine.waitForConfigurationRecoveryForTesting()
        #expect(engine.reconfigureCountForTesting == 0)
        #expect(engine.isPlaying)
        #expect(engine.audioNotice == nil)

        // After suppression window expires, a genuine external configuration change still recovers cleanly.
        try await Task.sleep(for: .milliseconds(380))
        engine.simulateConfigurationChangeNotificationForTesting()
        try await Task.sleep(for: .milliseconds(20))
        await engine.waitForConfigurationRecoveryForTesting()
        #expect(engine.reconfigureCountForTesting == 1)
        #expect(engine.isPlaying)
        #expect(engine.audioNotice == nil)
    }

    @Test("T6 (C5): Bit-Perfect is denied when output binding fails, rate mismatches on readback, or resampler is unavailable")
    @MainActor
    func bitPerfectDeniedWhenOutputBindingOrRateOrResamplerFails() throws {
        let wav96 = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2)
        let wav44 = try makeTemporaryWAV(sampleRate: 44_100, bitDepth: 16, channels: 2)
        defer {
            try? FileManager.default.removeItem(at: wav96)
            try? FileManager.default.removeItem(at: wav44)
        }

        // Subcase A: AUHAL output device binding fails.
        do {
            let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 96_000)
            let backend = MockCoreAudioBackend(devices: [dawn], defaultDeviceID: dawn.deviceID)
            backend.shouldFailOutputDeviceBinding = true

            let engine = AudioEngine(
                backend: backend,
                isPureModeEnabled: true,
                isExclusiveModeEnabled: true,
                selectedDeviceUID: dawn.uid,
                rememberedDeviceName: dawn.name
            )
            defer { engine.shutdown() }

            _ = try engine.loadAndPlay(url: wav96)
            #expect(!engine.diagnostics.isBitPerfect)
            #expect(engine.diagnostics.status == .shared)
            #expect(engine.diagnostics.statusNote?.contains("binding") == true)
        }

        // Subcase B: setNominalSampleRate returns without throwing, but device stayed at a mismatched rate.
        do {
            let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 44_100)
            let backend = MockCoreAudioBackend(devices: [dawn], defaultDeviceID: dawn.deviceID)
            backend.sampleRateSetReturnsMismatchedRate = 48_000

            let engine = AudioEngine(
                backend: backend,
                isPureModeEnabled: true,
                isExclusiveModeEnabled: true,
                selectedDeviceUID: dawn.uid,
                rememberedDeviceName: dawn.name
            )
            defer { engine.shutdown() }

            _ = try engine.loadAndPlay(url: wav96)
            #expect(!engine.diagnostics.isBitPerfect)
            #expect(engine.diagnostics.isResampling)
            #expect(engine.diagnostics.status == .resampling)
        }

        // Subcase C: Software resampler creation returns nil on a mismatched rate — must still report resampling honestly.
        do {
            let builtIn = MockCoreAudioBackend.makeBuiltInOutput(
                nominalSampleRate: 48_000,
                supportedRates: [48_000]
            )
            let backend = MockCoreAudioBackend(devices: [builtIn], defaultDeviceID: builtIn.deviceID)

            let engine = AudioEngine(
                backend: backend,
                isPureModeEnabled: true,
                isExclusiveModeEnabled: false,
                selectedDeviceUID: builtIn.uid,
                rememberedDeviceName: builtIn.name
            )
            defer { engine.shutdown() }

            engine.resamplerFactoryForTesting = { _, _, _, _ in nil }

            _ = try engine.loadAndPlay(url: wav44)
            #expect(!engine.diagnostics.isBitPerfect)
            #expect(engine.diagnostics.isResampling)
            #expect(engine.diagnostics.status == .resampling)
            #expect(engine.diagnostics.statusNote?.contains("Software resampler unavailable") == true)
        }
    }

    @Test("T7 (H1): CoreAudioDeviceMonitor and AudioEngine do not duplicate events or clobber watched devices")
    @MainActor
    func deviceMonitorAndAudioEngineDoNotDuplicateEventsOrClearWatch() async throws {
        let wav44 = try makeTemporaryWAV(sampleRate: 44_100, bitDepth: 16, channels: 2)
        let suiteName = "com.hush.tests.pureaudit.h1.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-audit-h1-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempRoot)
            try? FileManager.default.removeItem(at: wav44)
        }

        let builtIn = MockCoreAudioBackend.makeBuiltInOutput()
        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 44_100)
        let backend = MockCoreAudioBackend(devices: [builtIn, dawn], defaultDeviceID: builtIn.deviceID)

        let preferences = HushPreferences(userDefaults: defaults)
        preferences.selectedOutputDeviceUID = dawn.uid
        preferences.selectedOutputDeviceName = dawn.name
        preferences.isPureModeEnabled = true
        preferences.isExclusiveModeEnabled = false

        let libraryStore = LibraryStore(
            bookmarkStore: BookmarkStore(userDefaults: defaults, keyPrefix: "hush.test.h1"),
            cacheStore: LibraryCacheStore(indexURL: tempRoot.appendingPathComponent("index.json")),
            artworkCache: ArtworkCache(diskDirectoryURL: tempRoot.appendingPathComponent("art", isDirectory: true))
        )
        let audioEngine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: false,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        let deviceMonitor = CoreAudioDeviceMonitor(backend: backend)
        let playerStore = PlayerStore(
            libraryStore: libraryStore,
            queueStore: QueueStore(),
            audioEngine: audioEngine,
            deviceMonitor: deviceMonitor,
            preferences: preferences,
            enableSystemMediaControls: false
        )
        defer {
            playerStore.shutdownAudio()
        }

        _ = try audioEngine.loadAndPlay(url: wav44)
        let countBeforeUnplug = audioEngine.reconfigureCountForTesting

        // Unplug DAWN PRO2 and deliver a single hardware event.
        backend.devices = [builtIn]
        backend.emit(.deviceListChanged)
        try await Task.sleep(for: .milliseconds(30))
        #expect(!audioEngine.isPlaying)
        #expect(audioEngine.audioNotice?.isDeviceDisconnected == true)

        // Replug DAWN PRO2 and deliver a single hardware event — must trigger exactly ONE reconfigure (no duplicate forwarding).
        backend.devices = [builtIn, dawn]
        backend.emit(.deviceListChanged)
        try await Task.sleep(for: .milliseconds(40))
        #expect(audioEngine.reconfigureCountForTesting == countBeforeUnplug + 1)

        // Stopping the monitor must NOT clear AudioEngine's watched device on the shared backend.
        deviceMonitor.stopMonitoring()
        #expect(backend.watchedDeviceIDs.contains(dawn.deviceID))
        #expect(!backend.watchDeviceCalls.isEmpty)
    }

    @Test("T8 (H3): Exclusive Mode acquires Hog Mode strictly before switching sample rate and binding output unit")
    @MainActor
    func exclusiveModeAcquiresHogBeforeSwitchingSampleRate() throws {
        let wav96 = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2)
        defer { try? FileManager.default.removeItem(at: wav96) }

        let builtIn = MockCoreAudioBackend.makeBuiltInOutput(nominalSampleRate: 48_000)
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

        backend.resetCallLogs()
        _ = try engine.loadAndPlay(url: wav96)

        let log = backend.operationLog
        let hogIndex = try #require(log.firstIndex(of: .acquireHog(dawn.deviceID)))
        let rateIndex = try #require(log.firstIndex(of: .setSampleRate(dawn.deviceID, 96_000)))
        let bindIndex = try #require(log.firstIndex(of: .bindOutputDevice(dawn.deviceID)))

        #expect(hogIndex < rateIndex)
        #expect(rateIndex < bindIndex)
        #expect(engine.diagnostics.isBitPerfect)

        // Also verify reconfigure path when switching back to a device needing both hog acquisition and rate switch.
        engine.selectOutputDevice(uid: builtIn.uid, rememberedName: builtIn.name)
        // Reset dawn back to 44.1 kHz to force a rate switch on return.
        backend.devices = [
            builtIn,
            MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 44_100)
        ]
        backend.resetCallLogs()

        engine.selectOutputDevice(uid: dawn.uid, rememberedName: dawn.name)
        let reconfigLog = backend.operationLog
        let reconfigHogIndex = try #require(reconfigLog.firstIndex(of: .acquireHog(dawn.deviceID)))
        let reconfigRateIndex = try #require(reconfigLog.firstIndex(of: .setSampleRate(dawn.deviceID, 96_000)))
        let reconfigBindIndex = try #require(reconfigLog.firstIndex(of: .bindOutputDevice(dawn.deviceID)))

        #expect(reconfigHogIndex < reconfigRateIndex)
        #expect(reconfigRateIndex < reconfigBindIndex)
    }

    // MARK: - 6. Audit Wave 2 Regression Tests (T9–T11 + H2 Async Race)

    @Test("T9 (H4): stop() and end-of-queue release Hog Mode, stop engine, and retry if releaseHogMode fails once")
    @MainActor
    func stopAndEndOfQueueReleaseHogMode() throws {
        let wav96 = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2)
        let wav96Next = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2)
        defer {
            try? FileManager.default.removeItem(at: wav96)
            try? FileManager.default.removeItem(at: wav96Next)
        }

        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 96_000)
        let backend = MockCoreAudioBackend(devices: [dawn], defaultDeviceID: dawn.deviceID)

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: true,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        // 1. If releaseHogMode fails once during stop(), heldHogDeviceID must stay tracked so a retry releases it.
        _ = try engine.loadAndPlay(url: wav96)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == backend.currentPID)
        #expect(engine.isAVAudioEngineRunningForTesting)

        backend.releaseHogFailsOnce = true
        engine.stop()
        #expect(!engine.isAVAudioEngineRunningForTesting)
        #expect(engine.heldHogDeviceIDForTesting == dawn.deviceID)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == backend.currentPID)

        // Retry via stop() / shutdown() now succeeds and clears heldHogDeviceID.
        engine.stop()
        #expect(engine.heldHogDeviceIDForTesting == nil)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == -1)
        #expect(engine.diagnostics.hogStatus == .off)

        // 2. End of queue (no next track started in onTrackFinished) stops engine and releases Hog Mode.
        _ = try engine.loadAndPlay(url: wav96)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == backend.currentPID)
        #expect(engine.isAVAudioEngineRunningForTesting)

        var finishCallbackFired = false
        engine.onTrackFinished = {
            finishCallbackFired = true
        }
        engine.finishPlaybackFromEndForTesting()

        #expect(finishCallbackFired)
        #expect(!engine.isPlaying)
        #expect(!engine.isAVAudioEngineRunningForTesting)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == -1)
        #expect(engine.diagnostics.hogStatus == .off)

        // 3. When onTrackFinished immediately starts the next track, Hog Mode and engine stay active.
        _ = try engine.loadAndPlay(url: wav96)
        engine.onTrackFinished = {
            _ = try? engine.loadAndPlay(url: wav96Next)
        }
        engine.finishPlaybackFromEndForTesting()

        #expect(engine.isPlaying)
        #expect(engine.isAVAudioEngineRunningForTesting)
        #expect(backend.hogModeOwnerPID(for: dawn.deviceID) == backend.currentPID)
    }

    @Test("T10 (H5): isAlive=false before removal stops engine/resampler/watch, resets PlayerStore loaded state, and handles zero default devices")
    @MainActor
    func disconnectWhileAliveFalseBeforeRemovalAndTrackSwitchReconnect() async throws {
        let wav44 = try makeTemporaryWAV(sampleRate: 44_100, bitDepth: 16, channels: 2, durationSeconds: 0.3)
        let wav48 = try makeTemporaryWAV(sampleRate: 48_000, bitDepth: 24, channels: 2, durationSeconds: 0.3)
        let suiteName = "com.hush.tests.pureaudit.h5.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-audit-h5-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempRoot)
            try? FileManager.default.removeItem(at: wav44)
            try? FileManager.default.removeItem(at: wav48)
        }

        let builtIn = MockCoreAudioBackend.makeBuiltInOutput()
        // 48 kHz-only DAC so playing 44.1 kHz engages MasteringResamplerStream.
        let dawn = MockCoreAudioBackend.makeDawnPro2(
            nominalSampleRate: 48_000,
            supportedRates: [48_000]
        )
        let backend = MockCoreAudioBackend(devices: [builtIn, dawn], defaultDeviceID: builtIn.deviceID)

        let preferences = HushPreferences(userDefaults: defaults)
        preferences.selectedOutputDeviceUID = dawn.uid
        preferences.selectedOutputDeviceName = dawn.name
        preferences.isPureModeEnabled = true
        preferences.isExclusiveModeEnabled = false

        let libraryStore = LibraryStore(
            bookmarkStore: BookmarkStore(userDefaults: defaults, keyPrefix: "hush.test.h5"),
            cacheStore: LibraryCacheStore(indexURL: tempRoot.appendingPathComponent("index.json")),
            artworkCache: ArtworkCache(diskDirectoryURL: tempRoot.appendingPathComponent("art", isDirectory: true))
        )
        let audioEngine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: false,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        let deviceMonitor = CoreAudioDeviceMonitor(backend: backend)
        let playerStore = PlayerStore(
            libraryStore: libraryStore,
            queueStore: QueueStore(),
            audioEngine: audioEngine,
            deviceMonitor: deviceMonitor,
            preferences: preferences,
            enableSystemMediaControls: false
        )
        defer { playerStore.shutdownAudio() }

        let track1 = Track(
            id: "h5-t1",
            url: wav44,
            title: "Track One",
            artist: "Artist",
            albumArtist: "Artist",
            albumTitle: "Album",
            albumID: "h5-album",
            trackNumber: 1,
            duration: 0.3,
            artworkKey: "art-h5"
        )
        let track2 = Track(
            id: "h5-t2",
            url: wav48,
            title: "Track Two",
            artist: "Artist",
            albumArtist: "Artist",
            albumTitle: "Album",
            albumID: "h5-album",
            trackNumber: 2,
            duration: 0.3,
            artworkKey: "art-h5"
        )
        let album = Album(
            id: "h5-album",
            title: "Album",
            artist: "Artist",
            folderURL: tempRoot,
            artworkKey: "art-h5",
            tracks: [track1, track2]
        )

        playerStore.playAlbum(album)
        #expect(audioEngine.isPlaying)
        #expect(audioEngine.isAVAudioEngineRunningForTesting)
        #expect(audioEngine.hasActiveResamplerForTesting)

        // Flip `isAlive = false` while keeping `dawn` in `backend.devices` (pre-removal USB unplug window).
        backend.setDeviceAlive(dawn.deviceID, isAlive: false)
        backend.emit(.deviceAliveChanged(deviceID: dawn.deviceID, isAlive: false))
        try await Task.sleep(for: .milliseconds(40))

        #expect(deviceMonitor.isSelectedDeviceDisconnected)
        #expect(!audioEngine.isPlaying)
        #expect(!audioEngine.isAVAudioEngineRunningForTesting)
        #expect(!audioEngine.hasActiveResamplerForTesting)
        #expect(!backend.watchedDeviceIDs.contains(dawn.deviceID))
        #expect(audioEngine.audioNotice?.isDeviceDisconnected == true)

        // Switch to Track 2 while disconnected, then reconnect and press Play — must load Track 2 (48 kHz), NOT resume Track 1 (44.1 kHz).
        playerStore.nextTrack()
        #expect(playerStore.currentTrack?.id == track2.id)
        #expect(!playerStore.isPlaying)

        backend.setDeviceAlive(dawn.deviceID, isAlive: true)
        backend.emit(.deviceAliveChanged(deviceID: dawn.deviceID, isAlive: true))
        try await Task.sleep(for: .milliseconds(40))
        #expect(!deviceMonitor.isSelectedDeviceDisconnected)

        playerStore.play()
        #expect(playerStore.isPlaying)
        #expect(audioEngine.diagnostics.sourceFormat?.sampleRate == 48_000)
        #expect(audioEngine.diagnostics.sourceFormat?.bitDepth == 24)

        // Part B: selectedDeviceUID == nil and all output devices disappear -> engine stops cleanly with notice.
        let defaultBackend = MockCoreAudioBackend(devices: [builtIn], defaultDeviceID: builtIn.deviceID)
        let defaultEngine = AudioEngine(
            backend: defaultBackend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: false,
            selectedDeviceUID: nil
        )
        defer { defaultEngine.shutdown() }

        _ = try defaultEngine.loadAndPlay(url: wav48)
        #expect(defaultEngine.isPlaying)
        #expect(defaultEngine.isAVAudioEngineRunningForTesting)

        defaultBackend.devices = []
        defaultBackend.defaultDeviceID = nil
        defaultEngine.handleHardwareEvent(.deviceListChanged)

        #expect(!defaultEngine.isPlaying)
        #expect(!defaultEngine.isAVAudioEngineRunningForTesting)
        #expect(defaultEngine.audioNotice?.isDeviceDisconnected == true)
    }

    @Test("T11 (H6): external deviceSampleRateChanged rejects 0 Hz and rebuilds graph/resampler on real external drift")
    @MainActor
    func externalSampleRateChangeUpdatesGraphAndRejectsZeroRate() throws {
        let wav96 = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2, durationSeconds: 0.3)
        defer { try? FileManager.default.removeItem(at: wav96) }

        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 96_000)
        let backend = MockCoreAudioBackend(devices: [dawn], defaultDeviceID: dawn.deviceID)
        backend.customActualSampleRates[dawn.deviceID] = 95_998.5

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: false,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        engine.internalReconfigureSuppressionWindow = 0
        _ = try engine.loadAndPlay(url: wav96)
        #expect(engine.diagnostics.status == .pure)
        #expect(engine.diagnostics.isDeviceSampleRateConfirmed)
        #expect(engine.diagnostics.deviceActualSampleRate == 95_998.5)

        // 1. Zero-rate / failed readback must NEVER set isDeviceSampleRateConfirmed = true.
        backend.nominalSampleRateFailureDeviceIDs.insert(dawn.deviceID)
        engine.handleHardwareEvent(.deviceSampleRateChanged(deviceID: dawn.deviceID, newRate: 0))

        #expect(!engine.diagnostics.isDeviceSampleRateConfirmed)
        #expect(!engine.diagnostics.isBitPerfect)
        #expect(engine.diagnostics.status != .pure)

        // 2. Real external drift to 48 kHz must rebuild graph onto MasteringResamplerStream without fighting the hardware clock.
        backend.nominalSampleRateFailureDeviceIDs.remove(dawn.deviceID)
        backend.customActualSampleRates[dawn.deviceID] = 48_000
        backend.setDeviceNominalSampleRateInPlace(dawn.deviceID, rate: 48_000)
        backend.resetCallLogs()

        engine.handleHardwareEvent(.deviceSampleRateChanged(deviceID: dawn.deviceID, newRate: 48_000))

        #expect(engine.isPlaying)
        #expect(engine.hasActiveResamplerForTesting)
        #expect(engine.diagnostics.isResampling)
        #expect(engine.diagnostics.status == .resampling)
        #expect(engine.diagnostics.resamplingToRate == 48_000)
        #expect(!engine.diagnostics.isBitPerfect)
        #expect(backend.sampleRateSetCalls.isEmpty)
    }

    @Test("H2: async setNominalSampleRate does not block MainActor and generationGuard drops superseded rate switches")
    @MainActor
    func asyncSampleRateSwitchDoesNotBlockMainActorAndCancelsSupersededGeneration() async throws {
        let wav96 = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2, durationSeconds: 0.3)
        let wav48 = try makeTemporaryWAV(sampleRate: 48_000, bitDepth: 24, channels: 2, durationSeconds: 0.3)
        defer {
            try? FileManager.default.removeItem(at: wav96)
            try? FileManager.default.removeItem(at: wav48)
        }

        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 44_100)
        let backend = MockCoreAudioBackend(devices: [dawn], defaultDeviceID: dawn.deviceID)
        backend.sampleRateSetDelay = .milliseconds(80)

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: true,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        // Start Track A (96 kHz): must return immediately on @MainActor without blocking for the 80 ms switch delay.
        let startTime = ContinuousClock.now
        _ = try engine.loadAndPlay(url: wav96)
        let elapsed = ContinuousClock.now - startTime
        #expect(elapsed < .milliseconds(50))

        // Before Track A's 80 ms switch completes, switch to Track B (48 kHz) — Track A must be superseded by generationGuard.
        try await Task.sleep(for: .milliseconds(20))
        _ = try engine.loadAndPlay(url: wav48)

        // Wait for Track B's async switch to finish deterministically and confirm Track A never overwrote Track B.
        await engine.waitForRateSwitchForTesting()

        #expect(engine.isPlaying)
        #expect(engine.diagnostics.sourceFormat?.sampleRate == 48_000)
        #expect(backend.nominalSampleRate(for: dawn.deviceID) == 48_000)
        #expect(engine.diagnostics.isBitPerfect)
    }

    // MARK: - 7. Audit Wave 3 Regression Tests (T12 + M3, M4, M5, M1)

    @Test("T12 (M2): FLACMetadataParser skips leading ID3v2 tags, PureFileInspector ignores spoofed .flac extension, and unknown ALAC flags return 0")
    func pureFileInspectorHandlesID3PrefixedFLACAndUnknownALACFlags() throws {
        // 1. Synthetic FLAC prefixed with an ID3v2.3 header (and verify ID3v2.4 with footer too).
        let flacPayload = makeSyntheticFLACHeader(sampleRate: 96_000, channels: 2, bitDepth: 24, totalSamples: 48_000, title: "ID3 Prefixed")
        let id3v23Prefixed = makeID3v2Header(versionMajor: 3, flags: 0x00, bodySize: 24) + flacPayload
        let flacURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-id3-prefixed-\(UUID().uuidString).flac")
        try id3v23Prefixed.write(to: flacURL)
        defer { try? FileManager.default.removeItem(at: flacURL) }

        let parsedFromURL = try #require(FLACMetadataParser.parse(url: flacURL))
        #expect(parsedFromURL.sampleRate == 96_000)
        #expect(parsedFromURL.channels == 2)
        #expect(parsedFromURL.bitDepth == 24)
        #expect(parsedFromURL.title == "ID3 Prefixed")

        let id3v24WithFooter = makeID3v2Header(versionMajor: 4, flags: 0x10, bodySize: 16, includeFooter: true) + flacPayload
        let parsedWithFooter = try #require(FLACMetadataParser.parse(data: id3v24WithFooter))
        #expect(parsedWithFooter.bitDepth == 24)
        #expect(parsedWithFooter.sampleRate == 96_000)

        // 2. Spoofed `.flac` file that is actually 32-bit IEEE float WAV/PCM must NOT report FLAC or isFloatingPoint == false.
        let spoofedURL = try makeTemporaryFloat32WAV(sampleRate: 96_000, channels: 2, fileExtension: "flac")
        defer { try? FileManager.default.removeItem(at: spoofedURL) }

        let spoofedFile = try AVAudioFile(forReading: spoofedURL)
        let inspectedSpoofed = PureFileInspector.inspect(url: spoofedURL, audioFile: spoofedFile)
        #expect(inspectedSpoofed.codec != "FLAC")
        #expect(inspectedSpoofed.isFloatingPoint)
        #expect(inspectedSpoofed.bitDepth == 32)
        let spoofedDiag = makeBaselineBitPerfectDiagnostics(sourceFormat: inspectedSpoofed)
        #expect(!spoofedDiag.isBitPerfect)

        // 3. Unknown ALAC mFormatFlags must return 0 (never guess 16-bit) and deny Bit-Perfect.
        let unknownALACASBD = AudioStreamBasicDescription(
            mSampleRate: 96_000,
            mFormatID: kAudioFormatAppleLossless,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 4096,
            mBytesPerFrame: 0,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 0,
            mReserved: 0
        )
        let unknownDepth = PureFileInspector.alacBitDepth(settings: [:], asbd: unknownALACASBD)
        #expect(unknownDepth == 0)

        let alacDiag = makeBaselineBitPerfectDiagnostics(
            sourceFormat: SourceAudioFormat(
                codec: "ALAC",
                sampleRate: 96_000,
                bitDepth: unknownDepth,
                channels: 2,
                isFloatingPoint: false
            )
        )
        #expect(!alacDiag.isBitPerfect)

        var alac24ASBD = unknownALACASBD
        alac24ASBD.mFormatFlags = kAppleLosslessFormatFlag_24BitSourceData
        #expect(PureFileInspector.alacBitDepth(settings: [:], asbd: alac24ASBD) == 24)
    }

    @Test("M3: resume() and seek(to:) cancel resampler, clear hasScheduledSegment, and emit notice on engine start failure")
    @MainActor
    func resumeAndSeekCleanUpOnEngineStartFailure() throws {
        let wav44 = try makeTemporaryWAV(sampleRate: 44_100, bitDepth: 16, channels: 2, durationSeconds: 0.3)
        defer { try? FileManager.default.removeItem(at: wav44) }

        let builtIn = MockCoreAudioBackend.makeBuiltInOutput(nominalSampleRate: 48_000, supportedRates: [48_000])
        let backend = MockCoreAudioBackend(devices: [builtIn], defaultDeviceID: builtIn.deviceID)

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: false,
            selectedDeviceUID: builtIn.uid,
            rememberedDeviceName: builtIn.name
        )
        defer { engine.shutdown() }

        _ = try engine.loadAndPlay(url: wav44)
        #expect(engine.isPlaying)
        #expect(engine.hasActiveResamplerForTesting)

        // 1. Failing startEngineIfNeeded() during seek(to:) while playing must reset scheduled state and surface notice.
        engine.startEngineOverrideForTesting = {
            throw AudioEngineError.engineStartFailed("Simulated seek start failure")
        }
        engine.seek(to: 0.1)

        #expect(!engine.isPlaying)
        #expect(!engine.hasScheduledSegmentForTesting)
        #expect(engine.audioNotice?.message.contains("Simulated seek start failure") == true)

        // 2. Failing startEngineIfNeeded() during resume() must also clean up and surface notice.
        engine.clearNotice()
        engine.startEngineOverrideForTesting = {
            throw AudioEngineError.engineStartFailed("Simulated resume start failure")
        }
        engine.resume()

        #expect(!engine.isPlaying)
        #expect(!engine.hasScheduledSegmentForTesting)
        #expect(engine.audioNotice?.message.contains("Simulated resume start failure") == true)
    }

    @Test("M4: AudioOutputNotice compares semantically so repeated identical disconnect events do not re-fire onAudioNotice")
    @MainActor
    func audioOutputNoticeSemanticDeduplication() throws {
        let n1 = AudioOutputNotice(message: "«DAC» disconnected — playback paused", severity: .warning, isDeviceDisconnected: true)
        let n2 = AudioOutputNotice(message: "«DAC» disconnected — playback paused", severity: .warning, isDeviceDisconnected: true)
        #expect(n1.id != n2.id)
        #expect(n1 == n2)

        let wav44 = try makeTemporaryWAV(sampleRate: 44_100, bitDepth: 16, channels: 2)
        defer { try? FileManager.default.removeItem(at: wav44) }

        let builtIn = MockCoreAudioBackend.makeBuiltInOutput()
        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 44_100)
        let backend = MockCoreAudioBackend(devices: [builtIn, dawn], defaultDeviceID: builtIn.deviceID)

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: false,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        _ = try engine.loadAndPlay(url: wav44)

        var noticeCallbackCount = 0
        engine.onAudioNotice = { notice in
            if notice != nil {
                noticeCallbackCount += 1
            }
        }

        // Unplug DAC and fire 3 consecutive topology change events.
        backend.devices = [builtIn]
        engine.handleHardwareEvent(.deviceListChanged)
        engine.handleHardwareEvent(.deviceListChanged)
        engine.handleHardwareEvent(.deviceListChanged)

        #expect(noticeCallbackCount == 1)
    }

    @Test("M5 + M1: async prepareGaplessNextTrack enables seamless promotion without reset and external Hog release updates status")
    @MainActor
    func asyncPrepareGaplessSeamlessPromotionAndExternalHogRelease() async throws {
        let wavTrack1 = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2, durationSeconds: 0.2)
        let wavTrack2 = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2, durationSeconds: 0.2)
        defer {
            try? FileManager.default.removeItem(at: wavTrack1)
            try? FileManager.default.removeItem(at: wavTrack2)
        }

        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 96_000)
        let backend = MockCoreAudioBackend(devices: [dawn], defaultDeviceID: dawn.deviceID)

        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: true,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        _ = try engine.loadAndPlay(url: wavTrack1)
        #expect(engine.diagnostics.isBitPerfect)

        // M5: prepareGaplessNextTrack runs disk I/O off @MainActor and pre-schedules Track 2 (M1).
        engine.prepareGaplessNextTrack(url: wavTrack2)
        await engine.waitForPreparedNextTrackForTesting()

        #expect(engine.preparedNextURLForTesting == wavTrack2)
        #expect(engine.hasPreScheduledNextTrackForTesting)

        backend.resetCallLogs()
        engine.onTrackFinished = {
            _ = try? engine.loadAndPlay(url: wavTrack2)
        }
        engine.finishPlaybackFromEndForTesting()

        #expect(engine.gaplessSeamlessTransitionCountForTesting == 1)
        #expect(engine.isPlaying)
        #expect(engine.isAVAudioEngineRunningForTesting)
        #expect(engine.gaplessPlayerSampleTimeOriginForTesting > 0)
        #expect(engine.diagnostics.isBitPerfect)
        #expect(backend.sampleRateSetCalls.isEmpty)

        // M5: External Hog release while playing attempts re-acquire cleanly.
        let otherPID: pid_t = 88_888
        backend.hogOwners = [dawn.deviceID: otherPID]
        engine.handleHardwareEvent(.deviceHogModeChanged(deviceID: dawn.deviceID, ownerPID: otherPID))
        #expect(engine.diagnostics.hogStatus == .busy(ownerPID: otherPID))
        #expect(!engine.diagnostics.isBitPerfect)

        backend.hogOwners.removeValue(forKey: dawn.deviceID)
        engine.handleHardwareEvent(.deviceHogModeChanged(deviceID: dawn.deviceID, ownerPID: -1))
        #expect(engine.diagnostics.hogStatus == .acquired(pid: backend.currentPID))
        #expect(engine.diagnostics.isBitPerfect)

        // When paused and Hog is externally released, status becomes .off with an explicit statusNote.
        engine.pause()
        backend.hogOwners.removeValue(forKey: dawn.deviceID)
        engine.handleHardwareEvent(.deviceHogModeChanged(deviceID: dawn.deviceID, ownerPID: -1))
        #expect(engine.diagnostics.hogStatus == .off)
        #expect(engine.diagnostics.statusNote?.contains("Exclusive Mode released externally") == true)
    }

    @Test("Gapless tail is restored after seek, replaced when the next URL changes, and skipped on manual replace or rate change")
    @MainActor
    func gaplessTailStaysFreshAcrossSeekQueueReplaceAndRateChange() async throws {
        let wavTrack1 = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2, durationSeconds: 1.0)
        let wavTrack2 = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2, durationSeconds: 1.0)
        let wavTrack3 = try makeTemporaryWAV(sampleRate: 96_000, bitDepth: 24, channels: 2, durationSeconds: 1.0)
        let wav48 = try makeTemporaryWAV(sampleRate: 48_000, bitDepth: 24, channels: 2, durationSeconds: 1.0)
        defer {
            try? FileManager.default.removeItem(at: wavTrack1)
            try? FileManager.default.removeItem(at: wavTrack2)
            try? FileManager.default.removeItem(at: wavTrack3)
            try? FileManager.default.removeItem(at: wav48)
        }

        let dawn = MockCoreAudioBackend.makeDawnPro2(nominalSampleRate: 96_000)
        let backend = MockCoreAudioBackend(devices: [dawn], defaultDeviceID: dawn.deviceID)
        let engine = AudioEngine(
            backend: backend,
            isPureModeEnabled: true,
            isExclusiveModeEnabled: true,
            selectedDeviceUID: dawn.uid,
            rememberedDeviceName: dawn.name
        )
        defer { engine.shutdown() }

        _ = try engine.loadAndPlay(url: wavTrack1)
        engine.prepareGaplessNextTrack(url: wavTrack2)
        await engine.waitForPreparedNextTrackForTesting()
        #expect(engine.preScheduledNextURLForTesting == wavTrack2)

        engine.seek(to: 0.2)
        #expect(engine.isPlaying)
        #expect(engine.hasPreScheduledNextTrackForTesting)
        #expect(engine.preScheduledNextURLForTesting == wavTrack2)

        engine.prepareGaplessNextTrack(url: wavTrack3)
        await engine.waitForPreparedNextTrackForTesting()
        #expect(engine.preparedNextURLForTesting == wavTrack3)
        #expect(engine.preScheduledNextURLForTesting == wavTrack3)

        engine.onTrackFinished = {
            _ = try? engine.loadAndPlay(url: wavTrack3, intent: .replace)
        }
        engine.finishPlaybackFromEndForTesting()
        #expect(engine.gaplessSeamlessTransitionCountForTesting == 0)
        #expect(engine.isPlaying)
        #expect(engine.currentFileURL == wavTrack3)

        engine.prepareGaplessNextTrack(url: wav48)
        await engine.waitForPreparedNextTrackForTesting()
        #expect(engine.preparedNextURLForTesting == nil)
        #expect(!engine.hasPreScheduledNextTrackForTesting)

        engine.onTrackFinished = {
            _ = try? engine.loadAndPlay(url: wav48, intent: .naturalContinuation)
        }
        engine.finishPlaybackFromEndForTesting()
        await engine.waitForRateSwitchForTesting()
        #expect(engine.gaplessSeamlessTransitionCountForTesting == 0)
        #expect(engine.currentFileURL == wav48)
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

    /// Generates a valid 32-bit IEEE Float WAV file with an arbitrary extension (e.g. `.flac`)
    /// to test that `PureFileInspector` trusts stream headers over filename extensions.
    private func makeTemporaryFloat32WAV(
        sampleRate: UInt32,
        channels: UInt16,
        fileExtension: String,
        durationSeconds: Double = 0.05
    ) throws -> URL {
        let bitDepth: UInt16 = 32
        let bytesPerSample: UInt32 = 4
        let blockAlign = UInt16(UInt32(channels) * bytesPerSample)
        let byteRate = sampleRate * UInt32(blockAlign)
        let frameCount = max(UInt32((Double(sampleRate) * durationSeconds).rounded()), 1)
        let dataSize = frameCount * UInt32(blockAlign)
        let chunkSize = 36 + dataSize

        var data = Data()
        data.append(contentsOf: "RIFF".utf8)
        data.appendLittleEndian(chunkSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        data.appendLittleEndian(UInt32(16))
        data.appendLittleEndian(UInt16(3)) // IEEE_FLOAT
        data.appendLittleEndian(channels)
        data.appendLittleEndian(sampleRate)
        data.appendLittleEndian(byteRate)
        data.appendLittleEndian(blockAlign)
        data.appendLittleEndian(bitDepth)
        data.append(contentsOf: "data".utf8)
        data.appendLittleEndian(dataSize)
        data.append(Data(count: Int(dataSize)))

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-float32-\(UUID().uuidString).\(fileExtension)")
        try data.write(to: url)
        return url
    }

    private func makeID3v2Header(
        versionMajor: UInt8,
        flags: UInt8,
        bodySize: Int,
        includeFooter: Bool = false
    ) -> Data {
        var data = Data()
        data.append(contentsOf: [0x49, 0x44, 0x33]) // "ID3"
        data.append(versionMajor)
        data.append(0x00) // minor
        data.append(flags)
        // Synchsafe 28-bit integer
        data.append(UInt8((bodySize >> 21) & 0x7F))
        data.append(UInt8((bodySize >> 14) & 0x7F))
        data.append(UInt8((bodySize >> 7) & 0x7F))
        data.append(UInt8(bodySize & 0x7F))
        data.append(Data(repeating: 0x00, count: bodySize))
        if includeFooter {
            data.append(contentsOf: [0x33, 0x44, 0x49]) // "3DI"
            data.append(Data(repeating: 0x00, count: 7))
        }
        return data
    }

    private func makeSyntheticFLACHeader(
        sampleRate: Int,
        channels: Int,
        bitDepth: Int,
        totalSamples: UInt64,
        title: String
    ) -> Data {
        var data = Data()
        data.append(contentsOf: "fLaC".utf8)

        // Block 0: STREAMINFO (34 bytes, not last)
        data.append(0x00)
        data.append(contentsOf: [0x00, 0x00, 34])
        var streamInfo = Data(repeating: 0, count: 34)
        let packed: UInt64 = (UInt64(sampleRate & 0xFFFFF) << 44)
            | (UInt64((channels - 1) & 0x07) << 41)
            | (UInt64((bitDepth - 1) & 0x1F) << 36)
            | (totalSamples & 0x0F_FFFF_FFFF)
        for i in 0 ..< 8 {
            streamInfo[10 + i] = UInt8((packed >> UInt64((7 - i) * 8)) & 0xFF)
        }
        data.append(streamInfo)

        // Block 4: VORBIS_COMMENT (isLast = true)
        var vorbis = Data()
        let vendor = Data("HushTest".utf8)
        vorbis.appendLittleEndian(UInt32(vendor.count))
        vorbis.append(vendor)
        let comment = Data("TITLE=\(title)".utf8)
        vorbis.appendLittleEndian(UInt32(1))
        vorbis.appendLittleEndian(UInt32(comment.count))
        vorbis.append(comment)

        data.append(0x80 | 4)
        let len = vorbis.count
        data.append(UInt8((len >> 16) & 0xFF))
        data.append(UInt8((len >> 8) & 0xFF))
        data.append(UInt8(len & 0xFF))
        data.append(vorbis)
        return data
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
