import SwiftUI

/// Editorial Vinyl Sleeve library catalog screen.
///
/// Features normalized/deduplicated genre filters, flat search, 2-level Swiss grid hierarchy,
/// static neutral format metadata badges, calm single-marker active state semantics,
/// tight title-to-artist rhythm with zero mid-card gaps, and no duplicate theme controls.
@MainActor
public struct EditorialLibraryArchiveView: View {
    public let libraryStore: LibraryStore
    public let playerStore: PlayerStore
    public let artworkNamespace: Namespace.ID
    public let topClearance: CGFloat
    public let focusSearchRequestID: Int
    public let onSelectAlbum: (Album) -> Void
    public let onOpenFocusMode: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var subMode: EditorialArchiveSubMode = .albums
    @State private var selectedGenre: String? = nil
    @State private var searchQuery: String = ""
    @State private var cachedGenres: [String] = []
    @State private var cachedFilteredAlbums: [Album] = []
    @State private var cachedFilteredArtists: [LibraryArtistSummary] = []
    @State private var cachedFilteredTracks: [Track] = []
    @State private var qualityInspectionRequest: QualityInspectionRequest?
    @FocusState private var isSearchFocused: Bool

    public init(
        libraryStore: LibraryStore,
        playerStore: PlayerStore,
        artworkNamespace: Namespace.ID,
        topClearance: CGFloat = 20,
        focusSearchRequestID: Int = 0,
        onSelectAlbum: @escaping (Album) -> Void,
        onOpenFocusMode: @escaping () -> Void
    ) {
        self.libraryStore = libraryStore
        self.playerStore = playerStore
        self.artworkNamespace = artworkNamespace
        self.topClearance = topClearance
        self.focusSearchRequestID = focusSearchRequestID
        self.onSelectAlbum = onSelectAlbum
        self.onOpenFocusMode = onOpenFocusMode
    }

    // MARK: - Derived Catalog Data

    private var availableGenres: [String] {
        cachedGenres
    }

    private var filteredAlbums: [Album] {
        cachedFilteredAlbums
    }

    private func recomputeGenresAndFilter() {
        let updatedGenres = EditorialVinylFormatting.normalizedGenreCatalog(from: libraryStore.albums)
        cachedGenres = updatedGenres
        if let selectedGenre {
            let targetKey = EditorialVinylFormatting.genreDedupKey(selectedGenre)
            if !updatedGenres.contains(where: { EditorialVinylFormatting.genreDedupKey($0) == targetKey }) {
                self.selectedGenre = nil
            }
        }
        recomputeFilteredAlbums()
    }

    private func recomputeFilteredAlbums() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeGenre = selectedGenre

        if query.isEmpty {
            if let activeGenre {
                let genreAlbums = libraryStore.sortedAlbums.filter {
                    EditorialVinylFormatting.albumMatchesGenre($0, selectedGenre: activeGenre)
                }
                let subIndex = LibrarySearchIndex(albums: genreAlbums)
                cachedFilteredAlbums = genreAlbums
                cachedFilteredArtists = subIndex.artists
                cachedFilteredTracks = subIndex.allTracks
            } else {
                cachedFilteredAlbums = libraryStore.sortedAlbums
                cachedFilteredArtists = libraryStore.artists
                cachedFilteredTracks = libraryStore.allTracks
            }
            return
        }

        // Fast `< 16 ms` indexed query across 10k+ tracks, albums, and artists.
        let searchHits = libraryStore.search(query)
        if let activeGenre {
            let matchingAlbums = searchHits.albums.filter {
                EditorialVinylFormatting.albumMatchesGenre($0, selectedGenre: activeGenre)
            }
            let allowedAlbumIDs = Set(matchingAlbums.map(\.id))
            cachedFilteredAlbums = matchingAlbums
            cachedFilteredTracks = searchHits.tracks.filter { allowedAlbumIDs.contains($0.albumID) }
            cachedFilteredArtists = searchHits.artists.filter { artist in
                artist.albums.contains(where: { allowedAlbumIDs.contains($0.id) })
            }
        } else {
            cachedFilteredAlbums = searchHits.albums
            cachedFilteredArtists = searchHits.artists
            cachedFilteredTracks = searchHits.tracks
        }
    }

    private var vaultTitle: String {
        if let name = libraryStore.folderURL?.lastPathComponent, !name.isEmpty {
            return name.uppercased()
        }
        return l10n.localVaultTitle
    }

    // MARK: - Body

    public var body: some View {
        GeometryReader { geometry in
            let horizontalPadding = geometry.size.width < 640
                ? EditorialVinylSpacing.gutterLG
                : EditorialVinylSpacing.pageMargin

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    archiveHeader(availableWidth: geometry.size.width - (horizontalPadding * 2))

                    archiveContent
                        .padding(.vertical, EditorialVinylSpacing.gutterXL)

                    archiveFooter
                }
                .padding(.top, max(topClearance, EditorialVinylSpacing.gutterLG))
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, EditorialVinylSpacing.gutterXL)
                .frame(minHeight: geometry.size.height, alignment: .top)
            }
            .background(palette.canvas)
        }
        .background(palette.canvas)
        .onAppear {
            recomputeGenresAndFilter()
        }
        .onChange(of: libraryStore.albums.count) { _, _ in
            recomputeGenresAndFilter()
        }
        .onChange(of: libraryStore.scanState) { _, newState in
            if case .ready = newState {
                recomputeGenresAndFilter()
            }
        }
        .onChange(of: libraryStore.sortOrder) { _, _ in
            recomputeFilteredAlbums()
        }
        .onChange(of: selectedGenre) { _, _ in
            recomputeFilteredAlbums()
        }
        .onChange(of: searchQuery) { _, _ in
            recomputeFilteredAlbums()
        }
        .onChange(of: focusSearchRequestID) { _, _ in
            isSearchFocused = true
        }
        .sheet(item: $qualityInspectionRequest) { req in
            EditorialQualityReportSheet(request: req) {
                qualityInspectionRequest = nil
            }
            .environment(\.editorialPalette, palette)
            .environment(\.l10n, l10n)
        }
    }

    // MARK: - Top Index Header

    private func archiveHeader(availableWidth: CGFloat) -> some View {
        let isCompactHeader = availableWidth < 700

        return VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
            if isCompactHeader {
                VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterMD) {
                    titleAndCountCluster
                    headerUtilityStrip
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: EditorialVinylSpacing.gutterMD) {
                    titleAndCountCluster
                    Spacer(minLength: EditorialVinylSpacing.gutterSM)
                    headerUtilityStrip
                }
            }

            // Hairline-divided Sub-Mode Tabs (Albums / Artists / Songs), Genre Filters, Sort & Instant Search (⌘F)
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                Rectangle()
                    .fill(palette.borderHairline)
                    .frame(height: EditorialVinylSpacing.borderSecondary)

                HStack(spacing: EditorialVinylSpacing.gutterSM) {
                    archiveSubModeStrip

                    Spacer(minLength: EditorialVinylSpacing.gutterSM)

                    if subMode == .albums {
                        sortMenu
                    }
                    searchField
                        .frame(width: isCompactHeader ? 210 : 284)
                }

                if !availableGenres.isEmpty {
                    genreFilterStrip
                }
            }
        }
        .padding(.bottom, EditorialVinylSpacing.gutterLG)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.borderPrimary)
                .frame(height: EditorialVinylSpacing.borderPrimary)
        }
    }

    private var titleAndCountCluster: some View {
        HStack(alignment: .firstTextBaseline, spacing: EditorialVinylSpacing.gutterMD) {
            Text(l10n.navArchive)
                .editorialDisplayLG()
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)

            Text(pressingCountLine)
                .editorialLabelMD()
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(libraryStore.displayFolderPath.isEmpty ? vaultTitle : libraryStore.displayFolderPath)
        }
    }

    private var pressingCountLine: String {
        let countText = l10n.albumsPhrase(libraryStore.albums.count)
        if case .scanning(let processed, let total) = libraryStore.scanState, !libraryStore.albums.isEmpty {
            if total > 0 {
                return "\(countText) · \(l10n.indexingBadge) \(processed)/\(total)"
            }
            return "\(countText) · \(l10n.indexingBadge)"
        }
        return countText
    }

    private var headerUtilityStrip: some View {
        HStack(spacing: EditorialVinylSpacing.gutterSM) {
            // Quick Folder Menu (uniform .medium icon weight; single authoritative THEME button stays in obi-strip)
            Menu {
                Button(l10n.menuChooseFolder) {
                    libraryStore.chooseFolder()
                }
                Button(l10n.menuRescanLibrary) {
                    Task {
                        await libraryStore.rescan()
                    }
                }
                .disabled(libraryStore.folderURL == nil)

                Button(l10n.menuRevealInFinder) {
                    libraryStore.revealFolderInFinder()
                }
                .disabled(libraryStore.folderURL == nil)
            } label: {
                HStack(spacing: EditorialVinylSpacing.gutterXS) {
                    Image(systemName: "folder")
                        .font(.system(size: 12, weight: .medium))
                    Text(l10n.vaultMenuLabel)
                        .editorialLabelSM()
                }
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, EditorialVinylSpacing.gutterSM)
                .frame(height: 30)
                .background(palette.canvas)
                .overlay {
                    Rectangle()
                        .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Manage local music folder")
        }
    }

    private var archiveSubModeStrip: some View {
        HStack(spacing: EditorialVinylSpacing.gutterXS) {
            ForEach(EditorialArchiveSubMode.allCases) { mode in
                let isSelected = subMode == mode
                let count: Int = {
                    switch mode {
                    case .albums: return cachedFilteredAlbums.count
                    case .artists: return cachedFilteredArtists.count
                    case .songs: return cachedFilteredTracks.count
                    }
                }()

                Button {
                    withAnimation(EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: reduceMotion)) {
                        subMode = mode
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(mode.title(l10n: l10n))
                            .editorialLabelSM()
                        Text("\(count)")
                            .font(EditorialVinylFont.labelSM(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(isSelected ? palette.vermilion : palette.textMuted)
                    }
                    .foregroundStyle(isSelected ? palette.controlOnFill : palette.textPrimary)
                    .padding(.horizontal, EditorialVinylSpacing.gutterMD)
                    .frame(height: 30)
                    .background(isSelected ? palette.controlFill : palette.canvas)
                    .overlay {
                        Rectangle()
                            .strokeBorder(
                                isSelected ? palette.controlFill : palette.borderPrimary,
                                lineWidth: EditorialVinylSpacing.borderSecondary
                            )
                    }
                }
                .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.97))
                .hushPointerCursor()
            }
        }
    }

    private var genreFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: EditorialVinylSpacing.gutterXS) {
                EditorialGenreFilterChip(
                    title: l10n.allFilterLabel(count: libraryStore.albums.count),
                    isSelected: selectedGenre == nil,
                    action: {
                        withAnimation(EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: reduceMotion)) {
                            selectedGenre = nil
                        }
                    }
                )

                ForEach(availableGenres, id: \.self) { genre in
                    let isSelected = selectedGenre.map {
                        EditorialVinylFormatting.genreDedupKey($0) == EditorialVinylFormatting.genreDedupKey(genre)
                    } ?? false
                    EditorialGenreFilterChip(
                        title: genre,
                        isSelected: isSelected,
                        action: {
                            withAnimation(EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: reduceMotion)) {
                                selectedGenre = isSelected ? nil : genre
                            }
                        }
                    )
                }
            }
            .padding(.trailing, 20)
        }
        .overlay(alignment: .trailing) {
            LinearGradient(
                colors: [palette.canvas.opacity(0), palette.canvas],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 20)
            .allowsHitTesting(false)
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(LibraryStore.AlbumSortOrder.allCases) { order in
                Button {
                    libraryStore.sortOrder = order
                } label: {
                    if libraryStore.sortOrder == order {
                        Label(l10n.sortMenuDisplay(order), systemImage: "checkmark")
                    } else {
                        Text(l10n.sortMenuDisplay(order))
                    }
                }
            }
        } label: {
            HStack(spacing: EditorialVinylSpacing.gutterXS) {
                Text(l10n.sortLabel(libraryStore.sortOrder))
                    .editorialLabelSM()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.textMuted)
            }
            .padding(.horizontal, EditorialVinylSpacing.gutterSM)
            .frame(height: 30)
            .background(palette.canvas)
            .overlay {
                Rectangle()
                    .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Sort catalog pressings")
    }

    private var searchField: some View {
        HStack(spacing: EditorialVinylSpacing.gutterSM) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isSearchFocused ? palette.textPrimary : palette.textMuted)

            TextField(l10n.instantSearchPlaceholder, text: $searchQuery)
                .textFieldStyle(.plain)
                .editorialLabelSM()
                .foregroundStyle(palette.textPrimary)
                .focused($isSearchFocused)

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.textMuted)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .help("Clear search query")
            }
        }
        .padding(.horizontal, EditorialVinylSpacing.gutterSM)
        .frame(height: 30)
        .background(palette.surfaceElevated)
        .overlay {
            Rectangle()
                .strokeBorder(
                    isSearchFocused ? palette.borderPrimary : palette.borderHairline,
                    lineWidth: EditorialVinylSpacing.borderSecondary
                )
        }
        .animation(
            EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: reduceMotion),
            value: isSearchFocused
        )
    }

    // MARK: - Main Content States

    @ViewBuilder
    private var archiveContent: some View {
        if libraryStore.folderURL == nil && libraryStore.albums.isEmpty {
            EditorialEmptyStateView(
                catalogTag: l10n.navArchive,
                title: l10n.archiveUnmountedTitle,
                message: l10n.archiveUnmountedMessage,
                primaryActionTitle: l10n.actionChooseFolder,
                primaryAction: { libraryStore.chooseFolder() }
            )
            .frame(maxWidth: .infinity, minHeight: 340, alignment: .center)
        } else if case .scanning(let processed, let total) = libraryStore.scanState, libraryStore.albums.isEmpty {
            scanningProgressView(processed: processed, total: total)
                .frame(maxWidth: .infinity, minHeight: 340, alignment: .center)
        } else if libraryStore.albums.isEmpty {
            EditorialEmptyStateView(
                catalogTag: l10n.albumsPhrase(0),
                title: l10n.archiveEmptyTitle,
                message: l10n.archiveUnmountedMessage,
                primaryActionTitle: l10n.actionChooseFolder,
                primaryAction: { libraryStore.chooseFolder() },
                secondaryActionTitle: l10n.actionRescanVault,
                secondaryAction: {
                    Task {
                        await libraryStore.rescan()
                    }
                }
            )
            .frame(maxWidth: .infinity, minHeight: 340, alignment: .center)
        } else if currentModeIsEmpty {
            EditorialEmptyStateView(
                catalogTag: "00",
                title: l10n.archiveFilteredTitle,
                message: l10n.archiveFilteredMessage,
                primaryActionTitle: l10n.actionClearFilters,
                primaryAction: {
                    selectedGenre = nil
                    searchQuery = ""
                }
            )
            .frame(maxWidth: .infinity, minHeight: 340, alignment: .center)
        } else {
            switch subMode {
            case .albums:
                catalogGrid
            case .artists:
                EditorialLibraryArtistsView(
                    artists: cachedFilteredArtists,
                    libraryStore: libraryStore,
                    playerStore: playerStore,
                    onSelectAlbum: onSelectAlbum,
                    onInspectQuality: { req in qualityInspectionRequest = req }
                )
            case .songs:
                EditorialLibrarySongsView(
                    baseTracks: cachedFilteredTracks,
                    isSearchActive: !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    libraryStore: libraryStore,
                    playerStore: playerStore,
                    onSelectAlbum: onSelectAlbum,
                    onInspectQuality: { req in qualityInspectionRequest = req }
                )
            }
        }
    }

    private var currentModeIsEmpty: Bool {
        switch subMode {
        case .albums: return cachedFilteredAlbums.isEmpty
        case .artists: return cachedFilteredArtists.isEmpty
        case .songs: return cachedFilteredTracks.isEmpty
        }
    }

    private func scanningProgressView(processed: Int, total: Int) -> some View {
        let fraction: Double = total > 0 ? min(max(Double(processed) / Double(total), 0), 1) : 0

        return VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterMD) {
            EditorialNumericBadge(l10n.indexingBadge, inverted: true)

            Text(total > 0 ? "\(l10n.indexingBadge) · \(processed) / \(total)" : l10n.scanningLocalVault)
                .editorialHeadlineMD()
                .foregroundStyle(palette.textPrimary)

            Text(libraryStore.displayFolderPath.isEmpty ? vaultTitle : libraryStore.displayFolderPath.uppercased())
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)
                .truncationMode(.middle)

            GeometryReader { barGeometry in
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(palette.borderHairline)
                        .frame(height: 2)

                    if total > 0 {
                        Rectangle()
                            .fill(palette.scrubberFill)
                            .frame(width: max(4, barGeometry.size.width * fraction), height: 2)
                    } else {
                        Rectangle()
                            .fill(palette.vermilion)
                            .frame(width: min(72, barGeometry.size.width * 0.25), height: 2)
                    }
                }
            }
            .frame(height: 2)
        }
        .padding(EditorialVinylSpacing.gutterXL)
        .frame(maxWidth: 440, alignment: .leading)
        .background(palette.surfaceElevated)
        .overlay {
            Rectangle()
                .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderPrimary)
        }
    }

    private var catalogGrid: some View {
        let columns = [
            GridItem(.adaptive(minimum: 230, maximum: 310), spacing: 0, alignment: .top)
        ]
        let currentAlbumID = playerStore.currentTrack?.albumID

        return LazyVGrid(columns: columns, alignment: .leading, spacing: 0) {
            ForEach(filteredAlbums) { album in
                let isCurrentAlbum = album.id == currentAlbumID
                let isPlayingThisAlbum = isCurrentAlbum && playerStore.isPlaying

                EditorialSleeveCard(
                    album: album,
                    artworkCache: libraryStore.artworkCache,
                    artworkNamespace: artworkNamespace,
                    isCurrentAlbum: isCurrentAlbum,
                    isPlayingThisAlbum: isPlayingThisAlbum,
                    hasCustomArtwork: libraryStore.hasCustomArtwork(forAlbumID: album.id),
                    onSelect: { onSelectAlbum(album) },
                    onCueOrToggle: {
                        if isCurrentAlbum {
                            playerStore.togglePlayPause()
                        } else {
                            playerStore.playAlbum(album)
                        }
                    },
                    onPlayAlbum: { playerStore.playAlbum(album) },
                    onShuffleAlbum: { playerStore.playAlbum(album, shuffled: true) },
                    onAddToQueue: {
                        for track in album.tracks {
                            playerStore.queueStore.addToQueue(track)
                        }
                    },
                    onOpenFocusMode: {
                        if !isCurrentAlbum {
                            playerStore.playAlbum(album)
                        }
                        onOpenFocusMode()
                    },
                    onChooseCustomArtwork: { libraryStore.chooseCustomArtwork(for: album) },
                    onRemoveCustomArtwork: { libraryStore.removeCustomArtwork(for: album) },
                    onInspectQuality: { qualityInspectionRequest = .forAlbum(album) }
                )
            }
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.borderHairline)
                .frame(height: EditorialVinylSpacing.borderSecondary)
        }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(palette.borderHairline)
                .frame(width: EditorialVinylSpacing.borderSecondary)
        }
    }

    // MARK: - Archival Footer

    private var archiveFooter: some View {
        HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterMD) {
            Text(l10n.archiveFooterTitle)
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            Text(
                "\(l10n.albumsPhrase(libraryStore.albums.count)) · \(l10n.artistsPhrase(libraryStore.artistCount))"
            )
            .editorialLabelSM()
            .foregroundStyle(palette.textMuted)
            .lineLimit(1)
        }
        .padding(.top, EditorialVinylSpacing.gutterMD)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.borderHairline)
                .frame(height: EditorialVinylSpacing.borderSecondary)
        }
    }
}

// MARK: - Genre Filter Chip

@MainActor
private struct EditorialGenreFilterChip: View {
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
                .lineLimit(1)
                .padding(.horizontal, EditorialVinylSpacing.gutterMD)
                .frame(height: 28)
                .background(isSelected ? palette.controlFill : palette.canvas)
                .overlay {
                    Rectangle()
                        .strokeBorder(
                            (isSelected || isHovered)
                                ? palette.borderPrimary
                                : palette.borderHairline,
                            lineWidth: EditorialVinylSpacing.borderSecondary
                        )
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.97))
        .hushPointerCursor()
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Sleeve Card (Strict Semantics & Zero Mid-Card Gaps)

@MainActor
private struct EditorialSleeveCard: View {
    let album: Album
    let artworkCache: ArtworkCache
    let artworkNamespace: Namespace.ID
    let isCurrentAlbum: Bool
    let isPlayingThisAlbum: Bool
    let hasCustomArtwork: Bool
    let onSelect: () -> Void
    let onCueOrToggle: () -> Void
    let onPlayAlbum: () -> Void
    let onShuffleAlbum: () -> Void
    let onAddToQueue: () -> Void
    let onOpenFocusMode: () -> Void
    let onChooseCustomArtwork: () -> Void
    let onRemoveCustomArtwork: () -> Void
    let onInspectQuality: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var isCardHovered: Bool = false
    @State private var isCueHovered: Bool = false

    private var artistSubtitle: String {
        album.artist.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private var trackCountMeta: String {
        l10n.tracksPlainCount(album.trackCount)
    }

    private var cardBackground: Color {
        if isCurrentAlbum {
            return palette.isDark ? palette.surfaceDim : palette.surfaceDim.opacity(0.75)
        }
        return isCardHovered
            ? (palette.isDark ? palette.surfaceDim.opacity(0.65) : palette.surfaceDim.opacity(0.42))
            : palette.canvas
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top bar: Release year once (borderless monospace) + vermilion marker when active
            HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterSM) {
                if isCurrentAlbum {
                    EditorialVermilionMarker(isPlaying: isPlayingThisAlbum, size: 8)
                }

                if let year = album.year {
                    Text(String(year))
                        .editorialLabelSM()
                        .foregroundStyle(isCurrentAlbum ? palette.textPrimary : palette.textMuted)
                        .monospacedDigit()
                        .lineLimit(1)
                } else {
                    Text(" ")
                        .editorialLabelSM()
                }

                Spacer(minLength: 0)
            }
            .padding(.bottom, EditorialVinylSpacing.gutterSM + 4)

            // Full-bleed sharp 0px square artwork
            Button(action: onSelect) {
                EditorialArtworkFrame(
                    artworkKey: album.artworkKey,
                    artworkCache: artworkCache,
                    pixelSize: 512,
                    fillSpace: false
                )
                .matchedGeometryEffect(id: "album-\(album.id)", in: artworkNamespace, isSource: true)
            }
            .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.985))
            .hushPointerCursor()
            .help("Open \(album.title)")

            Rectangle()
                .fill(palette.borderHairline)
                .frame(height: EditorialVinylSpacing.borderSecondary)
                .padding(.top, EditorialVinylSpacing.gutterMD)
                .padding(.bottom, EditorialVinylSpacing.gutterSM + 4)

            // Tight title + artist cluster (no year duplication)
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterXS) {
                Text(album.title.uppercased())
                    .editorialHeadlineMD()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(album.title)

                Text(artistSubtitle)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(artistSubtitle)
            }

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            // Bottom footer row pushed cleanly to the card floor
            HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterSM) {
                Text(trackCountMeta)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: EditorialVinylSpacing.gutterXS)

                cueButton
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.top, EditorialVinylSpacing.gutterSM)
        }
        .padding(EditorialVinylSpacing.gutterLG)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(cardBackground)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(palette.borderHairline)
                .frame(width: EditorialVinylSpacing.borderSecondary)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.borderHairline)
                .frame(height: EditorialVinylSpacing.borderSecondary)
        }
        .onHover { hovering in
            isCardHovered = hovering
        }
        .contextMenu {
            Button(l10n.menuOpenAlbum, action: onSelect)
            Button(l10n.menuPlayAlbum, action: onPlayAlbum)
            Button(l10n.menuShuffleAlbum, action: onShuffleAlbum)
            Button(l10n.menuAddToQueue, action: onAddToQueue)
            Button(l10n.menuOpenNowPlaying, action: onOpenFocusMode)
            Divider()
            Button(l10n.menuChooseCustomArtwork, action: onChooseCustomArtwork)
            if hasCustomArtwork {
                Button(l10n.menuRemoveCustomArtwork, role: .destructive, action: onRemoveCustomArtwork)
            }
            Divider()
            Button(l10n.menuInspectQuality, action: onInspectQuality)
        }
    }

    /// Calm action semantics: `PAUSE` when playing, `RESUME` when paused, `CUE` when inactive.
    private var cueButton: some View {
        let label: String
        let icon: String
        if isPlayingThisAlbum {
            label = l10n.actionPause
            icon = "pause.fill"
        } else if isCurrentAlbum {
            label = l10n.actionResume
            icon = "play.fill"
        } else {
            label = l10n.actionCue
            icon = "play.fill"
        }

        let isFilled = isCueHovered

        return Button(action: onCueOrToggle) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .medium))
                Text(label)
                    .editorialLabelSM()
                    .lineLimit(1)
            }
            .foregroundStyle(isFilled ? palette.controlOnFill : palette.textPrimary)
            .padding(.horizontal, EditorialVinylSpacing.gutterSM + 2)
            .frame(height: 26)
            .background(isFilled ? palette.controlFill : Color.clear)
            .overlay {
                Rectangle()
                    .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.96))
        .hushPointerCursor()
        .onHover { hovering in
            isCueHovered = hovering
        }
        .accessibilityLabel("\(label) \(album.title)")
    }
}
