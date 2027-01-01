import QuartzCore
import SwiftUI

/// Editorial Vinyl Sleeve — Focus / Now Playing screen.
/// Displays album cover artwork in strict `1:1` (`scaledToFit`, zero cropping) on a matte black stage,
/// giving all remaining horizontal width to the left typographic metadata & signal-path column so
/// track titles, album names, and audio output devices never truncate prematurely.
@MainActor
public struct EditorialFocusNowPlayingView: View {
    public let playerStore: PlayerStore
    public let libraryStore: LibraryStore
    public let artworkNamespace: Namespace.ID
    public let topClearance: CGFloat
    public let onOpenArchive: () -> Void
    public let onOpenSleeve: (String) -> Void
    public let onOpenLyrics: () -> Void
    public let onOpenQueue: () -> Void
    public let onOpenCoverInspect: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var isAlbumLinkHovered: Bool = false

    public init(
        playerStore: PlayerStore,
        libraryStore: LibraryStore,
        artworkNamespace: Namespace.ID,
        topClearance: CGFloat = 20,
        onOpenArchive: @escaping () -> Void,
        onOpenSleeve: @escaping (String) -> Void,
        onOpenLyrics: @escaping () -> Void,
        onOpenQueue: @escaping () -> Void,
        onOpenCoverInspect: @escaping () -> Void = {}
    ) {
        self.playerStore = playerStore
        self.libraryStore = libraryStore
        self.artworkNamespace = artworkNamespace
        self.topClearance = topClearance
        self.onOpenArchive = onOpenArchive
        self.onOpenSleeve = onOpenSleeve
        self.onOpenLyrics = onOpenLyrics
        self.onOpenQueue = onOpenQueue
        self.onOpenCoverInspect = onOpenCoverInspect
    }

    public var body: some View {
        ZStack {
            palette.canvas
                .ignoresSafeArea()

            if let track = playerStore.currentTrack {
                activeFocusLayout(for: track)
            } else {
                EditorialEmptyStateView(
                    catalogTag: "\(l10n.navNowPlaying) · \(l10n.statusStandby)",
                    title: l10n.noRecordCued,
                    message: l10n.focusStandbyMessage,
                    primaryActionTitle: l10n.actionOpenArchive,
                    primaryAction: onOpenArchive
                )
                .padding(.top, topClearance)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Active Focus Layout

    private func activeFocusLayout(for track: Track) -> some View {
        let album = libraryStore.album(forID: track.albumID)

        let minLeftWidth: CGFloat = 300

        return VStack(spacing: 0) {
            // Upper Full-Height Split
            GeometryReader { geometry in
                let availableForArtwork = geometry.size.width - minLeftWidth - 32
                let useWideSplit = geometry.size.width >= 620 && availableForArtwork >= 260

                if useWideSplit {
                    desktopSplit(
                        track: track,
                        album: album,
                        availableSize: geometry.size,
                        minLeftWidth: minLeftWidth
                    )
                } else {
                    compactStackedSplit(
                        track: track,
                        album: album,
                        availableSize: geometry.size
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(height: EditorialVinylSpacing.borderPrimary)
            }

            // Bottom Full-Width Precision Horizontal Ruler Scrubber & Transport Controls
            bottomTransportFooter(track: track)
                .layoutPriority(1)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Strict 1:1 square hero artwork maximized from available vertical height; left metadata column keeps >= 300pt.
    private func desktopSplit(
        track: Track,
        album: Album?,
        availableSize: CGSize,
        minLeftWidth: CGFloat
    ) -> some View {
        let stagePadding: CGFloat = 16
        let artworkSize = max(0, min(availableSize.height - stagePadding * 2, availableSize.width - minLeftWidth - stagePadding * 2))
        let rightStageWidth = artworkSize + stagePadding * 2

        return HStack(spacing: 0) {
            // Left Metadata Column (retains priority, never shrinks below 300pt)
            ScrollView(.vertical, showsIndicators: false) {
                metadataColumnContent(
                    track: track,
                    album: album,
                    isCompact: false
                )
                .frame(
                    maxWidth: .infinity,
                    minHeight: max(0, availableSize.height - topClearance - EditorialVinylSpacing.gutterMD - EditorialVinylSpacing.pageMargin),
                    alignment: .topLeading
                )
                .padding(.top, topClearance + EditorialVinylSpacing.gutterMD)
                .padding(.bottom, EditorialVinylSpacing.pageMargin)
                .padding(.horizontal, EditorialVinylSpacing.pageMargin)
            }
            .frame(minWidth: minLeftWidth, maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(width: EditorialVinylSpacing.borderPrimary)
            }

            // Right Stage — hero square cover (`1:1`, `16pt` padding on all sides, no double border)
            artworkStage(for: track, artworkSize: artworkSize)
                .frame(width: rightStageWidth)
                .frame(maxHeight: .infinity)
        }
    }

    private func compactStackedSplit(
        track: Track,
        album: Album?,
        availableSize: CGSize
    ) -> some View {
        let stagePadding: CGFloat = 16
        let reservedMetaHeight: CGFloat = 160
        let coverSide = max(
            120,
            min(availableSize.width - stagePadding * 2, availableSize.height - reservedMetaHeight - stagePadding * 2)
        )

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                artworkStage(for: track, artworkSize: coverSide)
                    .frame(maxWidth: .infinity)
                    .frame(height: coverSide + stagePadding * 2)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(palette.borderPrimary)
                            .frame(height: EditorialVinylSpacing.borderPrimary)
                    }

                metadataColumnContent(
                    track: track,
                    album: album,
                    isCompact: true
                )
                .padding(.horizontal, EditorialVinylSpacing.pageMargin)
                .padding(.vertical, EditorialVinylSpacing.gutterMD)
                .layoutPriority(1)
            }
            .padding(.top, topClearance)
        }
    }

    // MARK: - Strict 1:1 Non-Cropped Artwork Stage

    private func artworkStage(for track: Track, artworkSize: CGFloat) -> some View {
        ZStack {
            palette.artworkStage

            Button(action: onOpenCoverInspect) {
                EditorialArtworkFrame(
                    artworkKey: track.artworkKey,
                    artworkCache: libraryStore.artworkCache,
                    pixelSize: 960,
                    fillSpace: false,
                    imageContentMode: .fit
                )
                .aspectRatio(1, contentMode: .fit)
                .frame(width: artworkSize, height: artworkSize)
                .overlay {
                    Rectangle()
                        .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hushPointerCursor()
            .help(l10n.helpOpenCoverInspect)
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("\(l10n.menuOpenCover): \(track.albumTitle)")
    }

    // MARK: - Left Metadata Column

    private func metadataColumnContent(
        track: Track,
        album: Album?,
        isCompact: Bool
    ) -> some View {
        let albumTracks = album?.tracks ?? []
        let trackIndex = resolvedTrackPosition(for: track, in: albumTracks)
        let totalCount = albumTracks.count
        let trackIndexLabel: String = {
            let idx = EditorialVinylFormatting.zeroPaddedIndex(trackIndex)
            if totalCount > 0 {
                return "\(l10n.trackWordUpper) \(idx) / \(EditorialVinylFormatting.zeroPaddedIndex(totalCount))"
            }
            return "\(l10n.trackWordUpper) \(idx)"
        }()
        let yearText = (track.year ?? album?.year).map(String.init)

        return VStack(alignment: .leading, spacing: 0) {
            // Clean Track Position & Year Header
            HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterSM) {
                Text(trackIndexLabel)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textPrimary)
                    .monospacedDigit()
                    .lineLimit(1)

                Spacer(minLength: EditorialVinylSpacing.gutterSM)

                if let yearText {
                    Text(yearText)
                        .editorialLabelSM()
                        .foregroundStyle(palette.textMuted)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .padding(.bottom, EditorialVinylSpacing.gutterSM)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(palette.borderHairline)
                    .frame(height: EditorialVinylSpacing.borderSecondary)
            }

            // Track Title & Artist — Album
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                Text(track.title.uppercased())
                    .editorialDisplayLG()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(3)
                    .minimumScaleFactor(0.55)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    .help(track.title)

                Button {
                    onOpenSleeve(track.albumID)
                } label: {
                    Text("\(track.artist) — \(track.albumTitle)".uppercased())
                        .editorialHeadlineMD()
                        .foregroundStyle(
                            isAlbumLinkHovered
                                ? palette.textPrimary
                                : palette.textMuted
                        )
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hushPointerCursor()
                .onHover { hovering in
                    withAnimation(
                        EditorialVinylMotion.hoverAnimation(
                            isHovered: hovering,
                            reduceMotion: reduceMotion
                        )
                    ) {
                        isAlbumLinkHovered = hovering
                    }
                }
                .help("Open album: \(track.artist) — \(track.albumTitle)")
                .accessibilityLabel("\(track.artist) — \(track.albumTitle)")
            }
            .padding(.top, isCompact ? EditorialVinylSpacing.gutterSM : EditorialVinylSpacing.gutterLG)

            if isCompact {
                Color.clear.frame(height: EditorialVinylSpacing.gutterMD)
            } else {
                Spacer(minLength: EditorialVinylSpacing.gutterLG)
            }

            // Single quiet real output device row
            technicalLedgerRow(
                label: l10n.outputLabel,
                value: signalPathReadout(for: track)
            )
            .padding(.top, isCompact ? EditorialVinylSpacing.gutterSM : EditorialVinylSpacing.gutterMD)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(palette.borderHairline)
                    .frame(height: EditorialVinylSpacing.borderSecondary)
            }
        }
    }

    private func technicalLedgerRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: EditorialVinylSpacing.gutterMD) {
            Text(label)
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
                .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            Text(value)
                .editorialLabelSM()
                .foregroundStyle(palette.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.tail)
                .help(value)
        }
    }

    // MARK: - Bottom Scrubber & Flat Rectangular Transport

    private func bottomTransportFooter(track: Track) -> some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
            EditorialRulerScrubberView(
                playerStore: playerStore,
                fallbackDuration: track.duration
            )

            HStack(spacing: EditorialVinylSpacing.gutterMD) {
                EditorialFocusTransportControls(
                    playerStore: playerStore,
                    onOpenLyrics: onOpenLyrics,
                    onOpenQueue: onOpenQueue
                )
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, EditorialVinylSpacing.pageMargin)
        .padding(.vertical, EditorialVinylSpacing.gutterLG)
        .background(palette.canvas)
    }

    // MARK: - Archival Metadata Formatters

    private func resolvedTrackPosition(for track: Track, in albumTracks: [Track]) -> Int {
        if let number = track.trackNumber, number > 0 {
            return number
        }
        if let idx = albumTracks.firstIndex(where: { $0.id == track.id }) {
            return idx + 1
        }
        return 1
    }

    private func formattedFileSize(_ bytes: Int64) -> String? {
        guard bytes > 0 else { return nil }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    private func resolvedRateLabel(for track: Track) -> String {
        let diag = playerStore.audioDiagnostics
        if diag.deviceNominalSampleRate > 0 {
            return AudioRateFormatting.formatKilohertz(diag.deviceNominalSampleRate)
        }
        if let sourceRate = diag.sourceFormat?.sampleRate, sourceRate > 0 {
            return AudioRateFormatting.formatKilohertz(sourceRate)
        }
        if let trackRate = track.format.sampleRate, trackRate > 0 {
            return AudioRateFormatting.formatKilohertz(Double(trackRate))
        }
        return "48 kHz"
    }

    private func signalPathReadout(for track: Track) -> String {
        let device = playerStore.outputDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayDevice = device.isEmpty ? "SYSTEM OUTPUT" : device.uppercased()
        return "\(displayDevice) · \(resolvedRateLabel(for: track))"
    }
}

// MARK: - Isolated Focus Transport Controls

@MainActor
private struct EditorialFocusTransportControls: View {
    let playerStore: PlayerStore
    let onOpenLyrics: () -> Void
    let onOpenQueue: () -> Void

    @Environment(\.l10n) private var l10n

    var body: some View {
        let isPlaying = playerStore.isPlaying

        HStack(spacing: EditorialVinylSpacing.gutterXS) {
            EditorialOutlineButton(l10n.actionPrev, systemImage: "backward.end.fill") {
                playerStore.previousTrack()
            }
            .accessibilityLabel(l10n.actionPrev)

            EditorialPrimaryButton(
                isPlaying ? l10n.actionPause : l10n.actionPlay,
                systemImage: isPlaying ? "pause.fill" : "play.fill"
            ) {
                playerStore.togglePlayPause()
            }
            .accessibilityLabel(isPlaying ? l10n.actionPause : l10n.actionPlay)

            EditorialOutlineButton(l10n.actionNext, systemImage: "forward.end.fill") {
                playerStore.nextTrack()
            }
            .accessibilityLabel(l10n.actionNext)

            Spacer()
                .frame(width: EditorialVinylSpacing.gutterSM)

            EditorialOutlineButton(l10n.navLyrics, systemImage: "text.alignleft", action: onOpenLyrics)
                .accessibilityLabel(l10n.navLyrics)

            EditorialOutlineButton(l10n.navQueue, systemImage: "list.bullet", action: onOpenQueue)
                .accessibilityLabel(l10n.navQueue)
        }
    }
}

// MARK: - Isolated 60Hz Precision Horizontal Ruler Scrubber

/// Leaf 60Hz ruler scrubber reading `playerStore` directly so ticks and scrubbing never invalidate
/// `EditorialFocusNowPlayingView.body`. Disables `.numericText` while actively scrubbing (`isScrubbing == true`).
@MainActor
private struct EditorialRulerScrubberView: View {
    let playerStore: PlayerStore
    let fallbackDuration: TimeInterval

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var isDraggingLocal: Bool = false
    @State private var isHovered: Bool = false
    @State private var hoverLocationX: CGFloat? = nil

    private static let tickCount: Int = 40

    var body: some View {
        let anchor = playerStore.playbackAnchor
        let duration = playerStore.duration > 0 ? playerStore.duration : fallbackDuration
        let isPlaying = playerStore.isPlaying
        let isScrubbing = playerStore.isScrubbing
        let scrubPreviewTime = playerStore.scrubPreviewTime
        let isEnabled = duration > 0
        let activelyScrubbing = isScrubbing || isDraggingLocal

        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isPlaying || activelyScrubbing || !isEnabled)) { _ in
            let currentTime = resolvedTime(
                anchor: anchor,
                duration: duration,
                isPlaying: isPlaying,
                isScrubbing: activelyScrubbing,
                scrubPreviewTime: scrubPreviewTime
            )
            let fraction = resolvedFraction(for: currentTime, duration: duration)
            let elapsedText = EditorialVinylFormatting.formatEditorialDuration(currentTime)

            VStack(spacing: EditorialVinylSpacing.gutterXS) {
                HStack(alignment: .firstTextBaseline) {
                    Text(elapsedText)
                        .editorialLabelLG()
                        .foregroundStyle(palette.textPrimary)
                        .monospacedDigit()
                        .editorialNumericTransition(value: elapsedText, isActive: !activelyScrubbing)

                    Spacer(minLength: EditorialVinylSpacing.gutterSM)

                    Text(EditorialVinylFormatting.formatEditorialDuration(duration))
                        .editorialLabelLG()
                        .foregroundStyle(palette.textMuted)
                        .monospacedDigit()
                }

                rulerTrack(
                    fraction: fraction,
                    currentTime: currentTime,
                    duration: duration,
                    isEnabled: isEnabled,
                    isActivelyScrubbing: activelyScrubbing
                )
            }
        }
    }

    private func rulerTrack(
        fraction: CGFloat,
        currentTime: TimeInterval,
        duration: TimeInterval,
        isEnabled: Bool,
        isActivelyScrubbing: Bool
    ) -> some View {
        let majorTickColor = palette.scrubberFill
        let minorTickColor = palette.textMuted

        return GeometryReader { geometry in
            let trackWidth = max(geometry.size.width, 1)
            let fillWidth = max(0, min(trackWidth, fraction * trackWidth))
            let needleX = min(max(fraction * trackWidth, 1), max(1, trackWidth - 1))
            let clampedHoverX = hoverLocationX.map { min(max($0, 0), trackWidth) }
            let hoverTime = clampedHoverX.map { targetTime(forLocationX: $0, trackWidth: trackWidth, duration: duration) }

            ZStack(alignment: .leading) {
                palette.canvas

                Rectangle()
                    .fill(palette.surfaceDim)
                    .frame(width: fillWidth)
                    .allowsHitTesting(false)

                Canvas { context, size in
                    let inset: CGFloat = EditorialVinylSpacing.gutterXS
                    let usableWidth = max(size.width - inset * 2, 1)
                    let step = usableWidth / CGFloat(Self.tickCount - 1)

                    for index in 0..<Self.tickCount {
                        let x = (inset + CGFloat(index) * step).rounded(.toNearestOrAwayFromZero)
                        let isMajor = index == 0 || index == Self.tickCount - 1 || index % 10 == 0
                        let isMedium = !isMajor && index % 5 == 0
                        let tickHeight: CGFloat = isMajor ? 20 : (isMedium ? 14 : 8)
                        let color: Color = (isMajor || isMedium)
                            ? majorTickColor
                            : minorTickColor

                        let rect = CGRect(
                            x: x,
                            y: size.height - tickHeight,
                            width: 1,
                            height: tickHeight
                        )
                        context.fill(Path(rect), with: .color(color))
                    }
                }
                .allowsHitTesting(false)

                // Hover hairline cursor + floating timecode
                if let clampedHoverX, let hoverTime, isHovered && !isDraggingLocal && isEnabled {
                    Rectangle()
                        .fill(palette.scrubberFill.opacity(0.65))
                        .frame(width: 1)
                        .frame(maxHeight: .infinity)
                        .offset(x: clampedHoverX)
                        .allowsHitTesting(false)

                    let labelX = min(max(clampedHoverX, 30), max(30, trackWidth - 30))
                    Text(EditorialVinylFormatting.formatEditorialDuration(hoverTime))
                        .editorialLabelSM()
                        .monospacedDigit()
                        .foregroundStyle(palette.controlOnFill)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(palette.controlFill)
                        .position(x: labelX, y: -12)
                        .allowsHitTesting(false)
                }

                // Crisp 2pt Vermilion Playhead Needle (thickens to 3pt on active scrub)
                Rectangle()
                    .fill(palette.vermilion)
                    .frame(width: isActivelyScrubbing ? 3 : 2)
                    .frame(maxHeight: .infinity)
                    .offset(x: needleX - 1)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(height: EditorialVinylSpacing.borderPrimary)
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(height: EditorialVinylSpacing.borderPrimary)
            }
            .contentShape(Rectangle())
            .hushPointerCursor(isEnabled)
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    if !isHovered {
                        withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: true, reduceMotion: reduceMotion)) {
                            isHovered = true
                        }
                    }
                    hoverLocationX = location.x
                case .ended:
                    withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: false, reduceMotion: reduceMotion)) {
                        isHovered = false
                    }
                    hoverLocationX = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isEnabled, duration > 0 else { return }
                        let target = targetTime(forLocationX: value.location.x, trackWidth: trackWidth, duration: duration)
                        hoverLocationX = value.location.x
                        if !isDraggingLocal {
                            isDraggingLocal = true
                            playerStore.beginScrubbing(to: target)
                        } else {
                            playerStore.updateScrubbing(to: target)
                        }
                    }
                    .onEnded { value in
                        guard isEnabled, duration > 0 else {
                            isDraggingLocal = false
                            return
                        }
                        let target = targetTime(forLocationX: value.location.x, trackWidth: trackWidth, duration: duration)
                        isDraggingLocal = false
                        playerStore.endScrubbing(at: target)
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Track position")
            .accessibilityValue(
                "\(EditorialVinylFormatting.formatEditorialDuration(currentTime)) of \(EditorialVinylFormatting.formatEditorialDuration(duration))"
            )
            .accessibilityAdjustableAction { direction in
                guard isEnabled, duration > 0 else { return }
                let delta: TimeInterval = direction == .increment ? 5 : -5
                let next = min(max(currentTime + delta, 0), duration)
                playerStore.endScrubbing(at: next)
            }
        }
        .frame(height: 40)
    }

    private func resolvedTime(
        anchor: PlaybackAnchor?,
        duration: TimeInterval,
        isPlaying: Bool,
        isScrubbing: Bool,
        scrubPreviewTime: TimeInterval
    ) -> TimeInterval {
        guard duration > 0 else { return 0 }
        if isScrubbing {
            return min(max(scrubPreviewTime, 0), duration)
        }
        guard let anchor else { return 0 }
        if anchor.isPlaying && isPlaying {
            let elapsed = max(0, CACurrentMediaTime() - anchor.hostTime)
            return min(max(anchor.trackTime + elapsed, 0), duration)
        }
        return min(max(anchor.trackTime, 0), duration)
    }

    private func resolvedFraction(for time: TimeInterval, duration: TimeInterval) -> CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(min(max(time / duration, 0), 1))
    }

    private func targetTime(forLocationX locationX: CGFloat, trackWidth: CGFloat, duration: TimeInterval) -> TimeInterval {
        guard duration > 0, trackWidth > 0 else { return 0 }
        let ratio = min(max(locationX / trackWidth, 0), 1)
        return TimeInterval(ratio) * duration
    }
}
