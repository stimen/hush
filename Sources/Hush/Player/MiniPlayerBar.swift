import SwiftUI

/// Persistent 76px bottom playback bar for the Quiet Room v2 shell (SPEC Section 3).
@MainActor
public struct MiniPlayerBar: View {
    public let playerStore: PlayerStore
    public let artworkCache: ArtworkCache
    public let isCompact: Bool
    public let isQueueVisible: Bool
    public let hiddenArtworkAnchorID: String?
    public let onOpenFocusMode: () -> Void
    public let onToggleQueue: () -> Void

    @State private var isVolumePopoverPresented: Bool = false
    @State private var isAudioPathPopoverPresented: Bool = false
    @State private var isOutputDeviceHovered: Bool = false
    @State private var lastNonZeroVolume: Float = 0.85
    @State private var isArtworkHovered: Bool = false

    public init(
        playerStore: PlayerStore,
        artworkCache: ArtworkCache,
        isCompact: Bool,
        isQueueVisible: Bool,
        hiddenArtworkAnchorID: String?,
        onOpenFocusMode: @escaping () -> Void,
        onToggleQueue: @escaping () -> Void
    ) {
        self.playerStore = playerStore
        self.artworkCache = artworkCache
        self.isCompact = isCompact
        self.isQueueVisible = isQueueVisible
        self.hiddenArtworkAnchorID = hiddenArtworkAnchorID
        self.onOpenFocusMode = onOpenFocusMode
        self.onToggleQueue = onToggleQueue
    }

    public var body: some View {
        let hasTrack = playerStore.currentTrack != nil

        ZStack {
            ChromeGlassSurface()

            // Empty-space click surface behind interactive controls:
            // clicking around the cover, title/artist, or around the transport/progress zone
            // opens Focus Mode (Route B), while buttons, scrubber, volume, and queue sit in front
            // and handle their own clicks/drags without interference.
            if hasTrack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onOpenFocusMode()
                    }
            }

            HStack(spacing: 16) {
                leftNowPlayingZone
                    .frame(minWidth: isCompact ? 150 : 180, maxWidth: .infinity, alignment: .leading)

                centerTransportZone
                    .frame(minWidth: 260, maxWidth: 480)
                    .layoutPriority(1)

                rightOutputAndQueueZone
                    .frame(minWidth: isCompact ? 96 : 180, maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 20)
        }
        .frame(height: HushLayout.miniPlayerHeight)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(HushColors.borderHairline)
                .frame(height: 1)
        }
        .onChange(of: playerStore.volume) { _, newValue in
            if newValue > 0.01 {
                lastNonZeroVolume = newValue
            }
        }
    }

    // MARK: - Left Zone (Artwork + Metadata)

    private var leftNowPlayingZone: some View {
        let thumbShape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let hasTrack = playerStore.currentTrack != nil

        return HStack(spacing: 12) {
            Button(action: onOpenFocusMode) {
                ZStack {
                    CachedArtworkView(
                        artworkKey: playerStore.currentTrack?.artworkKey ?? "",
                        artworkCache: artworkCache,
                        size: 44,
                        pixelSize: 128,
                        cornerRadius: 6
                    )

                    if hasTrack && isArtworkHovered {
                        thumbShape
                            .fill(Color.black.opacity(0.42))
                            .overlay {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(HushColors.textPrimary)
                            }
                            .transition(.opacity)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(thumbShape)
                .opacity(hiddenArtworkAnchorID == FocusArtworkAnchorID.miniPlayer ? 0 : 1)
            }
            .buttonStyle(MiniPlayerArtworkButtonStyle())
            .frame(width: 44, height: 44)
            .reportFocusArtworkAnchor(
                id: FocusArtworkAnchorID.miniPlayer,
                cornerRadius: 6
            )
            .contentShape(thumbShape)
            .hushPointerCursor(hasTrack)
            .disabled(!hasTrack)
            .onHover { hovering in
                withAnimation(.easeOut(duration: HushMotion.hover)) {
                    isArtworkHovered = hovering && hasTrack
                }
            }
            .help(hasTrack ? "Open Focus Mode" : "")
            .accessibilityLabel("Open Focus Mode")

            VStack(alignment: .leading, spacing: 2) {
                if let track = playerStore.currentTrack {
                    Text(track.title)
                        .hushUIBodyMedium()
                        .foregroundStyle(HushColors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(track.artist)
                        .hushUIBody()
                        .foregroundStyle(HushColors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Text("Not Playing")
                        .hushUIBodyMedium()
                        .foregroundStyle(HushColors.textTertiary)
                        .lineLimit(1)

                    Text("Select an album to listen")
                        .hushUIBody()
                        .foregroundStyle(HushColors.textTertiary.opacity(0.75))
                        .lineLimit(1)
                }
            }
            .allowsHitTesting(false)
        }
    }

    // MARK: - Center Zone (Transport + Smooth Progress)

    private var centerTransportZone: some View {
        VStack(spacing: 6) {
            HStack(spacing: 18) {
                TransportIconButton(
                    systemName: "backward.fill",
                    iconSize: 16,
                    accessibilityLabel: "Previous Track",
                    action: { playerStore.previousTrack() }
                )
                .disabled(!playerStore.queueStore.canGoPrevious)

                Button {
                    playerStore.togglePlayPause()
                } label: {
                    Image(systemName: playerStore.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(HushColors.accentOnFill)
                        .offset(x: playerStore.isPlaying ? 0 : 1)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(MiniPlayButtonStyle())
                .disabled(playerStore.currentTrack == nil)
                .accessibilityLabel(playerStore.isPlaying ? "Pause" : "Play")

                TransportIconButton(
                    systemName: "forward.fill",
                    iconSize: 16,
                    accessibilityLabel: "Next Track",
                    action: { playerStore.nextTrack() }
                )
                .disabled(!playerStore.queueStore.canGoNext)
            }

            SmoothProgressBar(playerStore: playerStore, style: .miniPlayer)
        }
    }

    // MARK: - Right Zone (Output Device, Volume, Queue)

    private var rightOutputAndQueueZone: some View {
        HStack(spacing: isCompact ? 8 : 12) {
            outputDeviceBadge

            if isCompact {
                compactVolumeButton
            } else {
                inlineVolumeControl
            }

            queueToggleButton
        }
    }

    private var outputDeviceBadge: some View {
        let shape = RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)

        return Button {
            isAudioPathPopoverPresented.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: outputDeviceSymbolName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(outputDeviceIconColor)

                if !isCompact {
                    Text(playerStore.outputDeviceName)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(
                            isAudioPathPopoverPresented || isOutputDeviceHovered
                                ? HushColors.textPrimary
                                : HushColors.textSecondary
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 112, alignment: .leading)
                }
            }
            .padding(.horizontal, 7)
            .frame(height: 28)
            .background(
                shape.fill(
                    isAudioPathPopoverPresented
                        ? HushColors.accentSubtleBg
                        : (isOutputDeviceHovered ? HushColors.bgSurfaceHover : .clear)
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .hushPointerCursor()
        .onHover { hovering in
            withAnimation(.easeOut(duration: HushMotion.hover)) {
                isOutputDeviceHovered = hovering
            }
        }
        .help("\(playerStore.outputDeviceName) · \(playerStore.audioDiagnostics.status.badgeLabel)")
        .accessibilityLabel("Audio path and output device: \(playerStore.outputDeviceName)")
        .popover(isPresented: $isAudioPathPopoverPresented, arrowEdge: .top) {
            AudioPathPopoverView(playerStore: playerStore)
        }
    }

    private var outputDeviceIconColor: Color {
        if playerStore.isSelectedDeviceDisconnected || playerStore.audioDiagnostics.status == .resampling {
            return HushColors.statusWarning
        }
        switch playerStore.audioDiagnostics.status {
        case .bitPerfect, .pure, .dspActive:
            return HushColors.accentPrimary
        case .shared, .inactive:
            return (isAudioPathPopoverPresented || isOutputDeviceHovered)
                ? HushColors.textPrimary
                : HushColors.textSecondary
        case .resampling:
            return HushColors.statusWarning
        }
    }

    private var volumeSliderHelpText: String {
        if playerStore.isPureModeEnabled && playerStore.volume >= 0.999 {
            return "Unity gain (100%) — control volume on DAC/hardware"
        }
        let pct = Int((min(max(playerStore.volume, 0), 1) * 100).rounded())
        return "Digital volume \(pct)%"
    }

    private var inlineVolumeControl: some View {
        HStack(spacing: 8) {
            Button(action: toggleMute) {
                Image(systemName: volumeSymbolName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(HushColors.textSecondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help(playerStore.volume <= 0.001 ? "Unmute" : "Mute")
            .accessibilityLabel(playerStore.volume <= 0.001 ? "Unmute" : "Mute")

            MinimalVolumeSlider(
                value: playerStore.volume,
                orientation: .horizontal,
                onChange: { playerStore.setVolume($0) }
            )
            .frame(width: 84, height: 20)
            .help(volumeSliderHelpText)
        }
    }

    private var compactVolumeButton: some View {
        Button {
            isVolumePopoverPresented.toggle()
        } label: {
            Image(systemName: volumeSymbolName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isVolumePopoverPresented ? HushColors.accentPrimary : HushColors.textSecondary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)
                        .fill(isVolumePopoverPresented ? HushColors.accentSubtleBg : .clear)
                )
        }
        .buttonStyle(.plain)
        .help("Volume")
        .accessibilityLabel("Volume")
        .popover(isPresented: $isVolumePopoverPresented, arrowEdge: .top) {
            VStack(spacing: 10) {
                MinimalVolumeSlider(
                    value: playerStore.volume,
                    orientation: .vertical,
                    onChange: { playerStore.setVolume($0) }
                )
                .frame(width: 24, height: 100)
                .help(volumeSliderHelpText)

                Button(action: toggleMute) {
                    Image(systemName: volumeSymbolName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(HushColors.textSecondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playerStore.volume <= 0.001 ? "Unmute" : "Mute")
            }
            .padding(12)
            .background(HushColors.bgSurface)
        }
    }

    private var queueToggleButton: some View {
        QueueToggleButton(isActive: isQueueVisible, action: onToggleQueue)
    }

    // MARK: - Helpers

    private var outputDeviceSymbolName: String {
        let lower = playerStore.outputDeviceName.lowercased()
        if lower.contains("headphone")
            || lower.contains("airpod")
            || lower.contains("earbud")
            || lower.contains("beats")
            || lower.contains("iem")
        {
            return "headphones"
        }
        return "hifispeaker"
    }

    private var volumeSymbolName: String {
        let vol = playerStore.volume
        if vol <= 0.001 {
            return "speaker.slash.fill"
        } else if vol < 0.35 {
            return "speaker.wave.1.fill"
        } else if vol < 0.70 {
            return "speaker.wave.2.fill"
        } else {
            return "speaker.wave.3.fill"
        }
    }

    private func toggleMute() {
        if playerStore.volume > 0.001 {
            lastNonZeroVolume = playerStore.volume
            playerStore.setVolume(0)
        } else {
            playerStore.setVolume(lastNonZeroVolume > 0.05 ? lastNonZeroVolume : 0.85)
        }
    }
}

// MARK: - Supporting Subviews

@MainActor
private struct TransportIconButton: View {
    let systemName: String
    let iconSize: CGFloat
    let accessibilityLabel: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(isHovered && isEnabled ? HushColors.textPrimary : HushColors.textSecondary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)
                        .fill(isHovered && isEnabled ? HushColors.bgSurfaceHover : .clear)
                )
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous))
        .background {
            if !isEnabled {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {}
            }
        }
        .opacity(isEnabled ? 1.0 : 0.35)
        .accessibilityLabel(accessibilityLabel)
        .onHover { hovering in
            withAnimation(HushMotion.animation(.easeOut(duration: HushMotion.hover), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

@MainActor
private struct MiniPlayButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = {
            if !isEnabled { return HushColors.accentPrimary }
            if configuration.isPressed { return HushColors.accentPrimaryPressed }
            if isHovered { return HushColors.accentPrimaryHover }
            return HushColors.accentPrimary
        }()

        let scale: CGFloat = (isEnabled && configuration.isPressed && !reduceMotion) ? 0.94 : 1.0

        configuration.label
            .background(Circle().fill(fill))
            .contentShape(Circle())
            .scaleEffect(scale)
            .opacity(isEnabled ? 1.0 : 0.35)
            .onHover { hovering in
                guard isEnabled else {
                    isHovered = false
                    return
                }
                withAnimation(HushMotion.animation(.easeOut(duration: HushMotion.playButtonHover), reduceMotion: reduceMotion)) {
                    isHovered = hovering
                }
            }
            .animation(
                HushMotion.animation(
                    .easeOut(duration: HushMotion.playPauseIcon),
                    reduceMotion: reduceMotion
                ),
                value: configuration.isPressed
            )
    }
}

@MainActor
private struct QueueToggleButton: View {
    let isActive: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "list.bullet")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(
                    isActive
                        ? HushColors.accentPrimary
                        : (isHovered ? HushColors.textPrimary : HushColors.textSecondary)
                )
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)
                        .fill(
                            isActive
                                ? HushColors.accentSubtleBg
                                : (isHovered ? HushColors.bgSurfaceHover : .clear)
                        )
                )
        }
        .buttonStyle(.plain)
        .help("Toggle Queue (⌘U)")
        .accessibilityLabel("Queue")
        .onHover { hovering in
            withAnimation(HushMotion.animation(.easeOut(duration: HushMotion.hover), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

@MainActor
private struct MinimalVolumeSlider: View {
    enum Orientation {
        case horizontal
        case vertical
    }

    let value: Float
    let orientation: Orientation
    let onChange: (Float) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false
    @State private var isDragging: Bool = false

    private var clampedFraction: CGFloat {
        CGFloat(min(max(value, 0), 1))
    }

    var body: some View {
        let isActive = isHovered || isDragging
        let trackThickness: CGFloat = isActive ? 4 : 3
        let fillColor = isActive ? HushColors.accentPrimary : HushColors.textPrimary.opacity(0.85)
        let hoverAnim = HushMotion.animation(.easeOut(duration: HushMotion.progressHover), reduceMotion: reduceMotion)

        GeometryReader { geometry in
            let size = geometry.size

            ZStack {
                Color.clear

                if orientation == .horizontal {
                    let trackWidth = max(size.width, 1)
                    let thumbX = min(max(clampedFraction * trackWidth, 5), max(5, trackWidth - 5))

                    Capsule(style: .continuous)
                        .fill(HushColors.borderStrong)
                        .frame(height: trackThickness)
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(fillColor)
                                .scaleEffect(x: clampedFraction, y: 1, anchor: .leading)
                        }
                        .clipShape(Capsule(style: .continuous))

                    if isActive {
                        Circle()
                            .fill(HushColors.textPrimary)
                            .frame(width: 10, height: 10)
                            .shadow(color: .black.opacity(0.4), radius: 2, x: 0, y: 1)
                            .position(x: thumbX, y: size.height * 0.5)
                    }
                } else {
                    let trackHeight = max(size.height, 1)
                    let thumbY = min(max((1 - clampedFraction) * trackHeight, 5), max(5, trackHeight - 5))

                    Capsule(style: .continuous)
                        .fill(HushColors.borderStrong)
                        .frame(width: trackThickness)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(fillColor)
                                .scaleEffect(x: 1, y: clampedFraction, anchor: .bottom)
                        }
                        .clipShape(Capsule(style: .continuous))

                    if isActive {
                        Circle()
                            .fill(HushColors.textPrimary)
                            .frame(width: 10, height: 10)
                            .shadow(color: .black.opacity(0.4), radius: 2, x: 0, y: 1)
                            .position(x: size.width * 0.5, y: thumbY)
                    }
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering in
                withAnimation(hoverAnim) {
                    isHovered = hovering
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        isDragging = true
                        onChange(resolvedValue(for: drag.location, in: size))
                    }
                    .onEnded { drag in
                        isDragging = false
                        onChange(resolvedValue(for: drag.location, in: size))
                    }
            )
            .animation(hoverAnim, value: isActive)
        }
    }

    private func resolvedValue(for location: CGPoint, in size: CGSize) -> Float {
        switch orientation {
        case .horizontal:
            guard size.width > 0 else { return 0 }
            return Float(min(max(location.x / size.width, 0), 1))
        case .vertical:
            guard size.height > 0 else { return 0 }
            return Float(min(max(1.0 - (location.y / size.height), 0), 1))
        }
    }
}

/// Tactile press-feedback button style for the 44x44 Mini-Player artwork thumbnail (Route B).
@MainActor
private struct MiniPlayerArtworkButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(
                configuration.isPressed
                    ? .linear(duration: 0.016)
                    : HushMotion.animation(
                        HushMotion.easeSettle(duration: HushMotion.pressRelease),
                        reduceMotion: reduceMotion
                    ),
                value: configuration.isPressed
            )
    }
}
