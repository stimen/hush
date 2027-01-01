import AppKit
import SwiftUI

/// Full-quality album cover inspect screen.
/// The original cover is the hero: `1:1` fit, `0px` corners, `1px` frame, paper/matte stage.
/// Chrome stays a thin catalog ledger so the artwork remains the only large object on screen.
@MainActor
public struct EditorialCoverInspectView: View {
    public let playerStore: PlayerStore
    public let libraryStore: LibraryStore
    public let onClose: () -> Void
    public let onOpenArchive: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n

    @State private var originalImage: NSImage?
    @State private var originalPixelWidth: Int = 0
    @State private var originalPixelHeight: Int = 0
    @State private var loadedTaskID: String?
    @State private var wasFromMemory: Bool = true
    @State private var isOriginalVisible: Bool = false

    public init(
        playerStore: PlayerStore,
        libraryStore: LibraryStore,
        onClose: @escaping () -> Void,
        onOpenArchive: @escaping () -> Void
    ) {
        self.playerStore = playerStore
        self.libraryStore = libraryStore
        self.onClose = onClose
        self.onOpenArchive = onOpenArchive
    }

    public var body: some View {
        ZStack {
            palette.artworkStage
                .ignoresSafeArea()

            if let track = playerStore.currentTrack {
                inspectLayout(for: track)
            } else {
                EditorialEmptyStateView(
                    catalogTag: "\(l10n.navCover) · \(l10n.statusStandby)",
                    title: l10n.noRecordCued,
                    message: l10n.coverInspectStandbyMessage,
                    primaryActionTitle: l10n.actionOpenArchive,
                    primaryAction: onOpenArchive
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func inspectLayout(for track: Track) -> some View {
        let artworkCache = libraryStore.artworkCache
        let revision = artworkCache.revision(forKey: track.artworkKey)
        let taskID = "\(track.artworkKey)_original_\(revision)"

        return VStack(spacing: 0) {
            headerBar(for: track)
            coverStage(for: track)
            captionBar(for: track)
        }
        .task(id: taskID) {
            await loadOriginalArtwork(for: track, taskID: taskID)
        }
    }

    private func headerBar(for track: Track) -> some View {
        HStack(spacing: EditorialVinylSpacing.gutterMD) {
            Text(headerCatalogLabel)
                .editorialLabelSM()
                .foregroundStyle(palette.textPrimary)
                .monospacedDigit()
                .lineLimit(1)

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            EditorialOutlineButton(l10n.actionClose, action: onClose)
                .accessibilityLabel(l10n.actionClose)
        }
        .padding(.horizontal, EditorialVinylSpacing.pageMargin)
        .padding(.vertical, EditorialVinylSpacing.gutterMD)
        .background(palette.canvas)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.borderPrimary)
                .frame(height: EditorialVinylSpacing.borderPrimary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(l10n.navCover), \(track.albumTitle)")
    }

    private var headerCatalogLabel: String {
        if originalPixelWidth > 0, originalPixelHeight > 0 {
            return "\(l10n.navCover) · \(originalPixelWidth)×\(originalPixelHeight)"
        }
        return l10n.navCover
    }

    private func coverStage(for track: Track) -> some View {
        GeometryReader { geometry in
            let stagePadding = EditorialVinylSpacing.gutterXL
            let coverSide = max(
                120,
                min(geometry.size.width - stagePadding * 2, geometry.size.height - stagePadding * 2)
            )
            let artworkCache = libraryStore.artworkCache
            let revision = artworkCache.revision(forKey: track.artworkKey)
            let taskID = "\(track.artworkKey)_original_\(revision)"
            let isLoadedForCurrentKey = loadedTaskID == taskID
            let resolvedOriginal = isLoadedForCurrentKey
                ? originalImage
                : artworkCache.cachedOriginalImage(forKey: track.artworkKey)
            let shouldAnimate = isLoadedForCurrentKey && !wasFromMemory && !reduceMotion

            ZStack {
                palette.artworkStage

                Button(action: onClose) {
                    ZStack {
                        EditorialArtworkFrame(
                            artworkKey: track.artworkKey,
                            artworkCache: artworkCache,
                            pixelSize: 960,
                            fillSpace: false,
                            imageContentMode: .fit
                        )

                        if let resolvedOriginal {
                            Image(nsImage: resolvedOriginal)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .opacity(shouldAnimate ? (isOriginalVisible ? 1.0 : 0.0) : 1.0)
                        }
                    }
                    .aspectRatio(1, contentMode: .fit)
                    .frame(width: coverSide, height: coverSide)
                    .overlay {
                        Rectangle()
                            .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hushPointerCursor()
                .help(l10n.helpCloseCoverInspect)
                .accessibilityLabel(l10n.helpCloseCoverInspect)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func captionBar(for track: Track) -> some View {
        HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterMD) {
            EditorialVermilionMarker(isPlaying: playerStore.isPlaying, size: 6)

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .editorialTitleMD()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text("\(track.artist.uppercased()) — \(track.albumTitle.uppercased())")
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            Text(EditorialVinylFormatting.resolutionBadge(for: track.format))
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, EditorialVinylSpacing.pageMargin)
        .padding(.vertical, EditorialVinylSpacing.gutterMD)
        .background(palette.canvas)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.borderPrimary)
                .frame(height: EditorialVinylSpacing.borderPrimary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(track.title), \(track.artist), \(track.albumTitle)")
    }

    private func loadOriginalArtwork(for track: Track, taskID: String) async {
        let cache = libraryStore.artworkCache

        if let cached = cache.cachedOriginalImage(forKey: track.artworkKey) {
            let size = cache.cachedOriginalPixelSize(forKey: track.artworkKey) ?? (0, 0)
            if loadedTaskID != taskID || originalImage !== cached {
                wasFromMemory = true
                loadedTaskID = taskID
                originalImage = cached
                originalPixelWidth = size.width
                originalPixelHeight = size.height
                isOriginalVisible = true
            }
            return
        }

        originalImage = nil
        originalPixelWidth = 0
        originalPixelHeight = 0
        isOriginalVisible = false

        let result = await cache.loadOriginalImage(forKey: track.artworkKey)
        guard !Task.isCancelled else { return }

        wasFromMemory = result.wasFromMemory
        loadedTaskID = taskID
        originalImage = result.image
        originalPixelWidth = result.pixelWidth
        originalPixelHeight = result.pixelHeight

        if result.image != nil {
            if result.wasFromMemory || reduceMotion {
                isOriginalVisible = true
            } else {
                isOriginalVisible = false
                withAnimation(EditorialVinylMotion.emilEaseOut(duration: 0.16)) {
                    isOriginalVisible = true
                }
            }
        } else {
            isOriginalVisible = false
        }
    }
}
