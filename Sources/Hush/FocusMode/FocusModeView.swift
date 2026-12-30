import AppKit
import QuartzCore
import SwiftUI

/// Full-window immersive Focus Mode view implementing Quiet Room v2 Section 3.5 & Section 4.
/// Stage 1 MVP scope: atmospheric gradient, matched-geometry artwork crossfade,
/// 4-second idle fade, Queue toggle, transport & volume controls, and one-time hint.
@MainActor
public struct FocusModeView: View {
    public let focusStore: FocusModeStore
    public let playerStore: PlayerStore
    public let lyricsStore: LyricsStore
    public let artworkCache: ArtworkCache
    public let isQueueVisible: Bool
    public let isArtworkHidden: Bool
    public let isFullScreen: Bool
    public let onDismiss: () -> Void
    public let onToggleLyrics: () -> Void
    public let onToggleQueue: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isArtworkHovered: Bool = false
    @State private var isAudioPathPopoverPresented: Bool = false
    @State private var isFormatCapsuleHovered: Bool = false
    @State private var rhythmPulseToken: Int = 0
    @State private var parallaxSignal = FocusParallaxSignal()

    public init(
        focusStore: FocusModeStore,
        playerStore: PlayerStore,
        lyricsStore: LyricsStore,
        artworkCache: ArtworkCache,
        isQueueVisible: Bool,
        isArtworkHidden: Bool = false,
        isFullScreen: Bool = false,
        onDismiss: @escaping () -> Void,
        onToggleLyrics: @escaping () -> Void,
        onToggleQueue: @escaping () -> Void
    ) {
        self.focusStore = focusStore
        self.playerStore = playerStore
        self.lyricsStore = lyricsStore
        self.artworkCache = artworkCache
        self.isQueueVisible = isQueueVisible
        self.isArtworkHidden = isArtworkHidden
        self.isFullScreen = isFullScreen
        self.onDismiss = onDismiss
        self.onToggleLyrics = onToggleLyrics
        self.onToggleQueue = onToggleQueue
    }

    public var body: some View {
        let idleFadeAnimation = HushMotion.animation(
            focusStore.isIdle
                ? HushMotion.easeAmbient(duration: HushMotion.idleFadeOut)
                : .easeOut(duration: HushMotion.idleFadeIn),
            reduceMotion: reduceMotion
        )
        let queueShiftAnimation = HushMotion.animation(
            HushMotion.easeSettle(duration: HushMotion.queueEnter),
            reduceMotion: reduceMotion
        )
        let lyricsLayoutAnimation = HushMotion.animation(
            HushMotion.easeSettle(duration: HushMotion.lyricsShift),
            reduceMotion: reduceMotion
        )
        let isParallaxActive = playerStore.isPlaying && !reduceMotion && !focusStore.isIdle
        let showLyrics = lyricsStore.isLyricsVisible

        ZStack {
            AmbientGradientView(
                palette: focusStore.palette,
                isPlaying: playerStore.isPlaying,
                pulseToken: rhythmPulseToken,
                parallaxSource: parallaxSignal
            )

            FocusPointerActivityMonitor(
                onActivity: {
                    focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                },
                onPointerNormalized: { normalized in
                    // Updates non-observable signal directly: zero SwiftUI tree rebuilds on mouse move,
                    // and never calls registerUserActivity so Idle Fade is completely unaffected.
                    parallaxSignal.updateTarget(normalized)
                }
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)

            GeometryReader { geometry in
                let centeredCoverSize = min(max(geometry.size.height * 0.46, 280), 480)
                let leftColumnWidth = max(300, geometry.size.width * 0.42)
                let lyricsCoverSize = min(
                    min(max(geometry.size.height * 0.38, 220), 360),
                    max(200, leftColumnWidth - 72)
                )
                let coverSize = showLyrics ? lyricsCoverSize : centeredCoverSize
                let progressMaxWidth: CGFloat = showLyrics ? min(340, max(240, leftColumnWidth - 72)) : 440

                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        Spacer(minLength: 88)

                        FocusCoverParallaxWrapper(
                            parallaxSource: parallaxSignal,
                            isActive: isParallaxActive,
                            reduceMotion: reduceMotion
                        ) {
                            focusArtwork(size: coverSize)
                        }
                        .frame(width: coverSize, height: coverSize)
                        .reportFocusArtworkAnchor(
                            id: FocusArtworkAnchorID.focusCenter,
                            cornerRadius: ArtworkSizeTier.focus.cornerRadius
                        )
                        .opacity(isArtworkHidden ? 0 : 1)

                        FocusTrackMetadataView(track: playerStore.currentTrack)
                            .padding(.top, showLyrics ? 22 : 28)

                        SmoothProgressBar(
                            playerStore: playerStore,
                            style: .focusMode(isIdle: focusStore.isIdle)
                        )
                        .frame(maxWidth: progressMaxWidth)
                        .padding(.top, showLyrics ? 20 : 24)

                        transportControls
                            .padding(.top, showLyrics ? 16 : 20)
                            .opacity(focusStore.isIdle ? 0 : 1)
                            .allowsHitTesting(!focusStore.isIdle)
                            .animation(idleFadeAnimation, value: focusStore.isIdle)

                        FocusMinimalVolumeSlider(
                            volume: playerStore.volume,
                            onVolumeChange: { value in
                                focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                                playerStore.setVolume(value)
                            }
                        )
                        .padding(.top, 14)
                        .opacity(focusStore.isIdle ? 0 : 1)
                        .allowsHitTesting(!focusStore.isIdle)
                        .animation(idleFadeAnimation, value: focusStore.isIdle)

                        Spacer(minLength: 36)
                    }
                    .frame(
                        width: showLyrics ? leftColumnWidth : geometry.size.width,
                        height: geometry.size.height
                    )
                    .padding(.horizontal, showLyrics ? 24 : 28)

                    if showLyrics {
                        FocusLyricsView(
                            lyricsStore: lyricsStore,
                            playerStore: playerStore,
                            focusStore: focusStore
                        )
                        .padding(.top, isFullScreen ? 68 : 84)
                        .padding(.bottom, 24)
                        .padding(.leading, 16)
                        .padding(.trailing, 36)
                        .frame(
                            width: max(280, geometry.size.width - leftColumnWidth),
                            height: geometry.size.height,
                            alignment: .leading
                        )
                        .transition(
                            .opacity.animation(
                                reduceMotion
                                    ? .easeOut(duration: HushMotion.reduceMotionFade)
                                    : .easeOut(duration: HushMotion.lyricsFadeIn).delay(HushMotion.lyricsAppearDelay)
                            )
                        )
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
                .offset(x: (isQueueVisible && !showLyrics && !reduceMotion) ? -110 : 0)
                .animation(queueShiftAnimation, value: isQueueVisible)
                .animation(lyricsLayoutAnimation, value: showLyrics)
            }

            VStack(spacing: 0) {
                topBar
                    .opacity((focusStore.isIdle && !isAudioPathPopoverPresented) ? 0 : 1)
                    .allowsHitTesting(!focusStore.isIdle || isAudioPathPopoverPresented)
                    .animation(idleFadeAnimation, value: focusStore.isIdle)

                Spacer()

                if focusStore.showFirstTimeHint && !focusStore.isIdle {
                    Text("Space to pause · Esc to return")
                        .font(.system(size: 12, weight: .regular, design: .default))
                        .foregroundStyle(HushColors.textTertiary)
                        .padding(.bottom, 18)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
        }
        .onChange(of: playerStore.currentTrack?.id) { _, _ in
            focusStore.handleTrackChange(
                playerStore.currentTrack,
                artworkCache: artworkCache,
                reduceMotion: reduceMotion
            )
        }
        .onChange(of: playerStore.isPlaying) { _, playing in
            focusStore.handlePlaybackStateChange(isPlaying: playing)
        }
        .onChange(of: isAudioPathPopoverPresented) { _, presented in
            if presented {
                focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
            }
        }
        .onChange(of: focusStore.isIdle) { _, idle in
            if idle && isAudioPathPopoverPresented {
                focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
            }
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        ZStack {
            HStack(spacing: 12) {
                Button {
                    focusStore.dismissFirstTimeHint()
                    onDismiss()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Library")
                    }
                }
                .buttonStyle(HushGhostButtonStyle())
                .help("Return to Library (Esc)")

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                        onToggleLyrics()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "quote.bubble")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Lyrics")
                        }
                    }
                    .buttonStyle(
                        FocusQueueButtonStyle(isSelected: lyricsStore.isLyricsVisible)
                    )
                    .help("Toggle Lyrics (⌘L)")

                    Button {
                        focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                        onToggleQueue()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "list.bullet")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Queue")
                        }
                    }
                    .buttonStyle(
                        FocusQueueButtonStyle(isSelected: isQueueVisible)
                    )
                    .help("Toggle Queue (⌘U)")
                }
            }

            if let track = playerStore.currentTrack {
                formatCapsule(
                    text: playerStore.audioDiagnostics.sourceFormat?.shortSummary
                        ?? track.format.focusModeBadge
                )
            }
        }
        .frame(height: HushLayout.toolbarHeight)
        .padding(.top, isFullScreen ? 12 : 28)
        .padding(.horizontal, 28)
    }

    private func formatCapsule(text: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: HushLayout.badgeCornerRadius, style: .continuous)
        let dotColor = formatStatusDotColor

        return Button {
            focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
            isAudioPathPopoverPresented.toggle()
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5, height: 5)

                Text(text)
                    .hushMonoTech()
                    .foregroundStyle(
                        isAudioPathPopoverPresented || isFormatCapsuleHovered
                            ? HushColors.textPrimary
                            : HushColors.textSecondary
                    )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background {
                shape.fill(
                    isAudioPathPopoverPresented
                        ? Color.white.opacity(0.11)
                        : (isFormatCapsuleHovered ? Color.white.opacity(0.09) : Color.white.opacity(0.06))
                )
            }
            .overlay {
                shape.strokeBorder(HushColors.borderHairline, lineWidth: 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .hushPointerCursor()
        .onHover { hovering in
            withAnimation(.easeOut(duration: HushMotion.hover)) {
                isFormatCapsuleHovered = hovering
            }
        }
        .help("Inspect audio signal path & output device")
        .accessibilityLabel("Audio path: \(text), \(playerStore.audioDiagnostics.status.badgeLabel)")
        .popover(isPresented: $isAudioPathPopoverPresented, arrowEdge: .bottom) {
            AudioPathPopoverView(playerStore: playerStore)
        }
    }

    private var formatStatusDotColor: Color {
        if playerStore.isSelectedDeviceDisconnected || playerStore.audioDiagnostics.status == .resampling {
            return HushColors.statusWarning
        }
        switch playerStore.audioDiagnostics.status {
        case .bitPerfect, .pure:
            return HushColors.accentPrimary
        case .dspActive:
            return HushColors.accentPrimary
        case .shared, .inactive:
            return HushColors.textTertiary
        case .resampling:
            return HushColors.statusWarning
        }
    }

    // MARK: - Centerpiece Artwork

    private func focusArtwork(size: CGFloat) -> some View {
        let cornerRadius = ArtworkSizeTier.focus.cornerRadius
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        return Button {
            rhythmPulseToken += 1
        } label: {
            ZStack {
                HushColors.artworkPlaceholder
                Image(systemName: "opticaldisc")
                    .font(.system(size: max(24, min(48, size * 0.14)), weight: .light))
                    .foregroundStyle(HushColors.textTertiary.opacity(0.28))

                if let previous = focusStore.previousArtworkImage {
                    Image(nsImage: previous)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size, height: size)
                        .clipped()
                }

                if let current = focusStore.displayedArtworkImage {
                    Image(nsImage: current)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size, height: size)
                        .clipped()
                        .opacity(focusStore.crossfadeOpacity)
                }
            }
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay {
                FocusLiquidGlassRimOverlay(
                    cornerRadius: cornerRadius,
                    palette: focusStore.palette,
                    isHovered: isArtworkHovered
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(
            FocusArtworkButtonStyle(
                palette: focusStore.palette,
                isHovered: isArtworkHovered,
                reduceMotion: reduceMotion
            )
        )
        .frame(width: size, height: size)
        .onHover { hovering in
            if reduceMotion {
                isArtworkHovered = hovering
            } else {
                withAnimation(.easeOut(duration: HushMotion.hover)) {
                    isArtworkHovered = hovering
                }
            }
        }
        .hushPointerCursor(!isArtworkHidden)
        .accessibilityLabel("Pulse ambient gas")
    }

    // MARK: - Transport Controls

    private var transportControls: some View {
        let isShuffle = playerStore.queueStore.isShuffleEnabled
        let endBehavior = playerStore.queueStore.endBehavior
        let isRepeatActive = endBehavior == .repeatSource

        return HStack(spacing: 24) {
            Button {
                focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                playerStore.queueStore.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isShuffle ? HushColors.accentPrimary : HushColors.textSecondary)
            }
            .buttonStyle(FocusTransportIconButtonStyle())
            .help(isShuffle ? "Shuffle On" : "Shuffle Off")
            .accessibilityLabel("Shuffle")

            Button {
                focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                playerStore.previousTrack()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(HushColors.textPrimary)
            }
            .buttonStyle(FocusTransportIconButtonStyle())
            .disabled(!playerStore.queueStore.canGoPrevious)
            .accessibilityLabel("Previous Track")

            Button {
                focusStore.dismissFirstTimeHint()
                focusStore.registerUserActivity(isPlaying: !playerStore.isPlaying)
                playerStore.togglePlayPause()
            } label: {
                Image(systemName: playerStore.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .offset(x: playerStore.isPlaying ? 0 : 1)
            }
            .buttonStyle(FocusPlayButtonStyle())
            .disabled(playerStore.currentTrack == nil)
            .accessibilityLabel(playerStore.isPlaying ? "Pause" : "Play")

            Button {
                focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                playerStore.nextTrack()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(HushColors.textPrimary)
            }
            .buttonStyle(FocusTransportIconButtonStyle())
            .disabled(!playerStore.queueStore.canGoNext)
            .accessibilityLabel("Next Track")

            Button {
                focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                let nextBehavior = nextEndBehavior(after: endBehavior)
                playerStore.setEndBehavior(nextBehavior)
            } label: {
                Image(systemName: endBehavior == .nextAlbum ? "repeat.circle" : "repeat")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isRepeatActive ? HushColors.accentPrimary : HushColors.textSecondary)
            }
            .buttonStyle(FocusTransportIconButtonStyle())
            .help("When queue ends: \(endBehavior.label)")
            .accessibilityLabel("Repeat Mode: \(endBehavior.label)")
        }
    }

    private func nextEndBehavior(after current: QueueEndBehavior) -> QueueEndBehavior {
        switch current {
        case .stop:
            return .repeatSource
        case .repeatSource:
            return .nextAlbum
        case .nextAlbum:
            return .stop
        }
    }
}

// MARK: - Track Metadata (Fixed-Height Container + 90ms/130ms Title Swap)

@MainActor
private struct FocusTrackMetadataView: View {
    let track: Track?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayedTrackID: String?
    @State private var displayedTitle: String = ""
    @State private var displayedSubtitle: String = ""
    @State private var textOpacity: Double = 1.0
    @State private var swapTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 6) {
            Text(displayedTitle.isEmpty ? "Not Playing" : displayedTitle)
                .hushFocusTitle()
                .foregroundStyle(HushColors.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 560)

            if !displayedSubtitle.isEmpty {
                Text(displayedSubtitle)
                    .font(.system(size: 15, weight: .regular, design: .default))
                    .foregroundStyle(HushColors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 520)
            }
        }
        .opacity(textOpacity)
        .frame(height: 68, alignment: .top)
        .onAppear {
            applyTrackImmediately(track)
        }
        .onChange(of: track?.id) { _, _ in
            animateTrackSwap(to: track)
        }
        .onDisappear {
            swapTask?.cancel()
            swapTask = nil
        }
    }

    private func applyTrackImmediately(_ track: Track?) {
        displayedTrackID = track?.id
        displayedTitle = track?.title ?? ""
        displayedSubtitle = subtitleText(for: track)
        textOpacity = 1.0
    }

    private func animateTrackSwap(to newTrack: Track?) {
        guard newTrack?.id != displayedTrackID else { return }
        swapTask?.cancel()
        swapTask = nil

        if reduceMotion {
            applyTrackImmediately(newTrack)
            return
        }

        withAnimation(.easeOut(duration: HushMotion.focusTrackTitleFadeOut)) {
            textOpacity = 0.0
        }

        let targetID = newTrack?.id
        let targetTitle = newTrack?.title ?? ""
        let targetSubtitle = subtitleText(for: newTrack)

        swapTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(HushMotion.focusTrackTitleFadeOut))
            guard !Task.isCancelled else { return }
            displayedTrackID = targetID
            displayedTitle = targetTitle
            displayedSubtitle = targetSubtitle
            withAnimation(.easeOut(duration: HushMotion.focusTrackTitleFadeIn)) {
                textOpacity = 1.0
            }
            swapTask = nil
        }
    }

    private func subtitleText(for track: Track?) -> String {
        guard let track else { return "" }
        if track.albumTitle.isEmpty {
            return track.artist
        }
        return "\(track.artist) · \(track.albumTitle)"
    }
}

// MARK: - Minimal Volume Slider (160px)

@MainActor
private struct FocusMinimalVolumeSlider: View {
    let volume: Float
    let onVolumeChange: (Float) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false
    @State private var isDragging: Bool = false

    private let sliderWidth: CGFloat = 160
    private let hitHeight: CGFloat = 20

    var body: some View {
        let fraction = CGFloat(min(max(volume, 0), 1))
        let isActive = isHovered || isDragging
        let trackHeight: CGFloat = isActive ? 4 : 3
        let thumbSize: CGFloat = 10
        let clampedThumbX = min(
            max(fraction * sliderWidth, thumbSize * 0.5),
            sliderWidth - thumbSize * 0.5
        )
        let hoverAnimation = HushMotion.animation(
            .easeOut(duration: HushMotion.progressHover),
            reduceMotion: reduceMotion
        )

        ZStack(alignment: .leading) {
            Color.clear
                .frame(width: sliderWidth, height: hitHeight)

            Capsule(style: .continuous)
                .fill(HushColors.borderStrong)
                .frame(width: sliderWidth, height: trackHeight)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(isActive ? HushColors.accentPrimary : HushColors.textPrimary.opacity(0.68))
                        .scaleEffect(x: fraction, y: 1, anchor: .leading)
                }
                .clipShape(Capsule(style: .continuous))

            if isActive {
                Circle()
                    .fill(HushColors.textPrimary)
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: .black.opacity(0.45), radius: 2, x: 0, y: 1)
                    .position(x: clampedThumbX, y: hitHeight * 0.5)
            }
        }
        .frame(width: sliderWidth, height: hitHeight)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(hoverAnimation) {
                isHovered = hovering
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    isDragging = true
                    let ratio = Float(min(max(value.location.x / sliderWidth, 0), 1))
                    onVolumeChange(ratio)
                }
                .onEnded { value in
                    let ratio = Float(min(max(value.location.x / sliderWidth, 0), 1))
                    isDragging = false
                    onVolumeChange(ratio)
                }
        )
        .animation(hoverAnimation, value: isActive)
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((volume * 100).rounded())) percent")
    }
}

// MARK: - Button Styles

@MainActor
private struct FocusPlayButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let pressScale: CGFloat = (isEnabled && configuration.isPressed && !reduceMotion) ? 0.94 : 1.0
        let fill: Color = configuration.isPressed
            ? Color.white.opacity(0.18)
            : (isHovered ? Color.white.opacity(0.14) : HushColors.focusPlayFill)

        configuration.label
            .frame(width: 52, height: 52)
            .background(
                Circle()
                    .fill(fill)
            )
            .overlay {
                Circle()
                    .strokeBorder(HushColors.borderHairline, lineWidth: 1)
            }
            .contentShape(Circle())
            .scaleEffect(pressScale)
            .opacity(isEnabled ? 1.0 : 0.35)
            .onHover { hovering in
                guard isEnabled else {
                    isHovered = false
                    return
                }
                withAnimation(.easeOut(duration: HushMotion.hover)) {
                    isHovered = hovering
                }
            }
            .animation(
                reduceMotion ? .easeOut(duration: HushMotion.reduceMotionFade) : .easeOut(duration: HushMotion.playPauseIcon),
                value: configuration.isPressed
            )
    }
}

@MainActor
private struct FocusTransportIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let pressScale: CGFloat = (isEnabled && configuration.isPressed && !reduceMotion) ? 0.94 : 1.0
        let bg: Color = configuration.isPressed
            ? Color.white.opacity(0.10)
            : (isHovered ? Color.white.opacity(0.06) : .clear)

        configuration.label
            .frame(width: 36, height: 36)
            .background(Circle().fill(bg))
            .contentShape(Circle())
            .scaleEffect(pressScale)
            .opacity(isEnabled ? 1.0 : 0.35)
            .onHover { hovering in
                guard isEnabled else {
                    isHovered = false
                    return
                }
                withAnimation(.easeOut(duration: HushMotion.hover)) {
                    isHovered = hovering
                }
            }
            .animation(
                reduceMotion ? .easeOut(duration: HushMotion.reduceMotionFade) : .easeOut(duration: HushMotion.playPauseIcon),
                value: configuration.isPressed
            )
    }
}

@MainActor
private struct FocusQueueButtonStyle: ButtonStyle {
    let isSelected: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)
        let bg: Color = {
            if isSelected {
                return HushColors.accentSubtleBg
            }
            if configuration.isPressed {
                return HushColors.bgSurfacePressed
            }
            if isHovered {
                return HushColors.bgSurfaceHover
            }
            return .clear
        }()

        configuration.label
            .hushUIBodyMedium()
            .foregroundStyle(isSelected ? HushColors.accentPrimary : HushColors.textPrimary)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(shape.fill(bg))
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1.0)
            .onHover { hovering in
                withAnimation(.easeOut(duration: HushMotion.hover)) {
                    isHovered = hovering
                }
            }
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

// MARK: - Pointer Activity Monitor (Filters Micro-Jitter < 4px)

@MainActor
private struct FocusPointerActivityMonitor: NSViewRepresentable {
    let onActivity: () -> Void
    let onPointerNormalized: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onActivity: onActivity,
            onPointerNormalized: onPointerNormalized
        )
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.onActivity = onActivity
        context.coordinator.onPointerNormalized = onPointerNormalized
        context.coordinator.installMonitor()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onActivity = onActivity
        context.coordinator.onPointerNormalized = onPointerNormalized
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    @MainActor
    final class Coordinator {
        var onActivity: () -> Void
        var onPointerNormalized: (CGPoint) -> Void
        private var monitor: Any?
        private var lastMouseLocation: NSPoint?

        init(
            onActivity: @escaping () -> Void,
            onPointerNormalized: @escaping (CGPoint) -> Void
        ) {
            self.onActivity = onActivity
            self.onPointerNormalized = onPointerNormalized
        }

        func installMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.mouseMoved, .mouseExited, .rightMouseDown, .scrollWheel]
            ) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handle(event: event)
                }
                return event
            }
        }

        func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func handle(event: NSEvent) {
            switch event.type {
            case .mouseMoved:
                let location = event.locationInWindow
                if let contentBounds = event.window?.contentView?.bounds,
                   contentBounds.width > 1,
                   contentBounds.height > 1
                {
                    let nx = min(max(((location.x / contentBounds.width) * 2.0) - 1.0, -1.0), 1.0)
                    let ny = min(max(-(((location.y / contentBounds.height) * 2.0) - 1.0), -1.0), 1.0)
                    onPointerNormalized(CGPoint(x: nx, y: ny))
                }

                if let last = lastMouseLocation {
                    let distance = hypot(location.x - last.x, location.y - last.y)
                    guard distance >= 4.0 else { return }
                }
                lastMouseLocation = location
                onActivity()

            case .mouseExited:
                onPointerNormalized(.zero)

            case .rightMouseDown, .scrollWheel:
                onActivity()

            default:
                break
            }
        }
    }
}

/// Tactile button style for the centerpiece Focus Mode artwork:
/// - Instant press compression (`scale 0.985`, `-0.03` brightness in 16 ms)
/// - Quiet critically-damped spring on release (no bounce, no layout shift)
/// - Subtle hover lift (`scale 1.008`), soft palette-tinted ambient edge glow, & deep grounding shadow
/// - Reduce Motion: instant brightness/border state with no scale or spring
@MainActor
private struct FocusArtworkButtonStyle: ButtonStyle {
    let palette: AmbientPalette
    let isHovered: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        let scale: CGFloat = {
            guard !reduceMotion else { return 1.0 }
            if configuration.isPressed { return 0.985 }
            if isHovered { return 1.008 }
            return 1.0
        }()
        let brightnessDelta: Double = {
            if configuration.isPressed { return -0.03 }
            if isHovered { return 0.015 }
            return 0.0
        }()
        let ambientGlowColor = palette.primary.glassTintColor(
            lightness: 0.48,
            saturationScale: 0.90
        )

        configuration.label
            .brightness(brightnessDelta)
            // Quiet palette-tinted outer edge glow (lifts dark covers softly without shouting on light covers)
            .shadow(
                color: ambientGlowColor.opacity(isHovered && !configuration.isPressed ? 0.24 : 0.16),
                radius: isHovered && !configuration.isPressed ? 24 : 18,
                x: 0,
                y: 0
            )
            // Canonical Quiet Room two-layer Focus grounding shadow
            .shadow(
                color: .black.opacity(isHovered && !configuration.isPressed ? 0.50 : 0.45),
                radius: isHovered && !configuration.isPressed ? 12 : 10,
                x: 0,
                y: isHovered && !configuration.isPressed ? 10 : 8
            )
            .shadow(
                color: .black.opacity(isHovered && !configuration.isPressed ? 0.78 : 0.72),
                radius: isHovered && !configuration.isPressed ? 34 : 28,
                x: 0,
                y: isHovered && !configuration.isPressed ? 28 : 24
            )
            .scaleEffect(scale)
            .animation(
                reduceMotion
                    ? nil
                    : (configuration.isPressed
                       ? .linear(duration: 0.016)
                       : HushMotion.tactileReleaseSpring),
                value: configuration.isPressed
            )
            .animation(
                reduceMotion ? nil : .easeOut(duration: HushMotion.hover),
                value: isHovered
            )
            .animation(
                reduceMotion
                    ? .easeOut(duration: HushMotion.reduceMotionGradient)
                    : HushMotion.easeAmbient(duration: HushMotion.gradientTransition),
                value: palette
            )
    }
}

/// Quiet perimeter-only Liquid Glass sheen for the opaque Focus Mode artwork:
/// - Single 1px optical hairline with soft top catchlight & subtle bottom density (no stacked rings)
/// - Artwork stays 100% opaque and sharp; zero extra `TimelineView` overhead
@MainActor
private struct FocusLiquidGlassRimOverlay: View {
    let cornerRadius: CGFloat
    let palette: AmbientPalette
    let isHovered: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let primaryTint = palette.primary.glassTintColor(lightness: 0.60, saturationScale: 0.80)
        let topSheen = isHovered ? 0.24 : 0.18

        shape
            .strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(topSheen), location: 0.0),
                        .init(color: primaryTint.opacity(topSheen * 0.72), location: 0.28),
                        .init(color: Color.white.opacity(0.05), location: 0.65),
                        .init(color: Color.black.opacity(0.28), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1.0
            )
            .allowsHitTesting(false)
            .animation(
                reduceMotion
                    ? .easeOut(duration: HushMotion.reduceMotionGradient)
                    : HushMotion.easeAmbient(duration: HushMotion.gradientTransition),
                value: palette
            )
    }
}

/// Isolated leaf parallax wrapper for the Focus Mode cover.
/// Reads `FocusParallaxSignal` smoothly at 60 fps ONLY while active, returning cleanly to `.zero`
/// when paused, idle, or under Reduce Motion — without rebuilding sibling Focus Mode views.
@MainActor
private struct FocusCoverParallaxWrapper<Content: View>: View {
    let parallaxSource: FocusParallaxSignal
    let isActive: Bool
    let reduceMotion: Bool
    @ViewBuilder let content: () -> Content

    @State private var smoother = CoverParallaxSmoother()

    var body: some View {
        if reduceMotion {
            content()
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isActive && smoother.isSettled)) { timeline in
                let offset = smoother.step(
                    to: timeline.date.timeIntervalSinceReferenceDate,
                    target: isActive ? parallaxSource.currentTarget() : .zero
                )
                content()
                    .offset(x: offset.x, y: offset.y)
            }
        }
    }
}

@MainActor
private final class CoverParallaxSmoother {
    private var current: CGPoint = .zero
    private var lastTimestamp: TimeInterval?
    private(set) var isSettled: Bool = true

    func step(to now: TimeInterval, target normalizedTarget: CGPoint) -> CGPoint {
        let goal = CGPoint(x: normalizedTarget.x * 11.5, y: normalizedTarget.y * 9.0)
        let dt: Double
        if let last = lastTimestamp {
            dt = max(0.0, min(0.05, now - last))
        } else {
            dt = 1.0 / 60.0
        }
        lastTimestamp = now

        let alpha = 1.0 - exp(-dt / 0.22)
        current.x += (goal.x - current.x) * alpha
        current.y += (goal.y - current.y) * alpha

        if hypot(goal.x - current.x, goal.y - current.y) < 0.05 && goal == .zero {
            current = .zero
            isSettled = true
            lastTimestamp = nil
        } else {
            isSettled = false
        }
        return current
    }
}
