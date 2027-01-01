import SwiftUI

/// Editorial Vinyl Sleeve — Queue / Next Side archival record ledger table.
/// Displays strictly separated playback sections (`01 / NOW PLAYING`, `02 / UP NEXT`,
/// `03 / REMAINING ALBUM`) with flat rectangular mode toggles and tabular runtime totals.
@MainActor
public struct EditorialQueueNextSideView: View {
    public let playerStore: PlayerStore
    public let libraryStore: LibraryStore
    public let topClearance: CGFloat
    public let onOpenArchive: () -> Void
    public let onOpenFocusMode: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var hoveredManualIndex: Int?
    @State private var hoveredSourceIndex: Int?
    @State private var isNowPlayingHovered: Bool = false

    public init(
        playerStore: PlayerStore,
        libraryStore: LibraryStore,
        topClearance: CGFloat = 20,
        onOpenArchive: @escaping () -> Void,
        onOpenFocusMode: @escaping () -> Void
    ) {
        self.playerStore = playerStore
        self.libraryStore = libraryStore
        self.topClearance = topClearance
        self.onOpenArchive = onOpenArchive
        self.onOpenFocusMode = onOpenFocusMode
    }

    public var body: some View {
        let queueStore = playerStore.queueStore
        let isCompletelyEmpty = playerStore.currentTrack == nil
            && queueStore.manualUpNext.isEmpty
            && queueStore.sourceUpcoming.isEmpty

        GeometryReader { geometry in
            let showArtistColumn = geometry.size.width >= 620

            VStack(spacing: 0) {
                ledgerHeader
                    .padding(.top, topClearance + EditorialVinylSpacing.gutterMD)
                    .padding(.horizontal, EditorialVinylSpacing.pageMargin)

                if isCompletelyEmpty {
                    EditorialEmptyStateView(
                        catalogTag: l10n.navQueue,
                        title: l10n.queueEmptyTitle,
                        message: l10n.queueEmptyMessage,
                        primaryActionTitle: l10n.actionOpenArchive,
                        primaryAction: onOpenArchive
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterXL) {
                            nowPlayingSection(showArtistColumn: showArtistColumn)

                            upNextSection(showArtistColumn: showArtistColumn)

                            remainingAlbumSection(showArtistColumn: showArtistColumn)
                        }
                        .padding(.horizontal, EditorialVinylSpacing.pageMargin)
                        .padding(.vertical, EditorialVinylSpacing.gutterXL)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    ledgerFooter
                        .padding(.horizontal, EditorialVinylSpacing.pageMargin)
                        .padding(.bottom, EditorialVinylSpacing.pageMargin)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.canvas)
        }
        .background(palette.canvas.ignoresSafeArea())
    }

    // MARK: - Top Header & Flat Rectangular Toggles

    private var ledgerHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: EditorialVinylSpacing.gutterLG) {
                headerTitleBlock
                Spacer(minLength: EditorialVinylSpacing.gutterMD)
                headerTogglesCluster
            }

            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterMD) {
                headerTitleBlock
                headerTogglesCluster
            }
        }
        .padding(.bottom, EditorialVinylSpacing.gutterLG)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.borderPrimary)
                .frame(height: EditorialVinylSpacing.borderPrimary)
        }
    }

    private var headerTitleBlock: some View {
        Text(l10n.queueTitle)
            .editorialDisplayLG()
            .foregroundStyle(palette.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var headerTogglesCluster: some View {
        let queueStore = playerStore.queueStore
        let isStopAfterQueue = queueStore.endBehavior == .stop
        let repeatLabel = l10n.repeatModeLabel(queueStore.endBehavior)
        let isRepeatActive = queueStore.endBehavior != .stop
        let isShuffleOn = queueStore.isShuffleEnabled

        return HStack(spacing: EditorialVinylSpacing.gutterSM) {
            EditorialOutlineButton(
                l10n.stopAfterQueueLabel(isOn: isStopAfterQueue),
                isActive: isStopAfterQueue,
                showVermilionIndicator: true
            ) {
                playerStore.setEndBehavior(isStopAfterQueue ? .nextAlbum : .stop)
            }

            EditorialOutlineButton(
                repeatLabel,
                isActive: isRepeatActive,
                showVermilionIndicator: true
            ) {
                let nextBehavior: QueueEndBehavior
                switch queueStore.endBehavior {
                case .stop:
                    nextBehavior = .repeatSource
                case .repeatSource:
                    nextBehavior = .nextAlbum
                case .nextAlbum:
                    nextBehavior = .stop
                }
                playerStore.setEndBehavior(nextBehavior)
            }

            EditorialOutlineButton(
                l10n.shuffleLabel(isOn: isShuffleOn),
                isActive: isShuffleOn,
                showVermilionIndicator: true
            ) {
                queueStore.toggleShuffle()
            }
        }
    }

    // MARK: - Section 01: NOW PLAYING

    private func nowPlayingSection(showArtistColumn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterSM) {
                HStack(spacing: EditorialVinylSpacing.gutterXS) {
                    EditorialVermilionMarker(isPlaying: playerStore.isPlaying, size: 8)

                    Text(l10n.queueSectionNowPlaying)
                        .editorialLabelSM()
                        .foregroundStyle(palette.textPrimary)
                }

                Spacer(minLength: EditorialVinylSpacing.gutterSM)
            }
            .padding(.bottom, EditorialVinylSpacing.gutterXS)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(height: EditorialVinylSpacing.borderPrimary)
            }

            if let track = playerStore.currentTrack {
                Button(action: onOpenFocusMode) {
                    ledgerRow(
                        indexCode: trackNumberCode(for: track, fallbackIndex: 0),
                        track: track,
                        isHighlighted: true,
                        isHovered: isNowPlayingHovered,
                        showArtistColumn: showArtistColumn,
                        trailingRemoveAction: nil
                    )
                }
                .buttonStyle(.plain)
                .hushPointerCursor()
                .onHover { isNowPlayingHovered = $0 }
                .help("Open Now Playing: \(track.title)")
            } else {
                quietEmptyRow(l10n.queueNoRecordSpinning)
            }
        }
    }

    // MARK: - Section 02: UP NEXT (Manual Queue)

    private func upNextSection(showArtistColumn: Bool) -> some View {
        let manualTracks = playerStore.queueStore.manualUpNext
        let totalDuration = manualTracks.reduce(0) { $0 + $1.duration }
        let summaryText = "\(l10n.tracksPlainCount(manualTracks.count)) · \(EditorialVinylFormatting.formatEditorialDuration(totalDuration))"

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterMD) {
                Text(l10n.queueSectionUpNext)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textPrimary)

                Spacer(minLength: EditorialVinylSpacing.gutterSM)

                Text(summaryText)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                    .monospacedDigit()
                    .editorialNumericTransition(value: summaryText)
                    .lineLimit(1)

                if !manualTracks.isEmpty {
                    Button {
                        playerStore.queueStore.clearManualUpNext()
                    } label: {
                        Text(l10n.actionClear)
                            .editorialLabelSM()
                            .foregroundStyle(palette.textPrimary)
                            .padding(.horizontal, EditorialVinylSpacing.gutterSM)
                            .padding(.vertical, 2)
                            .overlay {
                                Rectangle()
                                    .strokeBorder(palette.borderPrimary, lineWidth: 1)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(EditorialTactileButtonStyle())
                    .hushPointerCursor()
                    .accessibilityLabel("Clear Up Next queue")
                }
            }
            .padding(.bottom, EditorialVinylSpacing.gutterXS)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(height: EditorialVinylSpacing.borderPrimary)
            }

            if manualTracks.isEmpty {
                quietEmptyRow(l10n.queueNoManualTracks)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(manualTracks.enumerated()), id: \.offset) { index, track in
                        ledgerRow(
                            indexCode: trackNumberCode(for: track, fallbackIndex: index),
                            track: track,
                            isHighlighted: false,
                            isHovered: hoveredManualIndex == index,
                            showArtistColumn: showArtistColumn,
                            onSelect: {
                                playerStore.playManualTrack(at: index)
                            },
                            trailingRemoveAction: {
                                playerStore.queueStore.removeManualTrack(at: IndexSet(integer: index))
                            }
                        )
                        .onHover { hovering in
                            if hovering {
                                hoveredManualIndex = index
                            } else if hoveredManualIndex == index {
                                hoveredManualIndex = nil
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Section 03: REMAINING ALBUM

    private func remainingAlbumSection(showArtistColumn: Bool) -> some View {
        let upcoming = playerStore.queueStore.sourceUpcoming
        let totalDuration = upcoming.reduce(0) { $0 + $1.duration }
        let summaryText = "\(l10n.tracksPlainCount(upcoming.count)) · \(EditorialVinylFormatting.formatEditorialDuration(totalDuration))"
        let sectionTitle: String
        if let source = playerStore.queueStore.source {
            sectionTitle = "\(l10n.queueSectionRemaining) · \(source.displayTitle)"
        } else {
            sectionTitle = l10n.queueSectionRemaining
        }

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterSM) {
                Text(sectionTitle)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: EditorialVinylSpacing.gutterSM)

                Text(summaryText)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                    .monospacedDigit()
                    .editorialNumericTransition(value: summaryText)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.bottom, EditorialVinylSpacing.gutterXS)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(height: EditorialVinylSpacing.borderPrimary)
            }

            if upcoming.isEmpty {
                quietEmptyRow(l10n.queueEndOfSide)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(upcoming.enumerated()), id: \.offset) { index, track in
                        ledgerRow(
                            indexCode: trackNumberCode(for: track, fallbackIndex: index),
                            track: track,
                            isHighlighted: false,
                            isHovered: hoveredSourceIndex == index,
                            showArtistColumn: showArtistColumn,
                            onSelect: {
                                playerStore.playSourceTrack(at: index)
                            },
                            trailingRemoveAction: nil
                        )
                        .onHover { hovering in
                            if hovering {
                                hoveredSourceIndex = index
                            } else if hoveredSourceIndex == index {
                                hoveredSourceIndex = nil
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Ledger Row

    private func ledgerRow(
        indexCode: String,
        track: Track,
        isHighlighted: Bool,
        isHovered: Bool,
        showArtistColumn: Bool,
        onSelect: (() -> Void)? = nil,
        trailingRemoveAction: (() -> Void)?
    ) -> some View {
        let backgroundColor: Color = (isHighlighted || isHovered)
            ? palette.surfaceDim
            : palette.canvas

        return HStack(spacing: EditorialVinylSpacing.gutterMD) {
            // Interactive main columns
            Group {
                if let onSelect {
                    Button(action: onSelect) {
                        rowColumns(
                            indexCode: indexCode,
                            track: track,
                            isHighlighted: isHighlighted,
                            showArtistColumn: showArtistColumn
                        )
                    }
                    .buttonStyle(.plain)
                    .hushPointerCursor()
                } else {
                    rowColumns(
                        indexCode: indexCode,
                        track: track,
                        isHighlighted: isHighlighted,
                        showArtistColumn: showArtistColumn
                    )
                }
            }

            if let trailingRemoveAction {
                Button(action: trailingRemoveAction) {
                    Text("×")
                        .editorialLabelLG()
                        .foregroundStyle(palette.textMuted)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(EditorialTactileButtonStyle())
                .hushPointerCursor()
                .help("Remove \(track.title) from Up Next")
                .accessibilityLabel("Remove \(track.title) from Up Next")
            }
        }
        .padding(.vertical, EditorialVinylSpacing.gutterMD)
        .padding(.horizontal, EditorialVinylSpacing.gutterSM)
        .background(backgroundColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.borderHairline)
                .frame(height: 1)
        }
        .animation(
            EditorialVinylMotion.hoverAnimation(
                isHovered: isHovered,
                reduceMotion: reduceMotion
            ),
            value: isHovered
        )
        .accessibilityLabel("\(indexCode). \(track.title), \(track.artist), \(EditorialVinylFormatting.formatEditorialDuration(track.duration))")
    }

    private func rowColumns(
        indexCode: String,
        track: Track,
        isHighlighted: Bool,
        showArtistColumn: Bool
    ) -> some View {
        HStack(spacing: EditorialVinylSpacing.gutterMD) {
            Text(indexCode)
                .editorialLabelMD()
                .foregroundStyle(
                    isHighlighted
                        ? palette.textPrimary
                        : palette.textMuted
                )
                .monospacedDigit()
                .frame(width: 36, alignment: .leading)

            Text(track.title)
                .editorialBodyMD()
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("\(track.title) — \(track.artist)")

            if showArtistColumn {
                Text(track.artist.uppercased())
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: 180, alignment: .leading)
                    .help(track.artist)
            }

            Text(EditorialVinylFormatting.formatEditorialDuration(track.duration))
                .editorialLabelMD()
                .foregroundStyle(
                    isHighlighted
                        ? palette.textPrimary
                        : palette.textMuted
                )
                .monospacedDigit()
                .frame(width: 64, alignment: .trailing)
        }
        .contentShape(Rectangle())
    }

    private func quietEmptyRow(_ message: String) -> some View {
        HStack {
            Text(message)
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
            Spacer()
        }
        .padding(.vertical, EditorialVinylSpacing.gutterMD)
        .padding(.horizontal, EditorialVinylSpacing.gutterSM)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.borderHairline)
                .frame(height: 1)
        }
    }

    // MARK: - Ledger Footer

    private var ledgerFooter: some View {
        let nowDuration = playerStore.currentTrack?.duration ?? 0
        let manualDuration = playerStore.queueStore.manualUpNext.reduce(0) { $0 + $1.duration }
        let upcomingDuration = playerStore.queueStore.sourceUpcoming.reduce(0) { $0 + $1.duration }
        let totalRuntime = nowDuration + manualDuration + upcomingDuration

        let runtimeText = "\(l10n.queueTotalRuntime) \(EditorialVinylFormatting.formatEditorialDuration(totalRuntime))"

        return HStack(spacing: EditorialVinylSpacing.gutterMD) {
            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            Text(runtimeText)
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
                .monospacedDigit()
                .editorialNumericTransition(value: runtimeText)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.top, EditorialVinylSpacing.gutterMD)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.borderHairline)
                .frame(height: 1)
        }
    }

    // MARK: - Helpers

    private func trackNumberCode(for track: Track, fallbackIndex: Int) -> String {
        if let number = track.trackNumber, number > 0 {
            return EditorialVinylFormatting.zeroPaddedIndex(number)
        }
        return EditorialVinylFormatting.zeroPaddedIndex(fallbackIndex + 1)
    }
}
