import AppKit
import SwiftUI

/// Root desktop shell for the **Editorial Vinyl Sleeve** theme.
/// Hosts the left editorial obi-strip navigation rail alongside all 5 screens
/// (`Archive`, `Album`, `Now Playing`, `Lyrics`, `Queue`) plus a persistent full-width
/// bottom player bar across all non-Focus screens — without touching any player logic.
@MainActor
public struct EditorialVinylShellView: View {
    public let libraryStore: LibraryStore
    public let playerStore: PlayerStore
    public let focusStore: FocusModeStore
    public let lyricsStore: LyricsStore
    public let navStore: AppNavigationStore
    public let soulseekStore: SoulseekStore
    public let preferences: HushPreferences

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow
    @Namespace private var artworkNamespace

    @State private var activeScreen: EditorialVinylScreen = .archive

    public init(
        libraryStore: LibraryStore,
        playerStore: PlayerStore,
        focusStore: FocusModeStore,
        lyricsStore: LyricsStore,
        navStore: AppNavigationStore,
        soulseekStore: SoulseekStore = SoulseekStore(),
        preferences: HushPreferences = .shared
    ) {
        self.libraryStore = libraryStore
        self.playerStore = playerStore
        self.focusStore = focusStore
        self.lyricsStore = lyricsStore
        self.navStore = navStore
        self.soulseekStore = soulseekStore
        self.preferences = preferences
    }

    private var l10n: HushStrings {
        HushStrings.forLanguage(preferences.appLanguage)
    }

    private var palette: EditorialVinylPalette {
        EditorialVinylPalette.resolved(
            for: preferences.editorialAppearance,
            systemColorScheme: colorScheme
        )
    }

    private var topClearance: CGFloat {
        0
    }

    private var showsGlobalPlayerBar: Bool {
        activeScreen != .focus
    }

    private var currentAlbum: Album? {
        if let selectedID = navStore.selectedAlbumID,
           let selected = libraryStore.album(forID: selectedID)
        {
            return selected
        }
        if let trackAlbumID = playerStore.currentTrack?.albumID,
           let playing = libraryStore.album(forID: trackAlbumID)
        {
            return playing
        }
        return libraryStore.sortedAlbums.first
    }

    private var activeTrackPositionLabel: String {
        guard let track = playerStore.currentTrack else { return "--" }
        let album = libraryStore.album(forID: track.albumID)
        let total = album?.trackCount ?? 0
        let index: Int
        if let num = track.trackNumber, num > 0 {
            index = num
        } else if let album,
                  let idx = album.tracks.firstIndex(where: { $0.id == track.id })
        {
            index = idx + 1
        } else {
            index = 1
        }
        let paddedIdx = EditorialVinylFormatting.zeroPaddedIndex(index)
        if total > 0 {
            return "\(paddedIdx) / \(EditorialVinylFormatting.zeroPaddedIndex(total))"
        }
        return paddedIdx
    }

    private var obiCenterContent: EditorialObiCenterContent {
        switch activeScreen {
        case .sleeve:
            let tracks = currentAlbum?.tracks ?? []
            return .sleeveTrackIndex(
                tracks: tracks,
                activeTrackID: playerStore.currentTrack?.id,
                onSelectTrack: { track in
                    if let album = currentAlbum {
                        playerStore.playAlbum(album, startingAt: track)
                    }
                }
            )

        case .archive:
            return .trackPositionSummary(
                trackPositionLabel: activeTrackPositionLabel,
                screenSubtitle: l10n.subtitleActiveTrack
            )

        case .focus:
            return .trackPositionSummary(
                trackPositionLabel: activeTrackPositionLabel,
                screenSubtitle: l10n.subtitleActiveTrack
            )

        case .lyrics:
            return .trackPositionSummary(
                trackPositionLabel: activeTrackPositionLabel,
                screenSubtitle: l10n.subtitleInsertSheet
            )

        case .queue:
            return .trackPositionSummary(
                trackPositionLabel: activeTrackPositionLabel,
                screenSubtitle: l10n.subtitlePlayLedger
            )

        case .soulseek:
            return .trackPositionSummary(
                trackPositionLabel: activeTrackPositionLabel,
                screenSubtitle: l10n.subtitleSoulseek
            )
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            EditorialTopBarView(isFullScreen: navStore.isFullScreen)

            HStack(spacing: 0) {
                EditorialObiStripView(
                    isPlaying: playerStore.isPlaying,
                    hasCurrentTrack: playerStore.currentTrack != nil,
                    activeScreen: activeScreen,
                    dacRateLabel: EditorialVinylFormatting.obiDACLabel(
                        diagnostics: playerStore.audioDiagnostics,
                        track: playerStore.currentTrack
                    ),
                    signalSpecLabel: EditorialVinylFormatting.signalSpec(
                        diagnostics: playerStore.audioDiagnostics,
                        track: playerStore.currentTrack
                    ),
                    centerContent: obiCenterContent,
                    topClearance: topClearance,
                    playerStore: playerStore,
                    onTogglePlayPause: {
                        if playerStore.currentTrack != nil {
                            playerStore.togglePlayPause()
                        } else if let firstAlbum = currentAlbum {
                            playerStore.playAlbum(firstAlbum, shuffled: false)
                        }
                    },
                    onSelectScreen: { screen in
                        navigate(to: screen)
                    },
                    onOpenSettings: {
                        openWindow(id: "settings")
                    }
                )

                ZStack(alignment: .bottom) {
                    palette.canvas
                        .ignoresSafeArea()

                    screenViewport
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(EditorialVinylMotion.sheetTransition(reduceMotion: reduceMotion))
                        .id(activeScreen)

                    if playerStore.audioNotice != nil || playerStore.skippedFileBanner != nil {
                        editorialNoticeOverlay
                            .padding(.horizontal, EditorialVinylSpacing.pageMargin)
                            .padding(.bottom, EditorialVinylSpacing.gutterMD)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            // Persistent full-width bottom global player bar across Archive, Album, Lyrics, and Queue
            if showsGlobalPlayerBar {
                EditorialGlobalPlayerBar(
                    playerStore: playerStore,
                    libraryStore: libraryStore,
                    activeScreen: activeScreen,
                    onOpenFocusMode: {
                        navigate(to: .focus)
                    },
                    onOpenSleeve: { albumID in
                        if let album = libraryStore.album(forID: albumID) {
                            navStore.openAlbum(album)
                        }
                        navigate(to: .sleeve)
                    },
                    onToggleQueue: {
                        navigate(to: activeScreen == .queue ? .archive : .queue)
                    }
                )
                .zIndex(10)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .move(edge: .bottom).combined(with: .opacity)
                )
            }
        }
        .environment(\.editorialPalette, palette)
        .environment(\.l10n, l10n)
        .background(palette.canvas.ignoresSafeArea())
        .ignoresSafeArea(.all, edges: .top)
        .background {
            WindowChromeConfigurator(
                backgroundColor: palette.canvas,
                colorSchemeOverride: preferences.editorialAppearance.preferredColorScheme,
                hideStandardWindowButtons: true
            ) { isFullScreen in
                if navStore.isFullScreen != isFullScreen {
                    navStore.isFullScreen = isFullScreen
                }
            }
            .frame(width: 0, height: 0)

            KeyboardShortcutMonitor(
                onSpace: {
                    playerStore.togglePlayPause()
                },
                onEscape: {
                    handleBackAction()
                },
                onToggleQueue: {
                    navigate(to: activeScreen == .queue ? .archive : .queue)
                },
                onToggleSidebar: {},
                onSelectAlbums: {
                    navStore.returnToAlbums()
                    navigate(to: .archive)
                },
                onPrevious: {
                    playerStore.previousTrack()
                },
                onNext: {
                    playerStore.nextTrack()
                },
                onToggleFocusMode: {
                    navigate(to: activeScreen == .focus ? .archive : .focus)
                },
                onToggleLyrics: {
                    if let track = playerStore.currentTrack {
                        lyricsStore.loadLyricsIfNeeded(for: track)
                    }
                    navigate(to: activeScreen == .lyrics ? .focus : .lyrics)
                },
                onFind: {
                    navStore.requestFind()
                }
            )
            .frame(width: 0, height: 0)

            TrackpadBackGestureMonitor(
                canGoBack: {
                    activeScreen != .archive
                },
                onBack: {
                    handleBackAction()
                }
            )
            .frame(width: 0, height: 0)
        }
        .onAppear {
            EditorialVinylFont.registerFontsIfNeeded()
            syncInitialScreenFromNavigation()
        }
        .onChange(of: playerStore.currentTrack?.id) { _, _ in
            focusStore.handleTrackChange(
                playerStore.currentTrack,
                artworkCache: libraryStore.artworkCache,
                reduceMotion: reduceMotion
            )
            lyricsStore.handleTrackChange(playerStore.currentTrack)
            if activeScreen == .lyrics {
                lyricsStore.loadLyricsIfNeeded(for: playerStore.currentTrack)
            }
        }
        .onChange(of: libraryStore.artworkCache.revision(forKey: playerStore.currentTrack?.artworkKey ?? "")) { _, _ in
            focusStore.reloadArtwork(
                for: playerStore.currentTrack,
                artworkCache: libraryStore.artworkCache,
                reduceMotion: reduceMotion
            )
            playerStore.syncNowPlaying()
        }
        .onChange(of: navStore.toggleFocusRequestID) { _, _ in
            navigate(to: activeScreen == .focus ? .archive : .focus)
        }
        .onChange(of: navStore.dismissFocusRequestID) { _, _ in
            if activeScreen == .focus || activeScreen == .lyrics {
                navigate(to: .archive)
            }
        }
        .onChange(of: navStore.toggleLyricsRequestID) { _, _ in
            if let track = playerStore.currentTrack {
                lyricsStore.loadLyricsIfNeeded(for: track)
            }
            navigate(to: activeScreen == .lyrics ? .focus : .lyrics)
        }
        .onChange(of: navStore.isQueueVisible) { _, isVisible in
            if isVisible && activeScreen != .queue {
                navigate(to: .queue)
            } else if !isVisible && activeScreen == .queue {
                navigate(to: .archive)
            }
        }
        .onChange(of: navStore.screenRequestID) { _, _ in
            guard let target = navStore.requestedScreen else { return }
            if target == .lyrics, let track = playerStore.currentTrack {
                lyricsStore.loadLyricsIfNeeded(for: track)
            }
            navigate(to: target)
        }
        .onChange(of: navStore.activeSection) { _, section in
            if section == .soulseek && activeScreen != .soulseek {
                navigate(to: .soulseek)
            } else if section == .albums && activeScreen == .soulseek {
                navigate(to: .archive)
            }
        }
        .onChange(of: navStore.focusSearchRequestID) { _, _ in
            if activeScreen == .soulseek {
                soulseekStore.selectedTab = .search
            } else if activeScreen != .archive {
                navStore.returnToAlbums()
                navigate(to: .archive)
            }
        }
    }

    // MARK: - Active Screen Viewport

    @ViewBuilder
    private var screenViewport: some View {
        switch activeScreen {
        case .archive:
            EditorialLibraryArchiveView(
                libraryStore: libraryStore,
                playerStore: playerStore,
                artworkNamespace: artworkNamespace,
                topClearance: topClearance,
                focusSearchRequestID: navStore.focusSearchRequestID,
                onSelectAlbum: { album in
                    navStore.openAlbum(album)
                    navigate(to: .sleeve)
                },
                onOpenFocusMode: {
                    navigate(to: .focus)
                }
            )

        case .sleeve:
            let sleeveAlbum = currentAlbum
            EditorialVinylSleeveView(
                album: sleeveAlbum,
                libraryStore: libraryStore,
                playerStore: playerStore,
                artworkNamespace: artworkNamespace,
                topClearance: topClearance,
                onBackToArchive: {
                    navStore.returnToAlbums()
                    navigate(to: .archive)
                },
                onOpenFocusMode: {
                    navigate(to: .focus)
                },
                onOpenLyrics: {
                    if let track = playerStore.currentTrack {
                        lyricsStore.loadLyricsIfNeeded(for: track)
                    }
                    navigate(to: .lyrics)
                },
                onOpenQueue: {
                    navigate(to: .queue)
                }
            )

        case .focus:
            EditorialFocusNowPlayingView(
                playerStore: playerStore,
                libraryStore: libraryStore,
                artworkNamespace: artworkNamespace,
                topClearance: topClearance,
                onOpenArchive: {
                    navigate(to: .archive)
                },
                onOpenSleeve: { albumID in
                    if let album = libraryStore.album(forID: albumID) {
                        navStore.openAlbum(album)
                    }
                    navigate(to: .sleeve)
                },
                onOpenLyrics: {
                    if let track = playerStore.currentTrack {
                        lyricsStore.loadLyricsIfNeeded(for: track)
                    }
                    navigate(to: .lyrics)
                },
                onOpenQueue: {
                    navigate(to: .queue)
                }
            )

        case .lyrics:
            EditorialLyricsLinerNotesView(
                playerStore: playerStore,
                libraryStore: libraryStore,
                lyricsStore: lyricsStore,
                topClearance: topClearance,
                onOpenArchive: {
                    navigate(to: .archive)
                },
                onOpenFocusMode: {
                    navigate(to: .focus)
                }
            )

        case .queue:
            EditorialQueueNextSideView(
                playerStore: playerStore,
                libraryStore: libraryStore,
                topClearance: topClearance,
                onOpenArchive: {
                    navigate(to: .archive)
                },
                onOpenFocusMode: {
                    navigate(to: .focus)
                }
            )

        case .soulseek:
            EditorialSoulseekView(
                store: soulseekStore,
                hasLibraryFolder: libraryStore.folderURL != nil,
                topClearance: topClearance,
                focusSearchRequestID: navStore.focusSearchRequestID
            )
        }
    }

    // MARK: - Archival Notice Overlay

    private var editorialNoticeOverlay: some View {
        VStack(spacing: EditorialVinylSpacing.gutterSM) {
            if let notice = playerStore.audioNotice {
                HStack(spacing: EditorialVinylSpacing.gutterMD) {
                    Rectangle()
                        .fill(palette.vermilion)
                        .frame(width: 8, height: 8)
                    Text(notice.message.uppercased())
                        .editorialLabelSM()
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: EditorialVinylSpacing.gutterSM)
                    Button(l10n.actionDismiss) {
                        playerStore.dismissAudioNotice()
                    }
                    .buttonStyle(EditorialTactileButtonStyle())
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                }
                .padding(.horizontal, EditorialVinylSpacing.gutterMD)
                .padding(.vertical, EditorialVinylSpacing.gutterSM)
                .background(palette.surfaceElevated)
                .overlay {
                    Rectangle()
                        .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                }
                .frame(maxWidth: 640)
            }

            if let skipped = playerStore.skippedFileBanner {
                HStack(spacing: EditorialVinylSpacing.gutterMD) {
                    Rectangle()
                        .fill(palette.vermilion)
                        .frame(width: 8, height: 8)
                    Text("\(l10n.settingsSkippedPrefix) \(skipped.fileName.uppercased())")
                        .editorialLabelSM()
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: EditorialVinylSpacing.gutterSM)
                    Button(l10n.actionReveal) {
                        playerStore.revealSkippedFileInFinder()
                    }
                    .buttonStyle(EditorialTactileButtonStyle())
                    .editorialLabelSM()
                    .foregroundStyle(palette.textPrimary)
                    Button(l10n.actionDismiss) {
                        playerStore.dismissSkippedBanner()
                    }
                    .buttonStyle(EditorialTactileButtonStyle())
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                }
                .padding(.horizontal, EditorialVinylSpacing.gutterMD)
                .padding(.vertical, EditorialVinylSpacing.gutterSM)
                .background(palette.surfaceElevated)
                .overlay {
                    Rectangle()
                        .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                }
                .frame(maxWidth: 640)
            }
        }
    }

    // MARK: - Navigation Helpers

    private func syncInitialScreenFromNavigation() {
        if focusStore.isPresented {
            activeScreen = lyricsStore.isLyricsVisible ? .lyrics : .focus
        } else if navStore.isQueueVisible {
            activeScreen = .queue
        } else if navStore.selectedAlbumID != nil {
            activeScreen = .sleeve
        } else {
            activeScreen = .archive
        }
    }

    private func navigate(to target: EditorialVinylScreen) {
        guard activeScreen != target else { return }
        if target == .lyrics, let track = playerStore.currentTrack {
            lyricsStore.loadLyricsIfNeeded(for: track)
        }
        withAnimation(EditorialVinylMotion.animation(EditorialVinylMotion.surfaceEnter, reduceMotion: reduceMotion)) {
            activeScreen = target
        }
    }

    private func handleBackAction() {
        switch activeScreen {
        case .lyrics:
            navigate(to: .focus)
        case .focus:
            if navStore.selectedAlbumID != nil {
                navigate(to: .sleeve)
            } else {
                navigate(to: .archive)
            }
        case .queue:
            if navStore.isQueueVisible {
                navStore.toggleQueue()
            }
            navigate(to: .archive)
        case .sleeve, .soulseek:
            navStore.returnToAlbums()
            navigate(to: .archive)
        case .archive:
            break
        }
    }
}
