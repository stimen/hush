import AudioToolbox
import CoreAudio
import Foundation
@testable import Hush

/// Thread-safe, hardware-free CoreAudio backend mock for unit testing `AudioEngine`
/// and `CoreAudioDeviceMonitor` without ever touching real macOS CoreAudio HAL or DAC hardware.
final class MockCoreAudioBackend: CoreAudioBackendProtocol, @unchecked Sendable {
    enum MockOperation: Equatable, Sendable {
        case acquireHog(AudioDeviceID)
        case releaseHog(AudioDeviceID)
        case setSampleRate(AudioDeviceID, Double)
        case bindOutputDevice(AudioDeviceID)
        case watchDevice(AudioDeviceID?, token: UUID?)
    }

    private let lock = NSLock()

    private var _devices: [AudioOutputDevice]
    private var _defaultDeviceID: AudioDeviceID?
    private var _hogOwners: [AudioDeviceID: pid_t]
    private var _hogUnsupportedDeviceIDs: Set<AudioDeviceID>
    private var _sampleRateSetError: CoreAudioBackendError?
    private var _sampleRateSetReturnsMismatchedRate: Double?
    private var _shouldFailOutputDeviceBinding: Bool = false
    private var _releaseHogFailsOnce: Bool = false
    private var _simulateAsyncSampleRateSwitch: Bool = false
    private var _sampleRateSetDelay: Duration?
    private var _customActualSampleRates: [AudioDeviceID: Double] = [:]
    private var _nominalSampleRateFailureDeviceIDs: Set<AudioDeviceID> = []
    private var _sampleRateSetCalls: [(deviceID: AudioDeviceID, rate: Double)] = []
    private var _hogAcquireCalls: [AudioDeviceID] = []
    private var _hogReleaseCalls: [AudioDeviceID] = []
    private var _bindOutputDeviceCalls: [AudioDeviceID] = []
    private var _watchDeviceCalls: [AudioDeviceID?] = []
    private var _operationLog: [MockOperation] = []
    private var _watchedDeviceID: AudioDeviceID?
    private var _watchedDevicesByToken: [UUID: AudioDeviceID] = [:]
    private var _listeners: [UUID: @Sendable (CoreAudioHardwareEvent) -> Void] = [:]

    let currentPID: pid_t

    init(
        devices: [AudioOutputDevice] = [],
        defaultDeviceID: AudioDeviceID? = nil,
        hogOwners: [AudioDeviceID: pid_t] = [:],
        hogUnsupportedDeviceIDs: Set<AudioDeviceID> = [],
        currentPID: pid_t = getpid()
    ) {
        self._devices = devices
        self._defaultDeviceID = defaultDeviceID ?? devices.first(where: \.isDefaultOutput)?.deviceID ?? devices.first?.deviceID
        self._hogOwners = hogOwners
        self._hogUnsupportedDeviceIDs = hogUnsupportedDeviceIDs
        self.currentPID = currentPID
    }

    // MARK: - Configurable State

    var devices: [AudioOutputDevice] {
        get { lock.withLock { _devices } }
        set { lock.withLock { _devices = newValue } }
    }

    var defaultDeviceID: AudioDeviceID? {
        get { lock.withLock { _defaultDeviceID } }
        set { lock.withLock { _defaultDeviceID = newValue } }
    }

    var hogOwners: [AudioDeviceID: pid_t] {
        get { lock.withLock { _hogOwners } }
        set { lock.withLock { _hogOwners = newValue } }
    }

    var hogUnsupportedDeviceIDs: Set<AudioDeviceID> {
        get { lock.withLock { _hogUnsupportedDeviceIDs } }
        set { lock.withLock { _hogUnsupportedDeviceIDs = newValue } }
    }

    var sampleRateSetError: CoreAudioBackendError? {
        get { lock.withLock { _sampleRateSetError } }
        set { lock.withLock { _sampleRateSetError = newValue } }
    }

    /// When non-nil, `setNominalSampleRate` succeeds without throwing but leaves the device at this mismatched rate.
    var sampleRateSetReturnsMismatchedRate: Double? {
        get { lock.withLock { _sampleRateSetReturnsMismatchedRate } }
        set { lock.withLock { _sampleRateSetReturnsMismatchedRate = newValue } }
    }

    /// When `true`, `bindOutputUnit(_:to:)` returns `false` to simulate AUHAL binding failure.
    var shouldFailOutputDeviceBinding: Bool {
        get { lock.withLock { _shouldFailOutputDeviceBinding } }
        set { lock.withLock { _shouldFailOutputDeviceBinding = newValue } }
    }

    /// When `true`, the next `releaseHogMode(for:)` call fails (returns `false`) without clearing ownership, then resets.
    var releaseHogFailsOnce: Bool {
        get { lock.withLock { _releaseHogFailsOnce } }
        set { lock.withLock { _releaseHogFailsOnce = newValue } }
    }

    /// When `true` (or when `sampleRateSetDelay != nil`), `AudioEngine` uses the async sample-rate switch path.
    var simulateAsyncSampleRateSwitch: Bool {
        get { lock.withLock { _simulateAsyncSampleRateSwitch } }
        set { lock.withLock { _simulateAsyncSampleRateSwitch = newValue } }
    }

    /// Optional artificial delay for async `setNominalSampleRate` to test concurrency & generation cancellation.
    var sampleRateSetDelay: Duration? {
        get { lock.withLock { _sampleRateSetDelay } }
        set { lock.withLock { _sampleRateSetDelay = newValue } }
    }

    /// Optional per-device override for `actualSampleRate(for:)`.
    var customActualSampleRates: [AudioDeviceID: Double] {
        get { lock.withLock { _customActualSampleRates } }
        set { lock.withLock { _customActualSampleRates = newValue } }
    }

    /// Device IDs for which `nominalSampleRate(for:)` returns `nil` (simulating a CoreAudio read error / 0 Hz).
    var nominalSampleRateFailureDeviceIDs: Set<AudioDeviceID> {
        get { lock.withLock { _nominalSampleRateFailureDeviceIDs } }
        set { lock.withLock { _nominalSampleRateFailureDeviceIDs = newValue } }
    }

    var requiresAsyncSampleRateSwitch: Bool {
        lock.withLock { _simulateAsyncSampleRateSwitch || _sampleRateSetDelay != nil }
    }

    var sampleRateSetCalls: [(deviceID: AudioDeviceID, rate: Double)] {
        lock.withLock { _sampleRateSetCalls }
    }

    var hogAcquireCalls: [AudioDeviceID] {
        lock.withLock { _hogAcquireCalls }
    }

    var hogReleaseCalls: [AudioDeviceID] {
        lock.withLock { _hogReleaseCalls }
    }

    var bindOutputDeviceCalls: [AudioDeviceID] {
        lock.withLock { _bindOutputDeviceCalls }
    }

    var watchDeviceCalls: [AudioDeviceID?] {
        lock.withLock { _watchDeviceCalls }
    }

    var operationLog: [MockOperation] {
        lock.withLock { _operationLog }
    }

    var watchedDeviceID: AudioDeviceID? {
        lock.withLock { _watchedDeviceID }
    }

    var watchedDeviceIDs: Set<AudioDeviceID> {
        lock.withLock {
            var result = Set(_watchedDevicesByToken.values)
            if let legacy = _watchedDeviceID, _watchedDevicesByToken.isEmpty {
                result.insert(legacy)
            }
            return result
        }
    }

    // MARK: - Event Simulation & Helpers

    func emit(_ event: CoreAudioHardwareEvent) {
        let handlers = lock.withLock { Array(_listeners.values) }
        for handler in handlers {
            handler(event)
        }
    }

    /// Updates a device's `isAlive` flag in-place while keeping it in `devices`
    /// (models the real CoreAudio window where `isAlive` flips to `false` before device list removal).
    func setDeviceAlive(_ deviceID: AudioDeviceID, isAlive: Bool) {
        lock.withLock {
            guard let index = _devices.firstIndex(where: { $0.deviceID == deviceID }) else { return }
            let existing = _devices[index]
            _devices[index] = AudioOutputDevice(
                deviceID: existing.deviceID,
                uid: existing.uid,
                name: existing.name,
                outputChannelCount: existing.outputChannelCount,
                transport: existing.transport,
                nominalSampleRate: existing.nominalSampleRate,
                actualSampleRate: existing.actualSampleRate,
                supportedSampleRateRanges: existing.supportedSampleRateRanges,
                isDefaultOutput: existing.isDefaultOutput,
                isAlive: isAlive
            )
        }
    }

    /// Updates a device's nominal sample rate in-place (simulates an external app / Audio MIDI Setup changing the clock).
    func setDeviceNominalSampleRateInPlace(_ deviceID: AudioDeviceID, rate: Double) {
        lock.withLock {
            guard let index = _devices.firstIndex(where: { $0.deviceID == deviceID }) else { return }
            let existing = _devices[index]
            _devices[index] = AudioOutputDevice(
                deviceID: existing.deviceID,
                uid: existing.uid,
                name: existing.name,
                outputChannelCount: existing.outputChannelCount,
                transport: existing.transport,
                nominalSampleRate: rate,
                actualSampleRate: _customActualSampleRates[deviceID] ?? rate,
                supportedSampleRateRanges: existing.supportedSampleRateRanges,
                isDefaultOutput: existing.isDefaultOutput,
                isAlive: existing.isAlive
            )
        }
    }

    func resetCallLogs() {
        lock.withLock {
            _sampleRateSetCalls.removeAll()
            _hogAcquireCalls.removeAll()
            _hogReleaseCalls.removeAll()
            _bindOutputDeviceCalls.removeAll()
            _watchDeviceCalls.removeAll()
            _operationLog.removeAll()
        }
    }

    // MARK: - CoreAudioBackendProtocol

    func outputDevices() -> [AudioOutputDevice] {
        lock.withLock { _devices }
    }

    func defaultOutputDevice() -> AudioOutputDevice? {
        lock.withLock {
            if let defaultID = _defaultDeviceID,
               let match = _devices.first(where: { $0.deviceID == defaultID }) {
                return match
            }
            return _devices.first(where: \.isDefaultOutput) ?? _devices.first
        }
    }

    func device(forUID uid: String) -> AudioOutputDevice? {
        lock.withLock {
            _devices.first(where: { $0.uid == uid })
        }
    }

    func device(forID deviceID: AudioDeviceID) -> AudioOutputDevice? {
        lock.withLock {
            _devices.first(where: { $0.deviceID == deviceID })
        }
    }

    func nominalSampleRate(for deviceID: AudioDeviceID) -> Double? {
        lock.withLock {
            if _nominalSampleRateFailureDeviceIDs.contains(deviceID) {
                return nil
            }
            return _devices.first(where: { $0.deviceID == deviceID })?.nominalSampleRate
        }
    }

    func actualSampleRate(for deviceID: AudioDeviceID) -> Double? {
        lock.withLock {
            guard let device = _devices.first(where: { $0.deviceID == deviceID }) else { return nil }
            if let custom = _customActualSampleRates[deviceID] {
                return custom
            }
            return device.actualSampleRate ?? device.nominalSampleRate
        }
    }

    func availableSampleRateRanges(for deviceID: AudioDeviceID) -> [AudioSampleRateRange] {
        lock.withLock {
            _devices.first(where: { $0.deviceID == deviceID })?.supportedSampleRateRanges ?? []
        }
    }

    func setNominalSampleRate(_ rate: Double, for deviceID: AudioDeviceID, timeout: TimeInterval) throws -> Double {
        try lock.withLock {
            _sampleRateSetCalls.append((deviceID: deviceID, rate: rate))
            _operationLog.append(.setSampleRate(deviceID, rate))

            guard let index = _devices.firstIndex(where: { $0.deviceID == deviceID }) else {
                throw CoreAudioBackendError.deviceNotFound("\(deviceID)")
            }

            if let error = _sampleRateSetError {
                throw error
            }

            let appliedRate = _sampleRateSetReturnsMismatchedRate ?? rate
            let existing = _devices[index]
            let updated = AudioOutputDevice(
                deviceID: existing.deviceID,
                uid: existing.uid,
                name: existing.name,
                outputChannelCount: existing.outputChannelCount,
                transport: existing.transport,
                nominalSampleRate: appliedRate,
                actualSampleRate: appliedRate,
                supportedSampleRateRanges: existing.supportedSampleRateRanges,
                isDefaultOutput: existing.isDefaultOutput,
                isAlive: existing.isAlive
            )
            _devices[index] = updated
            return appliedRate
        }
    }

    func setNominalSampleRateAsync(_ rate: Double, for deviceID: AudioDeviceID, timeout: TimeInterval) async throws -> Double {
        let delay = lock.withLock { _sampleRateSetDelay }
        if let delay {
            try await Task.sleep(for: delay)
        }
        try Task.checkCancellation()
        return try setNominalSampleRate(rate, for: deviceID, timeout: timeout)
    }

    func hogModeOwnerPID(for deviceID: AudioDeviceID) -> pid_t? {
        lock.withLock {
            guard _devices.contains(where: { $0.deviceID == deviceID }) else { return nil }
            return _hogOwners[deviceID] ?? -1
        }
    }

    func acquireHogMode(for deviceID: AudioDeviceID) -> HogModeStatus {
        lock.withLock {
            _hogAcquireCalls.append(deviceID)
            _operationLog.append(.acquireHog(deviceID))

            guard let device = _devices.first(where: { $0.deviceID == deviceID }) else {
                return .failed(reason: "Device not found")
            }

            if _hogUnsupportedDeviceIDs.contains(deviceID) || !device.transport.supportsExclusiveHogMode {
                return .unsupported(reason: "\(device.name) does not support Exclusive Mode")
            }

            if let owner = _hogOwners[deviceID], owner != -1, owner != currentPID {
                // Never overwrite another process's hog ownership.
                return .busy(ownerPID: owner)
            }

            _hogOwners[deviceID] = currentPID

            // Simulate readback confirmation.
            guard _hogOwners[deviceID] == currentPID else {
                return .failed(reason: "Hog mode readback mismatch")
            }
            return .acquired(pid: currentPID)
        }
    }

    @discardableResult
    func releaseHogMode(for deviceID: AudioDeviceID) -> Bool {
        lock.withLock {
            _hogReleaseCalls.append(deviceID)
            _operationLog.append(.releaseHog(deviceID))
            if _releaseHogFailsOnce {
                _releaseHogFailsOnce = false
                return false
            }
            if _hogOwners[deviceID] == currentPID {
                _hogOwners.removeValue(forKey: deviceID)
            }
            return _hogOwners[deviceID] != currentPID
        }
    }

    func addHardwareListener(_ handler: @escaping @Sendable (CoreAudioHardwareEvent) -> Void) -> UUID {
        let token = UUID()
        lock.withLock {
            _listeners[token] = handler
        }
        return token
    }

    func watchDevice(_ deviceID: AudioDeviceID?) {
        lock.withLock {
            _watchDeviceCalls.append(deviceID)
            _operationLog.append(.watchDevice(deviceID, token: nil))
            _watchedDeviceID = deviceID
        }
    }

    func watchDevice(_ deviceID: AudioDeviceID?, for token: UUID) {
        lock.withLock {
            _watchDeviceCalls.append(deviceID)
            _operationLog.append(.watchDevice(deviceID, token: token))
            if let deviceID, deviceID != AudioDeviceID(kAudioObjectUnknown) {
                _watchedDevicesByToken[token] = deviceID
            } else {
                _watchedDevicesByToken.removeValue(forKey: token)
            }
            _watchedDeviceID = _watchedDevicesByToken[token] ?? _watchedDevicesByToken.values.first
        }
    }

    func bindOutputUnit(_ audioUnit: AudioUnit?, to deviceID: AudioDeviceID) -> Bool {
        lock.withLock {
            _bindOutputDeviceCalls.append(deviceID)
            _operationLog.append(.bindOutputDevice(deviceID))
            guard !_shouldFailOutputDeviceBinding else { return false }
            return _devices.contains(where: { $0.deviceID == deviceID && $0.isAlive })
        }
    }

    func removeHardwareListener(_ token: UUID) {
        lock.withLock {
            _ = _listeners.removeValue(forKey: token)
            _watchedDevicesByToken.removeValue(forKey: token)
            _watchedDeviceID = _watchedDevicesByToken.values.first
        }
    }
}

// MARK: - Test Device Fixtures

extension MockCoreAudioBackend {
    static func makeDawnPro2(
        deviceID: AudioDeviceID = 101,
        nominalSampleRate: Double = 44_100,
        supportedRates: [Double] = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000],
        outputChannelCount: Int = 2,
        isDefaultOutput: Bool = false
    ) -> AudioOutputDevice {
        AudioOutputDevice(
            deviceID: deviceID,
            uid: "mock-dawn-pro-2",
            name: "Moondrop Dawn Pro 2",
            outputChannelCount: outputChannelCount,
            transport: .usb,
            nominalSampleRate: nominalSampleRate,
            actualSampleRate: nominalSampleRate,
            supportedSampleRateRanges: supportedRates.map(AudioSampleRateRange.init(exact:)),
            isDefaultOutput: isDefaultOutput,
            isAlive: true
        )
    }

    static func makeBuiltInOutput(
        deviceID: AudioDeviceID = 100,
        nominalSampleRate: Double = 48_000,
        supportedRates: [Double] = [48_000, 96_000],
        outputChannelCount: Int = 2,
        isDefaultOutput: Bool = true
    ) -> AudioOutputDevice {
        AudioOutputDevice(
            deviceID: deviceID,
            uid: "mock-built-in",
            name: "MacBook Pro Speakers",
            outputChannelCount: outputChannelCount,
            transport: .builtIn,
            nominalSampleRate: nominalSampleRate,
            actualSampleRate: nominalSampleRate,
            supportedSampleRateRanges: supportedRates.map(AudioSampleRateRange.init(exact:)),
            isDefaultOutput: isDefaultOutput,
            isAlive: true
        )
    }

    static func makeVirtualDevice(
        deviceID: AudioDeviceID = 200,
        nominalSampleRate: Double = 48_000,
        supportedRates: [Double] = [44_100, 48_000, 96_000]
    ) -> AudioOutputDevice {
        AudioOutputDevice(
            deviceID: deviceID,
            uid: "mock-virtual-audio",
            name: "Virtual Audio Cable",
            outputChannelCount: 2,
            transport: .virtualOrAggregate,
            nominalSampleRate: nominalSampleRate,
            actualSampleRate: nominalSampleRate,
            supportedSampleRateRanges: supportedRates.map(AudioSampleRateRange.init(exact:)),
            isDefaultOutput: false,
            isAlive: true
        )
    }
}
