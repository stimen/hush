import AppKit
import Testing
@testable import Hush

@Suite("TrackpadBackGestureRecognizer")
struct TrackpadBackGestureTests {

    @Test("Triggers once on two-finger rightward swipe with Natural Scrolling ON")
    func triggersOnceNaturalScrolling() {
        var recognizer = TrackpadBackGestureRecognizer(triggerThreshold: 56)

        let step1 = recognizer.processScroll(
            scrollingDeltaX: 20,
            scrollingDeltaY: 2,
            isDirectionInvertedFromDevice: true,
            hasPreciseScrollingDeltas: true,
            phase: .began,
            momentumPhase: [],
            timestamp: 1.0
        )
        #expect(!step1)
        #expect(recognizer.axisLock == .horizontal)

        let step2 = recognizer.processScroll(
            scrollingDeltaX: 25,
            scrollingDeltaY: 1,
            isDirectionInvertedFromDevice: true,
            hasPreciseScrollingDeltas: true,
            phase: .changed,
            momentumPhase: [],
            timestamp: 1.02
        )
        #expect(!step2)

        // Crosses threshold (20 + 25 + 18 = 63 >= 56)
        let step3 = recognizer.processScroll(
            scrollingDeltaX: 18,
            scrollingDeltaY: 1,
            isDirectionInvertedFromDevice: true,
            hasPreciseScrollingDeltas: true,
            phase: .changed,
            momentumPhase: [],
            timestamp: 1.04
        )
        #expect(step3)

        // Further deltas in the same gesture must NOT fire again
        let step4 = recognizer.processScroll(
            scrollingDeltaX: 40,
            scrollingDeltaY: 0,
            isDirectionInvertedFromDevice: true,
            hasPreciseScrollingDeltas: true,
            phase: .changed,
            momentumPhase: [],
            timestamp: 1.06
        )
        #expect(!step4)
    }

    @Test("Normalizes physical rightward swipe when Natural Scrolling is OFF")
    func classicScrollNormalization() {
        var recognizer = TrackpadBackGestureRecognizer(triggerThreshold: 50)

        _ = recognizer.processScroll(
            scrollingDeltaX: -30,
            scrollingDeltaY: 0,
            isDirectionInvertedFromDevice: false,
            hasPreciseScrollingDeltas: true,
            phase: .began,
            momentumPhase: [],
            timestamp: 2.0
        )

        let triggered = recognizer.processScroll(
            scrollingDeltaX: -30,
            scrollingDeltaY: 0,
            isDirectionInvertedFromDevice: false,
            hasPreciseScrollingDeltas: true,
            phase: .changed,
            momentumPhase: [],
            timestamp: 2.02
        )
        #expect(triggered)
    }

    @Test("Rejects vertical scrolling, diagonal noise, leftward swipes, momentum, and discrete wheels")
    func rejectsNonBackScrolls() {
        var recognizer = TrackpadBackGestureRecognizer(triggerThreshold: 40)

        // Vertical scroll locks vertical even if X later drifts
        _ = recognizer.processScroll(
            scrollingDeltaX: 5,
            scrollingDeltaY: 20,
            isDirectionInvertedFromDevice: true,
            hasPreciseScrollingDeltas: true,
            phase: .began,
            momentumPhase: [],
            timestamp: 1.0
        )
        #expect(recognizer.axisLock == .vertical)

        let driftAfterVertical = recognizer.processScroll(
            scrollingDeltaX: 120,
            scrollingDeltaY: 0,
            isDirectionInvertedFromDevice: true,
            hasPreciseScrollingDeltas: true,
            phase: .changed,
            momentumPhase: [],
            timestamp: 1.02
        )
        #expect(!driftAfterVertical)

        // Reset via .ended, then reject leftward swipe
        _ = recognizer.processScroll(
            scrollingDeltaX: 0,
            scrollingDeltaY: 0,
            isDirectionInvertedFromDevice: true,
            hasPreciseScrollingDeltas: true,
            phase: .ended,
            momentumPhase: [],
            timestamp: 1.1
        )
        let leftSwipe = recognizer.processScroll(
            scrollingDeltaX: -80,
            scrollingDeltaY: 0,
            isDirectionInvertedFromDevice: true,
            hasPreciseScrollingDeltas: true,
            phase: .began,
            momentumPhase: [],
            timestamp: 2.0
        )
        #expect(!leftSwipe)

        // Reject momentum phase
        let momentum = recognizer.processScroll(
            scrollingDeltaX: 100,
            scrollingDeltaY: 0,
            isDirectionInvertedFromDevice: true,
            hasPreciseScrollingDeltas: true,
            phase: [],
            momentumPhase: .changed,
            timestamp: 3.0
        )
        #expect(!momentum)

        // Reject discrete mouse wheel
        let mouseWheel = recognizer.processScroll(
            scrollingDeltaX: 100,
            scrollingDeltaY: 0,
            isDirectionInvertedFromDevice: true,
            hasPreciseScrollingDeltas: false,
            phase: .began,
            momentumPhase: [],
            timestamp: 4.0
        )
        #expect(!mouseWheel)
    }

    @Test("Supports legacy 3-finger swipe right and ignores swipe left or rapid repeat")
    func threeFingerSwipeRight() {
        var recognizer = TrackpadBackGestureRecognizer(cooldownInterval: 0.25)

        let left = recognizer.processThreeFingerSwipe(deltaX: 1.0, timestamp: 1.0)
        #expect(!left)

        let right = recognizer.processThreeFingerSwipe(deltaX: -1.0, timestamp: 1.0)
        #expect(right)

        let bounce = recognizer.processThreeFingerSwipe(deltaX: -1.0, timestamp: 1.1)
        #expect(!bounce)

        let secondRight = recognizer.processThreeFingerSwipe(deltaX: -1.0, timestamp: 1.5)
        #expect(secondRight)
    }
}
