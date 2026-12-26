import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Right-side Queue / Up Next slide-over panel (`340px` fixed width) implementing Quiet Room v2 Section 3.6.
///
/// Strictly separates `NOW PLAYING`, user-added `PLAY NEXT` tracks (with drag-and-drop reorder),
/// and the honest dynamic source (`FROM «ALBUM»`), with a pinned footer for `When queue ends:`.
@MainActor
public struct QueueSlideOverView: View {
    public let playerStore: PlayerStore
    public let artworkCache: ArtworkCache
    public let topHeaderPadding: CGFloat
    public let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draggedManualIndex: Int?
    @State private var dropInsertionIndex: Int?

    private let manualRowHeight: CGFloat = 48
    private let sourceRowHeight: CGFloat = 44

    public init(
        playerStore: PlayerStore,
        artworkCache: ArtworkCache,
        topHeaderPadding: CGFloat = 14,
        onClose: @escaping () -> Void
    ) {
        self.playerStore = playerStore
        self.artworkCache = artworkCache
        self.topHeaderPadding = topHeaderPadding
        self.onClose = onClose
    }

    private var queueStore: QueueStore {
        playerStore.queueStore
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar

            Rectangle()
                .fill(HushColors.borderHairline)
                .frame(height: 1)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 24) {
                    nowPlayingSection

                    if !queueStore.manualUpNext.isEmpty {
                        playNextSection
                    }

                    if let source = queueStore.source {
                        sourceSection(source: source)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)

            Rectangle()
                .fill(HushColors.borderHairline)
                .frame(height: 1)

            footerBar
        }
        .frame(width: HushLayout.queuePanelWidth)
        .frame(maxHeight: .infinity)
        .background {
            ChromeGlassSurface()
                .shadow(color: .black.opacity(0.45), radius: 20, x: -8, y: 0)
        }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(HushColors.borderHairline)
                .frame(width: 1)
        }
    }

    // MARK: - Top Header (52px)

    private var headerBar: some View {
        HStack(spacing: 12) {
            Text("Queue")
                .hushSectionTitle()
                .foregroundStyle(HushColors.textPrimary)

            Spacer(minLength: 8)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(
                HushGhostButtonStyle(
                    height: 28,
                    horizontalPadding: 8,
                    foregroundColor: HushColors.textSecondary
                )
            )
            .accessibilityLabel("Close Queue")
        }
        .padding(.horizontal, 16)
        .frame(height: HushLayout.toolbarHeight)
        .padding(.top, topHeaderPadding)
    }

    // MARK: - Section 1: NOW PLAYING

    private var nowPlayingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("NOW PLAYING")
                .hushUISectionCap()
                .foregroundStyle(HushColors.textTertiary)

            if let current = queueStore.nowPlaying {
                QueueNowPlayingRow(
                    track: current,
                    isPlaying: playerStore.isPlaying,
                    artworkCache: artworkCache
                )
            } else {
                Text("Nothing playing")
                    .hushUIBody()
                    .foregroundStyle(HushColors.textTertiary)
                    .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Section 2: PLAY NEXT

    private var playNextSection: some View {
        let tracks = queueStore.manualUpNext

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text("PLAY NEXT")
                    .hushUISectionCap()
                    .foregroundStyle(HushColors.textTertiary)

                Spacer(minLength: 8)

                QueueQuietActionButton(title: "Clear") {
                    draggedManualIndex = nil
                    dropInsertionIndex = nil
                    queueStore.clearManualUpNext()
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                    QueueManualRow(
                        track: track,
                        rowHeight: manualRowHeight,
                        artworkCache: artworkCache,
                        isDragging: draggedManualIndex == index,
                        onPlay: {
                            playerStore.playManualTrack(at: index)
                        },
                        onRemove: {
                            draggedManualIndex = nil
                            dropInsertionIndex = nil
                            queueStore.removeManualTrack(at: IndexSet(integer: index))
                        },
                        onRevealInFinder: {
                            NSWorkspace.shared.activateFileViewerSelecting([track.url])
                        }
                    )
                    .onDrag {
                        draggedManualIndex = index
                        return NSItemProvider(object: String(index) as NSString)
                    }
                }
            }
            .overlay(alignment: .top) {
                if let insertionOffsetY = resolvedInsertionIndicatorY(itemCount: tracks.count) {
                    Rectangle()
                        .fill(HushColors.accentPrimary)
                        .frame(height: 2)
                        .frame(maxWidth: .infinity)
                        .offset(y: insertionOffsetY)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(
                of: [.text],
                delegate: QueueManualDropDelegate(
                    itemCount: tracks.count,
                    rowHeight: manualRowHeight,
                    draggedIndex: $draggedManualIndex,
                    dropInsertionIndex: $dropInsertionIndex,
                    onMove: { sourceOffsets, destination in
                        withAnimation(
                            HushMotion.animation(
                                HushMotion.easeSettle(duration: HushMotion.pressRelease),
                                reduceMotion: reduceMotion
                            )
                        ) {
                            queueStore.moveManualTracks(from: sourceOffsets, to: destination)
                        }
                    }
                )
            )
            .onChange(of: tracks.count) { _, _ in
                draggedManualIndex = nil
                dropInsertionIndex = nil
            }
        }
    }

    private func resolvedInsertionIndicatorY(itemCount: Int) -> CGFloat? {
        guard let insertionIndex = dropInsertionIndex else { return nil }
        if let sourceIndex = draggedManualIndex,
           insertionIndex == sourceIndex || insertionIndex == sourceIndex + 1 {
            return nil
        }

        let clamped = max(0, min(itemCount, insertionIndex))
        if clamped == 0 {
            return 0
        }
        if clamped == itemCount {
            return CGFloat(clamped) * manualRowHeight - 2
        }
        return CGFloat(clamped) * manualRowHeight - 1
    }

    // MARK: - Section 3: Dynamic Honest Source

    private func sourceSection(source: QueueSource) -> some View {
        let upcoming = queueStore.sourceUpcoming

        return VStack(alignment: .leading, spacing: 8) {
            Text(source.displayTitle)
                .hushUISectionCap()
                .foregroundStyle(HushColors.textTertiary)
                .lineLimit(1)
                .truncationMode(.tail)

            if upcoming.isEmpty {
                Text("End of album")
                    .hushUIBody()
                    .foregroundStyle(HushColors.textTertiary)
                    .padding(.vertical, 4)
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(Array(upcoming.enumerated()), id: \.offset) { index, track in
                        QueueSourceRow(
                            track: track,
                            rowHeight: sourceRowHeight,
                            artworkCache: artworkCache,
                            onPlay: {
                                playerStore.playSourceTrack(at: index)
                            },
                            onPlayNext: {
                                queueStore.playNext(track)
                            },
                            onRevealInFinder: {
                                NSWorkspace.shared.activateFileViewerSelecting([track.url])
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Pinned Footer (52px)

    private var footerBar: some View {
        HStack(spacing: 8) {
            Text("When queue ends:")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(HushColors.textTertiary)
                .lineLimit(1)

            Spacer(minLength: 4)

            QueueEndBehaviorControl(
                selectedBehavior: queueStore.endBehavior,
                onSelect: { mode in
                    playerStore.setEndBehavior(mode)
                }
            )
        }
        .padding(.horizontal, 12)
        .frame(height: HushLayout.toolbarHeight)
    }
}

// MARK: - Subviews

@MainActor
private struct QueueNowPlayingRow: View {
    let track: Track
    let isPlaying: Bool
    let artworkCache: ArtworkCache

    var body: some View {
        HStack(spacing: 10) {
            CachedArtworkView(
                artworkKey: track.artworkKey,
                artworkCache: artworkCache,
                size: 40,
                pixelSize: 120,
                cornerRadius: HushLayout.badgeCornerRadius
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .hushUITitle()
                    .foregroundStyle(HushColors.accentPrimary)
                    .lineLimit(1)

                Text(track.artist)
                    .hushUIBody()
                    .foregroundStyle(HushColors.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            StaticPlayingMarker(isPlaying: isPlaying)
                .padding(.leading, 4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)
                .fill(HushColors.accentSubtleBg)
        }
    }
}

@MainActor
private struct QueueManualRow: View {
    let track: Track
    let rowHeight: CGFloat
    let artworkCache: ArtworkCache
    let isDragging: Bool
    let onPlay: () -> Void
    let onRemove: () -> Void
    let onRevealInFinder: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)

        HStack(spacing: 10) {
            if isHovered {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(HushColors.textTertiary)
                    .accessibilityHidden(true)
            }

            CachedArtworkView(
                artworkKey: track.artworkKey,
                artworkCache: artworkCache,
                size: 40,
                pixelSize: 120,
                cornerRadius: HushLayout.badgeCornerRadius
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(HushColors.textPrimary)
                    .lineLimit(1)

                Text(track.artist)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(HushColors.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isHovered {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(HushColors.textTertiary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(track.title) from Play Next")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: rowHeight)
        .background {
            shape.fill(isHovered ? HushColors.bgSurfaceHover : Color.clear)
        }
        .contentShape(shape)
        .opacity(isDragging ? 0.55 : 1.0)
        .onHover { hovering in
            withAnimation(
                HushMotion.animation(.easeOut(duration: HushMotion.hover), reduceMotion: reduceMotion)
            ) {
                isHovered = hovering
            }
        }
        .onTapGesture(perform: onPlay)
        .contextMenu {
            Button("Remove from Queue", action: onRemove)
            Divider()
            Button("Reveal in Finder", action: onRevealInFinder)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Play", onPlay)
        .accessibilityAction(named: "Remove from Play Next", onRemove)
    }
}

@MainActor
private struct QueueSourceRow: View {
    let track: Track
    let rowHeight: CGFloat
    let artworkCache: ArtworkCache
    let onPlay: () -> Void
    let onPlayNext: () -> Void
    let onRevealInFinder: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)

        Button(action: onPlay) {
            HStack(spacing: 10) {
                CachedArtworkView(
                    artworkKey: track.artworkKey,
                    artworkCache: artworkCache,
                    size: 36,
                    pixelSize: 120,
                    cornerRadius: HushLayout.badgeCornerRadius
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(HushColors.textPrimary)
                        .lineLimit(1)

                    Text(track.artist)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(HushColors.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(TimeFormatting.formatTime(track.duration))
                    .hushMonoDigits(size: 12, weight: .regular, tracking: 0.12)
                    .foregroundStyle(HushColors.textTertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: rowHeight)
            .background {
                shape.fill(isHovered ? HushColors.bgSurfaceHover : Color.clear)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(
                HushMotion.animation(.easeOut(duration: HushMotion.hover), reduceMotion: reduceMotion)
            ) {
                isHovered = hovering
            }
        }
        .contextMenu {
            Button("Play Next", action: onPlayNext)
            Divider()
            Button("Reveal in Finder", action: onRevealInFinder)
        }
    }
}

@MainActor
private struct QueueQuietActionButton: View {
    let title: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HushLayout.badgeCornerRadius, style: .continuous)

        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isHovered ? HushColors.textPrimary : HushColors.textTertiary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background {
                    shape.fill(isHovered ? HushColors.bgSurfaceHover : Color.clear)
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(
                HushMotion.animation(.easeOut(duration: HushMotion.hover), reduceMotion: reduceMotion)
            ) {
                isHovered = hovering
            }
        }
    }
}

@MainActor
private struct QueueEndBehaviorControl: View {
    let selectedBehavior: QueueEndBehavior
    let onSelect: (QueueEndBehavior) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(QueueEndBehavior.allCases) { mode in
                QueueEndBehaviorSegment(
                    mode: mode,
                    isSelected: selectedBehavior == mode,
                    action: { onSelect(mode) }
                )
            }
        }
        .padding(2)
        .background {
            RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)
                .fill(HushColors.bgSurface.opacity(0.65))
        }
        .overlay {
            RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)
                .strokeBorder(HushColors.borderHairline, lineWidth: 1)
        }
    }
}

@MainActor
private struct QueueEndBehaviorSegment: View {
    let mode: QueueEndBehavior
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HushLayout.badgeCornerRadius, style: .continuous)

        Button(action: action) {
            Text(mode.label)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(
                    isSelected
                        ? HushColors.accentPrimary
                        : (isHovered ? HushColors.textPrimary : HushColors.textSecondary)
                )
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background {
                    shape.fill(
                        isSelected
                            ? HushColors.accentSubtleBg
                            : (isHovered ? HushColors.bgSurfaceHover : Color.clear)
                    )
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(
                HushMotion.animation(.easeOut(duration: HushMotion.hover), reduceMotion: reduceMotion)
            ) {
                isHovered = hovering
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Drag-and-Drop Delegate

@MainActor
private struct QueueManualDropDelegate: DropDelegate {
    let itemCount: Int
    let rowHeight: CGFloat
    @Binding var draggedIndex: Int?
    @Binding var dropInsertionIndex: Int?
    let onMove: (IndexSet, Int) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        draggedIndex != nil && info.hasItemsConforming(to: [.text])
    }

    func dropEntered(info: DropInfo) {
        dropInsertionIndex = insertionIndex(for: info.location)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        dropInsertionIndex = insertionIndex(for: info.location)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        dropInsertionIndex = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        let destination = insertionIndex(for: info.location)
        defer {
            draggedIndex = nil
            dropInsertionIndex = nil
        }

        guard let sourceIndex = draggedIndex,
              sourceIndex >= 0,
              sourceIndex < itemCount else {
            return false
        }

        if destination != sourceIndex && destination != sourceIndex + 1 {
            onMove(IndexSet(integer: sourceIndex), destination)
        }
        return true
    }

    private func insertionIndex(for location: CGPoint) -> Int {
        guard rowHeight > 0 else { return 0 }
        let raw = Int((location.y / rowHeight).rounded())
        return max(0, min(itemCount, raw))
    }
}
