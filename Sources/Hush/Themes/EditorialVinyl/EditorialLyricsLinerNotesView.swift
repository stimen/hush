import QuartzCore
import SwiftUI

/// Editorial Vinyl Sleeve — Lyrics / Liner Notes folded matte vinyl insert booklet.
/// Left fold displays synchronized lyrics with margin timestamps and a vermilion active indicator bar;
/// right fold displays archival session liner notes and hairline-divided technical credits.
@MainActor
public struct EditorialLyricsLinerNotesView: View {
    public let playerStore: PlayerStore
    public let libraryStore: LibraryStore
    public let lyricsStore: LyricsStore
    public let topClearance: CGFloat
    public let onOpenArchive: () -> Void
    public let onOpenFocusMode: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var isModelCached: Bool = false

    public init(
        playerStore: PlayerStore,
        libraryStore: LibraryStore,
        lyricsStore: LyricsStore,
        topClearance: CGFloat = 20,
        onOpenArchive: @escaping () -> Void,
        onOpenFocusMode: @escaping () -> Void
    ) {
        self.playerStore = playerStore
        self.libraryStore = libraryStore
        self.lyricsStore = lyricsStore
        self.topClearance = topClearance
        self.onOpenArchive = onOpenArchive
        self.onOpenFocusMode = onOpenFocusMode
    }

    public var body: some View {
        ZStack {
            palette.canvas
                .ignoresSafeArea()

            if let track = playerStore.currentTrack {
                bookletSplit(for: track)
            } else {
                EditorialEmptyStateView(
                    catalogTag: "\(l10n.subtitleInsertSheet) · 00",
                    title: l10n.lyricsUnopenedTitle,
                    message: l10n.lyricsUnopenedMessage,
                    primaryActionTitle: l10n.actionOpenArchive,
                    primaryAction: onOpenArchive
                )
                .padding(.top, topClearance)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            lyricsStore.loadLyricsIfNeeded(for: playerStore.currentTrack)
        }
        .onChange(of: playerStore.currentTrack?.id) { _, _ in
            lyricsStore.loadLyricsIfNeeded(for: playerStore.currentTrack)
        }
        .task(id: lyricsStore.whisperVariant) {
            isModelCached = await lyricsStore.isWhisperModelDownloaded(lyricsStore.whisperVariant)
        }
    }

    // MARK: - 2-Column Folded Booklet Split

    private func bookletSplit(for track: Track) -> some View {
        let album = libraryStore.album(forID: track.albumID)

        return GeometryReader { geometry in
            if geometry.size.width >= 860 {
                HStack(spacing: 0) {
                    leftFold(track: track, album: album, isStacked: false)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .trailing) {
                            Rectangle()
                                .fill(palette.borderPrimary)
                                .frame(width: EditorialVinylSpacing.borderPrimary)
                        }

                    ScrollView(.vertical, showsIndicators: false) {
                        rightFoldContent(track: track, album: album)
                            .frame(
                                maxWidth: .infinity,
                                minHeight: max(0, geometry.size.height - topClearance - EditorialVinylSpacing.gutterMD - EditorialVinylSpacing.pageMargin),
                                alignment: .topLeading
                            )
                            .padding(.top, topClearance + EditorialVinylSpacing.gutterMD)
                            .padding(.bottom, EditorialVinylSpacing.pageMargin)
                            .padding(.horizontal, EditorialVinylSpacing.pageMargin)
                    }
                    .frame(width: 360)
                    .frame(maxHeight: .infinity)
                    .background(palette.surfaceDim)
                }
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 0) {
                        leftFold(track: track, album: album, isStacked: true)
                            .frame(maxWidth: .infinity)
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(palette.borderHairline)
                                    .frame(height: 1)
                            }

                        rightFoldContent(track: track, album: album)
                            .padding(.all, EditorialVinylSpacing.pageMargin)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.surfaceDim)
                    }
                }
            }
        }
    }

    // MARK: - Left Fold: Synchronized Lyrics Canvas

    private func leftFold(track: Track, album: Album?, isStacked: Bool) -> some View {
        let albumTracks = album?.tracks ?? []
        let trackPosition = resolvedTrackPosition(for: track, in: albumTracks)
        let displayDuration = playerStore.duration > 0 ? playerStore.duration : track.duration

        return VStack(alignment: .leading, spacing: 0) {
            // Booklet Header
            HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterMD) {
                Text("\(EditorialVinylFormatting.zeroPaddedIndex(trackPosition)). \(track.title)".uppercased())
                    .editorialHeadlineMD()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(track.title)

                Spacer(minLength: EditorialVinylSpacing.gutterSM)

                Text(EditorialVinylFormatting.formatEditorialDuration(displayDuration))
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.bottom, EditorialVinylSpacing.gutterMD)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(height: EditorialVinylSpacing.borderPrimary)
            }

            // State-driven Lyrics Body
            lyricsBody(for: track, isStacked: isStacked)
                .frame(maxWidth: .infinity, maxHeight: isStacked ? nil : .infinity, alignment: .topLeading)

            // Booklet Footer
            bookletFooter(for: track)
        }
        .padding(.top, topClearance + EditorialVinylSpacing.gutterMD)
        .padding(.bottom, EditorialVinylSpacing.gutterLG)
        .padding(.horizontal, EditorialVinylSpacing.pageMargin)
        .background(palette.canvas)
    }

    @ViewBuilder
    private func lyricsBody(for track: Track, isStacked: Bool) -> some View {
        switch lyricsStore.state {
        case .idle:
            archivalStatusNotice(
                tag: "INSERT · STANDBY",
                title: "PREPARING INSERT SHEET",
                detail: "Checking local .lrc sidecar files and embedded audio tags.",
                progress: nil,
                partialLines: [],
                canCancel: false
            )

        case .searchingLocal:
            archivalStatusNotice(
                tag: "TIER 01 · LOCAL",
                title: "READING LOCAL INSERT",
                detail: "Inspecting sidecar .lrc files, embedded metadata tags, and Hush archive cache.",
                progress: nil,
                partialLines: [],
                canCancel: false
            )

        case .searchingOnline:
            archivalStatusNotice(
                tag: "TIER 02 · LRCLIB",
                title: "QUERYING LRCLIB ARCHIVE",
                detail: "Matching «\(track.title)» by \(track.artist) against synchronized lyric records.",
                progress: nil,
                partialLines: [],
                canCancel: true
            )

        case .downloadingModel(let progress, let variant):
            let percent = Int((min(max(progress, 0), 1) * 100).rounded())
            archivalStatusNotice(
                tag: "WHISPER · DOWNLOAD \(percent)%",
                title: "FETCHING \(variant.displayName.uppercased())",
                detail: "Downloading CoreML weights locally (\(variant.approximateSizeLabel), cached once in Application Support).",
                progress: progress,
                partialLines: [],
                canCancel: true
            )

        case .preparingModel(let variant):
            archivalStatusNotice(
                tag: "WHISPER · NEURAL ENGINE",
                title: "PREPARING \(variant.displayName.uppercased())",
                detail: "Compiling on-device CoreML model on Apple Silicon. Audio never leaves this machine.",
                progress: nil,
                partialLines: [],
                canCancel: true
            )

        case .transcribing(let progress, let partialLines, let variant):
            let percent = Int((min(max(progress, 0), 1) * 100).rounded())
            archivalStatusNotice(
                tag: "WHISPER · TRANSCRIBING \(percent)%",
                title: "ON-DEVICE TRANSCRIPTION",
                detail: "Model: \(variant.displayName) · Local Apple Silicon processing.",
                progress: progress,
                partialLines: partialLines,
                canCancel: true
            )

        case .loaded(let document):
            if document.isEmpty {
                archivalEmptyInsert(track: track, isInstrumental: false)
            } else {
                EditorialSyncedLyricsCanvasView(
                    document: document,
                    playerStore: playerStore,
                    isStacked: isStacked
                )
            }

        case .empty(let isInstrumental):
            archivalEmptyInsert(track: track, isInstrumental: isInstrumental)

        case .failed(let message):
            archivalFailureInsert(track: track, message: message)
        }
    }

    private func archivalStatusNotice(
        tag: String,
        title: String,
        detail: String,
        progress: Double?,
        partialLines: [LyricsLine],
        canCancel: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                EditorialNumericBadge(tag)

                Text(title)
                    .editorialHeadlineLG()
                    .foregroundStyle(palette.textPrimary)

                Text(detail)
                    .editorialBodyMD()
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let progress {
                let clamped = CGFloat(min(max(progress, 0), 1))
                VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterXS) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            palette.surfaceDim
                            Rectangle()
                                .fill(palette.scrubberFill)
                                .frame(width: geo.size.width * clamped)
                            Rectangle()
                                .fill(palette.vermilion)
                                .frame(width: 2)
                                .offset(x: max(0, min(geo.size.width - 2, geo.size.width * clamped - 1)))
                        }
                        .overlay {
                            Rectangle()
                                .strokeBorder(palette.borderPrimary, lineWidth: 1)
                        }
                    }
                    .frame(height: 12)

                    Text("PROGRESS · \(Int((clamped * 100).rounded()))%")
                        .editorialLabelSM()
                        .foregroundStyle(palette.textMuted)
                        .monospacedDigit()
                }
                .frame(maxWidth: 420)
            }

            if !partialLines.isEmpty {
                VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                    Text("LIVE TRANSCRIPT PREVIEW")
                        .editorialLabelSM()
                        .foregroundStyle(palette.textMuted)

                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                            ForEach(partialLines) { line in
                                HStack(alignment: .firstTextBaseline, spacing: EditorialVinylSpacing.gutterMD) {
                                    Text(
                                        line.startTime.map { EditorialVinylFormatting.formatEditorialDuration($0) } ?? "——"
                                    )
                                    .editorialLabelSM()
                                    .foregroundStyle(palette.textMuted)
                                    .monospacedDigit()
                                    .frame(width: 64, alignment: .leading)

                                    Text(line.text.uppercased())
                                        .editorialHeadlineMD()
                                        .foregroundStyle(palette.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                    .padding(.vertical, EditorialVinylSpacing.gutterSM)
                    .overlay(alignment: .top) {
                        Rectangle().fill(palette.borderHairline).frame(height: 1)
                    }
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(palette.borderHairline).frame(height: 1)
                    }
                }
            }

            if canCancel {
                EditorialOutlineButton(l10n.actionCancel) {
                    lyricsStore.cancelActiveOperation()
                }
            }
        }
        .padding(.vertical, EditorialVinylSpacing.gutterXL)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func archivalEmptyInsert(track: Track, isInstrumental: Bool) -> some View {
        let subtitle: String
        if isInstrumental {
            subtitle = "No vocals detected in track metadata or archive lookup. You may still query LRCLIB or run local Whisper transcription."
        } else if isModelCached {
            subtitle = "No sidecar .lrc, embedded tag, or LRCLIB entry found. Whisper \(lyricsStore.whisperVariant.displayName) is cached locally for offline transcription."
        } else {
            subtitle = "No sidecar .lrc, embedded tag, or LRCLIB entry found. On-device Whisper (\(lyricsStore.whisperVariant.displayName), \(lyricsStore.whisperVariant.approximateSizeLabel)) downloads once and runs offline."
        }

        return VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                EditorialNumericBadge(isInstrumental ? "INSTRUMENTAL" : "NO INSERT")

                Text(isInstrumental ? l10n.instrumentalTitle : l10n.noLyricsFoundTitle)
                    .editorialDisplayLG()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)

                Text(subtitle)
                    .editorialBodyMD()
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 520, alignment: .leading)
            }

            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                EditorialOutlineButton(l10n.searchLRCLIB) {
                    lyricsStore.refreshFromLRCLIB(for: track)
                }

                EditorialPrimaryButton(l10n.transcribeWhisper) {
                    lyricsStore.transcribeWithWhisper(for: track)
                }
            }
        }
        .padding(.vertical, EditorialVinylSpacing.gutterXL)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func archivalFailureInsert(track: Track, message: String) -> some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                EditorialNumericBadge("ERROR · TRANSCRIPTION")

                Text(l10n.lyricsErrorTitle)
                    .editorialDisplayLG()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)

                Text(message)
                    .editorialBodyMD()
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 520, alignment: .leading)
            }

            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                EditorialOutlineButton(l10n.searchLRCLIB) {
                    lyricsStore.refreshFromLRCLIB(for: track)
                }

                EditorialPrimaryButton(l10n.transcribeWhisper) {
                    lyricsStore.transcribeWithWhisper(for: track)
                }
            }
        }
        .padding(.vertical, EditorialVinylSpacing.gutterXL)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func bookletFooter(for track: Track) -> some View {
        let footerStatus: String
        if let doc = lyricsStore.state.document {
            footerStatus = doc.isSynced ? l10n.lyricsClickToCue : ""
        } else {
            footerStatus = track.albumTitle.uppercased()
        }

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: EditorialVinylSpacing.gutterMD) {
                if !footerStatus.isEmpty {
                    Text(footerStatus)
                        .editorialLabelSM()
                        .foregroundStyle(palette.textMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: EditorialVinylSpacing.gutterSM)

                footerActionsCluster(for: track)
            }

            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                if !footerStatus.isEmpty {
                    Text(footerStatus)
                        .editorialLabelSM()
                        .foregroundStyle(palette.textMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                footerActionsCluster(for: track)
            }
        }
        .padding(.top, EditorialVinylSpacing.gutterMD)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.borderHairline)
                .frame(height: 1)
        }
    }

    private func footerActionsCluster(for track: Track) -> some View {
        HStack(spacing: EditorialVinylSpacing.gutterXS) {
            EditorialOutlineButton(l10n.actionRefresh) {
                lyricsStore.refreshFromLRCLIB(for: track)
            }
            EditorialOutlineButton(l10n.whisperButtonShort) {
                lyricsStore.transcribeWithWhisper(for: track)
            }
            .help(l10n.whisperButtonHelp)
            EditorialOutlineButton(l10n.navNowPlaying, action: onOpenFocusMode)
        }
    }

    // MARK: - Right Fold: Archival Liner Notes & Session Credits

    private func rightFoldContent(track: Track, album: Album?) -> some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterXL) {
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
                HStack(alignment: .firstTextBaseline) {
                    Text(l10n.linerNotesTitle)
                        .editorialLabelSM()
                        .foregroundStyle(palette.textPrimary)

                    Spacer()

                    if let year = track.year ?? album?.year {
                        Text(String(year))
                            .editorialLabelSM()
                            .foregroundStyle(palette.textMuted)
                            .monospacedDigit()
                    }
                }
                .padding(.bottom, EditorialVinylSpacing.gutterSM)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(palette.borderPrimary)
                        .frame(height: EditorialVinylSpacing.borderPrimary)
                }

                EditorialArtworkFrame(
                    artworkKey: track.artworkKey,
                    artworkCache: libraryStore.artworkCache,
                    pixelSize: 512,
                    fillSpace: false,
                    imageContentMode: .fill
                )
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    Rectangle()
                        .strokeBorder(palette.borderHairline, lineWidth: 1)
                }
            }

            Spacer(minLength: EditorialVinylSpacing.gutterMD)

            // Session Credits Hairline Ledger
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterMD) {
                Text(l10n.sessionCreditsTitle)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)

                VStack(spacing: 0) {
                    creditRow(label: l10n.creditArtist, value: track.artist.uppercased(), isMonospace: false)
                    creditDivider
                    creditRow(label: l10n.creditAlbum, value: track.albumTitle.uppercased(), isMonospace: false)
                    creditDivider
                    creditRow(
                        label: l10n.creditYear,
                        value: (track.year ?? album?.year).map(String.init) ?? "—",
                        isMonospace: true
                    )
                    creditDivider
                    creditRow(
                        label: l10n.creditFormat,
                        value: "\(track.format.codec.uppercased()) · \(EditorialVinylFormatting.resolutionBadge(for: track.format))",
                        isMonospace: true
                    )
                    creditDivider
                    creditRow(
                        label: l10n.creditOutput,
                        value: playerStore.outputDeviceName.uppercased(),
                        isMonospace: true
                    )
                    creditDivider
                    creditRow(
                        label: l10n.creditLyricsSource,
                        value: lyricsSourceLabel,
                        isMonospace: true
                    )
                }
                .overlay(alignment: .top) {
                    Rectangle().fill(palette.borderHairline).frame(height: 1)
                }
                .overlay(alignment: .bottom) {
                    Rectangle().fill(palette.borderHairline).frame(height: 1)
                }
            }
            .padding(.top, EditorialVinylSpacing.gutterLG)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(palette.borderHairline)
                    .frame(height: 1)
            }
        }
    }

    private var creditDivider: some View {
        Rectangle()
            .fill(palette.borderHairline)
            .frame(height: 1)
    }

    private func creditRow(label: String, value: String, isMonospace: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: EditorialVinylSpacing.gutterMD) {
            Text(label)
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
                .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            if isMonospace {
                Text(value)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(value)
            } else {
                Text(value)
                    .editorialBodyMD()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(value)
            }
        }
        .padding(.vertical, EditorialVinylSpacing.gutterSM)
    }

    // MARK: - Helpers

    private func resolvedTrackPosition(for track: Track, in albumTracks: [Track]) -> Int {
        if let number = track.trackNumber, number > 0 {
            return number
        }
        if let idx = albumTracks.firstIndex(where: { $0.id == track.id }) {
            return idx + 1
        }
        return 1
    }

    private var lyricsSourceLabel: String {
        switch lyricsStore.state {
        case .loaded(let document):
            return l10n.lyricsSourceLabel(document.source)
        case .searchingLocal, .searchingOnline:
            return l10n.lyricsSourceScanning
        case .downloadingModel, .preparingModel, .transcribing:
            return l10n.lyricsSourceWhisperLocal
        case .empty(let isInstrumental):
            return isInstrumental ? l10n.lyricsSourceInstrumental : l10n.lyricsSourceNone
        case .failed:
            return l10n.lyricsSourceUnavailable
        case .idle:
            return "—"
        }
    }
}

// MARK: - Isolated Synchronized Lyrics Canvas

/// Leaf synchronized lyrics scroll view driven by `TimelineView(.animation(minimumInterval: 0.15, paused: ...))`
/// so periodic playback tracking stays strictly inside the booklet canvas.
@MainActor
private struct EditorialSyncedLyricsCanvasView: View {
    let document: LyricsDocument
    let playerStore: PlayerStore
    let isStacked: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @State private var hoveredLineIndex: Int?
    @State private var userScrollPauseUntil: Date = .distantPast

    var body: some View {
        TimelineView(
            .animation(
                minimumInterval: 0.15,
                paused: !document.isSynced || !playerStore.isPlaying
            )
        ) { _ in
            let currentTime = resolvedPlaybackTime()
            let activeIndex = document.isSynced ? document.activeLineIndex(at: currentTime) : nil
            lyricsList(activeIndex: activeIndex)
        }
    }

    @ViewBuilder
    private func lyricsList(activeIndex: Int?) -> some View {
        if isStacked {
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
                ForEach(Array(document.lines.enumerated()), id: \.offset) { offset, line in
                    lyricRow(line: line, offset: offset, isActive: offset == activeIndex)
                }
            }
            .padding(.vertical, EditorialVinylSpacing.gutterXL)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
                        ForEach(Array(document.lines.enumerated()), id: \.offset) { offset, line in
                            lyricRow(line: line, offset: offset, isActive: offset == activeIndex)
                                .id(offset)
                        }
                    }
                    .padding(.vertical, EditorialVinylSpacing.gutterXL)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 4).onChanged { _ in
                        userScrollPauseUntil = Date().addingTimeInterval(4.0)
                    }
                )
                .onChange(of: activeIndex) { _, newIndex in
                    guard let newIndex, Date() >= userScrollPauseUntil else { return }
                    if reduceMotion {
                        proxy.scrollTo(newIndex, anchor: .center)
                    } else {
                        withAnimation(EditorialVinylMotion.stateChange) {
                            proxy.scrollTo(newIndex, anchor: .center)
                        }
                    }
                }
                .onAppear {
                    if let activeIndex {
                        proxy.scrollTo(activeIndex, anchor: .center)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func lyricRow(line: LyricsLine, offset: Int, isActive: Bool) -> some View {
        let isHovered = hoveredLineIndex == offset
        let timestampText = line.startTime.map { EditorialVinylFormatting.formatEditorialDuration($0) } ?? "——"
        let barColor: Color = isActive
            ? palette.vermilion
            : (isHovered ? palette.borderHairline : .clear)

        if line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Spacer()
                .frame(height: EditorialVinylSpacing.gutterSM)
        } else {
            Button {
                if let startTime = line.startTime {
                    userScrollPauseUntil = .distantPast
                    playerStore.seek(to: startTime)
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: EditorialVinylSpacing.gutterMD) {
                    Text(timestampText)
                        .editorialLabelSM()
                        .foregroundStyle(
                            isActive
                                ? palette.textPrimary
                                : palette.textMuted
                        )
                        .monospacedDigit()
                        .frame(width: 64, alignment: .leading)

                    Text(line.text.uppercased())
                        .font(
                            isActive
                                ? EditorialVinylFont.displayLG(size: 40)
                                : EditorialVinylFont.headlineLG(size: 26)
                        )
                        .tracking(isActive ? -0.6 : -0.3)
                        .lineSpacing(isActive ? 1 : 3)
                        .foregroundStyle(
                            isActive
                                ? palette.textPrimary
                                : (isHovered
                                    ? palette.textPrimary.opacity(0.82)
                                    : palette.textMuted)
                        )
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, EditorialVinylSpacing.gutterMD)
                .padding(.vertical, EditorialVinylSpacing.gutterXS)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(barColor)
                        .frame(width: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(line.startTime == nil)
            .hushPointerCursor(line.startTime != nil)
            .onHover { hovering in
                withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: hovering, reduceMotion: reduceMotion)) {
                    if hovering {
                        hoveredLineIndex = offset
                    } else if hoveredLineIndex == offset {
                        hoveredLineIndex = nil
                    }
                }
            }
            .animation(
                EditorialVinylMotion.animation(
                    EditorialVinylMotion.stateChange,
                    reduceMotion: reduceMotion
                ),
                value: isActive
            )
            .accessibilityLabel("\(timestampText), \(line.text)")
            .accessibilityAddTraits(isActive ? .isSelected : [])
        }
    }

    private func resolvedPlaybackTime() -> TimeInterval {
        if playerStore.isScrubbing {
            return playerStore.scrubPreviewTime
        }
        guard let anchor = playerStore.playbackAnchor else {
            return playerStore.currentTime()
        }
        let duration = playerStore.duration
        if anchor.isPlaying && playerStore.isPlaying {
            let elapsed = max(0, CACurrentMediaTime() - anchor.hostTime)
            let raw = anchor.trackTime + elapsed
            return duration > 0 ? min(max(raw, 0), duration) : max(raw, 0)
        }
        return duration > 0 ? min(max(anchor.trackTime, 0), duration) : max(anchor.trackTime, 0)
    }
}
