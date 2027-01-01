import Foundation
import SwiftUI

/// Mechanical Hi-Fi motion language for the Hush Editorial Vinyl Sleeve theme.
/// Conforms strictly to `MOTION.md`:
/// - Physics reference: Braun / Teenage Engineering toggle (instant response, zero bounce, interruptible).
/// - Base curve: `.snappy(duration: 0.16, extraBounce: 0)` or `cubic-bezier(0.22, 1, 0.36, 1)` at `0.15s`.
/// - Hover / active micro-reactions: `0–60 ms` enter (`0.05s`), `100–120 ms` exit (`0.11s`).
/// - Hard cut (`nil` / `0 ms`) for sidebar navigation, filtering, sorting, live resize, and genre chips.
/// - `accessibilityReduceMotion` returns `nil` (instant state switch).
public enum EditorialVinylMotion {
    public static let hoverEnterDuration: TimeInterval = HushMotion.hoverEnter
    public static let hoverExitDuration: TimeInterval = HushMotion.hoverExit
    public static let numericDuration: TimeInterval = HushMotion.numeric
    public static let settleDuration: TimeInterval = HushMotion.settle
    public static let snappyDuration: TimeInterval = HushMotion.snappyDuration

    public static let stateChangeDuration: TimeInterval = settleDuration
    public static let surfaceEnterDuration: TimeInterval = snappyDuration
    public static let surfaceExitDuration: TimeInterval = hoverExitDuration
    public static let pressDuration: TimeInterval = hoverExitDuration
    public static let artworkHeroNamespaceID = "editorial.hero.artwork"

    /// Base crisp mechanical curve (`cubic-bezier(0.22, 1, 0.36, 1)`, `150ms`, zero bounce).
    public static let stateChange: Animation = HushMotion.baseSettle

    /// Base snappy mechanical spring (`160ms`, `extraBounce: 0`) for active markers & fixed segments.
    public static let segmentIndicator: Animation = HushMotion.baseSnappy

    /// Numeric counter rolling curve (`140ms`, zero bounce).
    public static let numericTransition: Animation = .timingCurve(0.22, 1.0, 0.36, 1.0, duration: numericDuration)

    /// Surface enter curve (`160ms`, zero bounce).
    public static let surfaceEnter: Animation = HushMotion.baseSnappy

    /// Clean exit curve (`110ms`).
    public static let surfaceExit: Animation = .timingCurve(0.22, 1.0, 0.36, 1.0, duration: hoverExitDuration)

    /// Precision mechanical ease-out (`cubic-bezier(0.22, 1, 0.36, 1)`).
    public static func emilEaseOut(duration: TimeInterval = settleDuration) -> Animation {
        .timingCurve(0.22, 1.0, 0.36, 1.0, duration: min(duration, 0.24))
    }

    /// Asymmetric hover/active micro-reaction: `50ms` enter, `110ms` exit.
    /// Returns `nil` when `reduceMotion` is enabled.
    public static func hoverAnimation(isHovered: Bool, reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        return .timingCurve(
            0.22, 1.0, 0.36, 1.0,
            duration: isHovered ? hoverEnterDuration : hoverExitDuration
        )
    }

    /// Returns `numericTransition` (`0.14s`) normally, or `nil` while scrubbing / under Reduce Motion.
    public static func numericAnimation(isEnabled: Bool, reduceMotion: Bool) -> Animation? {
        guard isEnabled, !reduceMotion else { return nil }
        return numericTransition
    }

    /// Respects Reduce Motion by returning `nil` (instant state switch with zero spatial travel or fade).
    public static func animation(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        return animation
    }

    /// Critically damped mechanical tonearm spring — interruptible, zero bounce.
    public static let tonearmSpring: Animation = HushMotion.baseSnappy

    /// Hard cut (`0 ms`) for screen swaps; kept for API compatibility.
    public static func sheetTransition(reduceMotion: Bool) -> AnyTransition {
        .identity
    }

    /// Clean subtle track metadata crossfade without vertical displacement under Reduce Motion.
    public static func trackChangeTransition(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion {
            return .identity
        }
        return .opacity
    }
}

/// Tactile press button style for `1px`-bordered Swiss Editorial controls.
/// Strictly forbids `scaleEffect` (preserves razor-sharp `1px` borders).
/// Uses a crisp `1pt` vertical mechanical detent (`offset(y: isPressed ? 1 : 0)`).
public struct EditorialTactileButtonStyle: ButtonStyle, Sendable {
    public init(pressedScale: CGFloat = 1.0) {
        _ = pressedScale
    }

    @MainActor
    public func makeBody(configuration: Configuration) -> some View {
        EditorialTactileButtonBody(configuration: configuration)
    }
}

@MainActor
private struct EditorialTactileButtonBody: View {
    let configuration: ButtonStyleConfiguration

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pressOffsetY: CGFloat {
        guard isEnabled, configuration.isPressed, !reduceMotion else { return 0 }
        return 1
    }

    var body: some View {
        configuration.label
            .offset(y: pressOffsetY)
            .animation(
                EditorialVinylMotion.hoverAnimation(
                    isHovered: configuration.isPressed,
                    reduceMotion: reduceMotion
                ),
                value: configuration.isPressed
            )
    }
}

/// Single calm vermilion square marker signaling live playback state.
/// Strictly `0px` square with zero `scaleEffect` and zero looping animation;
/// snaps crisply between active (`1.0` opacity) and paused opacity.
@MainActor
public struct EditorialVermilionMarker: View {
    public let isPlaying: Bool
    public let size: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorialPalette) private var palette

    public init(isPlaying: Bool, size: CGFloat = 10) {
        self.isPlaying = isPlaying
        self.size = size
    }

    public var body: some View {
        Rectangle()
            .fill(palette.vermilion)
            .frame(width: size, height: size)
            .opacity(isPlaying ? 1.0 : palette.vermilionPausedOpacity)
            .animation(
                EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: reduceMotion),
                value: isPlaying
            )
            .accessibilityLabel(isPlaying ? "Playing" : "Paused")
    }
}

/// Applies tabular numeric rolling transitions (`contentTransition(.numericText())`) at `0.14s`
/// for timecodes, catalog indices, and counters.
/// Disabled (`animation: nil`) when `isActive == false` (e.g. during active scrubbing) or under Reduce Motion.
public struct EditorialNumericTransitionModifier<V: Equatable>: ViewModifier {
    let countsDown: Bool
    let isActive: Bool
    let value: V?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(countsDown: Bool = false, isActive: Bool = true, value: V? = nil) {
        self.countsDown = countsDown
        self.isActive = isActive
        self.value = value
    }

    public func body(content: Content) -> some View {
        let shouldAnimate = isActive && !reduceMotion
        if shouldAnimate {
            if let value {
                content
                    .contentTransition(.numericText(countsDown: countsDown))
                    .animation(EditorialVinylMotion.numericTransition, value: value)
            } else {
                content
                    .contentTransition(.numericText(countsDown: countsDown))
            }
        } else {
            if let value {
                content
                    .contentTransition(.identity)
                    .animation(nil, value: value)
            } else {
                content
                    .contentTransition(.identity)
            }
        }
    }
}

/// Remembers pointer hover while Archive is scrolling, hides hover chrome for the duration,
/// and restores the cell under the cursor with a hard cut when scrolling stops.
private struct EditorialArchiveHoverModifier: ViewModifier {
    @Binding var isPointerHovered: Bool
    @Binding var showsHoverChrome: Bool
    let reduceMotion: Bool

    @Environment(\.editorialArchiveIsScrolling) private var isArchiveScrolling

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                isPointerHovered = hovering
                setHoverChrome(hovering && !isArchiveScrolling, animated: !isArchiveScrolling)
            }
            .onChange(of: isArchiveScrolling) { _, scrolling in
                setHoverChrome(!scrolling && isPointerHovered, animated: false)
            }
    }

    private func setHoverChrome(_ visible: Bool, animated: Bool) {
        guard showsHoverChrome != visible else { return }
        if animated {
            withAnimation(EditorialVinylMotion.hoverAnimation(isHovered: visible, reduceMotion: reduceMotion)) {
                showsHoverChrome = visible
            }
        } else {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                showsHoverChrome = visible
            }
        }
    }
}

public extension View {
    func editorialNumericTransition(countsDown: Bool = false, isActive: Bool = true) -> some View {
        modifier(EditorialNumericTransitionModifier<Int>(countsDown: countsDown, isActive: isActive, value: nil))
    }

    /// Archive hover: animate only while the catalog is idle; keep the pointer position during scroll.
    func editorialArchiveHover(
        isPointerHovered: Binding<Bool>,
        showsHoverChrome: Binding<Bool>,
        reduceMotion: Bool
    ) -> some View {
        modifier(
            EditorialArchiveHoverModifier(
                isPointerHovered: isPointerHovered,
                showsHoverChrome: showsHoverChrome,
                reduceMotion: reduceMotion
            )
        )
    }

    func editorialNumericTransition<V: Equatable>(
        value: V,
        countsDown: Bool = false,
        isActive: Bool = true
    ) -> some View {
        modifier(EditorialNumericTransitionModifier(countsDown: countsDown, isActive: isActive, value: value))
    }

    /// Replaces SF Symbol icons crisply without bounce; instant under Reduce Motion.
    @ViewBuilder
    func editorialSymbolReplace(reduceMotion: Bool) -> some View {
        if reduceMotion {
            self.contentTransition(.identity)
        } else {
            self.contentTransition(.symbolEffect(.replace))
        }
    }
}
