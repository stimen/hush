import CoreGraphics
import Foundation
import Observation

/// Central navigation, window-size adaptation, and chrome visibility state
/// for the Hush Stage 1 macOS window shell.
@Observable
@MainActor
public final class AppNavigationStore {
    public enum SidebarSection: String, Sendable {
        case albums
        case soulseek
    }

    public var activeSection: SidebarSection = .albums
    public var selectedAlbumID: String?
    public var isSidebarUserCollapsed: Bool = false
    public var isQueueVisible: Bool = false
    public var visibleAlbumIDs: Set<String> = []
    public var toolbarScrollOffset: CGFloat = 0
    public var windowWidth: CGFloat = 1200
    public var isFullScreen: Bool = false

    /// Monotonic command counters allowing macOS menu commands (`⌘1`–`⌘6`, `⌘E`, `⌘L`)
    /// to trigger navigation inside `EditorialVinylShellView`.
    public var toggleFocusRequestID: Int = 0
    public var dismissFocusRequestID: Int = 0
    public var toggleLyricsRequestID: Int = 0
    public var focusSearchRequestID: Int = 0
    public var requestedScreen: EditorialVinylScreen?
    public var screenRequestID: Int = 0

    public func requestScreen(_ screen: EditorialVinylScreen) {
        requestedScreen = screen
        screenRequestID += 1
    }

    public func requestFind() {
        focusSearchRequestID += 1
    }

    public init() {}

    public var isCompactWindow: Bool {
        windowWidth < HushLayout.sidebarAutoCollapseWidth
    }

    public var isSidebarVisible: Bool {
        !isCompactWindow && !isSidebarUserCollapsed
    }

    public func toggleSidebar() {
        isSidebarUserCollapsed.toggle()
    }

    public func toggleQueue() {
        isQueueVisible.toggle()
    }

    public func openAlbum(_ album: Album) {
        activeSection = .albums
        selectedAlbumID = album.id
        toolbarScrollOffset = 0
    }

    public func returnToAlbums() {
        activeSection = .albums
        selectedAlbumID = nil
        toolbarScrollOffset = 0
    }

    public func openSoulseek() {
        activeSection = .soulseek
        selectedAlbumID = nil
        toolbarScrollOffset = 0
    }
}
