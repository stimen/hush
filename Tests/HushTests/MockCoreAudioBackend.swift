import CoreAudio
import Foundation
@testable import Hush

/// Thread-safe, hardware-free CoreAudio backend mock for unit testing `AudioEngine`
/// and `CoreAudioDeviceMonitor` without ever touching real macOS CoreAudio HAL or DAC hardware.
final class MockCoreAudioBackend: CoreAudioBackendProtocol, @unchecked Sendable {
    private let lock = NSLock()

    private var _devices: [AudioOutputDevice]
    private var _defaultDeviceID: AudioDeviceID?
    private var _hogOwners: [AudioDeviceID: pid_t]
    private var _hogUnsupportedDeviceIDs: Set<AudioDeviceID>
    private var _sampleRateSetError: CoreAudioBackendError?
    private var _sampleRateSetCalls: [(deviceID: AudioDeviceID, rate: Double)] = []
    private var _hogAcquireCalls: [AudioDeviceID] = []
    private var _hogReleaseCalls: [AudioDeviceID] = []
    private var _watchedDeviceID: AudioDeviceID?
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

    var sampleRateSetCalls: [(deviceID: AudioDeviceID, rate: Double)] {
        lock.withLock { _sampleRateSetCalls }
    }

    var hogAcquireCalls: [AudioDeviceID] {
        lock.withLock { _hogAcquireCalls }
    }

    var hogReleaseCalls: [AudioDeviceID] {
        lock.withLock { _hogReleaseCalls }
    }

    var watchedDeviceID: AudioDeviceID? {
        lock.withLock { _watchedDeviceID }
    }

    // MARK: - Event Simulation & Helpers

    func emit(_ event: CoreAudioHardwareEvent) {
        let handlers = lock.withLock { Array(_listeners.values) }
        for handler in handlers {
            handler(event)
        }
    }

    func resetCallLogs() {
        lock.withLock {
            _sampleRateSetCalls.removeAll()
            _hogAcquireCalls.removeAll()
            _hogReleaseCalls.removeAll()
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
            _devices.first(where: { $0.deviceID == deviceID })?.nominalSampleRate
        }
    }

    func actualSampleRate(for deviceID: AudioDeviceID) -> Double? {
        lock.withLock {
            guard let device = _devices.first(where: { $0.deviceID == deviceID }) else { return nil }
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

            guard let index = _devices.firstIndex(where: { $0.deviceID == deviceID }) else {
                throw CoreAudioBackendError.deviceNotFound("\(deviceID)")
            }

            if let error = _sampleRateSetError {
                throw error
            }

            let existing = _devices[index]
            let updated = AudioOutputDevice(
                deviceID: existing.deviceID,
                uid: existing.uid,
                name: existing.name,
                outputChannelCount: existing.outputChannelCount,
                transport: existing.transport,
                nominalSampleRate: rate,
                actualSampleRate: rate,
                supportedSampleRateRanges: existing.supportedSampleRateRanges,
                isDefaultOutput: existing.isDefaultOutput,
                isAlive: existing.isAlive
            )
            _devices[index] = updated
            return rate
        }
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

    func releaseHogMode(for deviceID: AudioDeviceID) {
        lock.withLock {
            _hogReleaseCalls.append(deviceID)
            if _hogOwners[deviceID] == currentPID {
                _hogOwners.removeValue(forKey: deviceID)
            }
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
            _watchedDeviceID = deviceID
        }
    }

    func removeHardwareListener(_ token: UUID) {
        lock.withLock {
            _ = _listeners.removeValue(forKey: token)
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
