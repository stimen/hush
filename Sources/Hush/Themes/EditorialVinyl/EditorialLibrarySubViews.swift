import SwiftUI

/// Sub-mode inside the Editorial Vinyl `Archive` (`⌘1`) catalog screen.
public enum EditorialArchiveSubMode: String, CaseIterable, Identifiable, Sendable {
    case albums
    case artists
    case songs

    public var id: String { rawValue }

    public func title(l10n: HushStrings) -> String {
        switch self {
        case .albums: return l10n.archiveTabAlbums
        case .artists: return l10n.archiveTabArtists
        case .songs: return l10n.archiveTabSongs
        }
    }
}

/// Format filter tiers for the Editorial `Songs` ledger.
public enum EditorialSongFormatFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case hiRes
    case bit24
    case cd1644
    case lossless
    case lossy

    public var id: String { rawValue }

    public func title(isRU: Bool) -> String {
        switch self {
        case .all: return isRU ? "ВСЕ" : "ALL"
        case .hiRes: return "HI-RES 88.2+"
        case .bit24: return "24-BIT"
        case .cd1644: return "16/44.1"
        case .lossless: return "LOSSLESS"
        case .lossy: return "LOSSY"
        }
    }

    public func matches(_ track: Track) -> Bool {
        let codec = track.format.codec.uppercased()
        let isLossyCodec = ["MP3", "AAC", "OPUS", "OGG"].contains(codec)
        let sr = track.format.sampleRate ?? 0
        let bd = track.format.bitDepth ?? 0

        switch self {
        case .all:
            return true
        case .hiRes:
            return !isLossyCodec && sr >= 88_200
        case .bit24:
            return !isLossyCodec && bd >= 24
        case .cd1644:
            return !isLossyCodec && bd == 16 && sr == 44_100
        case .lossless:
            return !isLossyCodec
        case .lossy:
            return isLossyCodec
        }
    }
}

/// Sort orders for the Editorial `Songs` ledger.
public enum EditorialSongSortOrder: String, CaseIterable, Identifiable, Sendable {
    case title
    case artist
    case album
    case sampleRate
    case duration

    public var id: String { rawValue }

    public func title(isRU: Bool) -> String {
        switch self {
        case .title: return isRU ? "НАЗВАНИЕ" : "TITLE"
        case .artist: return isRU ? "АРТИСТ" : "ARTIST"
        case .album: return isRU ? "АЛЬБОМ" : "ALBUM"
        case .sampleRate: return isRU ? "ЧАСТОТА / БИТ" : "SAMPLE RATE"
        case .duration: return isRU ? "ДЛИТЕЛЬНОСТЬ" : "DURATION"
        }
    }
}

// MARK: - Artists Master-Detail View

@MainActor
public struct EditorialLibraryArtistsView: View {
    public let artists: [LibraryArtistSummary]
    public let libraryStore: LibraryStore
    public let playerStore: PlayerStore
    public let onSelectAlbum: (Album) -> Void
    public let onInspectQuality: (QualityInspectionRequest) -> Void

    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var selectedArtistID: String?

    private var activeArtist: LibraryArtistSummary? {
        if let selectedArtistID,
           let match = artists.first(where: { $0.id == selectedArtistID })
        {
            return match
        }
        return artists.first
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // Left Master Rail — one outer Archive scroll, no nested vertical gesture.
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(artists) { artist in
                    EditorialArtistMasterRow(
                        artist: artist,
                        isSelected: artist.id == activeArtist?.id,
                        libraryStore: libraryStore,
                        playerStore: playerStore,
                        onSelect: { selectedArtistID = artist.id }
                    )
                }
            }
            .transaction { $0.animation = nil }
            .frame(width: 264, alignment: .top)
            .frame(minHeight: 460, maxHeight: .infinity, alignment: .top)
            .background(palette.surfaceElevated.opacity(0.55))
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(width: EditorialVinylSpacing.borderSecondary)
            }

            // Right Detail Pane
            if let artist = activeArtist {
                artistDetailPane(artist)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .overlay {
            Rectangle()
                .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
        }
        .onChange(of: artists.first?.id) { _, _ in
            if let selectedArtistID, !artists.contains(where: { $0.id == selectedArtistID }) {
                self.selectedArtistID = artists.first?.id
            }
        }
    }

    private func artistDetailPane(_ artist: LibraryArtistSummary) -> some View {
        let summaryText = "\(l10n.albumsPhrase(artist.albumCount)) · \(l10n.tracksPlainCount(artist.trackCount)) · \(l10n.formatAlbumDuration(artist.totalDuration))"

        return VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
            // Artist Header
            HStack(alignment: .top, spacing: EditorialVinylSpacing.gutterMD) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(artist.name.uppercased())
                        .editorialHeadlineMD()
                        .foregroundStyle(palette.textPrimary)

                    HStack(spacing: EditorialVinylSpacing.gutterSM) {
                        Text(summaryText)
                            .editorialLabelSM()
                            .foregroundStyle(palette.textMuted)
                            .monospacedDigit()
                            .editorialNumericTransition(value: summaryText)

                        if !artist.genres.isEmpty {
                            Text("·")
                                .foregroundStyle(palette.textMuted)
                            Text(artist.genres.prefix(3).joined(separator: " / "))
                                .editorialLabelSM()
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: EditorialVinylSpacing.gutterSM)

                HStack(spacing: EditorialVinylSpacing.gutterXS) {
                    EditorialPrimaryButton(l10n.actionPlayAll, systemImage: "play.fill") {
                        playerStore.playTracks(
                            artist.tracks,
                            sourceID: "artist:\(artist.id)",
                            sourceTitle: artist.name,
                            shuffled: false
                        )
                    }
                    .accessibilityLabel("\(l10n.actionPlayAll) \(artist.name)")

                    EditorialOutlineButton(l10n.actionShuffleAll, systemImage: "shuffle") {
                        playerStore.playTracks(
                            artist.tracks,
                            sourceID: "artist:\(artist.id)",
                            sourceTitle: artist.name,
                            shuffled: true
                        )
                    }
                    .accessibilityLabel("\(l10n.actionShuffleAll) \(artist.name)")
                }
            }
            .padding(.bottom, EditorialVinylSpacing.gutterSM)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(height: 1)
            }

            // Discography Section
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                Text(l10n.artistDiscographyTitle)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .tracking(1.0)
                    .foregroundStyle(palette.textMuted)

                VStack(spacing: 0) {
                    ForEach(artist.albums) { album in
                        EditorialArtistAlbumRow(
                            album: album,
                            libraryStore: libraryStore,
                            playerStore: playerStore,
                            onSelectAlbum: onSelectAlbum,
                            onInspectQuality: onInspectQuality
                        )
                    }
                }
                .overlay {
                    Rectangle().strokeBorder(palette.borderHairline, lineWidth: 1)
                }
            }

            // All Tracks by Artist Ledger
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                Text(l10n.artistAllTracksTitle)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .tracking(1.0)
                    .foregroundStyle(palette.textMuted)

                LazyVStack(spacing: 0) {
                    ForEach(Array(artist.tracks.enumerated()), id: \.element.id) { index, track in
                        EditorialArtistTrackRow(
                            index: index + 1,
                            track: track,
                            showArtist: false,
                            libraryStore: libraryStore,
                            playerStore: playerStore,
                            onPlay: {
                                playerStore.playTracks(
                                    artist.tracks,
                                    startingAt: track,
                                    sourceID: "artist:\(artist.id)",
                                    sourceTitle: artist.name,
                                    shuffled: false
                                )
                            },
                            onSelectAlbum: onSelectAlbum,
                            onInspectQuality: onInspectQuality
                        )
                    }
                }
                .transaction { $0.animation = nil }
                .overlay {
                    Rectangle().strokeBorder(palette.borderHairline, lineWidth: 1)
                }
            }
        }
        .padding(EditorialVinylSpacing.gutterLG)
    }
}

// MARK: - Isolated Artist Leaf Rows

@MainActor
private struct EditorialArtistMasterRow: View {
    let artist: LibraryArtistSummary
    let isSelected: Bool
    let libraryStore: LibraryStore
    let playerStore: PlayerStore
    let onSelect: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var isPointerHovered: Bool = false
    @State private var isHovered: Bool = false

    var body: some View {
        let isPlayingArtist = playerStore.currentTrack.map {
            LibrarySearchIndex.foldSearchText($0.albumArtist) == artist.id
                || LibrarySearchIndex.foldSearchText($0.artist) == artist.id
        } ?? false
        let isActivePlaying = isPlayingArtist && playerStore.isPlaying

        Button(action: onSelect) {
            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                EditorialArtworkFrame(
                    artworkKey: artist.artworkKey,
                    artworkCache: libraryStore.artworkCache,
                    pixelSize: 128,
                    fillSpace: true
                )
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if isPlayingArtist {
                            EditorialVermilionMarker(isPlaying: isActivePlaying, size: 7)
                        }
                        Text(artist.name.uppercased())
                            .font(EditorialVinylFont.labelSM(size: 11))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                    }

                    Text("\(l10n.albumsPhrase(artist.albumCount)) · \(l10n.tracksPlainCount(artist.trackCount))")
                        .font(EditorialVinylFont.labelSM(size: 9))
                        .foregroundStyle(palette.textMuted)
                        .monospacedDigit()
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, EditorialVinylSpacing.gutterMD)
            .padding(.vertical, 8)
            .background(isSelected ? palette.surfaceDim : (isHovered ? palette.surfaceDim.opacity(0.45) : Color.clear))
            .overlay(alignment: .leading) {
                if isSelected {
                    Rectangle()
                        .fill(palette.vermilion)
                        .frame(width: 3)
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(palette.borderHairline)
                    .frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hushPointerCursor()
        .editorialArchiveHover(
            isPointerHovered: $isPointerHovered,
            showsHoverChrome: $isHovered,
            reduceMotion: reduceMotion
        )
        .accessibilityLabel("\(artist.name), \(l10n.albumsPhrase(artist.albumCount)), \(l10n.tracksPlainCount(artist.trackCount))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

@MainActor
private struct EditorialArtistAlbumRow: View {
    let album: Album
    let libraryStore: LibraryStore
    let playerStore: PlayerStore
    let onSelectAlbum: (Album) -> Void
    let onInspectQuality: (QualityInspectionRequest) -> Void

    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n

    var body: some View {
        let isCurrentAlbum = playerStore.currentTrack?.albumID == album.id
        let isPlayingThisAlbum = isCurrentAlbum && playerStore.isPlaying

        HStack(spacing: EditorialVinylSpacing.gutterMD) {
            EditorialArtworkFrame(
                artworkKey: album.artworkKey,
                artworkCache: libraryStore.artworkCache,
                pixelSize: 240,
                fillSpace: true
            )
            .frame(width: 64, height: 64)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: EditorialVinylSpacing.gutterSM) {
                    if isCurrentAlbum {
                        EditorialVermilionMarker(isPlaying: isPlayingThisAlbum, size: 7)
                    }
                    Text(album.title.uppercased())
                        .editorialHeadlineMD()
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                }

                HStack(spacing: EditorialVinylSpacing.gutterSM) {
                    Text(album.year.map(String.init) ?? "—")
                        .monospacedDigit()
                    Text("·")
                    Text(l10n.tracksPlainCount(album.trackCount))
                        .monospacedDigit()
                    if let fmt = album.primaryFormatSummary {
                        Text("·")
                        Text(fmt)
                            .monospacedDigit()
                    }
                }
                .font(EditorialVinylFont.labelSM(size: 10))
                .foregroundStyle(palette.textMuted)
            }

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            HStack(spacing: EditorialVinylSpacing.gutterXS) {
                EditorialOutlineButton(
                    isPlayingThisAlbum ? l10n.actionPause : l10n.actionCue,
                    systemImage: isPlayingThisAlbum ? "pause.fill" : "play.fill"
                ) {
                    if isCurrentAlbum {
                        playerStore.togglePlayPause()
                    } else {
                        playerStore.playAlbum(album)
                    }
                }
                .accessibilityLabel("\(isPlayingThisAlbum ? l10n.actionPause : l10n.actionCue) \(album.title)")

                EditorialOutlineButton(l10n.navAlbum) {
                    onSelectAlbum(album)
                }
                .accessibilityLabel("\(l10n.menuOpenAlbum) \(album.title)")
            }
        }
        .padding(EditorialVinylSpacing.gutterSM + 2)
        .background(isCurrentAlbum ? palette.surfaceDim : palette.canvas)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelectAlbum(album)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.borderHairline).frame(height: 1)
        }
        .contextMenu {
            Button(l10n.menuOpenAlbum) { onSelectAlbum(album) }
            Button(l10n.menuPlayAlbum) { playerStore.playAlbum(album) }
            Button(l10n.menuShuffleAlbum) { playerStore.playAlbum(album, shuffled: true) }
            Divider()
            Button(l10n.menuInspectQuality) {
                onInspectQuality(.forAlbum(album))
            }
        }
    }
}

@MainActor
private struct EditorialArtistTrackRow: View {
    let index: Int
    let track: Track
    let showArtist: Bool
    let libraryStore: LibraryStore
    let playerStore: PlayerStore
    let onPlay: () -> Void
    let onSelectAlbum: (Album) -> Void
    let onInspectQuality: (QualityInspectionRequest) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var isPointerHovered: Bool = false
    @State private var isHovered: Bool = false

    var body: some View {
        let isCurrent = playerStore.currentTrack?.id == track.id
        let isPlaying = isCurrent && playerStore.isPlaying

        Button(action: onPlay) {
            HStack(spacing: EditorialVinylSpacing.gutterMD) {
                if isCurrent {
                    EditorialVermilionMarker(isPlaying: isPlaying, size: 7)
                        .frame(width: 26, alignment: .leading)
                } else {
                    Text(EditorialVinylFormatting.zeroPaddedIndex(index))
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .foregroundStyle(palette.textMuted)
                        .monospacedDigit()
                        .frame(width: 26, alignment: .leading)
                }

                Text(track.title)
                    .font(EditorialVinylFont.bodyMD(size: 12.5))
                    .foregroundStyle(isCurrent ? palette.vermilion : palette.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if showArtist {
                    Text(track.artist)
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                        .frame(width: 150, alignment: .leading)
                }

                Text(track.albumTitle)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .frame(width: 170, alignment: .leading)

                Text(track.format.compactBadge)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .foregroundStyle(palette.textMuted)
                    .monospacedDigit()
                    .frame(width: 96, alignment: .trailing)

                Text(EditorialVinylFormatting.formatEditorialDuration(track.duration))
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .foregroundStyle(palette.textSecondary)
                    .monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
            }
            .padding(.horizontal, EditorialVinylSpacing.gutterMD)
            .frame(height: 36)
            .background(isCurrent ? palette.surfaceDim : (isHovered ? palette.surfaceDim.opacity(0.45) : palette.canvas))
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.borderHairline).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hushPointerCursor()
        .editorialArchiveHover(
            isPointerHovered: $isPointerHovered,
            showsHoverChrome: $isHovered,
            reduceMotion: reduceMotion
        )
        .accessibilityLabel("\(track.title), \(track.albumTitle), \(EditorialVinylFormatting.formatEditorialDuration(track.duration))")
        .contextMenu {
            Button(l10n.actionCue, action: onPlay)
            Button(l10n.menuPlayNext) { playerStore.queueStore.playNext(track) }
            Button(l10n.menuAddToQueue) { playerStore.queueStore.addToQueue(track) }
            if let album = libraryStore.album(forID: track.albumID) {
                Button(l10n.menuOpenAlbum) { onSelectAlbum(album) }
            }
            Divider()
            Button(l10n.menuInspectQuality) {
                onInspectQuality(.forTrack(track))
            }
        }
    }
}

// MARK: - Songs Virtualized Ledger View

@MainActor
public struct EditorialLibrarySongsView: View {
    public let baseTracks: [Track]
    public let isSearchActive: Bool
    public let libraryStore: LibraryStore
    public let playerStore: PlayerStore
    public let onSelectAlbum: (Album) -> Void
    public let onInspectQuality: (QualityInspectionRequest) -> Void

    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n

    @State private var formatFilter: EditorialSongFormatFilter = .all
    @State private var sortOrder: EditorialSongSortOrder = .title
    @State private var displayedTracks: [Track] = []

    private var isRU: Bool { l10n.language == .ru }

    public var body: some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterMD) {
            // Controls Bar: Format Filter Chips + Play/Shuffle + Sort Menu
            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: EditorialVinylSpacing.gutterXS) {
                        ForEach(EditorialSongFormatFilter.allCases) { filter in
                            EditorialSongFormatChip(
                                title: filter.title(isRU: isRU),
                                isSelected: formatFilter == filter,
                                action: { formatFilter = filter }
                            )
                        }
                    }
                }

                Spacer(minLength: EditorialVinylSpacing.gutterSM)

                if !displayedTracks.isEmpty {
                    Text(l10n.tracksPlainCount(displayedTracks.count))
                        .editorialLabelSM()
                        .foregroundStyle(palette.textMuted)
                        .monospacedDigit()
                        .editorialNumericTransition(value: displayedTracks.count)
                        .lineLimit(1)

                    EditorialOutlineButton(l10n.actionPlayAll, systemImage: "play.fill") {
                        playerStore.playTracks(
                            displayedTracks,
                            sourceID: "songs:filtered",
                            sourceTitle: l10n.archiveTabSongs,
                            shuffled: false
                        )
                    }
                    .accessibilityLabel(l10n.actionPlayAll)

                    EditorialOutlineButton(l10n.actionShuffleAll, systemImage: "shuffle") {
                        playerStore.playTracks(
                            displayedTracks,
                            sourceID: "songs:filtered",
                            sourceTitle: l10n.archiveTabSongs,
                            shuffled: true
                        )
                    }
                    .accessibilityLabel(l10n.actionShuffleAll)
                }

                songSortMenu
            }

            // Table Header + Virtualized Rows
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: EditorialVinylSpacing.gutterMD) {
                    Text("#")
                        .frame(width: 32, alignment: .leading)
                    Text(l10n.songsColTitle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(l10n.songsColArtist)
                        .frame(width: 170, alignment: .leading)
                    Text(l10n.songsColAlbum)
                        .frame(width: 190, alignment: .leading)
                    Text(l10n.songsColFormat)
                        .frame(width: 104, alignment: .trailing)
                    Text(l10n.songsColDuration)
                        .frame(width: 52, alignment: .trailing)
                }
                .font(EditorialVinylFont.labelSM(size: 10))
                .foregroundStyle(palette.textMuted)
                .padding(.horizontal, EditorialVinylSpacing.gutterMD)
                .padding(.vertical, 8)
                .background(palette.surfaceElevated)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(palette.borderPrimary).frame(height: 1)
                }

                LazyVStack(spacing: 0) {
                    ForEach(Array(displayedTracks.enumerated()), id: \.element.id) { index, track in
                        EditorialSongLedgerRow(
                            index: index + 1,
                            track: track,
                            libraryStore: libraryStore,
                            playerStore: playerStore,
                            onPlay: { playFromRow(track) },
                            onSelectAlbum: onSelectAlbum,
                            onInspectQuality: onInspectQuality
                        )
                    }
                }
                .transaction { $0.animation = nil }
            }
            .overlay {
                Rectangle().strokeBorder(palette.borderHairline, lineWidth: 1)
            }
        }
        .onAppear {
            recomputeDisplayedTracks()
        }
        .onChange(of: baseTracks.count) { _, _ in
            recomputeDisplayedTracks()
        }
        .onChange(of: baseTracks.first?.id) { _, _ in
            recomputeDisplayedTracks()
        }
        .onChange(of: formatFilter) { _, _ in
            recomputeDisplayedTracks()
        }
        .onChange(of: sortOrder) { _, _ in
            recomputeDisplayedTracks()
        }
    }

    private var songSortMenu: some View {
        Menu {
            ForEach(EditorialSongSortOrder.allCases) { order in
                Button {
                    sortOrder = order
                } label: {
                    if sortOrder == order {
                        Label(order.title(isRU: isRU), systemImage: "checkmark")
                    } else {
                        Text(order.title(isRU: isRU))
                    }
                }
            }
        } label: {
            HStack(spacing: EditorialVinylSpacing.gutterXS) {
                Text(sortOrder.title(isRU: isRU))
                    .editorialLabelSM()
                    .foregroundStyle(palette.textPrimary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.textMuted)
            }
            .padding(.horizontal, EditorialVinylSpacing.gutterSM)
            .frame(height: 28)
            .background(palette.canvas)
            .overlay {
                Rectangle().strokeBorder(palette.borderHairline, lineWidth: 1)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel(sortOrder.title(isRU: isRU))
    }

    private func playFromRow(_ track: Track) {
        playerStore.playTracks(
            displayedTracks,
            startingAt: track,
            sourceID: "songs:filtered",
            sourceTitle: l10n.archiveTabSongs,
            shuffled: false
        )
    }

    private func recomputeDisplayedTracks() {
        let filtered = formatFilter == .all
            ? baseTracks
            : baseTracks.filter { formatFilter.matches($0) }

        // Preserve relevance order when an instant search query is active unless user explicitly re-sorted.
        if isSearchActive && sortOrder == .title {
            displayedTracks = filtered
            return
        }

        switch sortOrder {
        case .title:
            displayedTracks = filtered.sorted {
                $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case .artist:
            displayedTracks = filtered.sorted {
                let cmp = $0.artist.localizedStandardCompare($1.artist)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case .album:
            displayedTracks = filtered.sorted {
                let cmp = $0.albumTitle.localizedStandardCompare($1.albumTitle)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                let d0 = $0.discNumber ?? 1
                let d1 = $1.discNumber ?? 1
                if d0 != d1 { return d0 < d1 }
                return ($0.trackNumber ?? Int.max) < ($1.trackNumber ?? Int.max)
            }
        case .sampleRate:
            displayedTracks = filtered.sorted {
                let r0 = $0.format.sampleRate ?? 0
                let r1 = $1.format.sampleRate ?? 0
                if r0 != r1 { return r0 > r1 }
                let b0 = $0.format.bitDepth ?? 0
                let b1 = $1.format.bitDepth ?? 0
                if b0 != b1 { return b0 > b1 }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case .duration:
            displayedTracks = filtered.sorted {
                if $0.duration != $1.duration { return $0.duration > $1.duration }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
    }
}

// MARK: - Isolated Song Ledger Leaf Components

@MainActor
private struct EditorialSongFormatChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .editorialLabelSM()
                .foregroundStyle(isSelected ? palette.controlOnFill : palette.textPrimary)
                .padding(.horizontal, EditorialVinylSpacing.gutterSM + 2)
                .frame(height: 28)
                .background(isSelected ? palette.controlFill : (isHovered ? palette.surfaceDim : palette.canvas))
                .overlay {
                    Rectangle()
                        .strokeBorder(
                            (isSelected || isHovered) ? palette.borderPrimary : palette.borderHairline,
                            lineWidth: 1
                        )
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle())
        .hushPointerCursor()
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: hovering, reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

@MainActor
private struct EditorialSongLedgerRow: View {
    let index: Int
    let track: Track
    let libraryStore: LibraryStore
    let playerStore: PlayerStore
    let onPlay: () -> Void
    let onSelectAlbum: (Album) -> Void
    let onInspectQuality: (QualityInspectionRequest) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var isPointerHovered: Bool = false
    @State private var isHovered: Bool = false

    var body: some View {
        let isCurrent = playerStore.currentTrack?.id == track.id
        let isPlaying = isCurrent && playerStore.isPlaying

        HStack(spacing: EditorialVinylSpacing.gutterMD) {
            if isCurrent {
                EditorialVermilionMarker(isPlaying: isPlaying, size: 7)
                    .frame(width: 32, alignment: .leading)
            } else {
                Text(EditorialVinylFormatting.zeroPaddedIndex(index))
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .foregroundStyle(palette.textMuted)
                    .monospacedDigit()
                    .frame(width: 32, alignment: .leading)
            }

            Button(action: onPlay) {
                Text(track.title)
                    .font(EditorialVinylFont.bodyMD(size: 12.5))
                    .foregroundStyle(isCurrent ? palette.vermilion : palette.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(track.title), \(track.artist)")

            Text(track.artist)
                .font(EditorialVinylFont.labelSM(size: 10.5))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
                .frame(width: 170, alignment: .leading)

            Button {
                if let album = libraryStore.album(forID: track.albumID) {
                    onSelectAlbum(album)
                }
            } label: {
                Text(track.albumTitle)
                    .font(EditorialVinylFont.labelSM(size: 10.5))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .frame(width: 190, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(l10n.menuOpenAlbum): \(track.albumTitle)")

            Text(track.format.compactBadge)
                .font(EditorialVinylFont.labelSM(size: 10))
                .foregroundStyle(palette.textMuted)
                .monospacedDigit()
                .frame(width: 104, alignment: .trailing)

            Text(EditorialVinylFormatting.formatEditorialDuration(track.duration))
                .font(EditorialVinylFont.labelSM(size: 10))
                .foregroundStyle(palette.textSecondary)
                .monospacedDigit()
                .frame(width: 52, alignment: .trailing)
        }
        .padding(.horizontal, EditorialVinylSpacing.gutterMD)
        .frame(height: 38)
        .background(isCurrent ? palette.surfaceDim : (isHovered ? palette.surfaceDim.opacity(0.45) : palette.canvas))
        .contentShape(Rectangle())
        .onTapGesture(perform: onPlay)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.borderHairline).frame(height: 1)
        }
        .hushPointerCursor()
        .editorialArchiveHover(
            isPointerHovered: $isPointerHovered,
            showsHoverChrome: $isHovered,
            reduceMotion: reduceMotion
        )
        .contextMenu {
            Button(l10n.actionCue, action: onPlay)
            Button(l10n.menuPlayNext) { playerStore.queueStore.playNext(track) }
            Button(l10n.menuAddToQueue) { playerStore.queueStore.addToQueue(track) }
            if let album = libraryStore.album(forID: track.albumID) {
                Button(l10n.menuOpenAlbum) { onSelectAlbum(album) }
            }
            Divider()
            Button(l10n.menuInspectQuality) {
                onInspectQuality(.forTrack(track))
            }
        }
    }
}
