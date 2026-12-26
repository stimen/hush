import AppKit
import SwiftUI

/// Renders the Hush "Quiet Room v2" macOS app icon across all required `.iconset` resolutions
/// using SwiftUI `.continuous` squircles and Quiet Room palette (`#121415`, `#1A1C1E`, `#8EB4D0`, `#ECEEEF`).
struct HushAppIconView: View {
    let canvasSize: CGFloat

    var body: some View {
        // Apple HIG macOS icon proportions: 824×824 squircle inside 1024×1024 canvas (~80.5%)
        let s = canvasSize / 1024.0
        let tileSize = 824.0 * s
        let tileRadius = 186.0 * s
        let tileShape = RoundedRectangle(cornerRadius: tileRadius, style: .continuous)

        let outerFrameSize = 436.0 * s
        let outerFrameRadius = 100.0 * s
        let outerFrameShape = RoundedRectangle(cornerRadius: outerFrameRadius, style: .continuous)

        let innerFrameSize = 184.0 * s
        let innerFrameRadius = 42.0 * s
        let innerFrameShape = RoundedRectangle(cornerRadius: innerFrameRadius, style: .continuous)

        ZStack {
            Color.clear

            ZStack {
                // 1. Matte obsidian-charcoal base (#121415 -> #181B1E)
                LinearGradient(
                    colors: [
                        Color(red: 0.105, green: 0.118, blue: 0.130),
                        Color(red: 0.071, green: 0.078, blue: 0.084)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // 2. Soft Quiet Room atmospheric mist-blue glow (#8EB4D0) radiating subtly from behind the centerpiece
                RadialGradient(
                    stops: [
                        .init(color: Color(red: 0.557, green: 0.706, blue: 0.816).opacity(0.28), location: 0.0),
                        .init(color: Color(red: 0.365, green: 0.502, blue: 0.616).opacity(0.14), location: 0.42),
                        .init(color: Color(red: 0.140, green: 0.180, blue: 0.220).opacity(0.05), location: 0.74),
                        .init(color: .clear, location: 1.0)
                    ],
                    center: UnitPoint(x: 0.50, y: 0.44),
                    startRadius: 0,
                    endRadius: tileSize * 0.56
                )

                // 3. Subtle secondary depth tone in lower-right corner
                RadialGradient(
                    stops: [
                        .init(color: Color(red: 0.420, green: 0.560, blue: 0.680).opacity(0.12), location: 0.0),
                        .init(color: .clear, location: 1.0)
                    ],
                    center: UnitPoint(x: 0.78, y: 0.82),
                    startRadius: 0,
                    endRadius: tileSize * 0.45
                )

                // 4. Centerpiece floating Quiet Room cover/frame (echoes Focus Mode + EmptyLibraryView mark)
                ZStack {
                    outerFrameShape
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.135, green: 0.153, blue: 0.172),
                                    Color(red: 0.088, green: 0.098, blue: 0.110)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: .black.opacity(0.55), radius: 28 * s, x: 0, y: 20 * s)
                        .shadow(color: Color(red: 0.557, green: 0.706, blue: 0.816).opacity(0.14), radius: 34 * s, x: 0, y: 0)

                    // Quiet Liquid Glass perimeter sheen on floating center cover
                    outerFrameShape
                        .strokeBorder(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(0.28), location: 0.0),
                                    .init(color: Color(red: 0.557, green: 0.706, blue: 0.816).opacity(0.24), location: 0.35),
                                    .init(color: Color.white.opacity(0.06), location: 0.75),
                                    .init(color: Color.black.opacity(0.35), location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: max(1.0, 4.0 * s)
                        )

                    // Nested quiet room inner frame (mist-blue -> alabaster highlight)
                    innerFrameShape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.925, green: 0.933, blue: 0.937).opacity(0.92),
                                    Color(red: 0.557, green: 0.706, blue: 0.816).opacity(0.88)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: max(1.25, 16.0 * s)
                        )
                        .frame(width: innerFrameSize, height: innerFrameSize)

                    // Quiet luminous focal dot at center
                    Circle()
                        .fill(Color(red: 0.557, green: 0.706, blue: 0.816))
                        .frame(width: max(2.0, 38.0 * s), height: max(2.0, 38.0 * s))
                        .shadow(color: Color(red: 0.557, green: 0.706, blue: 0.816).opacity(0.65), radius: 14 * s, x: 0, y: 0)
                }
                .frame(width: outerFrameSize, height: outerFrameSize)
            }
            .frame(width: tileSize, height: tileSize)
            .clipShape(tileShape)
            .overlay {
                // Outer macOS tile Liquid Glass rim
                tileShape
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(0.24), location: 0.0),
                                .init(color: Color(red: 0.557, green: 0.706, blue: 0.816).opacity(0.18), location: 0.30),
                                .init(color: Color.white.opacity(0.05), location: 0.70),
                                .init(color: Color.black.opacity(0.40), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: max(1.0, 3.0 * s)
                    )
            }
            .shadow(color: .black.opacity(0.42), radius: 22 * s, x: 0, y: 16 * s)
            .shadow(color: .black.opacity(0.22), radius: 6 * s, x: 0, y: 4 * s)
        }
        .frame(width: canvasSize, height: canvasSize)
    }
}

@MainActor
func renderIcon(size: Int, to url: URL) throws {
    let view = HushAppIconView(canvasSize: CGFloat(size))
    let renderer = ImageRenderer(content: view)
    renderer.scale = 1.0
    renderer.proposedSize = ProposedViewSize(width: CGFloat(size), height: CGFloat(size))

    guard let cgImage = renderer.cgImage else {
        fatalError("Failed to render CGImage at size \(size)")
    }

    let rep = NSBitmapImageRep(cgImage: cgImage)
    rep.size = NSSize(width: size, height: size)
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG at size \(size)")
    }
    try pngData.write(to: url, options: .atomic)
}

@main
struct GenerateIconCLI {
    static func main() throws {
        let args = CommandLine.arguments
        let outDir = args.count > 1 ? args[1] : "Resources/AppIcon.iconset"
        let outURL = URL(fileURLWithPath: outDir, isDirectory: true)
        try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let entries: [(name: String, pixels: Int)] = [
            ("icon_16x16.png", 16),
            ("icon_16x16@2x.png", 32),
            ("icon_32x32.png", 32),
            ("icon_32x32@2x.png", 64),
            ("icon_128x128.png", 128),
            ("icon_128x128@2x.png", 256),
            ("icon_256x256.png", 256),
            ("icon_256x256@2x.png", 512),
            ("icon_512x512.png", 512),
            ("icon_512x512@2x.png", 1024)
        ]

        for entry in entries {
            try renderIcon(size: entry.pixels, to: outURL.appendingPathComponent(entry.name))
        }
        print("Generated \(entries.count) iconset PNGs in \(outURL.path)")
    }
}
