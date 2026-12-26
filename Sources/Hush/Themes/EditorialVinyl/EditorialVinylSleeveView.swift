import QuartzCore
import SwiftUI

/// Editorial Vinyl Sleeve detail screen.
///
/// Renders the warm archival paper surface to the right of the vertical Japanese obi-strip:
/// a responsive 2-column split pairing left-aligned giant condensed grotesque typography,
/// transport bar, and hairline-divided tracklist with a full-bleed 0px square cover and
/// technical mastering colophon on the right.
@MainActor
public struct EditorialVinylSleeveView: View {
    public let album: Album?
    public let libraryStore: LibraryStore
    public let playerStore: PlayerStore
    public let artworkNamespace: Namespace.ID
    public let topClearance: CGFloat
    public let onBackToArchive: () -> Void
    public let onOpenFocusMode: () -> Void
    public let onOpenLyrics: () -> Void
    public let onOpenQueue: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var isCoverHovered: Bool = false

    public init(
        album: Album?,
        libraryStore: LibraryStore,
        playerStore: PlayerStore,
        artworkNamespace: Namespace.ID,
        topClearance: CGFloat = 20,
        onBackToArchive: @escaping () -> Void,
        onOpenFocusMode: @escaping () -> Void,
        onOpenLyrics: @escaping () -> Void,
        onOpenQueue: @escaping () -> Void
    ) {
        self.album = album
        self.libraryStore = libraryStore
        self.playerStore = playerStore
        self.artworkNamespace = artworkNamespace
        self.topClearance = topClearance
        self.onBackToArchive = onBackToArchive
        self.onOpenFocusMode = onOpenFocusMode
        self.onOpenLyrics = onOpenLyrics
        self.onOpenQueue = onOpenQueue
    }

    public var body: some View {
        Group {
            if let album {
                sleeveLayout(for: album)
            } else {
                EditorialEmptyStateView(
                    catalogTag: l10n.navAlbum,
                    title: l10n.sleeveEmptyTitle,
                    message: l10n.sleeveEmptyMessage,
                    primaryActionTitle: l10n.actionOpenArchive,
                    primaryAction: onBackToArchive
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.canvas)
            }
        }
        .background(palette.canvas)
    }

    // MARK: - Responsive Split Layout

    private func sleeveLayout(for album: Album) -> some View {
        GeometryReader { geometry in
            let isWideLayout = geometry.size.width >= 880

            if isWideLayout {
                let rightColumnWidth = min(max(geometry.size.width * 0.44, 320), 560)
                let rightPadding: CGFloat = EditorialVinylSpacing.gutterLG

                HStack(alignment: .top, spacing: 0) {
                    ScrollView(.vertical) {
                        editorialColumnContent(for: album, isWideLayout: true)
                            .padding(.top, max(topClearance, EditorialVinylSpacing.gutterLG))
                            .padding(.horizontal, EditorialVinylSpacing.pageMargin)
                            .padding(.bottom, EditorialVinylSpacing.gutterXL + 16)
                            .frame(minHeight: geometry.size.height, alignment: .top)
                    }
                    .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(1)

                    rightCoverAndColophonColumn(for: album)
                        .padding(rightPadding)
                        .frame(width: rightColumnWidth)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(palette.canvas)
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(palette.borderHairline)
                                .frame(width: 1)
                        }
                }
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        topCatalogHeader(for: album)
                            .padding(.top, max(topClearance, EditorialVinylSpacing.gutterLG))
                            .padding(.horizontal, EditorialVinylSpacing.gutterLG)

                        heroTitleAndTransport(for: album, isWideLayout: false)
                            .padding(.horizontal, EditorialVinylSpacing.gutterLG)

                        // Stacked square cover + colophon on narrow windows
                        coverFrame(for: album)
                            .padding(.horizontal, EditorialVinylSpacing.gutterLG)
                            .padding(.bottom, EditorialVinylSpacing.gutterXL)

                        tracklistSection(for: album)
                            .padding(.horizontal, EditorialVinylSpacing.gutterLG)

                        colophonContent(for: album)
                            .padding(.horizontal, EditorialVinylSpacing.gutterLG)
                            .padding(.top, EditorialVinylSpacing.gutterXL)
                            .padding(.bottom, EditorialVinylSpacing.gutterXL)
                    }
                }
            }
        }
    }

    // MARK: - Left / Center Editorial Column

    private func editorialColumnContent(for album: Album, isWideLayout: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            topCatalogHeader(for: album)

            heroTitleAndTransport(for: album, isWideLayout: isWideLayout)

            tracklistSection(for: album)
        }
    }

    private func topCatalogHeader(for album: Album) -> some View {
        let normalizedGenres = EditorialVinylFormatting.normalizedGenres(from: album.genre)
        var originParts: [String] = []
        if let primaryGenre = normalizedGenres.first {
            originParts.append(primaryGenre)
        }
        if let year = album.year {
            originParts.append(String(year))
        }
        let rightLabel = originParts.joined(separator: " / ")

        return HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterMD) {
            Button(action: onBackToArchive) {
                HStack(spacing: EditorialVinylSpacing.gutterXS) {
                    Image(systemName: "arrow.left")
                        .font(.system(size: 11, weight: .medium))
                    Text(l10n.navArchive)
                        .editorialLabelSM()
                }
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, EditorialVinylSpacing.gutterSM)
                .padding(.vertical, 5)
                .background(palette.canvas)
                .overlay {
                    Rectangle()
                        .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                }
            }
            .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.97))
            .hushPointerCursor()

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            if !rightLabel.isEmpty {
                Text(rightLabel)
                    .editorialLabelMD()
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.bottom, EditorialVinylSpacing.gutterMD)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.borderPrimary)
                .frame(height: EditorialVinylSpacing.borderPrimary)
        }
    }

    private func heroTitleAndTransport(for album: Album, isWideLayout: Bool) -> some View {
        let titleSize = adaptiveDisplayTitleSize(for: album.title, isWideLayout: isWideLayout)
        let isThisAlbumActive = playerStore.currentTrack?.albumID == album.id
        let activeTrack = isThisAlbumActive ? playerStore.currentTrack : album.tracks.first
        let isPlayingThisAlbum = isThisAlbumActive && playerStore.isPlaying
        let displayIndex = resolvedDisplayTrackIndex(for: activeTrack, in: album)
        let displayTitle = activeTrack?.title ?? l10n.noTracksIndexed

        return VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterMD) {
            Text(album.title.uppercased())
                .font(EditorialVinylFont.displayXL(size: titleSize))
                .tracking(titleSize >= 84 ? -2.0 : -1.0)
                .foregroundStyle(palette.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.42)
                .fixedSize(horizontal: false, vertical: true)
                .help(album.title)

            Text(artistSubhead(for: album))
                .editorialHeadlineMD()
                .foregroundStyle(palette.textPrimary)
                .lineLimit(2)
                .truncationMode(.tail)
                .help(album.artist)

            // Transport Bar
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterMD) {
                Rectangle()
                    .fill(palette.borderHairline)
                    .frame(height: 1)

                HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterSM) {
                    EditorialPrimaryButton(
                        isPlayingThisAlbum ? l10n.actionPause : l10n.actionPlay,
                        systemImage: isPlayingThisAlbum ? "pause.fill" : "play.fill",
                        isDisabled: album.tracks.isEmpty
                    ) {
                        if isThisAlbumActive {
                            playerStore.togglePlayPause()
                        } else {
                            playerStore.playAlbum(album)
                        }
                    }

                    EditorialOutlineButton(
                        l10n.actionShuffle,
                        systemImage: "shuffle"
                    ) {
                        playerStore.playAlbum(album, shuffled: true)
                    }
                    .disabled(album.tracks.isEmpty)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(EditorialVinylFormatting.zeroPaddedIndex(displayIndex)). \(displayTitle)")
                            .editorialTitleMD()
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(displayTitle)

                        EditorialLiveElapsedReadout(
                            isAlbumActive: isThisAlbumActive,
                            fallbackDuration: activeTrack?.duration ?? 0,
                            anchor: playerStore.playbackAnchor,
                            duration: playerStore.duration,
                            isPlaying: playerStore.isPlaying,
                            isScrubbing: playerStore.isScrubbing,
                            scrubPreviewTime: playerStore.scrubPreviewTime
                        )

                        // Inline interactive progress & scrubbing right beneath the Sleeve timecode
                        EditorialThinScrubberView(
                            anchor: isThisAlbumActive ? playerStore.playbackAnchor : nil,
                            duration: isThisAlbumActive
                                ? (playerStore.duration > 0 ? playerStore.duration : (activeTrack?.duration ?? 0))
                                : (activeTrack?.duration ?? 0),
                            isPlaying: isThisAlbumActive && playerStore.isPlaying,
                            isScrubbing: isThisAlbumActive && playerStore.isScrubbing,
                            scrubPreviewTime: isThisAlbumActive ? playerStore.scrubPreviewTime : 0,
                            isEnabled: isThisAlbumActive && (playerStore.duration > 0 || (activeTrack?.duration ?? 0) > 0),
                            alignment: .center,
                            onBeginScrubbing: { playerStore.beginScrubbing(to: $0) },
                            onUpdateScrubbing: { playerStore.updateScrubbing(to: $0) },
                            onEndScrubbing: { playerStore.endScrubbing(at: $0) }
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, EditorialVinylSpacing.gutterXS)
                }
            }
            .padding(.top, EditorialVinylSpacing.gutterSM)
        }
        .padding(.vertical, isWideLayout ? EditorialVinylSpacing.gutterLG : EditorialVinylSpacing.gutterMD)
    }

    // MARK: - Tracklist

    private func tracklistSection(for album: Album) -> some View {
        let totalSummary = "\(l10n.tracksPlainCount(album.trackCount)) · \(EditorialVinylFormatting.formatEditorialDuration(album.totalDuration))"

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterMD) {
                Text(l10n.tracklistTitle)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: EditorialVinylSpacing.gutterSM)

                Text(totalSummary)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .padding(.bottom, EditorialVinylSpacing.gutterXS)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(height: EditorialVinylSpacing.borderPrimary)
            }

            if album.tracks.isEmpty {
                HStack {
                    Text(l10n.noTracksIndexed)
                        .editorialLabelSM()
                        .foregroundStyle(palette.textMuted)
                    Spacer()
                }
                .padding(.vertical, EditorialVinylSpacing.gutterLG)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(palette.borderHairline)
                        .frame(height: 1)
                }
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(album.tracks.enumerated()), id: \.element.id) { index, track in
                        let isCurrentTrack = playerStore.currentTrack?.id == track.id

                        EditorialTrackRow(
                            track: track,
                            displayIndex: track.trackNumber ?? (index + 1),
                            isCurrentTrack: isCurrentTrack,
                            isPlaying: isCurrentTrack && playerStore.isPlaying,
                            onSelect: {
                                if isCurrentTrack {
                                    playerStore.togglePlayPause()
                                } else {
                                    playerStore.playAlbum(album, startingAt: track)
                                }
                            },
                            onPlayTrack: {
                                playerStore.playAlbum(album, startingAt: track)
                            },
                            onPlayNext: {
                                playerStore.queueStore.playNext(track)
                            },
                            onAddToQueue: {
                                playerStore.queueStore.addToQueue(track)
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Right Column (Strict 1:1 Flexible Cover & Compact Real Summary)

    private func rightCoverAndColophonColumn(for album: Album) -> some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
            // Sole flexible compressible element on the non-scrolling right viewport
            coverFrame(for: album)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .overlay {
                    Rectangle()
                        .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
                }

            colophonContent(for: album)
                .padding(.top, EditorialVinylSpacing.gutterMD)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(palette.borderHairline)
                        .frame(height: 1)
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func coverFrame(for album: Album) -> some View {
        let isThisAlbumActive = playerStore.currentTrack?.albumID == album.id

        return Button {
            if !isThisAlbumActive && !album.tracks.isEmpty {
                playerStore.playAlbum(album)
            }
            onOpenFocusMode()
        } label: {
            ZStack(alignment: .bottomTrailing) {
                EditorialArtworkFrame(
                    artworkKey: album.artworkKey,
                    artworkCache: libraryStore.artworkCache,
                    pixelSize: 960,
                    fillSpace: false,
                    imageContentMode: .fit
                )
                .aspectRatio(1, contentMode: .fit)
                .matchedGeometryEffect(id: "album-\(album.id)", in: artworkNamespace)

                if isCoverHovered {
                    HStack(spacing: EditorialVinylSpacing.gutterXS) {
                        Image(systemName: "waveform")
                            .font(.system(size: 11, weight: .medium))
                        Text(l10n.navNowPlaying)
                            .editorialLabelSM()
                    }
                    .foregroundStyle(palette.controlOnFill)
                    .padding(.horizontal, EditorialVinylSpacing.gutterSM)
                    .padding(.vertical, 6)
                    .background(palette.controlFill)
                    .padding(EditorialVinylSpacing.gutterMD)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: reduceMotion)) {
                isCoverHovered = hovering
            }
        }
        .help("Play sleeve and open Focus Mode")
        .contextMenu {
            Button("Play Album") {
                playerStore.playAlbum(album)
            }
            Button("Shuffle Album") {
                playerStore.playAlbum(album, shuffled: true)
            }
            Button("Open Focus Mode") {
                if !isThisAlbumActive && !album.tracks.isEmpty {
                    playerStore.playAlbum(album)
                }
                onOpenFocusMode()
            }
            Divider()
            Button("Choose Custom Artwork…") {
                libraryStore.chooseCustomArtwork(for: album)
            }
            if libraryStore.hasCustomArtwork(forAlbumID: album.id) {
                Button("Remove Custom Artwork", role: .destructive) {
                    libraryStore.removeCustomArtwork(for: album)
                }
            }
        }
    }

    private func colophonContent(for album: Album) -> some View {
        let durationText = EditorialVinylFormatting.formatEditorialDuration(album.totalDuration)
        let sizeText = TimeFormatting.formatFileSize(album.totalFileSize).uppercased()
        let summaryLine = "\(l10n.tracksPlainCount(album.trackCount)) · \(durationText) · \(sizeText)"

        return HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterSM) {
            Text(summaryLine)
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
                .monospacedDigit()
                .lineLimit(1)

            Spacer(minLength: 0)
        }
    }

    // MARK: - Editorial Copy & Sizing Helpers

    private func adaptiveDisplayTitleSize(for title: String, isWideLayout: Bool) -> CGFloat {
        let count = title.count
        let base: CGFloat
        if count <= 10 {
            base = 104
        } else if count <= 20 {
            base = 82
        } else if count <= 36 {
            base = 64
        } else {
            base = 48
        }
        return isWideLayout ? base : min(base, 64)
    }

    private func artistSubhead(for album: Album) -> String {
        if let year = album.year {
            return "\(album.artist.uppercased()) — \(year)"
        }
        return album.artist.uppercased()
    }

    private func resolvedDisplayTrackIndex(for track: Track?, in album: Album) -> Int {
        guard let track else { return 1 }
        if let number = track.trackNumber {
            return number
        }
        if let idx = album.tracks.firstIndex(where: { $0.id == track.id }) {
            return idx + 1
        }
        return 1
    }
}

// MARK: - Isolated Live Elapsed Readout

/// Leaf `TimelineView` so playback time updates never invalidate the parent sleeve view.
@MainActor
private struct EditorialLiveElapsedReadout: View {
    let isAlbumActive: Bool
    let fallbackDuration: TimeInterval
    let anchor: PlaybackAnchor?
    let duration: TimeInterval
    let isPlaying: Bool
    let isScrubbing: Bool
    let scrubPreviewTime: TimeInterval

    @Environment(\.editorialPalette) private var palette

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !(isAlbumActive && isPlaying) || isScrubbing)) { _ in
            let total = isAlbumActive && duration > 0 ? duration : fallbackDuration
            let elapsed = isAlbumActive ? resolvedElapsedTime(total: total) : 0
            let elapsedText = EditorialVinylFormatting.formatEditorialDuration(elapsed)
            let totalText = EditorialVinylFormatting.formatEditorialDuration(total)

            Text("\(elapsedText) / \(totalText)")
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private func resolvedElapsedTime(total: TimeInterval) -> TimeInterval {
        guard total > 0 else { return 0 }
        if isScrubbing {
            return min(max(scrubPreviewTime, 0), total)
        }
        guard let anchor else { return 0 }
        if anchor.isPlaying && isPlaying {
            let delta = max(0, CACurrentMediaTime() - anchor.hostTime)
            return min(max(anchor.trackTime + delta, 0), total)
        }
        return min(max(anchor.trackTime, 0), total)
    }
}

// MARK: - Hairline Tracklist Row

@MainActor
private struct EditorialTrackRow: View {
    let track: Track
    let displayIndex: Int
    let isCurrentTrack: Bool
    let isPlaying: Bool
    let onSelect: () -> Void
    let onPlayTrack: () -> Void
    let onPlayNext: () -> Void
    let onAddToQueue: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @State private var isHovered: Bool = false

    private var rowBackground: Color {
        if isCurrentTrack {
            return palette.surfaceDim
        }
        return isHovered ? palette.surfaceDim.opacity(0.6) : Color.clear
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterMD) {
                HStack(spacing: EditorialVinylSpacing.gutterSM) {
                    Text(EditorialVinylFormatting.zeroPaddedIndex(displayIndex))
                        .editorialLabelMD()
                        .foregroundStyle(
                            isCurrentTrack ? palette.textPrimary : palette.textMuted
                        )
                        .frame(width: 24, alignment: .leading)

                    if isCurrentTrack {
                        EditorialVermilionMarker(isPlaying: isPlaying, size: 6)
                    }
                }

                Text(track.title)
                    .editorialBodyMD()
                    .foregroundStyle(
                        track.isMissingOrUnreadable
                            ? palette.textMuted
                            : palette.textPrimary
                    )
                    .strikethrough(track.isMissingOrUnreadable)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(track.title)

                Text(EditorialVinylFormatting.formatEditorialDuration(track.duration))
                    .editorialLabelMD()
                    .foregroundStyle(
                        isCurrentTrack ? palette.textPrimary : palette.textMuted
                    )
                    .lineLimit(1)
            }
            .padding(.vertical, EditorialVinylSpacing.gutterSM)
            .padding(.horizontal, EditorialVinylSpacing.gutterSM)
            .background(rowBackground)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.borderHairline)
                .frame(height: 1)
        }
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .contextMenu {
            Button("Play Track", action: onPlayTrack)
            Button("Play Next", action: onPlayNext)
            Button("Add to Queue", action: onAddToQueue)
        }
    }
}
