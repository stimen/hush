import AppKit
import SwiftUI

/// Installs a local AppKit `keyDown` monitor so Hush shortcuts respond in the same frame (`<= 16ms`)
/// without macOS system error beeps or interfering with active text fields / popovers.
@MainActor
public struct KeyboardShortcutMonitor: NSViewRepresentable {
    public let onSpace: () -> Void
    public let onEscape: () -> Void
    public let onToggleQueue: () -> Void
    public let onToggleSidebar: () -> Void
    public let onSelectAlbums: () -> Void
    public let onSelectScreen: (EditorialVinylScreen) -> Void
    public let onPrevious: () -> Void
    public let onNext: () -> Void
    public let onToggleFocusMode: () -> Void
    public let onToggleLyrics: () -> Void
    public let onFind: () -> Void

    public init(
        onSpace: @escaping () -> Void,
        onEscape: @escaping () -> Void,
        onToggleQueue: @escaping () -> Void,
        onToggleSidebar: @escaping () -> Void,
        onSelectAlbums: @escaping () -> Void,
        onSelectScreen: @escaping (EditorialVinylScreen) -> Void = { _ in },
        onPrevious: @escaping () -> Void,
        onNext: @escaping () -> Void,
        onToggleFocusMode: @escaping () -> Void = {},
        onToggleLyrics: @escaping () -> Void = {},
        onFind: @escaping () -> Void = {}
    ) {
        self.onSpace = onSpace
        self.onEscape = onEscape
        self.onToggleQueue = onToggleQueue
        self.onToggleSidebar = onToggleSidebar
        self.onSelectAlbums = onSelectAlbums
        self.onSelectScreen = onSelectScreen
        self.onPrevious = onPrevious
        self.onNext = onNext
        self.onToggleFocusMode = onToggleFocusMode
        self.onToggleLyrics = onToggleLyrics
        self.onFind = onFind
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(monitorView: self)
    }

    public func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.installMonitor(attachedTo: view)
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.monitorView = self
        context.coordinator.attachedView = nsView
    }

    public static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    @MainActor
    public final class Coordinator {
        var monitorView: KeyboardShortcutMonitor
        weak var attachedView: NSView?

        private final class MonitorBox: @unchecked Sendable {
            var token: Any?
        }

        private let monitorBox = MonitorBox()

        init(monitorView: KeyboardShortcutMonitor) {
            self.monitorView = monitorView
        }

        deinit {
            let box = monitorBox
            if box.token != nil {
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        if let token = box.token {
                            NSEvent.removeMonitor(token)
                            box.token = nil
                        }
                    }
                } else {
                    Task { @MainActor in
                        if let token = box.token {
                            NSEvent.removeMonitor(token)
                            box.token = nil
                        }
                    }
                }
            }
        }

        func installMonitor(attachedTo view: NSView) {
            attachedView = view
            guard monitorBox.token == nil else { return }

            monitorBox.token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let keyCode = event.keyCode
                let flags = event.modifierFlags
                let hasCommand = flags.contains(.command)
                let hasOption = flags.contains(.option)
                let hasControl = flags.contains(.control)
                let hasShift = flags.contains(.shift)
                let characters = event.charactersIgnoringModifiers?.lowercased()
                let isARepeat = event.isARepeat
                let eventWindowNumber = event.windowNumber

                let handled = MainActor.assumeIsolated {
                    guard let self else { return false }
                    return self.handleKeyDown(
                        keyCode: keyCode,
                        hasCommand: hasCommand,
                        hasOption: hasOption,
                        hasControl: hasControl,
                        hasShift: hasShift,
                        characters: characters,
                        isARepeat: isARepeat,
                        eventWindowNumber: eventWindowNumber
                    )
                }

                return handled ? nil : event
            }
        }

        func removeMonitor() {
            if let token = monitorBox.token {
                NSEvent.removeMonitor(token)
                monitorBox.token = nil
            }
        }

        private func handleKeyDown(
            keyCode: UInt16,
            hasCommand: Bool,
            hasOption: Bool,
            hasControl: Bool,
            hasShift: Bool,
            characters: String?,
            isARepeat: Bool,
            eventWindowNumber: Int
        ) -> Bool {
            guard NSApp.modalWindow == nil else { return false }

            if let hostWindow = attachedView?.window,
               hostWindow.windowNumber != eventWindowNumber
            {
                return false
            }

            let textInputActive = isTextInputFocused()

            // Space (keyCode 49, no command/control/option modifiers)
            if keyCode == 49 && !hasCommand && !hasControl && !hasOption {
                guard !textInputActive else { return false }
                if !isARepeat {
                    monitorView.onSpace()
                }
                return true
            }

            // Escape (keyCode 53)
            if keyCode == 53 && !hasCommand && !hasOption && !hasControl && !hasShift {
                guard !textInputActive else { return false }
                if !isARepeat {
                    monitorView.onEscape()
                }
                return true
            }

            guard hasCommand && !hasControl && !hasShift else {
                return false
            }

            // ⌘⌥S — Toggle Sidebar
            if hasOption && matchesKey("s", ansiKeyCode: 1, characters: characters, keyCode: keyCode) {
                if !isARepeat {
                    monitorView.onToggleSidebar()
                }
                return true
            }

            guard !hasOption else {
                return false
            }

            // ⌘U — Toggle Queue
            if matchesKey("u", ansiKeyCode: 32, characters: characters, keyCode: keyCode) {
                if !isARepeat {
                    monitorView.onToggleQueue()
                }
                return true
            }

            // ⌘1 — Archive
            if matchesKey("1", ansiKeyCode: 18, characters: characters, keyCode: keyCode) {
                if !isARepeat {
                    monitorView.onSelectAlbums()
                }
                return true
            }

            // ⌘2 — Album (Sleeve)
            if matchesKey("2", ansiKeyCode: 19, characters: characters, keyCode: keyCode) {
                if !isARepeat {
                    monitorView.onSelectScreen(.sleeve)
                }
                return true
            }

            // ⌘3 — Now Playing (Focus)
            if matchesKey("3", ansiKeyCode: 20, characters: characters, keyCode: keyCode) {
                if !isARepeat {
                    monitorView.onSelectScreen(.focus)
                }
                return true
            }

            // ⌘4 — Lyrics
            if matchesKey("4", ansiKeyCode: 21, characters: characters, keyCode: keyCode) {
                if !isARepeat {
                    monitorView.onSelectScreen(.lyrics)
                }
                return true
            }

            // ⌘5 — Queue (kVK_ANSI_5 = 0x17 = 23)
            if matchesKey("5", ansiKeyCode: 23, characters: characters, keyCode: keyCode) {
                if !isARepeat {
                    monitorView.onSelectScreen(.queue)
                }
                return true
            }

            // ⌘6 — Soulseek (kVK_ANSI_6 = 0x16 = 22)
            if matchesKey("6", ansiKeyCode: 22, characters: characters, keyCode: keyCode) {
                if !isARepeat {
                    monitorView.onSelectScreen(.soulseek)
                }
                return true
            }

            // ⌘E — Focus Mode
            if matchesKey("e", ansiKeyCode: 14, characters: characters, keyCode: keyCode) {
                if !isARepeat {
                    monitorView.onToggleFocusMode()
                }
                return true
            }

            // ⌘L — Focus Mode Lyrics
            if matchesKey("l", ansiKeyCode: 37, characters: characters, keyCode: keyCode) {
                if !isARepeat {
                    monitorView.onToggleLyrics()
                }
                return true
            }

            // ⌘F — Instant Search
            if matchesKey("f", ansiKeyCode: 3, characters: characters, keyCode: keyCode) {
                if !isARepeat {
                    monitorView.onFind()
                }
                return true
            }

            // ⌘← — Previous Track
            if keyCode == 123 {
                if !isARepeat {
                    monitorView.onPrevious()
                }
                return true
            }

            // ⌘→ — Next Track
            if keyCode == 124 {
                if !isARepeat {
                    monitorView.onNext()
                }
                return true
            }

            return false
        }

        private func isTextInputFocused() -> Bool {
            guard let responder = NSApp.keyWindow?.firstResponder else {
                return false
            }
            return responder is NSTextView || responder is NSTextField
        }

        private func matchesKey(
            _ expected: String,
            ansiKeyCode: UInt16,
            characters: String?,
            keyCode: UInt16
        ) -> Bool {
            if characters == expected {
                return true
            }
            // Support non-Latin keyboard layouts (e.g. Russian) via hardware ANSI keyCode fallback.
            if let first = characters?.first, !first.isASCII, keyCode == ansiKeyCode {
                return true
            }
            return false
        }
    }
}
