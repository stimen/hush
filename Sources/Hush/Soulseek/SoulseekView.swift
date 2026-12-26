import Observation
import SwiftUI

/// Quiet Room v2 view for the Soulseek section (Search, Downloads, Review, Wishlist).
/// Intentionally omits chats, chatrooms, and social features.
@MainActor
public struct SoulseekView: View {
    public let store: SoulseekStore
    public let hasMiniPlayer: Bool
    public let hasLibraryFolder: Bool
    @Binding public var scrollOffsetY: CGFloat

    @State private var expandedAlbumIDs: Set<String> = []
    @State private var dismissedNoShareWarning: Bool = false
    @State private var dismissedLibrarySyncNotice: String?
    @State private var dismissedErrorMessage: String?

    public init(
        store: SoulseekStore,
        hasMiniPlayer: Bool = false,
        hasLibraryFolder: Bool = true,
        scrollOffsetY: Binding<CGFloat> = .constant(0)
    ) {
        self.store = store
        self.hasMiniPlayer = hasMiniPlayer
        self.hasLibraryFolder = hasLibraryFolder
        self._scrollOffsetY = scrollOffsetY
    }

    private var bottomPadding: CGFloat {
        hasMiniPlayer ? HushLayout.miniPlayerHeight + 24 : 28
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                engineStatusSection
                inlineNoticesSection
                subTabSwitcher

                switch store.selectedTab {
                case .search:
                    searchTabContent
                case .downloads:
                    downloadsTabContent
                case .review:
                    reviewTabContent
                case .wishlist:
                    wishlistTabContent
                }
            }
            .padding(.horizontal, HushLayout.contentHorizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, bottomPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(HushColors.bgCanvas)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, newValue in
            scrollOffsetY = max(0, newValue)
        }
        .task {
            store.startMonitoring()
        }
    }

    // MARK: - Engine Status Strip

    @ViewBuilder
    private var engineStatusSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch store.engineState {
            case .connected(let status):
                HStack(spacing: 10) {
                    statusDot(color: HushColors.accentPrimary)
                    Text("Nicotine+ \(status.nicotineVersion) · Connected as \(status.username)")
                        .hushUIBody()
                        .foregroundStyle(HushColors.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    refreshStatusButton
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(statusStripBackground)

                if status.sharing.isEmpty && !dismissedNoShareWarning {
                    HStack(spacing: 10) {
                        statusDot(color: HushColors.statusWarning)
                        Text("No shared files in Nicotine+ — some peers may decline downloads.")
                            .hushUIBody()
                            .foregroundStyle(HushColors.textSecondary)
                        Spacer(minLength: 8)
                        Button {
                            dismissedNoShareWarning = true
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(HushGhostButtonStyle(height: 24, horizontalPadding: 6, foregroundColor: HushColors.textTertiary))
                        .help("Dismiss for this session")
                        .accessibilityLabel("Dismiss sharing notice")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(bannerBackground(border: HushColors.borderHairline))
                }

            case .offline:
                HStack(spacing: 10) {
                    statusDot(color: HushColors.statusWarning)
                    Text("Nicotine+ is offline — connect to Soulseek in Nicotine+ to search and download.")
                        .hushUIBody()
                        .foregroundStyle(HushColors.textSecondary)
                    Spacer(minLength: 12)
                    refreshStatusButton
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(statusStripBackground)

            case .pluginNotEnabled:
                HStack(spacing: 10) {
                    statusDot(color: HushColors.statusWarning)
                    Text("Nicotine+ is running, but Hush Bridge plugin is not enabled. Enable “Hush Bridge” in Nicotine+ → Preferences → Plugins.")
                        .hushUIBody()
                        .foregroundStyle(HushColors.textSecondary)
                    Spacer(minLength: 12)
                    refreshStatusButton
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(bannerBackground(border: HushColors.borderHairline))

            case .notRunning(let isInstalled):
                HStack(spacing: 10) {
                    statusDot(color: isInstalled ? HushColors.textTertiary : HushColors.statusWarning)
                    Text(isInstalled ? "Nicotine+ is not running." : "Nicotine+ was not found in /Applications.")
                        .hushUIBody()
                        .foregroundStyle(HushColors.textSecondary)
                    Spacer(minLength: 12)
                    if isInstalled {
                        Button {
                            Task { await store.launchEngineHeadless() }
                        } label: {
                            HStack(spacing: 7) {
                                if store.isLaunchingEngine {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(HushColors.accentOnFill)
                                }
                                Text(store.isLaunchingEngine ? "Starting…" : "Start Nicotine+ in Background")
                            }
                        }
                        .buttonStyle(HushPrimaryButtonStyle(height: 30, horizontalPadding: 12))
                        .disabled(store.isLaunchingEngine)
                    } else {
                        refreshStatusButton
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(statusStripBackground)

            case .checking:
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Checking Nicotine+ bridge…")
                        .hushUIBody()
                        .foregroundStyle(HushColors.textTertiary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(statusStripBackground)

            case .error(let message):
                HStack(spacing: 10) {
                    statusDot(color: HushColors.statusError)
                    Text(message)
                        .hushUIBody()
                        .foregroundStyle(HushColors.textPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 12)
                    Button("Retry") {
                        Task { await store.refreshStatus() }
                    }
                    .buttonStyle(HushGhostButtonStyle(height: 26, horizontalPadding: 10, foregroundColor: HushColors.textPrimary))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(bannerBackground(border: HushColors.statusErrorBorder))
            }
        }
    }

    private var refreshStatusButton: some View {
        Button {
            Task { await store.refreshStatus() }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(HushGhostButtonStyle(height: 26, horizontalPadding: 10, foregroundColor: HushColors.textSecondary))
    }

    private func statusDot(color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .accessibilityHidden(true)
    }

    private var statusStripBackground: some View {
        RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
            .fill(HushColors.bgSurface)
            .overlay {
                RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                    .strokeBorder(HushColors.borderHairline, lineWidth: 1)
            }
    }

    private func bannerBackground(border: Color) -> some View {
        RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
            .fill(HushColors.bannerSurface)
            .overlay {
                RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            }
    }

    // MARK: - Inline Notices

    @ViewBuilder
    private var inlineNoticesSection: some View {
        if let notice = store.librarySyncNotice, notice != dismissedLibrarySyncNotice {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(HushColors.accentPrimary)
                Text(notice)
                    .hushUIBody()
                    .foregroundStyle(HushColors.textPrimary)
                Spacer(minLength: 8)
                Button {
                    dismissedLibrarySyncNotice = notice
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(HushGhostButtonStyle(height: 24, horizontalPadding: 6, foregroundColor: HushColors.textSecondary))
                .accessibilityLabel("Dismiss library sync notice")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                    .fill(HushColors.accentSubtleBg)
                    .overlay {
                        RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                            .strokeBorder(HushColors.accentPrimary.opacity(0.28), lineWidth: 1)
                    }
            }
        }

        if let error = store.errorMessage, error != dismissedErrorMessage {
            HStack(spacing: 10) {
                statusDot(color: HushColors.statusError)
                Text(error)
                    .hushUIBody()
                    .foregroundStyle(HushColors.textPrimary)
                Spacer(minLength: 8)
                Button {
                    dismissedErrorMessage = error
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(HushGhostButtonStyle(height: 24, horizontalPadding: 6, foregroundColor: HushColors.textSecondary))
                .accessibilityLabel("Dismiss error")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(bannerBackground(border: HushColors.statusErrorBorder))
        }
    }

    // MARK: - Sub-Tab Switcher

    private var subTabSwitcher: some View {
        HStack(spacing: 4) {
            subTabPill(.search, title: "Поиск", count: nil, badgeStyle: .neutral)
            subTabPill(
                .downloads,
                title: "Загрузки",
                count: store.activeTransferCount > 0 ? store.activeTransferCount : nil,
                badgeStyle: .accent
            )
            subTabPill(
                .review,
                title: "Проверить",
                count: store.reviewBadgeCount > 0 ? store.reviewBadgeCount : nil,
                badgeStyle: .warning
            )
            subTabPill(
                .wishlist,
                title: "Wishlist",
                count: store.wishlistItems.isEmpty ? nil : store.wishlistItems.count,
                badgeStyle: .neutral
            )
        }
        .padding(4)
        .background {
            RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                .fill(HushColors.bgSurface)
                .overlay {
                    RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                        .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                }
        }
    }

    private enum SubTabBadgeStyle {
        case neutral
        case accent
        case warning
    }

    private func subTabPill(
        _ tab: SoulseekStore.Tab,
        title: String,
        count: Int?,
        badgeStyle: SubTabBadgeStyle
    ) -> some View {
        let isSelected = store.selectedTab == tab
        let badgeBg: Color = {
            switch badgeStyle {
            case .neutral: return HushColors.bgCanvas.opacity(0.65)
            case .accent: return HushColors.accentSubtleBg
            case .warning: return HushColors.statusWarning.opacity(0.16)
            }
        }()
        let badgeFg: Color = {
            switch badgeStyle {
            case .neutral: return HushColors.textSecondary
            case .accent: return HushColors.accentPrimary
            case .warning: return HushColors.statusWarning
            }
        }()

        return Button {
            store.selectedTab = tab
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .hushUIBodyMedium()
                if let count {
                    Text("\(count)")
                        .hushMonoDigits(size: 11, weight: .semibold, tracking: 0.0)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background {
                            Capsule().fill(badgeBg)
                        }
                        .foregroundStyle(badgeFg)
                }
            }
            .foregroundStyle(isSelected ? HushColors.textPrimary : HushColors.textSecondary)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background {
                RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius - 1, style: .continuous)
                    .fill(isSelected ? HushColors.bgSurfaceHover : Color.clear)
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius - 1, style: .continuous)
                                .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                        }
                    }
            }
            .contentShape(RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius - 1, style: .continuous))
        }
        .buttonStyle(.plain)
        .hushPointerCursor()
    }

    // MARK: - Search Tab

    private var searchTabContent: some View {
        @Bindable var bindableStore = store
        let ranked = store.rankedResults
        let totalReleases = ranked.allCards.count
        let trimmedQuery = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 14) {
            // Search input row
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(HushColors.textTertiary)
                    TextField("Search artist, album, or release…", text: $bindableStore.searchQuery)
                        .textFieldStyle(.plain)
                        .hushUIBody()
                        .foregroundStyle(HushColors.textPrimary)
                        .onSubmit {
                            Task { await store.submitSearch() }
                        }
                    if !store.searchQuery.isEmpty {
                        Button {
                            store.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(HushColors.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search query")
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background {
                    RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)
                        .fill(HushColors.bgSurface)
                        .overlay {
                            RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)
                                .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                        }
                }

                Button {
                    Task { await store.addWish(trimmedQuery) }
                } label: {
                    Image(systemName: "bookmark")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(HushSecondaryButtonStyle(height: 36, horizontalPadding: 12))
                .disabled(trimmedQuery.isEmpty)
                .help("Save query to Wishlist")
                .accessibilityLabel("Save query to Wishlist")

                if store.isSearching {
                    Button {
                        Task { await store.stopCurrentSearch() }
                    } label: {
                        HStack(spacing: 7) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(HushColors.textPrimary)
                            Text("Stop")
                        }
                    }
                    .buttonStyle(HushSecondaryButtonStyle(height: 36, horizontalPadding: 14))
                } else {
                    Button("Search") {
                        Task { await store.submitSearch() }
                    }
                    .buttonStyle(HushPrimaryButtonStyle(height: 36, horizontalPadding: 16))
                    .disabled(trimmedQuery.isEmpty)
                }
            }

            // Quiet single-line profile hint
            HStack(spacing: 12) {
                Text("Профиль: FLAC · полные альбомы · 16/44.1 и 24/48 выше тяжёлых · уточнения словами (vinyl, 24/96, пир)")
                    .hushMonoTech()
                    .foregroundStyle(HushColors.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 12)

                if !store.rawResults.isEmpty || store.isSearching {
                    Text(formatReleaseCount(totalReleases))
                        .hushMonoTech()
                        .foregroundStyle(HushColors.textSecondary)
                }
            }

            // Ranked release sections (Studio & Vinyl never mixed, never hidden)
            if ranked.isEmpty {
                searchEmptyState
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    if !ranked.primaryCards.isEmpty {
                        releaseSection(title: ranked.primarySectionTitle, cards: ranked.primaryCards)
                    }

                    if !ranked.secondaryCards.isEmpty {
                        releaseSection(title: ranked.secondarySectionTitle, cards: ranked.secondaryCards)
                    }
                }
            }
        }
    }

    private func releaseSection(title: String, cards: [SoulseekReleaseCard]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title.uppercased())
                    .hushMonoDigits(size: 11, weight: .semibold, tracking: 0.6)
                    .foregroundStyle(HushColors.textTertiary)
                Text("\(cards.count)")
                    .hushMonoDigits(size: 11, weight: .regular, tracking: 0.0)
                    .foregroundStyle(HushColors.textTertiary.opacity(0.75))
                Spacer()
            }
            .padding(.horizontal, 2)

            LazyVStack(spacing: 10) {
                ForEach(cards) { card in
                    releaseCardView(card)
                }
            }
        }
    }

    private func formatReleaseCount(_ count: Int) -> String {
        let mod10 = count % 10
        let mod100 = count % 100
        let noun: String
        if mod10 == 1 && mod100 != 11 {
            noun = "релиз"
        } else if (2...4).contains(mod10) && !(12...14).contains(mod100) {
            noun = "релиза"
        } else {
            noun = "релизов"
        }
        return "\(count) \(noun)"
    }

    private func formatPeerCount(_ count: Int) -> String {
        let mod10 = count % 10
        let mod100 = count % 100
        let noun: String
        if mod10 == 1 && mod100 != 11 {
            noun = "пир"
        } else if (2...4).contains(mod10) && !(12...14).contains(mod100) {
            noun = "пира"
        } else {
            noun = "пиров"
        }
        return "+\(count) \(noun)"
    }

    private var searchEmptyState: some View {
        VStack(spacing: 10) {
            if store.isSearching {
                ProgressView()
                    .controlSize(.regular)
                Text("Searching Soulseek peers…")
                    .hushUIBody()
                    .foregroundStyle(HushColors.textSecondary)
            } else if !store.rawResults.isEmpty {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(HushColors.textTertiary)
                Text("Нет подходящих FLAC-альбомов")
                    .hushUITitle()
                    .foregroundStyle(HushColors.textPrimary)
                Text("Уточните запрос или добавьте слово single / трек, если нужен отдельный файл.")
                    .hushUIBody()
                    .foregroundStyle(HushColors.textSecondary)
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(HushColors.textTertiary)
                Text("Search for an album, artist, or release")
                    .hushUITitle()
                    .foregroundStyle(HushColors.textPrimary)
                Text("FLAC releases are ranked automatically into Studio and Vinyl sections.")
                    .hushUIBody()
                    .foregroundStyle(HushColors.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 52)
        .background {
            RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                .fill(HushColors.bgSurface.opacity(0.55))
                .overlay {
                    RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                        .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                }
        }
    }

    private func releaseCardView(_ card: SoulseekReleaseCard) -> some View {
        let isExpanded = expandedAlbumIDs.contains(card.id)
        let isQueued = store.queuedAlbumIDs.contains(card.id) || store.queuedAlbumIDs.contains(card.bestPeer.album.id)
        let bestAlbum = card.bestPeer.album

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Button {
                    if isExpanded {
                        expandedAlbumIDs.remove(card.id)
                    } else {
                        expandedAlbumIDs.insert(card.id)
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(HushColors.textTertiary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hushPointerCursor()
                .accessibilityLabel(isExpanded ? "Collapse release details" : "Expand release details")

                VStack(alignment: .leading, spacing: 4) {
                    // Title + status pills
                    HStack(spacing: 8) {
                        Text(card.displayTitle)
                            .hushUITitle()
                            .foregroundStyle(HushColors.textPrimary)
                            .lineLimit(1)

                        if let badge = card.edition.badge {
                            Text(badge)
                                .hushMonoDigits(size: 10, weight: .semibold, tracking: 0.2)
                                .foregroundStyle(HushColors.accentPrimary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background {
                                    Capsule().fill(HushColors.accentSubtleBg)
                                }
                        }

                        if card.isIncomplete {
                            Text("Неполный")
                                .hushMonoDigits(size: 10, weight: .semibold, tracking: 0.1)
                                .foregroundStyle(HushColors.statusWarning)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background {
                                    Capsule().fill(HushColors.statusWarning.opacity(0.14))
                                }
                        }

                        if case .suspicious = card.honesty {
                            Text("Подозрительный источник")
                                .hushMonoDigits(size: 10, weight: .semibold, tracking: 0.1)
                                .foregroundStyle(HushColors.statusError)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background {
                                    Capsule().fill(HushColors.statusError.opacity(0.14))
                                }
                        } else if case .unconfirmed = card.honesty {
                            Text("Формат не подтверждён")
                                .hushMonoDigits(size: 10, weight: .medium, tracking: 0.1)
                                .foregroundStyle(HushColors.textTertiary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background {
                                    Capsule().fill(HushColors.bgCanvas.opacity(0.75))
                                }
                        }
                    }

                    // One-line human explanation (no raw numeric scores)
                    Text(card.explanationLine)
                        .hushUIBody()
                        .foregroundStyle(HushColors.textSecondary)
                        .lineLimit(1)

                    // Monospaced peer metadata line
                    HStack(spacing: 8) {
                        Text(bestAlbum.username)
                            .foregroundStyle(HushColors.textSecondary)
                        Text("·")
                            .foregroundStyle(HushColors.textTertiary)
                        Text("\(bestAlbum.files.count) трек.")
                            .foregroundStyle(HushColors.textSecondary)
                        Text("·")
                            .foregroundStyle(HushColors.textTertiary)
                        Text(TimeFormatting.formatFileSize(bestAlbum.totalSize))
                            .foregroundStyle(HushColors.textSecondary)

                        if bestAlbum.uploadSpeed > 0 {
                            Text("·")
                                .foregroundStyle(HushColors.textTertiary)
                            Text("\(TimeFormatting.formatFileSize(Int64(bestAlbum.uploadSpeed)))/s")
                                .foregroundStyle(HushColors.textTertiary)
                        }

                        if !card.alternativePeers.isEmpty {
                            Text("·")
                                .foregroundStyle(HushColors.textTertiary)
                            Text(formatPeerCount(card.alternativePeers.count))
                                .foregroundStyle(HushColors.accentPrimary)
                        }
                    }
                    .hushMonoTech()
                    .lineLimit(1)
                }

                Spacer(minLength: 12)

                if isQueued {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                        Text("В очереди")
                            .hushUIBodyMedium()
                    }
                    .foregroundStyle(HushColors.accentPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background {
                        RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)
                            .fill(HushColors.accentSubtleBg)
                    }
                } else {
                    Button("Скачать") {
                        Task { await store.downloadRelease(card) }
                    }
                    .buttonStyle(HushPrimaryButtonStyle(height: 30, horizontalPadding: 12))
                    .disabled(!hasLibraryFolder)
                    .help(hasLibraryFolder ? "Download release to staging for verification & import" : "Select a library folder before downloading")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if isExpanded {
                Rectangle()
                    .fill(HushColors.borderHairline)
                    .frame(height: 1)

                // Best peer track list
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(bestAlbum.files.enumerated()), id: \.element.id) { index, file in
                        HStack(spacing: 12) {
                            Text(file.fileName)
                                .hushUIBody()
                                .foregroundStyle(HushColors.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 12)
                            if let spec = trackSpecLabel(for: file) {
                                Text(spec)
                                    .hushMonoTech()
                                    .foregroundStyle(HushColors.textTertiary)
                            }
                            Text(TimeFormatting.formatFileSize(file.size))
                                .hushMonoTech()
                                .foregroundStyle(HushColors.textSecondary)
                                .frame(minWidth: 68, alignment: .trailing)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 7)

                        if index < bestAlbum.files.count - 1 {
                            Rectangle()
                                .fill(HushColors.borderHairline.opacity(0.6))
                                .frame(height: 1)
                                .padding(.leading, 18)
                        }
                    }
                }
                .padding(.vertical, 4)
                .background(HushColors.bgCanvas.opacity(0.35))

                // Alternative peers list
                if !card.alternativePeers.isEmpty {
                    Rectangle()
                        .fill(HushColors.borderHairline)
                        .frame(height: 1)

                    VStack(alignment: .leading, spacing: 0) {
                        Text("ДРУГИЕ ПИРЫ")
                            .hushMonoDigits(size: 10, weight: .semibold, tracking: 0.6)
                            .foregroundStyle(HushColors.textTertiary)
                            .padding(.horizontal, 18)
                            .padding(.top, 10)
                            .padding(.bottom, 6)

                        ForEach(Array(card.alternativePeers.enumerated()), id: \.element.id) { index, peer in
                            let peerQueued = store.queuedAlbumIDs.contains(peer.album.id)
                            HStack(spacing: 10) {
                                Text(peer.album.username)
                                    .hushUIBody()
                                    .foregroundStyle(HushColors.textPrimary)
                                    .lineLimit(1)

                                Text(TimeFormatting.formatFileSize(peer.album.totalSize))
                                    .hushMonoTech()
                                    .foregroundStyle(HushColors.textSecondary)

                                if peer.album.freeSlots {
                                    Text("свободный слот")
                                        .hushMonoTech()
                                        .foregroundStyle(HushColors.accentPrimary)
                                } else if peer.album.queueLength > 0 {
                                    Text("очередь \(peer.album.queueLength)")
                                        .hushMonoTech()
                                        .foregroundStyle(HushColors.statusWarning)
                                }

                                if peer.album.uploadSpeed > 0 {
                                    Text("\(TimeFormatting.formatFileSize(Int64(peer.album.uploadSpeed)))/s")
                                        .hushMonoTech()
                                        .foregroundStyle(HushColors.textTertiary)
                                }

                                Spacer(minLength: 8)

                                if peerQueued {
                                    Text("В очереди")
                                        .hushMonoTech()
                                        .foregroundStyle(HushColors.accentPrimary)
                                } else {
                                    Button("Выбрать") {
                                        Task { await store.downloadRelease(card, peer: peer) }
                                    }
                                    .buttonStyle(HushGhostButtonStyle(height: 26, horizontalPadding: 10, foregroundColor: HushColors.accentPrimary))
                                    .disabled(!hasLibraryFolder)
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 6)

                            if index < card.alternativePeers.count - 1 {
                                Rectangle()
                                    .fill(HushColors.borderHairline.opacity(0.6))
                                    .frame(height: 1)
                                    .padding(.leading, 18)
                            }
                        }
                    }
                    .padding(.bottom, 6)
                    .background(HushColors.bgCanvas.opacity(0.22))
                }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                .fill(HushColors.bgSurface)
                .overlay {
                    RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                        .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                }
        }
    }

    private func trackSpecLabel(for file: SoulseekSearchFile) -> String? {
        var parts: [String] = []
        if let depth = file.bitDepth, depth > 0 {
            parts.append("\(depth)bit")
        }
        if let rate = file.sampleRate, rate > 0 {
            parts.append(SoulseekFormatHelpers.formatSampleRate(rate))
        }
        if parts.isEmpty, let bitrate = file.bitrate, bitrate > 0 {
            parts.append("\(bitrate) kbps")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }

    // MARK: - Downloads Tab

    private var downloadsTabContent: some View {
        let groups = store.transferGroups
        let hasFinished = store.transfers.contains { $0.status.isFinished }

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("\(groups.count) album\(groups.count == 1 ? "" : "s") · \(store.activeTransferCount) active")
                    .hushMonoTech()
                    .foregroundStyle(HushColors.textSecondary)
                Spacer()
                if hasFinished {
                    Button("Clear Finished") {
                        Task { await store.clearFinished() }
                    }
                    .buttonStyle(HushGhostButtonStyle(height: 28, horizontalPadding: 10, foregroundColor: HushColors.textSecondary))
                }
            }

            if groups.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(HushColors.textTertiary)
                    Text("No active or recent downloads")
                        .hushUITitle()
                        .foregroundStyle(HushColors.textPrimary)
                    Text("Downloads queued from Search will appear here grouped by album.")
                        .hushUIBody()
                        .foregroundStyle(HushColors.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 52)
                .background {
                    RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                        .fill(HushColors.bgSurface.opacity(0.55))
                        .overlay {
                            RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                                .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                        }
                }
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(groups) { group in
                        transferGroupCard(group)
                    }
                }
            }
        }
    }

    private func transferGroupCard(_ group: SoulseekTransferGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Group header
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.displayTitle)
                            .hushUITitle()
                            .foregroundStyle(HushColors.textPrimary)
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            Text(group.username)
                            Text("·")
                            Text("\(group.completedCount)/\(group.transfers.count)")
                            Text("·")
                            Text("\(TimeFormatting.formatFileSize(group.transferredBytes)) / \(TimeFormatting.formatFileSize(group.totalSize))")
                            if group.totalSpeed > 0 {
                                Text("·")
                                Text("\(TimeFormatting.formatFileSize(group.totalSpeed))/s")
                                    .foregroundStyle(HushColors.accentPrimary)
                            } else if group.minQueuePosition > 0 {
                                Text("·")
                                Text("Queue #\(group.minQueuePosition)")
                                    .foregroundStyle(HushColors.statusWarning)
                            }
                        }
                        .hushMonoTech()
                        .foregroundStyle(HushColors.textSecondary)
                        .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 4) {
                        if group.activeCount > 0 {
                            Button {
                                Task { await store.pauseGroup(group) }
                            } label: {
                                Image(systemName: "pause.fill")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .buttonStyle(HushGhostButtonStyle(height: 28, horizontalPadding: 8, foregroundColor: HushColors.textSecondary))
                            .help("Pause all active tracks")
                            .accessibilityLabel("Pause all active tracks")
                        }

                        Button {
                            Task { await store.cancelGroup(group) }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(HushGhostButtonStyle(height: 28, horizontalPadding: 8, foregroundColor: HushColors.textTertiary))
                        .help("Cancel all tracks in album")
                        .accessibilityLabel("Cancel all tracks in album")
                    }
                }

                // Quiet 3px aggregate progress bar
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(HushColors.borderHairline)
                            .frame(height: 3)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(HushColors.accentPrimary)
                            .frame(width: max(0, geo.size.width * CGFloat(group.progress)), height: 3)
                    }
                }
                .frame(height: 3)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Rectangle()
                .fill(HushColors.borderHairline)
                .frame(height: 1)

            // Individual track rows
            VStack(spacing: 0) {
                ForEach(Array(group.transfers.enumerated()), id: \.element.id) { index, transfer in
                    transferRow(transfer)
                    if index < group.transfers.count - 1 {
                        Rectangle()
                            .fill(HushColors.borderHairline.opacity(0.6))
                            .frame(height: 1)
                            .padding(.leading, 14)
                    }
                }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                .fill(HushColors.bgSurface)
                .overlay {
                    RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                        .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                }
        }
    }

    private func transferRow(_ transfer: SoulseekTransfer) -> some View {
        let pct = Int((min(1.0, max(0.0, transfer.progress)) * 100.0).rounded())
        let statusColor = transferStatusColor(transfer.status)

        return HStack(spacing: 12) {
            Text(transfer.fileName)
                .hushUIBody()
                .foregroundStyle(HushColors.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 10)

            HStack(spacing: 8) {
                if transfer.status == .queued && transfer.queuePosition > 0 {
                    Text("#\(transfer.queuePosition)")
                        .foregroundStyle(HushColors.statusWarning)
                }

                Text(transfer.status.displayLabel)
                    .foregroundStyle(statusColor)

                Text("\(pct)%")
                    .foregroundStyle(HushColors.textSecondary)
                    .frame(minWidth: 38, alignment: .trailing)
            }
            .hushMonoTech()

            HStack(spacing: 2) {
                if transfer.status.isActive {
                    Button {
                        Task { await store.pauseTransfer(transfer) }
                    } label: {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(HushGhostButtonStyle(height: 24, horizontalPadding: 6, foregroundColor: HushColors.textSecondary))
                    .help("Pause")
                    .accessibilityLabel("Pause \(transfer.fileName)")
                } else if !transfer.status.isFinished {
                    Button {
                        Task { await store.retryTransfer(transfer) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(HushGhostButtonStyle(height: 24, horizontalPadding: 6, foregroundColor: HushColors.textSecondary))
                    .help("Retry")
                    .accessibilityLabel("Retry \(transfer.fileName)")
                }

                Button {
                    Task { await store.cancelTransfer(transfer) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(HushGhostButtonStyle(height: 24, horizontalPadding: 6, foregroundColor: HushColors.textTertiary))
                .help("Cancel")
                .accessibilityLabel("Cancel \(transfer.fileName)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func transferStatusColor(_ status: SoulseekTransferStatus) -> Color {
        switch status {
        case .transferring, .finished:
            return HushColors.accentPrimary
        case .queued, .gettingStatus, .userLoggedOff:
            return HushColors.statusWarning
        case .paused:
            return HushColors.textTertiary
        case .failed:
            return HushColors.statusError
        }
    }

    // MARK: - Review Tab (Проверить)

    private var reviewTabContent: some View {
        let hasAnything = !store.duplicateConflicts.isEmpty
            || !store.quarantineItems.isEmpty
            || !store.recentImportReports.isEmpty

        return VStack(alignment: .leading, spacing: 20) {
            if !hasAnything {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(HushColors.textTertiary)
                    Text("Всё чисто — в карантине и конфликтах пусто")
                        .hushUITitle()
                        .foregroundStyle(HushColors.textPrimary)
                    Text("Скачанные релизы проверяются и аккуратно импортируются сюда при любых вопросах.")
                        .hushUIBody()
                        .foregroundStyle(HushColors.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 52)
                .background {
                    RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                        .fill(HushColors.bgSurface.opacity(0.55))
                        .overlay {
                            RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                                .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                        }
                }
            } else {
                if !store.duplicateConflicts.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        reviewSectionHeader(title: "Дубли в библиотеке", count: store.duplicateConflicts.count)
                        LazyVStack(spacing: 10) {
                            ForEach(store.duplicateConflicts) { conflict in
                                duplicateConflictCard(conflict)
                            }
                        }
                    }
                }

                if !store.quarantineItems.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        reviewSectionHeader(title: "Карантин", count: store.quarantineItems.count)
                        LazyVStack(spacing: 10) {
                            ForEach(store.quarantineItems) { item in
                                quarantineItemCard(item)
                            }
                        }
                    }
                }

                if !store.recentImportReports.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        reviewSectionHeader(title: "Недавние импорты", count: store.recentImportReports.count)
                        VStack(spacing: 0) {
                            ForEach(Array(store.recentImportReports.enumerated()), id: \.element.id) { index, report in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Image(systemName: "checkmark.circle")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(HushColors.accentPrimary)
                                        Text(report.summaryLine)
                                            .hushUIBody()
                                            .foregroundStyle(HushColors.textPrimary)
                                        Spacer()
                                    }
                                    if !report.tagMismatches.isEmpty {
                                        ForEach(report.tagMismatches, id: \.self) { mismatch in
                                            Text(mismatch)
                                                .hushMonoTech()
                                                .foregroundStyle(HushColors.textTertiary)
                                                .padding(.leading, 20)
                                        }
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)

                                if index < store.recentImportReports.count - 1 {
                                    Rectangle()
                                        .fill(HushColors.borderHairline.opacity(0.6))
                                        .frame(height: 1)
                                        .padding(.leading, 14)
                                }
                            }
                        }
                        .background {
                            RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                                .fill(HushColors.bgSurface)
                                .overlay {
                                    RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                                        .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                                }
                        }
                    }
                }
            }
        }
    }

    private func reviewSectionHeader(title: String, count: Int) -> some View {
        HStack(spacing: 8) {
            Text(title.uppercased())
                .hushMonoDigits(size: 11, weight: .semibold, tracking: 0.6)
                .foregroundStyle(HushColors.textTertiary)
            Text("\(count)")
                .hushMonoDigits(size: 11, weight: .regular, tracking: 0.0)
                .foregroundStyle(HushColors.textTertiary.opacity(0.75))
            Spacer()
        }
        .padding(.horizontal, 2)
    }

    private func duplicateConflictCard(_ conflict: SoulseekDuplicateConflict) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text(conflict.albumTitle)
                    .hushUITitle()
                    .foregroundStyle(HushColors.textPrimary)
                    .lineLimit(1)
                Text("·")
                    .foregroundStyle(HushColors.textTertiary)
                Text(conflict.artist)
                    .hushUIBody()
                    .foregroundStyle(HushColors.textSecondary)
                    .lineLimit(1)

                if conflict.edition == .vinyl {
                    Text("Vinyl")
                        .hushMonoDigits(size: 10, weight: .semibold, tracking: 0.2)
                        .foregroundStyle(HushColors.accentPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background {
                            Capsule().fill(HushColors.accentSubtleBg)
                        }
                }

                Spacer(minLength: 8)

                if conflict.isIdenticalByHash {
                    Text("Файлы идентичны (SHA-256)")
                        .hushMonoDigits(size: 10, weight: .semibold, tracking: 0.1)
                        .foregroundStyle(HushColors.accentPrimary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background {
                            Capsule().fill(HushColors.accentSubtleBg)
                        }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("В библиотеке: \(conflict.existingSummary)")
                    .hushMonoTech()
                    .foregroundStyle(HushColors.textSecondary)
                Text("Скачано: \(conflict.incomingSummary)")
                    .hushMonoTech()
                    .foregroundStyle(HushColors.textPrimary)
            }

            HStack(spacing: 8) {
                Button("Оставить старый") {
                    Task { await store.resolveDuplicate(conflict, resolution: .keepExisting) }
                }
                .buttonStyle(HushSecondaryButtonStyle(height: 28, horizontalPadding: 12))

                Button("Заменить") {
                    Task { await store.resolveDuplicate(conflict, resolution: .replaceExisting) }
                }
                .buttonStyle(HushPrimaryButtonStyle(height: 28, horizontalPadding: 12))

                Button("Держать обе редакции") {
                    Task { await store.resolveDuplicate(conflict, resolution: .keepBothEditions) }
                }
                .buttonStyle(HushGhostButtonStyle(height: 28, horizontalPadding: 10, foregroundColor: HushColors.textSecondary))

                Spacer()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                .fill(HushColors.bgSurface)
                .overlay {
                    RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                        .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                }
        }
    }

    private func quarantineItemCard(_ item: SoulseekQuarantineItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(item.displayName)
                    .hushUITitle()
                    .foregroundStyle(HushColors.textPrimary)
                    .lineLimit(1)

                if item.isVinyl {
                    Text("Vinyl")
                        .hushMonoDigits(size: 10, weight: .semibold, tracking: 0.2)
                        .foregroundStyle(HushColors.accentPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background {
                            Capsule().fill(HushColors.accentSubtleBg)
                        }
                }

                Spacer()
            }

            Text(item.reason)
                .hushUIBody()
                .foregroundStyle(HushColors.statusWarning)

            HStack(spacing: 8) {
                Button("Импортировать всё равно") {
                    Task { await store.importQuarantinedAnyway(item) }
                }
                .buttonStyle(HushSecondaryButtonStyle(height: 28, horizontalPadding: 12))
                .disabled(!hasLibraryFolder)

                Button("В Finder") {
                    store.revealInFinder(path: item.stagedFolderPath)
                }
                .buttonStyle(HushGhostButtonStyle(height: 28, horizontalPadding: 10, foregroundColor: HushColors.textSecondary))

                Button("Удалить") {
                    Task { await store.deleteQuarantined(item) }
                }
                .buttonStyle(HushGhostButtonStyle(height: 28, horizontalPadding: 10, foregroundColor: HushColors.statusError))

                Spacer()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                .fill(HushColors.bgSurface)
                .overlay {
                    RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                        .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                }
        }
    }

    // MARK: - Wishlist Tab

    private var wishlistTabContent: some View {
        @Bindable var bindableStore = store
        let trimmedWish = store.newWishText.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("Nicotine+ periodically re-runs wishlist queries in the background")
                    .hushUIBody()
                    .foregroundStyle(HushColors.textSecondary)
                if store.wishlistIntervalSeconds > 0 {
                    Text(formatWishlistInterval(store.wishlistIntervalSeconds))
                        .hushMonoTech()
                        .foregroundStyle(HushColors.textTertiary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background {
                            Capsule()
                                .fill(HushColors.bgSurface)
                                .overlay {
                                    Capsule().strokeBorder(HushColors.borderHairline, lineWidth: 1)
                                }
                        }
                }
                Spacer()
            }

            HStack(spacing: 10) {
                TextField("Add artist or album query…", text: $bindableStore.newWishText)
                    .textFieldStyle(.plain)
                    .hushUIBody()
                    .foregroundStyle(HushColors.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background {
                        RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)
                            .fill(HushColors.bgSurface)
                            .overlay {
                                RoundedRectangle(cornerRadius: HushLayout.controlCornerRadius, style: .continuous)
                                    .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                            }
                    }
                    .onSubmit {
                        Task { await store.addWish(trimmedWish) }
                    }

                Button("Add") {
                    Task { await store.addWish(trimmedWish) }
                }
                .buttonStyle(HushPrimaryButtonStyle(height: 36, horizontalPadding: 16))
                .disabled(trimmedWish.isEmpty)
            }

            if store.wishlistItems.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "bookmark")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(HushColors.textTertiary)
                    Text("Your wishlist is empty")
                        .hushUITitle()
                        .foregroundStyle(HushColors.textPrimary)
                    Text("Save rare releases here to re-check Soulseek automatically.")
                        .hushUIBody()
                        .foregroundStyle(HushColors.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 52)
                .background {
                    RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                        .fill(HushColors.bgSurface.opacity(0.55))
                        .overlay {
                            RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                                .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                        }
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.wishlistItems.enumerated()), id: \.element) { index, item in
                        HStack(spacing: 12) {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(HushColors.textTertiary)
                            Text(item)
                                .hushUITitle()
                                .foregroundStyle(HushColors.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 12)
                            Button("Search Now") {
                                Task { await store.searchWish(item) }
                            }
                            .buttonStyle(HushGhostButtonStyle(height: 28, horizontalPadding: 10, foregroundColor: HushColors.accentPrimary))

                            Button("Remove") {
                                Task { await store.removeWish(item) }
                            }
                            .buttonStyle(HushGhostButtonStyle(height: 28, horizontalPadding: 10, foregroundColor: HushColors.textTertiary))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)

                        if index < store.wishlistItems.count - 1 {
                            Rectangle()
                                .fill(HushColors.borderHairline)
                                .frame(height: 1)
                                .padding(.leading, 14)
                        }
                    }
                }
                .background {
                    RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                        .fill(HushColors.bgSurface)
                        .overlay {
                            RoundedRectangle(cornerRadius: HushLayout.popoverCornerRadius, style: .continuous)
                                .strokeBorder(HushColors.borderHairline, lineWidth: 1)
                        }
                }
            }
        }
    }

    private func formatWishlistInterval(_ seconds: Int) -> String {
        if seconds >= 3600 && seconds % 3600 == 0 {
            return "Every \(seconds / 3600)h"
        } else if seconds >= 60 {
            return "Every \(seconds / 60)m"
        } else {
            return "Every \(seconds)s"
        }
    }
}
