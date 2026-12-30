import SwiftUI

/// Context-sensitive center rail content for the matte black left editorial obi-strip.
public enum EditorialObiCenterContent {
    case sleeveTrackIndex(
        tracks: [Track],
        onSelectTrack: (Track) -> Void
    )
    case trackPositionSummary(
        screenSubtitle: String
    )
}

/// Swiss Editorial + Matte Black Vinyl Obi-Strip navigation rail anchored to the left window edge.
/// Conforms to `MOTION.md`:
/// - Top block is an unambiguous read-only playback status indicator (`ИГРАЕТ` / `НА ПАУЗЕ` / `ОЖИДАНИЕ`).
/// - Active navigation marker slides with `matchedGeometryEffect` (`0.16s`, zero bounce).
/// - All `playerStore` reads live in isolated leaf subviews so playback updates never redraw the rail.
@MainActor
public struct EditorialObiStripView: View {
    public let activeScreen: EditorialVinylScreen
    public let centerContent: EditorialObiCenterContent
    public let topClearance: CGFloat
    public let playerStore: PlayerStore
    public let libraryStore: LibraryStore
    public let onSelectScreen: (EditorialVinylScreen) -> Void
    public let onOpenSettings: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @Namespace private var navIndicatorNamespace

    @State private var hoveredScreen: EditorialVinylScreen?
    @State private var isStyleHovered: Bool = false

    public init(
        activeScreen: EditorialVinylScreen,
        centerContent: EditorialObiCenterContent,
        topClearance: CGFloat = 44,
        playerStore: PlayerStore,
        libraryStore: LibraryStore,
        onSelectScreen: @escaping (EditorialVinylScreen) -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.activeScreen = activeScreen
        self.centerContent = centerContent
        self.topClearance = topClearance
        self.playerStore = playerStore
        self.libraryStore = libraryStore
        self.onSelectScreen = onSelectScreen
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if topClearance > 0 {
                Color.clear
                    .frame(height: topClearance)
            }

            EditorialObiStatusIndicator(playerStore: playerStore)
                .padding(.horizontal, EditorialVinylSpacing.gutterMD)
                .padding(.top, EditorialVinylSpacing.gutterMD)
                .padding(.bottom, EditorialVinylSpacing.gutterMD)

            obiHairline

            navigationSection
                .padding(.vertical, EditorialVinylSpacing.gutterMD)
                .padding(.horizontal, EditorialVinylSpacing.gutterSM)

            obiHairline

            centerContentSlot
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.vertical, EditorialVinylSpacing.gutterMD)
                .padding(.horizontal, EditorialVinylSpacing.gutterMD)

            obiHairline

            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                EditorialObiDACButton(playerStore: playerStore)

                settingsButton
            }
            .padding(.horizontal, EditorialVinylSpacing.gutterMD)
            .padding(.vertical, EditorialVinylSpacing.gutterMD)
        }
        .frame(width: EditorialVinylSpacing.obiWidth)
        .frame(maxHeight: .infinity)
        .background(palette.obiBackground)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(palette.obiBorder)
                .frame(width: EditorialVinylSpacing.borderPrimary)
        }
    }

    // MARK: - Readable Navigation Rail

    private var primaryScreens: [EditorialVinylScreen] {
        EditorialVinylScreen.allCases.filter { $0 != .soulseek }
    }

    private var navigationSection: some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterXS) {
            Text(l10n.sidebarSectionIndex)
                .font(EditorialVinylFont.labelSM(size: 10))
                .tracking(1.1)
                .foregroundStyle(palette.obiTextMuted)
                .padding(.horizontal, EditorialVinylSpacing.gutterSM)
                .padding(.bottom, EditorialVinylSpacing.gutterXS)

            ForEach(primaryScreens) { screen in
                obiNavigationRow(for: screen, shortcut: screen.shortcutLabel)
            }

            Rectangle()
                .fill(palette.obiHairline)
                .frame(height: EditorialVinylSpacing.borderSecondary)
                .padding(.horizontal, EditorialVinylSpacing.gutterSM)
                .padding(.vertical, EditorialVinylSpacing.gutterXS + 2)

            Text(l10n.sidebarSectionNetwork)
                .font(EditorialVinylFont.labelSM(size: 10))
                .tracking(1.1)
                .foregroundStyle(palette.obiTextMuted)
                .padding(.horizontal, EditorialVinylSpacing.gutterSM)
                .padding(.bottom, 2)

            obiNavigationRow(for: .soulseek, shortcut: EditorialVinylScreen.soulseek.shortcutLabel)
        }
        .animation(
            EditorialVinylMotion.animation(EditorialVinylMotion.segmentIndicator, reduceMotion: reduceMotion),
            value: activeScreen
        )
    }

    private func obiNavigationRow(for screen: EditorialVinylScreen, shortcut: String?) -> some View {
        let isSelected = screen == activeScreen
        let isHovered = hoveredScreen == screen

        return Button {
            onSelectScreen(screen)
        } label: {
            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                Image(systemName: screen.systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 14, alignment: .center)

                Text(screen.navigationLabel(l10n: l10n))
                    .editorialLabelSM()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 0)

                if let shortcut {
                    Text(shortcut)
                        .font(EditorialVinylFont.labelSM(size: 9))
                        .foregroundStyle(isSelected ? palette.obiTextPrimary.opacity(0.75) : palette.obiTextMuted.opacity(0.75))
                }
            }
            .foregroundStyle(
                (isSelected || isHovered)
                    ? palette.obiTextPrimary
                    : palette.obiTextMuted
            )
            .padding(.leading, EditorialVinylSpacing.gutterSM + 4)
            .padding(.trailing, EditorialVinylSpacing.gutterSM)
            .frame(height: 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? palette.obiSurfaceHighlight
                    : (isHovered ? palette.obiSurfaceHighlight.opacity(0.55) : Color.clear)
            )
            .overlay(alignment: .leading) {
                if isSelected {
                    Rectangle()
                        .fill(palette.vermilion)
                        .frame(width: 3)
                        .matchedGeometryEffect(id: "obi.active.marker", in: navIndicatorNamespace)
                }
            }
            .overlay {
                if isSelected {
                    Rectangle()
                        .strokeBorder(palette.obiTextPrimary.opacity(0.35), lineWidth: EditorialVinylSpacing.borderSecondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle())
        .hushPointerCursor()
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: hovering, reduceMotion: reduceMotion)) {
                hoveredScreen = hovering ? screen : (hoveredScreen == screen ? nil : hoveredScreen)
            }
        }
        .help(screen.displayTitle)
        .accessibilityLabel(screen.navigationLabel(l10n: l10n))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Center Contextual Slot

    @ViewBuilder
    private var centerContentSlot: some View {
        switch centerContent {
        case .sleeveTrackIndex(let tracks, let onSelectTrack):
            EditorialObiSleeveTrackIndex(
                tracks: tracks,
                playerStore: playerStore,
                onSelectTrack: onSelectTrack
            )

        case .trackPositionSummary(let screenSubtitle):
            EditorialObiTrackPositionSummary(
                screenSubtitle: screenSubtitle,
                playerStore: playerStore,
                libraryStore: libraryStore
            )
        }
    }

    // MARK: - Settings Button

    private var settingsButton: some View {
        Button(action: onOpenSettings) {
            HStack(spacing: 6) {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                Text(l10n.navSettings)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .tracking(0.5)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
            }
            .foregroundStyle(
                isStyleHovered
                    ? palette.obiTextPrimary
                    : palette.obiTextMuted
            )
            .padding(.horizontal, 6)
            .frame(height: 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isStyleHovered ? palette.obiSurfaceHighlight : Color.clear)
            .overlay {
                Rectangle()
                    .strokeBorder(
                        isStyleHovered ? palette.obiTextPrimary.opacity(0.6) : palette.obiHairline,
                        lineWidth: EditorialVinylSpacing.borderSecondary
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle())
        .hushPointerCursor()
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: hovering, reduceMotion: reduceMotion)) {
                isStyleHovered = hovering
            }
        }
        .help("\(l10n.navSettings) (⌘,)")
        .accessibilityLabel(l10n.navSettings)
    }

    private var obiHairline: some View {
        Rectangle()
            .fill(palette.obiHairline)
            .frame(height: EditorialVinylSpacing.borderSecondary)
            .padding(.horizontal, EditorialVinylSpacing.gutterMD)
    }
}

// MARK: - Isolated Leaf Subviews

/// Read-only playback status indicator (separated from transport action buttons to eliminate
/// the `■ ПАУЗА` vs `▶ ПУСК` contradiction).
@MainActor
private struct EditorialObiStatusIndicator: View {
    let playerStore: PlayerStore

    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n

    var body: some View {
        let hasCurrentTrack = playerStore.currentTrack != nil
        let isPlaying = hasCurrentTrack && playerStore.isPlaying
        let statusText: String = {
            guard hasCurrentTrack else { return l10n.statusStandby }
            return isPlaying ? l10n.statusPlaying : l10n.statusPaused
        }()

        HStack(spacing: EditorialVinylSpacing.gutterSM) {
            EditorialVermilionMarker(
                isPlaying: isPlaying,
                size: 8
            )

            Text(statusText)
                .editorialLabelSM()
                .foregroundStyle(isPlaying ? palette.obiTextPrimary : palette.obiTextMuted)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, EditorialVinylSpacing.gutterSM)
        .overlay {
            Rectangle()
                .strokeBorder(palette.obiHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(statusText)
    }
}

@MainActor
private struct EditorialObiTrackPositionSummary: View {
    let screenSubtitle: String
    let playerStore: PlayerStore
    let libraryStore: LibraryStore

    @Environment(\.editorialPalette) private var palette

    private var trackPositionLabel: String {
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

    var body: some View {
        let label = trackPositionLabel

        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
            Text(screenSubtitle.uppercased())
                .font(EditorialVinylFont.labelSM(size: 10))
                .tracking(1.1)
                .foregroundStyle(palette.obiTextMuted)
                .lineLimit(1)

            Text(label)
                .editorialLabelMD()
                .foregroundStyle(palette.obiTextPrimary)
                .monospacedDigit()
                .editorialNumericTransition(value: label)
                .padding(.horizontal, EditorialVinylSpacing.gutterSM)
                .frame(height: 28)
                .background(palette.obiSurfaceHighlight)
                .overlay {
                    Rectangle()
                        .strokeBorder(palette.obiTextPrimary.opacity(0.45), lineWidth: EditorialVinylSpacing.borderSecondary)
                }
                .accessibilityLabel("\(screenSubtitle): \(label)")
        }
    }
}

@MainActor
private struct EditorialObiSleeveTrackIndex: View {
    let tracks: [Track]
    let playerStore: PlayerStore
    let onSelectTrack: (Track) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var hoveredTrackID: String?

    var body: some View {
        let activeTrackID = playerStore.currentTrack?.id

        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
            Text(l10n.sidebarTrackIndex)
                .font(EditorialVinylFont.labelSM(size: 10))
                .tracking(1.1)
                .foregroundStyle(palette.obiTextMuted)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: EditorialVinylSpacing.gutterXS),
                        GridItem(.flexible(), spacing: EditorialVinylSpacing.gutterXS),
                        GridItem(.flexible(), spacing: EditorialVinylSpacing.gutterXS)
                    ],
                    spacing: EditorialVinylSpacing.gutterXS
                ) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                        let isSelected = track.id == activeTrackID
                        let isHovered = hoveredTrackID == track.id
                        let label = EditorialVinylFormatting.zeroPaddedIndex(index + 1)

                        Button {
                            onSelectTrack(track)
                        } label: {
                            Text(label)
                                .editorialLabelSM()
                                .foregroundStyle(
                                    (isSelected || isHovered)
                                        ? palette.obiTextPrimary
                                        : palette.obiTextMuted
                                )
                                .monospacedDigit()
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                                .background(
                                    isSelected
                                        ? palette.obiSurfaceHighlight
                                        : (isHovered ? palette.obiSurfaceHighlight.opacity(0.55) : Color.clear)
                                )
                                .overlay(alignment: .leading) {
                                    if isSelected {
                                        Rectangle()
                                            .fill(palette.vermilion)
                                            .frame(width: 2)
                                    }
                                }
                                .overlay {
                                    Rectangle()
                                        .strokeBorder(
                                            isSelected
                                                ? palette.obiTextPrimary.opacity(0.6)
                                                : palette.obiHairline,
                                            lineWidth: EditorialVinylSpacing.borderSecondary
                                        )
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(EditorialTactileButtonStyle())
                        .hushPointerCursor()
                        .onHover { hovering in
                            withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: hovering, reduceMotion: reduceMotion)) {
                                hoveredTrackID = hovering ? track.id : (hoveredTrackID == track.id ? nil : hoveredTrackID)
                            }
                        }
                        .help("\(label). \(track.title)")
                        .accessibilityLabel("\(label). \(track.title)")
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}

@MainActor
private struct EditorialObiDACButton: View {
    let playerStore: PlayerStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var isDACHovered: Bool = false
    @State private var isAudioPathPopoverPresented: Bool = false

    var body: some View {
        let dacRateLabel = EditorialVinylFormatting.obiDACLabel(
            diagnostics: playerStore.audioDiagnostics,
            track: playerStore.currentTrack
        )
        let signalSpecLabel = EditorialVinylFormatting.signalSpec(
            diagnostics: playerStore.audioDiagnostics,
            track: playerStore.currentTrack
        )
        let compactRateLabel: String = {
            let trimmed = dacRateLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.uppercased().hasPrefix("DAC ") {
                return String(trimmed.dropFirst(4))
            }
            return trimmed
        }()
        let compactSpecLabel: String = {
            let upper = signalSpecLabel.uppercased()
            if let slashIndex = upper.firstIndex(of: "/") {
                let rightPart = upper[upper.index(after: slashIndex)...].trimmingCharacters(in: .whitespaces)
                if rightPart == "PCM" {
                    return "PCM"
                }
            }
            return upper.replacingOccurrences(of: " KHZ / ", with: " / ")
        }()

        Button {
            isAudioPathPopoverPresented.toggle()
        } label: {
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterXS) {
                HStack(spacing: 5) {
                    Image(systemName: "hifispeaker")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.obiTextMuted)
                    Text(compactRateLabel.uppercased())
                        .font(EditorialVinylFont.labelSM(size: 11))
                        .tracking(0.3)
                        .foregroundStyle(palette.obiTextPrimary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Text(compactSpecLabel)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .tracking(0.2)
                    .foregroundStyle(palette.obiTextMuted)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.vertical, EditorialVinylSpacing.gutterSM)
            .padding(.horizontal, EditorialVinylSpacing.gutterSM)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isDACHovered || isAudioPathPopoverPresented ? palette.obiSurfaceHighlight.opacity(0.65) : Color.clear)
            .overlay {
                Rectangle()
                    .strokeBorder(
                        isAudioPathPopoverPresented ? palette.obiTextPrimary.opacity(0.6) : palette.obiHairline,
                        lineWidth: EditorialVinylSpacing.borderSecondary
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle())
        .hushPointerCursor()
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: hovering, reduceMotion: reduceMotion)) {
                isDACHovered = hovering
            }
        }
        .popover(isPresented: $isAudioPathPopoverPresented, arrowEdge: .trailing) {
            EditorialAudioPathPopoverView(playerStore: playerStore)
                .environment(\.editorialPalette, palette)
                .environment(\.l10n, l10n)
        }
        .help("Audio Path & DAC Diagnostics")
        .accessibilityLabel("Audio Path: \(dacRateLabel), \(signalSpecLabel)")
    }
}
