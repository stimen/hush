import QuartzCore
import SwiftUI

/// Persistent full-width global bottom player bar (`60pt`) for the Editorial Vinyl macOS shell.
/// Visible across `Archive`, `Album`, `Lyrics`, and `Queue` (hidden in full-screen `Now Playing` / Focus).
/// Features a hover-thickening precision scrubber along its top edge, horizontal track/artist info,
/// mechanical `PREV / PAUSE / NEXT` controls, live tabular timecode, and quick `NOW PLAYING` / `QUEUE` triggers.
@MainActor
public struct EditorialGlobalPlayerBar: View {
    public let playerStore: PlayerStore
    public let libraryStore: LibraryStore
    public let activeScreen: EditorialVinylScreen
    public let onOpenFocusMode: () -> Void
    public let onOpenSleeve: (String) -> Void
    public let onToggleQueue: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var isMetaHovered: Bool = false

    public init(
        playerStore: PlayerStore,
        libraryStore: LibraryStore,
        activeScreen: EditorialVinylScreen,
        onOpenFocusMode: @escaping () -> Void,
        onOpenSleeve: @escaping (String) -> Void,
        onToggleQueue: @escaping () -> Void
    ) {
        self.playerStore = playerStore
        self.libraryStore = libraryStore
        self.activeScreen = activeScreen
        self.onOpenFocusMode = onOpenFocusMode
        self.onOpenSleeve = onOpenSleeve
        self.onToggleQueue = onToggleQueue
    }

    private var effectiveDuration: TimeInterval {
        if playerStore.duration > 0 {
            return playerStore.duration
        }
        return playerStore.currentTrack?.duration ?? 0
    }

    public var body: some View {
        let track = playerStore.currentTrack
        let duration = effectiveDuration

        VStack(spacing: 0) {
            // Top-edge interactive scrubber (`2pt` resting -> `4pt` hover)
            ZStack(alignment: .top) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(height: EditorialVinylSpacing.borderPrimary)

                EditorialThinScrubberView(
                    anchor: playerStore.playbackAnchor,
                    duration: duration,
                    isPlaying: playerStore.isPlaying,
                    isScrubbing: playerStore.isScrubbing,
                    scrubPreviewTime: playerStore.scrubPreviewTime,
                    isEnabled: track != nil && duration > 0,
                    alignment: .top,
                    onBeginScrubbing: { playerStore.beginScrubbing(to: $0) },
                    onUpdateScrubbing: { playerStore.updateScrubbing(to: $0) },
                    onEndScrubbing: { playerStore.endScrubbing(at: $0) }
                )
            }
            .frame(height: 2, alignment: .top)
            .zIndex(2)

            HStack(spacing: EditorialVinylSpacing.gutterMD) {
                // Left: Mini cover + horizontal track title & uppercase artist
                trackIdentityCluster(track: track)
                    .frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)

                // Center: Mechanical transport buttons (ViewThatFits: full labeled -> icon-only)
                transportControls(hasTrack: track != nil)
                    .layoutPriority(1)

                // Right: Live tabular timecode + quick utilities
                trailingStatusCluster(track: track, duration: duration)
                    .frame(minWidth: 150, maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, EditorialVinylSpacing.gutterLG)
            .frame(height: EditorialVinylSpacing.globalBarHeight - 2)
            .background {
                palette.surfaceElevated
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if track != nil {
                            onOpenFocusMode()
                        }
                    }
            }
            .hushPointerCursor(track != nil)
        }
        .frame(height: EditorialVinylSpacing.globalBarHeight)
        .frame(maxWidth: .infinity)
        .background(palette.surfaceElevated)
    }

    // MARK: - Left Track Identity

    @ViewBuilder
    private func trackIdentityCluster(track: Track?) -> some View {
        if let track {
            Button {
                onOpenFocusMode()
            } label: {
                HStack(spacing: EditorialVinylSpacing.gutterMD) {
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
                            .foregroundStyle(
                                isMetaHovered
                                    ? palette.textPrimary
                                    : palette.textMuted
                            )
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .id(track.id)
                    .transition(EditorialVinylMotion.trackChangeTransition(reduceMotion: reduceMotion))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hushPointerCursor()
            .onHover { hovering in
                withAnimation(EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: reduceMotion)) {
                    isMetaHovered = hovering
                }
            }
            .animation(
                EditorialVinylMotion.animation(EditorialVinylMotion.surfaceEnter, reduceMotion: reduceMotion),
                value: track.id
            )
            .help("Open Now Playing: \(track.title) — \(track.artist)")
            .contextMenu {
                Button("Open Now Playing", action: onOpenFocusMode)
                Button("Open Album") {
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
        }
    }

    // MARK: - Center Transport Controls (ViewThatFits: Full -> Icon-Only)

    private func transportControls(hasTrack: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            transportCluster(hasTrack: hasTrack, showsLabels: true)
            transportCluster(hasTrack: hasTrack, showsLabels: false)
        }
    }

    private func transportCluster(hasTrack: Bool, showsLabels: Bool) -> some View {
        HStack(spacing: EditorialVinylSpacing.gutterXS) {
            EditorialBarTransportButton(
                label: l10n.actionPrev,
                systemImage: "backward.end.fill",
                isPrimary: false,
                isDisabled: !playerStore.queueStore.canGoPrevious,
                showsLabel: showsLabels
            ) {
                playerStore.previousTrack()
            }

            EditorialBarTransportButton(
                label: playerStore.isPlaying ? l10n.actionPause : l10n.actionPlay,
                systemImage: playerStore.isPlaying ? "pause.fill" : "play.fill",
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
                isDisabled: !playerStore.queueStore.canGoNext,
                showsLabel: showsLabels
            ) {
                playerStore.nextTrack()
            }
        }
    }

    // MARK: - Trailing Timecode & Utilities

    private func trailingStatusCluster(track: Track?, duration: TimeInterval) -> some View {
        let isShuffleOn = playerStore.queueStore.isShuffleEnabled

        return HStack(spacing: EditorialVinylSpacing.gutterSM) {
            EditorialBarTimecodeView(
                anchor: playerStore.playbackAnchor,
                duration: duration,
                isPlaying: playerStore.isPlaying,
                isScrubbing: playerStore.isScrubbing,
                scrubPreviewTime: playerStore.scrubPreviewTime,
                hasTrack: track != nil
            )

            Button {
                playerStore.queueStore.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(
                        isShuffleOn
                            ? palette.controlOnFill
                            : palette.textPrimary
                    )
                    .frame(width: 30, height: 30)
                    .background(
                        isShuffleOn
                            ? palette.controlFill
                            : Color.clear
                    )
                    .overlay {
                        Rectangle()
                            .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.96))
            .hushPointerCursor()
            .help(l10n.actionShuffle)
            .accessibilityLabel(l10n.actionShuffle)

            Button(action: onToggleQueue) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(
                        activeScreen == .queue
                            ? palette.controlOnFill
                            : palette.textPrimary
                    )
                    .frame(width: 30, height: 30)
                    .background(
                        activeScreen == .queue
                            ? palette.controlFill
                            : Color.clear
                    )
                    .overlay {
                        Rectangle()
                            .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.96))
            .hushPointerCursor()
            .help("Toggle Queue (⌘U)")
            .accessibilityLabel("Queue")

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
            .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.96))
            .disabled(track == nil)
            .opacity(track == nil ? 0.35 : 1.0)
            .hushPointerCursor(track != nil)
            .help("Open Now Playing (⌘E)")
            .accessibilityLabel("Now Playing")
        }
    }
}

// MARK: - Bar Subviews

@MainActor
private struct EditorialBarTransportButton: View {
    let label: String
    let systemImage: String
    let isPrimary: Bool
    let isDisabled: Bool
    var showsLabel: Bool = true
    let action: () -> Void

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
        .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.97))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.36 : 1.0)
        .hushPointerCursor(!isDisabled)
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.stateChange) {
                isHovered = hovering
            }
        }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Isolated 4Hz timecode readout for the global bar so parent views never redraw continuously.
@MainActor
private struct EditorialBarTimecodeView: View {
    let anchor: PlaybackAnchor?
    let duration: TimeInterval
    let isPlaying: Bool
    let isScrubbing: Bool
    let scrubPreviewTime: TimeInterval
    let hasTrack: Bool

    @Environment(\.editorialPalette) private var palette

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !hasTrack || !isPlaying || isScrubbing || duration <= 0)) { _ in
            let elapsed = resolvedTime()
            let elapsedText = EditorialVinylFormatting.formatEditorialDuration(elapsed)
            let totalText = EditorialVinylFormatting.formatEditorialDuration(duration)

            HStack(spacing: 4) {
                Text(hasTrack ? elapsedText : "--:--")
                    .editorialLabelSM()
                    .foregroundStyle(palette.textPrimary)
                    .monospacedDigit()
                Text("/")
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                Text(hasTrack ? totalText : "--:--")
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                    .monospacedDigit()
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func resolvedTime() -> TimeInterval {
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
