import SwiftUI

/// Quiet single-line inline notice shown when playback skips a missing or unreadable track (SPEC Section 3.12).
@MainActor
public struct SkippedFileBanner: View {
    public let notice: SkippedFileNotice
    public let onRevealInFinder: () -> Void
    public let onDismiss: () -> Void

    @State private var isRevealHovered: Bool = false
    @State private var isDismissHovered: Bool = false

    public init(
        notice: SkippedFileNotice,
        onRevealInFinder: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.notice = notice
        self.onRevealInFinder = onRevealInFinder
        self.onDismiss = onDismiss
    }

    public init(notice: SkippedFileNotice, playerStore: PlayerStore) {
        self.notice = notice
        self.onRevealInFinder = { playerStore.revealSkippedFileInFinder() }
        self.onDismiss = { playerStore.dismissSkippedBanner() }
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)

        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(HushColors.statusError)
                .accessibilityHidden(true)

            Text("Skipped «\(notice.fileName)» — file missing or unreadable")
                .hushUIBody()
                .foregroundStyle(HushColors.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 8)

            Button(action: onRevealInFinder) {
                Text("Reveal in Finder")
                    .hushUIBodyMedium()
                    .foregroundStyle(isRevealHovered ? HushColors.accentPrimaryHover : HushColors.accentPrimary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(.easeOut(duration: HushMotion.hover)) {
                    isRevealHovered = hovering
                }
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isDismissHovered ? HushColors.textPrimary : HushColors.textTertiary)
                    .frame(width: 22, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isDismissHovered ? HushColors.bgSurfaceHover : .clear)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss skipped file notice")
            .onHover { hovering in
                withAnimation(.easeOut(duration: HushMotion.hover)) {
                    isDismissHovered = hovering
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(shape.fill(HushColors.bannerSurface))
        .overlay {
            shape.strokeBorder(HushColors.statusErrorBorder, lineWidth: 1)
        }
        .clipShape(shape)
        .shadow(color: .black.opacity(0.32), radius: 10, x: 0, y: 4)
    }
}
