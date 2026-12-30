import Foundation
import Observation

public struct LibraryIndexSnapshot: Codable, Sendable {
    public let folderPath: String
    public let albums: [Album]
    public let artworkSources: [String: ArtworkSource]
    public let savedAt: Date

    public init(
        folderPath: String,
        albums: [Album],
        artworkSources: [String: ArtworkSource] = [:],
        savedAt: Date = Date()
    ) {
        self.folderPath = folderPath
        self.albums = albums
        self.artworkSources = artworkSources
        self.savedAt = savedAt
    }
}

/// Persists and restores the scanned album index + artwork source registry
/// in `~/Library/Application Support/Hush/library-index.json`.
public struct LibraryCacheStore: Sendable {
    public let indexURL: URL

    public init(indexURL: URL? = nil) {
        if let indexURL {
            self.indexURL = indexURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                    .appendingPathComponent("Library/Application Support", isDirectory: true)
            self.indexURL = appSupport
                .appendingPathComponent("Hush", isDirectory: true)
                .appendingPathComponent("library-index.json", isDirectory: false)
        }
    }

    public func loadSnapshot() async -> LibraryIndexSnapshot? {
        let url = indexURL
        return await Task.detached(priority: .userInitiated) {
            guard FileManager.default.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url)
            else {
                return nil
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let snapshot = try? decoder.decode(LibraryIndexSnapshot.self, from: data) {
                return snapshot
            }
            if let albums = try? decoder.decode([Album].self, from: data) {
                return LibraryIndexSnapshot(folderPath: "", albums: albums)
            }
            return nil
        }.value
    }

    public func loadAlbums() async -> [Album]? {
        await loadSnapshot()?.albums
    }

    public func saveSnapshot(
        folderURL: URL,
        albums: [Album],
        artworkSources: [String: ArtworkSource]
    ) async {
        let snapshot = LibraryIndexSnapshot(
            folderPath: folderURL.standardizedFileURL.path,
            albums: albums,
            artworkSources: artworkSources,
            savedAt: Date()
        )
        let url = indexURL
        await Task.detached(priority: .utility) {
            let directory = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(snapshot) else {
                return
            }
            try? data.write(to: url, options: .atomic)
        }.value
    }

    public func saveAlbums(_ albums: [Album], folderURL: URL? = nil) async {
        await saveSnapshot(
            folderURL: folderURL ?? URL(fileURLWithPath: "/", isDirectory: true),
            albums: albums,
            artworkSources: [:]
        )
    }

    public func clear() async {
        let url = indexURL
        await Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: url)
        }.value
    }
}

/// UserDefaults-backed preferences for Hush playback, Focus Mode & Lyrics state.
@Observable
@MainActor
public final class HushPreferences {
    public static let shared = HushPreferences()

    private let userDefaults: UserDefaults
    private let queueEndBehaviorKey = "hush.preferences.queueEndBehavior"
    private let hasDismissedFocusHintKey = "hush.preferences.hasDismissedFocusHint"
    private let lyricsFontStyleKey = "hush.preferences.lyricsFontStyle"
    private let whisperModelVariantKey = "hush.preferences.whisperModelVariant"
    private let isPureModeEnabledKey = "hush.preferences.isPureModeEnabled"
    private let isExclusiveModeEnabledKey = "hush.preferences.isExclusiveModeEnabled"
    private let selectedOutputDeviceUIDKey = "hush.preferences.selectedOutputDeviceUID"
    private let selectedOutputDeviceNameKey = "hush.preferences.selectedOutputDeviceName"
    private let editorialAppearanceKey = "hush.preferences.editorialAppearance"
    private let appLanguageKey = "hush.preferences.appLanguage"

    public var queueEndBehavior: QueueEndBehavior {
        didSet {
            userDefaults.set(queueEndBehavior.rawValue, forKey: queueEndBehaviorKey)
        }
    }

    public var hasDismissedFocusHint: Bool {
        didSet {
            userDefaults.set(hasDismissedFocusHint, forKey: hasDismissedFocusHintKey)
        }
    }

    public var lyricsFontStyle: LyricsFontStyle {
        didSet {
            userDefaults.set(lyricsFontStyle.rawValue, forKey: lyricsFontStyleKey)
        }
    }

    public var whisperModelVariant: WhisperModelVariant {
        didSet {
            userDefaults.set(whisperModelVariant.rawValue, forKey: whisperModelVariantKey)
        }
    }

    /// Pure Audio mode (sample-rate matching & unity gain): enabled by default.
    public var isPureModeEnabled: Bool {
        didSet {
            userDefaults.set(isPureModeEnabled, forKey: isPureModeEnabledKey)
        }
    }

    /// CoreAudio Exclusive / Hog Mode: disabled by default.
    public var isExclusiveModeEnabled: Bool {
        didSet {
            userDefaults.set(isExclusiveModeEnabled, forKey: isExclusiveModeEnabledKey)
        }
    }

    /// Explicitly chosen CoreAudio output device UID (`nil` = follow macOS System Default).
    public var selectedOutputDeviceUID: String? {
        didSet {
            if let selectedOutputDeviceUID {
                userDefaults.set(selectedOutputDeviceUID, forKey: selectedOutputDeviceUIDKey)
            } else {
                userDefaults.removeObject(forKey: selectedOutputDeviceUIDKey)
            }
        }
    }

    /// Last known human-readable name for `selectedOutputDeviceUID` (for honest disconnected UI).
    public var selectedOutputDeviceName: String? {
        didSet {
            if let selectedOutputDeviceName {
                userDefaults.set(selectedOutputDeviceName, forKey: selectedOutputDeviceNameKey)
            } else {
                userDefaults.removeObject(forKey: selectedOutputDeviceNameKey)
            }
        }
    }

    /// Selected appearance mode inside Editorial Vinyl (`light`, `dark`, or `system`).
    public var editorialAppearance: EditorialAppearance {
        didSet {
            userDefaults.set(editorialAppearance.rawValue, forKey: editorialAppearanceKey)
        }
    }

    /// Selected application interface language (`system`, `en`, or `ru`).
    public var appLanguage: AppLanguage {
        didSet {
            userDefaults.set(appLanguage.rawValue, forKey: appLanguageKey)
        }
    }

    /// Active tab inside the Settings (`⌘,`) window (`general`, `audio`, `equalizer`).
    public var selectedSettingsTabRaw: String = "general"

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        if let raw = userDefaults.string(forKey: queueEndBehaviorKey),
           let behavior = QueueEndBehavior(rawValue: raw)
        {
            self.queueEndBehavior = behavior
        } else {
            self.queueEndBehavior = .stop
        }

        self.hasDismissedFocusHint = userDefaults.bool(forKey: hasDismissedFocusHintKey)

        if let rawFont = userDefaults.string(forKey: lyricsFontStyleKey),
           let fontStyle = LyricsFontStyle(rawValue: rawFont)
        {
            self.lyricsFontStyle = fontStyle
        } else {
            self.lyricsFontStyle = .sfPro
        }

        if let rawVariant = userDefaults.string(forKey: whisperModelVariantKey),
           let variant = WhisperModelVariant(rawValue: rawVariant)
        {
            self.whisperModelVariant = variant
        } else {
            self.whisperModelVariant = .largeV3Turbo
        }

        if userDefaults.object(forKey: isPureModeEnabledKey) != nil {
            self.isPureModeEnabled = userDefaults.bool(forKey: isPureModeEnabledKey)
        } else {
            self.isPureModeEnabled = true
        }

        self.isExclusiveModeEnabled = userDefaults.bool(forKey: isExclusiveModeEnabledKey)
        self.selectedOutputDeviceUID = userDefaults.string(forKey: selectedOutputDeviceUIDKey)
        self.selectedOutputDeviceName = userDefaults.string(forKey: selectedOutputDeviceNameKey)

        if let rawAppearance = userDefaults.string(forKey: editorialAppearanceKey),
           let appearance = EditorialAppearance(rawValue: rawAppearance)
        {
            self.editorialAppearance = appearance
        } else {
            self.editorialAppearance = .light
        }

        if let rawLanguage = userDefaults.string(forKey: appLanguageKey),
           let language = AppLanguage(rawValue: rawLanguage)
        {
            self.appLanguage = language
        } else {
            self.appLanguage = .system
        }
    }
}
