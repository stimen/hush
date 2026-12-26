import Foundation
import SwiftUI

/// Mechanical Hi-Fi motion language for the Hush Editorial Vinyl Sleeve theme.
/// Fast, critically damped, zero bounce (`DampingRatioNoBouncy`, `cubic-bezier(0.2, 0, 0, 1)`),
/// with micro-feedback in `100–140ms`, state transitions in `200–280ms`, and nothing exceeding `350ms`.
public enum EditorialVinylMotion {
    public static let stateChangeDuration: TimeInterval = 0.12
    public static let surfaceEnterDuration: TimeInterval = 0.22
    public static let surfaceExitDuration: TimeInterval = 0.16
    public static let pressDuration: TimeInterval = 0.12
    public static let artworkHeroNamespaceID = "editorial.hero.artwork"

    /// `120ms` crisp mechanical ease-out for tap feedback, chip switches, and hover states.
    public static let stateChange: Animation = .timingCurve(0.2, 0.0, 0.0, 1.0, duration: stateChangeDuration)

    /// `220ms` `cubic-bezier(0.2, 0, 0, 1)` for archival print surfaces entering.
    public static let surfaceEnter: Animation = .timingCurve(0.2, 0.0, 0.0, 1.0, duration: surfaceEnterDuration)

    /// `160ms` clean exit curve for dismissing surfaces.
    public static let surfaceExit: Animation = .timingCurve(0.3, 0.0, 1.0, 1.0, duration: surfaceExitDuration)

    /// Precision mechanical ease-out (`cubic-bezier(0.2, 0, 0, 1)`) for responsive UI transitions.
    public static func emilEaseOut(duration: TimeInterval = 0.16) -> Animation {
        .timingCurve(0.2, 0.0, 0.0, 1.0, duration: min(duration, 0.32))
    }

    /// Critically damped mechanical tonearm spring — interruptible, zero bounce (`<= 260ms`).
    public static let tonearmSpring: Animation = .spring(duration: 0.24, bounce: 0.0)

    /// Archival sleeve matched-geometry spring for artwork hero transitions (`<= 300ms`, zero bounce).
    public static let sleeveHeroSpring: Animation = .spring(duration: 0.28, bounce: 0.0)

    /// Respects Reduce Motion by replacing spatial/spring motion with a gentle opacity/color ease-out.
    public static func animation(_ animation: Animation, reduceMotion: Bool) -> Animation {
        if reduceMotion {
            return .easeOut(duration: 0.12)
        }
        return animation
    }

    /// Asymmetric sheet transition: enters subtly from `scale(0.99)` + opacity,
    /// exits cleanly with opacity; degrades to pure opacity under Reduce Motion.
    public static func sheetTransition(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.99, anchor: .center)),
            removal: .opacity
        )
    }

    /// Smooth GPU-cheap track metadata crossfade + subtle vertical nudge for the global player bar.
    public static func trackChangeTransition(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 4)),
            removal: .opacity.combined(with: .offset(y: -4))
        )
    }
}

/// Tactile press-scale button style (`scale(0.97)` on press) honoring Reduce Motion and disabled state.
public struct EditorialTactileButtonStyle: ButtonStyle, Sendable {
    public let pressedScale: CGFloat

    public init(pressedScale: CGFloat = 0.97) {
        self.pressedScale = pressedScale
    }

    @MainActor
    public func makeBody(configuration: Configuration) -> some View {
        EditorialTactileButtonBody(
            configuration: configuration,
            pressedScale: pressedScale
        )
    }
}

@MainActor
private struct EditorialTactileButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let pressedScale: CGFloat

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var resolvedScale: CGFloat {
        guard isEnabled, configuration.isPressed, !reduceMotion else { return 1.0 }
        return pressedScale
    }

    var body: some View {
        configuration.label
            .scaleEffect(resolvedScale)
            .animation(
                configuration.isPressed
                    ? .timingCurve(0.2, 0.0, 0.0, 1.0, duration: 0.06)
                    : EditorialVinylMotion.animation(
                        EditorialVinylMotion.emilEaseOut(duration: EditorialVinylMotion.pressDuration),
                        reduceMotion: reduceMotion
                    ),
                value: configuration.isPressed
            )
    }
}

/// Single calm vermilion square marker signaling live playback state.
/// Mechanical and restrained: zero decorative looping animations; snaps crisply in `120ms`
/// between active (`1.0` opacity) and paused (`0.30` in light, `0.45` in dark).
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
            .scaleEffect(isPlaying || reduceMotion ? 1.0 : 0.88)
            .opacity(isPlaying ? 1.0 : palette.vermilionPausedOpacity)
            .animation(
                EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: reduceMotion),
                value: isPlaying
            )
            .accessibilityLabel(isPlaying ? "Playing" : "Paused")
    }
}

/// Applies smooth tabular numeric rolling transitions (`contentTransition(.numericText())`) for
/// timecodes, catalog indices, and DAC readouts while honoring Reduce Motion.
public struct EditorialNumericTransitionModifier: ViewModifier {
    let countsDown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(countsDown: Bool = false) {
        self.countsDown = countsDown
    }

    public func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.contentTransition(.numericText(countsDown: countsDown))
        }
    }
}

public extension View {
    func editorialNumericTransition(countsDown: Bool = false) -> some View {
        modifier(EditorialNumericTransitionModifier(countsDown: countsDown))
    }
}
