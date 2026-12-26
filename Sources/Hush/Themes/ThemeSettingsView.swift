import AppKit
import SwiftUI

/// Full native macOS Settings window (`⌘,`) hosting Editorial Vinyl Appearance (`Light / Dark / System`),
/// Language selection, Library folder controls, and Playback / Pure Audio preferences.
@MainActor
public struct HushSettingsWindowView: View {
    public let preferences: HushPreferences
    public let libraryStore: LibraryStore
    public let playerStore: PlayerStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        preferences: HushPreferences = .shared,
        libraryStore: LibraryStore,
        playerStore: PlayerStore
    ) {
        self.preferences = preferences
        self.libraryStore = libraryStore
        self.playerStore = playerStore
    }

    public var body: some View {
        let l10n = HushStrings.forLanguage(preferences.appLanguage)

        VStack(alignment: .leading, spacing: 20) {
            // 1. Appearance & Language
            VStack(alignment: .leading, spacing: 10) {
                Text(l10n.settingsAppearanceTitle)
                    .font(.system(size: 13, weight: .semibold))

                EditorialAppearancePickerSection(
                    title: l10n.settingsEditorialAppearance,
                    selectedAppearance: preferences.editorialAppearance,
                    onSelect: { appearance in
                        let anim: Animation = reduceMotion
                            ? .easeOut(duration: 0.12)
                            : EditorialVinylMotion.stateChange
                        withAnimation(anim) {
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

            Divider()

            // 2. Music Library
            VStack(alignment: .leading, spacing: 8) {
                Text(l10n.settingsMusicLibrary)
                    .font(.system(size: 13, weight: .semibold))

                HStack(spacing: 10) {
                    Text(libraryStore.displayFolderPath.isEmpty ? "No music folder selected" : libraryStore.displayFolderPath)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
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

            Divider()

            // 3. Playback & Pure Audio
            VStack(alignment: .leading, spacing: 10) {
                Text("Playback & Audio Path")
                    .font(.system(size: 13, weight: .semibold))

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
        }
        .padding(20)
        .frame(width: 460, alignment: .leading)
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
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? Color.primary.opacity(0.08) : (isHovered ? Color.primary.opacity(0.04) : Color.clear))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.primary.opacity(0.32) : Color.primary.opacity(0.12),
                        lineWidth: 1
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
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
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected ? Color.primary.opacity(0.08) : Color.clear)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? Color.primary.opacity(0.32) : Color.primary.opacity(0.12),
                                        lineWidth: 1
                                    )
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}


