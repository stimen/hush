import Observation
import SwiftUI

/// Editorial Vinyl Sleeve — Soulseek P2P client screen (`Search`, `Downloads`, `Verify`, `Wishlist`).
/// Reuses all `SoulseekStore` business logic with strict 0pt Swiss editorial geometry,
/// full Light/Dark palette support, and complete `EN` / `RU` localization.
@MainActor
public struct EditorialSoulseekView: View {
    public let store: SoulseekStore
    public let hasLibraryFolder: Bool
    public let topClearance: CGFloat
    public let focusSearchRequestID: Int

    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var subTabNamespace

    @State private var expandedAlbumIDs: Set<String> = []
    @State private var dismissedNoShareWarning: Bool = false
    @State private var dismissedLibrarySyncNotice: String?
    @State private var dismissedErrorMessage: String?
    @State private var qualityInspectionRequest: QualityInspectionRequest?
    @FocusState private var isSearchFocused: Bool
    @FocusState private var isWishFocused: Bool

    public init(
        store: SoulseekStore,
        hasLibraryFolder: Bool = true,
        topClearance: CGFloat = 0,
        focusSearchRequestID: Int = 0
    ) {
        self.store = store
        self.hasLibraryFolder = hasLibraryFolder
        self.topClearance = topClearance
        self.focusSearchRequestID = focusSearchRequestID
    }

    public var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
                headerSection
                engineStatusSection
                inlineNoticesSection
                subTabSwitcher

                switch store.selectedTab {
                case .search:
                    searchTabContent
                case .downloads:
                    downloadsTabContent
                case .review:
                    verifyTabContent
                case .wishlist:
                    wishlistTabContent
                }
            }
            .padding(.top, max(topClearance, EditorialVinylSpacing.gutterLG))
            .padding(.horizontal, EditorialVinylSpacing.pageMargin)
            .padding(.bottom, EditorialVinylSpacing.gutterXL)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(palette.canvas)
        .task {
            store.startMonitoring()
        }
        .onChange(of: focusSearchRequestID) { _, _ in
            store.selectedTab = .search
            isSearchFocused = true
        }
        .sheet(item: $qualityInspectionRequest) { req in
            EditorialQualityReportSheet(request: req) {
                qualityInspectionRequest = nil
            }
            .environment(\.editorialPalette, palette)
            .environment(\.l10n, l10n)
        }
    }

    // MARK: - Editorial Header

    private var headerSection: some View {
        HStack(alignment: .firstTextBaseline, spacing: EditorialVinylSpacing.gutterMD) {
            Text(l10n.navSoulseek)
                .editorialDisplayLG()
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)

            if store.activeTransferCount > 0 {
                EditorialNumericBadge("\(store.activeTransferCount) ACT", inverted: true)
            } else {
                Text(l10n.subtitleSoulseek)
                    .editorialLabelMD()
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: EditorialVinylSpacing.gutterMD)

            EditorialOutlineButton(l10n.slskRefresh, systemImage: "arrow.clockwise") {
                Task { await store.refreshStatus() }
            }
        }
        .padding(.bottom, EditorialVinylSpacing.gutterMD)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.borderPrimary)
                .frame(height: EditorialVinylSpacing.borderPrimary)
        }
    }

    // MARK: - Engine Status Bar

    @ViewBuilder
    private var engineStatusSection: some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
            switch store.engineState {
            case .connected(let status):
                statusStrip(
                    markerColor: palette.vermilion,
                    text: l10n.slskConnected(version: status.nicotineVersion, username: status.username),
                    textColor: palette.textPrimary
                ) {
                    EditorialNumericBadge("ONLINE", inverted: true)
                }

                if status.sharing.isEmpty && !dismissedNoShareWarning {
                    statusStrip(
                        markerColor: palette.textMuted,
                        text: l10n.slskNoShareWarning,
                        textColor: palette.textSecondary
                    ) {
                        Button(l10n.actionDismiss) {
                            dismissedNoShareWarning = true
                        }
                        .buttonStyle(EditorialTactileButtonStyle())
                        .editorialLabelSM()
                        .foregroundStyle(palette.textMuted)
                        .hushPointerCursor()
                    }
                }

            case .offline:
                statusStrip(
                    markerColor: palette.vermilion.opacity(0.6),
                    text: l10n.slskOffline,
                    textColor: palette.textSecondary
                ) {
                    EmptyView()
                }

            case .pluginNotEnabled:
                statusStrip(
                    markerColor: palette.vermilion,
                    text: l10n.slskPluginDisabled,
                    textColor: palette.textSecondary
                ) {
                    EmptyView()
                }

            case .notRunning(let isInstalled):
                statusStrip(
                    markerColor: isInstalled ? palette.textMuted : palette.vermilion,
                    text: isInstalled ? l10n.slskNotRunning : l10n.slskNotInstalled,
                    textColor: palette.textSecondary
                ) {
                    if isInstalled {
                        EditorialPrimaryButton(
                            store.isLaunchingEngine ? l10n.slskStarting : l10n.slskStartBackground,
                            systemImage: store.isLaunchingEngine ? nil : "play.fill",
                            isDisabled: store.isLaunchingEngine
                        ) {
                            Task { await store.launchEngineHeadless() }
                        }
                    }
                }

            case .checking:
                statusStrip(
                    markerColor: palette.textMuted,
                    text: l10n.slskChecking,
                    textColor: palette.textMuted
                ) {
                    ProgressView()
                        .controlSize(.small)
                }

            case .error(let message):
                statusStrip(
                    markerColor: palette.vermilion,
                    text: message,
                    textColor: palette.textPrimary
                ) {
                    EditorialOutlineButton(l10n.slskRetry) {
                        Task { await store.refreshStatus() }
                    }
                }
            }
        }
    }

    private func statusStrip<Trailing: View>(
        markerColor: Color,
        text: String,
        textColor: Color,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: EditorialVinylSpacing.gutterMD) {
            Rectangle()
                .fill(markerColor)
                .frame(width: 8, height: 8)

            Text(text)
                .font(EditorialVinylFont.labelSM(size: 11))
                .foregroundStyle(textColor)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            trailing()
        }
        .padding(.horizontal, EditorialVinylSpacing.gutterMD)
        .padding(.vertical, EditorialVinylSpacing.gutterSM + 2)
        .background(palette.surfaceElevated)
        .overlay {
            Rectangle()
                .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
        }
    }

    // MARK: - Inline Notices

    @ViewBuilder
    private var inlineNoticesSection: some View {
        if let notice = store.librarySyncNotice, notice != dismissedLibrarySyncNotice {
            statusStrip(markerColor: palette.controlFill, text: notice, textColor: palette.textPrimary) {
                Button(l10n.actionDismiss) {
                    dismissedLibrarySyncNotice = notice
                }
                .buttonStyle(EditorialTactileButtonStyle())
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
                .hushPointerCursor()
            }
        }

        if let error = store.errorMessage, error != dismissedErrorMessage {
            statusStrip(markerColor: palette.vermilion, text: error, textColor: palette.textPrimary) {
                Button(l10n.actionDismiss) {
                    dismissedErrorMessage = error
                }
                .buttonStyle(EditorialTactileButtonStyle())
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
                .hushPointerCursor()
            }
        }
    }

    // MARK: - Rectangular Sub-Tab Switcher

    private var subTabSwitcher: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: EditorialVinylSpacing.gutterXS) {
                editorialTabChip(.search, title: l10n.slskTabSearch, count: nil)
                editorialTabChip(
                    .downloads,
                    title: l10n.slskTabDownloads,
                    count: store.activeTransferCount > 0 ? store.activeTransferCount : nil
                )
                editorialTabChip(
                    .review,
                    title: l10n.slskTabVerify,
                    count: store.reviewBadgeCount > 0 ? store.reviewBadgeCount : nil
                )
                editorialTabChip(
                    .wishlist,
                    title: l10n.slskTabWishlist,
                    count: store.wishlistItems.isEmpty ? nil : store.wishlistItems.count
                )
            }
        }
    }

    private func editorialTabChip(_ tab: SoulseekStore.Tab, title: String, count: Int?) -> some View {
        let isSelected = store.selectedTab == tab

        return Button {
            // Hard cut (0 ms) on tab content below; only the active indicator background moves locally.
            store.selectedTab = tab
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .editorialLabelSM()
                    .lineLimit(1)

                if let count {
                    Text("\(count)")
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .monospacedDigit()
                        .editorialNumericTransition(value: count)
                        .foregroundStyle(isSelected ? palette.vermilion : palette.textMuted)
                }
            }
            .foregroundStyle(isSelected ? palette.controlOnFill : palette.textPrimary)
            .padding(.horizontal, EditorialVinylSpacing.gutterMD)
            .frame(height: 30)
            .background {
                ZStack {
                    Rectangle()
                        .fill(palette.canvas)
                    if isSelected {
                        Rectangle()
                            .fill(palette.controlFill)
                            .matchedGeometryEffect(id: "soulseek.subtab.fill", in: subTabNamespace)
                    }
                }
                .animation(
                    EditorialVinylMotion.animation(
                        EditorialVinylMotion.segmentIndicator,
                        reduceMotion: reduceMotion
                    ),
                    value: store.selectedTab
                )
            }
            .overlay {
                Rectangle()
                    .strokeBorder(
                        isSelected ? palette.controlFill : palette.borderPrimary,
                        lineWidth: EditorialVinylSpacing.borderSecondary
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle())
        .hushPointerCursor()
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Search Tab

    private var searchTabContent: some View {
        @Bindable var bindableStore = store
        let ranked = store.rankedResults
        let totalReleases = ranked.allCards.count
        let trimmedQuery = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterMD) {
            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                HStack(spacing: EditorialVinylSpacing.gutterSM) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isSearchFocused ? palette.textPrimary : palette.textMuted)

                    TextField(l10n.slskSearchPlaceholder, text: $bindableStore.searchQuery)
                        .textFieldStyle(.plain)
                        .editorialLabelSM()
                        .foregroundStyle(palette.textPrimary)
                        .focused($isSearchFocused)
                        .onSubmit {
                            Task { await store.submitSearch() }
                        }

                    if !store.searchQuery.isEmpty {
                        Button {
                            store.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.textMuted)
                                .frame(width: 16, height: 16)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(l10n.actionClear)
                    }
                }
                .padding(.horizontal, EditorialVinylSpacing.gutterSM + 2)
                .frame(height: 34)
                .background(palette.surfaceElevated)
                .overlay {
                    Rectangle()
                        .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                }

                EditorialOutlineButton("", systemImage: "bookmark") {
                    Task { await store.addWish(trimmedQuery) }
                }
                .disabled(trimmedQuery.isEmpty)
                .opacity(trimmedQuery.isEmpty ? 0.42 : 1.0)
                .help(l10n.slskSaveToWishlistHelp)
                .accessibilityLabel(l10n.slskSaveToWishlistHelp)

                if store.isSearching {
                    EditorialOutlineButton(l10n.slskStopButton, systemImage: "stop.fill", isActive: true) {
                        Task { await store.stopCurrentSearch() }
                    }
                } else {
                    EditorialPrimaryButton(l10n.slskSearchButton, isDisabled: trimmedQuery.isEmpty) {
                        Task { await store.submitSearch() }
                    }
                }
            }

            searchFilterAndSortSection(totalReleases: totalReleases)

            if ranked.isEmpty {
                searchEmptyState
            } else {
                VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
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

    private var searchEmptyState: some View {
        VStack(spacing: EditorialVinylSpacing.gutterSM) {
            if store.isSearching {
                ProgressView()
                    .controlSize(.regular)
                Text(l10n.slskSearchingPeers)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textSecondary)
            } else if !store.rawResults.isEmpty {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(palette.textMuted)
                Text(l10n.slskNoMatchingTitle)
                    .editorialHeadlineMD()
                    .foregroundStyle(palette.textPrimary)
                Text(l10n.slskNoMatchingMessage)
                    .font(EditorialVinylFont.bodyMD(size: 13))
                    .foregroundStyle(palette.textSecondary)
                    .multilineTextAlignment(.center)
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(palette.textMuted)
                Text(l10n.slskSearchEmptyTitle)
                    .editorialHeadlineMD()
                    .foregroundStyle(palette.textPrimary)
                Text(l10n.slskSearchEmptyMessage)
                    .font(EditorialVinylFont.bodyMD(size: 13))
                    .foregroundStyle(palette.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.vertical, 52)
        .padding(.horizontal, EditorialVinylSpacing.gutterLG)
        .frame(maxWidth: .infinity)
        .background(palette.surfaceDim.opacity(0.45))
        .overlay {
            Rectangle()
                .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
        }
    }

    // MARK: - Search Filters (Sample Rate / Bit Depth / Clean / Slot / Edition) & Sorting

    private func searchFilterAndSortSection(totalReleases: Int) -> some View {
        let isRU = l10n.language == .ru
        let unfilteredCount = store.unfilteredRankedCount

        return VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterXS + 2) {
            // Row 1: Sample Rate & Bit-Depth Chips + Exact Frequency Dropdown + Sort Order Menu
            HStack(spacing: EditorialVinylSpacing.gutterXS) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: EditorialVinylSpacing.gutterXS) {
                        ForEach(SoulseekSampleRateFilter.quickChips) { rateFilter in
                            filterChipButton(
                                title: rateFilter.label(l10n: l10n),
                                isSelected: store.releaseFilters.sampleRateFilter == rateFilter
                            ) {
                                store.releaseFilters.sampleRateFilter = rateFilter
                            }
                        }

                        exactSampleRateMenu
                    }
                }

                Spacer(minLength: EditorialVinylSpacing.gutterXS)

                releaseSortMenu(isRU: isRU)
            }

            // Row 2: Practical Audiophile Filters (Free Slot, Verified Clean, Edition, Singles, All Audio) + Count
            HStack(spacing: EditorialVinylSpacing.gutterXS) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: EditorialVinylSpacing.gutterXS) {
                        filterChipButton(
                            title: l10n.slskFilterFreeSlot,
                            isSelected: store.releaseFilters.freeSlotOnly
                        ) {
                            store.releaseFilters.freeSlotOnly.toggle()
                        }

                        filterChipButton(
                            title: l10n.slskFilterCleanOnly,
                            isSelected: store.releaseFilters.verifiedCleanOnly
                        ) {
                            store.releaseFilters.verifiedCleanOnly.toggle()
                        }

                        editionFilterMenu

                        filterChipButton(
                            title: l10n.slskFilterSingles,
                            isSelected: store.releaseFilters.includeSingles
                        ) {
                            store.releaseFilters.includeSingles.toggle()
                        }

                        filterChipButton(
                            title: l10n.slskFilterAllAudio,
                            isSelected: store.releaseFilters.allowNonFLAC
                        ) {
                            store.releaseFilters.allowNonFLAC.toggle()
                        }

                        if !store.releaseFilters.isDefault {
                            Button {
                                store.resetReleaseFilters()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .semibold))
                                    Text(l10n.slskResetFilters)
                                        .font(EditorialVinylFont.labelSM(size: 10))
                                }
                                .foregroundStyle(palette.vermilion)
                                .padding(.horizontal, EditorialVinylSpacing.gutterSM)
                                .frame(height: 26)
                                .overlay {
                                    Rectangle()
                                        .strokeBorder(palette.vermilion.opacity(0.65), lineWidth: 1)
                                }
                            }
                            .buttonStyle(EditorialTactileButtonStyle())
                            .hushPointerCursor()
                            .accessibilityLabel(l10n.slskResetFilters)
                        }
                    }
                }

                Spacer(minLength: EditorialVinylSpacing.gutterSM)

                if !store.rawResults.isEmpty || store.isSearching {
                    let countText: String = (!store.releaseFilters.isDefault && unfilteredCount > totalReleases)
                        ? (isRU ? "\(totalReleases) ИЗ \(unfilteredCount)" : "\(totalReleases) OF \(unfilteredCount)")
                        : l10n.slskReleasesCount(totalReleases)
                    Text(countText)
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .foregroundStyle(palette.textSecondary)
                        .monospacedDigit()
                        .editorialNumericTransition(value: countText)
                        .fixedSize()
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func filterChipButton(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(EditorialVinylFont.labelSM(size: 10))
                .foregroundStyle(isSelected ? palette.controlOnFill : palette.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, EditorialVinylSpacing.gutterSM + 2)
                .frame(height: 26)
                .background(isSelected ? palette.controlFill : palette.canvas)
                .overlay {
                    Rectangle()
                        .strokeBorder(
                            isSelected ? palette.borderPrimary : palette.borderHairline,
                            lineWidth: 1
                        )
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(EditorialTactileButtonStyle())
        .hushPointerCursor()
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var exactSampleRateMenu: some View {
        let current = store.releaseFilters.sampleRateFilter
        let isExact = current.isExactRateChoice
        let title = isExact ? current.label(l10n: l10n) : l10n.slskFilterExactRateMenu

        return Menu {
            Button {
                store.releaseFilters.sampleRateFilter = .all
            } label: {
                if current == .all {
                    Label(l10n.slskFilterAllRates, systemImage: "checkmark")
                } else {
                    Text(l10n.slskFilterAllRates)
                }
            }
            Divider()
            ForEach(SoulseekSampleRateFilter.exactRates) { option in
                Button {
                    store.releaseFilters.sampleRateFilter = option
                } label: {
                    if current == option {
                        Label(option.label(l10n: l10n), systemImage: "checkmark")
                    } else {
                        Text(option.label(l10n: l10n))
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .foregroundStyle(isExact ? palette.controlOnFill : palette.textPrimary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(isExact ? palette.controlOnFill : palette.textMuted)
            }
            .padding(.horizontal, EditorialVinylSpacing.gutterSM + 2)
            .frame(height: 26)
            .background(isExact ? palette.controlFill : palette.canvas)
            .overlay {
                Rectangle()
                    .strokeBorder(isExact ? palette.borderPrimary : palette.borderHairline, lineWidth: 1)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var editionFilterMenu: some View {
        let current = store.releaseFilters.editionFilter
        let isActive = current != .all

        return Menu {
            ForEach(SoulseekEditionFilter.allCases) { option in
                Button {
                    store.releaseFilters.editionFilter = option
                } label: {
                    if current == option {
                        Label(option.label(l10n: l10n), systemImage: "checkmark")
                    } else {
                        Text(option.label(l10n: l10n))
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(current.label(l10n: l10n))
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .foregroundStyle(isActive ? palette.controlOnFill : palette.textPrimary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(isActive ? palette.controlOnFill : palette.textMuted)
            }
            .padding(.horizontal, EditorialVinylSpacing.gutterSM + 2)
            .frame(height: 26)
            .background(isActive ? palette.controlFill : palette.canvas)
            .overlay {
                Rectangle()
                    .strokeBorder(isActive ? palette.borderPrimary : palette.borderHairline, lineWidth: 1)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func releaseSortMenu(isRU: Bool) -> some View {
        Menu {
            ForEach(SoulseekReleaseSortOrder.allCases) { order in
                Button {
                    store.releaseSortOrder = order
                } label: {
                    if store.releaseSortOrder == order {
                        Label(order.label(isRU: isRU), systemImage: "checkmark")
                    } else {
                        Text(order.label(isRU: isRU))
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(palette.textMuted)
                Text(store.releaseSortOrder.label(isRU: isRU))
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(palette.textMuted)
            }
            .padding(.horizontal, EditorialVinylSpacing.gutterSM + 2)
            .frame(height: 26)
            .background(palette.surfaceElevated)
            .overlay {
                Rectangle()
                    .strokeBorder(palette.borderPrimary, lineWidth: 1)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func releaseSection(title: String, cards: [SoulseekReleaseCard]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                Text(title.uppercased())
                    .editorialLabelSM()
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Text("\(cards.count)")
                    .editorialLabelSM()
                    .foregroundStyle(palette.textMuted)
                    .monospacedDigit()
            }
            .padding(.bottom, EditorialVinylSpacing.gutterXS)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(palette.borderPrimary)
                    .frame(height: EditorialVinylSpacing.borderPrimary)
            }

            VStack(spacing: 0) {
                ForEach(cards) { card in
                    releaseRow(card)
                }
            }
            .overlay(alignment: .leading) {
                Rectangle().fill(palette.borderHairline).frame(width: 1)
            }
            .overlay(alignment: .trailing) {
                Rectangle().fill(palette.borderHairline).frame(width: 1)
            }
        }
    }

    private func releaseRow(_ card: SoulseekReleaseCard) -> some View {
        let isExpanded = expandedAlbumIDs.contains(card.id)
        let isQueued = store.queuedAlbumIDs.contains(card.id) || store.queuedAlbumIDs.contains(card.bestPeer.album.id)
        let bestAlbum = card.bestPeer.album

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterMD) {
                Button {
                    if isExpanded {
                        expandedAlbumIDs.remove(card.id)
                    } else {
                        expandedAlbumIDs.insert(card.id)
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.textMuted)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hushPointerCursor()
                .accessibilityLabel(isExpanded ? "Collapse \(card.displayTitle)" : "Expand \(card.displayTitle)")

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: EditorialVinylSpacing.gutterSM) {
                        Text(card.displayTitle.uppercased())
                            .editorialHeadlineMD()
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)

                        if let badge = card.edition.badge {
                            EditorialNumericBadge(badge, inverted: true)
                        }
                        if let tag = card.releaseTag {
                            inlineTag(tag, color: palette.textSecondary)
                        }
                        if card.isIncomplete {
                            inlineTag(l10n.slskIncomplete, color: palette.vermilion)
                        }
                        if case .suspicious = card.honesty {
                            inlineTag(l10n.slskSuspicious, color: palette.vermilion)
                        } else if case .unconfirmed = card.honesty {
                            inlineTag(l10n.slskUnconfirmed, color: palette.textMuted)
                        }
                    }

                    Text(card.explanationLine)
                        .font(EditorialVinylFont.bodyMD(size: 12))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)

                    HStack(spacing: EditorialVinylSpacing.gutterSM) {
                        Text(bestAlbum.username)
                            .foregroundStyle(palette.textSecondary)
                        Text("·").foregroundStyle(palette.textMuted)
                        Text(l10n.tracksPlainCount(bestAlbum.files.count))
                            .foregroundStyle(palette.textSecondary)
                        Text("·").foregroundStyle(palette.textMuted)
                        Text(TimeFormatting.formatFileSize(bestAlbum.totalSize))
                            .foregroundStyle(palette.textSecondary)
                        if bestAlbum.uploadSpeed > 0 {
                            Text("·").foregroundStyle(palette.textMuted)
                            Text("\(TimeFormatting.formatFileSize(Int64(bestAlbum.uploadSpeed)))/s")
                                .foregroundStyle(palette.textMuted)
                        }
                        if !card.alternativePeers.isEmpty {
                            Text("·").foregroundStyle(palette.textMuted)
                            Text(l10n.slskExtraPeers(card.alternativePeers.count).uppercased())
                                .foregroundStyle(palette.vermilion)
                        }
                    }
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .monospacedDigit()
                    .lineLimit(1)
                }

                Spacer(minLength: EditorialVinylSpacing.gutterSM)

                if isQueued {
                    EditorialNumericBadge(l10n.slskQueued, inverted: false)
                } else {
                    EditorialPrimaryButton(l10n.slskDownload, isDisabled: !hasLibraryFolder) {
                        Task { await store.downloadRelease(card) }
                    }
                }
            }
            .padding(.horizontal, EditorialVinylSpacing.gutterMD)
            .padding(.vertical, EditorialVinylSpacing.gutterSM + 4)
            .background(isExpanded ? palette.surfaceDim : palette.canvas)

            if isExpanded {
                Rectangle().fill(palette.borderHairline).frame(height: 1)

                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(bestAlbum.files.enumerated()), id: \.element.id) { index, file in
                        HStack(spacing: EditorialVinylSpacing.gutterMD) {
                            Text(file.fileName)
                                .font(EditorialVinylFont.bodyMD(size: 12))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: EditorialVinylSpacing.gutterSM)
                            if let spec = trackSpecLabel(for: file) {
                                Text(spec)
                                    .font(EditorialVinylFont.labelSM(size: 10))
                                    .foregroundStyle(palette.textMuted)
                                    .monospacedDigit()
                            }
                            Text(TimeFormatting.formatFileSize(file.size))
                                .font(EditorialVinylFont.labelSM(size: 10))
                                .foregroundStyle(palette.textSecondary)
                                .monospacedDigit()
                                .frame(minWidth: 68, alignment: .trailing)
                        }
                        .padding(.horizontal, EditorialVinylSpacing.gutterLG)
                        .padding(.vertical, 6)

                        if index < bestAlbum.files.count - 1 {
                            Rectangle()
                                .fill(palette.borderHairline)
                                .frame(height: 1)
                                .padding(.leading, EditorialVinylSpacing.gutterLG)
                        }
                    }
                }
                .background(palette.surfaceElevated)

                if !card.alternativePeers.isEmpty {
                    Rectangle().fill(palette.borderHairline).frame(height: 1)

                    VStack(alignment: .leading, spacing: 0) {
                        Text(l10n.slskOtherPeers)
                            .font(EditorialVinylFont.labelSM(size: 10))
                            .tracking(0.8)
                            .foregroundStyle(palette.textMuted)
                            .padding(.horizontal, EditorialVinylSpacing.gutterLG)
                            .padding(.vertical, EditorialVinylSpacing.gutterXS + 2)

                        ForEach(Array(card.alternativePeers.enumerated()), id: \.element.id) { index, peer in
                            let peerQueued = store.queuedAlbumIDs.contains(peer.album.id)
                            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                                Text(peer.album.username)
                                    .font(EditorialVinylFont.labelSM(size: 11))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                Text(TimeFormatting.formatFileSize(peer.album.totalSize))
                                    .font(EditorialVinylFont.labelSM(size: 10))
                                    .foregroundStyle(palette.textSecondary)
                                    .monospacedDigit()
                                if peer.album.freeSlots {
                                    Text(l10n.slskFreeSlot.uppercased())
                                        .font(EditorialVinylFont.labelSM(size: 10))
                                        .foregroundStyle(palette.vermilion)
                                } else if peer.album.queueLength > 0 {
                                    Text(l10n.slskPeerQueue(peer.album.queueLength).uppercased())
                                        .font(EditorialVinylFont.labelSM(size: 10))
                                        .foregroundStyle(palette.textMuted)
                                        .monospacedDigit()
                                }
                                Spacer(minLength: EditorialVinylSpacing.gutterSM)
                                if peerQueued {
                                    Text(l10n.slskQueued)
                                        .font(EditorialVinylFont.labelSM(size: 10))
                                        .foregroundStyle(palette.textMuted)
                                } else {
                                    EditorialOutlineButton(l10n.slskChoosePeer) {
                                        Task { await store.downloadRelease(card, peer: peer) }
                                    }
                                    .disabled(!hasLibraryFolder)
                                }
                            }
                            .padding(.horizontal, EditorialVinylSpacing.gutterLG)
                            .padding(.vertical, 6)

                            if index < card.alternativePeers.count - 1 {
                                Rectangle()
                                    .fill(palette.borderHairline)
                                    .frame(height: 1)
                                    .padding(.leading, EditorialVinylSpacing.gutterLG)
                            }
                        }
                    }
                    .background(palette.surfaceDim.opacity(0.65))
                }
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.borderHairline).frame(height: 1)
        }
    }

    private func inlineTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(EditorialVinylFont.labelSM(size: 9))
            .tracking(0.6)
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay {
                Rectangle()
                    .strokeBorder(color.opacity(0.65), lineWidth: 1)
            }
    }

    private func trackSpecLabel(for file: SoulseekSearchFile) -> String? {
        var parts: [String] = []
        if let depth = file.bitDepth, depth > 0 {
            parts.append("\(depth)")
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

        return VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterMD) {
            HStack(spacing: EditorialVinylSpacing.gutterMD) {
                Text(l10n.slskDownloadsSummary(albums: groups.count, active: store.activeTransferCount))
                    .editorialLabelSM()
                    .foregroundStyle(palette.textSecondary)
                    .monospacedDigit()
                Spacer()
                if hasFinished {
                    EditorialOutlineButton(l10n.slskClearFinished) {
                        Task { await store.clearFinished() }
                    }
                }
            }

            if groups.isEmpty {
                emptyBlock(
                    systemImage: "arrow.down.circle",
                    title: l10n.slskDownloadsEmptyTitle,
                    message: l10n.slskDownloadsEmptyMessage
                )
            } else {
                VStack(spacing: EditorialVinylSpacing.gutterMD) {
                    ForEach(groups) { group in
                        transferGroupCard(group)
                    }
                }
            }
        }
    }

    private func transferGroupCard(_ group: SoulseekTransferGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
                HStack(alignment: .center, spacing: EditorialVinylSpacing.gutterMD) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.displayTitle.uppercased())
                            .editorialHeadlineMD()
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)

                        HStack(spacing: EditorialVinylSpacing.gutterSM) {
                            Text(group.username)
                            Text("·")
                            Text("\(group.completedCount)/\(group.transfers.count)")
                            Text("·")
                            Text("\(TimeFormatting.formatFileSize(group.transferredBytes)) / \(TimeFormatting.formatFileSize(group.totalSize))")
                            if group.totalSpeed > 0 {
                                Text("·")
                                Text("\(TimeFormatting.formatFileSize(group.totalSpeed))/s")
                                    .foregroundStyle(palette.vermilion)
                            } else if group.minQueuePosition > 0 {
                                Text("·")
                                Text("#\(group.minQueuePosition)")
                                    .foregroundStyle(palette.textMuted)
                            }
                        }
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .foregroundStyle(palette.textSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                    }

                    Spacer(minLength: EditorialVinylSpacing.gutterSM)

                    HStack(spacing: EditorialVinylSpacing.gutterXS) {
                        if group.activeCount > 0 {
                            EditorialOutlineButton(l10n.actionPause, systemImage: "pause.fill") {
                                Task { await store.pauseGroup(group) }
                            }
                        }
                        EditorialOutlineButton("", systemImage: "xmark") {
                            Task { await store.cancelGroup(group) }
                        }
                        .accessibilityLabel("\(l10n.actionCancel) \(group.displayTitle)")
                    }
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(palette.borderHairline)
                            .frame(height: 2)
                        Rectangle()
                            .fill(palette.vermilion)
                            .frame(width: max(0, geo.size.width * CGFloat(group.progress)), height: 2)
                    }
                }
                .frame(height: 2)
            }
            .padding(EditorialVinylSpacing.gutterMD)
            .background(palette.surfaceElevated)

            Rectangle().fill(palette.borderHairline).frame(height: 1)

            VStack(spacing: 0) {
                ForEach(Array(group.transfers.enumerated()), id: \.element.id) { index, transfer in
                    transferRow(transfer)
                    if index < group.transfers.count - 1 {
                        Rectangle()
                            .fill(palette.borderHairline)
                            .frame(height: 1)
                    }
                }
            }
        }
        .overlay {
            Rectangle()
                .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
        }
    }

    private func transferRow(_ transfer: SoulseekTransfer) -> some View {
        let pct = Int((min(1.0, max(0.0, transfer.progress)) * 100.0).rounded())

        return HStack(spacing: EditorialVinylSpacing.gutterMD) {
            Text(transfer.fileName)
                .font(EditorialVinylFont.bodyMD(size: 12))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: EditorialVinylSpacing.gutterSM)

            if transfer.status == .queued && transfer.queuePosition > 0 {
                Text("#\(transfer.queuePosition)")
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .foregroundStyle(palette.textMuted)
                    .monospacedDigit()
            }

            Text(transfer.status.displayLabel.uppercased())
                .font(EditorialVinylFont.labelSM(size: 10))
                .foregroundStyle(transferStatusColor(transfer.status))

            Text("\(pct)%")
                .font(EditorialVinylFont.labelSM(size: 10))
                .foregroundStyle(palette.textSecondary)
                .monospacedDigit()
                .frame(minWidth: 36, alignment: .trailing)

            HStack(spacing: 4) {
                if transfer.status.isActive {
                    Button {
                        Task { await store.pauseTransfer(transfer) }
                    } label: {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 10, weight: .medium))
                            .frame(width: 22, height: 22)
                            .foregroundStyle(palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .hushPointerCursor()
                    .accessibilityLabel("\(l10n.actionPause) \(transfer.fileName)")
                } else if !transfer.status.isFinished {
                    Button {
                        Task { await store.retryTransfer(transfer) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .medium))
                            .frame(width: 22, height: 22)
                            .foregroundStyle(palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .hushPointerCursor()
                    .accessibilityLabel("\(l10n.slskRetry) \(transfer.fileName)")
                }

                Button {
                    Task { await store.cancelTransfer(transfer) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .frame(width: 22, height: 22)
                        .foregroundStyle(palette.textMuted)
                }
                .buttonStyle(.plain)
                .hushPointerCursor()
                .accessibilityLabel("\(l10n.actionCancel) \(transfer.fileName)")
            }
        }
        .padding(.horizontal, EditorialVinylSpacing.gutterMD)
        .padding(.vertical, 8)
        .background(palette.canvas)
    }

    private func transferStatusColor(_ status: SoulseekTransferStatus) -> Color {
        switch status {
        case .transferring, .finished:
            return palette.textPrimary
        case .queued, .gettingStatus, .userLoggedOff:
            return palette.textSecondary
        case .paused:
            return palette.textMuted
        case .failed:
            return palette.vermilion
        }
    }

    // MARK: - Verify Tab

    private var verifyTabContent: some View {
        let hasAnything = !store.duplicateConflicts.isEmpty
            || !store.quarantineItems.isEmpty
            || !store.recentImportReports.isEmpty

        return VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                Text(l10n.qualityInspectorTitle)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .tracking(0.8)
                    .foregroundStyle(palette.textMuted)
                Spacer()
                EditorialOutlineButton(l10n.qualityInspectFileButton, systemImage: "waveform.badge.magnifyingglass") {
                    chooseFileOrFolderForQualityInspection()
                }
            }

            if !hasAnything {
                emptyBlock(
                    systemImage: "checkmark.shield",
                    title: l10n.slskVerifyEmptyTitle,
                    message: l10n.slskVerifyEmptyMessage
                )
            } else {
                if !store.duplicateConflicts.isEmpty {
                    verifySectionHeader(title: l10n.slskDuplicatesTitle, count: store.duplicateConflicts.count)
                    VStack(spacing: EditorialVinylSpacing.gutterSM) {
                        ForEach(store.duplicateConflicts) { conflict in
                            duplicateCard(conflict)
                        }
                    }
                }

                if !store.quarantineItems.isEmpty {
                    verifySectionHeader(title: l10n.slskQuarantineTitle, count: store.quarantineItems.count)
                    VStack(spacing: EditorialVinylSpacing.gutterSM) {
                        ForEach(store.quarantineItems) { item in
                            quarantineCard(item)
                        }
                    }
                }

                if !store.recentImportReports.isEmpty {
                    verifySectionHeader(title: l10n.slskRecentImportsTitle, count: store.recentImportReports.count)
                    VStack(spacing: 0) {
                        ForEach(Array(store.recentImportReports.enumerated()), id: \.element.id) { index, report in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(report.summaryLine)
                                    .font(EditorialVinylFont.bodyMD(size: 12))
                                    .foregroundStyle(palette.textPrimary)
                                ForEach(report.tagMismatches, id: \.self) { mismatch in
                                    Text(mismatch)
                                        .font(EditorialVinylFont.labelSM(size: 10))
                                        .foregroundStyle(palette.textMuted)
                                }
                                ForEach(report.qualityWarnings, id: \.self) { warning in
                                    Text(warning)
                                        .font(EditorialVinylFont.labelSM(size: 10))
                                        .foregroundStyle(palette.vermilion)
                                }
                                HStack {
                                    Spacer()
                                    EditorialOutlineButton("DR / СПЕКТР") {
                                        qualityInspectionRequest = QualityInspectionRequest(
                                            title: report.albumTitle,
                                            subtitle: report.artist,
                                            targetURL: URL(fileURLWithPath: report.destinationPath),
                                            isDirectory: true
                                        )
                                    }
                                }
                            }
                            .padding(EditorialVinylSpacing.gutterMD)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if index < store.recentImportReports.count - 1 {
                                Rectangle().fill(palette.borderHairline).frame(height: 1)
                            }
                        }
                    }
                    .background(palette.surfaceElevated)
                    .overlay {
                        Rectangle().strokeBorder(palette.borderHairline, lineWidth: 1)
                    }
                }
            }
        }
    }

    private func verifySectionHeader(title: String, count: Int) -> some View {
        HStack {
            Text(title)
                .editorialLabelSM()
                .foregroundStyle(palette.textPrimary)
            Spacer()
            Text("\(count)")
                .editorialLabelSM()
                .foregroundStyle(palette.textMuted)
                .monospacedDigit()
        }
        .padding(.bottom, EditorialVinylSpacing.gutterXS)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.borderPrimary)
                .frame(height: EditorialVinylSpacing.borderPrimary)
        }
    }

    private func duplicateCard(_ conflict: SoulseekDuplicateConflict) -> some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                Text("\(conflict.albumTitle) · \(conflict.artist)".uppercased())
                    .editorialHeadlineMD()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                if conflict.edition == .vinyl {
                    EditorialNumericBadge("VINYL", inverted: true)
                }
                Spacer()
                if conflict.isIdenticalByHash {
                    inlineTag(l10n.slskIdenticalHash, color: palette.textSecondary)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("\(l10n.slskInLibrary) \(conflict.existingSummary)")
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .foregroundStyle(palette.textSecondary)
                Text("\(l10n.slskDownloaded) \(conflict.incomingSummary)")
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .foregroundStyle(palette.textPrimary)
            }

            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                EditorialOutlineButton(l10n.slskKeepExisting) {
                    Task { await store.resolveDuplicate(conflict, resolution: .keepExisting) }
                }
                EditorialPrimaryButton(l10n.slskReplace) {
                    Task { await store.resolveDuplicate(conflict, resolution: .replaceExisting) }
                }
                EditorialOutlineButton(l10n.slskKeepBoth) {
                    Task { await store.resolveDuplicate(conflict, resolution: .keepBothEditions) }
                }
            }
        }
        .padding(EditorialVinylSpacing.gutterMD)
        .background(palette.surfaceElevated)
        .overlay {
            Rectangle().strokeBorder(palette.borderHairline, lineWidth: 1)
        }
    }

    private func quarantineCard(_ item: SoulseekQuarantineItem) -> some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterSM) {
            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                Text(item.displayName.uppercased())
                    .editorialHeadlineMD()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                if item.isVinyl {
                    EditorialNumericBadge("VINYL", inverted: true)
                }
                Spacer()
            }

            Text(item.reason)
                .font(EditorialVinylFont.bodyMD(size: 12))
                .foregroundStyle(palette.vermilion)

            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                EditorialOutlineButton(l10n.slskImportAnyway) {
                    Task { await store.importQuarantinedAnyway(item) }
                }
                .disabled(!hasLibraryFolder)
                EditorialOutlineButton(l10n.slskInFinder) {
                    store.revealInFinder(path: item.stagedFolderPath)
                }
                EditorialOutlineButton("DR / СПЕКТР") {
                    qualityInspectionRequest = QualityInspectionRequest(
                        title: item.displayName,
                        targetURL: URL(fileURLWithPath: item.stagedFolderPath),
                        isDirectory: true
                    )
                }
                EditorialOutlineButton(l10n.slskDelete) {
                    Task { await store.deleteQuarantined(item) }
                }
            }
        }
        .padding(EditorialVinylSpacing.gutterMD)
        .background(palette.surfaceElevated)
        .overlay {
            Rectangle().strokeBorder(palette.borderHairline, lineWidth: 1)
        }
    }

    // MARK: - Wishlist Tab

    private var wishlistTabContent: some View {
        @Bindable var bindableStore = store
        let trimmedWish = store.newWishText.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterMD) {
            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                Text(l10n.slskWishlistHint)
                    .font(EditorialVinylFont.bodyMD(size: 12))
                    .foregroundStyle(palette.textSecondary)
                if store.wishlistIntervalSeconds > 0 {
                    inlineTag(l10n.slskWishlistInterval(store.wishlistIntervalSeconds), color: palette.textMuted)
                }
                Spacer()
            }

            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                TextField(l10n.slskWishlistPlaceholder, text: $bindableStore.newWishText)
                    .textFieldStyle(.plain)
                    .editorialLabelSM()
                    .foregroundStyle(palette.textPrimary)
                    .focused($isWishFocused)
                    .padding(.horizontal, EditorialVinylSpacing.gutterSM + 2)
                    .frame(height: 34)
                    .background(palette.surfaceElevated)
                    .overlay {
                        Rectangle()
                            .strokeBorder(palette.borderPrimary, lineWidth: EditorialVinylSpacing.borderSecondary)
                    }
                    .onSubmit {
                        Task { await store.addWish(trimmedWish) }
                    }

                EditorialPrimaryButton(l10n.slskAddWish, isDisabled: trimmedWish.isEmpty) {
                    Task { await store.addWish(trimmedWish) }
                }
            }

            if store.wishlistItems.isEmpty {
                emptyBlock(
                    systemImage: "bookmark",
                    title: l10n.slskWishlistEmptyTitle,
                    message: l10n.slskWishlistEmptyMessage
                )
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.wishlistItems.enumerated()), id: \.element) { index, item in
                        HStack(spacing: EditorialVinylSpacing.gutterMD) {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(palette.vermilion)
                            Text(item.uppercased())
                                .editorialHeadlineMD()
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: EditorialVinylSpacing.gutterSM)
                            EditorialOutlineButton(l10n.slskSearchNow) {
                                Task { await store.searchWish(item) }
                            }
                            EditorialOutlineButton(l10n.slskRemove) {
                                Task { await store.removeWish(item) }
                            }
                        }
                        .padding(.horizontal, EditorialVinylSpacing.gutterMD)
                        .padding(.vertical, 10)
                        .background(palette.surfaceElevated)

                        if index < store.wishlistItems.count - 1 {
                            Rectangle().fill(palette.borderHairline).frame(height: 1)
                        }
                    }
                }
                .overlay {
                    Rectangle().strokeBorder(palette.borderHairline, lineWidth: 1)
                }
            }
        }
    }

    // MARK: - Shared Empty Block

    private func emptyBlock(systemImage: String, title: String, message: String) -> some View {
        VStack(spacing: EditorialVinylSpacing.gutterSM) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(palette.textMuted)
            Text(title)
                .editorialHeadlineMD()
                .foregroundStyle(palette.textPrimary)
            Text(message)
                .font(EditorialVinylFont.bodyMD(size: 13))
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 52)
        .padding(.horizontal, EditorialVinylSpacing.gutterLG)
        .frame(maxWidth: .infinity)
        .background(palette.surfaceDim.opacity(0.45))
        .overlay {
            Rectangle()
                .strokeBorder(palette.borderHairline, lineWidth: EditorialVinylSpacing.borderSecondary)
        }
    }

    private func chooseFileOrFolderForQualityInspection() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = l10n.language == .ru ? "Проверить" : "Inspect"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var isDir: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        qualityInspectionRequest = QualityInspectionRequest(
            title: url.lastPathComponent,
            subtitle: url.deletingLastPathComponent().lastPathComponent,
            targetURL: url,
            isDirectory: isDir.boolValue
        )
    }
}
