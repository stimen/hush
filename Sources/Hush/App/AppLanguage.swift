import Foundation
import SwiftUI

/// User-selectable application interface language.
/// Changes propagate immediately via `@Environment(\.l10n)` without restarting the app or resetting `@State`.
public enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case system
    case en
    case ru

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system:
            return "System"
        case .en:
            return "English"
        case .ru:
            return "Русский"
        }
    }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        switch self {
        case .en:
            return .en
        case .ru:
            return .ru
        case .system:
            let first = preferredLanguages.first?.lowercased() ?? "en"
            return first.hasPrefix("ru") ? .ru : .en
        }
    }
}

public enum ResolvedLanguage: String, Equatable, Sendable {
    case en
    case ru
}

public typealias L10n = HushStrings

/// Centralized, type-safe localization table for Hush (`en` / `ru`).
/// Keeps technical audio identifiers (`HSH-001`, `FLAC`, `HI-RES`, `24/48`, `kHz`, `BIT`, `DAC`) untranslated.
public struct HushStrings: Equatable, Sendable {
    public let language: ResolvedLanguage

    public init(language: ResolvedLanguage) {
        self.language = language
    }

    public static func forLanguage(_ language: AppLanguage, preferredLanguages: [String] = Locale.preferredLanguages) -> HushStrings {
        HushStrings(language: language.resolved(preferredLanguages: preferredLanguages))
    }

    public static let en = HushStrings(language: .en)
    public static let ru = HushStrings(language: .ru)

    private var isRU: Bool { language == .ru }

    // MARK: - Pluralization Helpers

    /// Russian plural rule: 1 -> one (`трек`), 2-4 -> few (`трека`), 5+/11-19 -> many (`треков`).
    public static func russianPlural(_ count: Int, one: String, few: String, many: String) -> String {
        let absCount = abs(count)
        let mod100 = absCount % 100
        let mod10 = absCount % 10
        if mod100 >= 11 && mod100 <= 19 {
            return many
        }
        if mod10 == 1 {
            return one
        }
        if mod10 >= 2 && mod10 <= 4 {
            return few
        }
        return many
    }

    public func tracksPhrase(_ count: Int, uppercase: Bool = true) -> String {
        let word: String
        if isRU {
            word = Self.russianPlural(count, one: "трек", few: "трека", many: "треков")
        } else {
            word = abs(count) == 1 ? "track" : "tracks"
        }
        let text = "\(EditorialVinylFormatting.zeroPaddedIndex(count)) \(word)"
        return uppercase ? text.uppercased() : text
    }

    public func tracksPlainCount(_ count: Int, uppercase: Bool = true) -> String {
        let word: String
        if isRU {
            word = Self.russianPlural(count, one: "трек", few: "трека", many: "треков")
        } else {
            word = abs(count) == 1 ? "track" : "tracks"
        }
        let text = "\(count) \(word)"
        return uppercase ? text.uppercased() : text
    }

    public func albumsPhrase(_ count: Int, uppercase: Bool = true) -> String {
        let word: String
        if isRU {
            word = Self.russianPlural(count, one: "альбом", few: "альбома", many: "альбомов")
        } else {
            word = abs(count) == 1 ? "album" : "albums"
        }
        let text = "\(EditorialVinylFormatting.zeroPaddedIndex(count)) \(word)"
        return uppercase ? text.uppercased() : text
    }

    public func artistsPhrase(_ count: Int, uppercase: Bool = true) -> String {
        let word: String
        if isRU {
            word = Self.russianPlural(count, one: "артист", few: "артиста", many: "артистов")
        } else {
            word = abs(count) == 1 ? "artist" : "artists"
        }
        let text = "\(EditorialVinylFormatting.zeroPaddedIndex(count)) \(word)"
        return uppercase ? text.uppercased() : text
    }

    public func pressingsPhrase(_ count: Int, uppercase: Bool = true) -> String {
        let word: String
        if isRU {
            word = Self.russianPlural(count, one: "релиз", few: "релиза", many: "релизов")
        } else {
            word = abs(count) == 1 ? "pressing" : "pressings"
        }
        let text = "\(EditorialVinylFormatting.zeroPaddedIndex(count)) \(word)"
        return uppercase ? text.uppercased() : text
    }

    /// Formats album duration compactly (`1 Ч 1 МИН` / `37 МИН` in Russian, `1 HR 1 MIN` / `37 MIN` in English).
    public func formatAlbumDuration(_ seconds: TimeInterval, uppercase: Bool = true) -> String {
        guard seconds.isFinite, seconds > 0 else {
            let zero = isRU ? "0 мин" : "0 min"
            return uppercase ? zero.uppercased() : zero
        }
        let totalMinutes = max(1, Int((seconds / 60.0).rounded()))
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60

        let raw: String
        if isRU {
            if hours > 0 && minutes > 0 {
                raw = "\(hours) ч \(minutes) мин"
            } else if hours > 0 {
                raw = "\(hours) ч"
            } else {
                raw = "\(minutes) мин"
            }
        } else {
            if hours > 0 && minutes > 0 {
                raw = "\(hours) hr \(minutes) min"
            } else if hours > 0 {
                raw = "\(hours) hr"
            } else {
                raw = "\(minutes) min"
            }
        }
        return uppercase ? raw.uppercased() : raw
    }

    // MARK: - Playback Statuses

    public var statusPlaying: String { isRU ? "ИГРАЕТ" : "PLAYING" }
    public var statusPaused: String { isRU ? "НА ПАУЗЕ" : "PAUSED" }
    public var statusStandby: String { isRU ? "ОЖИДАНИЕ" : "STANDBY" }

    // MARK: - Sidebar & Navigation

    public var sidebarSectionIndex: String { isRU ? "РАЗДЕЛЫ" : "INDEX" }
    public var sidebarTrackIndex: String { isRU ? "ТРЕКИ" : "TRACK INDEX" }
    public var navArchive: String { isRU ? "АРХИВ" : "ARCHIVE" }
    public var navAlbum: String { isRU ? "АЛЬБОМ" : "ALBUM" }
    public var navNowPlaying: String { isRU ? "ПЛЕЕР" : "NOW PLAYING" }
    public var navCover: String { isRU ? "ОБЛОЖКА" : "COVER" }
    public var navLyrics: String { isRU ? "ТЕКСТ" : "LYRICS" }
    public var navQueue: String { isRU ? "ОЧЕРЕДЬ" : "QUEUE" }
    public var navSoulseek: String { "SOULSEEK" }
    public var navSettings: String { isRU ? "НАСТРОЙКИ" : "SETTINGS" }
    public var sidebarSectionNetwork: String { isRU ? "СЕТЬ" : "NETWORK" }
    public var subtitleSoulseek: String { isRU ? "ПОИСК" : "P2P CLIENT" }

    public var subtitlePressing: String { isRU ? "АКТИВНЫЙ ТРЕК" : "ACTIVE TRACK" }
    public var subtitleActiveTrack: String { isRU ? "АКТИВНЫЙ ТРЕК" : "ACTIVE TRACK" }
    public var subtitleInsertSheet: String { isRU ? "ТЕКСТ" : "LYRICS" }
    public var subtitlePlayLedger: String { isRU ? "ОЧЕРЕДЬ" : "QUEUE" }

    // MARK: - Controls & Transport

    public var actionCue: String { isRU ? "ПУСК" : "CUE" }
    public var actionPlay: String { isRU ? "ПУСК" : "PLAY" }
    public var actionPause: String { isRU ? "ПАУЗА" : "PAUSE" }
    public var actionResume: String { isRU ? "ПРОДОЛЖИТЬ" : "RESUME" }
    public var actionPrev: String { isRU ? "НАЗАД" : "PREV" }
    public var actionNext: String { isRU ? "ДАЛЕЕ" : "NEXT" }
    public var actionClear: String { isRU ? "СБРОС" : "CLEAR" }
    public var actionCancel: String { isRU ? "ОТМЕНА" : "CANCEL" }
    public var actionDismiss: String { isRU ? "СКРЫТЬ" : "DISMISS" }
    public var actionReveal: String { isRU ? "ПОКАЗАТЬ" : "REVEAL" }
    public var actionRefresh: String { isRU ? "ОБНОВИТЬ" : "REFRESH" }
    public var actionOpenArchive: String { isRU ? "ОТКРЫТЬ АРХИВ" : "OPEN ARCHIVE" }
    public var actionChooseFolder: String { isRU ? "ВЫБРАТЬ ПАПКУ" : "CHOOSE MUSIC FOLDER" }
    public var actionRescanVault: String { isRU ? "ПЕРЕСКАНИРОВАТЬ" : "RESCAN VAULT" }
    public var actionClearFilters: String { isRU ? "СБРОСИТЬ ФИЛЬТРЫ" : "CLEAR FILTERS" }

    // MARK: - Archive Screen

    public func allFilterLabel(count: Int) -> String {
        let code = EditorialVinylFormatting.zeroPaddedIndex(count)
        return isRU ? "ВСЕ (\(code))" : "ALL (\(code))"
    }

    public var searchPlaceholder: String {
        isRU ? "АЛЬБОМ ИЛИ АРТИСТ..." : "ALBUM OR ARTIST..."
    }

    public var vaultMenuLabel: String { isRU ? "ПАПКА" : "VAULT" }
    public var localVaultTitle: String { isRU ? "ЛОКАЛЬНЫЙ АРХИВ" : "LOCAL VAULT" }
    public var menuChooseFolder: String { isRU ? "Выбрать папку с музыкой…" : "Choose Music Folder…" }
    public var menuRescanLibrary: String { isRU ? "Пересканировать библиотеку" : "Rescan Library" }
    public var menuRevealInFinder: String { isRU ? "Показать в Finder" : "Reveal in Finder" }
    public var menuOpenAlbum: String { isRU ? "Открыть альбом" : "Open Album" }
    public var menuPlayAlbum: String { isRU ? "Слушать альбом" : "Play Album" }
    public var menuShuffleAlbum: String { isRU ? "Перемешать альбом" : "Shuffle Album" }
    public var menuAddToQueue: String { isRU ? "Добавить в очередь" : "Add to Queue" }
    public var menuOpenNowPlaying: String { isRU ? "Открыть плеер" : "Open Now Playing" }
    public var menuOpenCover: String { isRU ? "Открыть обложку" : "Open Cover" }
    public var helpOpenCoverInspect: String { isRU ? "Открыть обложку в полном качестве" : "Open full-quality cover" }
    public var helpCloseCoverInspect: String { isRU ? "Закрыть обложку" : "Close cover" }
    public var actionCloseEsc: String { isRU ? "ЗАКРЫТЬ [ESC]" : "CLOSE [ESC]" }
    public var coverInspectEmbedded: String { "EMBEDDED" }
    public var helpCoverInspectFitToggle: String {
        isRU ? "Вписать в окно или показать 1:1" : "Fit to window or show 1:1"
    }
    public var helpCoverInspectPreviousScan: String { isRU ? "Предыдущий скан" : "Previous scan" }
    public var helpCoverInspectNextScan: String { isRU ? "Следующий скан" : "Next scan" }
    public var coverInspectStandbyMessage: String {
        isRU
            ? "Включите трек, чтобы открыть обложку альбома."
            : "Play a track to inspect the album cover."
    }
    public var menuChooseCustomArtwork: String { isRU ? "Выбрать свою обложку…" : "Choose Custom Artwork…" }
    public var menuRemoveCustomArtwork: String { isRU ? "Удалить свою обложку" : "Remove Custom Artwork" }
    public var menuPlayTrack: String { isRU ? "Включить трек" : "Play Track" }
    public var menuPlayNext: String { isRU ? "Включить следующим" : "Play Next" }

    public func sortLabel(_ order: LibraryStore.AlbumSortOrder) -> String {
        switch order {
        case .recentlyAdded: return isRU ? "НЕДАВНИЕ" : "RECENTLY ADDED"
        case .title: return isRU ? "НАЗВАНИЕ" : "TITLE"
        case .artist: return isRU ? "АРТИСТ" : "ARTIST"
        case .year: return isRU ? "ГОД" : "YEAR"
        }
    }

    public func sortMenuDisplay(_ order: LibraryStore.AlbumSortOrder) -> String {
        switch order {
        case .recentlyAdded: return isRU ? "Недавние" : "Recently Added"
        case .title: return isRU ? "Название" : "Title"
        case .artist: return isRU ? "Артист" : "Artist"
        case .year: return isRU ? "Год" : "Year"
        }
    }

    public var archiveFooterTitle: String {
        isRU ? "КАТАЛОГ HUSH" : "HUSH LIBRARY"
    }

    public var archiveUnmountedTitle: String { isRU ? "АРХИВ НЕ ВЫБРАН" : "LIBRARY NOT SET" }
    public var archiveUnmountedMessage: String {
        isRU
            ? "Выберите локальную папку с музыкой, чтобы добавить альбомы в Hush."
            : "Choose a local music folder to index your albums in Hush."
    }
    public var archiveEmptyTitle: String { isRU ? "АЛЬБОМЫ НЕ НАЙДЕНЫ" : "NO ALBUMS FOUND" }
    public var archiveFilteredTitle: String { isRU ? "НЕТ СОВПАДЕНИЙ" : "NO MATCHES" }
    public var archiveFilteredMessage: String {
        isRU
            ? "Ни один альбом не подходит под выбранный жанр или поисковый запрос."
            : "No albums match the current genre filter or search query."
    }
    public var indexingBadge: String { isRU ? "ИНДЕКСАЦИЯ" : "INDEXING" }
    public var scanningLocalVault: String { isRU ? "СКАНИРОВАНИЕ ПАПКИ" : "SCANNING LOCAL VAULT" }

    // MARK: - Global Player Bar

    public var noRecordCued: String { isRU ? "НЕТ ЗАПИСИ" : "NO RECORD CUED" }
    public var selectAlbumPrompt: String { isRU ? "ВЫБЕРИТЕ АЛЬБОМ В АРХИВЕ" : "SELECT AN ALBUM FROM ARCHIVE" }
    public var volumeLabel: String { isRU ? "ГРОМКОСТЬ" : "VOLUME" }
    public var muteLabel: String { isRU ? "ВЫКЛЮЧИТЬ ЗВУК" : "MUTE" }
    public var unmuteLabel: String { isRU ? "ВКЛЮЧИТЬ ЗВУК" : "UNMUTE" }
    public var volumeUnityHelp: String {
        isRU
            ? "Прямой уровень (100%) — регулируйте громкость на ЦАП / усилителе"
            : "Unity gain (100%) — control volume on DAC/hardware"
    }
    public func digitalVolumeHelp(percent: Int) -> String {
        isRU ? "Цифровая громкость \(percent)%" : "Digital volume \(percent)%"
    }

    // MARK: - Sleeve & Focus Screens

    public var tracklistTitle: String { isRU ? "ТРЕКЛИСТ" : "TRACKLIST" }
    public var actionShuffle: String { isRU ? "СЛУЧАЙНО" : "SHUFFLE" }
    public var totalLabel: String { isRU ? "ВСЕГО" : "TOTAL" }
    public var noTracksIndexed: String { isRU ? "В АЛЬБОМЕ НЕТ ТРЕКОВ" : "NO TRACKS FOUND" }
    public var outputLabel: String { isRU ? "ВЫВОД" : "OUTPUT" }
    public var trackWordUpper: String { isRU ? "ТРЕК" : "TRACK" }

    public var focusStandbyMessage: String {
        isRU
            ? "Выберите альбом в архиве, чтобы начать воспроизведение."
            : "Select an album from the Archive to begin playback."
    }

    public var sleeveEmptyTitle: String { isRU ? "АЛЬБОМ НЕ ВЫБРАН" : "NO ALBUM SELECTED" }
    public var sleeveEmptyMessage: String {
        isRU
            ? "Выберите альбом в архиве, чтобы открыть список треков."
            : "Choose an album from the Archive to view its tracklist."
    }

    // MARK: - Lyrics & Liner Notes

    public var linerNotesTitle: String { isRU ? "ПРИМЕЧАНИЯ" : "LINER NOTES" }
    public var sessionCreditsTitle: String { isRU ? "ДАННЫЕ СЕССИИ" : "SESSION CREDITS" }
    public var creditArtist: String { isRU ? "АРТИСТ" : "ARTIST" }
    public var creditAlbum: String { isRU ? "АЛЬБОМ" : "ALBUM" }
    public var creditYear: String { isRU ? "ГОД" : "YEAR" }
    public var creditFormat: String { isRU ? "ФОРМАТ" : "FORMAT" }
    public var creditSignal: String { isRU ? "СИГНАЛ" : "SIGNAL" }
    public var creditOutput: String { isRU ? "ВЫВОД" : "OUTPUT" }
    public var creditLyricsSource: String { isRU ? "ИСТОЧНИК" : "LYRICS SOURCE" }
    public var lyricsUnopenedTitle: String { isRU ? "ВКЛАДЫШ ЗАКРЫТ" : "INSERT SHEET UNOPENED" }
    public var lyricsUnopenedMessage: String {
        isRU
            ? "Включите трек, чтобы посмотреть синхронный текст и данные сессии."
            : "Play a track to inspect synchronized lyrics and archival session liner notes."
    }
    public var searchLRCLIB: String { isRU ? "НАЙТИ В LRCLIB" : "SEARCH LRCLIB" }
    public var transcribeWhisper: String { isRU ? "РАСПОЗНАТЬ WHISPER" : "TRANSCRIBE WITH WHISPER" }
    public var whisperButtonShort: String { isRU ? "РАСШИФРОВАТЬ" : "TRANSCRIBE" }
    public var whisperButtonHelp: String {
        isRU
            ? "Локальная расшифровка текста из аудио через Whisper (работает офлайн)"
            : "Generate synced lyrics locally with Whisper (offline)"
    }
    public var lyricsClickToCue: String {
        isRU ? "КЛИК ПО СТРОКЕ — ПЕРЕМОТКА" : "CLICK ANY LINE TO CUE"
    }
    public func lyricsSourceLabel(_ source: LyricsSource) -> String {
        if isRU {
            switch source {
            case .sidecarLRC:
                return "ФАЙЛ .LRC"
            case .embeddedTag:
                return "ВШИТЫЙ ТЕГ"
            case .lrclib:
                return "LRCLIB"
            case .whisperNeural:
                return "WHISPER (ЛОКАЛЬНО)"
            }
        }
        return source.displayLabel.uppercased()
    }
    public var lyricsSourceScanning: String { isRU ? "ПОИСК" : "SCANNING" }
    public var lyricsSourceWhisperLocal: String { isRU ? "WHISPER (ЛОКАЛЬНО)" : "WHISPER (LOCAL)" }
    public var lyricsSourceInstrumental: String { isRU ? "ИНСТРУМЕНТАЛ" : "INSTRUMENTAL" }
    public var lyricsSourceNone: String { isRU ? "НЕТ" : "NONE" }
    public var lyricsSourceUnavailable: String { isRU ? "НЕДОСТУПНО" : "UNAVAILABLE" }
    public var noLyricsFoundTitle: String { isRU ? "ТЕКСТ НЕ НАЙДЕН" : "NO INSERT LYRICS FOUND" }
    public var instrumentalTitle: String { isRU ? "ИНСТРУМЕНТАЛ" : "INSTRUMENTAL PRESSING" }
    public var lyricsErrorTitle: String { isRU ? "ОШИБКА ЗАГРУЗКИ" : "INSERT READ FAILED" }

    // MARK: - Queue

    public var queueTitle: String { isRU ? "ОЧЕРЕДЬ" : "QUEUE" }
    public var queueEmptyTitle: String { isRU ? "ОЧЕРЕДЬ ПУСТА" : "QUEUE IS EMPTY" }
    public var queueEmptyMessage: String {
        isRU
            ? "Сейчас ничего не играет и не запланировано. Откройте архив, чтобы выбрать альбом."
            : "No tracks are currently playing or queued. Open the Archive to select an album."
    }
    public var queueSectionNowPlaying: String { isRU ? "01 / ИГРАЕТ" : "01 / NOW PLAYING" }
    public var queueSectionUpNext: String { isRU ? "02 / ДАЛЕЕ" : "02 / UP NEXT" }
    public var queueSectionRemaining: String { isRU ? "03 / ОСТАТОК АЛЬБОМА" : "03 / REMAINING ALBUM" }
    public var queueNoRecordSpinning: String { isRU ? "НИЧЕГО НЕ ИГРАЕТ" : "NOTHING PLAYING" }
    public var queueNoManualTracks: String { isRU ? "НЕТ ДОБАВЛЕННЫХ ТРЕКОВ" : "NO MANUAL TRACKS QUEUED" }
    public var queueEndOfSide: String { isRU ? "КОНЕЦ ОЧЕРЕДИ" : "END OF QUEUE" }
    public var queueTotalRuntime: String { isRU ? "ОБЩЕЕ ВРЕМЯ" : "TOTAL RUNTIME" }

    public func stopAfterQueueLabel(isOn: Bool) -> String {
        if isRU {
            return isOn ? "СТОП ПОСЛЕ: ВКЛ" : "СТОП ПОСЛЕ: ВЫКЛ"
        }
        return isOn ? "STOP AFTER QUEUE: ON" : "STOP AFTER QUEUE: OFF"
    }

    public func repeatModeLabel(_ behavior: QueueEndBehavior) -> String {
        if isRU {
            switch behavior {
            case .stop: return "ПОВТОР: ВЫКЛ"
            case .repeatSource: return "ПОВТОР: АЛЬБОМ"
            case .nextAlbum: return "ПОВТОР: ДАЛЕЕ"
            }
        }
        switch behavior {
        case .stop: return "REPEAT: OFF"
        case .repeatSource: return "REPEAT: ALBUM"
        case .nextAlbum: return "REPEAT: NEXT"
        }
    }

    public func shuffleLabel(isOn: Bool) -> String {
        if isRU {
            return isOn ? "СЛУЧАЙНО: ВКЛ" : "СЛУЧАЙНО: ВЫКЛ"
        }
        return isOn ? "SHUFFLE: ON" : "SHUFFLE: OFF"
    }

    // MARK: - Audio Path Popover

    public var audioPathTitle: String { isRU ? "АУДИОТРАКТ" : "AUDIO PATH" }
    public var outputDeviceTitle: String { isRU ? "УСТРОЙСТВО ВЫВОДА" : "OUTPUT DEVICE" }
    public var systemDefaultDevice: String { isRU ? "Системное по умолчанию" : "System Default" }
    public var topologyLabel: String { isRU ? "ТОПОЛОГИЯ" : "TOPOLOGY" }
    public var actualRateLabel: String { isRU ? "ТЕКУЩАЯ ЧАСТОТА" : "ACTUAL RATE" }
    public var disconnectedLabel: String { isRU ? "ОТКЛЮЧЕНО" : "DISCONNECTED" }
    public var pureModeTitle: String { isRU ? "ПРЯМОЙ ВЫВОД (PURE)" : "PURE MODE" }
    public var pureModeSubtitle: String {
        isRU
            ? "Совпадение частоты и громкость 100%"
            : "Sample-rate matching & unity gain (100%)"
    }
    public var exclusiveModeTitle: String { isRU ? "ЭКСКЛЮЗИВНЫЙ РЕЖИМ (HOG)" : "EXCLUSIVE MODE (HOG)" }
    public var exclusiveModeWarning: String {
        isRU
            ? "Другие приложения и системные звуки не будут играть через это устройство, пока режим включён."
            : "Other apps and system sounds will not play through this device while Exclusive Mode is enabled."
    }
    public var resetVolumeUnity: String {
        isRU ? "СБРОСИТЬ ГРОМКОСТЬ НА 100%" : "RESET VOLUME TO 100% (UNITY)"
    }
    public var toggleOn: String { isRU ? "ВКЛ" : "ON" }
    public var toggleOff: String { isRU ? "ВЫКЛ" : "OFF" }

    // MARK: - Theme & Language Settings

    public var settingsInterfaceTheme: String { isRU ? "ТЕМА ИНТЕРФЕЙСА" : "INTERFACE THEME" }
    public var settingsLanguage: String { isRU ? "ЯЗЫК" : "LANGUAGE" }
    public var settingsEditorialAppearance: String { isRU ? "ОФОРМЛЕНИЕ EDITORIAL" : "EDITORIAL APPEARANCE" }
    public var settingsOpenSettings: String { isRU ? "Открыть настройки…" : "Open Settings…" }
    public var settingsAppearanceTitle: String { isRU ? "Внешний вид и тема" : "Appearance & Interface Theme" }
    public var settingsMusicLibrary: String { isRU ? "Музыкальная библиотека" : "Music Library" }
    public var settingsPlaybackAudio: String { isRU ? "Воспроизведение и аудиотракт" : "Playback & Audio Path" }
    public var settingsSkippedPrefix: String { isRU ? "ПРОПУЩЕН НЕЧИТАЕМЫЙ ФАЙЛ:" : "SKIPPED UNREADABLE FILE:" }

    // MARK: - Soulseek

    public var slskTabSearch: String { isRU ? "ПОИСК" : "SEARCH" }
    public var slskTabDownloads: String { isRU ? "ЗАГРУЗКИ" : "DOWNLOADS" }
    public var slskTabVerify: String { isRU ? "ПРОВЕРКА" : "VERIFY" }
    public var slskTabWishlist: String { isRU ? "ВИШЛИСТ" : "WISHLIST" }

    public var slskNotRunning: String { isRU ? "Nicotine+ не запущен" : "Nicotine+ is not running" }
    public var slskNotInstalled: String { isRU ? "Nicotine+ не найден в /Applications" : "Nicotine+ was not found in /Applications" }
    public var slskOffline: String {
        isRU
            ? "Nicotine+ оффлайн — подключитесь к Soulseek в Nicotine+."
            : "Nicotine+ is offline — connect to Soulseek in Nicotine+."
    }
    public var slskPluginDisabled: String {
        isRU
            ? "Плагин Hush Bridge не включён в Nicotine+ → Preferences → Plugins."
            : "Hush Bridge plugin is not enabled in Nicotine+ → Preferences → Plugins."
    }
    public var slskChecking: String { isRU ? "Проверка моста Nicotine+…" : "Checking Nicotine+ bridge…" }
    public var slskNoShareWarning: String {
        isRU
            ? "В Nicotine+ нет расшаренных файлов — некоторые пиры могут отклонять загрузки."
            : "No shared files in Nicotine+ — some peers may decline downloads."
    }
    public var slskStartBackground: String { isRU ? "Запустить Nicotine+ в фоне" : "Start Nicotine+ in Background" }
    public var slskStarting: String { isRU ? "Запуск…" : "Starting…" }
    public var slskRetry: String { isRU ? "ПОВТОРИТЬ" : "RETRY" }
    public var slskRefresh: String { isRU ? "ОБНОВИТЬ" : "REFRESH" }
    public func slskConnected(version: String, username: String) -> String {
        isRU
            ? "Nicotine+ \(version) · Подключён как \(username)"
            : "Nicotine+ \(version) · Connected as \(username)"
    }

    public var slskSearchPlaceholder: String {
        isRU ? "Исполнитель, альбом или релиз…" : "Search artist, album, or release…"
    }
    public var slskSearchButton: String { isRU ? "ПОИСК" : "SEARCH" }
    public var slskStopButton: String { isRU ? "СТОП" : "STOP" }
    public var slskSaveToWishlistHelp: String { isRU ? "Сохранить запрос в вишлист" : "Save query to Wishlist" }
    public var slskProfileHint: String {
        isRU
            ? "ПРОФИЛЬ: FLAC · ПОЛНЫЕ АЛЬБОМЫ · 16/44.1 И 24/48 ВЫШЕ ТЯЖЁЛЫХ"
            : "PROFILE: FLAC · FULL ALBUMS · 16/44.1 & 24/48 RANKED FIRST"
    }
    public var slskSearchingPeers: String { isRU ? "Поиск среди пиров Soulseek…" : "Searching Soulseek peers…" }
    public var slskNoMatchingTitle: String { isRU ? "НЕТ ПОДХОДЯЩИХ FLAC-АЛЬБОМОВ" : "NO MATCHING FLAC ALBUMS" }
    public var slskNoMatchingMessage: String {
        isRU
            ? "Уточните запрос или добавьте слово single / трек для отдельного файла."
            : "Refine your query or add single / track if looking for an individual file."
    }
    public var slskSearchEmptyTitle: String { isRU ? "ПОИСК РЕЛИЗА В SOULSEEK" : "SEARCH FOR AN ALBUM OR RELEASE" }
    public var slskSearchEmptyMessage: String {
        isRU
            ? "FLAC-релизы автоматически ранжируются в разделы Studio и Vinyl."
            : "FLAC releases are ranked automatically into Studio and Vinyl sections."
    }
    public var slskIncomplete: String { isRU ? "НЕПОЛНЫЙ" : "INCOMPLETE" }
    public var slskSuspicious: String { isRU ? "ПОДОЗРИТЕЛЬНЫЙ" : "SUSPICIOUS" }
    public var slskUnconfirmed: String { isRU ? "НЕ ПОДТВЕРЖДЁН" : "UNCONFIRMED" }
    public var slskQueued: String { isRU ? "В ОЧЕРЕДИ" : "QUEUED" }
    public var slskDownload: String { isRU ? "СКАЧАТЬ" : "DOWNLOAD" }
    public var slskChoosePeer: String { isRU ? "ВЫБРАТЬ" : "SELECT" }
    public var slskOtherPeers: String { isRU ? "ДРУГИЕ ПИРЫ" : "OTHER PEERS" }
    public var slskFreeSlot: String { isRU ? "свободный слот" : "free slot" }
    public func slskPeerQueue(_ length: Int) -> String { isRU ? "очередь \(length)" : "queue \(length)" }

    public func slskReleasesCount(_ count: Int) -> String {
        if isRU {
            let word = Self.russianPlural(count, one: "релиз", few: "релиза", many: "релизов")
            return "\(count) \(word)".uppercased()
        }
        return "\(count) \(abs(count) == 1 ? "release" : "releases")".uppercased()
    }

    public func slskExtraPeers(_ count: Int) -> String {
        if isRU {
            let word = Self.russianPlural(count, one: "пир", few: "пира", many: "пиров")
            return "+\(count) \(word)"
        }
        return "+\(count) \(abs(count) == 1 ? "peer" : "peers")"
    }

    public func slskDownloadsSummary(albums: Int, active: Int) -> String {
        if isRU {
            let albWord = Self.russianPlural(albums, one: "альбом", few: "альбома", many: "альбомов")
            return "\(albums) \(albWord) · \(active) акт.".uppercased()
        }
        return "\(albums) \(abs(albums) == 1 ? "album" : "albums") · \(active) active".uppercased()
    }

    public var slskClearFinished: String { isRU ? "ОЧИСТИТЬ ЗАВЕРШЁННЫЕ" : "CLEAR FINISHED" }
    public var slskDownloadsEmptyTitle: String { isRU ? "НЕТ АКТИВНЫХ ЗАГРУЗОК" : "NO ACTIVE OR RECENT DOWNLOADS" }
    public var slskDownloadsEmptyMessage: String {
        isRU
            ? "Загрузки из раздела «Поиск» появятся здесь сгруппированными по альбомам."
            : "Downloads queued from Search will appear here grouped by album."
    }

    public var slskVerifyEmptyTitle: String { isRU ? "ВСЁ ЧИСТО — КОНФЛИКТОВ НЕТ" : "ALL CLEAR — NOTHING TO VERIFY" }
    public var slskVerifyEmptyMessage: String {
        isRU
            ? "Скачанные релизы проверяются и попадают сюда при дублях или вопросах к файлам."
            : "Downloaded releases are checked and routed here if duplicates or issues are found."
    }
    public var slskDuplicatesTitle: String { isRU ? "ДУБЛИ В БИБЛИОТЕКЕ" : "LIBRARY DUPLICATES" }
    public var slskQuarantineTitle: String { isRU ? "КАРАНТИН" : "QUARANTINE" }
    public var slskRecentImportsTitle: String { isRU ? "НЕДАВНИЕ ИМПОРТЫ" : "RECENT IMPORTS" }
    public var slskIdenticalHash: String { isRU ? "ИДЕНТИЧНЫ (SHA-256)" : "IDENTICAL (SHA-256)" }
    public var slskInLibrary: String { isRU ? "В библиотеке:" : "In library:" }
    public var slskDownloaded: String { isRU ? "Скачано:" : "Downloaded:" }
    public var slskKeepExisting: String { isRU ? "ОСТАВИТЬ СТАРЫЙ" : "KEEP EXISTING" }
    public var slskReplace: String { isRU ? "ЗАМЕНИТЬ" : "REPLACE" }
    public var slskKeepBoth: String { isRU ? "ОБЕ РЕДАКЦИИ" : "KEEP BOTH" }
    public var slskImportAnyway: String { isRU ? "ИМПОРТИРОВАТЬ" : "IMPORT ANYWAY" }
    public var slskInFinder: String { isRU ? "В FINDER" : "IN FINDER" }
    public var slskDelete: String { isRU ? "УДАЛИТЬ" : "DELETE" }

    public var slskWishlistHint: String {
        isRU
            ? "Nicotine+ периодически повторяет поиск запросов из вишлиста в фоне."
            : "Nicotine+ periodically re-runs wishlist queries in the background."
    }
    public var slskWishlistPlaceholder: String { isRU ? "Добавить артиста или альбом…" : "Add artist or album query…" }
    public var slskAddWish: String { isRU ? "ДОБАВИТЬ" : "ADD" }
    public var slskWishlistEmptyTitle: String { isRU ? "ВИШЛИСТ ПУСТ" : "YOUR WISHLIST IS EMPTY" }
    public var slskWishlistEmptyMessage: String {
        isRU
            ? "Сохраняйте редкие релизы сюда для автоматического поиска в Soulseek."
            : "Save rare releases here to re-check Soulseek automatically."
    }
    public var slskSearchNow: String { isRU ? "НАЙТИ" : "SEARCH NOW" }
    public var slskRemove: String { isRU ? "УДАЛИТЬ" : "REMOVE" }

    public func slskWishlistInterval(_ seconds: Int) -> String {
        if isRU {
            if seconds >= 3600 && seconds % 3600 == 0 {
                return "КАЖДЫЕ \(seconds / 3600) Ч"
            } else if seconds >= 60 {
                return "КАЖДЫЕ \(seconds / 60) МИН"
            }
            return "КАЖДЫЕ \(seconds) СЕК"
        }
        if seconds >= 3600 && seconds % 3600 == 0 {
            return "EVERY \(seconds / 3600)H"
        } else if seconds >= 60 {
            return "EVERY \(seconds / 60)M"
        }
        return "EVERY \(seconds)S"
    }

    // MARK: - Settings Tabs & Equalizer

    public var settingsTabGeneral: String { isRU ? "ОСНОВНЫЕ" : "GENERAL" }
    public var settingsTabAudio: String { isRU ? "АУДИО" : "AUDIO" }
    public var settingsTabEqualizer: String { isRU ? "ЭКВАЛАЙЗЕР" : "EQUALIZER" }
    public var eqTitle: String { isRU ? "ЭКВАЛАЙЗЕР" : "EQUALIZER" }
    public var eqModeSimple: String { isRU ? "УПРОЩЁННЫЙ" : "SIMPLE" }
    public var eqModeFull: String { isRU ? "ПОЛНЫЙ PEQ" : "FULL PEQ" }
    public var eqAutoPreamp: String { isRU ? "АВТО-ПРЕАМП" : "AUTO PREAMP" }
    public var eqPreamp: String { isRU ? "ПРЕАМП" : "PREAMP" }
    public var eqPresets: String { isRU ? "ПРЕСЕТ" : "PRESET" }
    public var eqSavePreset: String { isRU ? "СОХРАНИТЬ" : "SAVE" }
    public var eqResetFlat: String { isRU ? "СБРОС" : "FLAT" }
    public var eqImportAutoEQ: String { isRU ? "ИМПОРТ .TXT" : "IMPORT .TXT" }
    public var eqExportAutoEQ: String { isRU ? "ЭКСПОРТ .TXT" : "EXPORT .TXT" }
    public var eqAddBand: String { isRU ? "+ ПОЛОСА" : "+ ADD BAND" }
    public var eqRTAToggle: String { isRU ? "СПЕКТР RTA" : "RTA SPECTRUM" }
    public var eqOpenInSettings: String { isRU ? "ОТКРЫТЬ ЭКВАЛАЙЗЕР…" : "OPEN EQUALIZER…" }
    public var eqSoftwareDSP: String { isRU ? "СОФТ DSP" : "SOFTWARE DSP" }
    public var eqHardwareDAC: String { isRU ? "АППАРАТНЫЙ ЦАП" : "HARDWARE DAC" }
    public var eqBypassed: String { isRU ? "ВЫКЛ" : "BYPASSED" }
    public var eqReadFromDAC: String { isRU ? "СЧИТАТЬ С ЦАП" : "READ DAC" }
    public var eqWriteToDAC: String { isRU ? "ЗАПИСАТЬ НА ЦАП" : "WRITE TO DAC" }
    public var eqFitToDAC: String { isRU ? "ПОДОГНАТЬ ПОД ЦАП" : "FIT TO DAC" }
    public var eqDeviceProfileLabel: String { isRU ? "ПРОФИЛЬ УСТРОЙСТВА" : "DEVICE PROFILE" }
    public var eqDawnCompatibility: String { isRU ? "РЕЖИМ DAWN PRO 2" : "DAWN PRO 2 HARDWARE" }

    // MARK: - Archive Sub-Modes (Albums / Artists / Songs) & Instant Search

    public var archiveTabAlbums: String { isRU ? "АЛЬБОМЫ" : "ALBUMS" }
    public var archiveTabArtists: String { isRU ? "АРТИСТЫ" : "ARTISTS" }
    public var archiveTabSongs: String { isRU ? "ТРЕКИ" : "SONGS" }
    public var instantSearchPlaceholder: String {
        isRU ? "Альбомы, артисты, треки, 24/96…" : "Albums, artists, songs, 24/96…"
    }
    public var actionPlayAll: String { isRU ? "СЛУШАТЬ ВСЕ" : "PLAY ALL" }
    public var actionShuffleAll: String { isRU ? "ПЕРЕМЕШАТЬ" : "SHUFFLE" }
    public var artistDiscographyTitle: String { isRU ? "ДИСКОГРАФИЯ" : "DISCOGRAPHY" }
    public var artistAllTracksTitle: String { isRU ? "ВСЕ ТРЕКИ АРТИСТА" : "ALL ARTIST TRACKS" }
    public var songsColTitle: String { isRU ? "НАЗВАНИЕ" : "TITLE" }
    public var songsColArtist: String { isRU ? "АРТИСТ" : "ARTIST" }
    public var songsColAlbum: String { isRU ? "АЛЬБОМ" : "ALBUM" }
    public var songsColFormat: String { isRU ? "ФОРМАТ" : "FORMAT" }
    public var songsColDuration: String { isRU ? "ВРЕМЯ" : "TIME" }
    public var menuInspectQuality: String { isRU ? "Проверить качество (DR / Спектр)…" : "Inspect Audio Quality (DR / Spectrum)…" }

    // MARK: - Audio Quality Inspector

    public var qualityInspectorTitle: String { isRU ? "ПРОВЕРКА КАЧЕСТВА АУДИО" : "AUDIO QUALITY INSPECTION" }
    public var qualityAnalyzing: String { isRU ? "Анализ спектра, разрядности и DR…" : "Analyzing spectrum, bit depth, and DR…" }
    public var qualityInspectFileButton: String { isRU ? "ПРОВЕРИТЬ ФАЙЛ / ПАПКУ…" : "INSPECT FILE / FOLDER…" }
    public var qualityColTrack: String { isRU ? "ФАЙЛ" : "FILE" }
    public var qualityColSpec: String { isRU ? "ПОТОК / БИТ" : "STREAM / BITS" }
    public var qualityColBandwidth: String { isRU ? "СПЕКТР" : "BANDWIDTH" }
    public var qualityColDR: String { "DR" }
    public var qualityColPeakRMS: String { isRU ? "ПИК / RMS" : "PEAK / RMS" }
    public var qualityColVerdict: String { isRU ? "ВЕРДИКТ" : "VERDICT" }
    public var actionClose: String { isRU ? "ЗАКРЫТЬ" : "CLOSE" }

    // MARK: - Soulseek Search Filters & Sorting

    public var slskFilterAllRates: String { isRU ? "ВСЕ ЧАСТОТЫ" : "ALL RATES" }
    public var slskFilterCD1644: String { "16/44.1 CD" }
    public var slskFilterStudio24: String { "24/44–48" }
    public var slskFilterAny24Bit: String { "24-BIT" }
    public var slskFilterHiRes: String { "HI-RES 88.2+" }
    public var slskFilterExactRateMenu: String { isRU ? "ЧАСТОТА" : "RATE" }
    public var slskFilterFreeSlot: String { isRU ? "СВОБОДНЫЙ СЛОТ" : "FREE SLOT" }
    public var slskFilterCleanOnly: String { isRU ? "ТОЛЬКО ЧИСТЫЕ" : "CLEAN ONLY" }
    public var slskFilterSingles: String { isRU ? "+ СИНГЛЫ" : "+ SINGLES" }
    public var slskFilterAllAudio: String { isRU ? "ВСЕ ФОРМАТЫ" : "ALL AUDIO" }
    public var slskFilterEditionAll: String { isRU ? "ВСЕ ИЗДАНИЯ" : "ALL EDITIONS" }
    public var slskFilterEditionStudio: String { "STUDIO" }
    public var slskFilterEditionVinyl: String { "VINYL" }
    public var slskResetFilters: String { isRU ? "СБРОС" : "RESET" }
}

private struct L10nEnvironmentKey: EnvironmentKey {
    static let defaultValue: HushStrings = .en
}

public extension EnvironmentValues {
    var l10n: HushStrings {
        get { self[L10nEnvironmentKey.self] }
        set { self[L10nEnvironmentKey.self] = newValue }
    }
}
