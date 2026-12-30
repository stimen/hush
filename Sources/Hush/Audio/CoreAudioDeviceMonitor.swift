import CoreAudio
import Foundation
import Observation

/// Monitors available CoreAudio output devices, the active/selected output device,
/// and hardware change events on `@MainActor`.
@Observable
@MainActor
public final class CoreAudioDeviceMonitor {
    public private(set) var currentOutputDeviceName: String
    public private(set) var availableOutputDevices: [AudioOutputDevice] = []
    public private(set) var selectedDeviceUID: String? = nil
    public private(set) var rememberedSelectedDeviceName: String? = nil
    public private(set) var activeOutputDevice: AudioOutputDevice? = nil
    public private(set) var isSelectedDeviceDisconnected: Bool = false

    @ObservationIgnored
    public var onHardwareEvent: (@MainActor (CoreAudioHardwareEvent) -> Void)?

    @ObservationIgnored
    private let backend: CoreAudioBackendProtocol

    @ObservationIgnored
    private var listenerGuard: HardwareListenerGuard?

    public convenience init() {
        self.init(backend: CoreAudioHALBackend.shared)
    }

    public init(backend: CoreAudioBackendProtocol) {
        self.backend = backend
        self.currentOutputDeviceName = "System Output"
        refreshDevices()
        startMonitoring()
    }

    public func startMonitoring() {
        guard listenerGuard == nil else { return }
        let token = backend.addHardwareListener { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleHardwareEvent(event)
            }
        }
        listenerGuard = HardwareListenerGuard(backend: backend, token: token)
        backend.watchDevice(activeOutputDevice?.deviceID, for: token)
    }

    public func stopMonitoring() {
        listenerGuard?.stop()
        listenerGuard = nil
    }

    public func refreshDeviceName() {
        refreshDevices()
    }

    public func selectOutputDevice(uid: String?, rememberedName: String? = nil) {
        selectedDeviceUID = uid

        if let uid {
            if let trimmed = rememberedName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !trimmed.isEmpty {
                rememberedSelectedDeviceName = trimmed
            } else if let known = availableOutputDevices.first(where: { $0.uid == uid })
                ?? backend.device(forUID: uid) {
                rememberedSelectedDeviceName = known.name
            }
        } else {
            rememberedSelectedDeviceName = nil
        }

        refreshDevices()
    }

    public func refreshDevices() {
        let devices = backend.outputDevices()
        if availableOutputDevices != devices {
            availableOutputDevices = devices
        }

        let resolvedDevice: AudioOutputDevice?
        let disconnected: Bool
        let resolvedName: String

        if let uid = selectedDeviceUID {
            if let matched = devices.first(where: { $0.uid == uid && $0.isAlive }) {
                resolvedDevice = matched
                disconnected = false
                rememberedSelectedDeviceName = matched.name
                resolvedName = matched.name
            } else {
                resolvedDevice = nil
                disconnected = true
                resolvedName = rememberedSelectedDeviceName ?? "Disconnected Output"
            }
        } else {
            let defaultDevice = devices.first(where: { $0.isDefaultOutput && $0.isAlive })
                ?? backend.defaultOutputDevice().flatMap { $0.isAlive ? $0 : nil }
            resolvedDevice = defaultDevice
            disconnected = false
            resolvedName = defaultDevice?.name ?? "System Output"
        }

        if activeOutputDevice != resolvedDevice {
            activeOutputDevice = resolvedDevice
        }
        if isSelectedDeviceDisconnected != disconnected {
            isSelectedDeviceDisconnected = disconnected
        }
        if currentOutputDeviceName != resolvedName {
            currentOutputDeviceName = resolvedName
        }

        if let token = listenerGuard?.activeToken() {
            backend.watchDevice(resolvedDevice?.deviceID, for: token)
        }
    }

    /// Queries CoreAudio for the human-readable name of the current default output device.
    public nonisolated static func fetchDefaultOutputDeviceName() -> String {
        CoreAudioHALBackend.shared.defaultOutputDevice()?.name ?? "System Output"
    }

    private func handleHardwareEvent(_ event: CoreAudioHardwareEvent) {
        refreshDevices()
        onHardwareEvent?(event)
    }
}

/// Ensures hardware listener unregistration and watched-device cleanup when stopped or deallocated.
private final class HardwareListenerGuard: @unchecked Sendable {
    private let lock = NSLock()
    private let backend: CoreAudioBackendProtocol
    private var token: UUID?

    init(backend: CoreAudioBackendProtocol, token: UUID) {
        self.backend = backend
        self.token = token
    }

    func activeToken() -> UUID? {
        lock.withLock { token }
    }

    func stop() {
        let existingToken = lock.withLock { () -> UUID? in
            let current = token
            token = nil
            return current
        }
        guard let existingToken else { return }
        backend.watchDevice(nil, for: existingToken)
        backend.removeHardwareListener(existingToken)
    }

    deinit {
        stop()
    }
}
