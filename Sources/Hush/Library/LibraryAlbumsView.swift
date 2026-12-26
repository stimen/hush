import AppKit
import SwiftUI

/// Adaptive album grid screen (SPEC Sections 3.1 & 3.2).
@MainActor
public struct LibraryAlbumsView: View {
    public let libraryStore: LibraryStore
    public let currentlyPlayingAlbumID: String?
    public let isPlaying: Bool
    public let hasMiniPlayer: Bool
    public let isCompactWindow: Bool
    public let hiddenArtworkAnchorID: String?

    @Binding public var visibleAlbumIDs: Set<String>
    @Binding public var scrollOffsetY: CGFloat

    public let onSelectAlbum: (Album) -> Void
    public let onPlayAlbum: (Album, Bool) -> Void
    public let onAddAlbumToQueue: (Album) -> Void
    public let onOpenFocusModeFromCell: (Album) -> Void

    public init(
        libraryStore: LibraryStore,
        currentlyPlayingAlbumID: String?,
        isPlaying: Bool,
        hasMiniPlayer: Bool,
        isCompactWindow: Bool,
        hiddenArtworkAnchorID: String?,
        visibleAlbumIDs: Binding<Set<String>>,
        scrollOffsetY: Binding<CGFloat>,
        onSelectAlbum: @escaping (Album) -> Void,
        onPlayAlbum: @escaping (Album, Bool) -> Void,
        onAddAlbumToQueue: @escaping (Album) -> Void,
        onOpenFocusModeFromCell: @escaping (Album) -> Void
    ) {
        self.libraryStore = libraryStore
        self.currentlyPlayingAlbumID = currentlyPlayingAlbumID
        self.isPlaying = isPlaying
        self.hasMiniPlayer = hasMiniPlayer
        self.isCompactWindow = isCompactWindow
        self.hiddenArtworkAnchorID = hiddenArtworkAnchorID
        self._visibleAlbumIDs = visibleAlbumIDs
        self._scrollOffsetY = scrollOffsetY
        self.onSelectAlbum = onSelectAlbum
        self.onPlayAlbum = onPlayAlbum
        self.onAddAlbumToQueue = onAddAlbumToQueue
        self.onOpenFocusModeFromCell = onOpenFocusModeFromCell
    }

    private var gridColumns: [GridItem] {
        if libraryStore.isCompactGrid {
            return [GridItem(.adaptive(minimum: 136, maximum: 176), spacing: 20)]
        }
        return [GridItem(.adaptive(minimum: isCompactWindow ? 156 : 168, maximum: 220), spacing: 24)]
    }

    public var body: some View {
        ScrollView {
            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: HushLayout.gridRowSpacing) {
                ForEach(libraryStore.sortedAlbums) { album in
                    AlbumGridCard(
                        album: album,
                        artworkCache: libraryStore.artworkCache,
                        isCurrentAlbum: album.id == currentlyPlayingAlbumID,
                        isPlaying: isPlaying && album.id == currentlyPlayingAlbumID,
                        isArtworkHidden: hiddenArtworkAnchorID == FocusArtworkAnchorID.albumCell(album.id),
                        onAppear: { visibleAlbumIDs.insert(album.id) },
                        onDisappear: { visibleAlbumIDs.remove(album.id) },
                        onSelect: { onSelectAlbum(album) },
                        onPlay: { shuffled in onPlayAlbum(album, shuffled) },
                        onAddToQueue: { onAddAlbumToQueue(album) },
                        onOpenFocusMode: { onOpenFocusModeFromCell(album) },
                        hasCustomArtwork: libraryStore.hasCustomArtwork(forAlbumID: album.id),
                        onChooseArtwork: { libraryStore.chooseCustomArtwork(for: album) },
                        onRemoveCustomArtwork: { libraryStore.removeCustomArtwork(for: album) }
                    )
                }
            }
            .padding(.horizontal, HushLayout.contentHorizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, hasMiniPlayer ? 104 : 32)
        }
        .background(HushColors.bgCanvas)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, newValue in
            scrollOffsetY = max(0, newValue)
        }
    }
}

// MARK: - Album Grid Card

@MainActor
private struct AlbumGridCard: View {
    let album: Album
    let artworkCache: ArtworkCache
    let isCurrentAlbum: Bool
    let isPlaying: Bool
    let isArtworkHidden: Bool

    let onAppear: () -> Void
    let onDisappear: () -> Void
    let onSelect: () -> Void
    let onPlay: (Bool) -> Void
    let onAddToQueue: () -> Void
    let onOpenFocusMode: () -> Void
    let hasCustomArtwork: Bool
    let onChooseArtwork: () -> Void
    let onRemoveCustomArtwork: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                Button(action: onSelect) {
                    CachedArtworkView(
                        artworkKey: album.artworkKey,
                        artworkCache: artworkCache,
                        size: nil,
                        pixelSize: 440,
                        cornerRadius: 8,
                        shadow: .grid
                    )
                    .opacity(isArtworkHidden ? 0 : 1)
                }
                .buttonStyle(AlbumArtworkCardButtonStyle(isHovered: isHovered, reduceMotion: reduceMotion))
                .reportFocusArtworkAnchor(
                    id: FocusArtworkAnchorID.albumCell(album.id),
                    cornerRadius: 8
                )
                .hushPointerCursor()

                // Top-right Focus expand button (Route A) on the currently playing cell.
                if isCurrentAlbum {
                    VStack {
                        HStack {
                            Spacer()
                            Button(action: onOpenFocusMode) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(HushColors.textPrimary)
                                    .frame(width: 28, height: 28)
                                    .background(
                                        Circle()
                                            .fill(Color.black.opacity(0.58))
                                            .overlay {
                                                Circle().strokeBorder(HushColors.borderHairline, lineWidth: 1)
                                            }
                                    )
                            }
                            .buttonStyle(GridOverlayCircleButtonStyle(reduceMotion: reduceMotion))
                            .help("Open in Focus Mode")
                            .opacity(isHovered ? 1 : 0)
                            .allowsHitTesting(isHovered)
                            .animation(
                                reduceMotion ? nil : .easeOut(duration: HushMotion.playButtonHover),
                                value: isHovered
                            )
                        }
                        Spacer()
                    }
                    .padding(10)
                }

                // Bottom-right Play button on hover.
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            onPlay(false)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(HushColors.accentOnFill)
                                .offset(x: 1)
                                .frame(width: 36, height: 36)
                                .background(
                                    Circle()
                                        .fill(HushColors.accentPrimary)
                                )
                                .shadow(color: .black.opacity(0.35), radius: 6, x: 0, y: 3)
                        }
                        .buttonStyle(GridOverlayCircleButtonStyle(reduceMotion: reduceMotion))
                        .help("Play \(album.title)")
                        .opacity(isHovered ? 1 : 0)
                        .allowsHitTesting(isHovered)
                        .animation(
                            reduceMotion ? nil : .easeOut(duration: HushMotion.playButtonHover),
                            value: isHovered
                        )
                    }
                }
                .padding(10)
            }

            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(album.title)
                        .hushUITitle()
                        .foregroundStyle(isCurrentAlbum ? HushColors.accentPrimary : HushColors.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(album.artist)
                        .hushUIBody()
                        .foregroundStyle(HushColors.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 54, maxHeight: 54, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(album.title) by \(album.artist)")
        .accessibilityValue(isCurrentAlbum ? (isPlaying ? "Playing" : "Paused") : "")
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: HushMotion.hover)) {
                    isHovered = hovering
                }
            }
        }
        .onAppear(perform: onAppear)
        .onDisappear(perform: onDisappear)
        .contextMenu {
            Button {
                onPlay(false)
            } label: {
                Label("Play", systemImage: "play.fill")
            }

            Button {
                onPlay(true)
            } label: {
                Label("Shuffle", systemImage: "shuffle")
            }

            Button(action: onOpenFocusMode) {
                Label("Open in Focus Mode", systemImage: "arrow.up.left.and.arrow.down.right")
            }

            Divider()

            Button(action: onAddToQueue) {
                Label("Add to Queue", systemImage: "text.append")
            }

            Divider()

            Button(action: onChooseArtwork) {
                Label("Choose Artwork…", systemImage: "photo")
            }

            if hasCustomArtwork {
                Button(action: onRemoveCustomArtwork) {
                    Label("Remove Custom Artwork", systemImage: "trash")
                }
            }

            Divider()

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([album.folderURL])
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
        }
    }
}

// MARK: - Card Button Styles

@MainActor
private struct AlbumArtworkCardButtonStyle: ButtonStyle {
    let isHovered: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: ArtworkSizeTier.grid.cornerRadius, style: .continuous)
        let scale: CGFloat = {
            guard !reduceMotion else { return 1.0 }
            if configuration.isPressed { return 0.985 }
            if isHovered { return 1.015 }
            return 1.0
        }()
        let brightnessDelta: Double = {
            if configuration.isPressed { return -0.04 }
            if isHovered { return 0.02 }
            return 0.0
        }()

        configuration.label
            .overlay {
                shape
                    .strokeBorder(
                        Color.white.opacity(isHovered && !configuration.isPressed ? 0.14 : 0),
                        lineWidth: 1
                    )
            }
            .brightness(brightnessDelta)
            .shadow(
                color: .black.opacity(isHovered && !configuration.isPressed ? 0.28 : 0),
                radius: 18,
                x: 0,
                y: 12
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
    }
}

@MainActor
private struct GridOverlayCircleButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.94 : 1.0)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(
                configuration.isPressed
                    ? .linear(duration: 0.016)
                    : (reduceMotion ? nil : HushMotion.easeSettle(duration: HushMotion.pressRelease)),
                value: configuration.isPressed
            )
    }
}
