import AppKit
import SwiftUI

/// Editorial Vinyl Sleeve library catalog screen.
///
/// Conforms to `MOTION.md`:
/// - Fixed segment `АЛЬБОМЫ / АРТИСТЫ / ТРЕКИ` uses local `matchedGeometryEffect` (`0.16s`, zero bounce)
///   on its active background only, while the content area below performs a `0 ms` hard cut.
/// - Genre filter chips invert instantaneously with zero `matchedGeometryEffect`, flanked by `1px` `‹`/`›`
///   mouse steppers and direct 1:1 mouse-wheel horizontal scrolling.
/// - `LazyVGrid` enforces `.transaction { $0.animation = nil }` so filtering, sorting, and live resize never animate.
/// - `playerStore` playback observation is isolated inside `EditorialSleeveCardCell` leaf views so ticks and
///   Play/Pause toggles never redraw the grid or header.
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
    @Namespace private var subModeNamespace

    @State private var subMode: EditorialArchiveSubMode = .albums
    @State private var selectedGenre: String? = nil
    @State private var searchQuery: String = ""
    @State private var cachedGenres: [String] = []
    @State private var cachedFilteredAlbums: [Album] = []
    @State private var cachedFilteredArtists: [LibraryArtistSummary] = []
    @State private var cachedFilteredTracks: [Track] = []
    @State private var qualityInspectionRequest: QualityInspectionRequest?
    @State private var isArchiveScrolling = false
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
            .onScrollPhaseChange { _, newPhase in
                let scrolling = newPhase != .idle
                guard isArchiveScrolling != scrolling else { return }
                // Hard cut: hover chrome and artwork fades must not animate with the scroll phase.
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    isArchiveScrolling = scrolling
                }
            }
            .environment(\.editorialArchiveIsScrolling, isArchiveScrolling)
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
        let isCompactHeader = availableWidth < 780

        return VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
            if availableWidth < 640 {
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

            // Hairline-divided Sub-Mode Tabs (Albums / Artists / Songs), Sort & Instant Search (⌘F), Genre Ribbon
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                Rectangle()
                    .fill(palette.borderHairline)
                    .frame(height: EditorialVinylSpacing.borderSecondary)

                if isCompactHeader {
                    VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                        archiveSubModeStrip

                        HStack(spacing: EditorialVinylSpacing.gutterSM) {
                            if subMode == .albums {
                                sortMenu
                            }
                            searchField
                                .frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    HStack(spacing: EditorialVinylSpacing.gutterSM) {
                        archiveSubModeStrip

                        Spacer(minLength: EditorialVinylSpacing.gutterSM)

                        if subMode == .albums {
                            sortMenu
                        }
                        searchField
                            .frame(minWidth: 270, idealWidth: 320, maxWidth: 350)
                    }
                }

                if !availableGenres.isEmpty {
                    EditorialGenreRibbonView(
                        allLabel: l10n.allFilterLabel(count: libraryStore.albums.count),
                        allCount: libraryStore.albums.count,
                        genres: availableGenres,
                        selectedGenre: selectedGenre,
                        onSelectGenre: { nextGenre in
                            // Hard cut (0 ms): no withAnimation on filter change so LazyVGrid never flies.
                            var tx = Transaction(animation: nil)
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                selectedGenre = nextGenre
                            }
                        }
                    )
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
        let countLine = pressingCountLine

        return HStack(alignment: .firstTextBaseline, spacing: EditorialVinylSpacing.gutterMD) {
            Text(l10n.navArchive)
                .editorialDisplayLG()
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)

            Text(countLine)
                .editorialLabelMD()
                .foregroundStyle(palette.textMuted)
                .monospacedDigit()
                .editorialNumericTransition(value: countLine)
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
            .accessibilityLabel(l10n.vaultMenuLabel)
        }
    }

    /// Fixed segmented control (`АЛЬБОМЫ / АРТИСТЫ / ТРЕКИ`):
    /// - Content switch is a `0 ms` hard cut (no `withAnimation` around `subMode = mode`).
    /// - Local `matchedGeometryEffect` (`0.16s`, zero bounce) moves only the active segment fill.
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
                    subMode = mode
                } label: {
                    HStack(spacing: 6) {
                        Text(mode.title(l10n: l10n))
                            .editorialLabelSM()
                            .lineLimit(1)
                        Text("\(count)")
                            .font(EditorialVinylFont.labelSM(size: 10))
                            .monospacedDigit()
                            .editorialNumericTransition(value: count)
                            .foregroundStyle(isSelected ? palette.vermilion : palette.textMuted)
                    }
                    .foregroundStyle(isSelected ? palette.controlOnFill : palette.textPrimary)
                    .padding(.horizontal, EditorialVinylSpacing.gutterMD)
                    .frame(height: 30)
                    .background {
                        ZStack {
                            Rectangle()
                                .fill(palette.canvas)
                            if isSelected {
                                Rectangle()
                                    .fill(palette.controlFill)
                                    .matchedGeometryEffect(id: "archive.submode.fill", in: subModeNamespace)
                            }
                        }
                        .animation(
                            EditorialVinylMotion.animation(
                                EditorialVinylMotion.segmentIndicator,
                                reduceMotion: reduceMotion
                            ),
                            value: subMode
                        )
                    }
                    .overlay {
                        Rectangle()
                            .strokeBorder(
                                isSelected ? palette.controlFill : palette.borderPrimary,
                                lineWidth: EditorialVinylSpacing.borderSecondary
                            )
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(EditorialTactileButtonStyle())
                .hushPointerCursor()
                .accessibilityLabel("\(mode.title(l10n: l10n)), \(count)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .fixedSize(horizontal: true, vertical: false)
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
        .accessibilityLabel(l10n.sortLabel(libraryStore.sortOrder))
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
                .accessibilityLabel(l10n.instantSearchPlaceholder)

            // Fixed-width trailing slot prevents layout shift when switching between `⌘F` hint and clear button.
            ZStack {
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.textMuted)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hushPointerCursor()
                    .help(l10n.actionClear)
                    .accessibilityLabel(l10n.actionClear)
                } else {
                    Text("⌘F")
                        .font(EditorialVinylFont.labelSM(size: 9))
                        .foregroundStyle(palette.textMuted)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 22, height: 20, alignment: .trailing)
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
            EditorialVinylMotion.hoverAnimation(isHovered: isSearchFocused, reduceMotion: reduceMotion),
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
                .monospacedDigit()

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

        return LazyVGrid(columns: columns, alignment: .leading, spacing: 0) {
            ForEach(filteredAlbums) { album in
                EditorialSleeveCardCell(
                    album: album,
                    libraryStore: libraryStore,
                    playerStore: playerStore,
                    onSelect: { onSelectAlbum(album) },
                    onOpenFocusMode: onOpenFocusMode,
                    onInspectQuality: { qualityInspectionRequest = .forAlbum(album) }
                )
            }
        }
        .transaction { transaction in
            // Hard cut (0 ms): search, genre filter, sort order, and live window resize never animate grid items.
            transaction.animation = nil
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
        let footerCounts = "\(l10n.albumsPhrase(libraryStore.albums.count)) · \(l10n.artistsPhrase(libraryStore.artistCount))"

        return HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterMD) {
            Text(l10n.archiveFooterTitle)
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            Text(footerCounts)
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
                .monospacedDigit()
                .editorialNumericTransition(value: footerCounts)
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

// MARK: - Genre Filter Ribbon (Mouse Steppers + Wheel Scroll, Zero matchedGeometryEffect)

private struct GenreScrollMetrics: Equatable {
    let offsetX: CGFloat
    let contentWidth: CGFloat
    let containerWidth: CGFloat

    var maxOffsetX: CGFloat {
        max(0, contentWidth - containerWidth)
    }

    var canScrollLeft: Bool {
        offsetX > 2
    }

    var canScrollRight: Bool {
        maxOffsetX > 2 && offsetX < (maxOffsetX - 2)
    }

    var hasOverflow: Bool {
        maxOffsetX > 2
    }
}

@MainActor
private struct EditorialGenreRibbonView: View {
    let allLabel: String
    let allCount: Int
    let genres: [String]
    let selectedGenre: String?
    let onSelectGenre: (String?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n

    @State private var scrollPosition = ScrollPosition(x: 0)
    @State private var metrics = GenreScrollMetrics(offsetX: 0, contentWidth: 0, containerWidth: 0)
    @State private var isStripHovered: Bool = false

    private let stepDistance: CGFloat = 220

    var body: some View {
        HStack(spacing: EditorialVinylSpacing.gutterXS) {
            if metrics.hasOverflow {
                ribbonStepperButton(
                    systemImage: "chevron.left",
                    isEnabled: metrics.canScrollLeft,
                    accessibilityLabel: l10n.language == .ru ? "Прокрутить жанры влево" : "Scroll genres left"
                ) {
                    stepScroll(by: -stepDistance)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: EditorialVinylSpacing.gutterXS) {
                    EditorialGenreFilterChip(
                        title: allLabel,
                        numericValue: allCount,
                        isSelected: selectedGenre == nil,
                        action: { onSelectGenre(nil) }
                    )

                    ForEach(genres, id: \.self) { genre in
                        let isSelected = selectedGenre.map {
                            EditorialVinylFormatting.genreDedupKey($0) == EditorialVinylFormatting.genreDedupKey(genre)
                        } ?? false
                        EditorialGenreFilterChip(
                            title: genre,
                            numericValue: nil,
                            isSelected: isSelected,
                            action: { onSelectGenre(isSelected ? nil : genre) }
                        )
                    }
                }
                .padding(.trailing, metrics.hasOverflow ? 8 : 0)
            }
            .scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: GenreScrollMetrics.self) { geo in
                GenreScrollMetrics(
                    offsetX: max(0, geo.contentOffset.x + geo.contentInsets.leading),
                    contentWidth: geo.contentSize.width,
                    containerWidth: geo.containerSize.width
                )
            } action: { _, newMetrics in
                if metrics != newMetrics {
                    metrics = newMetrics
                }
            }
            .overlay(alignment: .trailing) {
                if metrics.canScrollRight {
                    LinearGradient(
                        colors: [palette.canvas.opacity(0), palette.canvas],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 24)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .leading) {
                if metrics.canScrollLeft {
                    LinearGradient(
                        colors: [palette.canvas, palette.canvas.opacity(0)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 18)
                    .allowsHitTesting(false)
                }
            }
            .onHover { hovering in
                isStripHovered = hovering
            }
            .background {
                // Direct 1:1 mouse-wheel translation into horizontal offset when hovering the genre strip.
                HorizontalWheelScrollBridge(isActive: isStripHovered && metrics.hasOverflow) { deltaX in
                    let target = min(max(metrics.offsetX + deltaX, 0), metrics.maxOffsetX)
                    scrollPosition.scrollTo(x: target)
                }
                .frame(width: 0, height: 0)
            }

            if metrics.hasOverflow {
                ribbonStepperButton(
                    systemImage: "chevron.right",
                    isEnabled: metrics.canScrollRight,
                    accessibilityLabel: l10n.language == .ru ? "Прокрутить жанры вправо" : "Scroll genres right"
                ) {
                    stepScroll(by: stepDistance)
                }
            }
        }
    }

    private func stepScroll(by delta: CGFloat) {
        let target = min(max(metrics.offsetX + delta, 0), metrics.maxOffsetX)
        withAnimation(EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: reduceMotion)) {
            scrollPosition.scrollTo(x: target)
        }
    }

    private func ribbonStepperButton(
        systemImage: String,
        isEnabled: Bool,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isEnabled ? palette.textPrimary : palette.textMuted)
                .frame(width: 24, height: 28)
                .background(palette.canvas)
                .overlay {
                    Rectangle()
                        .strokeBorder(
                            isEnabled ? palette.borderPrimary : palette.borderHairline,
                            lineWidth: EditorialVinylSpacing.borderSecondary
                        )
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1.0 : 0.35)
        .hushPointerCursor(isEnabled)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// Captures non-trackpad vertical mouse-wheel scrolling while hovered over the horizontal genre strip
/// and converts it 1:1 into horizontal scroll deltas without interfering with native trackpad swipes.
private struct HorizontalWheelScrollBridge: NSViewRepresentable {
    let isActive: Bool
    let onHorizontalDelta: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isActive: isActive, onHorizontalDelta: onHorizontalDelta)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.install(attachedTo: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isActive = isActive
        context.coordinator.onHorizontalDelta = onHorizontalDelta
        context.coordinator.attachedView = nsView
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    @MainActor
    final class Coordinator {
        var isActive: Bool
        var onHorizontalDelta: (CGFloat) -> Void
        weak var attachedView: NSView?

        private final class MonitorBox: @unchecked Sendable {
            var token: Any?
        }

        private let box = MonitorBox()

        init(isActive: Bool, onHorizontalDelta: @escaping (CGFloat) -> Void) {
            self.isActive = isActive
            self.onHorizontalDelta = onHorizontalDelta
        }

        deinit {
            let box = self.box
            if box.token != nil {
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        if let token = box.token {
                            NSEvent.removeMonitor(token)
                            box.token = nil
                        }
                    }
                } else {
                    Task { @MainActor in
                        if let token = box.token {
                            NSEvent.removeMonitor(token)
                            box.token = nil
                        }
                    }
                }
            }
        }

        func install(attachedTo view: NSView) {
            attachedView = view
            guard box.token == nil else { return }
            box.token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                let eventWindowNumber = event.windowNumber
                let hasPrecise = event.hasPreciseScrollingDeltas
                let deltaX = event.scrollingDeltaX
                let deltaY = event.scrollingDeltaY
                let consumed = MainActor.assumeIsolated { () -> Bool in
                    guard let self, self.isActive else { return false }
                    if let win = self.attachedView?.window, win.windowNumber != eventWindowNumber {
                        return false
                    }
                    // Translate standard mouse-wheel vertical clicks into direct horizontal scroll;
                    // let trackpad precise horizontal swipes pass natively to ScrollView.
                    guard !hasPrecise, abs(deltaY) > abs(deltaX), deltaY != 0 else {
                        return false
                    }
                    self.onHorizontalDelta(-deltaY * 14)
                    return true
                }
                return consumed ? nil : event
            }
        }

        func remove() {
            if let token = box.token {
                NSEvent.removeMonitor(token)
                box.token = nil
            }
        }
    }
}

// MARK: - Genre Filter Chip (Zero matchedGeometryEffect, Crisp Inversion)

@MainActor
private struct EditorialGenreFilterChip: View {
    let title: String
    let numericValue: Int?
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Group {
                if let numericValue {
                    Text(title)
                        .editorialLabelSM()
                        .monospacedDigit()
                        .editorialNumericTransition(value: numericValue)
                } else {
                    Text(title)
                        .editorialLabelSM()
                }
            }
            .foregroundStyle(isSelected ? palette.controlOnFill : palette.textPrimary)
            .lineLimit(1)
            .padding(.horizontal, EditorialVinylSpacing.gutterMD)
            .frame(height: 28)
            .background(isSelected ? palette.controlFill : (isHovered ? palette.surfaceDim : palette.canvas))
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

// MARK: - Isolated Card Cell Wrapper (Fine-Grained @Observable)

/// Leaf wrapper observing `playerStore` per card so playback toggles never invalidate `LazyVGrid`.
@MainActor
private struct EditorialSleeveCardCell: View {
    let album: Album
    let libraryStore: LibraryStore
    let playerStore: PlayerStore
    let onSelect: () -> Void
    let onOpenFocusMode: () -> Void
    let onInspectQuality: () -> Void

    var body: some View {
        let isCurrentAlbum = playerStore.currentTrack?.albumID == album.id
        let isPlayingThisAlbum = isCurrentAlbum && playerStore.isPlaying

        EditorialSleeveCard(
            album: album,
            artworkCache: libraryStore.artworkCache,
            isCurrentAlbum: isCurrentAlbum,
            isPlayingThisAlbum: isPlayingThisAlbum,
            hasCustomArtwork: libraryStore.hasCustomArtwork(forAlbumID: album.id),
            onSelect: onSelect,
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
            onInspectQuality: onInspectQuality
        )
    }
}

// MARK: - Sleeve Card (Zero Cover Scale, Quiet Hover Trigger, Explicit "—" Year)

@MainActor
private struct EditorialSleeveCard: View {
    let album: Album
    let artworkCache: ArtworkCache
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
    @Environment(\.editorialArchiveIsScrolling) private var isArchiveScrolling
    @Environment(\.l10n) private var l10n
    @State private var isCardPointerHovered: Bool = false
    @State private var isCardHovered: Bool = false
    @State private var isCuePointerHovered: Bool = false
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

    private var cueActionLabel: String {
        if isPlayingThisAlbum {
            return l10n.actionPause
        } else if isCurrentAlbum {
            return l10n.actionResume
        } else {
            return l10n.actionCue
        }
    }

    private var cueActionIcon: String {
        isPlayingThisAlbum ? "pause.fill" : "play.fill"
    }

    var body: some View {
        let showsOverlayTrigger = isCardHovered || isCurrentAlbum

        VStack(alignment: .leading, spacing: 0) {
            // Top bar: Release year (or explicit "—" placeholder so row rhythm never collapses) + active marker
            HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterSM) {
                if isCurrentAlbum {
                    EditorialVermilionMarker(isPlaying: isPlayingThisAlbum, size: 8)
                }

                Text(album.year.map(String.init) ?? "—")
                    .editorialLabelSM()
                    .foregroundStyle(isCurrentAlbum ? palette.textPrimary : palette.textMuted)
                    .monospacedDigit()
                    .lineLimit(1)
                    .accessibilityLabel(
                        album.year.map(String.init) ?? (l10n.language == .ru ? "Год неизвестен" : "Year unknown")
                    )

                Spacer(minLength: 0)
            }
            .frame(height: 16)
            .padding(.bottom, EditorialVinylSpacing.gutterSM + 4)

            // Full-bleed sharp 0px square artwork — zero scaleEffect, compact hover/active play overlay
            ZStack(alignment: .bottomTrailing) {
                Button(action: onSelect) {
                    EditorialArtworkFrame(
                        artworkKey: album.artworkKey,
                        artworkCache: artworkCache,
                        pixelSize: 512,
                        fillSpace: false
                    )
                    .overlay {
                        Rectangle()
                            .strokeBorder(
                                (isCardHovered || isCurrentAlbum) ? palette.borderPrimary : Color.clear,
                                lineWidth: EditorialVinylSpacing.borderSecondary
                            )
                    }
                }
                .buttonStyle(.plain)
                .hushPointerCursor()
                .help("Open \(album.title)")
                .accessibilityLabel("\(album.title), \(album.artist)")

                coverPlayOverlay
                    .padding(EditorialVinylSpacing.gutterSM)
                    .opacity(showsOverlayTrigger ? 1.0 : 0.0)
                    .allowsHitTesting(showsOverlayTrigger)
                    .animation(
                        isArchiveScrolling
                            ? nil
                            : EditorialVinylMotion.hoverAnimation(
                                isHovered: showsOverlayTrigger,
                                reduceMotion: reduceMotion
                            ),
                        value: showsOverlayTrigger
                    )
            }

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
                    .lineLimit(2, reservesSpace: true)
                    .truncationMode(.tail)
                    .help(album.title)

                Text(artistSubtitle)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(artistSubtitle)
            }

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            // Quiet fixed-height bottom footer (repeated bordered buttons removed to eliminate grid noise)
            HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterSM) {
                Text(trackCountMeta)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: EditorialVinylSpacing.gutterXS)

                if isCurrentAlbum {
                    Text(isPlayingThisAlbum ? l10n.statusPlaying : l10n.statusPaused)
                        .font(EditorialVinylFont.labelSM(size: 9))
                        .tracking(0.6)
                        .foregroundStyle(isPlayingThisAlbum ? palette.vermilion : palette.textMuted)
                        .lineLimit(1)
                }
            }
            .frame(height: 18)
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
        .editorialArchiveHover(
            isPointerHovered: $isCardPointerHovered,
            showsHoverChrome: $isCardHovered,
            reduceMotion: reduceMotion
        )
        .accessibilityAction(named: Text("\(cueActionLabel) \(album.title)")) {
            onCueOrToggle()
        }
        .contextMenu {
            Button(isPlayingThisAlbum ? l10n.actionPause : (isCurrentAlbum ? l10n.actionResume : l10n.menuPlayAlbum), action: onCueOrToggle)
            Button(l10n.menuOpenAlbum, action: onSelect)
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

    private var coverPlayOverlay: some View {
        let isInverted = isCueHovered || isPlayingThisAlbum

        return Button(action: onCueOrToggle) {
            HStack(spacing: 4) {
                Image(systemName: cueActionIcon)
                    .font(.system(size: 10, weight: .semibold))
                    .editorialSymbolReplace(reduceMotion: reduceMotion)
                Text(cueActionLabel)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .lineLimit(1)
            }
            .foregroundStyle(isInverted ? palette.controlOnFill : palette.textPrimary)
            .padding(.horizontal, EditorialVinylSpacing.gutterSM + 2)
            .frame(height: 28)
            .background(isInverted ? palette.controlFill : palette.surfaceElevated)
            .overlay {
                Rectangle()
                    .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle())
        .hushPointerCursor()
        .editorialArchiveHover(
            isPointerHovered: $isCuePointerHovered,
            showsHoverChrome: $isCueHovered,
            reduceMotion: reduceMotion
        )
        .accessibilityLabel("\(cueActionLabel) \(album.title)")
    }
}
