import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

/// Persisted payload for Hush Equalizer state, custom presets, and per-device UID bindings.
public struct EqualizerPersistencePayload: Equatable, Codable, Sendable {
    public var defaultProfile: EQProfileState
    public var deviceProfiles: [String: EQProfileState]
    public var userPresets: [EQPreset]
    public var isDawnPro2CompatibilityMode: Bool

    public init(
        defaultProfile: EQProfileState = EQProfileState(),
        deviceProfiles: [String: EQProfileState] = [:],
        userPresets: [EQPreset] = [],
        isDawnPro2CompatibilityMode: Bool = false
    ) {
        self.defaultProfile = defaultProfile
        self.deviceProfiles = deviceProfiles
        self.userPresets = userPresets
        self.isDawnPro2CompatibilityMode = isDawnPro2CompatibilityMode
    }
}

/// Central `@Observable` store coordinating Hush's Simple/Full parametric equalizer,
/// per-device CoreAudio UID profile bindings, AutoEQ `.txt` import/export, optional RTA toggle
/// (OFF by default), and hardware DAC PEQ flashing (Moondrop Dawn Pro 2).
@Observable
@MainActor
public final class EqualizerStore {
    public private(set) var activeDeviceUID: String?
    public private(set) var activeDeviceName: String = "System Default"
    public private(set) var profile: EQProfileState
    public private(set) var userPresets: [EQPreset]
    public private(set) var selectedBandID: UUID?

    /// Optional live RTA spectrum overlay — strictly OFF by default (Hush silence principle).
    public var isRTAEnabled: Bool = false {
        didSet {
            if !isRTAEnabled {
                rtaBins = Array(repeating: -96.0, count: EqualizerRTATap.binCount)
            }
            onRTAToggled?(isRTAEnabled)
        }
    }
    public private(set) var rtaBins: [Float] = Array(repeating: -96.0, count: EqualizerRTATap.binCount)

    /// Highlights Moondrop Dawn Pro 2 hardware PEQ chip constraints in Full mode.
    public var isDawnPro2CompatibilityMode: Bool {
        didSet {
            persist()
        }
    }

    public private(set) var hardwareSlots: [HardwarePEQSlot] = []
    public private(set) var selectedHardwareSlotIndex: Int = 0
    public private(set) var isHardwareBusy: Bool = false
    public private(set) var hardwareStatusMessage: String?
    public private(set) var hardwareErrorMessage: String?
    public private(set) var isHardwareDACConnected: Bool = false

    @ObservationIgnored
    public var onSnapshotChanged: (@MainActor (EqualizerDSPSnapshot) -> Void)?

    @ObservationIgnored
    public var onRTAToggled: (@MainActor (Bool) -> Void)?

    @ObservationIgnored
    private let storageURL: URL?

    @ObservationIgnored
    private let hardwareDriver: HardwarePEQDeviceProtocol

    @ObservationIgnored
    private var defaultProfile: EQProfileState

    @ObservationIgnored
    private var deviceProfiles: [String: EQProfileState]

    @ObservationIgnored
    private var currentSampleRate: Double = 96_000

    public var allPresets: [EQPreset] {
        EQPreset.builtInPresets + userPresets
    }

    public var selectedPresetName: String {
        if let id = profile.selectedPresetID,
           let match = allPresets.first(where: { $0.id == id }) {
            return match.name
        }
        return "Custom"
    }

    public var hardwareCapabilities: HardwarePEQCapabilities {
        hardwareDriver.capabilities
    }

    public var effectivePreampDB: Double {
        profile.effectivePreampDB(sampleRate: currentSampleRate)
    }

    public var hardwareValidationIssues: [HardwarePEQValidationIssue] {
        hardwareDriver.capabilities.validate(
            bands: profile.effectiveProcessingBands,
            preampDB: effectivePreampDB
        )
    }

    public var currentSnapshot: EqualizerDSPSnapshot {
        profile.makeDSPSnapshot(sampleRate: currentSampleRate)
    }

    public init(
        storageURL: URL? = EqualizerStore.defaultStorageURL(),
        hardwareDriver: HardwarePEQDeviceProtocol = MoondropDawnPro2HardwarePEQDriver()
    ) {
        self.storageURL = storageURL
        self.hardwareDriver = hardwareDriver

        let loaded = Self.loadPayload(from: storageURL) ?? EqualizerPersistencePayload()
        self.defaultProfile = loaded.defaultProfile
        self.deviceProfiles = loaded.deviceProfiles
        self.userPresets = loaded.userPresets
        self.isDawnPro2CompatibilityMode = loaded.isDawnPro2CompatibilityMode
        self.profile = loaded.defaultProfile
        self.selectedBandID = loaded.defaultProfile.fullBands.first?.id
        self.isHardwareDACConnected = hardwareDriver.isConnected()
    }

    // MARK: - Device Binding & Sample Rate Sync

    /// Switches active EQ profile when the output device changes (per-device CoreAudio UID binding).
    public func bindToOutputDevice(uid: String?, name: String, device: AudioOutputDevice? = nil) {
        saveActiveProfileIntoBackingMap()

        activeDeviceUID = uid
        activeDeviceName = name.isEmpty ? "System Default" : name

        if let uid, let existing = deviceProfiles[uid] {
            profile = existing
        } else if let uid {
            // Seed new per-device profile cleanly from default profile without cross-mutating.
            let seeded = defaultProfile
            deviceProfiles[uid] = seeded
            profile = seeded
        } else {
            profile = defaultProfile
        }

        selectedBandID = profile.fullBands.first?.id
        refreshHardwareConnectionStatus(activeCoreAudioDevice: device)
        persist()
        emitSnapshot()
    }

    public func updateCurrentSampleRate(_ sampleRate: Double) {
        guard sampleRate > 0, abs(sampleRate - currentSampleRate) >= 1.0 else { return }
        currentSampleRate = sampleRate
        if profile.autoPreampEnabled {
            emitSnapshot()
        }
    }

    public func updateRTABins(_ bins: [Float]) {
        guard isRTAEnabled, bins.count == EqualizerRTATap.binCount else { return }
        rtaBins = bins
    }

    public func refreshHardwareConnectionStatus(activeCoreAudioDevice: AudioOutputDevice? = nil) {
        let hidConnected = hardwareDriver.isConnected()
        let matchesCoreAudio = activeCoreAudioDevice.map { hardwareDriver.matches(coreAudioDevice: $0) } ?? false
        isHardwareDACConnected = hidConnected
        if matchesCoreAudio && !isDawnPro2CompatibilityMode && profile.hardwareActivePresetName != nil {
            // Keep compatibility badge visible when Dawn Pro 2 is selected.
        }
    }

    // MARK: - Master Controls

    public func setEnabled(_ enabled: Bool) {
        guard profile.isEnabled != enabled else { return }
        profile.isEnabled = enabled
        if enabled {
            // Re-enabling software EQ explicitly supersedes hardware-only indicator.
            profile.hardwareActivePresetName = nil
        }
        commitProfileMutation()
    }

    public func toggleEnabled() {
        setEnabled(!profile.isEnabled)
    }

    public func setMode(_ mode: EqualizerMode) {
        guard profile.mode != mode else { return }
        profile.mode = mode
        if mode == .full && selectedBandID == nil {
            selectedBandID = profile.fullBands.first?.id
        }
        commitProfileMutation()
    }

    public func setAutoPreamp(_ enabled: Bool) {
        guard profile.autoPreampEnabled != enabled else { return }
        profile.autoPreampEnabled = enabled
        commitProfileMutation()
    }

    public func setManualPreamp(_ db: Double) {
        profile.autoPreampEnabled = false
        profile.manualPreampDB = EqualizerLimits.clampPreamp(db)
        profile.selectedPresetID = nil
        commitProfileMutation()
    }

    // MARK: - Simple 10-Band Mode Editing

    public func setSimpleBandGain(at index: Int, gainDB: Double) {
        guard profile.simpleBands.indices.contains(index) else { return }
        profile.simpleBands[index].gainDB = EqualizerLimits.clampGain(gainDB)
        profile.selectedPresetID = nil
        profile.hardwareActivePresetName = nil
        commitProfileMutation()
    }

    public func resetSimpleBandsFlat() {
        profile.simpleBands = EQBand.makeDefaultSimpleBands()
        profile.manualPreampDB = 0.0
        profile.selectedPresetID = "builtin.flat"
        profile.hardwareActivePresetName = nil
        commitProfileMutation()
    }

    // MARK: - Full Parametric Mode Editing (Unlimited Bands)

    @discardableResult
    public func addBand(
        type: EQFilterType = .peak,
        frequency: Double? = nil,
        gainDB: Double = 0.0,
        q: Double = 1.0
    ) -> EQBand {
        let chosenFreq = frequency ?? nextSuggestedBandFrequency()
        let band = EQBand(
            isEnabled: true,
            isSolo: false,
            type: type,
            frequency: chosenFreq,
            gainDB: gainDB,
            q: q
        )
        profile.fullBands.append(band)
        profile.fullBands.sort { $0.frequency < $1.frequency }
        selectedBandID = band.id
        profile.selectedPresetID = nil
        profile.hardwareActivePresetName = nil
        commitProfileMutation()
        return band
    }

    public func removeBand(id: UUID) {
        profile.fullBands.removeAll { $0.id == id }
        if selectedBandID == id {
            selectedBandID = profile.fullBands.first?.id
        }
        profile.selectedPresetID = nil
        profile.hardwareActivePresetName = nil
        commitProfileMutation()
    }

    public func selectBand(id: UUID?) {
        selectedBandID = id
    }

    public func updateBand(
        id: UUID,
        isEnabled: Bool? = nil,
        isSolo: Bool? = nil,
        type: EQFilterType? = nil,
        frequency: Double? = nil,
        gainDB: Double? = nil,
        q: Double? = nil
    ) {
        guard let idx = profile.fullBands.firstIndex(where: { $0.id == id }) else { return }
        if let isEnabled { profile.fullBands[idx].isEnabled = isEnabled }
        if let isSolo { profile.fullBands[idx].isSolo = isSolo }
        if let type { profile.fullBands[idx].type = type }
        if let frequency { profile.fullBands[idx].frequency = EqualizerLimits.clampFrequency(frequency) }
        if let gainDB { profile.fullBands[idx].gainDB = EqualizerLimits.clampGain(gainDB) }
        if let q { profile.fullBands[idx].q = EqualizerLimits.clampQ(q) }
        profile.selectedPresetID = nil
        profile.hardwareActivePresetName = nil
        commitProfileMutation()
    }

    public func toggleBandSolo(id: UUID) {
        guard let idx = profile.fullBands.firstIndex(where: { $0.id == id }) else { return }
        profile.fullBands[idx].isSolo.toggle()
        commitProfileMutation()
    }

    public func resetFullBandsFlat() {
        profile.fullBands = EQBand.makeDefaultFullBands()
        profile.manualPreampDB = 0.0
        profile.selectedPresetID = "builtin.flat"
        profile.hardwareActivePresetName = nil
        selectedBandID = profile.fullBands.first?.id
        commitProfileMutation()
    }

    public func resetCurrentModeFlat() {
        switch profile.mode {
        case .simple:
            resetSimpleBandsFlat()
        case .full:
            resetFullBandsFlat()
        }
    }

    /// Clamps and trims active Full bands to match Moondrop Dawn Pro 2 hardware limits.
    public func fitActiveBandsToHardwareLimits() {
        let fitted = hardwareDriver.capabilities.fitted(
            preampDB: effectivePreampDB,
            bands: profile.activeBands
        )
        profile.mode = .full
        profile.fullBands = fitted.bands
        profile.manualPreampDB = fitted.preampDB
        selectedBandID = fitted.bands.first?.id
        profile.selectedPresetID = nil
        hardwareErrorMessage = nil
        commitProfileMutation()
    }

    // MARK: - Presets & AutoEQ (.txt) Import / Export

    public func applyPreset(_ preset: EQPreset) {
        profile.mode = preset.mode
        profile.manualPreampDB = preset.preampDB
        profile.selectedPresetID = preset.id
        profile.hardwareActivePresetName = nil

        switch preset.mode {
        case .simple:
            if preset.bands.count == EqualizerLimits.simpleBandFrequencies.count {
                profile.simpleBands = preset.bands
            } else {
                profile.simpleBands = EQBand.makeDefaultSimpleBands()
            }
        case .full:
            profile.fullBands = preset.bands.sorted { $0.frequency < $1.frequency }
            selectedBandID = profile.fullBands.first?.id
        }

        commitProfileMutation()
    }

    public func applyPreset(id: String) {
        guard let preset = allPresets.first(where: { $0.id == id }) else { return }
        applyPreset(preset)
    }

    @discardableResult
    public func saveCurrentAsUserPreset(name: String) -> EQPreset {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "Custom Preset \(userPresets.count + 1)" : trimmed
        let preset = EQPreset(
            id: "user.\(UUID().uuidString)",
            name: finalName,
            mode: profile.mode,
            preampDB: effectivePreampDB,
            bands: profile.activeBands,
            isBuiltIn: false
        )
        userPresets.append(preset)
        profile.selectedPresetID = preset.id
        commitProfileMutation()
        return preset
    }

    public func deleteUserPreset(id: String) {
        userPresets.removeAll { $0.id == id }
        if profile.selectedPresetID == id {
            profile.selectedPresetID = nil
        }
        persist()
    }

    /// Imports an AutoEQ / Equalizer APO `.txt` string into Full mode and optionally saves it as a user preset.
    @discardableResult
    public func importAutoEQText(_ text: String, presetName: String? = nil) throws -> EQPreset {
        let parsed = try AutoEQPresetCodec.parse(text)
        let name = presetName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (name?.isEmpty == false) ? name! : "AutoEQ Import \(userPresets.count + 1)"

        let preset = EQPreset(
            id: "user.\(UUID().uuidString)",
            name: resolvedName,
            mode: .full,
            preampDB: parsed.preampDB,
            bands: parsed.bands,
            isBuiltIn: false
        )
        userPresets.append(preset)
        profile.autoPreampEnabled = false
        applyPreset(preset)
        return preset
    }

    /// Exports the current active equalizer state in canonical AutoEQ / Equalizer APO `.txt` format.
    public func exportAutoEQText() -> String {
        AutoEQPresetCodec.export(
            name: selectedPresetName,
            preampDB: effectivePreampDB,
            bands: profile.activeBands
        )
    }

    public func importAutoEQFromPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import AutoEQ / Equalizer APO Preset"
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let baseName = url.deletingPathExtension().lastPathComponent
            _ = try importAutoEQText(text, presetName: baseName)
            hardwareErrorMessage = nil
            hardwareStatusMessage = "Imported «\(baseName)» (\(profile.fullBands.count) bands)"
        } catch {
            hardwareErrorMessage = error.localizedDescription
        }
    }

    public func exportAutoEQToPanel() {
        let panel = NSSavePanel()
        panel.title = "Export AutoEQ / Equalizer APO Preset"
        panel.allowedContentTypes = [.plainText]
        let safeName = selectedPresetName.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(safeName).txt"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let text = exportAutoEQText()
            try text.write(to: url, atomically: true, encoding: .utf8)
            hardwareErrorMessage = nil
            hardwareStatusMessage = "Exported to \(url.lastPathComponent)"
        } catch {
            hardwareErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Hardware DAC PEQ (Moondrop Dawn Pro 2)

    public func readSlotsFromHardwareDAC() async {
        isHardwareBusy = true
        hardwareErrorMessage = nil
        hardwareStatusMessage = nil
        defer { isHardwareBusy = false }

        do {
            let slots = try await hardwareDriver.readSlots()
            hardwareSlots = slots
            isHardwareDACConnected = true
            if let activeSlot = slots.first(where: \.isActive) ?? slots.first {
                selectedHardwareSlotIndex = activeSlot.slotIndex
                profile.mode = .full
                profile.fullBands = activeSlot.bands
                profile.manualPreampDB = activeSlot.preampDB
                profile.autoPreampEnabled = false
                profile.selectedPresetID = nil
                selectedBandID = activeSlot.bands.first?.id
                hardwareStatusMessage = "Loaded \(activeSlot.bands.count) bands from \(hardwareDriver.capabilities.deviceModelName) (\(activeSlot.name))"
                commitProfileMutation()
            }
        } catch {
            hardwareErrorMessage = error.localizedDescription
            isHardwareDACConnected = hardwareDriver.isConnected()
        }
    }

    /// Writes the active curve to the connected hardware DAC and — upon verified write —
    /// automatically disables software EQ so Hush returns to pure `Bit-perfect` output.
    @discardableResult
    public func writeCurrentCurveToHardwareDAC(slotIndex: Int? = nil) async -> Bool {
        isHardwareBusy = true
        hardwareErrorMessage = nil
        hardwareStatusMessage = nil
        defer { isHardwareBusy = false }

        let targetSlotIndex = slotIndex ?? selectedHardwareSlotIndex
        let slot = HardwarePEQSlot(
            slotIndex: targetSlotIndex,
            name: selectedPresetName,
            preampDB: effectivePreampDB,
            bands: profile.effectiveProcessingBands,
            isActive: true
        )

        do {
            try await hardwareDriver.writeSlot(slot)
            isHardwareDACConnected = true
            // Verified hardware flash succeeded -> auto-bypass software EQ to restore Bit-perfect!
            profile.isEnabled = false
            profile.hardwareActivePresetName = "\(hardwareDriver.capabilities.deviceModelName): \(slot.name)"
            hardwareStatusMessage = "Written to \(hardwareDriver.capabilities.deviceModelName) (Slot \(targetSlotIndex + 1)) — Software EQ bypassed for Bit-perfect"
            commitProfileMutation()
            return true
        } catch {
            hardwareErrorMessage = error.localizedDescription
            isHardwareDACConnected = hardwareDriver.isConnected()
            return false
        }
    }

    // MARK: - Internals & Persistence

    private func nextSuggestedBandFrequency() -> Double {
        let candidates: [Double] = [1_000, 250, 4_000, 100, 8_000, 500, 2_000, 60, 12_000, 160, 6_000]
        for candidate in candidates {
            let tooClose = profile.fullBands.contains { abs(log2($0.frequency / candidate)) < 0.25 }
            if !tooClose {
                return candidate
            }
        }
        return 1_000
    }

    private func commitProfileMutation() {
        saveActiveProfileIntoBackingMap()
        persist()
        emitSnapshot()
    }

    private func saveActiveProfileIntoBackingMap() {
        if let uid = activeDeviceUID {
            deviceProfiles[uid] = profile
        } else {
            defaultProfile = profile
        }
    }

    private func emitSnapshot() {
        onSnapshotChanged?(currentSnapshot)
    }

    private func persist() {
        guard let storageURL else { return }
        let payload = EqualizerPersistencePayload(
            defaultProfile: defaultProfile,
            deviceProfiles: deviceProfiles,
            userPresets: userPresets,
            isDawnPro2CompatibilityMode: isDawnPro2CompatibilityMode
        )
        do {
            try FileManager.default.createDirectory(
                at: storageURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(payload)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            // Non-fatal persistence failure.
        }
    }

    private static func loadPayload(from url: URL?) -> EqualizerPersistencePayload? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(EqualizerPersistencePayload.self, from: data)
    }

    public static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("Hush", isDirectory: true)
            .appendingPathComponent("equalizer.json", isDirectory: false)
    }
}
