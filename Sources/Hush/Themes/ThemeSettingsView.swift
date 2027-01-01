import AppKit
import SwiftUI

/// Tabs hosted inside the native macOS Settings (`⌘,`) window.
public enum HushSettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general
    case audio
    case equalizer

    public var id: String { rawValue }
}

/// Full native macOS Settings window (`⌘,`) with Editorial Vinyl tabs:
/// `General` (Appearance, Language, Library), `Audio` (Queue, Pure/Exclusive Mode, live path),
/// and `Equalizer` (Simple 10-band & Full Parametric EQ + Moondrop Dawn Pro 2 hardware PEQ).
@MainActor
public struct HushSettingsWindowView: View {
    public let preferences: HushPreferences
    public let libraryStore: LibraryStore
    public let playerStore: PlayerStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    public init(
        preferences: HushPreferences = .shared,
        libraryStore: LibraryStore,
        playerStore: PlayerStore
    ) {
        self.preferences = preferences
        self.libraryStore = libraryStore
        self.playerStore = playerStore
    }

    private var selectedTab: HushSettingsTab {
        HushSettingsTab(rawValue: preferences.selectedSettingsTabRaw) ?? .general
    }

    private var palette: EditorialVinylPalette {
        EditorialVinylPalette.resolved(
            for: preferences.editorialAppearance,
            systemColorScheme: colorScheme
        )
    }

    public var body: some View {
        let l10n = HushStrings.forLanguage(preferences.appLanguage)

        VStack(alignment: .leading, spacing: 0) {
            EditorialTopBarView(isFullScreen: false)

            settingsTabBar(l10n: l10n)

            Rectangle()
                .fill(palette.borderPrimary)
                .frame(height: EditorialVinylSpacing.borderSecondary)

            Group {
                switch selectedTab {
                case .general:
                    generalTabContent(l10n: l10n)
                case .audio:
                    audioTabContent(l10n: l10n)
                case .equalizer:
                    EditorialEqualizerView(
                        equalizerStore: playerStore.equalizerStore,
                        playerStore: playerStore
                    )
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: selectedTab == .equalizer ? 980 : 540, alignment: .topLeading)
        .background(palette.canvas.ignoresSafeArea())
        .ignoresSafeArea(.all, edges: .top)
        .containerBackground(palette.canvas, for: .window)
        .background {
            WindowChromeConfigurator(
                backgroundColor: palette.canvas,
                colorSchemeOverride: preferences.editorialAppearance.preferredColorScheme,
                hideStandardWindowButtons: true
            ) { _ in }
            .frame(width: 0, height: 0)
        }
        .environment(\.editorialPalette, palette)
        .environment(\.l10n, l10n)
    }

    private func settingsTabBar(l10n: HushStrings) -> some View {
        HStack(spacing: 0) {
            tabButton(tab: .general, title: l10n.settingsTabGeneral)
            tabButton(tab: .audio, title: l10n.settingsTabAudio)
            tabButton(tab: .equalizer, title: l10n.settingsTabEqualizer)
            Spacer()
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(palette.surfaceDim)
    }

    private func tabButton(tab: HushSettingsTab, title: String) -> some View {
        let isSelected = selectedTab == tab
        return Button {
            preferences.selectedSettingsTabRaw = tab.rawValue
        } label: {
            HStack(spacing: 6) {
                if isSelected {
                    Rectangle()
                        .fill(palette.vermilion)
                        .frame(width: 5, height: 5)
                }
                Text(title)
                    .font(EditorialVinylFont.labelSM(size: 11))
                    .tracking(1.0)
                    .foregroundStyle(isSelected ? palette.textPrimary : palette.textMuted)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(isSelected ? palette.canvas : Color.clear)
            .overlay(alignment: .bottom) {
                if isSelected {
                    Rectangle()
                        .fill(palette.vermilion)
                        .frame(height: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hushPointerCursor()
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - General Tab

    private func generalTabContent(l10n: HushStrings) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text(l10n.settingsAppearanceTitle.uppercased())
                    .font(EditorialVinylFont.labelSM(size: 11))
                    .tracking(1.0)
                    .foregroundStyle(palette.textPrimary)

                EditorialAppearancePickerSection(
                    title: l10n.settingsEditorialAppearance,
                    selectedAppearance: preferences.editorialAppearance,
                    onSelect: { appearance in
                        withAnimation(
                            EditorialVinylMotion.animation(
                                EditorialVinylMotion.stateChange,
                                reduceMotion: reduceMotion
                            )
                        ) {
                            preferences.editorialAppearance = appearance
                        }
                    }
                )

                LanguagePickerSection(
                    title: l10n.settingsLanguage,
                    selectedLanguage: preferences.appLanguage,
                    onSelect: { language in
                        preferences.appLanguage = language
                    }
                )
                .padding(.top, 4)
            }

            Rectangle()
                .fill(palette.borderHairline)
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 8) {
                Text(l10n.settingsMusicLibrary.uppercased())
                    .font(EditorialVinylFont.labelSM(size: 11))
                    .tracking(1.0)
                    .foregroundStyle(palette.textPrimary)

                HStack(spacing: 10) {
                    Text(libraryStore.displayFolderPath.isEmpty ? "No music folder selected" : libraryStore.displayFolderPath)
                        .font(EditorialVinylFont.labelSM(size: 11))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 8)

                    Button("Choose…") {
                        libraryStore.chooseFolder()
                    }

                    Button("Rescan") {
                        Task {
                            await libraryStore.rescan()
                        }
                    }
                    .disabled(libraryStore.folderURL == nil)
                }
            }
        }
    }

    // MARK: - Audio Tab

    private func audioTabContent(l10n: HushStrings) -> some View {
        let diag = playerStore.audioDiagnostics

        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("PLAYBACK & AUDIO PATH")
                    .font(EditorialVinylFont.labelSM(size: 11))
                    .tracking(1.0)
                    .foregroundStyle(palette.textPrimary)

                Picker(
                    "When queue ends",
                    selection: Binding(
                        get: { playerStore.queueStore.endBehavior },
                        set: { playerStore.setEndBehavior($0) }
                    )
                ) {
                    ForEach(QueueEndBehavior.allCases) { behavior in
                        Text(behavior.label).tag(behavior)
                    }
                }
                .pickerStyle(.segmented)

                Toggle(
                    "Pure Mode (sample-rate matching & unity gain)",
                    isOn: Binding(
                        get: { playerStore.isPureModeEnabled },
                        set: { playerStore.setPureMode($0) }
                    )
                )

                Toggle(
                    "Exclusive Mode (CoreAudio Hog Mode)",
                    isOn: Binding(
                        get: { playerStore.isExclusiveModeEnabled },
                        set: { playerStore.setExclusiveMode($0) }
                    )
                )
                .disabled(!playerStore.isPureModeEnabled)
            }

            Rectangle()
                .fill(palette.borderHairline)
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(l10n.audioPathTitle)
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .tracking(1.0)
                        .foregroundStyle(palette.textMuted)
                    Spacer()
                    Text(diag.status.badgeLabel.uppercased())
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .foregroundStyle(palette.vermilion)
                }

                Text(diag.headline.uppercased())
                    .font(EditorialVinylFont.labelSM(size: 11))
                    .foregroundStyle(palette.textPrimary)

                Text(diag.detailLine)
                    .font(EditorialVinylFont.bodyMD(size: 12))
                    .foregroundStyle(palette.textSecondary)
            }
            .padding(12)
            .background(palette.surfaceElevated)
            .overlay {
                Rectangle()
                    .strokeBorder(palette.borderHairline, lineWidth: 1)
            }
        }
    }
}

// MARK: - Editorial Appearance Picker (Light / Dark / System)

@MainActor
private struct EditorialAppearancePickerSection: View {
    var title: String = "EDITORIAL APPEARANCE"
    let selectedAppearance: EditorialAppearance
    let onSelect: (EditorialAppearance) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)

                Spacer()

                Text("⌘⌥D")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                ForEach(EditorialAppearance.allCases) { appearance in
                    EditorialAppearanceOptionButton(
                        appearance: appearance,
                        isSelected: selectedAppearance == appearance,
                        action: { onSelect(appearance) }
                    )
                }
            }
        }
    }
}

@MainActor
private struct EditorialAppearanceOptionButton: View {
    let appearance: EditorialAppearance
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                appearanceSwatch

                Text(appearance.displayName)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .background(
                Rectangle()
                    .fill(isSelected ? Color.primary.opacity(0.08) : (isHovered ? Color.primary.opacity(0.04) : Color.clear))
            )
            .overlay {
                Rectangle()
                    .strokeBorder(
                        isSelected ? Color.primary.opacity(0.32) : Color.primary.opacity(0.12),
                        lineWidth: 1
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hushPointerCursor()
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: hovering, reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .accessibilityLabel(appearance.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var appearanceSwatch: some View {
        switch appearance {
        case .light:
            editorialMiniSwatch(palette: .light)

        case .dark:
            editorialMiniSwatch(palette: .dark)

        case .system:
            HStack(spacing: 0) {
                editorialSplitHalf(palette: .light)
                editorialSplitHalf(palette: .dark)
            }
            .frame(width: 48, height: 28)
            .overlay {
                Rectangle()
                    .strokeBorder(Color.primary.opacity(0.28), lineWidth: 1)
            }
        }
    }

    private func editorialMiniSwatch(palette: EditorialVinylPalette) -> some View {
        HStack(spacing: 0) {
            ZStack(alignment: .top) {
                palette.obiBackground
                Rectangle()
                    .fill(palette.vermilion)
                    .frame(width: 4, height: 4)
                    .padding(.top, 4)
            }
            .frame(width: 11)
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(palette.obiBorder)
                    .frame(width: 1)
            }

            ZStack(alignment: .bottomLeading) {
                palette.canvas
                VStack(alignment: .leading, spacing: 2.5) {
                    Rectangle()
                        .fill(palette.textPrimary)
                        .frame(width: 20, height: 4)
                    Rectangle()
                        .fill(palette.textMuted)
                        .frame(width: 14, height: 2)
                }
                .padding(5)
            }
        }
        .frame(width: 48, height: 28)
        .overlay {
            Rectangle()
                .strokeBorder(Color.primary.opacity(0.28), lineWidth: 1)
        }
    }

    private func editorialSplitHalf(palette: EditorialVinylPalette) -> some View {
        ZStack(alignment: .bottomLeading) {
            palette.canvas
            VStack(alignment: .leading, spacing: 2.5) {
                Rectangle()
                    .fill(palette.vermilion)
                    .frame(width: 4, height: 4)
                Rectangle()
                    .fill(palette.textPrimary)
                    .frame(width: 12, height: 3)
            }
            .padding(4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Language Picker (System / English / Русский)

@MainActor
private struct LanguagePickerSection: View {
    let title: String
    let selectedLanguage: AppLanguage
    let onSelect: (AppLanguage) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                ForEach(AppLanguage.allCases) { language in
                    let isSelected = selectedLanguage == language
                    Button {
                        onSelect(language)
                    } label: {
                        Text(language.displayName)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 6)
                            .background(
                                Rectangle()
                                    .fill(isSelected ? Color.primary.opacity(0.08) : Color.clear)
                            )
                            .overlay {
                                Rectangle()
                                    .strokeBorder(
                                        isSelected ? Color.primary.opacity(0.32) : Color.primary.opacity(0.12),
                                        lineWidth: 1
                                    )
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hushPointerCursor()
                    .accessibilityLabel(language.displayName)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }
}


