import SwiftUI

/// Quiet Room v2 motion curves and durations.
/// All curves are critically damped (`damping ratio = 1.0`, zero bounce or overshoot).
public enum HushMotion {
    // MARK: - Named Durations (seconds)

    public static let hover: TimeInterval = 0.10
    public static let playButtonHover: TimeInterval = 0.11
    public static let pressRelease: TimeInterval = 0.14
    public static let playPauseIcon: TimeInterval = 0.09
    public static let progressHover: TimeInterval = 0.12
    public static let progressTrackReset: TimeInterval = 0.18

    public static let focusEnterRouteA: TimeInterval = 0.52
    public static let focusEnterRouteB: TimeInterval = 0.42
    public static let focusExit: TimeInterval = 0.38
    public static let focusTrackTitleFadeOut: TimeInterval = 0.09
    public static let focusTrackTitleFadeIn: TimeInterval = 0.13
    public static let focusControlsAppearDelay: TimeInterval = 0.24
    public static let focusGradientFadeIn: TimeInterval = 0.48
    public static let focusControlsExit: TimeInterval = 0.14
    public static let libraryFadeOut: TimeInterval = 0.22
    public static let libraryFadeIn: TimeInterval = 0.24

    public static let artworkCrossfade: TimeInterval = 0.65
    public static let gradientTransition: TimeInterval = 2.5
    public static let gradientPauseStop: TimeInterval = 0.40

    public static let idleDelay: TimeInterval = 4.0
    public static let idleFadeOut: TimeInterval = 0.80
    public static let idleFadeIn: TimeInterval = 0.18

    public static let queueEnter: TimeInterval = 0.28
    public static let queueExit: TimeInterval = 0.22
    public static let lyricsShift: TimeInterval = 0.42
    public static let lyricsFadeIn: TimeInterval = 0.26
    public static let lyricsAppearDelay: TimeInterval = 0.14
    public static let miniPlayerAppear: TimeInterval = 0.32
    public static let artworkDecodeFade: TimeInterval = 0.14

    public static let reduceMotionFade: TimeInterval = 0.15
    public static let reduceMotionGradient: TimeInterval = 0.35

    // MARK: - Editorial Mechanical Motion Tokens (see MOTION.md)

    /// Micro-reaction enter duration (`0–60 ms`).
    public static let hoverEnter: TimeInterval = 0.05
    /// Micro-reaction exit duration (`100–120 ms`).
    public static let hoverExit: TimeInterval = 0.11
    /// Numeric counter transition duration (`140 ms`).
    public static let numeric: TimeInterval = 0.14
    /// Primary mechanical settle duration (`150 ms`).
    public static let settle: TimeInterval = 0.15
    /// Primary snappy mechanical duration (`160 ms`, zero bounce).
    public static let snappyDuration: TimeInterval = 0.16

    /// Base mechanical curve: `.snappy(duration: 0.16, extraBounce: 0)`.
    public static let baseSnappy: Animation = .snappy(duration: snappyDuration, extraBounce: 0)
    /// Alternative base settle curve: `cubic-bezier(0.22, 1.0, 0.36, 1.0)`, `150 ms`.
    public static let baseSettle: Animation = .timingCurve(0.22, 1.0, 0.36, 1.0, duration: settle)

    // MARK: - Critically Damped Curves

    /// Primary Quiet Room settle curve: `cubic-bezier(0.22, 1.0, 0.36, 1.0)`.
    public static func easeSettle(duration: TimeInterval) -> Animation {
        .timingCurve(0.22, 1.0, 0.36, 1.0, duration: duration)
    }

    /// Clean exit curve: `cubic-bezier(0.4, 0.0, 1.0, 1.0)`.
    public static func easeExit(duration: TimeInterval) -> Animation {
        .timingCurve(0.4, 0.0, 1.0, 1.0, duration: duration)
    }

    /// Symmetric ambient breathing curve: `cubic-bezier(0.45, 0.0, 0.55, 1.0)`.
    public static func easeAmbient(duration: TimeInterval) -> Animation {
        .timingCurve(0.45, 0.0, 0.55, 1.0, duration: duration)
    }

    /// Quiet critically-damped spring for tactile artwork/button release (`dampingFraction = 1.0`, zero bounce).
    public static let tactileReleaseSpring: Animation = .spring(response: 0.24, dampingFraction: 1.0)

    // MARK: - Reduce Motion Helper

    /// Returns `animation` normally, or a gentle 150ms `easeOut` fade when Reduce Motion is enabled.
    public static func animation(_ animation: Animation, reduceMotion: Bool) -> Animation {
        if reduceMotion {
            return .easeOut(duration: reduceMotionFade)
        }
        return animation
    }
}
