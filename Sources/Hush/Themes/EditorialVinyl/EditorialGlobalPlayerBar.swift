import QuartzCore
import SwiftUI

/// Persistent full-width global bottom player bar (`60pt`) for the Editorial Vinyl macOS shell.
/// Conforms to `MOTION.md`:
/// - High-frequency `playerStore` reads (`playbackAnchor`, `isScrubbing`, `scrubPreviewTime`, `volume`)
///   are strictly isolated inside leaf subviews so scrubbing and timer ticks never redraw the whole bar.
/// - Clear 1px-aesthetic top-edge scrubber with persistent vermilion playhead and generous drag hitbox.
/// - Zero `scaleEffect` on `1px`-bordered buttons; crisp fill/text inversion + `1pt` press offset.
/// - Play/Pause icon swaps use `.contentTransition(.symbolEffect(.replace))` without bounce.
/// - `.numericText` transition (`0.14s`) is disabled (`animation: nil`) while `isScrubbing == true`.
@MainActor
public struct EditorialGlobalPlayerBar: View {
    public let playerStore: PlayerStore
    public let libraryStore: LibraryStore
    public let activeScreen: EditorialVinylScreen
    public let onOpenFocusMode: () -> Void
    public let onOpenCoverInspect: () -> Void
    public let onOpenSleeve: (String) -> Void
    public let onToggleQueue: () -> Void

    @Environment(\.editorialPalette) private var palette

    public init(
        playerStore: PlayerStore,
        libraryStore: LibraryStore,
        activeScreen: EditorialVinylScreen,
        onOpenFocusMode: @escaping () -> Void,
        onOpenCoverInspect: @escaping () -> Void,
        onOpenSleeve: @escaping (String) -> Void,
        onToggleQueue: @escaping () -> Void
    ) {
        self.playerStore = playerStore
        self.libraryStore = libraryStore
        self.activeScreen = activeScreen
        self.onOpenFocusMode = onOpenFocusMode
        self.onOpenCoverInspect = onOpenCoverInspect
        self.onOpenSleeve = onOpenSleeve
        self.onToggleQueue = onToggleQueue
    }

    public var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(height: EditorialVinylSpacing.borderPrimary)

                HStack(spacing: EditorialVinylSpacing.gutterMD) {
                    // Left: Mini cover + horizontal track title & uppercase artist
                    EditorialBarTrackIdentity(
                        playerStore: playerStore,
                        libraryStore: libraryStore,
                        onOpenFocusMode: onOpenFocusMode,
                        onOpenCoverInspect: onOpenCoverInspect,
                        onOpenSleeve: onOpenSleeve
                    )
                    .frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)

                    // Center: Mechanical transport buttons (ViewThatFits: full labeled -> icon-only)
                    EditorialBarTransportCluster(playerStore: playerStore)
                        .layoutPriority(1)

                    // Right: Live tabular timecode + volume + quick utilities
                    HStack(spacing: EditorialVinylSpacing.gutterSM) {
                        EditorialBarTimecodeView(playerStore: playerStore)

                        EditorialBarVolumeCluster(playerStore: playerStore)

                        EditorialBarUtilityButtons(
                            playerStore: playerStore,
                            activeScreen: activeScreen,
                            onToggleQueue: onToggleQueue,
                            onOpenFocusMode: onOpenFocusMode
                        )
                    }
                    .frame(minWidth: 150, maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, EditorialVinylSpacing.gutterLG)
                .frame(height: EditorialVinylSpacing.globalBarHeight - EditorialVinylSpacing.borderPrimary)
                .background {
                    palette.surfaceElevated
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if playerStore.currentTrack != nil {
                                onOpenFocusMode()
                            }
                        }
                }
            }

            // Dedicated top-edge scrubber layered above the bar tap gesture so dragging never opens Focus Mode.
            EditorialThinScrubberView(
                playerStore: playerStore,
                alignment: .top
            )
            .offset(y: -4)
            .zIndex(20)
        }
        .frame(height: EditorialVinylSpacing.globalBarHeight)
        .frame(maxWidth: .infinity)
        .background(palette.surfaceElevated)
    }
}

// MARK: - Isolated Left Track Identity

@MainActor
private struct EditorialBarTrackIdentity: View {
    let playerStore: PlayerStore
    let libraryStore: LibraryStore
    let onOpenFocusMode: () -> Void
    let onOpenCoverInspect: () -> Void
    let onOpenSleeve: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var isMetaHovered: Bool = false
    @State private var isCoverHovered: Bool = false

    var body: some View {
        if let track = playerStore.currentTrack {
            HStack(spacing: EditorialVinylSpacing.gutterMD) {
                Button(action: onOpenCoverInspect) {
                    EditorialArtworkFrame(
                        artworkKey: track.artworkKey,
                        artworkCache: libraryStore.artworkCache,
                        pixelSize: 120,
                        fillSpace: false
                    )
                    .frame(width: 40, height: 40)
                    .overlay {
                        Rectangle()
                            .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                    }
                    .background(isCoverHovered ? palette.surfaceDim : Color.clear)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hushPointerCursor()
                .onHover { hovering in
                    withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: hovering, reduceMotion: reduceMotion)) {
                        isCoverHovered = hovering
                    }
                }
                .help(l10n.helpOpenCoverInspect)
                .accessibilityLabel("\(l10n.menuOpenCover): \(track.albumTitle)")

                Button(action: onOpenFocusMode) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: EditorialVinylSpacing.gutterXS) {
                            EditorialVermilionMarker(isPlaying: playerStore.isPlaying, size: 6)

                            Text(track.title)
                                .editorialTitleMD()
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }

                        Text("\(track.artist.uppercased()) · \(track.albumTitle.uppercased())")
                            .editorialLabelSM()
                            .foregroundStyle(isMetaHovered ? palette.textPrimary : palette.textMuted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .id(track.id)
                    .transition(EditorialVinylMotion.trackChangeTransition(reduceMotion: reduceMotion))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hushPointerCursor()
                .onHover { hovering in
                    withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: hovering, reduceMotion: reduceMotion)) {
                        isMetaHovered = hovering
                    }
                }
                .help("Open Now Playing: \(track.title) — \(track.artist)")
                .accessibilityLabel("\(track.title), \(track.artist), \(track.albumTitle)")
            }
            .animation(
                EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: reduceMotion),
                value: track.id
            )
            .contextMenu {
                Button(l10n.menuOpenCover, action: onOpenCoverInspect)
                Button(l10n.menuOpenNowPlaying, action: onOpenFocusMode)
                Button(l10n.menuOpenAlbum) {
                    onOpenSleeve(track.albumID)
                }
            }
        } else {
            HStack(spacing: EditorialVinylSpacing.gutterMD) {
                Rectangle()
                    .fill(palette.surfaceDim)
                    .frame(width: 40, height: 40)
                    .overlay {
                        Image(systemName: "opticaldisc")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(palette.textMuted)
                    }
                    .overlay {
                        Rectangle()
                            .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.noRecordCued)
                        .editorialLabelMD()
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    Text(l10n.selectAlbumPrompt)
                        .editorialLabelSM()
                        .foregroundStyle(palette.textMuted)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Isolated Center Transport Controls

@MainActor
private struct EditorialBarTransportCluster: View {
    let playerStore: PlayerStore

    @Environment(\.l10n) private var l10n

    var body: some View {
        let hasTrack = playerStore.currentTrack != nil
        let isPlaying = playerStore.isPlaying
        let canGoPrevious = playerStore.queueStore.canGoPrevious
        let canGoNext = playerStore.queueStore.canGoNext

        ViewThatFits(in: .horizontal) {
            transportCluster(
                hasTrack: hasTrack,
                isPlaying: isPlaying,
                canGoPrevious: canGoPrevious,
                canGoNext: canGoNext,
                showsLabels: true
            )
            transportCluster(
                hasTrack: hasTrack,
                isPlaying: isPlaying,
                canGoPrevious: canGoPrevious,
                canGoNext: canGoNext,
                showsLabels: false
            )
        }
    }

    private func transportCluster(
        hasTrack: Bool,
        isPlaying: Bool,
        canGoPrevious: Bool,
        canGoNext: Bool,
        showsLabels: Bool
    ) -> some View {
        HStack(spacing: EditorialVinylSpacing.gutterXS) {
            EditorialBarTransportButton(
                label: l10n.actionPrev,
                systemImage: "backward.end.fill",
                isPrimary: false,
                isDisabled: !canGoPrevious,
                showsLabel: showsLabels
            ) {
                playerStore.previousTrack()
            }

            EditorialBarTransportButton(
                label: isPlaying ? l10n.actionPause : l10n.actionPlay,
                systemImage: isPlaying ? "pause.fill" : "play.fill",
                isPrimary: hasTrack,
                isDisabled: !hasTrack,
                showsLabel: showsLabels
            ) {
                if hasTrack {
                    playerStore.togglePlayPause()
                }
            }

            EditorialBarTransportButton(
                label: l10n.actionNext,
                systemImage: "forward.end.fill",
                isPrimary: false,
                isDisabled: !canGoNext,
                showsLabel: showsLabels
            ) {
                playerStore.nextTrack()
            }
        }
    }
}

@MainActor
private struct EditorialBarTransportButton: View {
    let label: String
    let systemImage: String
    let isPrimary: Bool
    let isDisabled: Bool
    var showsLabel: Bool = true
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @State private var isHovered: Bool = false

    private var background: Color {
        if isPrimary && !isDisabled {
            return isHovered ? palette.controlFillHover : palette.controlFill
        }
        return (isHovered && !isDisabled) ? palette.surfaceDim : palette.surfaceElevated
    }

    private var foreground: Color {
        (isPrimary && !isDisabled) ? palette.controlOnFill : palette.textPrimary
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: showsLabel ? 6 : 0) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                    .editorialSymbolReplace(reduceMotion: reduceMotion)
                if showsLabel {
                    Text(label)
                        .editorialLabelSM()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, showsLabel ? (isPrimary ? 14 : 10) : 0)
            .frame(minWidth: showsLabel ? nil : 32, minHeight: 32)
            .frame(height: 32)
            .background(background)
            .overlay {
                Rectangle()
                    .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle())
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.36 : 1.0)
        .hushPointerCursor(!isDisabled)
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: hovering, reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - Isolated Trailing Utilities

@MainActor
private struct EditorialBarUtilityButtons: View {
    let playerStore: PlayerStore
    let activeScreen: EditorialVinylScreen
    let onToggleQueue: () -> Void
    let onOpenFocusMode: () -> Void

    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n

    var body: some View {
        let isShuffleOn = playerStore.queueStore.isShuffleEnabled
        let hasTrack = playerStore.currentTrack != nil

        HStack(spacing: EditorialVinylSpacing.gutterSM) {
            Button {
                playerStore.queueStore.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isShuffleOn ? palette.controlOnFill : palette.textPrimary)
                    .frame(width: 30, height: 30)
                    .background(isShuffleOn ? palette.controlFill : Color.clear)
                    .overlay {
                        Rectangle()
                            .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(EditorialTactileButtonStyle())
            .hushPointerCursor()
            .help(l10n.actionShuffle)
            .accessibilityLabel(l10n.actionShuffle)
            .accessibilityAddTraits(isShuffleOn ? .isSelected : [])

            Button(action: onToggleQueue) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(activeScreen == .queue ? palette.controlOnFill : palette.textPrimary)
                    .frame(width: 30, height: 30)
                    .background(activeScreen == .queue ? palette.controlFill : Color.clear)
                    .overlay {
                        Rectangle()
                            .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(EditorialTactileButtonStyle())
            .hushPointerCursor()
            .help("Toggle Queue (⌘U)")
            .accessibilityLabel(l10n.navQueue)
            .accessibilityAddTraits(activeScreen == .queue ? .isSelected : [])

            Button(action: onOpenFocusMode) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 30, height: 30)
                    .overlay {
                        Rectangle()
                            .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(EditorialTactileButtonStyle())
            .disabled(!hasTrack)
            .opacity(hasTrack ? 1.0 : 0.35)
            .hushPointerCursor(hasTrack)
            .help("Open Now Playing (⌘E)")
            .accessibilityLabel(l10n.navNowPlaying)
        }
    }
}

// MARK: - Isolated Volume Cluster

@MainActor
private struct EditorialBarVolumeCluster: View {
    let playerStore: PlayerStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var isVolumePopoverPresented: Bool = false
    @State private var lastNonZeroVolume: Float = 0.85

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

    private var volumePercent: Int {
        Int((min(max(playerStore.volume, 0), 1) * 100).rounded())
    }

    private var volumeHelpText: String {
        if playerStore.isPureModeEnabled && playerStore.volume >= 0.999 {
            return l10n.volumeUnityHelp
        }
        return l10n.digitalVolumeHelp(percent: volumePercent)
    }

    private var isMuted: Bool {
        playerStore.volume <= 0.001
    }

    private func toggleMute() {
        if playerStore.volume > 0.001 {
            lastNonZeroVolume = playerStore.volume
            playerStore.setVolume(0)
        } else {
            playerStore.setVolume(lastNonZeroVolume > 0.05 ? lastNonZeroVolume : 0.85)
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            inlineVolumeControl
            compactVolumeButton
        }
        .onChange(of: playerStore.volume) { _, newValue in
            if newValue > 0.01 {
                lastNonZeroVolume = newValue
            }
        }
    }

    private var inlineVolumeControl: some View {
        HStack(spacing: 6) {
            Button(action: toggleMute) {
                Image(systemName: volumeSymbolName)
                    .font(.system(size: 11, weight: .medium))
                    .editorialSymbolReplace(reduceMotion: reduceMotion)
                    .foregroundStyle(isMuted ? palette.textMuted : palette.textSecondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hushPointerCursor()
            .help(isMuted ? l10n.unmuteLabel : l10n.muteLabel)
            .accessibilityLabel(isMuted ? l10n.unmuteLabel : l10n.muteLabel)

            EditorialVolumeSlider(
                value: playerStore.volume,
                orientation: .horizontal,
                onChange: { playerStore.setVolume($0) }
            )
            .frame(width: 72, height: 24)
            .help(volumeHelpText)
            .accessibilityLabel(l10n.volumeLabel)
            .accessibilityValue("\(volumePercent)%")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var compactVolumeButton: some View {
        Button {
            isVolumePopoverPresented.toggle()
        } label: {
            Image(systemName: volumeSymbolName)
                .font(.system(size: 12, weight: .medium))
                .editorialSymbolReplace(reduceMotion: reduceMotion)
                .foregroundStyle(
                    isVolumePopoverPresented
                        ? palette.controlOnFill
                        : (isMuted ? palette.textMuted : palette.textPrimary)
                )
                .frame(width: 30, height: 30)
                .background(isVolumePopoverPresented ? palette.controlFill : Color.clear)
                .overlay {
                    Rectangle()
                        .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle())
        .hushPointerCursor()
        .help(volumeHelpText)
        .accessibilityLabel(l10n.volumeLabel)
        .accessibilityValue("\(volumePercent)%")
        .popover(isPresented: $isVolumePopoverPresented, arrowEdge: .top) {
            VStack(spacing: EditorialVinylSpacing.gutterSM) {
                Text("\(volumePercent)%")
                    .editorialLabelSM()
                    .foregroundStyle(palette.textPrimary)
                    .monospacedDigit()

                EditorialVolumeSlider(
                    value: playerStore.volume,
                    orientation: .vertical,
                    onChange: { playerStore.setVolume($0) }
                )
                .frame(width: 24, height: 96)
                .help(volumeHelpText)
                .accessibilityLabel(l10n.volumeLabel)
                .accessibilityValue("\(volumePercent)%")

                Button(action: toggleMute) {
                    Image(systemName: volumeSymbolName)
                        .font(.system(size: 12, weight: .medium))
                        .editorialSymbolReplace(reduceMotion: reduceMotion)
                        .foregroundStyle(isMuted ? palette.textMuted : palette.textPrimary)
                        .frame(width: 28, height: 28)
                        .overlay {
                            Rectangle()
                                .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(EditorialTactileButtonStyle())
                .hushPointerCursor()
                .help(isMuted ? l10n.unmuteLabel : l10n.muteLabel)
                .accessibilityLabel(isMuted ? l10n.unmuteLabel : l10n.muteLabel)
            }
            .padding(EditorialVinylSpacing.gutterSM + 4)
            .background(palette.surfaceElevated)
        }
    }
}

// MARK: - Isolated 4Hz Timecode Readout

/// Leaf `TimelineView` reading `playerStore` directly so timer ticks and scrubbing never
/// invalidate the parent bar. Disables `.numericText` animation while `isScrubbing == true`.
@MainActor
private struct EditorialBarTimecodeView: View {
    let playerStore: PlayerStore

    @Environment(\.editorialPalette) private var palette

    var body: some View {
        let track = playerStore.currentTrack
        let hasTrack = track != nil
        let duration = playerStore.duration > 0 ? playerStore.duration : (track?.duration ?? 0)
        let isPlaying = playerStore.isPlaying
        let isScrubbing = playerStore.isScrubbing
        let scrubPreviewTime = playerStore.scrubPreviewTime
        let anchor = playerStore.playbackAnchor

        TimelineView(.animation(minimumInterval: 0.25, paused: !hasTrack || !isPlaying || isScrubbing || duration <= 0)) { _ in
            let elapsed = resolvedTime(
                hasTrack: hasTrack,
                duration: duration,
                isPlaying: isPlaying,
                isScrubbing: isScrubbing,
                scrubPreviewTime: scrubPreviewTime,
                anchor: anchor
            )
            let elapsedText = hasTrack ? EditorialVinylFormatting.formatEditorialDuration(elapsed) : "--:--"
            let totalText = hasTrack ? EditorialVinylFormatting.formatEditorialDuration(duration) : "--:--"

            HStack(spacing: 4) {
                Text(elapsedText)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textPrimary)
                    .monospacedDigit()
                    .editorialNumericTransition(value: elapsedText, isActive: hasTrack && !isScrubbing)
                Text("/")
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                Text(totalText)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                    .monospacedDigit()
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(elapsedText) / \(totalText)")
        }
    }

    private func resolvedTime(
        hasTrack: Bool,
        duration: TimeInterval,
        isPlaying: Bool,
        isScrubbing: Bool,
        scrubPreviewTime: TimeInterval,
        anchor: PlaybackAnchor?
    ) -> TimeInterval {
        guard hasTrack, duration > 0 else { return 0 }
        if isScrubbing {
            return min(max(scrubPreviewTime, 0), duration)
        }
        guard let anchor else { return 0 }
        if anchor.isPlaying && isPlaying {
            let delta = max(0, CACurrentMediaTime() - anchor.hostTime)
            return min(max(anchor.trackTime + delta, 0), duration)
        }
        return min(max(anchor.trackTime, 0), duration)
    }
}

// MARK: - Editorial Volume Slider

@MainActor
private struct EditorialVolumeSlider: View {
    enum Orientation {
        case horizontal
        case vertical
    }

    let value: Float
    let orientation: Orientation
    let onChange: (Float) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @State private var isHovered: Bool = false
    @State private var isDragging: Bool = false

    private var clampedFraction: CGFloat {
        CGFloat(min(max(value, 0), 1))
    }

    var body: some View {
        let isActive = isHovered || isDragging
        let trackThickness: CGFloat = isActive ? 4 : 2

        GeometryReader { geometry in
            let size = geometry.size

            ZStack {
                Color.clear

                if orientation == .horizontal {
                    let trackWidth = max(size.width, 1)
                    let fillWidth = max(0, min(trackWidth, clampedFraction * trackWidth))

                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(palette.borderHairline)
                            .frame(height: trackThickness)

                        Rectangle()
                            .fill(palette.scrubberFill)
                            .frame(width: fillWidth, height: trackThickness)

                        if isActive {
                            Rectangle()
                                .fill(palette.vermilion)
                                .frame(width: 2, height: 10)
                                .offset(x: min(max(fillWidth - 1, 0), max(0, trackWidth - 2)))
                        }
                    }
                    .frame(height: 10)
                } else {
                    let trackHeight = max(size.height, 1)
                    let fillHeight = max(0, min(trackHeight, clampedFraction * trackHeight))

                    ZStack(alignment: .bottom) {
                        Rectangle()
                            .fill(palette.borderHairline)
                            .frame(width: trackThickness)

                        Rectangle()
                            .fill(palette.scrubberFill)
                            .frame(width: trackThickness, height: fillHeight)

                        if isActive {
                            Rectangle()
                                .fill(palette.vermilion)
                                .frame(width: 10, height: 2)
                                .offset(y: -min(max(fillHeight - 1, 0), max(0, trackHeight - 2)))
                        }
                    }
                    .frame(width: 10)
                }
            }
            .contentShape(Rectangle())
            .hushPointerCursor()
            .onHover { hovering in
                withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: hovering, reduceMotion: reduceMotion)) {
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
        }
        .accessibilityAdjustableAction { direction in
            let step: Float = 0.05
            switch direction {
            case .increment:
                onChange(min(1, value + step))
            case .decrement:
                onChange(max(0, value - step))
            @unknown default:
                break
            }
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
