import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Calm first-launch / empty-library screen (SPEC Section 3.3).
@MainActor
public struct EmptyLibraryView: View {
    public let libraryStore: LibraryStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDropTargeted: Bool = false

    public init(libraryStore: LibraryStore) {
        self.libraryStore = libraryStore
    }

    public var body: some View {
        ZStack {
            HushColors.bgCanvas
                .ignoresSafeArea()

            VStack(spacing: 0) {
                quietHushMark
                    .padding(.bottom, 20)

                Text("Quiet room, ready.")
                    .font(.system(size: 22, weight: .semibold, design: .default))
                    .tracking(-0.44)
                    .foregroundStyle(HushColors.textPrimary)
                    .padding(.bottom, 10)

                Text("Choose a folder with your local music. Hush reads your files directly and never modifies or uploads them.")
                    .font(.system(size: 14, weight: .regular, design: .default))
                    .foregroundStyle(HushColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 24)

                stateActionArea
            }
            .frame(maxWidth: 420)
            .padding(32)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(HushColors.accentSubtleBg.opacity(0.35))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                HushColors.accentPrimary.opacity(0.75),
                                style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])
                            )
                    }
                    .padding(16)
                    .allowsHitTesting(false)
            }
        }
        .animation(
            reduceMotion ? nil : .easeOut(duration: HushMotion.hover),
            value: isDropTargeted
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)
    }

    private var quietHushMark: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(HushColors.textTertiary.opacity(0.55), lineWidth: 1.5)
                .frame(width: 44, height: 44)

            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(HushColors.textTertiary, lineWidth: 1.5)
                .frame(width: 18, height: 18)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var stateActionArea: some View {
        if case .scanning(let processed, let total) = libraryStore.scanState {
            let safeTotal = max(total, processed)
            let progress = safeTotal > 0 ? min(1.0, Double(processed) / Double(safeTotal)) : 0.0

            VStack(spacing: 12) {
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(HushColors.borderHairline)
                        .frame(width: 280, height: 3)

                    Capsule()
                        .fill(HushColors.accentPrimary)
                        .frame(width: 280 * progress, height: 3)
                        .animation(
                            reduceMotion ? nil : .easeOut(duration: 0.14),
                            value: progress
                        )
                }

                Text("Scanning \(processed) / \(safeTotal) tracks…")
                    .hushMonoTech()
                    .foregroundStyle(HushColors.textSecondary)
            }
            .padding(.vertical, 6)
        } else {
            VStack(spacing: 12) {
                Button("Choose Music Folder…") {
                    libraryStore.chooseFolder()
                }
                .buttonStyle(HushPrimaryButtonStyle(height: 36, horizontalPadding: 18))

                Text("or drag a folder into this window")
                    .hushUIBody()
                    .foregroundStyle(HushColors.textTertiary)

                if case .error(let message) = libraryStore.scanState {
                    Text(message)
                        .hushUIBody()
                        .foregroundStyle(HushColors.statusError)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
            }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }) else {
            return false
        }

        let store = libraryStore
        provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
            guard let data,
                  let url = URL(dataRepresentation: data, relativeTo: nil)?.standardizedFileURL
            else {
                return
            }

            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            guard isDirectory else { return }

            Task { @MainActor in
                await store.loadFolder(url)
            }
        }

        return true
    }
}
