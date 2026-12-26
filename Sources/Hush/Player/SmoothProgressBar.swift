import QuartzCore
import SwiftUI

/// Visual presentation mode for `SmoothProgressBar`.
public enum ProgressBarStyle: Equatable, Sendable {
    case miniPlayer
    case focusMode(isIdle: Bool)
}

/// Isolated 60fps progress & scrubbing bar driven by `PlaybackAnchor` + `TimelineView`.
/// Keeps high-frequency frame interpolation strictly inside this leaf view so parent containers never redraw at 60Hz.
@MainActor
public struct SmoothProgressBar: View {
    public let style: ProgressBarStyle
    public let anchor: PlaybackAnchor?
    public let duration: TimeInterval
    public let isPlaying: Bool
    public let isScrubbing: Bool
    public let scrubPreviewTime: TimeInterval
    public let isEnabled: Bool
    public let onBeginScrubbing: (TimeInterval) -> Void
    public let onUpdateScrubbing: (TimeInterval) -> Void
    public let onEndScrubbing: (TimeInterval) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false
    @State private var isDraggingLocal: Bool = false

    public init(playerStore: PlayerStore, style: ProgressBarStyle) {
        self.style = style
        self.anchor = playerStore.playbackAnchor
        self.duration = playerStore.duration
        self.isPlaying = playerStore.isPlaying
        self.isScrubbing = playerStore.isScrubbing
        self.scrubPreviewTime = playerStore.scrubPreviewTime
        self.isEnabled = playerStore.currentTrack != nil && playerStore.duration > 0
        self.onBeginScrubbing = { playerStore.beginScrubbing(to: $0) }
        self.onUpdateScrubbing = { playerStore.updateScrubbing(to: $0) }
        self.onEndScrubbing = { playerStore.endScrubbing(at: $0) }
    }

    public init(
        style: ProgressBarStyle,
        anchor: PlaybackAnchor?,
        duration: TimeInterval,
        isPlaying: Bool,
        isScrubbing: Bool,
        scrubPreviewTime: TimeInterval,
        isEnabled: Bool = true,
        onBeginScrubbing: @escaping (TimeInterval) -> Void,
        onUpdateScrubbing: @escaping (TimeInterval) -> Void,
        onEndScrubbing: @escaping (TimeInterval) -> Void
    ) {
        self.style = style
        self.anchor = anchor
        self.duration = duration
        self.isPlaying = isPlaying
        self.isScrubbing = isScrubbing
        self.scrubPreviewTime = scrubPreviewTime
        self.isEnabled = isEnabled
        self.onBeginScrubbing = onBeginScrubbing
        self.onUpdateScrubbing = onUpdateScrubbing
        self.onEndScrubbing = onEndScrubbing
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isPlaying || isScrubbing || duration <= 0)) { _ in
            let currentTime = resolvedTime()
            let fraction = resolvedFraction(for: currentTime)

            switch style {
            case .miniPlayer:
                miniPlayerLayout(currentTime: currentTime, fraction: fraction)
            case .focusMode(let isIdle):
                focusModeLayout(currentTime: currentTime, fraction: fraction, isIdle: isIdle)
            }
        }
    }

    // MARK: - Layouts

    private func miniPlayerLayout(currentTime: TimeInterval, fraction: CGFloat) -> some View {
        HStack(spacing: 10) {
            Text(TimeFormatting.formatTime(currentTime))
                .hushMonoTech()
                .foregroundStyle(HushColors.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 38, alignment: .trailing)
                .allowsHitTesting(false)

            progressTrack(
                fraction: fraction,
                currentTime: currentTime,
                restingHeight: 3,
                activeHeight: 4,
                thumbDiameter: 10,
                hitHeight: 20,
                isIdle: false,
                showFloatingPreview: false
            )

            Text(TimeFormatting.formatTime(duration))
                .hushMonoTech()
                .foregroundStyle(HushColors.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 38, alignment: .leading)
                .allowsHitTesting(false)
        }
    }

    private func focusModeLayout(currentTime: TimeInterval, fraction: CGFloat, isIdle: Bool) -> some View {
        let idleFadeAnimation = HushMotion.animation(
            isIdle ? .easeOut(duration: HushMotion.idleFadeOut) : .easeOut(duration: HushMotion.idleFadeIn),
            reduceMotion: reduceMotion
        )

        return VStack(spacing: 6) {
            progressTrack(
                fraction: fraction,
                currentTime: currentTime,
                restingHeight: 4,
                activeHeight: 6,
                thumbDiameter: 12,
                hitHeight: 24,
                isIdle: isIdle,
                showFloatingPreview: true
            )

            HStack {
                Text(TimeFormatting.formatTime(currentTime))
                    .hushMonoTech()
                    .foregroundStyle(HushColors.textTertiary)

                Spacer()

                Text(TimeFormatting.formatRemaining(current: currentTime, total: duration))
                    .hushMonoTech()
                    .foregroundStyle(HushColors.textTertiary)
            }
            .opacity(isIdle ? 0 : 1)
            .animation(idleFadeAnimation, value: isIdle)
        }
        .frame(maxWidth: 440)
    }

    // MARK: - Interactive Track

    private func progressTrack(
        fraction: CGFloat,
        currentTime: TimeInterval,
        restingHeight: CGFloat,
        activeHeight: CGFloat,
        thumbDiameter: CGFloat,
        hitHeight: CGFloat,
        isIdle: Bool,
        showFloatingPreview: Bool
    ) -> some View {
        let isActive = isEnabled && !isIdle && (isHovered || isScrubbing || isDraggingLocal)
        let trackHeight: CGFloat = isIdle ? 2 : (isActive ? activeHeight : restingHeight)
        let trackOpacity: Double = isIdle ? 0.35 : 1.0
        let fillColor: Color = isActive ? HushColors.accentPrimary : HushColors.textPrimary.opacity(0.88)

        let hoverAnimation = HushMotion.animation(
            .easeOut(duration: HushMotion.progressHover),
            reduceMotion: reduceMotion
        )
        let idleAnimation = HushMotion.animation(
            isIdle ? .easeOut(duration: HushMotion.idleFadeOut) : .easeOut(duration: HushMotion.idleFadeIn),
            reduceMotion: reduceMotion
        )

        return GeometryReader { geometry in
            let trackWidth = max(geometry.size.width, 1)
            let clampedThumbX = min(max(fraction * trackWidth, thumbDiameter * 0.5), max(thumbDiameter * 0.5, trackWidth - thumbDiameter * 0.5))
            let previewHorizontalMargin: CGFloat = 28
            let clampedPreviewX = min(max(fraction * trackWidth, previewHorizontalMargin), max(previewHorizontalMargin, trackWidth - previewHorizontalMargin))

            ZStack(alignment: .leading) {
                Color.clear
                    .frame(height: hitHeight)

                Capsule(style: .continuous)
                    .fill(HushColors.borderStrong)
                    .frame(height: trackHeight)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(fillColor)
                            .scaleEffect(x: fraction, y: 1, anchor: .leading)
                    }
                    .clipShape(Capsule(style: .continuous))
                    .opacity(trackOpacity)

                if isActive {
                    Circle()
                        .fill(HushColors.textPrimary)
                        .frame(width: thumbDiameter, height: thumbDiameter)
                        .shadow(color: .black.opacity(0.45), radius: 2, x: 0, y: 1)
                        .position(x: clampedThumbX, y: hitHeight * 0.5)
                }

                if showFloatingPreview && isEnabled && (isScrubbing || isDraggingLocal) && !isIdle {
                    Text(TimeFormatting.formatTime(currentTime))
                        .hushMonoTech()
                        .foregroundStyle(HushColors.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background {
                            Capsule(style: .continuous)
                                .fill(HushColors.bgSurface.opacity(0.94))
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                                }
                        }
                        .shadow(color: .black.opacity(0.4), radius: 6, x: 0, y: 2)
                        .position(x: clampedPreviewX, y: -14)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering in
                withAnimation(hoverAnimation) {
                    isHovered = hovering
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isEnabled, duration > 0 else { return }
                        let target = targetTime(forLocationX: value.location.x, trackWidth: trackWidth)
                        if !isDraggingLocal {
                            isDraggingLocal = true
                            onBeginScrubbing(target)
                        } else {
                            onUpdateScrubbing(target)
                        }
                    }
                    .onEnded { value in
                        guard isEnabled, duration > 0 else {
                            isDraggingLocal = false
                            return
                        }
                        let target = targetTime(forLocationX: value.location.x, trackWidth: trackWidth)
                        isDraggingLocal = false
                        onEndScrubbing(target)
                    }
            )
            .animation(hoverAnimation, value: isActive)
            .animation(idleAnimation, value: isIdle)
        }
        .frame(height: hitHeight)
    }

    // MARK: - Math Helpers

    private func resolvedTime() -> TimeInterval {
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

    private func resolvedFraction(for time: TimeInterval) -> CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(min(max(time / duration, 0), 1))
    }

    private func targetTime(forLocationX locationX: CGFloat, trackWidth: CGFloat) -> TimeInterval {
        guard duration > 0, trackWidth > 0 else { return 0 }
        let ratio = min(max(locationX / trackWidth, 0), 1)
        return TimeInterval(ratio) * duration
    }
}
