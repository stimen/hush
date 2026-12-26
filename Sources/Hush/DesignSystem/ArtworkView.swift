import AppKit
import SwiftUI

/// Explicit artwork size tiers matching Quiet Room v2 continuous squircle radii.
public enum ArtworkSizeTier: Sendable, CaseIterable {
    /// Mini-player, Queue, and list thumbnails (36–52pt -> 6pt).
    case mini
    /// Library album grid cards (160–224pt -> 8pt).
    case grid
    /// Album Page hero artwork (240–280pt -> 10pt).
    case detail
    /// Focus Mode centerpiece artwork (> 280pt -> 12pt).
    case focus

    public var cornerRadius: CGFloat {
        switch self {
        case .mini: return 6
        case .grid: return 8
        case .detail: return 10
        case .focus: return 12
        }
    }
}

/// Proportional Apple `.continuous` squircle corner radius calculation for album artwork.
public enum ArtworkRadius {
    /// Computes the exact squircle corner radius for a square artwork dimension in points.
    public static func radius(for size: CGFloat) -> CGFloat {
        switch size {
        case ...52:
            return 6
        case ...224:
            return 8
        case ...280:
            return 10
        default:
            return 12
        }
    }

    /// Returns the corner radius for an explicit `ArtworkSizeTier`.
    public static func radius(for tier: ArtworkSizeTier) -> CGFloat {
        tier.cornerRadius
    }
}

/// Two-layer dark shadows specified for Quiet Room v2 artwork surfaces.
public enum ArtworkShadowStyle: Sendable {
    case none
    case grid
    case focus
}

private struct ArtworkShadowModifier: ViewModifier {
    let style: ArtworkShadowStyle

    func body(content: Content) -> some View {
        switch style {
        case .none:
            content
        case .grid:
            content
                .shadow(color: .black.opacity(0.35), radius: 3, x: 0, y: 2)
                .shadow(color: .black.opacity(0.48), radius: 12, x: 0, y: 8)
        case .focus:
            content
                .shadow(color: .black.opacity(0.45), radius: 10, x: 0, y: 8)
                .shadow(color: .black.opacity(0.72), radius: 28, x: 0, y: 24)
        }
    }
}

/// Quiet Room v2 canonical artwork container:
/// - Strict 1:1 aspect ratio with cover crop (no white passepartout frame)
/// - Apple `.continuous` squircle clipping
/// - 1px inner hairline border (`HushColors.borderHairline`) so dark covers stay distinct
/// - Quiet placeholder without shimmer
/// - Optional 140ms easeOut fade-in for newly decoded artwork (0ms for RAM-cached images)
@MainActor
public struct ArtworkView: View {
    public let image: NSImage?
    public let size: CGFloat?
    public let cornerRadius: CGFloat
    public let shadow: ArtworkShadowStyle
    public let animateAppearance: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isImageVisible: Bool = false

    public init(
        image: NSImage?,
        size: CGFloat? = nil,
        cornerRadius: CGFloat? = nil,
        shadow: ArtworkShadowStyle = .none,
        animateAppearance: Bool = false
    ) {
        self.image = image
        self.size = size
        self.cornerRadius = cornerRadius ?? ArtworkRadius.radius(for: size ?? 200)
        self.shadow = shadow
        self.animateAppearance = animateAppearance
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        squareContainer
            .overlay {
                placeholderLayer
            }
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .opacity(resolvedImageOpacity)
                }
            }
            .clipShape(shape)
            .overlay {
                shape
                    .strokeBorder(HushColors.borderHairline, lineWidth: 1)
            }
            .contentShape(shape)
            .modifier(ArtworkShadowModifier(style: shadow))
            .onAppear {
                updateImageVisibility(hasImage: image != nil, animated: animateAppearance)
            }
            .onChange(of: image.map { ObjectIdentifier($0) }) { _, newIdentifier in
                updateImageVisibility(hasImage: newIdentifier != nil, animated: animateAppearance)
            }
    }

    @ViewBuilder
    private var squareContainer: some View {
        if let size {
            Color.clear
                .frame(width: size, height: size)
        } else {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
        }
    }

    private var placeholderLayer: some View {
        ZStack {
            HushColors.artworkPlaceholder
            Image(systemName: "opticaldisc")
                .font(.system(size: placeholderIconSize, weight: .light))
                .foregroundStyle(HushColors.textTertiary.opacity(0.28))
        }
    }

    private var placeholderIconSize: CGFloat {
        guard let size else { return 28 }
        return max(14, min(40, size * 0.22))
    }

    private var resolvedImageOpacity: Double {
        if !animateAppearance || reduceMotion {
            return 1.0
        }
        return isImageVisible ? 1.0 : 0.0
    }

    private func updateImageVisibility(hasImage: Bool, animated: Bool) {
        guard hasImage else {
            isImageVisible = false
            return
        }

        if animated && !reduceMotion {
            isImageVisible = false
            withAnimation(.easeOut(duration: HushMotion.artworkDecodeFade)) {
                isImageVisible = true
            }
        } else {
            isImageVisible = true
        }
    }
}
