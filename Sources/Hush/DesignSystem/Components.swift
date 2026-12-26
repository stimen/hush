import AppKit
import SwiftUI

/// Quiet Room v2 active-track marker.
/// Silence by default: strictly static icon (no animated equalizer bars).
@MainActor
public struct StaticPlayingMarker: View {
    public let isPlaying: Bool
    public let size: CGFloat

    public init(isPlaying: Bool, size: CGFloat = 12) {
        self.isPlaying = isPlaying
        self.size = size
    }

    public var body: some View {
        Image(systemName: isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(HushColors.accentPrimary)
            .accessibilityLabel(isPlaying ? "Playing" : "Paused")
    }
}

// MARK: - Button Styles

/// Shared interactive surface handler for Quiet Room v2 buttons (hover, press scale, reduce motion, disabled).
private struct HushButtonSurface: View {
    let configuration: ButtonStyleConfiguration
    let height: CGFloat?
    let horizontalPadding: CGFloat
    let cornerRadius: CGFloat
    let foregroundColor: Color
    let defaultBackground: Color
    let hoverBackground: Color
    let pressedBackground: Color
    let borderColor: Color?

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    private var resolvedBackground: Color {
        if !isEnabled {
            return defaultBackground
        }
        if configuration.isPressed {
            return pressedBackground
        }
        if isHovered {
            return hoverBackground
        }
        return defaultBackground
    }

    private var resolvedScale: CGFloat {
        guard isEnabled, configuration.isPressed, !reduceMotion else { return 1.0 }
        return 0.98
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        configuration.label
            .hushUIBodyMedium()
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .background(shape.fill(resolvedBackground))
            .overlay {
                if let borderColor {
                    shape.strokeBorder(borderColor, lineWidth: 1)
                }
            }
            .contentShape(shape)
            .scaleEffect(resolvedScale)
            .opacity(isEnabled ? 1.0 : 0.35)
            .onHover { hovering in
                guard isEnabled else {
                    isHovered = false
                    return
                }
                withAnimation(.easeOut(duration: HushMotion.hover)) {
                    isHovered = hovering
                }
            }
            .animation(
                configuration.isPressed
                    ? .linear(duration: 0.016)
                    : HushMotion.animation(
                        HushMotion.easeSettle(duration: HushMotion.pressRelease),
                        reduceMotion: reduceMotion
                    ),
                value: configuration.isPressed
            )
    }
}

/// Primary filled accent button (`accent.primary` fill, `accent.onFill` label, 8px continuous radius).
@MainActor
public struct HushPrimaryButtonStyle: ButtonStyle {
    public let height: CGFloat?
    public let horizontalPadding: CGFloat

    public init(height: CGFloat? = 34, horizontalPadding: CGFloat = 16) {
        self.height = height
        self.horizontalPadding = horizontalPadding
    }

    public func makeBody(configuration: Configuration) -> some View {
        HushButtonSurface(
            configuration: configuration,
            height: height,
            horizontalPadding: horizontalPadding,
            cornerRadius: HushLayout.controlCornerRadius,
            foregroundColor: HushColors.accentOnFill,
            defaultBackground: HushColors.accentPrimary,
            hoverBackground: HushColors.accentPrimaryHover,
            pressedBackground: HushColors.accentPrimaryPressed,
            borderColor: nil
        )
    }
}

/// Secondary surface button (`bg.surface` fill, `text.primary` label, 8px continuous radius).
@MainActor
public struct HushSecondaryButtonStyle: ButtonStyle {
    public let height: CGFloat?
    public let horizontalPadding: CGFloat

    public init(height: CGFloat? = 34, horizontalPadding: CGFloat = 14) {
        self.height = height
        self.horizontalPadding = horizontalPadding
    }

    public func makeBody(configuration: Configuration) -> some View {
        HushButtonSurface(
            configuration: configuration,
            height: height,
            horizontalPadding: horizontalPadding,
            cornerRadius: HushLayout.controlCornerRadius,
            foregroundColor: HushColors.textPrimary,
            defaultBackground: HushColors.bgSurface,
            hoverBackground: HushColors.bgSurfaceHover,
            pressedBackground: HushColors.bgSurfacePressed,
            borderColor: HushColors.borderHairline
        )
    }
}

/// Ghost button (clear background -> `bg.surfaceHover`, 8px continuous radius).
@MainActor
public struct HushGhostButtonStyle: ButtonStyle {
    public let height: CGFloat?
    public let horizontalPadding: CGFloat
    public let foregroundColor: Color

    public init(
        height: CGFloat? = 32,
        horizontalPadding: CGFloat = 10,
        foregroundColor: Color = HushColors.textPrimary
    ) {
        self.height = height
        self.horizontalPadding = horizontalPadding
        self.foregroundColor = foregroundColor
    }

    public func makeBody(configuration: Configuration) -> some View {
        HushButtonSurface(
            configuration: configuration,
            height: height,
            horizontalPadding: horizontalPadding,
            cornerRadius: HushLayout.controlCornerRadius,
            foregroundColor: foregroundColor,
            defaultBackground: .clear,
            hoverBackground: HushColors.bgSurfaceHover,
            pressedBackground: HushColors.bgSurfacePressed,
            borderColor: nil
        )
    }
}

// MARK: - Chrome Glass & Native Vibrancy Surfaces

/// Translucent macOS glass surface combining `.ultraThinMaterial` with `HushColors.bgChromeGlass`
/// for the mini-player, scrolled toolbar, and Queue slide-over panel.
@MainActor
public struct ChromeGlassSurface: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            .overlay {
                HushColors.bgChromeGlass
            }
    }
}

public extension View {
    /// Applies `ChromeGlassSurface` behind the view.
    func chromeGlassBackground() -> some View {
        background(ChromeGlassSurface())
    }
}

/// Native macOS AppKit vibrancy view for the full-height Library sidebar.
@MainActor
public struct HushVibrancySidebarBackground: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .sidebar
        nsView.blendingMode = .behindWindow
        nsView.state = .followsWindowActiveState
    }
}

// MARK: - Native Pointer Cursor Modifier

/// AppKit cursor-rect bridge that shows a pointing hand cursor without affecting hit-testing
/// or risking imbalanced `NSCursor.push/pop` calls when views unmount.
@MainActor
private struct PointerCursorOverlay: NSViewRepresentable {
    let isEnabled: Bool

    func makeNSView(context: Context) -> PointerCursorNSView {
        let view = PointerCursorNSView()
        view.isEnabled = isEnabled
        return view
    }

    func updateNSView(_ nsView: PointerCursorNSView, context: Context) {
        nsView.isEnabled = isEnabled
    }
}

private final class PointerCursorNSView: NSView {
    var isEnabled: Bool = true {
        didSet {
            if oldValue != isEnabled {
                window?.invalidateCursorRects(for: self)
            }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }
}

public extension View {
    /// Applies a native macOS pointing-hand cursor over interactive artwork/buttons.
    func hushPointerCursor(_ isEnabled: Bool = true) -> some View {
        overlay {
            PointerCursorOverlay(isEnabled: isEnabled)
                .allowsHitTesting(false)
        }
    }
}
