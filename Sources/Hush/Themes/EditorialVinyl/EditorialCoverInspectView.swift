import AppKit
import SwiftUI

/// Window-level album cover lightbox.
/// Opaque anthracite overlay, cover as the only large object, album metadata only.
@MainActor
public struct EditorialCoverInspectView: View {
    public let album: Album
    public let libraryStore: LibraryStore
    public let onClose: () -> Void

    @Environment(\.l10n) private var l10n

    @State private var scans: [CoverInspectScan] = []
    @State private var scanIndex: Int = 0
    @State private var image: NSImage?
    @State private var facts: ArtworkFileFacts?
    @State private var isActualSize: Bool = false

    public init(
        album: Album,
        libraryStore: LibraryStore,
        onClose: @escaping () -> Void
    ) {
        self.album = album
        self.libraryStore = libraryStore
        self.onClose = onClose
    }

    public var body: some View {
        GeometryReader { geometry in
            let coverSide = fittedCoverSide(in: geometry.size)
            let displaySize = displayedCoverSize(fitSide: coverSide)

            ZStack {
                Color(hex: 0x141311)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)

                VStack(spacing: EditorialVinylSpacing.gutterSM) {
                    headerBar
                        .frame(width: max(displaySize.width, 280))

                    coverStage(fitSide: coverSide, displaySize: displaySize)

                    footerBar
                        .frame(width: max(displaySize.width, 280))
                }
                .padding(.vertical, EditorialVinylSpacing.gutterMD)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .focusable()
        .focusEffectDisabled()
        .onAppear {
            scans = CoverInspectScanCatalog.scans(
                for: album,
                primarySource: libraryStore.artworkCache.source(forKey: album.artworkKey)
            )
            scanIndex = 0
        }
        .task(id: currentScanID) {
            await loadCurrentScan()
        }
        .onKeyPress(.leftArrow) {
            showPreviousScan()
            return .handled
        }
        .onKeyPress(.rightArrow) {
            showNextScan()
            return .handled
        }
        .background {
            CoverInspectInputMonitor(
                onScrollToggle: toggleActualSize,
                onPreviousScan: showPreviousScan,
                onNextScan: showNextScan
            )
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("\(l10n.navCover), \(album.artist), \(album.title)")
    }

    private var currentScan: CoverInspectScan? {
        guard scans.indices.contains(scanIndex) else { return scans.first }
        return scans[scanIndex]
    }

    private var currentScanID: String {
        currentScan?.id ?? album.artworkKey
    }

    private var headerTitle: String {
        let yearSuffix = album.year.map { " (\($0))" } ?? ""
        return "\(album.artist.uppercased()) — \(album.title.uppercased())\(yearSuffix)"
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterMD) {
            Text(headerTitle)
                .editorialLabelSM()
                .foregroundStyle(Color(hex: 0xF4F1EA))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(headerTitle)

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            Button(action: onClose) {
                Text(l10n.actionCloseEsc)
                    .editorialLabelSM()
                    .foregroundStyle(Color(hex: 0xF4F1EA))
                    .padding(.horizontal, EditorialVinylSpacing.gutterSM)
                    .padding(.vertical, 6)
                    .overlay {
                        Rectangle()
                            .strokeBorder(Color(hex: 0xF4F1EA, alpha: 0.55), lineWidth: EditorialVinylSpacing.borderSecondary)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hushPointerCursor()
            .accessibilityLabel(l10n.actionClose)
        }
    }

    private var footerBar: some View {
        HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterMD) {
            Text(footerFactsLabel)
                .editorialLabelSM()
                .foregroundStyle(Color(hex: 0x9C988F))
                .monospacedDigit()
                .lineLimit(1)

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            if scans.count > 1 {
                HStack(spacing: EditorialVinylSpacing.gutterSM) {
                    Button(action: showPreviousScan) {
                        Text("←")
                            .editorialLabelSM()
                            .foregroundStyle(Color(hex: 0xF4F1EA))
                            .frame(width: 22, height: 22)
                            .overlay {
                                Rectangle()
                                    .strokeBorder(Color(hex: 0xF4F1EA, alpha: 0.55), lineWidth: EditorialVinylSpacing.borderSecondary)
                            }
                    }
                    .buttonStyle(.plain)
                    .hushPointerCursor()
                    .accessibilityLabel(l10n.helpCoverInspectPreviousScan)

                    Text(scanIndexLabel)
                        .editorialLabelSM()
                        .foregroundStyle(Color(hex: 0xF4F1EA))
                        .monospacedDigit()

                    Button(action: showNextScan) {
                        Text("→")
                            .editorialLabelSM()
                            .foregroundStyle(Color(hex: 0xF4F1EA))
                            .frame(width: 22, height: 22)
                            .overlay {
                                Rectangle()
                                    .strokeBorder(Color(hex: 0xF4F1EA, alpha: 0.55), lineWidth: EditorialVinylSpacing.borderSecondary)
                            }
                    }
                    .buttonStyle(.plain)
                    .hushPointerCursor()
                    .accessibilityLabel(l10n.helpCoverInspectNextScan)
                }
            }
        }
    }

    private var footerFactsLabel: String {
        guard let facts else { return "—" }
        let sizeLabel = ByteCountFormatter.string(fromByteCount: Int64(facts.byteCount), countStyle: .file)
        let origin = facts.isEmbedded ? l10n.coverInspectEmbedded : facts.formatLabel
        if facts.isEmbedded {
            return "\(facts.pixelWidth)×\(facts.pixelHeight) · \(facts.formatLabel) · \(sizeLabel) · \(origin)"
        }
        return "\(facts.pixelWidth)×\(facts.pixelHeight) · \(facts.formatLabel) · \(sizeLabel)"
    }

    private var scanIndexLabel: String {
        let current = EditorialVinylFormatting.zeroPaddedIndex(scanIndex + 1)
        let total = EditorialVinylFormatting.zeroPaddedIndex(scans.count)
        return "\(current) / \(total)"
    }

    private func coverStage(fitSide: CGFloat, displaySize: CGSize) -> some View {
        let content = coverImage(displaySize: displaySize)

        return Group {
            if isActualSize {
                ScrollView([.horizontal, .vertical]) {
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: min(fitSide * 1.05, displaySize.width + 2), height: min(fitSide * 1.05, displaySize.height + 2))
            } else {
                content
            }
        }
    }

    private func coverImage(displaySize: CGSize) -> some View {
        Button(action: toggleActualSize) {
            ZStack {
                Color(hex: 0x0A0A09)

                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(isActualSize ? .none : .high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    EditorialArtworkFrame(
                        artworkKey: album.artworkKey,
                        artworkCache: libraryStore.artworkCache,
                        pixelSize: 960,
                        fillSpace: false,
                        imageContentMode: .fit
                    )
                }
            }
            .frame(width: displaySize.width, height: displaySize.height)
            .overlay {
                Rectangle()
                    .strokeBorder(Color(hex: 0xF4F1EA, alpha: 0.28), lineWidth: EditorialVinylSpacing.borderSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hushPointerCursor()
        .help(l10n.helpCoverInspectFitToggle)
        .accessibilityLabel(l10n.helpCoverInspectFitToggle)
    }

    private func fittedCoverSide(in size: CGSize) -> CGFloat {
        let reservedChrome: CGFloat = 88
        let maxByHeight = max(160, size.height * 0.82)
        let maxByWidth = max(160, size.width - EditorialVinylSpacing.gutterXL * 2)
        return min(maxByHeight, maxByWidth, max(160, size.height - reservedChrome))
    }

    private func displayedCoverSize(fitSide: CGFloat) -> CGSize {
        guard isActualSize, let facts, facts.pixelWidth > 0, facts.pixelHeight > 0 else {
            return CGSize(width: fitSide, height: fitSide)
        }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        return CGSize(
            width: CGFloat(facts.pixelWidth) / scale,
            height: CGFloat(facts.pixelHeight) / scale
        )
    }

    private func toggleActualSize() {
        isActualSize.toggle()
    }

    private func showPreviousScan() {
        guard scans.count > 1 else { return }
        scanIndex = (scanIndex - 1 + scans.count) % scans.count
        isActualSize = false
    }

    private func showNextScan() {
        guard scans.count > 1 else { return }
        scanIndex = (scanIndex + 1) % scans.count
        isActualSize = false
    }

    private func loadCurrentScan() async {
        guard let scan = currentScan else { return }
        image = nil
        facts = nil

        switch scan {
        case .primary:
            let result = await libraryStore.artworkCache.loadOriginalImage(forKey: album.artworkKey)
            let loadedFacts = await libraryStore.artworkCache.loadOriginalFacts(forKey: album.artworkKey)
            guard !Task.isCancelled else { return }
            image = result.image
            facts = loadedFacts ?? ArtworkFileFacts(
                pixelWidth: result.pixelWidth,
                pixelHeight: result.pixelHeight,
                byteCount: 0,
                formatLabel: "IMAGE",
                isEmbedded: false
            )

        case .file(let url):
            let result = await libraryStore.artworkCache.loadOriginalImage(fromFile: url)
            guard !Task.isCancelled else { return }
            image = result.image
            facts = result.facts
        }
    }
}

// MARK: - Scan catalog

enum CoverInspectScan: Equatable, Identifiable {
    case primary
    case file(URL)

    var id: String {
        switch self {
        case .primary:
            return "primary"
        case .file(let url):
            return url.standardizedFileURL.path
        }
    }
}

enum CoverInspectScanCatalog {
    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "tif", "tiff"]

    static func scans(for album: Album, primarySource: ArtworkSource?) -> [CoverInspectScan] {
        var result: [CoverInspectScan] = [.primary]
        let folderURL = album.folderURL.standardizedFileURL
        let primaryPath: String? = {
            if case .imageFile(let url) = primarySource {
                return url.standardizedFileURL.path
            }
            return nil
        }()

        let files = (try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let extras = files
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            .filter { $0.standardizedFileURL.path != primaryPath }
            .sorted { lhs, rhs in
                rank(for: lhs.lastPathComponent) < rank(for: rhs.lastPathComponent)
                    || (rank(for: lhs.lastPathComponent) == rank(for: rhs.lastPathComponent)
                        && lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending)
            }

        result.append(contentsOf: extras.map { .file($0) })
        return result
    }

    private static func rank(for fileName: String) -> Int {
        let name = fileName.lowercased()
        if name.contains("back") || name.contains("rear") { return 1 }
        if name.contains("booklet") || name.contains("inside") || name.contains("inlay") { return 2 }
        if name.contains("disc") || name.contains("cd") || name.contains("tray") { return 3 }
        return 4
    }
}

// MARK: - Scroll / arrow monitor

@MainActor
private struct CoverInspectInputMonitor: NSViewRepresentable {
    let onScrollToggle: () -> Void
    let onPreviousScan: () -> Void
    let onNextScan: () -> Void

    func makeNSView(context: Context) -> CoverInspectInputNSView {
        let view = CoverInspectInputNSView()
        view.onScrollToggle = onScrollToggle
        view.onPreviousScan = onPreviousScan
        view.onNextScan = onNextScan
        return view
    }

    func updateNSView(_ nsView: CoverInspectInputNSView, context: Context) {
        nsView.onScrollToggle = onScrollToggle
        nsView.onPreviousScan = onPreviousScan
        nsView.onNextScan = onNextScan
    }
}

@MainActor
private final class CoverInspectInputNSView: NSView {
    var onScrollToggle: (() -> Void)?
    var onPreviousScan: (() -> Void)?
    var onNextScan: (() -> Void)?

    private var monitor: Any?
    private var lastScrollToggleAt: TimeInterval = 0

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installMonitor()
        } else {
            removeMonitor()
        }
    }

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .scrollWheel {
                let now = ProcessInfo.processInfo.systemUptime
                if now - self.lastScrollToggleAt > 0.28, abs(event.scrollingDeltaY) > 1.5 {
                    self.lastScrollToggleAt = now
                    self.onScrollToggle?()
                }
                return event
            }
            if event.type == .keyDown, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                if event.keyCode == 123 {
                    self.onPreviousScan?()
                    return nil
                }
                if event.keyCode == 124 {
                    self.onNextScan?()
                    return nil
                }
            }
            return event
        }
    }

    private func removeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
