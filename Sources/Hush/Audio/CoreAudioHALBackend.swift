import AudioToolbox
import CoreAudio
import Darwin
import Foundation
import os

/// Production CoreAudio HAL backend implementing `CoreAudioBackendProtocol`.
/// Uses only `CoreAudio`, `Foundation`, and `Darwin` (`getpid()`) — no Carbon dependency.
public final class CoreAudioHALBackend: CoreAudioBackendProtocol, @unchecked Sendable {
    public static let shared = CoreAudioHALBackend()

    private let listenerQueue = DispatchQueue(label: "com.hush.audio.hal", qos: .utility)
    private let stateLock = NSLock()

    private var listeners: [UUID: @Sendable (CoreAudioHardwareEvent) -> Void] = [:]
    private var systemListenerRegistrations: [ListenerRegistration] = []
    private var legacyWatchedDeviceID: AudioDeviceID?
    private var watchedDevicesByToken: [UUID: AudioDeviceID] = [:]
    private var deviceListenerRegistrationsByDevice: [AudioDeviceID: [ListenerRegistration]] = [:]

    private init() {}

    deinit {
        let registrations: [ListenerRegistration] = stateLock.withLock {
            let deviceRegs = deviceListenerRegistrationsByDevice.values.flatMap { $0 }
            let all = systemListenerRegistrations + deviceRegs
            systemListenerRegistrations.removeAll()
            deviceListenerRegistrationsByDevice.removeAll()
            legacyWatchedDeviceID = nil
            watchedDevicesByToken.removeAll()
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

    public var requiresAsyncSampleRateSwitch: Bool { true }

    public func setNominalSampleRateAsync(
        _ rate: Double,
        for deviceID: AudioDeviceID,
        timeout: TimeInterval
    ) async throws -> Double {
        guard let initialRate = nominalSampleRate(for: deviceID) else {
            throw CoreAudioBackendError.deviceNotFound("\(deviceID)")
        }

        if abs(initialRate - rate) < 1.0 {
            return initialRate
        }

        let confirmQueue = DispatchQueue(label: "com.hush.audio.hal.rateConfirm", qos: .utility)
        let box = AsyncSampleRateSwitchBox(
            backend: self,
            deviceID: deviceID,
            targetRate: rate,
            initialRate: initialRate,
            queue: confirmQueue
        )

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                box.start(timeout: max(timeout, 0.05), continuation: continuation)
            }
        } onCancel: {
            box.cancel()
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

    @discardableResult
    public func releaseHogMode(for deviceID: AudioDeviceID) -> Bool {
        let currentPID = getpid()
        guard let owner = hogModeOwnerPID(for: deviceID) else {
            return true
        }
        guard owner == currentPID else {
            return true
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var releasePID: pid_t = -1
        let size = UInt32(MemoryLayout<pid_t>.size)
        let status = AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &releasePID)
        guard status == noErr else {
            return false
        }
        return hogModeOwnerPID(for: deviceID) != currentPID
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
            watchedDevicesByToken.removeValue(forKey: token)
            if listeners.isEmpty {
                let deviceRegs = deviceListenerRegistrationsByDevice.values.flatMap { $0 }
                let removed = systemListenerRegistrations + deviceRegs
                systemListenerRegistrations.removeAll()
                deviceListenerRegistrationsByDevice.removeAll()
                legacyWatchedDeviceID = nil
                watchedDevicesByToken.removeAll()
                return removed
            }
            return []
        }

        if !registrationsToRemove.isEmpty {
            for registration in registrationsToRemove {
                registration.unregister()
            }
        } else {
            reconcileWatchedDevices()
        }
    }

    public func watchDevice(_ deviceID: AudioDeviceID?) {
        let normalizedID: AudioDeviceID? = (deviceID == AudioDeviceID(kAudioObjectUnknown)) ? nil : deviceID
        stateLock.withLock {
            legacyWatchedDeviceID = normalizedID
        }
        reconcileWatchedDevices()
    }

    public func watchDevice(_ deviceID: AudioDeviceID?, for token: UUID) {
        let normalizedID: AudioDeviceID? = (deviceID == AudioDeviceID(kAudioObjectUnknown)) ? nil : deviceID
        stateLock.withLock {
            if let normalizedID {
                watchedDevicesByToken[token] = normalizedID
            } else {
                watchedDevicesByToken.removeValue(forKey: token)
            }
        }
        reconcileWatchedDevices()
    }

    public func bindOutputUnit(_ audioUnit: AudioUnit?, to deviceID: AudioDeviceID) -> Bool {
        guard let audioUnit, deviceID != AudioDeviceID(kAudioObjectUnknown) else {
            return false
        }
        var targetID = deviceID
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let setStatus = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &targetID,
            size
        )
        guard setStatus == noErr else {
            return false
        }

        var readbackID = AudioDeviceID(kAudioObjectUnknown)
        var readbackSize = size
        let getStatus = AudioUnitGetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &readbackID,
            &readbackSize
        )
        return getStatus == noErr && readbackID == deviceID
    }

    private func desiredWatchedDevicesLocked() -> Set<AudioDeviceID> {
        var desired = Set(watchedDevicesByToken.values)
        if let legacyWatchedDeviceID {
            desired.insert(legacyWatchedDeviceID)
        }
        return desired
    }

    private func reconcileWatchedDevices() {
        let (removedRegistrations, devicesToAdd): ([ListenerRegistration], [AudioDeviceID]) = stateLock.withLock {
            let desired = desiredWatchedDevicesLocked()
            var removed: [ListenerRegistration] = []

            for existingID in Array(deviceListenerRegistrationsByDevice.keys) where !desired.contains(existingID) {
                if let regs = deviceListenerRegistrationsByDevice.removeValue(forKey: existingID) {
                    removed.append(contentsOf: regs)
                }
            }

            let toAdd = desired.filter { deviceListenerRegistrationsByDevice[$0] == nil }
            return (removed, Array(toAdd))
        }

        for registration in removedRegistrations {
            registration.unregister()
        }

        guard !devicesToAdd.isEmpty else { return }

        var newlyCreated: [AudioDeviceID: [ListenerRegistration]] = [:]
        for deviceID in devicesToAdd {
            newlyCreated[deviceID] = createDeviceListeners(for: deviceID)
        }

        let discarded: [ListenerRegistration] = stateLock.withLock {
            let desired = desiredWatchedDevicesLocked()
            var toDiscard: [ListenerRegistration] = []
            for (deviceID, regs) in newlyCreated {
                if desired.contains(deviceID), deviceListenerRegistrationsByDevice[deviceID] == nil {
                    deviceListenerRegistrationsByDevice[deviceID] = regs
                } else {
                    toDiscard.append(contentsOf: regs)
                }
            }
            return toDiscard
        }

        for registration in discarded {
            registration.unregister()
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

/// Non-blocking, cancellation-safe state machine for awaiting CoreAudio sample-rate confirmation
/// on a utility dispatch queue without blocking `@MainActor` or Swift's cooperative thread pool.
private final class AsyncSampleRateSwitchBox: @unchecked Sendable {
    private struct CleanupPayload: @unchecked Sendable {
        let continuation: CheckedContinuation<Double, Error>?
        let registration: ListenerRegistration?
        let timer: DispatchSourceTimer?
    }

    private struct State: @unchecked Sendable {
        var continuation: CheckedContinuation<Double, Error>?
        var isFinished: Bool = false
        var isCancelledBeforeStart: Bool = false
        var registration: ListenerRegistration?
        var timer: DispatchSourceTimer?
    }

    private let backend: CoreAudioHALBackend
    private let deviceID: AudioDeviceID
    private let targetRate: Double
    private let initialRate: Double
    private let queue: DispatchQueue
    private let lock = OSAllocatedUnfairLock<State>(initialState: State())

    init(
        backend: CoreAudioHALBackend,
        deviceID: AudioDeviceID,
        targetRate: Double,
        initialRate: Double,
        queue: DispatchQueue
    ) {
        self.backend = backend
        self.deviceID = deviceID
        self.targetRate = targetRate
        self.initialRate = initialRate
        self.queue = queue
    }

    func start(timeout: TimeInterval, continuation: CheckedContinuation<Double, Error>) {
        let alreadyCancelled: Bool = lock.withLock { state in
            if state.isCancelledBeforeStart {
                state.isFinished = true
                return true
            }
            state.continuation = continuation
            return false
        }

        if alreadyCancelled {
            continuation.resume(throwing: CancellationError())
            return
        }

        let deadline = DispatchTime.now() + timeout
        queue.async { [weak self] in
            self?.beginHardwareSwitch(deadline: deadline)
        }
    }

    func cancel() {
        let cleanup: CleanupPayload? = lock.withLock { state in
            if state.isFinished {
                return nil
            }
            guard let cont = state.continuation else {
                state.isCancelledBeforeStart = true
                return nil
            }
            state.isFinished = true
            state.continuation = nil
            let reg = state.registration
            state.registration = nil
            let timer = state.timer
            state.timer = nil
            return CleanupPayload(continuation: cont, registration: reg, timer: timer)
        }

        guard let cleanup else { return }
        teardown(registration: cleanup.registration, timer: cleanup.timer)
        cleanup.continuation?.resume(throwing: CancellationError())
    }

    private func beginHardwareSwitch(deadline: DispatchTime) {
        if lock.withLock({ $0.isFinished }) {
            return
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let listenerBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            if let current = self.backend.nominalSampleRate(for: self.deviceID),
               abs(current - self.targetRate) < 1.0 {
                self.complete(with: .success(current))
            }
        }

        let addStatus = AudioObjectAddPropertyListenerBlock(deviceID, &address, queue, listenerBlock)
        if addStatus == noErr {
            let reg = ListenerRegistration(
                objectID: deviceID,
                address: address,
                queue: queue,
                block: listenerBlock
            )
            let shouldRemoveImmediately: Bool = lock.withLock { state in
                if state.isFinished {
                    return true
                }
                state.registration = reg
                return false
            }
            if shouldRemoveImmediately {
                reg.unregister()
                return
            }
        }

        var requestedRate = Float64(targetRate)
        let size = UInt32(MemoryLayout<Float64>.size)
        let setStatus = AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &requestedRate)
        guard setStatus == noErr else {
            let actual = backend.nominalSampleRate(for: deviceID) ?? initialRate
            complete(with: .failure(CoreAudioBackendError.sampleRateChangeFailed(target: targetRate, actual: actual, status: setStatus)))
            return
        }

        if let readback = backend.nominalSampleRate(for: deviceID), abs(readback - targetRate) < 1.0 {
            complete(with: .success(readback))
            return
        }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(25), repeating: .milliseconds(25), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if let readback = self.backend.nominalSampleRate(for: self.deviceID),
               abs(readback - self.targetRate) < 1.0 {
                self.complete(with: .success(readback))
                return
            }
            if DispatchTime.now() >= deadline {
                let latest = self.backend.nominalSampleRate(for: self.deviceID) ?? self.initialRate
                if abs(latest - self.targetRate) < 1.0 {
                    self.complete(with: .success(latest))
                } else {
                    self.complete(with: .failure(CoreAudioBackendError.sampleRateConfirmationTimedOut(target: self.targetRate, actual: latest)))
                }
            }
        }

        let shouldCancelTimerImmediately: Bool = lock.withLock { state in
            if state.isFinished {
                return true
            }
            state.timer = timer
            return false
        }

        if shouldCancelTimerImmediately {
            timer.cancel()
            return
        }
        timer.resume()
    }

    private func complete(with result: Result<Double, Error>) {
        let cleanup: CleanupPayload? = lock.withLock { state in
            guard !state.isFinished else { return nil }
            state.isFinished = true
            let cont = state.continuation
            state.continuation = nil
            let reg = state.registration
            state.registration = nil
            let timer = state.timer
            state.timer = nil
            return CleanupPayload(continuation: cont, registration: reg, timer: timer)
        }

        guard let cleanup else { return }
        teardown(registration: cleanup.registration, timer: cleanup.timer)
        cleanup.continuation?.resume(with: result)
    }

    private func teardown(registration: ListenerRegistration?, timer: DispatchSourceTimer?) {
        timer?.cancel()
        registration?.unregister()
    }
}
