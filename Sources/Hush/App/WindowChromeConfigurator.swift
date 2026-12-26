import AppKit
import SwiftUI

/// Configures the hosting `NSWindow` for seamless macOS full-bleed windowed & Full Screen layout:
/// - Ensures `.fullSizeContentView`, transparent titlebar, hidden title, and no titlebar separator
/// - Synchronizes `window.backgroundColor` and `window.appearance` dynamically so no white/black flash
///   occurs during resize, Full Screen transitions, or live theme/appearance switches
/// - Observes native Full Screen enter/exit notifications so top traffic-light clearance adapts cleanly
@MainActor
public struct WindowChromeConfigurator: NSViewRepresentable {
    public let windowBackgroundColor: NSColor
    public let colorSchemeOverride: ColorScheme?
    public let hideStandardWindowButtons: Bool
    public let onFullScreenChange: (Bool) -> Void

    public init(
        windowBackgroundColor: NSColor = NSColor(srgbRed: 0.071, green: 0.078, blue: 0.084, alpha: 1.0),
        colorSchemeOverride: ColorScheme? = .dark,
        hideStandardWindowButtons: Bool = false,
        onFullScreenChange: @escaping (Bool) -> Void
    ) {
        self.windowBackgroundColor = windowBackgroundColor
        self.colorSchemeOverride = colorSchemeOverride
        self.hideStandardWindowButtons = hideStandardWindowButtons
        self.onFullScreenChange = onFullScreenChange
    }

    public init(
        backgroundColor: Color,
        colorSchemeOverride: ColorScheme?,
        hideStandardWindowButtons: Bool = false,
        onFullScreenChange: @escaping (Bool) -> Void
    ) {
        self.windowBackgroundColor = NSColor(backgroundColor)
        self.colorSchemeOverride = colorSchemeOverride
        self.hideStandardWindowButtons = hideStandardWindowButtons
        self.onFullScreenChange = onFullScreenChange
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(
            windowBackgroundColor: windowBackgroundColor,
            colorSchemeOverride: colorSchemeOverride,
            hideStandardWindowButtons: hideStandardWindowButtons,
            onFullScreenChange: onFullScreenChange
        )
    }

    public func makeNSView(context: Context) -> NSView {
        let view = WindowObserverNSView()
        view.onWindowAttached = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.windowBackgroundColor = windowBackgroundColor
        context.coordinator.colorSchemeOverride = colorSchemeOverride
        context.coordinator.hideStandardWindowButtons = hideStandardWindowButtons
        context.coordinator.onFullScreenChange = onFullScreenChange
        if let window = nsView.window {
            context.coordinator.attach(to: window)
        }
    }

    public static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    public final class Coordinator {
        var windowBackgroundColor: NSColor
        var colorSchemeOverride: ColorScheme?
        var hideStandardWindowButtons: Bool
        var onFullScreenChange: (Bool) -> Void
        private weak var observedWindow: NSWindow?
        private var observers: [NSObjectProtocol] = []

        init(
            windowBackgroundColor: NSColor,
            colorSchemeOverride: ColorScheme?,
            hideStandardWindowButtons: Bool,
            onFullScreenChange: @escaping (Bool) -> Void
        ) {
            self.windowBackgroundColor = windowBackgroundColor
            self.colorSchemeOverride = colorSchemeOverride
            self.hideStandardWindowButtons = hideStandardWindowButtons
            self.onFullScreenChange = onFullScreenChange
        }

        func attach(to window: NSWindow) {
            configure(window: window)

            guard observedWindow !== window else { return }
            detach()
            observedWindow = window

            let isCurrentlyFullScreen = window.styleMask.contains(.fullScreen)
            onFullScreenChange(isCurrentlyFullScreen)

            let nc = NotificationCenter.default
            let enterToken = nc.addObserver(
                forName: NSWindow.willEnterFullScreenNotification,
                object: window,
                queue: .main
            ) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    if let window { self?.configure(window: window) }
                    self?.onFullScreenChange(true)
                }
            }
            let didEnterToken = nc.addObserver(
                forName: NSWindow.didEnterFullScreenNotification,
                object: window,
                queue: .main
            ) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    if let window { self?.configure(window: window) }
                    self?.onFullScreenChange(true)
                }
            }
            let exitToken = nc.addObserver(
                forName: NSWindow.willExitFullScreenNotification,
                object: window,
                queue: .main
            ) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    if let window { self?.configure(window: window) }
                    self?.onFullScreenChange(false)
                }
            }
            let didExitToken = nc.addObserver(
                forName: NSWindow.didExitFullScreenNotification,
                object: window,
                queue: .main
            ) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    if let window { self?.configure(window: window) }
                    self?.onFullScreenChange(false)
                }
            }

            observers = [enterToken, didEnterToken, exitToken, didExitToken]
        }

        func detach() {
            let nc = NotificationCenter.default
            for token in observers {
                nc.removeObserver(token)
            }
            observers.removeAll()
            observedWindow = nil
        }

        private func configure(window: NSWindow) {
            if !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = windowBackgroundColor

            let desiredAppearance: NSAppearance?
            switch colorSchemeOverride {
            case .light:
                desiredAppearance = NSAppearance(named: .aqua)
            case .dark:
                desiredAppearance = NSAppearance(named: .darkAqua)
            case nil:
                desiredAppearance = nil
            @unknown default:
                desiredAppearance = nil
            }
            if window.appearance?.name != desiredAppearance?.name {
                window.appearance = desiredAppearance
            }

            if !window.collectionBehavior.contains(.fullScreenPrimary) {
                window.collectionBehavior.insert(.fullScreenPrimary)
            }

            let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            for type in buttonTypes {
                if let button = window.standardWindowButton(type) {
                    button.isHidden = hideStandardWindowButtons
                    button.isEnabled = !hideStandardWindowButtons
                }
            }
        }
    }
}

private final class WindowObserverNSView: NSView {
    var onWindowAttached: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            onWindowAttached?(window)
        }
    }
}
