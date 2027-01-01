import AppKit
import SwiftUI

/// Full-width thin instrument header bar (`36pt`) spanning above both the left obi-strip sidebar
/// and the right screen viewport, with large glassy traffic lights on the left and native window dragging.
@MainActor
public struct EditorialTopBarView: View {
    public let isFullScreen: Bool

    @Environment(\.editorialPalette) private var palette

    public init(isFullScreen: Bool) {
        self.isFullScreen = isFullScreen
    }

    public var body: some View {
        ZStack {
            WindowDragRegion()

            HStack(spacing: EditorialVinylSpacing.gutterMD) {
                if !isFullScreen {
                    EditorialGlassTrafficLights()
                        .padding(.leading, 14)
                }

                Spacer(minLength: 0)
            }
        }
        .frame(height: EditorialVinylSpacing.topBarHeight)
        .frame(maxWidth: .infinity)
        .background(palette.obiBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.obiBorder)
                .frame(height: EditorialVinylSpacing.borderSecondary)
        }
    }
}

// MARK: - Large Glassy macOS Traffic Lights

@MainActor
private final class WindowRefBox {
    weak var window: NSWindow?
}

@MainActor
private struct EditorialGlassTrafficLights: View {
    @Environment(\.appearsActive) private var appearsActive
    @State private var isGroupHovered: Bool = false
    @State private var windowBox = WindowRefBox()

    private static let buttonSize: CGFloat = 14
    private static let spacing: CGFloat = 8

    private var targetWindow: NSWindow? {
        windowBox.window ?? NSApp.keyWindow ?? NSApp.mainWindow
    }

    var body: some View {
        HStack(spacing: Self.spacing) {
            GlassTrafficLightButton(
                baseColor: Color(hex: 0xFF5F57),
                edgeColor: Color(hex: 0xE0443E),
                glyph: "xmark",
                isActiveWindow: appearsActive,
                isGroupHovered: isGroupHovered,
                accessibilityTitle: "Close Window"
            ) {
                targetWindow?.close()
            }

            GlassTrafficLightButton(
                baseColor: Color(hex: 0xFEBC2E),
                edgeColor: Color(hex: 0xD89E24),
                glyph: "minus",
                isActiveWindow: appearsActive,
                isGroupHovered: isGroupHovered,
                accessibilityTitle: "Minimize Window"
            ) {
                targetWindow?.miniaturize(nil)
            }

            GlassTrafficLightButton(
                baseColor: Color(hex: 0x28C840),
                edgeColor: Color(hex: 0x1AAB29),
                glyph: "arrow.up.left.and.arrow.down.right",
                isActiveWindow: appearsActive,
                isGroupHovered: isGroupHovered,
                accessibilityTitle: "Toggle Full Screen"
            ) {
                if NSEvent.modifierFlags.contains(.option) {
                    targetWindow?.zoom(nil)
                } else {
                    targetWindow?.toggleFullScreen(nil)
                }
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onHover { hovering in
            isGroupHovered = hovering
        }
        .background {
            HostWindowAccessor { window in
                windowBox.window = window
            }
            .frame(width: 0, height: 0)
        }
    }
}

@MainActor
private struct GlassTrafficLightButton: View {
    let baseColor: Color
    let edgeColor: Color
    let glyph: String
    let isActiveWindow: Bool
    let isGroupHovered: Bool
    let accessibilityTitle: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPressed: Bool = false

    private var showsColor: Bool {
        isActiveWindow || isGroupHovered
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                if showsColor {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    baseColor.opacity(0.95),
                                    baseColor,
                                    edgeColor
                                ],
                                center: UnitPoint(x: 0.36, y: 0.28),
                                startRadius: 0.5,
                                endRadius: 9.5
                            )
                        )

                    // Top specular glass crescent
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.55),
                                    Color.white.opacity(0.14),
                                    Color.clear
                                ],
                                startPoint: .top,
                                endPoint: UnitPoint(x: 0.5, y: 0.58)
                            )
                        )
                        .padding(1.2)

                    // Subtle bottom bounce refraction
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.52),
                                    Color.black.opacity(0.12),
                                    Color.white.opacity(0.26)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                } else {
                    Circle()
                        .fill(Color(hex: 0x4A4945))
                    Circle()
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                }

                if isGroupHovered {
                    Image(systemName: glyph)
                        .font(.system(size: glyph == "xmark" ? 7.5 : 7, weight: .bold))
                        .foregroundStyle(Color.black.opacity(0.68))
                        .transition(.opacity)
                }
            }
            .frame(width: 14, height: 14)
            .brightness(isPressed ? -0.10 : 0)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in isPressed = true }
                .onEnded { _ in isPressed = false }
        )
        .animation(
            EditorialVinylMotion.hoverAnimation(isHovered: isGroupHovered, reduceMotion: reduceMotion),
            value: isGroupHovered
        )
        .accessibilityLabel(accessibilityTitle)
    }
}

// MARK: - Window Drag & Accessor Bridges

private struct WindowDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        WindowDragNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class WindowDragNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            guard let window else { return }
            let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
            if action == "Minimize" {
                window.performMiniaturize(nil)
            } else {
                window.zoom(nil)
            }
            return
        }
        window?.performDrag(with: event)
    }
}

private struct HostWindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = HostWindowProbeNSView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let probe = nsView as? HostWindowProbeNSView {
            probe.onWindow = onWindow
            if let window = probe.window {
                onWindow(window)
            }
        }
    }
}

private final class HostWindowProbeNSView: NSView {
    var onWindow: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindow?(window)
    }
}
