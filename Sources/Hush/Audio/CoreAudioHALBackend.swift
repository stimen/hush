import CoreAudio
import Darwin
import Foundation

/// Production CoreAudio HAL backend implementing `CoreAudioBackendProtocol`.
/// Uses only `CoreAudio`, `Foundation`, and `Darwin` (`getpid()`) — no Carbon dependency.
public final class CoreAudioHALBackend: CoreAudioBackendProtocol, @unchecked Sendable {
    public static let shared = CoreAudioHALBackend()

    private let listenerQueue = DispatchQueue(label: "com.hush.audio.hal", qos: .utility)
    private let stateLock = NSLock()

    private var listeners: [UUID: @Sendable (CoreAudioHardwareEvent) -> Void] = [:]
    private var systemListenerRegistrations: [ListenerRegistration] = []
    private var watchedDeviceID: AudioDeviceID?
    private var deviceListenerRegistrations: [ListenerRegistration] = []

    private init() {}

    deinit {
        let registrations: [ListenerRegistration] = stateLock.withLock {
            let all = systemListenerRegistrations + deviceListenerRegistrations
            systemListenerRegistrations.removeAll()
            deviceListenerRegistrations.removeAll()
            watchedDeviceID = nil
            listeners.removeAll()
            return all
        }
        for registration in registrations {
            registration.unregister()
        }
    }

    // MARK: - Device Enumeration & Lookup

    public func outputDevices() -> [AudioOutputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        )
        guard sizeStatus == noErr, dataSize > 0 else { return [] }

        let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.stride
        guard deviceCount > 0 else { return [] }

        var deviceIDs = [AudioDeviceID](repeating: AudioDeviceID(kAudioObjectUnknown), count: deviceCount)
        let dataStatus = deviceIDs.withUnsafeMutableBytes { rawBuffer -> OSStatus in
            guard let baseAddress = rawBuffer.baseAddress else { return kAudioHardwareUnspecifiedError }
            return AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                &dataSize,
                baseAddress
            )
        }
        guard dataStatus == noErr else { return [] }

        let defaultID = fetchDefaultOutputDeviceID()

        var results: [AudioOutputDevice] = []
        results.reserveCapacity(deviceIDs.count)

        for deviceID in deviceIDs where deviceID != AudioDeviceID(kAudioObjectUnknown) {
            let channels = outputChannelCount(for: deviceID)
            guard channels > 0 else { continue }

            guard let device = buildOutputDevice(
                for: deviceID,
                outputChannelCount: channels,
                defaultDeviceID: defaultID
            ) else {
                continue
            }
            results.append(device)
        }

        return results
    }

    public func defaultOutputDevice() -> AudioOutputDevice? {
        guard let defaultID = fetchDefaultOutputDeviceID() else { return nil }
        let channels = outputChannelCount(for: defaultID)
        guard channels > 0 else { return nil }
        return buildOutputDevice(
            for: defaultID,
            outputChannelCount: channels,
            defaultDeviceID: defaultID
        )
    }

    public func device(forUID uid: String) -> AudioOutputDevice? {
        outputDevices().first { $0.uid == uid }
    }

    public func device(forID deviceID: AudioDeviceID) -> AudioOutputDevice? {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown) else { return nil }
        let channels = outputChannelCount(for: deviceID)
        guard channels > 0 else { return nil }
        let defaultID = fetchDefaultOutputDeviceID()
        return buildOutputDevice(
            for: deviceID,
            outputChannelCount: channels,
            defaultDeviceID: defaultID
        )
    }

    // MARK: - Sample Rates

    public func nominalSampleRate(for deviceID: AudioDeviceID) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        guard status == noErr, rate > 0 else { return nil }
        return rate
    }

    public func actualSampleRate(for deviceID: AudioDeviceID) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyActualSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        guard status == noErr, rate > 0 else { return nil }
        return rate
    }

    public func availableSampleRateRanges(for deviceID: AudioDeviceID) -> [AudioSampleRateRange] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize)
        guard sizeStatus == noErr, dataSize > 0 else { return [] }

        let count = Int(dataSize) / MemoryLayout<AudioValueRange>.stride
        guard count > 0 else { return [] }

        var rawRanges = [AudioValueRange](
            repeating: AudioValueRange(mMinimum: 0, mMaximum: 0),
            count: count
        )
        let dataStatus = rawRanges.withUnsafeMutableBytes { rawBuffer -> OSStatus in
            guard let baseAddress = rawBuffer.baseAddress else { return kAudioHardwareUnspecifiedError }
            return AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, baseAddress)
        }
        guard dataStatus == noErr else { return [] }

        return rawRanges.compactMap { range in
            guard range.mMinimum > 0, range.mMaximum > 0 else { return nil }
            return AudioSampleRateRange(minimum: range.mMinimum, maximum: range.mMaximum)
        }
    }

    public func setNominalSampleRate(
        _ rate: Double,
        for deviceID: AudioDeviceID,
        timeout: TimeInterval
    ) throws -> Double {
        guard let initialRate = nominalSampleRate(for: deviceID) else {
            throw CoreAudioBackendError.deviceNotFound("\(deviceID)")
        }

        if abs(initialRate - rate) < 1.0 {
            return initialRate
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let semaphore = DispatchSemaphore(value: 0)
        let callbackQueue = DispatchQueue(label: "com.hush.audio.hal.rateConfirm", qos: .userInitiated)
        let listenerBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            if let current = self.nominalSampleRate(for: deviceID), abs(current - rate) < 1.0 {
                semaphore.signal()
            }
        }

        let addStatus = AudioObjectAddPropertyListenerBlock(deviceID, &address, callbackQueue, listenerBlock)
        defer {
            if addStatus == noErr {
                var removeAddress = address
                AudioObjectRemovePropertyListenerBlock(deviceID, &removeAddress, callbackQueue, listenerBlock)
            }
        }

        var targetRate = Float64(rate)
        let size = UInt32(MemoryLayout<Float64>.size)
        let setStatus = AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &targetRate)
        guard setStatus == noErr else {
            let actual = nominalSampleRate(for: deviceID) ?? initialRate
            throw CoreAudioBackendError.sampleRateChangeFailed(target: rate, actual: actual, status: setStatus)
        }

        let clampedTimeout = max(timeout, 0.05)
        let deadline = Date().addingTimeInterval(clampedTimeout)
        let pollStep: TimeInterval = 0.025

        while true {
            if let readback = nominalSampleRate(for: deviceID), abs(readback - rate) < 1.0 {
                return readback
            }

            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                break
            }

            _ = semaphore.wait(timeout: .now() + min(remaining, pollStep))
        }

        let latestRate = nominalSampleRate(for: deviceID) ?? initialRate
        if abs(latestRate - rate) < 1.0 {
            return latestRate
        }
        throw CoreAudioBackendError.sampleRateConfirmationTimedOut(target: rate, actual: latestRate)
    }

    // MARK: - Exclusive / Hog Mode

    public func hogModeOwnerPID(for deviceID: AudioDeviceID) -> pid_t? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }

        var pid: pid_t = -1
        var size = UInt32(MemoryLayout<pid_t>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &pid)
        guard status == noErr else { return nil }
        return pid
    }

    public func acquireHogMode(for deviceID: AudioDeviceID) -> HogModeStatus {
        guard let device = device(forID: deviceID) else {
            return .failed(reason: "Output device not found")
        }

        guard device.transport.supportsExclusiveHogMode else {
            return .unsupported(reason: "Virtual or AirPlay device does not support Exclusive Mode")
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var isSettable: DarwinBoolean = false
        let settableStatus = AudioObjectIsPropertySettable(deviceID, &address, &isSettable)
        guard settableStatus == noErr, isSettable.boolValue else {
            return .unsupported(reason: "Device driver does not support Exclusive Mode")
        }

        let currentPID = getpid()
        if let existing = hogModeOwnerPID(for: deviceID) {
            if existing == currentPID {
                return .acquired(pid: currentPID)
            }
            if existing != -1 {
                return .busy(ownerPID: existing)
            }
        }

        var pid = currentPID
        let size = UInt32(MemoryLayout<pid_t>.size)
        let setStatus = AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &pid)
        guard setStatus == noErr else {
            return .failed(reason: "OSStatus \(setStatus)")
        }

        if let confirmedOwner = hogModeOwnerPID(for: deviceID) {
            if confirmedOwner == currentPID {
                return .acquired(pid: currentPID)
            }
            if confirmedOwner != -1 {
                return .busy(ownerPID: confirmedOwner)
            }
        }

        return .failed(reason: "Driver did not confirm Exclusive Mode ownership")
    }

    public func releaseHogMode(for deviceID: AudioDeviceID) {
        let currentPID = getpid()
        guard hogModeOwnerPID(for: deviceID) == currentPID else { return }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var releasePID: pid_t = -1
        let size = UInt32(MemoryLayout<pid_t>.size)
        AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &releasePID)
    }

    // MARK: - Hardware Listeners

    public func addHardwareListener(_ handler: @escaping @Sendable (CoreAudioHardwareEvent) -> Void) -> UUID {
        let token = UUID()
        let shouldInstallSystemListeners = stateLock.withLock { () -> Bool in
            listeners[token] = handler
            return systemListenerRegistrations.isEmpty
        }

        if shouldInstallSystemListeners {
            installSystemListeners()
        }

        return token
    }

    public func removeHardwareListener(_ token: UUID) {
        let registrationsToRemove: [ListenerRegistration] = stateLock.withLock {
            listeners.removeValue(forKey: token)
            guard listeners.isEmpty else { return [] }
            let removed = systemListenerRegistrations + deviceListenerRegistrations
            systemListenerRegistrations.removeAll()
            deviceListenerRegistrations.removeAll()
            watchedDeviceID = nil
            return removed
        }

        for registration in registrationsToRemove {
            registration.unregister()
        }
    }

    public func watchDevice(_ deviceID: AudioDeviceID?) {
        let normalizedID: AudioDeviceID? = (deviceID == AudioDeviceID(kAudioObjectUnknown)) ? nil : deviceID

        let oldRegistrations: [ListenerRegistration]? = stateLock.withLock {
            if watchedDeviceID == normalizedID {
                return nil
            }
            let old = deviceListenerRegistrations
            deviceListenerRegistrations.removeAll()
            watchedDeviceID = normalizedID
            return old
        }

        guard let oldRegistrations else { return }

        for registration in oldRegistrations {
            registration.unregister()
        }

        guard let targetDeviceID = normalizedID else { return }

        let newRegistrations = createDeviceListeners(for: targetDeviceID)
        let shouldUnregisterImmediately: Bool = stateLock.withLock {
            guard watchedDeviceID == targetDeviceID else { return true }
            deviceListenerRegistrations = newRegistrations
            return false
        }

        if shouldUnregisterImmediately {
            for registration in newRegistrations {
                registration.unregister()
            }
        }
    }

    // MARK: - Listener Internals

    private func installSystemListeners() {
        let systemObjectID = AudioObjectID(kAudioObjectSystemObject)
        let deviceListAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defaultOutputAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var created: [ListenerRegistration] = []

        if let reg = registerListener(objectID: systemObjectID, address: deviceListAddress, handler: { [weak self] in
            self?.emit(.deviceListChanged)
        }) {
            created.append(reg)
        }

        if let reg = registerListener(objectID: systemObjectID, address: defaultOutputAddress, handler: { [weak self] in
            self?.emit(.defaultOutputDeviceChanged)
        }) {
            created.append(reg)
        }

        let discarded: [ListenerRegistration] = stateLock.withLock {
            guard systemListenerRegistrations.isEmpty, !listeners.isEmpty else {
                return created
            }
            systemListenerRegistrations = created
            return []
        }

        for registration in discarded {
            registration.unregister()
        }
    }

    private func createDeviceListeners(for deviceID: AudioDeviceID) -> [ListenerRegistration] {
        var registrations: [ListenerRegistration] = []

        let sampleRateAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if let reg = registerListener(objectID: deviceID, address: sampleRateAddress, handler: { [weak self] in
            guard let self else { return }
            let rate = self.nominalSampleRate(for: deviceID) ?? 0
            self.emit(.deviceSampleRateChanged(deviceID: deviceID, newRate: rate))
        }) {
            registrations.append(reg)
        }

        var hogModeAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &hogModeAddress),
           let reg = registerListener(objectID: deviceID, address: hogModeAddress, handler: { [weak self] in
               guard let self else { return }
               let owner = self.hogModeOwnerPID(for: deviceID) ?? -1
               self.emit(.deviceHogModeChanged(deviceID: deviceID, ownerPID: owner))
           }) {
            registrations.append(reg)
        }

        let aliveAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if let reg = registerListener(objectID: deviceID, address: aliveAddress, handler: { [weak self] in
            guard let self else { return }
            let alive = self.isDeviceAlive(for: deviceID)
            self.emit(.deviceAliveChanged(deviceID: deviceID, isAlive: alive))
        }) {
            registrations.append(reg)
        }

        return registrations
    }

    private func registerListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        handler: @escaping @Sendable () -> Void
    ) -> ListenerRegistration? {
        var mutableAddress = address
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            handler()
        }
        let status = AudioObjectAddPropertyListenerBlock(objectID, &mutableAddress, listenerQueue, block)
        guard status == noErr else { return nil }
        return ListenerRegistration(
            objectID: objectID,
            address: address,
            queue: listenerQueue,
            block: block
        )
    }

    private func emit(_ event: CoreAudioHardwareEvent) {
        let handlers = stateLock.withLock { Array(listeners.values) }
        for handler in handlers {
            handler(event)
        }
    }

    // MARK: - CoreAudio Property Readers

    private func buildOutputDevice(
        for deviceID: AudioDeviceID,
        outputChannelCount: Int,
        defaultDeviceID: AudioDeviceID?
    ) -> AudioOutputDevice? {
        guard let uid = fetchStringProperty(
            objectID: deviceID,
            selector: kAudioDevicePropertyDeviceUID
        ), !uid.isEmpty else {
            return nil
        }

        let name = fetchStringProperty(
            objectID: deviceID,
            selector: kAudioObjectPropertyName
        ) ?? "Output Device"

        let transport = fetchTransport(for: deviceID)
        let nominal = nominalSampleRate(for: deviceID) ?? 0
        let actual = actualSampleRate(for: deviceID)
        let ranges = availableSampleRateRanges(for: deviceID)
        let isAlive = isDeviceAlive(for: deviceID)

        return AudioOutputDevice(
            deviceID: deviceID,
            uid: uid,
            name: name,
            outputChannelCount: outputChannelCount,
            transport: transport,
            nominalSampleRate: nominal,
            actualSampleRate: actual,
            supportedSampleRateRanges: ranges,
            isDefaultOutput: defaultDeviceID == deviceID,
            isAlive: isAlive
        )
    }

    private func fetchDefaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != AudioObjectID(kAudioObjectUnknown) else {
            return nil
        }
        return deviceID
    }

    private func outputChannelCount(for deviceID: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize)
        guard sizeStatus == noErr, dataSize >= MemoryLayout<AudioBufferList>.size else {
            return 0
        }

        let rawPointer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPointer.deallocate() }

        let dataStatus = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, rawPointer)
        guard dataStatus == noErr else { return 0 }

        let bufferListPtr = rawPointer.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(bufferListPtr)
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private func fetchTransport(for deviceID: AudioDeviceID) -> AudioDeviceTransport {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transportType: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transportType)
        guard status == noErr else { return .other }

        switch transportType {
        case kAudioDeviceTransportTypeUSB:
            return .usb
        case kAudioDeviceTransportTypeBuiltIn:
            return .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return .bluetooth
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return .hdmiOrDisplayPort
        case kAudioDeviceTransportTypeAirPlay:
            return .airPlay
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate:
            return .virtualOrAggregate
        default:
            return .other
        }
    }

    private func isDeviceAlive(for deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var isAlive: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &isAlive)
        guard status == noErr else { return false }
        return isAlive != 0
    }

    private func fetchStringProperty(objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfStringRef: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &cfStringRef)
        guard status == noErr, let unmanaged = cfStringRef else { return nil }
        let value = (unmanaged.takeRetainedValue() as String)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

// MARK: - Listener Registration Helper

private struct ListenerRegistration: @unchecked Sendable {
    let objectID: AudioObjectID
    let address: AudioObjectPropertyAddress
    let queue: DispatchQueue
    let block: AudioObjectPropertyListenerBlock

    func unregister() {
        var mutableAddress = address
        AudioObjectRemovePropertyListenerBlock(objectID, &mutableAddress, queue, block)
    }
}
