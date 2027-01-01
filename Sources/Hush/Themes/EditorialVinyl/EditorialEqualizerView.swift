import AppKit
import SwiftUI

/// Full Editorial Vinyl Equalizer workspace living inside Settings (`⌘,`) → `Equalizer`.
/// Supports Simple (10-band graphic) and Full (unlimited parametric EQ with interactive
/// log-scale curve, precision parameter table, AutoEQ `.txt` I/O, optional RTA defaulting to OFF,
/// and Moondrop Dawn Pro 2 hardware compatibility + USB HID read/write with auto-bypass).
@MainActor
public struct EditorialEqualizerView: View {
    public let equalizerStore: EqualizerStore
    public let playerStore: PlayerStore

    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n

    @State private var isShowingSavePresetPopover: Bool = false
    @State private var newPresetName: String = ""

    public init(equalizerStore: EqualizerStore, playerStore: PlayerStore) {
        self.equalizerStore = equalizerStore
        self.playerStore = playerStore
    }

    private var profile: EQProfileState {
        equalizerStore.profile
    }

    private var isHardwareActiveOnly: Bool {
        !profile.isEnabled && profile.hardwareActivePresetName != nil
    }

    private var activeStatusLabel: String {
        if profile.isEnabled {
            return "DSP / EQ ACTIVE"
        }
        if isHardwareActiveOnly {
            return "\(l10n.eqHardwareDAC) · BIT-PERFECT"
        }
        return l10n.eqBypassed
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            topControlBar
            deviceAndHardwareStrip
            preampAndUtilityBar

            if profile.mode == .simple {
                simpleTenBandView
            } else {
                fullParametricView
            }
        }
        .onDisappear {
            // Ensure optional RTA tap is removed immediately when leaving the Equalizer tab.
            if equalizerStore.isRTAEnabled {
                equalizerStore.isRTAEnabled = false
            }
        }
    }

    // MARK: - 1. Top Control Bar

    private var topControlBar: some View {
        HStack(spacing: 10) {
            // Master ON / BYPASS toggle
            Button {
                equalizerStore.toggleEnabled()
            } label: {
                HStack(spacing: 6) {
                    Rectangle()
                        .fill(profile.isEnabled ? palette.vermilion : palette.textMuted.opacity(0.45))
                        .frame(width: 6, height: 6)
                    Text(profile.isEnabled ? l10n.toggleOn : l10n.toggleOff)
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .tracking(0.9)
                }
                .foregroundStyle(profile.isEnabled ? palette.controlOnFill : palette.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(profile.isEnabled ? palette.controlFill : palette.surfaceElevated)
                .overlay {
                    Rectangle()
                        .strokeBorder(
                            profile.isEnabled ? palette.controlFill : palette.borderPrimary,
                            lineWidth: EditorialVinylSpacing.borderSecondary
                        )
                }
            }
            .buttonStyle(EditorialTactileButtonStyle())
            .hushPointerCursor()
            .accessibilityLabel(l10n.eqTitle)
            .accessibilityValue(profile.isEnabled ? l10n.toggleOn : l10n.toggleOff)

            // Simple / Full Mode Switcher
            HStack(spacing: 0) {
                modeSegmentButton(title: l10n.eqModeSimple, mode: .simple)
                modeSegmentButton(title: l10n.eqModeFull, mode: .full)
            }
            .fixedSize(horizontal: true, vertical: false)
            .overlay {
                Rectangle()
                    .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
            }

            // Preset Picker Menu
            Menu {
                Section("Built-In") {
                    ForEach(EQPreset.builtInPresets) { preset in
                        Button(preset.name) {
                            equalizerStore.applyPreset(preset)
                        }
                    }
                }
                if !equalizerStore.userPresets.isEmpty {
                    Section("User Presets") {
                        ForEach(equalizerStore.userPresets) { preset in
                            Button(preset.name) {
                                equalizerStore.applyPreset(preset)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(equalizerStore.selectedPresetName.uppercased())
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .tracking(0.6)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .frame(minWidth: 110, maxWidth: 180, alignment: .leading)
                .background(palette.surfaceElevated)
                .overlay {
                    Rectangle()
                        .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
                }
            }
            .menuStyle(.borderlessButton)

            editorialSmallButton(l10n.eqSavePreset) {
                newPresetName = ""
                isShowingSavePresetPopover = true
            }
            .popover(isPresented: $isShowingSavePresetPopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(l10n.eqSavePreset)
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .tracking(1.0)
                        .foregroundStyle(palette.textMuted)
                    TextField("Preset name…", text: $newPresetName)
                        .textFieldStyle(.plain)
                        .font(EditorialVinylFont.bodyMD(size: 12))
                        .padding(6)
                        .background(palette.canvas)
                        .overlay {
                            Rectangle()
                                .strokeBorder(palette.borderPrimary, lineWidth: 1)
                        }
                        .frame(width: 210)
                        .onSubmit { commitSavePreset() }
                    HStack {
                        Spacer()
                        editorialSmallButton("CANCEL") {
                            isShowingSavePresetPopover = false
                        }
                        editorialSmallButton(l10n.eqSavePreset, highlighted: true) {
                            commitSavePreset()
                        }
                    }
                }
                .padding(12)
                .background(palette.surfaceElevated)
            }

            editorialSmallButton(l10n.eqImportAutoEQ) {
                equalizerStore.importAutoEQFromPanel()
            }

            editorialSmallButton(l10n.eqExportAutoEQ) {
                equalizerStore.exportAutoEQToPanel()
            }

            editorialSmallButton(l10n.eqResetFlat) {
                equalizerStore.resetCurrentModeFlat()
            }

            Spacer(minLength: 4)

            // Live honest status pill
            HStack(spacing: 5) {
                Rectangle()
                    .fill(profile.isEnabled || isHardwareActiveOnly ? palette.vermilion : palette.textMuted.opacity(0.5))
                    .frame(width: 5, height: 5)
                Text(activeStatusLabel)
                    .font(EditorialVinylFont.labelSM(size: 9))
                    .tracking(0.8)
                    .lineLimit(1)
                    .foregroundStyle(profile.isEnabled ? palette.controlOnFill : palette.textPrimary)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .fixedSize(horizontal: true, vertical: false)
            .background(profile.isEnabled ? palette.controlFill : palette.surfaceDim)
            .overlay {
                Rectangle()
                    .strokeBorder(palette.borderHairline, lineWidth: 1)
            }
        }
    }

    private func modeSegmentButton(title: String, mode: EqualizerMode) -> some View {
        let selected = profile.mode == mode
        return Button {
            equalizerStore.setMode(mode)
        } label: {
            Text(title)
                .font(EditorialVinylFont.labelSM(size: 10))
                .tracking(0.7)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(selected ? palette.controlOnFill : palette.textSecondary)
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(selected ? palette.controlFill : palette.surfaceElevated)
        }
        .buttonStyle(.plain)
        .hushPointerCursor()
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func commitSavePreset() {
        _ = equalizerStore.saveCurrentAsUserPreset(name: newPresetName)
        isShowingSavePresetPopover = false
    }

    // MARK: - 2. Device Binding & Moondrop Dawn Pro 2 Hardware Strip

    private var deviceAndHardwareStrip: some View {
        let issues = equalizerStore.hardwareValidationIssues
        let caps = equalizerStore.hardwareCapabilities

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Text(l10n.eqDeviceProfileLabel)
                        .font(EditorialVinylFont.labelSM(size: 9))
                        .tracking(0.9)
                        .foregroundStyle(palette.textMuted)
                    Text(equalizerStore.activeDeviceName.uppercased())
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                }

                Rectangle()
                    .fill(palette.borderHairline)
                    .frame(width: 1, height: 14)

                // Dawn Pro 2 Hardware Compatibility Toggle
                Button {
                    equalizerStore.isDawnPro2CompatibilityMode.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Rectangle()
                            .fill(equalizerStore.isDawnPro2CompatibilityMode ? palette.vermilion : Color.clear)
                            .frame(width: 6, height: 6)
                            .overlay {
                                Rectangle()
                                    .strokeBorder(palette.borderPrimary, lineWidth: 1)
                            }
                        Text(l10n.eqDawnCompatibility)
                            .font(EditorialVinylFont.labelSM(size: 9))
                            .tracking(0.8)
                            .foregroundStyle(palette.textPrimary)
                    }
                }
                .buttonStyle(.plain)
                .hushPointerCursor()
                .accessibilityLabel(l10n.eqDawnCompatibility)
                .accessibilityValue(equalizerStore.isDawnPro2CompatibilityMode ? l10n.toggleOn : l10n.toggleOff)

                Spacer(minLength: 8)

                if equalizerStore.isDawnPro2CompatibilityMode && !issues.isEmpty {
                    editorialSmallButton(l10n.eqFitToDAC) {
                        equalizerStore.fitActiveBandsToHardwareLimits()
                    }
                }

                editorialSmallButton(l10n.eqReadFromDAC, disabled: equalizerStore.isHardwareBusy) {
                    Task {
                        await equalizerStore.readSlotsFromHardwareDAC()
                    }
                }

                editorialSmallButton(
                    l10n.eqWriteToDAC,
                    highlighted: true,
                    disabled: equalizerStore.isHardwareBusy || (equalizerStore.isDawnPro2CompatibilityMode && !issues.isEmpty)
                ) {
                    Task {
                        _ = await equalizerStore.writeCurrentCurveToHardwareDAC()
                    }
                }
            }

            if equalizerStore.isDawnPro2CompatibilityMode {
                HStack(spacing: 8) {
                    Text("DAWN PRO 2 CHIP LIMITS: \(caps.maxBands) BANDS · PK / LS / HS · ±12 dB · Q 0.25–16 · PREAMP -12…+6 dB")
                        .font(EditorialVinylFont.labelSM(size: 9))
                        .foregroundStyle(palette.textMuted)

                    Spacer(minLength: 4)

                    if issues.isEmpty {
                        Text("COMPATIBLE")
                            .font(EditorialVinylFont.labelSM(size: 9))
                            .tracking(0.8)
                            .foregroundStyle(palette.textPrimary)
                    } else {
                        Text("\(issues.count) LIMIT \(issues.count == 1 ? "ISSUE" : "ISSUES")")
                            .font(EditorialVinylFont.labelSM(size: 9))
                            .tracking(0.8)
                            .foregroundStyle(palette.vermilion)
                    }
                }
            }

            if let error = equalizerStore.hardwareErrorMessage {
                Text(error)
                    .font(EditorialVinylFont.bodyMD(size: 11))
                    .foregroundStyle(palette.vermilion)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let status = equalizerStore.hardwareStatusMessage {
                Text(status)
                    .font(EditorialVinylFont.bodyMD(size: 11))
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.surfaceDim)
        .overlay {
            Rectangle()
                .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
        }
    }

    // MARK: - 3. Preamp & RTA Bar

    private var preampAndUtilityBar: some View {
        HStack(spacing: 14) {
            Button {
                equalizerStore.setAutoPreamp(!profile.autoPreampEnabled)
            } label: {
                HStack(spacing: 5) {
                    Rectangle()
                        .fill(profile.autoPreampEnabled ? palette.vermilion : Color.clear)
                        .frame(width: 6, height: 6)
                        .overlay {
                            Rectangle().strokeBorder(palette.borderPrimary, lineWidth: 1)
                        }
                    Text(l10n.eqAutoPreamp)
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .tracking(0.8)
                        .foregroundStyle(palette.textPrimary)
                }
            }
            .buttonStyle(.plain)
            .hushPointerCursor()

            HStack(spacing: 8) {
                Text(l10n.eqPreamp)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .tracking(0.8)
                    .foregroundStyle(palette.textMuted)

                Slider(
                    value: Binding(
                        get: { equalizerStore.effectivePreampDB },
                        set: { equalizerStore.setManualPreamp($0) }
                    ),
                    in: EqualizerLimits.minPreampDB...EqualizerLimits.maxPreampDB,
                    step: 0.1
                )
                .frame(width: 140)
                .disabled(profile.autoPreampEnabled)
                .opacity(profile.autoPreampEnabled ? 0.5 : 1.0)

                Text(formatSignedDB(equalizerStore.effectivePreampDB))
                    .font(EditorialVinylFont.labelSM(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 58, alignment: .trailing)
            }

            Spacer(minLength: 8)

            if profile.mode == .full {
                // Optional RTA Spectrum Toggle (OFF by default — Hush silence principle)
                Button {
                    equalizerStore.isRTAEnabled.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Rectangle()
                            .fill(equalizerStore.isRTAEnabled ? palette.vermilion : Color.clear)
                            .frame(width: 6, height: 6)
                            .overlay {
                                Rectangle().strokeBorder(palette.borderPrimary, lineWidth: 1)
                            }
                        Text(l10n.eqRTAToggle)
                            .font(EditorialVinylFont.labelSM(size: 10))
                            .tracking(0.8)
                            .foregroundStyle(equalizerStore.isRTAEnabled ? palette.textPrimary : palette.textMuted)
                    }
                }
                .buttonStyle(.plain)
                .hushPointerCursor()
                .accessibilityLabel(l10n.eqRTAToggle)
                .accessibilityValue(equalizerStore.isRTAEnabled ? l10n.toggleOn : l10n.toggleOff)

                editorialSmallButton(l10n.eqAddBand, highlighted: true) {
                    equalizerStore.addBand()
                }
            }
        }
    }

    // MARK: - 4. Simple 10-Band Mode

    private var simpleTenBandView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(Array(profile.simpleBands.enumerated()), id: \.element.id) { index, band in
                    EditorialVerticalEQFader(
                        label: index < EqualizerLimits.simpleBandLabels.count
                            ? EqualizerLimits.simpleBandLabels[index]
                            : "\(Int(band.frequency))",
                        gainDB: band.gainDB,
                        range: EqualizerLimits.minGainDB...EqualizerLimits.maxGainDB,
                        onChange: { newGain in
                            equalizerStore.setSimpleBandGain(at: index, gainDB: newGain)
                        }
                    )
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .frame(height: 310)
            .background(palette.surfaceElevated)
            .overlay {
                Rectangle()
                    .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
            }

            Text("DOUBLE-CLICK ANY FADER TO RESET TO 0.0 dB · FULL ±24 dB RANGE · 64-BIT BIQUAD CASCADE")
                .font(EditorialVinylFont.labelSM(size: 9))
                .tracking(0.7)
                .foregroundStyle(palette.textMuted)
        }
    }

    // MARK: - 5. Full Parametric Mode (Interactive Curve + Precision Table)

    private var fullParametricView: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                // Leaf RTA spectrum overlay reads `equalizerStore.rtaBins` in isolation so FFT updates
                // never invalidate `EditorialEqualizerView`, `EditorialPEQCurveCanvas`, or the band table.
                EditorialRTAOverlayCanvas(equalizerStore: equalizerStore)
                    .allowsHitTesting(false)

                EditorialPEQCurveCanvas(
                    bands: profile.fullBands,
                    preampDB: equalizerStore.effectivePreampDB,
                    selectedBandID: equalizerStore.selectedBandID,
                    onSelectBand: { id in
                        equalizerStore.selectBand(id: id)
                    },
                    onDragBand: { id, freq, gain in
                        equalizerStore.updateBand(id: id, frequency: freq, gainDB: gain)
                    },
                    onResetBandGain: { id in
                        equalizerStore.updateBand(id: id, gainDB: 0.0)
                    },
                    onAdjustSelectedQ: { delta in
                        guard let selectedID = equalizerStore.selectedBandID,
                              let band = profile.fullBands.first(where: { $0.id == selectedID }) else {
                            return
                        }
                        let factor = delta > 0 ? 1.08 : (1.0 / 1.08)
                        equalizerStore.updateBand(id: selectedID, q: band.q * factor)
                    },
                    onDoubleClickAddBand: { freq, gain in
                        equalizerStore.addBand(type: .peak, frequency: freq, gainDB: gain, q: 1.0)
                    }
                )
            }
            .frame(height: 220)
            .background(palette.surfaceElevated)
            .overlay {
                Rectangle()
                    .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
            }

            bandParameterTable
        }
    }

    private var bandParameterTable: some View {
        let incompatibleBandIDs = Set(
            equalizerStore.isDawnPro2CompatibilityMode
                ? equalizerStore.hardwareValidationIssues.compactMap(\.affectedBandID)
                : []
        )

        return VStack(spacing: 0) {
            // Header row
            HStack(spacing: 8) {
                Text("#").frame(width: 24, alignment: .trailing)
                Text("ON").frame(width: 28, alignment: .center)
                Text("SOLO").frame(width: 34, alignment: .center)
                Text("TYPE").frame(width: 96, alignment: .leading)
                Text("FREQ (HZ)").frame(width: 112, alignment: .leading)
                Text("GAIN (DB)").frame(width: 112, alignment: .leading)
                Text("Q").frame(width: 96, alignment: .leading)
                Spacer()
                Text("").frame(width: 26)
            }
            .font(EditorialVinylFont.labelSM(size: 9))
            .tracking(0.8)
            .foregroundStyle(palette.textMuted)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(palette.surfaceDim)
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.borderHairline).frame(height: 1)
            }

            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    if profile.fullBands.isEmpty {
                        Text("NO BANDS — CLICK «+ ADD BAND» OR DOUBLE-CLICK THE GRAPH")
                            .font(EditorialVinylFont.labelSM(size: 10))
                            .foregroundStyle(palette.textMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    } else {
                        ForEach(Array(profile.fullBands.enumerated()), id: \.element.id) { index, band in
                            EditorialPEQBandRow(
                                index: index + 1,
                                band: band,
                                isSelected: equalizerStore.selectedBandID == band.id,
                                hasHardwareWarning: incompatibleBandIDs.contains(band.id),
                                onSelect: { equalizerStore.selectBand(id: band.id) },
                                onToggleEnabled: { equalizerStore.updateBand(id: band.id, isEnabled: !band.isEnabled) },
                                onToggleSolo: { equalizerStore.toggleBandSolo(id: band.id) },
                                onChangeType: { equalizerStore.updateBand(id: band.id, type: $0) },
                                onChangeFrequency: { equalizerStore.updateBand(id: band.id, frequency: $0) },
                                onChangeGain: { equalizerStore.updateBand(id: band.id, gainDB: $0) },
                                onChangeQ: { equalizerStore.updateBand(id: band.id, q: $0) },
                                onDelete: { equalizerStore.removeBand(id: band.id) }
                            )
                        }
                    }
                }
            }
            .frame(height: 170)
            .background(palette.surfaceElevated)
        }
        .overlay {
            Rectangle()
                .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
        }
    }

    // MARK: - Helpers

    private func editorialSmallButton(
        _ title: String,
        highlighted: Bool = false,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(EditorialVinylFont.labelSM(size: 9))
                .tracking(0.8)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(highlighted ? palette.controlOnFill : palette.textPrimary)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(highlighted ? palette.controlFill : palette.surfaceElevated)
                .overlay {
                    Rectangle()
                        .strokeBorder(
                            highlighted ? palette.controlFill : palette.borderHairline,
                            lineWidth: EditorialVinylSpacing.borderSecondary
                        )
                }
        }
        .buttonStyle(EditorialTactileButtonStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.42 : 1.0)
        .hushPointerCursor(!disabled)
        .accessibilityLabel(title)
    }

    private func formatSignedDB(_ db: Double) -> String {
        if abs(db) < 0.05 { return "0.0 dB" }
        return String(format: "%+.1f dB", db)
    }
}

// MARK: - Simple Mode Vertical Fader

@MainActor
private struct EditorialVerticalEQFader: View {
    let label: String
    let gainDB: Double
    let range: ClosedRange<Double>
    let onChange: (Double) -> Void

    @Environment(\.editorialPalette) private var palette

    private var normalized: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0.5 }
        return CGFloat((gainDB - range.lowerBound) / span)
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(String(format: "%+.1f", abs(gainDB) < 0.05 ? 0.0 : gainDB))
                .font(EditorialVinylFont.labelSM(size: 10))
                .monospacedDigit()
                .foregroundStyle(abs(gainDB) >= 0.05 ? palette.textPrimary : palette.textMuted)
                .frame(height: 16)

            GeometryReader { geo in
                let trackHeight = max(geo.size.height, 40)
                let centerY = trackHeight * 0.5
                let knobY = trackHeight * (1.0 - normalized)
                let fillTop = min(centerY, knobY)
                let fillHeight = abs(knobY - centerY)

                ZStack(alignment: .top) {
                    // Track rail
                    Rectangle()
                        .fill(palette.borderHairline)
                        .frame(width: 2, height: trackHeight)
                        .frame(maxWidth: .infinity)

                    // 0 dB hairline tick
                    Rectangle()
                        .fill(palette.borderPrimary.opacity(0.4))
                        .frame(width: 18, height: 1)
                        .offset(y: centerY)

                    // Active fill from 0 dB
                    if fillHeight > 0.5 {
                        Rectangle()
                            .fill(palette.vermilion)
                            .frame(width: 4, height: fillHeight)
                            .offset(y: fillTop)
                    }

                    // Sharp architectural thumb
                    Rectangle()
                        .fill(palette.controlFill)
                        .frame(width: 22, height: 8)
                        .overlay {
                            Rectangle()
                                .fill(abs(gainDB) >= 0.05 ? palette.vermilion : palette.controlOnFill)
                                .frame(width: 10, height: 1.5)
                        }
                        .offset(y: max(0, min(trackHeight - 8, knobY - 4)))
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let ratio = 1.0 - min(max(value.location.y / trackHeight, 0), 1)
                            let rawDB = range.lowerBound + Double(ratio) * (range.upperBound - range.lowerBound)
                            // Snap gently within ±0.35 dB of 0 dB for effortless flat reset.
                            let snapped = abs(rawDB) < 0.35 ? 0.0 : (rawDB * 2.0).rounded() / 2.0
                            onChange(snapped)
                        }
                )
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded {
                        onChange(0.0)
                    }
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Text(label)
                .font(EditorialVinylFont.labelSM(size: 10))
                .tracking(0.6)
                .foregroundStyle(palette.textSecondary)
                .frame(height: 16)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Isolated Leaf RTA Spectrum Overlay

@MainActor
private struct EditorialRTAOverlayCanvas: View {
    let equalizerStore: EqualizerStore

    @Environment(\.editorialPalette) private var palette

    var body: some View {
        if equalizerStore.isRTAEnabled {
            let bins = equalizerStore.rtaBins
            Canvas { context, size in
                guard !bins.isEmpty else { return }
                let barWidth = size.width / CGFloat(bins.count)
                for (i, db) in bins.enumerated() {
                    let normalized = CGFloat(min(max((db + 96.0) / 96.0, 0), 1))
                    let barHeight = normalized * size.height
                    let rect = CGRect(
                        x: CGFloat(i) * barWidth + 1,
                        y: size.height - barHeight,
                        width: max(1, barWidth - 2),
                        height: barHeight
                    )
                    context.fill(Path(rect), with: .color(palette.textMuted.opacity(0.18)))
                }
            }
        }
    }
}

// MARK: - Full Mode Interactive Log-Scale Frequency Response Graph

@MainActor
private struct EditorialPEQCurveCanvas: View {
    let bands: [EQBand]
    let preampDB: Double
    let selectedBandID: UUID?
    let onSelectBand: (UUID?) -> Void
    let onDragBand: (UUID, Double, Double) -> Void
    let onResetBandGain: (UUID) -> Void
    let onAdjustSelectedQ: (CGFloat) -> Void
    let onDoubleClickAddBand: (Double, Double) -> Void

    @Environment(\.editorialPalette) private var palette
    @State private var draggingBandID: UUID?

    private let minFreq: Double = 20.0
    private let maxFreq: Double = 20_000.0
    private let maxAbsDB: Double = 24.0
    private let plotSampleRate: Double = 96_000.0

    private let gridFrequencies: [(Double, String)] = [
        (20, "20"), (50, "50"), (100, "100"), (200, "200"), (500, "500"),
        (1_000, "1K"), (2_000, "2K"), (5_000, "5K"), (10_000, "10K"), (20_000, "20K")
    ]
    private let gridDBs: [Double] = [24, 12, 0, -12, -24]

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                Canvas { context, canvasSize in
                    drawGrid(in: &context, size: canvasSize)
                    drawSelectedBandCurve(in: &context, size: canvasSize)
                    drawCombinedCurve(in: &context, size: canvasSize)
                    drawNodes(in: &context, size: canvasSize)
                }

                // Transparent scroll-wheel capture to adjust selected band Q smoothly.
                ScrollWheelOverlayView { deltaY in
                    onAdjustSelectedQ(deltaY)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let hitID = draggingBandID ?? nearestBandID(to: value.startLocation, in: size)
                        if let hitID {
                            draggingBandID = hitID
                            onSelectBand(hitID)
                            let freq = xToFrequency(value.location.x, width: size.width)
                            let gain = yToDB(value.location.y, height: size.height)
                            onDragBand(hitID, freq, gain)
                        }
                    }
                    .onEnded { _ in
                        draggingBandID = nil
                    }
            )
            .simultaneousGesture(
                SpatialTapGesture(count: 2)
                    .onEnded { event in
                        if let hitID = nearestBandID(to: event.location, in: size) {
                            onResetBandGain(hitID)
                        } else {
                            let freq = xToFrequency(event.location.x, width: size.width)
                            let gain = yToDB(event.location.y, height: size.height)
                            onDoubleClickAddBand(freq, gain)
                        }
                    }
            )
        }
    }

    // MARK: - Coordinate Transforms

    private func frequencyToX(_ hz: Double, width: CGFloat) -> CGFloat {
        let clamped = min(max(hz, minFreq), maxFreq)
        let logMin = log10(minFreq)
        let logMax = log10(maxFreq)
        let t = (log10(clamped) - logMin) / (logMax - logMin)
        return CGFloat(t) * width
    }

    private func xToFrequency(_ x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 1_000 }
        let t = Double(min(max(x / width, 0), 1))
        let logMin = log10(minFreq)
        let logMax = log10(maxFreq)
        return EqualizerLimits.clampFrequency(pow(10.0, logMin + (logMax - logMin) * t))
    }

    private func dbToY(_ db: Double, height: CGFloat) -> CGFloat {
        let clamped = min(max(db, -maxAbsDB), maxAbsDB)
        let t = (maxAbsDB - clamped) / (2.0 * maxAbsDB)
        return CGFloat(t) * height
    }

    private func yToDB(_ y: CGFloat, height: CGFloat) -> Double {
        guard height > 0 else { return 0 }
        let t = Double(min(max(y / height, 0), 1))
        let raw = maxAbsDB - t * (2.0 * maxAbsDB)
        return EqualizerLimits.clampGain((raw * 10.0).rounded() / 10.0)
    }

    private func nearestBandID(to point: CGPoint, in size: CGSize) -> UUID? {
        var bestID: UUID?
        var bestDist: CGFloat = 22.0
        for band in bands {
            let bx = frequencyToX(band.frequency, width: size.width)
            let by = dbToY(band.type.usesGain ? band.gainDB : 0.0, height: size.height)
            let dist = hypot(point.x - bx, point.y - by)
            if dist < bestDist {
                bestDist = dist
                bestID = band.id
            }
        }
        return bestID
    }

    // MARK: - Canvas Drawing

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        for (freq, label) in gridFrequencies {
            let x = frequencyToX(freq, width: size.width)
            var path = Path()
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(path, with: .color(palette.borderHairline), lineWidth: 0.75)

            if freq > minFreq && freq < maxFreq {
                context.draw(
                    Text(label)
                        .font(EditorialVinylFont.labelSM(size: 8))
                        .foregroundStyle(palette.textMuted),
                    at: CGPoint(x: x + 2, y: size.height - 9),
                    anchor: .leading
                )
            }
        }

        for db in gridDBs {
            let y = dbToY(db, height: size.height)
            var path = Path()
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: size.width, y: y))
            let isZero = db == 0
            context.stroke(
                path,
                with: .color(isZero ? palette.borderPrimary.opacity(0.45) : palette.borderHairline),
                lineWidth: isZero ? 1.0 : 0.75
            )

            if abs(db) == 12 || db == 0 {
                let text = db == 0 ? "0 dB" : String(format: "%+.0f", db)
                context.draw(
                    Text(text)
                        .font(EditorialVinylFont.labelSM(size: 8))
                        .foregroundStyle(palette.textMuted),
                    at: CGPoint(x: 6, y: max(8, y - 6)),
                    anchor: .leading
                )
            }
        }
    }

    private func drawSelectedBandCurve(in context: inout GraphicsContext, size: CGSize) {
        guard let selectedID = selectedBandID,
              let band = bands.first(where: { $0.id == selectedID && $0.isEnabled }) else {
            return
        }
        let coeffs = BiquadMath.coefficients(for: band, sampleRate: plotSampleRate)
        let steps = 160
        let zeroY = dbToY(0, height: size.height)

        var strokePath = Path()
        var fillPath = Path()
        fillPath.move(to: CGPoint(x: 0, y: zeroY))

        for i in 0...steps {
            let x = (CGFloat(i) / CGFloat(steps)) * size.width
            let freq = xToFrequency(x, width: size.width)
            let db = coeffs.magnitudeDB(at: freq, sampleRate: plotSampleRate)
            let y = dbToY(db, height: size.height)
            if i == 0 {
                strokePath.move(to: CGPoint(x: x, y: y))
            } else {
                strokePath.addLine(to: CGPoint(x: x, y: y))
            }
            fillPath.addLine(to: CGPoint(x: x, y: y))
        }
        fillPath.addLine(to: CGPoint(x: size.width, y: zeroY))
        fillPath.closeSubpath()

        context.fill(fillPath, with: .color(palette.vermilion.opacity(0.12)))
        context.stroke(strokePath, with: .color(palette.vermilion.opacity(0.55)), lineWidth: 1.0)
    }

    private func drawCombinedCurve(in context: inout GraphicsContext, size: CGSize) {
        let activeBands = bands.contains(where: \.isSolo)
            ? bands.filter { $0.isSolo && $0.isEnabled }
            : bands.filter(\.isEnabled)
        let compiled = activeBands.map { BiquadMath.coefficients(for: $0, sampleRate: plotSampleRate) }

        let steps = 200
        let zeroY = dbToY(0, height: size.height)
        var linePath = Path()
        var fillPath = Path()
        fillPath.move(to: CGPoint(x: 0, y: zeroY))

        for i in 0...steps {
            let x = (CGFloat(i) / CGFloat(steps)) * size.width
            let freq = xToFrequency(x, width: size.width)
            var totalDB = preampDB
            for c in compiled {
                totalDB += c.magnitudeDB(at: freq, sampleRate: plotSampleRate)
            }
            let y = dbToY(totalDB, height: size.height)
            if i == 0 {
                linePath.move(to: CGPoint(x: x, y: y))
            } else {
                linePath.addLine(to: CGPoint(x: x, y: y))
            }
            fillPath.addLine(to: CGPoint(x: x, y: y))
        }
        fillPath.addLine(to: CGPoint(x: size.width, y: zeroY))
        fillPath.closeSubpath()

        context.fill(fillPath, with: .color(palette.textPrimary.opacity(0.07)))
        context.stroke(linePath, with: .color(palette.textPrimary), lineWidth: 2.0)
    }

    private func drawNodes(in context: inout GraphicsContext, size: CGSize) {
        for (idx, band) in bands.enumerated() {
            let x = frequencyToX(band.frequency, width: size.width)
            let y = dbToY(band.type.usesGain ? band.gainDB : 0.0, height: size.height)
            let isSelected = band.id == selectedBandID
            let nodeSize: CGFloat = isSelected ? 18 : 15
            let rect = CGRect(x: x - nodeSize * 0.5, y: y - nodeSize * 0.5, width: nodeSize, height: nodeSize)

            let fill: Color = {
                if !band.isEnabled { return palette.canvas }
                return isSelected ? palette.vermilion : palette.controlFill
            }()
            let textColor: Color = {
                if !band.isEnabled { return palette.textMuted }
                return isSelected ? palette.onVermilion : palette.controlOnFill
            }()

            context.fill(Path(rect), with: .color(fill))
            if !band.isEnabled {
                context.stroke(Path(rect), with: .color(palette.borderPrimary), lineWidth: 1)
            }
            context.draw(
                Text("\(idx + 1)")
                    .font(EditorialVinylFont.labelSM(size: 9))
                    .foregroundStyle(textColor),
                at: CGPoint(x: x, y: y),
                anchor: .center
            )
        }
    }
}

// MARK: - Full Mode Parameter Row

@MainActor
private struct EditorialPEQBandRow: View {
    let index: Int
    let band: EQBand
    let isSelected: Bool
    let hasHardwareWarning: Bool
    let onSelect: () -> Void
    let onToggleEnabled: () -> Void
    let onToggleSolo: () -> Void
    let onChangeType: (EQFilterType) -> Void
    let onChangeFrequency: (Double) -> Void
    let onChangeGain: (Double) -> Void
    let onChangeQ: (Double) -> Void
    let onDelete: () -> Void

    @Environment(\.editorialPalette) private var palette

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                if hasHardwareWarning {
                    Rectangle()
                        .fill(palette.vermilion)
                        .frame(width: 5, height: 5)
                }
                Text("\(index)")
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? palette.vermilion : palette.textMuted)
            }
            .frame(width: 24, alignment: .trailing)

            // ON/OFF
            Button(action: onToggleEnabled) {
                Rectangle()
                    .fill(band.isEnabled ? palette.controlFill : Color.clear)
                    .frame(width: 12, height: 12)
                    .overlay {
                        Rectangle().strokeBorder(palette.borderPrimary, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .frame(width: 28, alignment: .center)

            // SOLO
            Button(action: onToggleSolo) {
                Text("S")
                    .font(EditorialVinylFont.labelSM(size: 9))
                    .foregroundStyle(band.isSolo ? palette.onVermilion : palette.textMuted)
                    .frame(width: 20, height: 18)
                    .background(band.isSolo ? palette.vermilion : Color.clear)
                    .overlay {
                        Rectangle().strokeBorder(palette.borderHairline, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .frame(width: 34, alignment: .center)

            // Filter Type Picker
            Picker("", selection: Binding(get: { band.type }, set: { newType in onChangeType(newType) })) {
                ForEach(EQFilterType.allCases) { type in
                    Text("\(type.shortCode) · \(type.displayName)").tag(type)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 96, alignment: .leading)

            // Frequency numeric stepper
            compactNumericControl(
                value: band.frequency,
                formatted: band.frequency >= 1_000
                    ? String(format: "%.2fk", band.frequency / 1_000.0)
                    : String(format: "%.0f", band.frequency),
                stepDown: { onChangeFrequency(band.frequency / 1.05) },
                stepUp: { onChangeFrequency(band.frequency * 1.05) },
                onCommit: onChangeFrequency
            )
            .frame(width: 112, alignment: .leading)

            // Gain numeric stepper
            compactNumericControl(
                value: band.gainDB,
                formatted: band.type.usesGain ? String(format: "%+.1f", band.gainDB) : "—",
                disabled: !band.type.usesGain,
                stepDown: { onChangeGain(band.gainDB - 0.5) },
                stepUp: { onChangeGain(band.gainDB + 0.5) },
                onCommit: onChangeGain
            )
            .frame(width: 112, alignment: .leading)

            // Q numeric stepper
            compactNumericControl(
                value: band.q,
                formatted: String(format: "%.2f", band.q),
                stepDown: { onChangeQ(band.q / 1.1) },
                stepUp: { onChangeQ(band.q * 1.1) },
                onCommit: onChangeQ
            )
            .frame(width: 96, alignment: .leading)

            Spacer(minLength: 4)

            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.textMuted)
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.plain)
            .hushPointerCursor()
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(isSelected ? palette.surfaceDim : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.borderHairline.opacity(0.6)).frame(height: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }

    private func compactNumericControl(
        value: Double,
        formatted: String,
        disabled: Bool = false,
        stepDown: @escaping () -> Void,
        stepUp: @escaping () -> Void,
        onCommit: @escaping (Double) -> Void
    ) -> some View {
        HStack(spacing: 4) {
            Button(action: stepDown) {
                Text("−")
                    .font(EditorialVinylFont.labelSM(size: 11))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 18, height: 20)
                    .background(palette.canvas)
                    .overlay { Rectangle().strokeBorder(palette.borderHairline, lineWidth: 1) }
            }
            .buttonStyle(.plain)
            .disabled(disabled)

            Text(formatted)
                .font(EditorialVinylFont.labelSM(size: 10))
                .monospacedDigit()
                .foregroundStyle(disabled ? palette.textMuted : palette.textPrimary)
                .frame(minWidth: 46, alignment: .center)

            Button(action: stepUp) {
                Text("+")
                    .font(EditorialVinylFont.labelSM(size: 11))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 18, height: 20)
                    .background(palette.canvas)
                    .overlay { Rectangle().strokeBorder(palette.borderHairline, lineWidth: 1) }
            }
            .buttonStyle(.plain)
            .disabled(disabled)
        }
        .opacity(disabled ? 0.45 : 1.0)
    }
}

// MARK: - Lightweight Scroll-Wheel Q Adjuster

private struct ScrollWheelOverlayView: NSViewRepresentable {
    let onScrollDeltaY: (CGFloat) -> Void

    func makeNSView(context: Context) -> ScrollWheelNSView {
        let view = ScrollWheelNSView()
        view.onScrollDeltaY = onScrollDeltaY
        return view
    }

    func updateNSView(_ nsView: ScrollWheelNSView, context: Context) {
        nsView.onScrollDeltaY = onScrollDeltaY
    }

    final class ScrollWheelNSView: NSView {
        var onScrollDeltaY: ((CGFloat) -> Void)?

        override func scrollWheel(with event: NSEvent) {
            let delta = event.scrollingDeltaY
            if abs(delta) > 0.1 {
                onScrollDeltaY?(delta)
            } else {
                super.scrollWheel(with: event)
            }
        }
    }
}
