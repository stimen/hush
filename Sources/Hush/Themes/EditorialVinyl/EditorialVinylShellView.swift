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
    @State private var isCoverInspectPresented: Bool = false
    @State private var coverInspectAlbumID: String?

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

    private var obiCenterContent: EditorialObiCenterContent {
        switch activeScreen {
        case .sleeve:
            let tracks = currentAlbum?.tracks ?? []
            return .sleeveTrackIndex(
                tracks: tracks,
                onSelectTrack: { track in
                    if let album = currentAlbum {
                        playerStore.playAlbum(album, startingAt: track)
                    }
                }
            )

        case .archive:
            return .trackPositionSummary(screenSubtitle: l10n.subtitleActiveTrack)

        case .focus:
            return .trackPositionSummary(screenSubtitle: l10n.subtitleActiveTrack)

        case .lyrics:
            return .trackPositionSummary(screenSubtitle: l10n.subtitleInsertSheet)

        case .queue:
            return .trackPositionSummary(screenSubtitle: l10n.subtitlePlayLedger)

        case .soulseek:
            return .trackPositionSummary(screenSubtitle: l10n.subtitleSoulseek)
        }
    }

    public var body: some View {
        ZStack(alignment: .top) {
        VStack(spacing: 0) {
            EditorialTopBarView(isFullScreen: navStore.isFullScreen)

            HStack(spacing: 0) {
                EditorialObiStripView(
                    activeScreen: activeScreen,
                    centerContent: obiCenterContent,
                    topClearance: topClearance,
                    playerStore: playerStore,
                    libraryStore: libraryStore,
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
                        .id(activeScreen)

                    EditorialNoticeOverlayHost(playerStore: playerStore)
                        .padding(.horizontal, EditorialVinylSpacing.pageMargin)
                        .padding(.bottom, EditorialVinylSpacing.gutterMD)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            // Persistent full-width bottom global player bar across Archive, Album, Lyrics, and Queue (hard cut 0ms)
            if showsGlobalPlayerBar {
                EditorialGlobalPlayerBar(
                    playerStore: playerStore,
                    libraryStore: libraryStore,
                    activeScreen: activeScreen,
                    onOpenFocusMode: {
                        navigate(to: .focus)
                    },
                    onOpenCoverInspect: {
                        if let albumID = playerStore.currentTrack?.albumID {
                            presentCoverInspect(albumID: albumID)
                        }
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
            }
        }

        if isCoverInspectPresented,
           let albumID = coverInspectAlbumID,
           let album = libraryStore.album(forID: albumID)
        {
            EditorialCoverInspectView(
                album: album,
                libraryStore: libraryStore,
                onClose: {
                    dismissCoverInspect()
                }
            )
            .padding(.top, EditorialVinylSpacing.topBarHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .zIndex(50)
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
                onSelectScreen: { screen in
                    if screen == .soulseek {
                        navStore.openSoulseek()
                    }
                    navigate(to: screen)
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
                    isCoverInspectPresented || activeScreen != .archive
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
                onOpenCoverInspect: {
                    if let albumID = sleeveAlbum?.id {
                        presentCoverInspect(albumID: albumID)
                    }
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
                },
                onOpenCoverInspect: {
                    if let albumID = playerStore.currentTrack?.albumID {
                        presentCoverInspect(albumID: albumID)
                    }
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
        dismissCoverInspect()
        guard activeScreen != target else { return }
        if target == .lyrics, let track = playerStore.currentTrack {
            lyricsStore.loadLyricsIfNeeded(for: track)
        }
        // Hard cut (0 ms) per MOTION.md — sidebar navigation never slides/fades.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            activeScreen = target
        }
    }

    private func presentCoverInspect(albumID: String) {
        guard libraryStore.album(forID: albumID) != nil else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            coverInspectAlbumID = albumID
            isCoverInspectPresented = true
        }
    }

    private func dismissCoverInspect() {
        guard isCoverInspectPresented else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            isCoverInspectPresented = false
            coverInspectAlbumID = nil
        }
    }

    private func handleBackAction() {
        if isCoverInspectPresented {
            dismissCoverInspect()
            return
        }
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

/// Isolated leaf overlay so audio/skipped-file banner updates never invalidate `EditorialVinylShellView.body`.
@MainActor
private struct EditorialNoticeOverlayHost: View {
    let playerStore: PlayerStore

    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n

    var body: some View {
        let notice = playerStore.audioNotice
        let skipped = playerStore.skippedFileBanner

        if notice != nil || skipped != nil {
            VStack(spacing: EditorialVinylSpacing.gutterSM) {
                if let notice {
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
                        .accessibilityLabel(l10n.actionDismiss)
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

                if let skipped {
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
                        .accessibilityLabel(l10n.actionReveal)
                        Button(l10n.actionDismiss) {
                            playerStore.dismissSkippedBanner()
                        }
                        .buttonStyle(EditorialTactileButtonStyle())
                        .editorialLabelSM()
                        .foregroundStyle(palette.textMuted)
                        .accessibilityLabel(l10n.actionDismiss)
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
    }
}
