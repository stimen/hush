import SwiftUI

/// Editorial Vinyl popover presenting live audio signal path diagnostics,
/// output device selection, and Pure / Exclusive (Hog) Mode controls.
/// Styled strictly with `@Environment(\.editorialPalette)` for Light & Dark modes.
@MainActor
public struct EditorialAudioPathPopoverView: View {
    public let playerStore: PlayerStore

    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @Environment(\.openWindow) private var openWindow

    public init(playerStore: PlayerStore) {
        self.playerStore = playerStore
    }

    private var diagnostics: AudioPathDiagnostics {
        playerStore.audioDiagnostics
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterMD) {
            diagnosticsSection

            editorialDivider

            outputDeviceSection

            editorialDivider

            pureAudioControlsSection

            editorialDivider

            equalizerQuickSection
        }
        .padding(EditorialVinylSpacing.gutterMD)
        .frame(width: 356, alignment: .leading)
        .background(palette.surfaceElevated)
        .overlay {
            Rectangle()
                .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
        }
    }

    private var editorialDivider: some View {
        Rectangle()
            .fill(palette.borderHairline)
            .frame(height: EditorialVinylSpacing.borderSecondary)
    }

    // MARK: - 1. Signal Path Diagnostics

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
            HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterSM) {
                Text(l10n.audioPathTitle)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .tracking(1.1)
                    .foregroundStyle(palette.textMuted)

                Spacer(minLength: EditorialVinylSpacing.gutterSM)

                statusBadge
            }

            Text(diagnostics.headline.uppercased())
                .editorialLabelMD()
                .foregroundStyle(palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text(diagnostics.detailLine)
                .font(EditorialVinylFont.bodyMD(size: 12))
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if let note = diagnostics.statusNote, !note.isEmpty {
                Text(note)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .foregroundStyle(statusNoteColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }

            HStack(spacing: EditorialVinylSpacing.gutterLG) {
                metaReadout(label: l10n.topologyLabel, value: diagnostics.graphTopology.label.uppercased())

                if let actualRate = diagnostics.deviceActualSampleRate, actualRate > 0 {
                    metaReadout(
                        label: l10n.actualRateLabel,
                        value: AudioRateFormatting.formatKilohertz(actualRate).uppercased()
                    )
                }
            }
            .padding(.top, 2)
        }
    }

    private var statusBadge: some View {
        let isHighlighted = !playerStore.isSelectedDeviceDisconnected
            && (diagnostics.status == .bitPerfect || diagnostics.status == .pure || diagnostics.status == .dspActive)
        let isWarning = playerStore.isSelectedDeviceDisconnected || diagnostics.status == .resampling

        let bgColor: Color = {
            if isWarning { return palette.vermilion }
            if isHighlighted { return palette.controlFill }
            return palette.canvas
        }()

        let fgColor: Color = {
            if isWarning { return palette.onVermilion }
            if isHighlighted { return palette.controlOnFill }
            return palette.textMuted
        }()

        let markerColor: Color = {
            if isWarning { return palette.onVermilion }
            if isHighlighted { return palette.vermilion }
            return palette.textMuted.opacity(0.6)
        }()

        return HStack(spacing: 5) {
            Rectangle()
                .fill(markerColor)
                .frame(width: 5, height: 5)

            Text(diagnostics.status.badgeLabel.uppercased())
                .font(EditorialVinylFont.labelSM(size: 10))
                .tracking(0.8)
                .foregroundStyle(fgColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(bgColor)
        .overlay {
            if !isWarning && !isHighlighted {
                Rectangle()
                    .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
            }
        }
    }

    private var statusNoteColor: Color {
        if playerStore.isSelectedDeviceDisconnected
            || diagnostics.status == .resampling
            || diagnostics.hogStatus.fallbackReason != nil
        {
            return palette.vermilion
        }
        return palette.textMuted
    }

    private func metaReadout(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(EditorialVinylFont.labelSM(size: 10))
                .tracking(0.9)
                .foregroundStyle(palette.textMuted)

            Text(value)
                .font(EditorialVinylFont.labelSM(size: 11))
                .foregroundStyle(palette.textSecondary)
                .monospacedDigit()
        }
    }

    // MARK: - 2. Output Device

    private var outputDeviceSection: some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterXS) {
            Text(l10n.outputDeviceTitle)
                .font(EditorialVinylFont.labelSM(size: 10))
                .tracking(1.1)
                .foregroundStyle(palette.textMuted)
                .padding(.bottom, 2)

            EditorialOutputDeviceRow(
                name: l10n.systemDefaultDevice,
                rateLabel: nil,
                isSelected: playerStore.selectedOutputDeviceUID == nil,
                isDisconnected: false,
                action: {
                    playerStore.selectOutputDevice(uid: nil, name: nil)
                }
            )

            if playerStore.isSelectedDeviceDisconnected,
               let savedUID = playerStore.selectedOutputDeviceUID
            {
                let savedName = playerStore.deviceMonitor.rememberedSelectedDeviceName ?? "Saved Output"
                EditorialOutputDeviceRow(
                    name: savedName,
                    rateLabel: nil,
                    isSelected: true,
                    isDisconnected: true,
                    action: {
                        playerStore.selectOutputDevice(uid: savedUID, name: savedName)
                    }
                )
            }

            ForEach(AudioPathPopoverView.filteredOutputDevices(playerStore.availableOutputDevices)) { device in
                let isSelected = playerStore.selectedOutputDeviceUID == device.uid
                let rateText = device.nominalSampleRate > 0
                    ? AudioRateFormatting.formatKilohertz(device.nominalSampleRate)
                    : nil

                EditorialOutputDeviceRow(
                    name: device.name,
                    rateLabel: rateText,
                    isSelected: isSelected,
                    isDisconnected: false,
                    action: {
                        playerStore.selectOutputDevice(uid: device.uid, name: device.name)
                    }
                )
            }
        }
    }

    // MARK: - 3. Pure Audio Controls

    private var pureAudioControlsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.pureModeTitle)
                        .font(EditorialVinylFont.labelSM(size: 11))
                        .tracking(0.6)
                        .foregroundStyle(palette.textPrimary)

                    Text(l10n.pureModeSubtitle)
                        .font(EditorialVinylFont.bodyMD(size: 11))
                        .foregroundStyle(palette.textSecondary)
                }

                Spacer(minLength: 8)

                EditorialModeToggleButton(
                    isOn: playerStore.isPureModeEnabled,
                    isDisabled: false,
                    accessibilityTitle: l10n.pureModeTitle
                ) {
                    playerStore.setPureMode(!playerStore.isPureModeEnabled)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 10) {
                    Text(l10n.exclusiveModeTitle)
                        .font(EditorialVinylFont.labelSM(size: 11))
                        .tracking(0.6)
                        .foregroundStyle(
                            playerStore.isPureModeEnabled
                                ? palette.textPrimary
                                : palette.textMuted
                        )

                    Spacer(minLength: 8)

                    EditorialModeToggleButton(
                        isOn: playerStore.isExclusiveModeEnabled,
                        isDisabled: !playerStore.isPureModeEnabled,
                        accessibilityTitle: l10n.exclusiveModeTitle
                    ) {
                        playerStore.setExclusiveMode(!playerStore.isExclusiveModeEnabled)
                    }
                }

                Text(l10n.exclusiveModeWarning)
                    .font(EditorialVinylFont.bodyMD(size: 11))
                    .foregroundStyle(
                        playerStore.isPureModeEnabled && playerStore.isExclusiveModeEnabled
                            ? palette.vermilion
                            : palette.textMuted
                    )
                    .fixedSize(horizontal: false, vertical: true)
            }

            if playerStore.isPureModeEnabled && playerStore.volume < 0.999 {
                Button {
                    playerStore.setVolume(1.0)
                } label: {
                    Text(l10n.resetVolumeUnity)
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .tracking(0.8)
                        .foregroundStyle(palette.vermilion)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .overlay {
                            Rectangle()
                                .strokeBorder(palette.vermilion, lineWidth: EditorialVinylSpacing.borderSecondary)
                        }
                }
                .buttonStyle(EditorialTactileButtonStyle())
                .hushPointerCursor()
                .accessibilityLabel(l10n.resetVolumeUnity)
            }
        }
    }

    // MARK: - 4. Equalizer Quick Controls

    private var equalizerQuickSection: some View {
        let eqStore = playerStore.equalizerStore
        let isEQOn = eqStore.profile.isEnabled
        let isHWActive = !isEQOn && eqStore.profile.hardwareActivePresetName != nil
        let modeBadge: String = {
            if isEQOn { return l10n.eqSoftwareDSP }
            if isHWActive { return l10n.eqHardwareDAC }
            return l10n.eqBypassed
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.eqTitle)
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .tracking(1.1)
                        .foregroundStyle(palette.textMuted)

                    Text("\(modeBadge) · \(eqStore.selectedPresetName.uppercased())")
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .foregroundStyle(isEQOn || isHWActive ? palette.textPrimary : palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 8)

                EditorialModeToggleButton(
                    isOn: isEQOn,
                    isDisabled: false,
                    accessibilityTitle: l10n.eqTitle
                ) {
                    eqStore.toggleEnabled()
                }
            }

            HStack(spacing: 8) {
                Menu {
                    ForEach(eqStore.allPresets) { preset in
                        Button(preset.name) {
                            eqStore.applyPreset(preset)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(eqStore.selectedPresetName.uppercased())
                            .font(EditorialVinylFont.labelSM(size: 9))
                            .tracking(0.6)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(palette.canvas)
                    .overlay {
                        Rectangle()
                            .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
                    }
                }
                .menuStyle(.borderlessButton)

                Button {
                    HushPreferences.shared.selectedSettingsTabRaw = HushSettingsTab.equalizer.rawValue
                    openWindow(id: "settings")
                } label: {
                    Text(l10n.eqOpenInSettings)
                        .font(EditorialVinylFont.labelSM(size: 9))
                        .tracking(0.8)
                        .foregroundStyle(palette.controlOnFill)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(palette.controlFill)
                }
                .buttonStyle(EditorialTactileButtonStyle())
                .hushPointerCursor()
                .accessibilityLabel(l10n.eqOpenInSettings)
            }
        }
    }
}

// MARK: - Subviews

@MainActor
private struct EditorialOutputDeviceRow: View {
    let name: String
    let rateLabel: String?
    let isSelected: Bool
    let isDisconnected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var isHovered: Bool = false

    private var rowBackground: Color {
        if isSelected {
            return isDisconnected ? palette.vermilion : palette.controlFill
        }
        return isHovered ? palette.surfaceDim : Color.clear
    }

    private var rowForeground: Color {
        if isSelected {
            return isDisconnected ? palette.onVermilion : palette.controlOnFill
        }
        return isDisconnected ? palette.vermilion : palette.textPrimary
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isSelected {
                    Rectangle()
                        .fill(isDisconnected ? palette.onVermilion : palette.vermilion)
                        .frame(width: 6, height: 6)
                } else {
                    Rectangle()
                        .strokeBorder(palette.borderHairline, lineWidth: 1)
                        .frame(width: 6, height: 6)
                }

                Text(name)
                    .font(EditorialVinylFont.bodyMD(size: 12))
                    .foregroundStyle(rowForeground)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 8)

                if isDisconnected {
                    Text(l10n.disconnectedLabel)
                        .font(EditorialVinylFont.labelSM(size: 9))
                        .tracking(0.6)
                        .foregroundStyle(isSelected ? palette.onVermilion : palette.vermilion)
                } else if let rateLabel {
                    Text(rateLabel.uppercased())
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .foregroundStyle(isSelected ? palette.controlOnFill.opacity(0.75) : palette.textMuted)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(rowBackground)
            .overlay {
                Rectangle()
                    .strokeBorder(
                        isSelected ? Color.clear : (isHovered ? palette.borderPrimary : palette.borderHairline),
                        lineWidth: EditorialVinylSpacing.borderSecondary
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hushPointerCursor()
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: hovering, reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .accessibilityLabel(rateLabel.map { "\(name), \($0)" } ?? name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

@MainActor
private struct EditorialModeToggleButton: View {
    let isOn: Bool
    let isDisabled: Bool
    let accessibilityTitle: String
    let action: () -> Void

    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isOn {
                    Rectangle()
                        .fill(palette.vermilion)
                        .frame(width: 5, height: 5)
                }
                Text(isOn ? l10n.toggleOn : l10n.toggleOff)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .tracking(0.8)
            }
            .foregroundStyle(isOn ? palette.controlOnFill : palette.textMuted)
            .frame(width: 58, height: 24)
            .background(isOn ? palette.controlFill : palette.canvas)
            .overlay {
                Rectangle()
                    .strokeBorder(
                        isOn ? palette.controlFill : palette.borderPrimary,
                        lineWidth: EditorialVinylSpacing.borderSecondary
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle())
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.42 : 1.0)
        .hushPointerCursor(!isDisabled)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}
