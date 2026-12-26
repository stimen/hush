import CoreGraphics
import QuartzCore
import SwiftUI

/// Single-layer 4×4 `MeshGradient` dense-gas backdrop for Focus Mode.
/// - Zero concentric rings, zero `.blur()` offscreen passes, capped at 30 fps.
/// - 16 bicubic Metal mesh control points drift slowly over 20–30s (spreading & condensing),
///   keeping the 4 corners pinned and edge points constrained to viewport borders.
/// - Cover clicks inject continuous density directly into the mesh points & colors
///   (diffusing from center points to outer points over ~600–900ms, never restarting earlier waves,
///   with a soft asymptotic ceiling `<= 1.0`).
/// - Subtle mouse parallax shifts inner mesh points slightly (read from non-observable `FocusParallaxSignal`,
///   zero SwiftUI view rebuilds on mouse move, never wakes Idle Fade).
/// - 256×256 RGB TPDF dark-zone dithering breaks up P3 dark-blue banding (e.g. M83 covers).
/// - Freezes smoothly over 400ms on pause; completely static under `accessibilityReduceMotion`.
@MainActor
public struct AmbientGradientView: View {
    public let palette: AmbientPalette
    public let isPlaying: Bool
    public let pulseToken: Int
    public let parallaxSource: FocusParallaxSignal

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phaseController = AmbientPhaseController()
    @State private var gasMedium = AmbientGasMedium()
    @State private var paletteInterpolator = AmbientPaletteInterpolator()
    @State private var isDecelerating: Bool = false
    @State private var isPulseRunning: Bool = false
    @State private var pauseStopTask: Task<Void, Never>?
    @State private var pulseStopTask: Task<Void, Never>?

    public init(
        palette: AmbientPalette,
        isPlaying: Bool,
        pulseToken: Int = 0,
        parallaxSource: FocusParallaxSignal = FocusParallaxSignal()
    ) {
        self.palette = palette
        self.isPlaying = isPlaying
        self.pulseToken = pulseToken
        self.parallaxSource = parallaxSource
    }

    public var body: some View {
        let shouldTick = (!reduceMotion && (isPlaying || isDecelerating))
            || isPulseRunning
            || paletteInterpolator.isAnimating

        ZStack {
            HushColors.bgCanvas

            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldTick)) { timeline in
                let tickNow = timeline.date.timeIntervalSinceReferenceDate
                let phase = reduceMotion
                    ? phaseController.currentPhase
                    : phaseController.advance(to: tickNow, isDriftRunning: isPlaying || isDecelerating)
                let mediumState = gasMedium.advance(to: tickNow)
                let livePalette = paletteInterpolator.resolvedPalette(at: tickNow, target: palette)
                let parallax = parallaxSource.sampleMesh(
                    at: tickNow,
                    enabled: isPlaying && !reduceMotion
                )

                let meshFrame = AmbientGasMeshBuilder.build(
                    phase: phase,
                    palette: livePalette,
                    medium: mediumState,
                    parallax: parallax,
                    reduceMotion: reduceMotion
                )

                MeshGradient(
                    width: 4,
                    height: 4,
                    points: meshFrame.points,
                    colors: meshFrame.colors,
                    background: HushColors.bgCanvas,
                    smoothsColors: true,
                    colorSpace: .perceptual
                )
            }

            // Dual-layer RGB TPDF dithering: breaks up dark-blue / dark-slate quantization
            // strongly in dark zones on wide-gamut P3 screens without visible grain texture.
            if let ditherTile = Self.tpdfDitherTileImage {
                Image(decorative: ditherTile, scale: 1.0)
                    .resizable(resizingMode: .tile)
                    .blendMode(.softLight)
                    .opacity(0.09)
                    .allowsHitTesting(false)

                Image(decorative: ditherTile, scale: 1.0)
                    .resizable(resizingMode: .tile)
                    .blendMode(.plusLighter)
                    .opacity(0.028)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            let now = Date.timeIntervalSinceReferenceDate
            phaseController.configureInitial(isPlaying: isPlaying, now: now)
            paletteInterpolator.snap(to: palette, at: now)
            isDecelerating = false
        }
        .onChange(of: palette) { _, newPalette in
            let duration = reduceMotion
                ? HushMotion.reduceMotionGradient
                : HushMotion.gradientTransition
            paletteInterpolator.transition(to: newPalette, at: Date.timeIntervalSinceReferenceDate, duration: duration)
            keepTimelineAwake(for: duration + 0.08)
        }
        .onChange(of: isPlaying) { _, playing in
            handlePlaybackChange(playing: playing)
        }
        .onChange(of: pulseToken) { _, _ in
            injectRhythmDensity()
        }
        .onChange(of: reduceMotion) { _, isReduced in
            if isReduced {
                pauseStopTask?.cancel()
                pauseStopTask = nil
                isDecelerating = false
                phaseController.freeze()
            } else {
                phaseController.configureInitial(isPlaying: isPlaying, now: Date.timeIntervalSinceReferenceDate)
                isDecelerating = false
            }
        }
        .onDisappear {
            pauseStopTask?.cancel()
            pauseStopTask = nil
            pulseStopTask?.cancel()
            pulseStopTask = nil
        }
    }

    // MARK: - Playback, Pulse & Palette Lifecycle

    private func handlePlaybackChange(playing: Bool) {
        pauseStopTask?.cancel()
        pauseStopTask = nil

        guard !reduceMotion else {
            isDecelerating = false
            phaseController.freeze()
            return
        }

        let now = Date.timeIntervalSinceReferenceDate
        phaseController.setPlaying(playing, now: now)

        if playing {
            isDecelerating = false
        } else {
            isDecelerating = true
            pauseStopTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(HushMotion.gradientPauseStop))
                guard !Task.isCancelled else { return }
                isDecelerating = false
                phaseController.freeze()
                pauseStopTask = nil
            }
        }
    }

    private func injectRhythmDensity() {
        let now = Date.timeIntervalSinceReferenceDate
        gasMedium.injectTap(at: now, reduceMotion: reduceMotion)
        keepTimelineAwake(for: reduceMotion ? 0.50 : 1.05)
    }

    private func keepTimelineAwake(for duration: TimeInterval) {
        isPulseRunning = true
        pulseStopTask?.cancel()
        pulseStopTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            let now = Date.timeIntervalSinceReferenceDate
            if !gasMedium.isActive(at: now) && !paletteInterpolator.isAnimating {
                isPulseRunning = false
            }
            pulseStopTask = nil
        }
    }

    // MARK: - 256×256 RGB Triangular-PDF (TPDF) Dithering Tile (Generated Once)

    private static let tpdfDitherTileImage: CGImage? = {
        let size = 256
        var bytes = [UInt8](repeating: 0, count: size * size * 4)

        var state: UInt64 = 0x4855_5348_5033_4449
        for pixel in 0..<(size * size) {
            let base = pixel * 4
            let r = (UInt16(nextByte(&state)) + UInt16(nextByte(&state))) >> 1
            let g = (UInt16(nextByte(&state)) + UInt16(nextByte(&state))) >> 1
            let b = (UInt16(nextByte(&state)) + UInt16(nextByte(&state))) >> 1
            bytes[base] = UInt8(r)
            bytes[base + 1] = UInt8(g)
            bytes[base + 2] = UInt8(b)
            bytes[base + 3] = 255
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else {
            return nil
        }
        return CGImage(
            width: size,
            height: size,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }()

    private static func nextByte(_ state: inout UInt64) -> UInt8 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return UInt8(truncatingIfNeeded: z >> 24)
    }
}

// MARK: - 4×4 Mesh Gradient Builder (Pure & Testable)

internal struct AmbientGasMeshFrame {
    let points: [SIMD2<Float>]
    let colors: [Color]
}

internal enum AmbientGasMeshBuilder {
    /// Generates 16 bicubic control points and 16 clamped palette colors for a 4×4 `MeshGradient`:
    /// - 4 corners pinned strictly to `(0,0)`, `(1,0)`, `(0,1)`, `(1,1)`
    /// - 8 edge points slide gently along the viewport boundary only
    /// - 4 interior points drift slowly over 20–30s (spreading & condensing) + shift outward on rhythm tap
    static func build(
        phase: TimeInterval,
        palette: AmbientPalette,
        medium: AmbientGasState,
        parallax: MeshParallaxSample,
        reduceMotion: Bool
    ) -> AmbientGasMeshFrame {
        // Slow 20–30s non-circular spreading & condensing drift (2*pi / 20..30s ≈ 0.21..0.31 rad/s).
        let w1 = reduceMotion ? 0.0 : sin(phase * 0.24)
        let w2 = reduceMotion ? 0.0 : cos(phase * 0.21 + 1.3)
        let w3 = reduceMotion ? 0.0 : sin(phase * 0.28 + 2.6)
        let w4 = reduceMotion ? 0.0 : cos(phase * 0.19 + 4.1)

        let inner = medium.innerDensity
        let outer = medium.outerDensity
        let bias = medium.biasAngle

        // Subtle boundary edge drift (strictly clamped within [0.18, 0.82] so patches never fold).
        let topLeftX = clampF(0.32 + w1 * 0.09 + parallax.edge.x * 0.6 + outer * cos(bias) * 0.04, 0.18, 0.48)
        let topRightX = clampF(0.68 + w2 * 0.09 + parallax.edge.x * 0.6 + outer * sin(bias) * 0.04, 0.52, 0.82)
        let botLeftX = clampF(0.33 + w3 * 0.09 + parallax.edge.x * 0.6 - outer * sin(bias) * 0.04, 0.18, 0.48)
        let botRightX = clampF(0.67 + w4 * 0.09 + parallax.edge.x * 0.6 - outer * cos(bias) * 0.04, 0.52, 0.82)

        let leftTopY = clampF(0.32 + w2 * 0.09 + parallax.edge.y * 0.6 - outer * sin(bias) * 0.04, 0.18, 0.48)
        let leftBotY = clampF(0.68 + w4 * 0.09 + parallax.edge.y * 0.6 + outer * cos(bias) * 0.04, 0.52, 0.82)
        let rightTopY = clampF(0.33 + w3 * 0.09 + parallax.edge.y * 0.6 + outer * cos(bias) * 0.04, 0.18, 0.48)
        let rightBotY = clampF(0.67 + w1 * 0.09 + parallax.edge.y * 0.6 - outer * sin(bias) * 0.04, 0.52, 0.82)

        // 4 interior control points hugging around the cover center (0.5, 0.46):
        // On rhythm tap, inner points gently push outward away from the cover with uneven sector bias,
        // creating organic local condensation & spreading inside the gas mesh without rings.
        let pushMag = reduceMotion ? 0.0 : inner * 0.065
        let sector00 = 0.75 + 0.25 * cos(bias + 0.0)
        let sector10 = 0.75 + 0.25 * cos(bias + 1.57)
        let sector01 = 0.75 + 0.25 * cos(bias + 3.14)
        let sector11 = 0.75 + 0.25 * cos(bias + 4.71)

        let i00 = SIMD2<Float>(
            clampF(0.33 + w1 * 0.10 + w4 * 0.04 + parallax.inner.x - pushMag * sector00, 0.16, 0.48),
            clampF(0.32 + w2 * 0.10 + w3 * 0.04 + parallax.inner.y - pushMag * sector00, 0.16, 0.47)
        )
        let i10 = SIMD2<Float>(
            clampF(0.67 + w3 * 0.10 - w1 * 0.04 + parallax.inner.x + pushMag * sector10, 0.52, 0.84),
            clampF(0.33 + w4 * 0.10 - w2 * 0.04 + parallax.inner.y - pushMag * sector10, 0.16, 0.47)
        )
        let i01 = SIMD2<Float>(
            clampF(0.34 + w2 * 0.10 - w3 * 0.04 + parallax.inner.x - pushMag * sector01, 0.16, 0.48),
            clampF(0.66 + w1 * 0.10 + w4 * 0.04 + parallax.inner.y + pushMag * sector01, 0.53, 0.84)
        )
        let i11 = SIMD2<Float>(
            clampF(0.66 + w4 * 0.10 + w2 * 0.04 + parallax.inner.x + pushMag * sector11, 0.52, 0.84),
            clampF(0.67 + w3 * 0.10 - w1 * 0.04 + parallax.inner.y + pushMag * sector11, 0.53, 0.84)
        )

        let points: [SIMD2<Float>] = [
            // Row 0 (top boundary)
            SIMD2(0.0, 0.0), SIMD2(topLeftX, 0.0), SIMD2(topRightX, 0.0), SIMD2(1.0, 0.0),
            // Row 1 (upper interior)
            SIMD2(0.0, leftTopY), i00, i10, SIMD2(1.0, rightTopY),
            // Row 2 (lower interior)
            SIMD2(0.0, leftBotY), i01, i11, SIMD2(1.0, rightBotY),
            // Row 3 (bottom boundary)
            SIMD2(0.0, 1.0), SIMD2(botLeftX, 1.0), SIMD2(botRightX, 1.0), SIMD2(1.0, 1.0)
        ]

        // Clamped Quiet Room palette tones across the 16 mesh vertices:
        // Corners stay deep & grounding; interior vertices carry richer cover hues that condense/brighten
        // smoothly on rhythm tap and diffuse into the edge vertices (saturation strictly <= 0.35).
        let cornerL = 0.085 + outer * 0.030
        let edgeL = 0.125 + outer * 0.065
        let innerBaseL = 0.175 + inner * 0.095 + outer * 0.035

        let c00 = palette.tertiary.glassTintColor(lightness: cornerL, saturationScale: 0.78)
        let c10 = palette.primary.glassTintColor(lightness: edgeL + w1 * 0.014, saturationScale: 0.90)
        let c20 = palette.secondary.glassTintColor(lightness: edgeL - w2 * 0.012, saturationScale: 0.88)
        let c30 = palette.primary.glassTintColor(lightness: cornerL, saturationScale: 0.75)

        let c01 = palette.secondary.glassTintColor(lightness: edgeL + w2 * 0.012, saturationScale: 0.88)
        let c11 = palette.primary.glassTintColor(lightness: innerBaseL + w1 * 0.020 + inner * sector00 * 0.03, saturationScale: 1.0)
        let c21 = palette.secondary.glassTintColor(lightness: innerBaseL + w3 * 0.020 + inner * sector10 * 0.03, saturationScale: 0.98)
        let c31 = palette.tertiary.glassTintColor(lightness: edgeL - w3 * 0.012, saturationScale: 0.86)

        let c02 = palette.primary.glassTintColor(lightness: edgeL - w4 * 0.012, saturationScale: 0.86)
        let c12 = palette.tertiary.glassTintColor(lightness: innerBaseL + w2 * 0.018 + inner * sector01 * 0.03, saturationScale: 0.96)
        let c22 = palette.primary.glassTintColor(lightness: innerBaseL + w4 * 0.018 + inner * sector11 * 0.03, saturationScale: 0.98)
        let c32 = palette.secondary.glassTintColor(lightness: edgeL + w1 * 0.012, saturationScale: 0.88)

        let c03 = palette.secondary.glassTintColor(lightness: cornerL, saturationScale: 0.75)
        let c13 = palette.tertiary.glassTintColor(lightness: edgeL + w3 * 0.012, saturationScale: 0.86)
        let c23 = palette.primary.glassTintColor(lightness: edgeL - w4 * 0.012, saturationScale: 0.88)
        let c33 = palette.tertiary.glassTintColor(lightness: cornerL, saturationScale: 0.76)

        let colors: [Color] = [
            c00, c10, c20, c30,
            c01, c11, c21, c31,
            c02, c12, c22, c32,
            c03, c13, c23, c33
        ]

        return AmbientGasMeshFrame(points: points, colors: colors)
    }

    private static func clampF(_ value: Double, _ low: Float, _ high: Float) -> Float {
        min(max(Float(value), low), high)
    }
}

// MARK: - Zero-Rebuild Parallax Signal (Feeds Mesh & Cover Smoothly)

public struct MeshParallaxSample: Sendable {
    public let inner: CGPoint
    public let edge: CGPoint

    public static let zero = MeshParallaxSample(inner: .zero, edge: .zero)
}

/// Non-observable pointer signal updated directly from `NSEvent` without triggering
/// SwiftUI view-tree rebuilds on every mouse pixel. Never wakes Idle Fade.
@MainActor
public final class FocusParallaxSignal {
    private var target: CGPoint = .zero
    private var innerCurrent: CGPoint = .zero
    private var edgeCurrent: CGPoint = .zero
    private var lastSampleTimestamp: TimeInterval?

    public init() {}

    public func updateTarget(_ normalized: CGPoint) {
        target = CGPoint(
            x: min(max(normalized.x, -1.0), 1.0),
            y: min(max(normalized.y, -1.0), 1.0)
        )
    }

    public func currentTarget() -> CGPoint {
        target
    }

    public func sampleMesh(at now: TimeInterval, enabled: Bool) -> MeshParallaxSample {
        let dt: Double
        if let last = lastSampleTimestamp {
            dt = max(0.0, min(0.08, now - last))
        } else {
            dt = 1.0 / 30.0
        }
        lastSampleTimestamp = now

        let goal = enabled ? target : .zero

        // Slow, quiet damping so the mesh gas lags softly behind the foreground cover.
        innerCurrent = damp(current: innerCurrent, target: goal, dt: dt, tau: 0.55)
        edgeCurrent = damp(current: edgeCurrent, target: goal, dt: dt, tau: 0.80)

        return MeshParallaxSample(
            inner: CGPoint(x: innerCurrent.x * 0.032, y: innerCurrent.y * 0.026),
            edge: CGPoint(x: edgeCurrent.x * 0.014, y: edgeCurrent.y * 0.012)
        )
    }

    private func damp(current: CGPoint, target: CGPoint, dt: Double, tau: Double) -> CGPoint {
        let alpha = 1.0 - exp(-dt / max(tau, 0.01))
        return CGPoint(
            x: current.x + (target.x - current.x) * alpha,
            y: current.y + (target.y - current.y) * alpha
        )
    }
}

// MARK: - Continuous Mesh Fluid Medium (600–900ms Outward Diffusion, Zero Restart)

public struct AmbientGasState: Equatable, Sendable {
    public let innerDensity: Double
    public let outerDensity: Double
    public let biasAngle: Double
}

/// 2-stage continuous diffusion medium driving the 4×4 mesh gas:
/// - Cover taps inject density into `innerDensity` (4 center points) without restarting any wave.
/// - `innerDensity` flows outward into `outerDensity` (8 edge + 4 corner points) and decays over ~750–880ms.
/// - Repeated rhythm clicks add smoothly into the current medium with a soft ceiling (`<= 1.0`).
@MainActor
internal final class AmbientGasMedium {
    private var innerDensity: Double = 0.0
    private var outerDensity: Double = 0.0
    private var biasAngle: Double = 0.0
    private var targetBiasAngle: Double = 0.0
    private var lastTimestamp: TimeInterval?
    private var innerTau: Double = 0.22
    private var outerTau: Double = 0.29

    func injectTap(at now: TimeInterval, reduceMotion: Bool = false) {
        _ = advance(to: now)
        innerTau = reduceMotion ? 0.14 : 0.22
        outerTau = reduceMotion ? 0.18 : 0.29

        // Smoothly rotate sector bias without snapping so repeated taps build uneven organic pockets.
        targetBiasAngle += 2.399963229728653

        // Add smoothly into the current medium without ever resetting or snapping downward.
        let headroom = max(0.0, 1.0 - innerDensity)
        innerDensity = min(1.0, innerDensity + headroom * 0.46 + 0.12)
        outerDensity = min(1.0, outerDensity + (1.0 - outerDensity) * 0.10)
        lastTimestamp = now
    }

    @discardableResult
    func advance(to now: TimeInterval) -> AmbientGasState {
        if let last = lastTimestamp {
            let totalDT = max(0.0, min(5.0, now - last))
            let steps = min(90, max(1, Int(ceil(totalDT / (1.0 / 30.0)))))
            let dt = totalDT / Double(steps)

            for _ in 0..<steps {
                let decayInner = exp(-dt / innerTau)
                let decayOuter = exp(-dt / outerTau)
                let outflow = innerDensity * (1.0 - decayInner) * 0.88

                innerDensity *= decayInner
                outerDensity = min(1.0, outerDensity * decayOuter + outflow * (1.0 - outerDensity * 0.35))

                let angleAlpha = 1.0 - exp(-dt / 0.35)
                biasAngle += (targetBiasAngle - biasAngle) * angleAlpha
            }

            if innerDensity < 0.002 { innerDensity = 0.0 }
            if outerDensity < 0.002 { outerDensity = 0.0 }
        }
        lastTimestamp = now
        return AmbientGasState(
            innerDensity: innerDensity,
            outerDensity: outerDensity,
            biasAngle: biasAngle
        )
    }

    func isActive(at now: TimeInterval) -> Bool {
        let state = advance(to: now)
        return state.innerDensity > 0.002 || state.outerDensity > 0.002
    }
}

// MARK: - Smooth Palette Interpolator

@MainActor
private final class AmbientPaletteInterpolator {
    private var startPalette: AmbientPalette = .neutralDark
    private var targetPalette: AmbientPalette = .neutralDark
    private var startTime: TimeInterval = 0
    private var duration: TimeInterval = 0
    private(set) var isAnimating: Bool = false

    func snap(to palette: AmbientPalette, at now: TimeInterval) {
        startPalette = palette
        targetPalette = palette
        startTime = now
        duration = 0
        isAnimating = false
    }

    func transition(to newPalette: AmbientPalette, at now: TimeInterval, duration: TimeInterval) {
        startPalette = resolvedPalette(at: now, target: targetPalette)
        targetPalette = newPalette
        startTime = now
        self.duration = max(0.01, duration)
        isAnimating = startPalette != targetPalette
    }

    func resolvedPalette(at now: TimeInterval, target: AmbientPalette) -> AmbientPalette {
        guard isAnimating, duration > 0 else {
            return target
        }
        let rawT = min(max((now - startTime) / duration, 0.0), 1.0)
        if rawT >= 1.0 {
            isAnimating = false
            startPalette = targetPalette
            return targetPalette
        }
        let t = rawT < 0.5
            ? 4.0 * rawT * rawT * rawT
            : 1.0 - pow(-2.0 * rawT + 2.0, 3.0) / 2.0

        return AmbientPalette(
            primary: lerpNode(startPalette.primary, targetPalette.primary, t: t),
            secondary: lerpNode(startPalette.secondary, targetPalette.secondary, t: t),
            tertiary: lerpNode(startPalette.tertiary, targetPalette.tertiary, t: t)
        )
    }

    private func lerpNode(_ a: AmbientNodeColor, _ b: AmbientNodeColor, t: Double) -> AmbientNodeColor {
        var dh = b.hue - a.hue
        if dh > 0.5 { dh -= 1.0 }
        if dh < -0.5 { dh += 1.0 }
        return AmbientNodeColor(
            hue: a.hue + dh * t,
            saturation: a.saturation + (b.saturation - a.saturation) * t,
            lightness: a.lightness + (b.lightness - a.lightness) * t
        )
    }
}

// MARK: - Continuous Phase Controller (400ms Smooth Pause Deceleration)

@MainActor
private final class AmbientPhaseController {
    private(set) var currentPhase: TimeInterval = 0
    private var lastTimestamp: TimeInterval?

    private var transitionStartTime: TimeInterval = 0
    private var transitionStartVelocity: Double = 0
    private var targetVelocity: Double = 0
    private let transitionDuration: TimeInterval = HushMotion.gradientPauseStop

    func configureInitial(isPlaying: Bool, now: TimeInterval) {
        lastTimestamp = isPlaying ? now : nil
        transitionStartTime = now
        transitionStartVelocity = isPlaying ? 1.0 : 0.0
        targetVelocity = isPlaying ? 1.0 : 0.0
    }

    func setPlaying(_ playing: Bool, now: TimeInterval) {
        _ = advance(to: now, isDriftRunning: true)
        let currentV = velocity(at: now)
        transitionStartTime = now
        transitionStartVelocity = currentV
        targetVelocity = playing ? 1.0 : 0.0
        if lastTimestamp == nil {
            lastTimestamp = now
        }
    }

    func freeze() {
        lastTimestamp = nil
    }

    func advance(to now: TimeInterval, isDriftRunning: Bool) -> TimeInterval {
        guard isDriftRunning else {
            lastTimestamp = nil
            return currentPhase
        }

        if let last = lastTimestamp {
            let dt = max(0.0, min(0.1, now - last))
            let v = velocity(at: now)
            currentPhase += v * dt
        }
        lastTimestamp = now
        return currentPhase
    }

    private func velocity(at now: TimeInterval) -> Double {
        let elapsed = max(0.0, now - transitionStartTime)
        if elapsed >= transitionDuration {
            return targetVelocity
        }
        let u = elapsed / max(transitionDuration, 0.001)
        let eased = 1.0 - (1.0 - u) * (1.0 - u)
        return transitionStartVelocity + (targetVelocity - transitionStartVelocity) * eased
    }
}
