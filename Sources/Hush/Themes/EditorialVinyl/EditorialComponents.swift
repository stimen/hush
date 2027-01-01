import AppKit
import QuartzCore
import SwiftUI

/// Razor-sharp 0px numeric archival badge (e.g. `HSH-004`, `24/96`, `INSERT · SHEET 01`).
@MainActor
public struct EditorialNumericBadge: View {
    public let text: String
    public let inverted: Bool

    @Environment(\.editorialPalette) private var palette

    public init(_ text: String, inverted: Bool = true) {
        self.text = text
        self.inverted = inverted
    }

    public var body: some View {
        Text(text.uppercased())
            .editorialLabelSM()
            .foregroundStyle(inverted ? palette.controlOnFill : palette.textPrimary)
            .padding(.horizontal, EditorialVinylSpacing.gutterSM)
            .padding(.vertical, EditorialVinylSpacing.gutterXS)
            .background(inverted ? palette.controlFill : palette.canvas)
            .overlay {
                if !inverted {
                    Rectangle()
                        .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
                }
            }
    }
}

/// Static technical format metadata tag (`FLAC`, `24/96`, `16/44.1`).
/// Strictly neutral metadata — never inverted to signify active playback state.
@MainActor
public struct EditorialFormatBadge: View {
    public let text: String

    @Environment(\.editorialPalette) private var palette

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(text.uppercased())
            .editorialLabelSM()
            .foregroundStyle(palette.textMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(palette.canvas.opacity(0.65))
            .overlay {
                Rectangle()
                    .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
            }
    }
}

/// Primary editorial action button with razor-sharp 0px geometry and tactile press feedback.
@MainActor
public struct EditorialPrimaryButton: View {
    public let title: String
    public let systemImage: String?
    public let isDisabled: Bool
    public let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @State private var isHovered: Bool = false

    public init(
        _ title: String,
        systemImage: String? = nil,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isDisabled = isDisabled
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .medium))
                        .editorialSymbolReplace(reduceMotion: reduceMotion)
                }
                Text(title.uppercased())
                    .editorialLabelLG()
                    .lineLimit(1)
            }
            .foregroundStyle(palette.controlOnFill)
            .padding(.horizontal, EditorialVinylSpacing.gutterLG)
            .padding(.vertical, EditorialVinylSpacing.gutterSM + 2)
            .background(
                (isHovered && !isDisabled)
                    ? palette.controlFillHover
                    : palette.controlFill
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle())
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.42 : 1.0)
        .hushPointerCursor(!isDisabled)
        .onHover { hovering in
            withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: hovering, reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

/// Flat 1pt-bordered editorial outline/toggle button with optional vermilion active square indicator.
@MainActor
public struct EditorialOutlineButton: View {
    public let title: String
    public let systemImage: String?
    public let isActive: Bool
    public let showVermilionIndicator: Bool
    public let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @State private var isHovered: Bool = false

    public init(
        _ title: String,
        systemImage: String? = nil,
        isActive: Bool = false,
        showVermilionIndicator: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isActive = isActive
        self.showVermilionIndicator = showVermilionIndicator
        self.action = action
    }

    private var backgroundColor: Color {
        if isActive {
            return isHovered ? palette.controlFillHover : palette.controlFill
        }
        return isHovered ? palette.surfaceDim : palette.canvas
    }

    private var foregroundColor: Color {
        isActive ? palette.controlOnFill : palette.textPrimary
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                if showVermilionIndicator {
                    if isActive {
                        Rectangle()
                            .fill(palette.vermilion)
                            .frame(width: 8, height: 8)
                    } else {
                        Rectangle()
                            .strokeBorder(palette.borderPrimary, lineWidth: 1)
                            .frame(width: 8, height: 8)
                    }
                }
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .medium))
                        .editorialSymbolReplace(reduceMotion: reduceMotion)
                }
                Text(title.uppercased())
                    .editorialLabelSM()
                    .lineLimit(1)
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, EditorialVinylSpacing.gutterMD)
            .padding(.vertical, EditorialVinylSpacing.gutterSM)
            .background(backgroundColor)
            .overlay {
                Rectangle()
                    .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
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
    }
}

/// Async-decoding archival album cover frame with razor-sharp 0px corners, matte black backing,
/// quiet vinyl disc placeholder when artwork is missing, and zero drop shadows.
/// Supports strict `1:1` `.fit` mode (zero cropping) for Focus/Now Playing as well as square sleeve cards.
@MainActor
public struct EditorialArtworkFrame: View {
    public let artworkKey: String?
    public let artworkCache: ArtworkCache
    public let pixelSize: Int
    public let fillSpace: Bool
    public let imageContentMode: ContentMode

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @Environment(\.editorialArchiveIsScrolling) private var isArchiveScrolling
    @State private var loadedImage: NSImage?
    @State private var loadedTaskID: String?
    @State private var wasFromMemory: Bool = true
    @State private var isImageVisible: Bool = false

    public init(
        artworkKey: String?,
        artworkCache: ArtworkCache,
        pixelSize: Int = 512,
        fillSpace: Bool = false,
        imageContentMode: ContentMode = .fill
    ) {
        self.artworkKey = artworkKey
        self.artworkCache = artworkCache
        self.pixelSize = pixelSize
        self.fillSpace = fillSpace
        self.imageContentMode = imageContentMode
    }

    public var body: some View {
        let revision = artworkKey.map { artworkCache.revision(forKey: $0) } ?? 0
        let taskID = "\(artworkKey ?? "__none__")_\(pixelSize)_\(revision)"
        let isLoadedForCurrentKey = loadedTaskID == taskID
        let syncMemoryImage: NSImage? = {
            guard !isLoadedForCurrentKey, let artworkKey, !artworkKey.isEmpty else { return nil }
            return artworkCache.cachedImage(forKey: artworkKey, pixelSize: pixelSize)
        }()
        let resolvedImage = isLoadedForCurrentKey ? loadedImage : syncMemoryImage
        let shouldAnimate = isLoadedForCurrentKey
            && !wasFromMemory
            && !reduceMotion
            && !isArchiveScrolling

        container
            .background(palette.artworkPlaceholder)
            .overlay {
                if resolvedImage == nil {
                    placeholderLayer
                }
            }
            .overlay {
                if let resolvedImage {
                    Image(nsImage: resolvedImage)
                        .resizable()
                        .aspectRatio(contentMode: imageContentMode)
                        .opacity(shouldAnimate ? (isImageVisible ? 1.0 : 0.0) : 1.0)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: taskID) {
                guard let artworkKey, !artworkKey.isEmpty else {
                    loadedTaskID = taskID
                    loadedImage = nil
                    wasFromMemory = true
                    isImageVisible = false
                    return
                }

                if let cached = artworkCache.cachedImage(forKey: artworkKey, pixelSize: pixelSize) {
                    if loadedTaskID != taskID || loadedImage !== cached {
                        wasFromMemory = true
                        loadedTaskID = taskID
                        loadedImage = cached
                        isImageVisible = true
                    }
                    return
                }

                let result = await artworkCache.loadImage(forKey: artworkKey, pixelSize: pixelSize)
                guard !Task.isCancelled else { return }

                wasFromMemory = result.wasFromMemory
                loadedTaskID = taskID
                loadedImage = result.image

                if result.image != nil {
                    if result.wasFromMemory || reduceMotion || isArchiveScrolling {
                        isImageVisible = true
                    } else {
                        isImageVisible = false
                        withAnimation(EditorialVinylMotion.emilEaseOut(duration: 0.16)) {
                            isImageVisible = true
                        }
                    }
                } else {
                    isImageVisible = false
                }
            }
            .onChange(of: isArchiveScrolling) { _, scrolling in
                if scrolling, resolvedImage != nil {
                    isImageVisible = true
                }
            }
    }

    @ViewBuilder
    private var container: some View {
        if fillSpace {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
        }
    }

    private var placeholderLayer: some View {
        GeometryReader { proxy in
            let minSide = min(proxy.size.width, proxy.size.height)
            let discSize = max(16, min(minSide * 0.56, 180))
            let iconSize = max(12, min(minSide * 0.18, 32))

            ZStack {
                palette.artworkPlaceholder

                if minSide >= 64 {
                    Circle()
                        .strokeBorder(palette.artworkPlaceholderStroke, lineWidth: 1)
                        .frame(width: discSize, height: discSize)

                    Circle()
                        .strokeBorder(palette.artworkPlaceholderStroke.opacity(0.65), lineWidth: 1)
                        .frame(width: discSize * 0.68, height: discSize * 0.68)

                    Rectangle()
                        .strokeBorder(palette.obiTextMuted.opacity(0.35), lineWidth: 1)
                        .frame(width: discSize * 0.24, height: discSize * 0.24)
                }

                Image(systemName: "opticaldisc")
                    .font(.system(size: iconSize, weight: .light))
                    .foregroundStyle(palette.obiTextMuted.opacity(0.32))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(false)
    }
}

/// Precision Hi-Fi thin interactive scrubber (`2pt` resting, smoothly thickens to `4pt` on hover/drag
/// with a persistent `2pt` vermilion playhead needle and floating hover timecode, `20pt` invisible hitbox).
/// Supports direct leaf `playerStore` observation so 60Hz ticks and scrubbing never invalidate parent views.
@MainActor
public struct EditorialThinScrubberView: View {
    private let playerStore: PlayerStore?
    private let staticAnchor: PlaybackAnchor?
    private let staticDuration: TimeInterval
    private let staticIsPlaying: Bool
    private let staticIsScrubbing: Bool
    private let staticScrubPreviewTime: TimeInterval
    private let staticIsEnabled: Bool
    public let alignment: Alignment
    public let onBeginScrubbing: (TimeInterval) -> Void
    public let onUpdateScrubbing: (TimeInterval) -> Void
    public let onEndScrubbing: (TimeInterval) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette
    @State private var isHovered: Bool = false
    @State private var hoverLocationX: CGFloat? = nil
    @State private var isDraggingLocal: Bool = false

    /// Leaf-isolated initializer observing `playerStore` directly inside this view's `body`.
    public init(
        playerStore: PlayerStore,
        alignment: Alignment = .center
    ) {
        self.playerStore = playerStore
        self.staticAnchor = nil
        self.staticDuration = 0
        self.staticIsPlaying = false
        self.staticIsScrubbing = false
        self.staticScrubPreviewTime = 0
        self.staticIsEnabled = true
        self.alignment = alignment
        self.onBeginScrubbing = { playerStore.beginScrubbing(to: $0) }
        self.onUpdateScrubbing = { playerStore.updateScrubbing(to: $0) }
        self.onEndScrubbing = { playerStore.endScrubbing(at: $0) }
    }

    public init(
        anchor: PlaybackAnchor?,
        duration: TimeInterval,
        isPlaying: Bool,
        isScrubbing: Bool,
        scrubPreviewTime: TimeInterval,
        isEnabled: Bool = true,
        alignment: Alignment = .center,
        onBeginScrubbing: @escaping (TimeInterval) -> Void,
        onUpdateScrubbing: @escaping (TimeInterval) -> Void,
        onEndScrubbing: @escaping (TimeInterval) -> Void
    ) {
        self.playerStore = nil
        self.staticAnchor = anchor
        self.staticDuration = duration
        self.staticIsPlaying = isPlaying
        self.staticIsScrubbing = isScrubbing
        self.staticScrubPreviewTime = scrubPreviewTime
        self.staticIsEnabled = isEnabled
        self.alignment = alignment
        self.onBeginScrubbing = onBeginScrubbing
        self.onUpdateScrubbing = onUpdateScrubbing
        self.onEndScrubbing = onEndScrubbing
    }

    private var anchor: PlaybackAnchor? {
        playerStore?.playbackAnchor ?? staticAnchor
    }

    private var duration: TimeInterval {
        if let playerStore {
            if playerStore.duration > 0 { return playerStore.duration }
            return playerStore.currentTrack?.duration ?? 0
        }
        return staticDuration
    }

    private var isPlaying: Bool {
        playerStore?.isPlaying ?? staticIsPlaying
    }

    private var isScrubbing: Bool {
        playerStore?.isScrubbing ?? staticIsScrubbing
    }

    private var scrubPreviewTime: TimeInterval {
        playerStore?.scrubPreviewTime ?? staticScrubPreviewTime
    }

    private var isEnabled: Bool {
        if let playerStore {
            return playerStore.currentTrack != nil && duration > 0
        }
        return staticIsEnabled
    }

    public var body: some View {
        let activeAnchor = anchor
        let activeDuration = duration
        let activePlaying = isPlaying
        let activeScrubbing = isScrubbing
        let activeScrubPreview = scrubPreviewTime
        let enabled = isEnabled

        TimelineView(
            .animation(
                minimumInterval: 1.0 / 60.0,
                paused: !activePlaying || activeScrubbing || isDraggingLocal || activeDuration <= 0
            )
        ) { _ in
            let currentTime = resolvedTime(
                anchor: activeAnchor,
                duration: activeDuration,
                isPlaying: activePlaying,
                isScrubbing: activeScrubbing,
                scrubPreviewTime: activeScrubPreview
            )
            let fraction = resolvedFraction(for: currentTime, duration: activeDuration)
            let isActive = enabled && (isHovered || activeScrubbing || isDraggingLocal)
            let barHeight: CGFloat = isActive ? 4 : 2

            GeometryReader { geometry in
                let trackWidth = max(geometry.size.width, 1)
                let fillWidth = max(0, min(trackWidth, fraction * trackWidth))
                let hoverX = hoverLocationX.map { min(max($0, 0), trackWidth) }
                let previewTime: TimeInterval? = {
                    guard enabled, activeDuration > 0 else { return nil }
                    if isDraggingLocal || activeScrubbing {
                        return currentTime
                    }
                    if let hoverX {
                        return targetTime(forLocationX: hoverX, trackWidth: trackWidth, duration: activeDuration)
                    }
                    return nil
                }()
                let cursorX: CGFloat? = {
                    if isDraggingLocal || activeScrubbing {
                        return fillWidth
                    }
                    return hoverX
                }()

                ZStack(alignment: alignment) {
                    Color.clear
                        .frame(height: 18)

                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(isActive ? palette.borderPrimary.opacity(0.35) : palette.borderHairline)
                            .frame(height: barHeight)

                        Rectangle()
                            .fill(palette.scrubberFill)
                            .frame(width: fillWidth, height: barHeight)

                        // Persistent crisp vertical vermilion playhead marker so the seek bar stays readable at rest
                        if enabled {
                            Rectangle()
                                .fill(palette.vermilion)
                                .frame(width: (isDraggingLocal || activeScrubbing) ? 3 : 2, height: isActive ? 12 : 8)
                                .offset(x: min(max(fillWidth - 1, 0), max(0, trackWidth - 2)))
                        }

                        if let cursorX, isHovered && !isDraggingLocal && enabled {
                            Rectangle()
                                .fill(palette.scrubberFill.opacity(0.65))
                                .frame(width: 1, height: 10)
                                .offset(x: min(max(cursorX, 0), max(0, trackWidth - 1)))
                        }
                    }
                    .frame(height: 12, alignment: alignment)
                    .animation(
                        EditorialVinylMotion.hoverAnimation(isHovered: isActive, reduceMotion: reduceMotion),
                        value: isActive
                    )

                    if let previewTime, let cursorX, isActive {
                        let clampedLabelX = min(max(cursorX, 28), max(28, trackWidth - 28))
                        Text(EditorialVinylFormatting.formatEditorialDuration(previewTime))
                            .editorialLabelSM()
                            .monospacedDigit()
                            .editorialNumericTransition(
                                value: EditorialVinylFormatting.formatEditorialDuration(previewTime),
                                isActive: !(isDraggingLocal || activeScrubbing)
                            )
                            .foregroundStyle(palette.controlOnFill)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(palette.controlFill)
                            .position(x: clampedLabelX, y: -14)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .hushPointerCursor(enabled)
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        if !isHovered {
                            withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: true, reduceMotion: reduceMotion)) {
                                isHovered = true
                            }
                        }
                        hoverLocationX = location.x
                    case .ended:
                        withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: false, reduceMotion: reduceMotion)) {
                            isHovered = false
                        }
                        hoverLocationX = nil
                    }
                }
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard enabled, activeDuration > 0 else { return }
                            let target = targetTime(forLocationX: value.location.x, trackWidth: trackWidth, duration: activeDuration)
                            hoverLocationX = value.location.x
                            if !isDraggingLocal {
                                isDraggingLocal = true
                                onBeginScrubbing(target)
                            } else {
                                onUpdateScrubbing(target)
                            }
                        }
                        .onEnded { value in
                            guard enabled, activeDuration > 0 else {
                                isDraggingLocal = false
                                return
                            }
                            let target = targetTime(forLocationX: value.location.x, trackWidth: trackWidth, duration: activeDuration)
                            isDraggingLocal = false
                            onEndScrubbing(target)
                        }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Track position")
                .accessibilityValue(
                    "\(EditorialVinylFormatting.formatEditorialDuration(currentTime)) of \(EditorialVinylFormatting.formatEditorialDuration(activeDuration))"
                )
                .accessibilityAdjustableAction { direction in
                    guard enabled, activeDuration > 0 else { return }
                    let delta: TimeInterval = direction == .increment ? 5 : -5
                    onEndScrubbing(min(max(currentTime + delta, 0), activeDuration))
                }
            }
            .frame(height: 18)
        }
    }

    private func resolvedTime(
        anchor: PlaybackAnchor?,
        duration: TimeInterval,
        isPlaying: Bool,
        isScrubbing: Bool,
        scrubPreviewTime: TimeInterval
    ) -> TimeInterval {
        guard duration > 0 else { return 0 }
        if isScrubbing || isDraggingLocal {
            return min(max(scrubPreviewTime, 0), duration)
        }
        guard let anchor else { return 0 }
        if anchor.isPlaying && isPlaying {
            let elapsed = max(0, CACurrentMediaTime() - anchor.hostTime)
            return min(max(anchor.trackTime + elapsed, 0), duration)
        }
        return min(max(anchor.trackTime, 0), duration)
    }

    private func resolvedFraction(for time: TimeInterval, duration: TimeInterval) -> CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(min(max(time / duration, 0), 1))
    }

    private func targetTime(forLocationX locationX: CGFloat, trackWidth: CGFloat, duration: TimeInterval) -> TimeInterval {
        guard duration > 0, trackWidth > 0 else { return 0 }
        let ratio = min(max(locationX / trackWidth, 0), 1)
        return TimeInterval(ratio) * duration
    }
}

/// Custom SwiftUI `Layout` that swaps proposed/measured width and height so 90°-rotated vertical
/// typography occupies its exact rotated bounding box without clipping.
private struct VerticalRotatedLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let swappedProposal = ProposedViewSize(width: proposal.height, height: proposal.width)
        let measured = subview.sizeThatFits(swappedProposal)
        return CGSize(width: measured.height, height: measured.width)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let swappedProposal = ProposedViewSize(width: bounds.height, height: bounds.width)
        subview.place(
            at: CGPoint(x: bounds.midX, y: bounds.midY),
            anchor: .center,
            proposal: swappedProposal
        )
    }
}

/// Vertically rotated editorial text (`90°` clockwise) retained for optional decorative uses.
@MainActor
public struct EditorialVerticalText: View {
    public let text: String
    public let style: EditorialVinylTextStyle
    public let color: Color?

    @Environment(\.editorialPalette) private var palette

    public init(
        _ text: String,
        style: EditorialVinylTextStyle = .labelSM,
        color: Color? = nil
    ) {
        self.text = text
        self.style = style
        self.color = color
    }

    public var body: some View {
        VerticalRotatedLayout {
            Text(text)
                .editorialTextStyle(style)
                .foregroundStyle(color ?? palette.obiTextPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .rotationEffect(.degrees(90))
        }
    }
}

/// Quiet archival empty-state sheet for unindexed libraries, empty search results, or missing lyrics/queue.
@MainActor
public struct EditorialEmptyStateView: View {
    public let catalogTag: String
    public let title: String
    public let message: String
    public let primaryActionTitle: String?
    public let primaryAction: (() -> Void)?
    public let secondaryActionTitle: String?
    public let secondaryAction: (() -> Void)?

    @Environment(\.editorialPalette) private var palette

    public init(
        catalogTag: String,
        title: String,
        message: String,
        primaryActionTitle: String? = nil,
        primaryAction: (() -> Void)? = nil,
        secondaryActionTitle: String? = nil,
        secondaryAction: (() -> Void)? = nil
    ) {
        self.catalogTag = catalogTag
        self.title = title
        self.message = message
        self.primaryActionTitle = primaryActionTitle
        self.primaryAction = primaryAction
        self.secondaryActionTitle = secondaryActionTitle
        self.secondaryAction = secondaryAction
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterMD) {
            EditorialNumericBadge(catalogTag, inverted: true)

            Text(title.uppercased())
                .editorialHeadlineLG()
                .foregroundStyle(palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text(message)
                .editorialBodyMD()
                .foregroundStyle(palette.textSecondary)
                .frame(maxWidth: 440, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            if primaryActionTitle != nil || secondaryActionTitle != nil {
                Rectangle()
                    .fill(palette.borderHairline)
                    .frame(height: EditorialVinylSpacing.borderSecondary)
                    .padding(.vertical, EditorialVinylSpacing.gutterXS)

                HStack(spacing: EditorialVinylSpacing.gutterSM) {
                    if let primaryActionTitle, let primaryAction {
                        EditorialPrimaryButton(primaryActionTitle, action: primaryAction)
                    }
                    if let secondaryActionTitle, let secondaryAction {
                        EditorialOutlineButton(secondaryActionTitle, action: secondaryAction)
                    }
                }
            }
        }
        .padding(EditorialVinylSpacing.gutterXL)
        .frame(maxWidth: 520, alignment: .leading)
        .background(palette.canvas)
        .overlay {
            Rectangle()
                .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
        }
    }
}
