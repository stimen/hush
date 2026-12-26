import SwiftUI

/// Context-sensitive center rail content for the matte black left editorial obi-strip.
public enum EditorialObiCenterContent {
    case sleeveTrackIndex(
        tracks: [Track],
        activeTrackID: String?,
        onSelectTrack: (Track) -> Void
    )
    case trackPositionSummary(
        trackPositionLabel: String,
        screenSubtitle: String
    )
}

/// Swiss Editorial + Matte Black Vinyl Obi-Strip navigation rail anchored to the left window edge.
/// Strictly clean horizontal English navigation labels (`ARCHIVE`, `ALBUM`, `NOW PLAYING`, `LYRICS`, `QUEUE`),
/// uniform-weight SF Symbols, zero kanji clutter, and a single authoritative `STYLE` control.
@MainActor
public struct EditorialObiStripView: View {
    public let isPlaying: Bool
    public let hasCurrentTrack: Bool
    public let activeScreen: EditorialVinylScreen
    public let dacRateLabel: String
    public let signalSpecLabel: String
    public let centerContent: EditorialObiCenterContent
    public let topClearance: CGFloat
    public let playerStore: PlayerStore
    public let onTogglePlayPause: () -> Void
    public let onSelectScreen: (EditorialVinylScreen) -> Void
    public let onOpenSettings: () -> Void

    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @State private var hoveredScreen: EditorialVinylScreen?
    @State private var hoveredTrackID: String?
    @State private var isDACHovered: Bool = false
    @State private var isAudioPathPopoverPresented: Bool = false
    @State private var isStyleHovered: Bool = false
    @State private var isStatusHovered: Bool = false

    public init(
        isPlaying: Bool,
        hasCurrentTrack: Bool,
        activeScreen: EditorialVinylScreen,
        dacRateLabel: String,
        signalSpecLabel: String = "PCM · STANDBY",
        centerContent: EditorialObiCenterContent,
        topClearance: CGFloat = 44,
        playerStore: PlayerStore,
        onTogglePlayPause: @escaping () -> Void,
        onSelectScreen: @escaping (EditorialVinylScreen) -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.isPlaying = isPlaying
        self.hasCurrentTrack = hasCurrentTrack
        self.activeScreen = activeScreen
        self.dacRateLabel = dacRateLabel
        self.signalSpecLabel = signalSpecLabel
        self.centerContent = centerContent
        self.topClearance = topClearance
        self.playerStore = playerStore
        self.onTogglePlayPause = onTogglePlayPause
        self.onSelectScreen = onSelectScreen
        self.onOpenSettings = onOpenSettings
    }

    private var statusText: String {
        guard hasCurrentTrack else { return l10n.statusStandby }
        return isPlaying ? l10n.statusPlaying : l10n.statusPaused
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if topClearance > 0 {
                Color.clear
                    .frame(height: topClearance)
            }

            topPlaybackStatusSection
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

            bottomDACAndStyleSection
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

    // MARK: - Top Playback Status

    private var topPlaybackStatusSection: some View {
        Button(action: onTogglePlayPause) {
            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                EditorialVermilionMarker(
                    isPlaying: hasCurrentTrack && isPlaying,
                    size: 10
                )

                Text(statusText)
                    .editorialLabelSM()
                    .foregroundStyle(palette.obiTextPrimary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, EditorialVinylSpacing.gutterSM)
            .background(isStatusHovered ? palette.obiSurfaceHighlight.opacity(0.6) : Color.clear)
            .overlay {
                Rectangle()
                    .strokeBorder(palette.obiHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.97))
        .hushPointerCursor()
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.stateChange) {
                isStatusHovered = hovering
            }
        }
        .accessibilityLabel(hasCurrentTrack ? (isPlaying ? "Pause playback" : "Resume playback") : "Playback standby")
        .help(
            hasCurrentTrack
                ? (isPlaying ? (l10n.language == .ru ? "Пауза (Пробел)" : "Pause (Space)") : (l10n.language == .ru ? "Воспроизвести (Пробел)" : "Play (Space)"))
                : (l10n.language == .ru ? "Воспроизвести" : "Play")
        )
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
        .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.97))
        .hushPointerCursor()
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.stateChange) {
                hoveredScreen = hovering ? screen : (hoveredScreen == screen ? nil : hoveredScreen)
            }
        }
        .help(screen.displayTitle)
        .accessibilityLabel(screen.displayTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Center Contextual Slot

    @ViewBuilder
    private var centerContentSlot: some View {
        switch centerContent {
        case .sleeveTrackIndex(let tracks, let activeTrackID, let onSelectTrack):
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
                            .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.96))
                            .hushPointerCursor()
                            .onHover { hovering in
                                withAnimation(EditorialVinylMotion.stateChange) {
                                    hoveredTrackID = hovering ? track.id : (hoveredTrackID == track.id ? nil : hoveredTrackID)
                                }
                            }
                            .help("\(label). \(track.title)")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

        case .trackPositionSummary(let trackPositionLabel, let screenSubtitle):
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                Text(screenSubtitle.uppercased())
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .tracking(1.1)
                    .foregroundStyle(palette.obiTextMuted)
                    .lineLimit(1)

                Text(trackPositionLabel)
                    .editorialLabelMD()
                    .foregroundStyle(palette.obiTextPrimary)
                    .monospacedDigit()
                    .padding(.horizontal, EditorialVinylSpacing.gutterSM)
                    .frame(height: 28)
                    .background(palette.obiSurfaceHighlight)
                    .overlay {
                        Rectangle()
                            .strokeBorder(palette.obiTextPrimary.opacity(0.45), lineWidth: EditorialVinylSpacing.borderSecondary)
                    }
            }
        }
    }

    // MARK: - Bottom DAC Readout & Single Style Control

    private var compactRateLabel: String {
        let trimmed = dacRateLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.uppercased().hasPrefix("DAC ") {
            return String(trimmed.dropFirst(4))
        }
        return trimmed
    }

    private var compactSpecLabel: String {
        let upper = signalSpecLabel.uppercased()
        // Avoid duplicating sample rate when bit depth is absent (e.g. "48 KHZ / PCM" -> "PCM").
        if let slashIndex = upper.firstIndex(of: "/") {
            let rightPart = upper[upper.index(after: slashIndex)...].trimmingCharacters(in: .whitespaces)
            if rightPart == "PCM" {
                return "PCM"
            }
        }
        return upper
            .replacingOccurrences(of: " KHZ / ", with: " / ")
    }

    private var bottomDACAndStyleSection: some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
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
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }

                    Text(compactSpecLabel)
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .tracking(0.2)
                        .foregroundStyle(palette.obiTextMuted)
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
            .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.97))
            .hushPointerCursor()
            .onHover { hovering in
                withAnimation(EditorialVinylMotion.stateChange) {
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
            .buttonStyle(EditorialTactileButtonStyle(pressedScale: 0.97))
            .hushPointerCursor()
            .onHover { hovering in
                withAnimation(EditorialVinylMotion.stateChange) {
                    isStyleHovered = hovering
                }
            }
            .help("\(l10n.navSettings) (⌘,)")
            .accessibilityLabel(l10n.navSettings)
        }
    }

    private var obiHairline: some View {
        Rectangle()
            .fill(palette.obiHairline)
            .frame(height: EditorialVinylSpacing.borderSecondary)
            .padding(.horizontal, EditorialVinylSpacing.gutterMD)
    }
}
