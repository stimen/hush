import AppKit
import CoreGraphics
import SwiftUI

/// A single atmospheric radial-gradient node color constrained to Quiet Room v2
/// saturation (`0...0.35`) and dark-theme lightness (`0.08...0.18`) bounds.
public struct AmbientNodeColor: Equatable, Sendable {
    public let hue: Double
    public let saturation: Double
    public let lightness: Double

    public init(hue: Double, saturation: Double, lightness: Double) {
        self.hue = Self.normalizedHue(hue)
        self.saturation = min(max(saturation.isFinite ? saturation : 0.0, 0.0), 0.35)
        self.lightness = min(max(lightness.isFinite ? lightness : 0.12, 0.08), 0.18)
    }

    /// Converts the clamped HSL values into an sRGB SwiftUI `Color`.
    public var color: Color {
        Self.hslToColor(h: hue, s: saturation, l: lightness)
    }

    /// Quiet frosted-glass reflection tone derived from this node's hue and clamped saturation,
    /// keeping perimeter highlights serene (no harsh RGB or neon bloom).
    public func glassTintColor(
        lightness targetLightness: Double,
        saturationScale: Double = 0.85
    ) -> Color {
        let clampedL = min(max(targetLightness.isFinite ? targetLightness : 0.56, 0.08), 0.78)
        let clampedS = min(max(saturation * saturationScale, 0.0), 0.30)
        return Self.hslToColor(h: hue, s: clampedS, l: clampedL)
    }

    private static func hslToColor(h: Double, s: Double, l: Double) -> Color {
        if s <= 0.0001 {
            return Color(.sRGB, red: l, green: l, blue: l, opacity: 1.0)
        }

        let q = l < 0.5 ? l * (1.0 + s) : l + s - (l * s)
        let p = 2.0 * l - q

        let r = Self.hueToRGB(p: p, q: q, t: h + (1.0 / 3.0))
        let g = Self.hueToRGB(p: p, q: q, t: h)
        let b = Self.hueToRGB(p: p, q: q, t: h - (1.0 / 3.0))

        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }

    /// Converts normalized sRGB components `(0...1)` to HSL and clamps
    /// saturation to `0...0.35` and lightness to `0.08...0.18`.
    public static func clamped(r: Double, g: Double, b: Double) -> AmbientNodeColor {
        let cr = min(max(r.isFinite ? r : 0.0, 0.0), 1.0)
        let cg = min(max(g.isFinite ? g : 0.0, 0.0), 1.0)
        let cb = min(max(b.isFinite ? b : 0.0, 0.0), 1.0)

        let maxC = max(cr, max(cg, cb))
        let minC = min(cr, min(cg, cb))
        let delta = maxC - minC

        let l = (maxC + minC) * 0.5
        let h: Double
        let s: Double

        if delta < 1e-6 {
            h = 0.0
            s = 0.0
        } else {
            let denom = l > 0.5 ? (2.0 - maxC - minC) : (maxC + minC)
            s = denom > 1e-6 ? (delta / denom) : 0.0

            if maxC == cr {
                h = (((cg - cb) / delta) + (cg < cb ? 6.0 : 0.0)) / 6.0
            } else if maxC == cg {
                h = (((cb - cr) / delta) + 2.0) / 6.0
            } else {
                h = (((cr - cg) / delta) + 4.0) / 6.0
            }
        }

        return AmbientNodeColor(
            hue: h,
            saturation: min(max(s, 0.0), 0.35),
            lightness: min(max(l, 0.08), 0.18)
        )
    }

    private static func normalizedHue(_ value: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        let mod = value.truncatingRemainder(dividingBy: 1.0)
        return mod < 0.0 ? mod + 1.0 : mod
    }

    private static func hueToRGB(p: Double, q: Double, t: Double) -> Double {
        var wrapped = t
        if wrapped < 0.0 { wrapped += 1.0 }
        if wrapped > 1.0 { wrapped -= 1.0 }

        if wrapped < (1.0 / 6.0) {
            return p + (q - p) * 6.0 * wrapped
        }
        if wrapped < 0.5 {
            return q
        }
        if wrapped < (2.0 / 3.0) {
            return p + (q - p) * ((2.0 / 3.0) - wrapped) * 6.0
        }
        return p
    }
}

/// Three-node atmospheric background palette derived from album artwork.
public struct AmbientPalette: Equatable, Sendable {
    public let primary: AmbientNodeColor
    public let secondary: AmbientNodeColor
    public let tertiary: AmbientNodeColor

    public init(
        primary: AmbientNodeColor,
        secondary: AmbientNodeColor,
        tertiary: AmbientNodeColor
    ) {
        self.primary = primary
        self.secondary = secondary
        self.tertiary = tertiary
    }

    /// Calm dark slate atmospheric default when no artwork is present.
    public static let neutralDark = AmbientPalette(
        primary: AmbientNodeColor(hue: 0.57, saturation: 0.16, lightness: 0.13),
        secondary: AmbientNodeColor(hue: 0.61, saturation: 0.12, lightness: 0.10),
        tertiary: AmbientNodeColor(hue: 0.53, saturation: 0.10, lightness: 0.12)
    )
}

/// Extracts a calm, 3-node atmospheric `AmbientPalette` from album cover art.
public enum ArtworkPaletteExtractor {
    private static let sampleDimension = 32

    private struct RGBSample {
        var r: Double = 0
        var g: Double = 0
        var b: Double = 0
        var weight: Double = 0

        var meanRGB: (r: Double, g: Double, b: Double) {
            guard weight > 0 else { return (0.08, 0.09, 0.10) }
            return (r / weight, g / weight, b / weight)
        }
    }

    /// Extracts 3 distinct regional/weighted dominant colors from an `NSImage`,
    /// clamped to Quiet Room v2 ambient bounds.
    public static func extractPalette(from image: NSImage) -> AmbientPalette {
        var proposedRect = NSRect(
            x: 0,
            y: 0,
            width: max(1, image.size.width),
            height: max(1, image.size.height)
        )
        if let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) {
            return extractPalette(from: cgImage)
        }

        // Fallback for non-CGImage-backed representations.
        let size = sampleDimension
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        guard let context = CGContext(
            data: &pixels,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return .neutralDark
        }

        NSGraphicsContext.saveGraphicsState()
        let nsContext = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.current = nsContext
        image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()

        return extractPalette(fromPixels: pixels, width: size, height: size)
    }

    /// `Sendable`-friendly extraction entry point operating directly on a `CGImage`.
    public static func extractPalette(from cgImage: CGImage) -> AmbientPalette {
        let size = sampleDimension
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: size * size * 4)

        guard let context = CGContext(
            data: &pixels,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return .neutralDark
        }

        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        return extractPalette(fromPixels: pixels, width: size, height: size)
    }

    // MARK: - Private Extraction

    private static func extractPalette(fromPixels pixels: [UInt8], width: Int, height: Int) -> AmbientPalette {
        // 12 hue buckets x 3 lightness bands = 36 chromatic buckets + 1 neutral bucket.
        let hueBuckets = 12
        let lightnessBands = 3
        let neutralBucketIndex = hueBuckets * lightnessBands
        var buckets = [RGBSample](repeating: RGBSample(), count: neutralBucketIndex + 1)

        // 3 spatial regions as fallbacks for monochromatic or uniform covers:
        // 0: upper-left, 1: upper-right, 2: lower-half
        var regions = [RGBSample](repeating: RGBSample(), count: 3)
        var overall = RGBSample()

        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let a = Double(pixels[offset + 3]) / 255.0
                if a < 0.12 { continue }

                // Un-premultiply sRGB channels.
                let r = min(max((Double(pixels[offset]) / 255.0) / a, 0.0), 1.0)
                let g = min(max((Double(pixels[offset + 1]) / 255.0) / a, 0.0), 1.0)
                let b = min(max((Double(pixels[offset + 2]) / 255.0) / a, 0.0), 1.0)

                let maxC = max(r, max(g, b))
                let minC = min(r, min(g, b))
                let chroma = maxC - minC
                let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b

                // Favor expressive chromatic pixels while keeping extreme blacks/whites bounded.
                var weight = (0.35 + chroma * 1.45) * a
                if luminance > 0.94 || luminance < 0.06 {
                    weight *= 0.6
                }

                overall.r += r * weight
                overall.g += g * weight
                overall.b += b * weight
                overall.weight += weight

                let regionIndex: Int
                if y < height / 2 {
                    regionIndex = x < width / 2 ? 0 : 1
                } else {
                    regionIndex = 2
                }
                regions[regionIndex].r += r * weight
                regions[regionIndex].g += g * weight
                regions[regionIndex].b += b * weight
                regions[regionIndex].weight += weight

                let bucketIndex: Int
                if chroma < 0.08 {
                    bucketIndex = neutralBucketIndex
                } else {
                    let hue = rgbHue(r: r, g: g, b: b, maxC: maxC, delta: chroma)
                    let hBin = min(hueBuckets - 1, max(0, Int(hue * Double(hueBuckets))))
                    let lBand: Int
                    if luminance < 0.33 {
                        lBand = 0
                    } else if luminance < 0.66 {
                        lBand = 1
                    } else {
                        lBand = 2
                    }
                    bucketIndex = hBin * lightnessBands + lBand
                }

                buckets[bucketIndex].r += r * weight
                buckets[bucketIndex].g += g * weight
                buckets[bucketIndex].b += b * weight
                buckets[bucketIndex].weight += weight
            }
        }

        guard overall.weight > 0 else {
            return .neutralDark
        }

        let sortedBuckets = buckets
            .filter { $0.weight > 0 }
            .sorted { $0.weight > $1.weight }

        var chosenRGB: [(r: Double, g: Double, b: Double)] = []
        let minimumSquaredDistance = 0.035

        for bucket in sortedBuckets {
            let candidate = bucket.meanRGB
            let isDistinct = chosenRGB.allSatisfy { existing in
                squaredRGBDistance(existing, candidate) >= minimumSquaredDistance
            }
            if isDistinct {
                chosenRGB.append(candidate)
                if chosenRGB.count == 3 { break }
            }
        }

        // Fill remaining slots from regional averages if fewer than 3 distinct buckets exist.
        if chosenRGB.count < 3 {
            let sortedRegions = regions
                .filter { $0.weight > 0 }
                .sorted { $0.weight > $1.weight }

            for region in sortedRegions where chosenRGB.count < 3 {
                let candidate = region.meanRGB
                let isDistinct = chosenRGB.allSatisfy { existing in
                    squaredRGBDistance(existing, candidate) >= 0.012
                }
                if isDistinct {
                    chosenRGB.append(candidate)
                }
            }
        }

        let fallbackMean = overall.meanRGB
        while chosenRGB.count < 3 {
            chosenRGB.append(fallbackMean)
        }

        return AmbientPalette(
            primary: AmbientNodeColor.clamped(r: chosenRGB[0].r, g: chosenRGB[0].g, b: chosenRGB[0].b),
            secondary: AmbientNodeColor.clamped(r: chosenRGB[1].r, g: chosenRGB[1].g, b: chosenRGB[1].b),
            tertiary: AmbientNodeColor.clamped(r: chosenRGB[2].r, g: chosenRGB[2].g, b: chosenRGB[2].b)
        )
    }

    private static func rgbHue(r: Double, g: Double, b: Double, maxC: Double, delta: Double) -> Double {
        let hue: Double
        if maxC == r {
            hue = (((g - b) / delta) + (g < b ? 6.0 : 0.0)) / 6.0
        } else if maxC == g {
            hue = (((b - r) / delta) + 2.0) / 6.0
        } else {
            hue = (((r - g) / delta) + 4.0) / 6.0
        }
        let mod = hue.truncatingRemainder(dividingBy: 1.0)
        return mod < 0 ? mod + 1.0 : mod
    }

    private static func squaredRGBDistance(
        _ lhs: (r: Double, g: Double, b: Double),
        _ rhs: (r: Double, g: Double, b: Double)
    ) -> Double {
        let dr = lhs.r - rhs.r
        let dg = lhs.g - rhs.g
        let db = lhs.b - rhs.b
        return dr * dr + dg * dg + db * db
    }
}
