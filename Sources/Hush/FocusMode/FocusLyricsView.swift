import SwiftUI

/// Quiet Room v2 Focus Mode Lyrics canvas (SPEC Section 3.5 & Section 4).
/// Occupies the right 58% (`maxWidth: 520px`) of Focus Mode with 48px top/bottom fade masks,
/// calm SF Pro / New York typography (21px / 34px), smooth synced scrolling without karaoke bounce,
/// click-to-seek on synced lines, and integrated LRCLIB + on-device Whisper neural transcription controls.
@MainActor
public struct FocusLyricsView: View {
    public let lyricsStore: LyricsStore
    public let playerStore: PlayerStore
    public let focusStore: FocusModeStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var userScrollPauseUntil: Date = .distantPast
    @State private var hoveredLineID: Int?
    @State private var isModelCached: Bool = false

    private static let inactiveLineColor = Color(red: 0x6A / 255.0, green: 0x70 / 255.0, blue: 0x77 / 255.0)

    public init(
        lyricsStore: LyricsStore,
        playerStore: PlayerStore,
        focusStore: FocusModeStore
    ) {
        self.lyricsStore = lyricsStore
        self.playerStore = playerStore
        self.focusStore = focusStore
    }

    public var body: some View {
        let idleFadeAnimation = HushMotion.animation(
            focusStore.isIdle
                ? HushMotion.easeAmbient(duration: HushMotion.idleFadeOut)
                : .easeOut(duration: HushMotion.idleFadeIn),
            reduceMotion: reduceMotion
        )

        VStack(alignment: .leading, spacing: 0) {
            contentArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            lyricsFooterBar
                .opacity(focusStore.isIdle ? 0 : 1)
                .allowsHitTesting(!focusStore.isIdle)
                .animation(idleFadeAnimation, value: focusStore.isIdle)
                .padding(.top, 12)
        }
        .frame(maxWidth: 520, maxHeight: .infinity, alignment: .leading)
        .task(id: lyricsStore.whisperVariant) {
            isModelCached = await lyricsStore.isWhisperModelDownloaded(lyricsStore.whisperVariant)
        }
    }

    // MARK: - Main Content Switch

    @ViewBuilder
    private var contentArea: some View {
        switch lyricsStore.state {
        case .idle:
            quietCenteredMessage(
                title: "No track selected.",
                subtitle: nil,
                showWhisperButton: false
            )

        case .searchingLocal:
            progressCanvas(
                status: "Reading local lyrics…",
                detail: nil,
                progress: nil,
                partialLines: [],
                canCancel: false
            )

        case .searchingOnline:
            progressCanvas(
                status: "Checking LRCLIB…",
                detail: "Looking up synchronized lyrics by metadata",
                progress: nil,
                partialLines: [],
                canCancel: true
            )

        case .downloadingModel(let progress, let variant):
            let percent = Int((progress * 100).rounded())
            progressCanvas(
                status: "Downloading Whisper \(variant.displayName) · \(percent)%",
                detail: "Saved locally in Application Support (\(variant.approximateSizeLabel), once)",
                progress: progress,
                partialLines: [],
                canCancel: true
            )

        case .preparingModel(let variant):
            progressCanvas(
                status: "Preparing Neural Engine…",
                detail: "Loading Whisper \(variant.displayName) on Apple Silicon",
                progress: nil,
                partialLines: [],
                canCancel: true
            )

        case .transcribing(let progress, let partialLines, let variant):
            let percent = Int((progress * 100).rounded())
            progressCanvas(
                status: "Transcribing locally · \(percent)%",
                detail: "Whisper \(variant.displayName) · on-device, never uploaded",
                progress: progress,
                partialLines: partialLines,
                canCancel: true
            )

        case .loaded(let document):
            lyricsScrollCanvas(document: document)

        case .empty(let isInstrumental):
            quietCenteredMessage(
                title: isInstrumental ? "Instrumental track." : "No lyrics in this file.",
                subtitle: isInstrumental
                    ? "No vocals detected in metadata or audio."
                    : (isModelCached
                        ? "Not found locally or in LRCLIB. Transcribe on-device with Whisper."
                        : "Not found locally or in LRCLIB. Whisper downloads once (\(lyricsStore.whisperVariant.approximateSizeLabel)) and runs offline."),
                showWhisperButton: playerStore.currentTrack != nil,
                whisperButtonTitle: isInstrumental ? "Transcribe anyway" : "Transcribe with Whisper"
            )

        case .failed(let message):
            quietCenteredMessage(
                title: "Couldn't transcribe lyrics.",
                subtitle: message,
                showWhisperButton: playerStore.currentTrack != nil,
                whisperButtonTitle: "Retry with Whisper"
            )
        }
    }

    // MARK: - Synced / Unsynced Lyrics Canvas (48px Soft Fade Masks)

    @ViewBuilder
    private func lyricsScrollCanvas(document: LyricsDocument) -> some View {
        if document.isSynced {
            TimelineView(.animation(minimumInterval: 0.12, paused: !playerStore.isPlaying)) { _ in
                let playbackTime = playerStore.isScrubbing
                    ? playerStore.scrubPreviewTime
                    : playerStore.currentTime()
                let activeIndex = document.activeLineIndex(at: playbackTime)
                syncedLyricsList(document: document, activeIndex: activeIndex)
            }
        } else {
            unsyncedLyricsList(document: document)
        }
    }

    private func syncedLyricsList(document: LyricsDocument, activeIndex: Int?) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(document.lines) { line in
                        let isActive = line.id == activeIndex
                        let isHovered = hoveredLineID == line.id

                        Button {
                            if let startTime = line.startTime {
                                focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                                userScrollPauseUntil = .distantPast
                                playerStore.seek(to: startTime)
                            }
                        } label: {
                            Text(line.text)
                                .font(HushFont.lyricsBody(style: lyricsStore.fontStyle))
                                .tracking(-0.21)
                                .lineSpacing(10)
                                .foregroundStyle(
                                    isActive
                                        ? HushColors.textPrimary
                                        : (isHovered
                                            ? HushColors.textSecondary
                                            : Self.inactiveLineColor)
                                )
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .hushPointerCursor(line.startTime != nil)
                        .onHover { hovering in
                            if hovering {
                                hoveredLineID = line.id
                            } else if hoveredLineID == line.id {
                                hoveredLineID = nil
                            }
                        }
                        .animation(
                            reduceMotion ? nil : .easeOut(duration: 0.22),
                            value: isActive
                        )
                        .id(line.id)
                    }
                }
                .padding(.top, 96)
                .padding(.bottom, 160)
                .padding(.trailing, 12)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 4).onChanged { _ in
                    userScrollPauseUntil = Date().addingTimeInterval(4.0)
                }
            )
            .onChange(of: activeIndex) { _, newIndex in
                guard let newIndex, Date() >= userScrollPauseUntil else { return }
                if reduceMotion {
                    proxy.scrollTo(newIndex, anchor: .center)
                } else {
                    withAnimation(HushMotion.easeSettle(duration: 0.42)) {
                        proxy.scrollTo(newIndex, anchor: .center)
                    }
                }
            }
            .onAppear {
                if let activeIndex {
                    proxy.scrollTo(activeIndex, anchor: .center)
                }
            }
        }
        .mask {
            verticalEdgeFadeMask
        }
    }

    private func unsyncedLyricsList(document: LyricsDocument) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(document.lines) { line in
                    if line.text.isEmpty {
                        Spacer()
                            .frame(height: 14)
                    } else {
                        Text(line.text)
                            .font(HushFont.lyricsBody(style: lyricsStore.fontStyle))
                            .tracking(-0.21)
                            .lineSpacing(10)
                            .foregroundStyle(HushColors.textPrimary.opacity(0.90))
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.top, 72)
            .padding(.bottom, 120)
            .padding(.trailing, 12)
        }
        .mask {
            verticalEdgeFadeMask
        }
    }

    /// 48px soft top and bottom gradient mask (SPEC Section 3.5).
    private var verticalEdgeFadeMask: some View {
        GeometryReader { geo in
            let height = max(1, geo.size.height)
            let edgeFraction = min(0.18, 48.0 / height)

            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black, location: edgeFraction),
                    .init(color: .black, location: 1.0 - edgeFraction),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    // MARK: - Quiet Empty & Progress States

    private func quietCenteredMessage(
        title: String,
        subtitle: String?,
        showWhisperButton: Bool,
        whisperButtonTitle: String = "Transcribe with Whisper"
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer()

            Text(title)
                .font(HushFont.lyricsBody(style: lyricsStore.fontStyle))
                .tracking(-0.21)
                .foregroundStyle(HushColors.textSecondary)

            if let subtitle {
                Text(subtitle)
                    .hushUIBody()
                    .foregroundStyle(HushColors.textTertiary)
                    .lineSpacing(3)
                    .frame(maxWidth: 380, alignment: .leading)
            }

            if showWhisperButton {
                HStack(spacing: 10) {
                    Button {
                        focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                        lyricsStore.transcribeWithWhisper(for: playerStore.currentTrack)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "waveform")
                                .font(.system(size: 12, weight: .semibold))
                            Text(whisperButtonTitle)
                        }
                    }
                    .buttonStyle(HushPrimaryButtonStyle(height: 34, horizontalPadding: 14))
                    .hushPointerCursor()

                    Button {
                        focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                        lyricsStore.refreshFromLRCLIB(for: playerStore.currentTrack)
                    } label: {
                        Text("Retry LRCLIB")
                    }
                    .buttonStyle(HushSecondaryButtonStyle(height: 34, horizontalPadding: 12))
                    .hushPointerCursor()
                }
                .padding(.top, 8)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func progressCanvas(
        status: String,
        detail: String?,
        progress: Double?,
        partialLines: [LyricsLine],
        canCancel: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()

            Text(status)
                .hushMonoTech()
                .foregroundStyle(HushColors.textPrimary)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 260, height: 3)

                if let progress {
                    Capsule()
                        .fill(HushColors.accentPrimary)
                        .frame(width: max(8, 260 * min(1, max(0, progress))), height: 3)
                        .animation(.easeOut(duration: 0.2), value: progress)
                } else {
                    Capsule()
                        .fill(HushColors.accentPrimary.opacity(0.65))
                        .frame(width: 92, height: 3)
                }
            }

            if let detail {
                Text(detail)
                    .hushUIBody()
                    .foregroundStyle(HushColors.textTertiary)
            }

            if let preview = partialLines.last?.text, !preview.isEmpty {
                Text(preview)
                    .font(HushFont.lyricsBody(style: lyricsStore.fontStyle))
                    .tracking(-0.21)
                    .lineSpacing(8)
                    .foregroundStyle(HushColors.textSecondary.opacity(0.85))
                    .lineLimit(3)
                    .padding(.top, 10)
                    .transition(.opacity)
            }

            if canCancel {
                Button("Cancel") {
                    focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                    lyricsStore.cancelActiveOperation()
                }
                .buttonStyle(HushGhostButtonStyle(height: 28, horizontalPadding: 10, foregroundColor: HushColors.textSecondary))
                .padding(.top, 4)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    // MARK: - Quiet Footer Bar (Honest Source + Neural & Font Menu)

    private var lyricsFooterBar: some View {
        HStack(spacing: 10) {
            if let doc = lyricsStore.state.document {
                HStack(spacing: 6) {
                    Text(doc.source.displayLabel)
                    if doc.isSynced {
                        Text("·")
                        Text("Synced")
                    }
                    if let lang = doc.language, !lang.isEmpty {
                        Text("·")
                        Text(lang.uppercased())
                    }
                }
                .hushMonoTech()
                .foregroundStyle(HushColors.textTertiary)
            }

            Spacer(minLength: 8)

            Menu {
                Button {
                    focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                    lyricsStore.transcribeWithWhisper(for: playerStore.currentTrack)
                } label: {
                    Label("Transcribe with Whisper (Local)", systemImage: "waveform")
                }
                .disabled(playerStore.currentTrack == nil || lyricsStore.state.isWorking)

                Button {
                    focusStore.registerUserActivity(isPlaying: playerStore.isPlaying)
                    lyricsStore.refreshFromLRCLIB(for: playerStore.currentTrack)
                } label: {
                    Label("Fetch from LRCLIB", systemImage: "arrow.clockwise")
                }
                .disabled(playerStore.currentTrack == nil || lyricsStore.state.isWorking)

                Divider()

                Menu("Whisper Model") {
                    ForEach(WhisperModelVariant.allCases) { variant in
                        Button {
                            lyricsStore.whisperVariant = variant
                        } label: {
                            if lyricsStore.whisperVariant == variant {
                                Label(variant.menuTitle, systemImage: "checkmark")
                            } else {
                                Text(variant.menuTitle)
                            }
                        }
                    }
                }

                Menu("Font") {
                    ForEach(LyricsFontStyle.allCases) { style in
                        Button {
                            lyricsStore.fontStyle = style
                        } label: {
                            if lyricsStore.fontStyle == style {
                                Label(style.label, systemImage: "checkmark")
                            } else {
                                Text(style.label)
                            }
                        }
                    }
                }

                if lyricsStore.state.document?.source.isCachedLocallyByHush == true {
                    Divider()
                    Button(role: .destructive) {
                        lyricsStore.clearCachedLyrics(for: playerStore.currentTrack)
                    } label: {
                        Label("Clear Cached Lyrics", systemImage: "trash")
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(HushColors.textSecondary)
                .frame(width: 30, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: HushLayout.badgeCornerRadius, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: HushLayout.badgeCornerRadius, style: .continuous)
                        .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Lyrics source, Whisper model & font")
            .accessibilityLabel("Lyrics options")
        }
        .frame(height: 28)
    }
}
