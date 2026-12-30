import SwiftUI

/// Quiet Room v2 popover presenting honest live audio signal path diagnostics,
/// output device selection, and Pure / Exclusive (Hog) Mode controls.
@MainActor
public struct AudioPathPopoverView: View {
    public let playerStore: PlayerStore

    public init(playerStore: PlayerStore) {
        self.playerStore = playerStore
    }

    private var diagnostics: AudioPathDiagnostics {
        playerStore.audioDiagnostics
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            diagnosticsSection

            Divider()
                .overlay(HushColors.borderHairline)

            outputDeviceSection

            Divider()
                .overlay(HushColors.borderHairline)

            pureAudioControlsSection
        }
        .padding(16)
        .frame(width: 348, alignment: .leading)
        .background(HushColors.bgSurface)
    }

    // MARK: - 1. Signal Path Diagnostics

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text("AUDIO PATH")
                    .hushUISectionCap()
                    .foregroundStyle(HushColors.textTertiary)

                Spacer(minLength: 8)

                statusBadge
            }

            Text(diagnostics.headline)
                .hushMonoTech()
                .foregroundStyle(HushColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text(diagnostics.detailLine)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(HushColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if let note = diagnostics.statusNote, !note.isEmpty {
                Text(note)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(statusNoteColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 1)
            }

            HStack(spacing: 16) {
                metaReadout(label: "Topology", value: diagnostics.graphTopology.label)

                if let actualRate = diagnostics.deviceActualSampleRate, actualRate > 0 {
                    metaReadout(
                        label: "Actual rate",
                        value: AudioRateFormatting.formatKilohertz(actualRate)
                    )
                }
            }
            .padding(.top, 2)
        }
    }

    private var statusBadge: some View {
        let color = statusColor
        let shape = RoundedRectangle(cornerRadius: HushLayout.badgeCornerRadius, style: .continuous)

        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)

            Text(diagnostics.status.badgeLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(shape.fill(color.opacity(0.12)))
        .overlay {
            shape.strokeBorder(color.opacity(0.22), lineWidth: 1)
        }
    }

    private var statusColor: Color {
        if playerStore.isSelectedDeviceDisconnected {
            return HushColors.statusWarning
        }
        switch diagnostics.status {
        case .bitPerfect, .pure, .dspActive:
            return HushColors.accentPrimary
        case .shared:
            return HushColors.textSecondary
        case .resampling:
            return HushColors.statusWarning
        case .inactive:
            return HushColors.textTertiary
        }
    }

    private var statusNoteColor: Color {
        if playerStore.isSelectedDeviceDisconnected
            || diagnostics.status == .resampling
            || diagnostics.hogStatus.fallbackReason != nil
        {
            return HushColors.statusWarning
        }
        return HushColors.textTertiary
    }

    private func metaReadout(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(HushColors.textTertiary)

            Text(value)
                .hushMonoTech()
                .foregroundStyle(HushColors.textSecondary)
        }
    }

    /// Filters out internal macOS system aggregate devices (`CADefaultDeviceAggregate*`)
    /// from the output picker while keeping all real devices intact.
    public nonisolated static func filteredOutputDevices(_ devices: [AudioOutputDevice]) -> [AudioOutputDevice] {
        devices.filter { !$0.name.hasPrefix("CADefaultDeviceAggregate") }
    }

    // MARK: - 2. Output Device

    private var outputDeviceSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("OUTPUT DEVICE")
                .hushUISectionCap()
                .foregroundStyle(HushColors.textTertiary)
                .padding(.bottom, 2)

            OutputDeviceRow(
                name: "System Default",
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
                OutputDeviceRow(
                    name: savedName,
                    rateLabel: nil,
                    isSelected: true,
                    isDisconnected: true,
                    action: {
                        playerStore.selectOutputDevice(uid: savedUID, name: savedName)
                    }
                )
            }

            ForEach(Self.filteredOutputDevices(playerStore.availableOutputDevices)) { device in
                let isSelected = playerStore.selectedOutputDeviceUID == device.uid
                let rateText = device.nominalSampleRate > 0
                    ? AudioRateFormatting.formatKilohertz(device.nominalSampleRate)
                    : nil

                OutputDeviceRow(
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
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pure Mode")
                        .hushUIBodyMedium()
                        .foregroundStyle(HushColors.textPrimary)

                    Text("Sample-rate matching & unity gain (100%)")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(HushColors.textSecondary)
                }

                Spacer(minLength: 8)

                Toggle(
                    "",
                    isOn: Binding(
                        get: { playerStore.isPureModeEnabled },
                        set: { playerStore.setPureMode($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(HushColors.accentPrimary)
                .accessibilityLabel("Pure Mode")
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Exclusive Mode (Hog)")
                            .hushUIBodyMedium()
                            .foregroundStyle(
                                playerStore.isPureModeEnabled
                                    ? HushColors.textPrimary
                                    : HushColors.textTertiary
                            )
                    }

                    Spacer(minLength: 8)

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { playerStore.isExclusiveModeEnabled },
                            set: { playerStore.setExclusiveMode($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(HushColors.accentPrimary)
                    .disabled(!playerStore.isPureModeEnabled)
                    .accessibilityLabel("Exclusive Mode (Hog)")
                }

                Text("Other apps and system sounds will not play through this device while Exclusive Mode is enabled.")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(
                        playerStore.isPureModeEnabled && playerStore.isExclusiveModeEnabled
                            ? HushColors.statusWarning
                            : HushColors.textTertiary
                    )
                    .fixedSize(horizontal: false, vertical: true)
            }

            if playerStore.isPureModeEnabled && playerStore.volume < 0.999 {
                Button {
                    playerStore.setVolume(1.0)
                } label: {
                    Text("Reset volume to 100% (Unity)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(HushColors.accentPrimary)
                }
                .buttonStyle(.plain)
                .hushPointerCursor()
            }
        }
    }
}

// MARK: - Output Device Row

@MainActor
private struct OutputDeviceRow: View {
    let name: String
    let rateLabel: String?
    let isSelected: Bool
    let isDisconnected: Bool
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HushLayout.badgeCornerRadius, style: .continuous)

        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isDisconnected ? HushColors.statusWarning : HushColors.accentPrimary)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 14)

                Text(name)
                    .hushUIBody()
                    .foregroundStyle(isDisconnected ? HushColors.statusWarning : HushColors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 8)

                if isDisconnected {
                    Text("Disconnected")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(HushColors.statusWarning)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(HushColors.statusWarning.opacity(0.14))
                        )
                } else if let rateLabel {
                    Text(rateLabel)
                        .hushMonoTech()
                        .foregroundStyle(HushColors.textTertiary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                shape.fill(
                    isSelected
                        ? HushColors.accentSubtleBg
                        : (isHovered ? HushColors.bgSurfaceHover : .clear)
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .hushPointerCursor()
        .onHover { hovering in
            withAnimation(.easeOut(duration: HushMotion.hover)) {
                isHovered = hovering
            }
        }
    }
}
