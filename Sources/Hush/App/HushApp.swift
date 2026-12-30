import AppKit
import SwiftUI

@MainActor
final class HushAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (@MainActor () -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
        onTerminate = nil
    }
}

@main
struct HushApp: App {
    @NSApplicationDelegateAdaptor(HushAppDelegate.self) private var appDelegate

    @State private var libraryStore: LibraryStore
    @State private var queueStore: QueueStore
    @State private var playerStore: PlayerStore
    @State private var focusStore: FocusModeStore
    @State private var lyricsStore: LyricsStore
    @State private var navStore: AppNavigationStore
    @State private var soulseekStore: SoulseekStore
    @State private var preferences: HushPreferences = .shared

    init() {
        let library = LibraryStore()
        let queue = QueueStore()
        let player = PlayerStore(libraryStore: library, queueStore: queue)
        let focus = FocusModeStore()
        let lyrics = LyricsStore()
        let nav = AppNavigationStore()
        let soulseek = SoulseekStore(
            libraryFolderProvider: { library.folderURL },
            onLibraryRescanNeeded: { await library.rescan() }
        )

        _libraryStore = State(initialValue: library)
        _queueStore = State(initialValue: queue)
        _playerStore = State(initialValue: player)
        _focusStore = State(initialValue: focus)
        _lyricsStore = State(initialValue: lyrics)
        _navStore = State(initialValue: nav)
        _soulseekStore = State(initialValue: soulseek)
    }

    private var resolvedPreferredColorScheme: ColorScheme? {
        preferences.editorialAppearance.preferredColorScheme
    }

    var body: some Scene {
        WindowGroup {
            HushWindowContentView(
                libraryStore: libraryStore,
                playerStore: playerStore,
                focusStore: focusStore,
                lyricsStore: lyricsStore,
                navStore: navStore,
                soulseekStore: soulseekStore,
                preferences: preferences
            )
            .preferredColorScheme(resolvedPreferredColorScheme)
            .task {
                appDelegate.onTerminate = {
                    soulseekStore.stopMonitoring()
                    libraryStore.stopWatchingFolder()
                    playerStore.shutdownAudio()
                }
                soulseekStore.startMonitoring()
                await libraryStore.restoreSavedLibrary()
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Choose Music Folder…") {
                    libraryStore.chooseFolder()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("Rescan Library") {
                    Task {
                        await libraryStore.rescan()
                    }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(libraryStore.folderURL == nil)
            }

            CommandMenu("Playback") {
                Button("Play / Pause") {
                    playerStore.togglePlayPause()
                }
                .disabled(playerStore.currentTrack == nil)

                Button("Next Track") {
                    playerStore.nextTrack()
                }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(!playerStore.queueStore.canGoNext)

                Button("Previous Track") {
                    playerStore.previousTrack()
                }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(!playerStore.queueStore.canGoPrevious)
            }

            CommandGroup(replacing: .sidebar) {
                Button("Archive") {
                    navStore.returnToAlbums()
                    navStore.requestScreen(.archive)
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("Album") {
                    navStore.requestScreen(.sleeve)
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("Now Playing") {
                    navStore.requestScreen(.focus)
                }
                .keyboardShortcut("3", modifiers: .command)

                Button("Lyrics") {
                    navStore.requestScreen(.lyrics)
                }
                .keyboardShortcut("4", modifiers: .command)

                Button("Queue") {
                    navStore.requestScreen(.queue)
                }
                .keyboardShortcut("5", modifiers: .command)

                Button("Soulseek") {
                    navStore.openSoulseek()
                    navStore.requestScreen(.soulseek)
                }
                .keyboardShortcut("6", modifiers: .command)

                Divider()

                Button("Toggle Queue") {
                    let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    let curve = navStore.isQueueVisible
                        ? HushMotion.easeExit(duration: HushMotion.queueExit)
                        : HushMotion.easeSettle(duration: HushMotion.queueEnter)
                    withAnimation(HushMotion.animation(curve, reduceMotion: reduceMotion)) {
                        navStore.toggleQueue()
                    }
                }
                .keyboardShortcut("u", modifiers: .command)

                Button("Toggle Sidebar") {
                    let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    withAnimation(
                        HushMotion.animation(
                            HushMotion.easeSettle(duration: HushMotion.pressRelease),
                            reduceMotion: reduceMotion
                        )
                    ) {
                        navStore.toggleSidebar()
                    }
                }
                .keyboardShortcut("s", modifiers: [.command, .option])

                Button("Focus Mode") {
                    navStore.toggleFocusRequestID += 1
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(playerStore.currentTrack == nil && !focusStore.isPresented)

                Button("Lyrics") {
                    navStore.toggleLyricsRequestID += 1
                }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(playerStore.currentTrack == nil)

                Divider()

                Button("Find in Library / Soulseek…") {
                    navStore.requestFind()
                }
                .keyboardShortcut("f", modifiers: .command)
            }

            CommandMenu("Theme") {
                Section("Appearance") {
                    ForEach(EditorialAppearance.allCases) { appearance in
                        Button {
                            preferences.editorialAppearance = appearance
                        } label: {
                            if preferences.editorialAppearance == appearance {
                                Label(appearance.displayName, systemImage: "checkmark")
                            } else {
                                Text(appearance.displayName)
                            }
                        }
                    }

                    Button("Toggle Light / Dark") {
                        switch preferences.editorialAppearance {
                        case .light:
                            preferences.editorialAppearance = .dark
                        case .dark:
                            preferences.editorialAppearance = .light
                        case .system:
                            let isSystemDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                            preferences.editorialAppearance = isSystemDark ? .light : .dark
                        }
                    }
                    .keyboardShortcut("d", modifiers: [.command, .option])
                }

                Divider()

                Section("Language / Язык") {
                    ForEach(AppLanguage.allCases) { language in
                        Button {
                            preferences.appLanguage = language
                        } label: {
                            if preferences.appLanguage == language {
                                Label(language.displayName, systemImage: "checkmark")
                            } else {
                                Text(language.displayName)
                            }
                        }
                    }
                }
            }

            CommandGroup(replacing: .appSettings) {
                OpenSettingsMenuButton()
            }
        }

        Window("Hush Settings", id: "settings") {
            HushSettingsWindowView(
                preferences: preferences,
                libraryStore: libraryStore,
                playerStore: playerStore
            )
            .preferredColorScheme(resolvedPreferredColorScheme)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}

private struct OpenSettingsMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") {
            openWindow(id: "settings")
        }
        .keyboardShortcut(",", modifiers: .command)
    }
}

/// Root window content wrapper reading the live macOS `colorScheme` so `.system`, `.light`, and `.dark`
/// appearances update the window backing and `EditorialVinylShellView` without recreating shell state.
@MainActor
private struct HushWindowContentView: View {
    let libraryStore: LibraryStore
    let playerStore: PlayerStore
    let focusStore: FocusModeStore
    let lyricsStore: LyricsStore
    let navStore: AppNavigationStore
    let soulseekStore: SoulseekStore
    let preferences: HushPreferences

    @Environment(\.colorScheme) private var colorScheme

    private var windowBackingColor: Color {
        EditorialVinylPalette.resolved(
            for: preferences.editorialAppearance,
            systemColorScheme: colorScheme
        ).canvas
    }

    var body: some View {
        EditorialVinylShellView(
            libraryStore: libraryStore,
            playerStore: playerStore,
            focusStore: focusStore,
            lyricsStore: lyricsStore,
            navStore: navStore,
            soulseekStore: soulseekStore,
            preferences: preferences
        )
        .frame(minWidth: 680, maxWidth: .infinity, minHeight: 500, maxHeight: .infinity)
        .environment(\.l10n, HushStrings.forLanguage(preferences.appLanguage))
        .background(windowBackingColor.ignoresSafeArea())
        .ignoresSafeArea(.all, edges: .top)
        .containerBackground(windowBackingColor, for: .window)
    }
}
