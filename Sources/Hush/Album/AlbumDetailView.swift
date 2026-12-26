import AppKit
import SwiftUI

/// Album detail screen for Hush Stage 1 MVP.
///
/// Layout is constrained inside a centered readable container (`maxWidth: 920px`)
/// with a 240x240 hero cover, metadata & playback controls, clean hoverable tracklist,
/// technical file footer, and "More by Artist" strip.
@MainActor
public struct AlbumDetailView: View {
    public let album: Album
    public let libraryStore: LibraryStore
    public let playerStore: PlayerStore
    public let lyricsStore: LyricsStore?
    public let hasMiniPlayer: Bool
    public let hiddenArtworkAnchorID: String?
    @Binding public var scrollOffsetY: CGFloat
    public let onSelectAlbum: (Album) -> Void
    public let onOpenFocusModeFromAlbum: (Album) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isCoverHovered: Bool = false

    public init(
        album: Album,
        libraryStore: LibraryStore,
        playerStore: PlayerStore,
        lyricsStore: LyricsStore? = nil,
        hasMiniPlayer: Bool,
        hiddenArtworkAnchorID: String?,
        scrollOffsetY: Binding<CGFloat>,
        onSelectAlbum: @escaping (Album) -> Void,
        onOpenFocusModeFromAlbum: @escaping (Album) -> Void
    ) {
        self.album = album
        self.libraryStore = libraryStore
        self.playerStore = playerStore
        self.lyricsStore = lyricsStore
        self.hasMiniPlayer = hasMiniPlayer
        self.hiddenArtworkAnchorID = hiddenArtworkAnchorID
        self._scrollOffsetY = scrollOffsetY
        self.onSelectAlbum = onSelectAlbum
        self.onOpenFocusModeFromAlbum = onOpenFocusModeFromAlbum
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                albumHeader

                tracklistSection
                    .padding(.top, HushLayout.sectionSpacing)

                albumFooter
                    .padding(.top, HushLayout.sectionSpacing)
            }
            .frame(maxWidth: HushLayout.albumDetailMaxWidth, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 16)
            .padding(.bottom, hasMiniPlayer ? 108 : 40)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .id(album.id)
        .background(HushColors.bgCanvas)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, newValue in
            scrollOffsetY = max(0, newValue)
        }
        .onAppear {
            scrollOffsetY = 0
            isCoverHovered = false
        }
        .onChange(of: album.id) { _, _ in
            scrollOffsetY = 0
            isCoverHovered = false
        }
    }

    // MARK: - Album Header

    private var albumHeader: some View {
        HStack(alignment: .bottom, spacing: 32) {
            coverButton

            VStack(alignment: .leading, spacing: 0) {
                Text(album.title)
                    .hushPageTitle()
                    .foregroundStyle(HushColors.textPrimary)
                    .lineLimit(2)

                Text(album.artist)
                    .font(.system(size: 16, weight: .medium, design: .default))
                    .foregroundStyle(HushColors.accentPrimary)
                    .lineLimit(1)
                    .padding(.top, 6)

                Text(metadataSummary)
                    .font(.system(size: 13, weight: .regular, design: .default))
                    .monospacedDigit()
                    .foregroundStyle(HushColors.textTertiary)
                    .lineLimit(2)
                    .padding(.top, 8)

                actionButtonsRow
                    .padding(.top, 20)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var coverButton: some View {
        let coverShape = RoundedRectangle(cornerRadius: ArtworkSizeTier.detail.cornerRadius, style: .continuous)

        return Button {
            openAlbumInFocusMode()
        } label: {
            CachedArtworkView(
                artworkKey: album.artworkKey,
                artworkCache: libraryStore.artworkCache,
                size: 240,
                pixelSize: 512,
                cornerRadius: ArtworkSizeTier.detail.cornerRadius,
                shadow: .grid
            )
            .overlay {
                coverShape
                    .fill(Color.black.opacity(isCoverHovered ? 0.20 : 0))
            }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(HushColors.textPrimary)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle()
                            .fill(Color.black.opacity(0.58))
                    )
                    .overlay {
                        Circle()
                            .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                    }
                    .padding(10)
                    .opacity(isCoverHovered ? 1 : 0)
            }
            .reportFocusArtworkAnchor(
                id: FocusArtworkAnchorID.albumCell(album.id),
                cornerRadius: ArtworkSizeTier.detail.cornerRadius
            )
            .opacity(hiddenArtworkAnchorID == FocusArtworkAnchorID.albumCell(album.id) ? 0 : 1)
        }
        .buttonStyle(.plain)
        .contentShape(coverShape)
        .hushPointerCursor()
        .onHover { hovering in
            withAnimation(.easeOut(duration: HushMotion.hover)) {
                isCoverHovered = hovering
            }
        }
        .help("Open in Focus Mode")
        .accessibilityLabel("Open \(album.title) in Focus Mode")
        .contextMenu {
            Button {
                libraryStore.chooseCustomArtwork(for: album)
            } label: {
                Label("Choose Artwork…", systemImage: "photo")
            }

            if libraryStore.hasCustomArtwork(forAlbumID: album.id) {
                Button {
                    libraryStore.removeCustomArtwork(for: album)
                } label: {
                    Label("Remove Custom Artwork", systemImage: "trash")
                }
            }

            Divider()

            Button {
                openAlbumInFocusMode()
            } label: {
                Label("Open in Focus Mode", systemImage: "arrow.up.left.and.arrow.down.right")
            }
        }
    }

    private var actionButtonsRow: some View {
        HStack(spacing: 10) {
            Button {
                playerStore.playAlbum(album, shuffled: false)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Play")
                }
            }
            .buttonStyle(HushPrimaryButtonStyle(height: 34))
            .disabled(album.tracks.isEmpty)

            Button {
                playerStore.playAlbum(album, shuffled: true)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 12, weight: .medium))
                    Text("Shuffle")
                }
            }
            .buttonStyle(HushSecondaryButtonStyle(height: 34))
            .disabled(album.tracks.isEmpty)

            if !libraryStore.hasArtwork(for: album) {
                Button {
                    libraryStore.chooseCustomArtwork(for: album)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "photo")
                            .font(.system(size: 12, weight: .medium))
                        Text("Add Artwork…")
                    }
                }
                .buttonStyle(HushSecondaryButtonStyle(height: 34))
            }

            AlbumMoreMenuButton(
                hasTracks: !album.tracks.isEmpty,
                hasCustomArtwork: libraryStore.hasCustomArtwork(forAlbumID: album.id),
                onPlayNext: {
                    for track in album.tracks.reversed() {
                        playerStore.queueStore.playNext(track)
                    }
                },
                onAddToQueue: {
                    for track in album.tracks {
                        playerStore.queueStore.addToQueue(track)
                    }
                },
                onOpenFocusMode: {
                    openAlbumInFocusMode()
                },
                onChooseArtwork: {
                    libraryStore.chooseCustomArtwork(for: album)
                },
                onRemoveCustomArtwork: {
                    libraryStore.removeCustomArtwork(for: album)
                },
                onRevealInFinder: {
                    NSWorkspace.shared.activateFileViewerSelecting([album.folderURL])
                }
            )
        }
    }

    // MARK: - Tracklist

    private var tracklistSection: some View {
        LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(Array(discSections.enumerated()), id: \.element.id) { sectionIndex, section in
                if let header = section.header {
                    Text(header)
                        .hushUISectionCap()
                        .foregroundStyle(HushColors.textTertiary)
                        .padding(.horizontal, 12)
                        .padding(.top, sectionIndex == 0 ? 0 : 16)
                        .padding(.bottom, 6)
                }

                ForEach(section.tracks) { track in
                    let isCurrent = playerStore.currentTrack?.id == track.id
                    let _ = lyricsStore?.cacheRevision
                    let hasLyrics = lyricsStore?.hasQuickLocalOrCachedLyrics(for: track) ?? false
                    AlbumTrackRow(
                        track: track,
                        isCurrentTrack: isCurrent,
                        isPlaying: playerStore.isPlaying,
                        hasLyrics: hasLyrics,
                        onActivate: {
                            if isCurrent {
                                playerStore.togglePlayPause()
                            } else {
                                playerStore.playAlbum(album, startingAt: track, shuffled: false)
                            }
                        },
                        onPlayFromHere: {
                            if isCurrent && !playerStore.isPlaying {
                                playerStore.togglePlayPause()
                            } else {
                                playerStore.playAlbum(album, startingAt: track, shuffled: false)
                            }
                        },
                        onPlayNext: {
                            playerStore.queueStore.playNext(track)
                        },
                        onAddToQueue: {
                            playerStore.queueStore.addToQueue(track)
                        },
                        onRevealInFinder: {
                            NSWorkspace.shared.activateFileViewerSelecting([track.url])
                        }
                    )
                }
            }
        }
    }

    // MARK: - Album Footer

    private var albumFooter: some View {
        let moreAlbums = Array(
            libraryStore
                .otherAlbums(byArtist: album.artist, excludingAlbumID: album.id)
                .prefix(4)
        )

        return VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(HushColors.borderHairline)
                .frame(height: 1)

            Text(technicalFooterLine)
                .font(.system(size: 12, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(HushColors.textTertiary)
                .textSelection(.enabled)
                .lineLimit(2)
                .padding(.top, 16)

            if !moreAlbums.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text("More by \(album.artist)")
                        .font(.system(size: 15, weight: .semibold, design: .default))
                        .foregroundStyle(HushColors.textPrimary)

                    HStack(alignment: .top, spacing: 20) {
                        ForEach(moreAlbums) { other in
                            MoreByArtistCard(
                                album: other,
                                artworkCache: libraryStore.artworkCache,
                                reduceMotion: reduceMotion,
                                onSelect: {
                                    onSelectAlbum(other)
                                }
                            )
                        }
                    }
                }
                .padding(.top, 28)
            }
        }
    }

    // MARK: - Derived Formatting & Grouping

    private var metadataSummary: String {
        var parts: [String] = []
        if let year = album.year {
            parts.append(String(year))
        }
        if let genre = album.genre?.trimmingCharacters(in: .whitespacesAndNewlines), !genre.isEmpty {
            parts.append(genre)
        }
        parts.append("\(album.trackCount) \(album.trackCount == 1 ? "track" : "tracks")")
        if album.totalDuration > 0 {
            parts.append(TimeFormatting.formatAlbumDuration(album.totalDuration))
        }
        if let formatSummary = album.primaryFormatSummary {
            parts.append(formatSummary)
        }
        return parts.joined(separator: " · ")
    }

    private var technicalFooterLine: String {
        let count = album.trackCount
        let fileLabel = "\(count) \(album.dominantCodec) \(count == 1 ? "file" : "files")"
        let sizeLabel = TimeFormatting.formatFileSize(album.totalFileSize)
        let pathLabel = Self.abbreviatedPath(for: album.folderURL)
        return "\(fileLabel) · \(sizeLabel) · \(pathLabel)"
    }

    private struct DiscSection: Identifiable {
        let id: String
        let header: String?
        let tracks: [Track]
    }

    private var discSections: [DiscSection] {
        let distinctDiscs = Set(album.tracks.compactMap(\.discNumber))
        guard distinctDiscs.count > 1 else {
            return [DiscSection(id: "single", header: nil, tracks: album.tracks)]
        }

        var orderedKeys: [Int?] = []
        var grouped: [Int?: [Track]] = [:]

        for track in album.tracks {
            let key = track.discNumber
            if grouped[key] == nil {
                orderedKeys.append(key)
                grouped[key] = []
            }
            grouped[key]?.append(track)
        }

        return orderedKeys.map { key in
            let header = key.map { "DISC \($0)" } ?? "DISC"
            let sectionID = key.map { "disc_\($0)" } ?? "disc_none"
            return DiscSection(id: sectionID, header: header, tracks: grouped[key] ?? [])
        }
    }

    private func openAlbumInFocusMode() {
        if playerStore.currentTrack?.albumID != album.id {
            playerStore.playAlbum(album, shuffled: false)
        }
        onOpenFocusModeFromAlbum(album)
    }

    private static func abbreviatedPath(for url: URL) -> String {
        let path = url.standardizedFileURL.path
        let home = NSHomeDirectory()
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}

// MARK: - Subviews

@MainActor
private struct AlbumMoreMenuButton: View {
    let hasTracks: Bool
    let hasCustomArtwork: Bool
    let onPlayNext: () -> Void
    let onAddToQueue: () -> Void
    let onOpenFocusMode: () -> Void
    let onChooseArtwork: () -> Void
    let onRemoveCustomArtwork: () -> Void
    let onRevealInFinder: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)

        Menu {
            Button("Play Next", action: onPlayNext)
                .disabled(!hasTracks)
            Button("Add to Queue", action: onAddToQueue)
                .disabled(!hasTracks)
            Divider()
            Button("Choose Artwork…", action: onChooseArtwork)
            if hasCustomArtwork {
                Button("Remove Custom Artwork", action: onRemoveCustomArtwork)
            }
            Divider()
            Button("Open in Focus Mode", action: onOpenFocusMode)
            Button("Reveal in Finder", action: onRevealInFinder)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(HushColors.textPrimary)
                .frame(width: 34, height: 34)
                .background(shape.fill(isHovered ? HushColors.bgSurfaceHover : HushColors.bgSurface))
                .overlay {
                    shape.strokeBorder(HushColors.borderHairline, lineWidth: 1)
                }
                .contentShape(shape)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering in
            withAnimation(.easeOut(duration: HushMotion.hover)) {
                isHovered = hovering
            }
        }
        .accessibilityLabel("More album actions")
    }
}

@MainActor
private struct AlbumTrackRow: View {
    let track: Track
    let isCurrentTrack: Bool
    let isPlaying: Bool
    let hasLyrics: Bool
    let onActivate: () -> Void
    let onPlayFromHere: () -> Void
    let onPlayNext: () -> Void
    let onAddToQueue: () -> Void
    let onRevealInFinder: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: onActivate) {
            HStack(spacing: 12) {
                leadingColumn
                    .frame(width: 32, alignment: .trailing)

                HStack(spacing: 8) {
                    Text(track.title)
                        .hushUITitle()
                        .foregroundStyle(isCurrentTrack ? HushColors.accentPrimary : HushColors.textPrimary)
                        .lineLimit(1)

                    if hasLyrics {
                        Image(systemName: "quote.bubble")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(HushColors.textTertiary.opacity(0.65))
                            .accessibilityLabel("Has lyrics")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(TimeFormatting.formatTime(track.duration))
                    .font(.system(size: 13, weight: .regular, design: .default))
                    .monospacedDigit()
                    .foregroundStyle(HushColors.textTertiary)
                    .frame(width: 56, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
        }
        .buttonStyle(
            TrackRowButtonStyle(
                isCurrentTrack: isCurrentTrack,
                isMissing: track.isMissingOrUnreadable,
                isHovered: isHovered
            )
        )
        .opacity(track.isMissingOrUnreadable ? 0.45 : 1.0)
        .onHover { hovering in
            guard !track.isMissingOrUnreadable else {
                isHovered = false
                return
            }
            withAnimation(.easeOut(duration: HushMotion.hover)) {
                isHovered = hovering
            }
        }
        .contextMenu {
            Button("Play", action: onPlayFromHere)
            Button("Play Next", action: onPlayNext)
            Button("Add to Queue", action: onAddToQueue)
            Divider()
            Button("Reveal in Finder", action: onRevealInFinder)
        }
    }

    @ViewBuilder
    private var leadingColumn: some View {
        if track.isMissingOrUnreadable {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(HushColors.statusWarning)
                .accessibilityLabel("File missing or unreadable")
        } else if isCurrentTrack {
            StaticPlayingMarker(isPlaying: isPlaying)
        } else if isHovered {
            Image(systemName: "play.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(HushColors.textPrimary)
        } else {
            Text(track.trackNumber.map(String.init) ?? "•")
                .font(.system(size: 13, weight: .regular, design: .default))
                .monospacedDigit()
                .foregroundStyle(HushColors.textTertiary)
        }
    }
}

@MainActor
private struct TrackRowButtonStyle: ButtonStyle {
    let isCurrentTrack: Bool
    let isMissing: Bool
    let isHovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)

        configuration.label
            .background(shape.fill(resolvedBackground(isPressed: configuration.isPressed)))
            .contentShape(shape)
    }

    private func resolvedBackground(isPressed: Bool) -> Color {
        if isMissing {
            return .clear
        }
        if isPressed {
            return HushColors.bgRowPressed
        }
        if isCurrentTrack {
            return HushColors.accentSubtleBg
        }
        if isHovered {
            return HushColors.bgSurfaceHover
        }
        return .clear
    }
}

@MainActor
private struct MoreByArtistCard: View {
    let album: Album
    let artworkCache: ArtworkCache
    let reduceMotion: Bool
    let onSelect: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 8) {
                CachedArtworkView(
                    artworkKey: album.artworkKey,
                    artworkCache: artworkCache,
                    size: 136,
                    pixelSize: 512,
                    cornerRadius: ArtworkSizeTier.grid.cornerRadius,
                    shadow: .grid
                )
                .scaleEffect(reduceMotion ? 1.0 : (isHovered ? 1.015 : 1.0))

                VStack(alignment: .leading, spacing: 2) {
                    Text(album.title)
                        .hushUIBodyMedium()
                        .foregroundStyle(HushColors.textPrimary)
                        .lineLimit(1)

                    if let year = album.year {
                        Text(String(year))
                            .font(.system(size: 12, weight: .regular, design: .default))
                            .monospacedDigit()
                            .foregroundStyle(HushColors.textTertiary)
                            .lineLimit(1)
                    }
                }
                .frame(width: 136, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: HushMotion.hover)) {
                isHovered = hovering
            }
        }
    }
}
