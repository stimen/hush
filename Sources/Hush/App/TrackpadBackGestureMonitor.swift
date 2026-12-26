import AppKit
import SwiftUI

/// Pure, unit-testable state machine that detects intentional horizontal "Back" gestures
/// on a MacBook trackpad (two-finger swipe left-to-right), strictly ignoring vertical scrolling,
/// diagonal noise, momentum tails, and leftward swipes.
public struct TrackpadBackGestureRecognizer: Sendable {
    public enum AxisLock: Equatable, Sendable {
        case undecided
        case horizontal
        case vertical
    }

    public let triggerThreshold: CGFloat
    public let lockDecisionDistance: CGFloat
    public let horizontalDominanceRatio: CGFloat
    public let cooldownInterval: TimeInterval

    public private(set) var axisLock: AxisLock = .undecided
    public private(set) var accumulatedRightDelta: CGFloat = 0
    public private(set) var accumulatedAbsY: CGFloat = 0
    public private(set) var hasTriggeredInCurrentGesture: Bool = false
    public private(set) var lastTriggerTime: TimeInterval = -.infinity

    public init(
        triggerThreshold: CGFloat = 56,
        lockDecisionDistance: CGFloat = 8,
        horizontalDominanceRatio: CGFloat = 1.45,
        cooldownInterval: TimeInterval = 0.28
    ) {
        self.triggerThreshold = triggerThreshold
        self.lockDecisionDistance = lockDecisionDistance
        self.horizontalDominanceRatio = horizontalDominanceRatio
        self.cooldownInterval = cooldownInterval
    }

    public mutating func reset() {
        axisLock = .undecided
        accumulatedRightDelta = 0
        accumulatedAbsY = 0
        hasTriggeredInCurrentGesture = false
    }

    /// Processes a single trackpad scroll event and returns `true` exactly once when
    /// an intentional rightward ("Back") swipe crosses `triggerThreshold`.
    ///
    /// - Parameters:
    ///   - scrollingDeltaX: Raw `NSEvent.scrollingDeltaX`.
    ///   - scrollingDeltaY: Raw `NSEvent.scrollingDeltaY`.
    ///   - isDirectionInvertedFromDevice: `NSEvent.isDirectionInvertedFromDevice` (true with Natural Scrolling ON).
    ///   - hasPreciseScrollingDeltas: `NSEvent.hasPreciseScrollingDeltas` (true for trackpads).
    ///   - phase: `NSEvent.phase`.
    ///   - momentumPhase: `NSEvent.momentumPhase`.
    ///   - timestamp: Monotonic event timestamp in seconds.
    @discardableResult
    public mutating func processScroll(
        scrollingDeltaX: CGFloat,
        scrollingDeltaY: CGFloat,
        isDirectionInvertedFromDevice: Bool,
        hasPreciseScrollingDeltas: Bool,
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase,
        timestamp: TimeInterval
    ) -> Bool {
        // Ignore discrete mouse-wheel ticks and post-release inertia/momentum events.
        guard hasPreciseScrollingDeltas, momentumPhase.isEmpty else {
            if !momentumPhase.isEmpty {
                reset()
            }
            return false
        }

        if phase.contains(.began) || phase.contains(.mayBegin) {
            reset()
        }

        if phase.contains(.cancelled) || phase.contains(.ended) {
            let shouldFinish = checkAndTriggerIfReady(timestamp: timestamp)
            reset()
            return shouldFinish
        }

        guard !hasTriggeredInCurrentGesture else {
            return false
        }

        // Normalize so physically moving two fingers left-to-right on the trackpad
        // always yields a positive delta regardless of Natural vs Classic scrolling settings.
        let physicalRightDelta = isDirectionInvertedFromDevice ? scrollingDeltaX : -scrollingDeltaX
        accumulatedRightDelta += physicalRightDelta
        accumulatedAbsY += abs(scrollingDeltaY)

        if axisLock == .undecided {
            let absX = abs(accumulatedRightDelta)
            let absY = accumulatedAbsY
            if max(absX, absY) >= lockDecisionDistance {
                if absX > absY * horizontalDominanceRatio {
                    axisLock = .horizontal
                } else {
                    axisLock = .vertical
                }
            }
        }

        return checkAndTriggerIfReady(timestamp: timestamp)
    }

    /// Processes a legacy 3-finger swipe event (`NSEvent.EventType.swipe`).
    /// In AppKit, `deltaX < 0` represents a physical swipe to the right ("Back").
    @discardableResult
    public mutating func processThreeFingerSwipe(deltaX: CGFloat, timestamp: TimeInterval) -> Bool {
        guard deltaX < 0 else { return false }
        guard timestamp - lastTriggerTime >= cooldownInterval else { return false }
        lastTriggerTime = timestamp
        reset()
        return true
    }

    private mutating func checkAndTriggerIfReady(timestamp: TimeInterval) -> Bool {
        guard !hasTriggeredInCurrentGesture,
              axisLock == .horizontal,
              accumulatedRightDelta >= triggerThreshold,
              timestamp - lastTriggerTime >= cooldownInterval
        else {
            return false
        }

        hasTriggeredInCurrentGesture = true
        lastTriggerTime = timestamp
        return true
    }
}

/// Installs a local AppKit monitor for trackpad "Back" gestures (two-finger horizontal swipe
/// and optional three-finger swipe) scoped strictly to the hosting Hush window.
@MainActor
public struct TrackpadBackGestureMonitor: NSViewRepresentable {
    public let canGoBack: () -> Bool
    public let onBack: () -> Void

    public init(
        canGoBack: @escaping () -> Bool,
        onBack: @escaping () -> Void
    ) {
        self.canGoBack = canGoBack
        self.onBack = onBack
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
        var monitorView: TrackpadBackGestureMonitor
        weak var attachedView: NSView?

        private var recognizer = TrackpadBackGestureRecognizer()

        private final class MonitorBox: @unchecked Sendable {
            var token: Any?
        }

        private let monitorBox = MonitorBox()

        init(monitorView: TrackpadBackGestureMonitor) {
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

            monitorBox.token = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { [weak self] event in
                let eventType = event.type
                let eventWindowNumber = event.windowNumber
                let scrollingDeltaX = event.scrollingDeltaX
                let scrollingDeltaY = event.scrollingDeltaY
                let isInverted = event.isDirectionInvertedFromDevice
                let hasPrecise = event.hasPreciseScrollingDeltas
                let phase = event.phase
                let momentumPhase = event.momentumPhase
                let swipeDeltaX = eventType == .swipe ? event.deltaX : 0
                let timestamp = event.timestamp

                let consume = MainActor.assumeIsolated {
                    guard let self else { return false }
                    return self.handleEvent(
                        type: eventType,
                        eventWindowNumber: eventWindowNumber,
                        scrollingDeltaX: scrollingDeltaX,
                        scrollingDeltaY: scrollingDeltaY,
                        isInverted: isInverted,
                        hasPrecise: hasPrecise,
                        phase: phase,
                        momentumPhase: momentumPhase,
                        swipeDeltaX: swipeDeltaX,
                        timestamp: timestamp
                    )
                }

                return consume ? nil : event
            }
        }

        func removeMonitor() {
            if let token = monitorBox.token {
                NSEvent.removeMonitor(token)
                monitorBox.token = nil
            }
        }

        private func handleEvent(
            type: NSEvent.EventType,
            eventWindowNumber: Int,
            scrollingDeltaX: CGFloat,
            scrollingDeltaY: CGFloat,
            isInverted: Bool,
            hasPrecise: Bool,
            phase: NSEvent.Phase,
            momentumPhase: NSEvent.Phase,
            swipeDeltaX: CGFloat,
            timestamp: TimeInterval
        ) -> Bool {
            guard NSApp.modalWindow == nil else {
                recognizer.reset()
                return false
            }

            if let hostWindow = attachedView?.window,
               hostWindow.windowNumber != eventWindowNumber
            {
                return false
            }

            guard monitorView.canGoBack() else {
                recognizer.reset()
                return false
            }

            switch type {
            case .swipe:
                if recognizer.processThreeFingerSwipe(deltaX: swipeDeltaX, timestamp: timestamp) {
                    monitorView.onBack()
                    return true
                }
                return false

            case .scrollWheel:
                let triggered = recognizer.processScroll(
                    scrollingDeltaX: scrollingDeltaX,
                    scrollingDeltaY: scrollingDeltaY,
                    isDirectionInvertedFromDevice: isInverted,
                    hasPreciseScrollingDeltas: hasPrecise,
                    phase: phase,
                    momentumPhase: momentumPhase,
                    timestamp: timestamp
                )
                if triggered {
                    monitorView.onBack()
                    return true
                }
                return false

            default:
                return false
            }
        }
    }
}
