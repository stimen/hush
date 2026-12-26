import SwiftUI

/// Stable identifiers for Focus Mode artwork transition anchors in `AppShellView` coordinate space.
public enum FocusArtworkAnchorID {
    public static let shellCoordinateSpace: String = "hushShellSpace"
    public static let miniPlayer: String = "focusArtwork_miniPlayer"
    public static let focusCenter: String = "focusArtwork_center"

    public static func albumCell(_ albumID: String) -> String {
        "focusArtwork_cell_\(albumID)"
    }
}

/// Measured screen geometry and corner radius of a resting or focus artwork view.
public struct ArtworkAnchorMetric: Equatable, Sendable {
    public let rect: CGRect
    public let cornerRadius: CGFloat

    public init(rect: CGRect, cornerRadius: CGFloat) {
        self.rect = rect
        self.cornerRadius = cornerRadius
    }
}

/// Collects live artwork anchor frames inside `FocusArtworkAnchorID.shellCoordinateSpace`.
public struct ArtworkAnchorPreferenceKey: PreferenceKey {
    public static let defaultValue: [String: ArtworkAnchorMetric] = [:]

    public static func reduce(
        value: inout [String: ArtworkAnchorMetric],
        nextValue: () -> [String: ArtworkAnchorMetric]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

public extension View {
    /// Reports this view's frame in `FocusArtworkAnchorID.shellCoordinateSpace` without
    /// altering or warping its layout geometry.
    func reportFocusArtworkAnchor(id: String, cornerRadius: CGFloat) -> some View {
        background {
            GeometryReader { proxy in
                let frame = proxy.frame(in: .named(FocusArtworkAnchorID.shellCoordinateSpace))
                Color.clear.preference(
                    key: ArtworkAnchorPreferenceKey.self,
                    value: frame.width > 0 && frame.height > 0
                        ? [id: ArtworkAnchorMetric(rect: frame, cornerRadius: cornerRadius)]
                        : [:]
                )
            }
        }
    }
}
