import Foundation
import Testing
@testable import Hush

@Suite("Editorial Vinyl Theme & Preferences Tests")
struct EditorialVinylThemeTests {
    @Test("HushPreferences persists EditorialAppearance and resolves EditorialVinylPalette")
    @MainActor
    func editorialAppearancePersistsAndResolvesPalette() {
        let suiteName = "hush.tests.editorialAppearance.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = HushPreferences(userDefaults: defaults)
        #expect(first.editorialAppearance == .light)

        first.editorialAppearance = .dark
        let restoredDark = HushPreferences(userDefaults: defaults)
        #expect(restoredDark.editorialAppearance == .dark)

        restoredDark.editorialAppearance = .system
        let restoredSystem = HushPreferences(userDefaults: defaults)
        #expect(restoredSystem.editorialAppearance == .system)

        let lightPalette = EditorialVinylPalette.resolved(for: .light, systemColorScheme: .dark)
        let darkPalette = EditorialVinylPalette.resolved(for: .dark, systemColorScheme: .light)
        let systemDarkPalette = EditorialVinylPalette.resolved(for: .system, systemColorScheme: .dark)
        let systemLightPalette = EditorialVinylPalette.resolved(for: .system, systemColorScheme: .light)

        #expect(lightPalette == .light)
        #expect(darkPalette == .dark)
        #expect(systemDarkPalette == .dark)
        #expect(systemLightPalette == .light)
        #expect(lightPalette.vermilionPausedOpacity == 0.30)
        #expect(darkPalette.vermilionPausedOpacity == 0.45)
        #expect(darkPalette.obiBorder != darkPalette.obiBackground)
    }

    @Test("EditorialVinylFormatting computes deterministic catalog codes, side codes, and tabular durations")
    func editorialFormattingDeterministic() {
        let track1 = Track(
            id: "t1",
            url: URL(fileURLWithPath: "/tmp/01.flac"),
            title: "Stillness Before Rain",
            artist: "Kenji Takahashi",
            albumArtist: "Kenji Takahashi",
            albumTitle: "Hush",
            albumID: "alb1",
            trackNumber: 1,
            discNumber: 1,
            year: 2026,
            duration: 258,
            format: AudioFormatInfo(codec: "FLAC", sampleRate: 96_000, bitDepth: 24, channels: 2),
            artworkKey: "art1"
        )
        let track4 = Track(
            id: "t4",
            url: URL(fileURLWithPath: "/tmp/04.flac"),
            title: "Subway Echo",
            artist: "Kenji Takahashi",
            albumArtist: "Kenji Takahashi",
            albumTitle: "Hush",
            albumID: "alb1",
            trackNumber: 4,
            discNumber: 1,
            year: 2026,
            duration: 246,
            format: AudioFormatInfo(codec: "FLAC", sampleRate: 96_000, bitDepth: 24, channels: 2),
            artworkKey: "art1"
        )
        let album = Album(
            id: "alb1",
            title: "Hush",
            artist: "Kenji Takahashi",
            year: 2026,
            folderURL: URL(fileURLWithPath: "/tmp"),
            artworkKey: "art1",
            tracks: [track1, track4]
        )

        #expect(EditorialVinylFormatting.catalogCode(for: album, fallbackIndex: 4) == "HSH-004")
        #expect(EditorialVinylFormatting.formatEditorialDuration(258) == "04:18")
        #expect(EditorialVinylFormatting.resolutionBadge(for: track1.format) == "24/96")
        #expect(EditorialVinylFormatting.sideTrackCode(for: track1, index: 0, totalCount: 4) == "A1")
        #expect(EditorialVinylFormatting.sideTrackCode(for: track4, index: 3, totalCount: 4) == "B2")
        #expect(EditorialVinylFormatting.zeroPaddedIndex(1) == "01")
    }

    @Test("Genre normalization splits commas/semicolons and deduplicates Hip Hop / Hip-Hop")
    func genreNormalizationSplitsAndDeduplicates() {
        let parsed = EditorialVinylFormatting.normalizedGenres(from: "Dubstep, Ambient Music; 2-Step, dubstep")
        #expect(parsed == ["DUBSTEP", "AMBIENT MUSIC", "2-STEP"])

        let albumA = Album(
            id: "a1",
            title: "Beats",
            artist: "Artist A",
            genre: "Hip Hop, Instrumental",
            folderURL: URL(fileURLWithPath: "/tmp/a"),
            artworkKey: "k1",
            tracks: []
        )
        let albumB = Album(
            id: "a2",
            title: "Rhymes",
            artist: "Artist B",
            genre: "Hip-Hop; Lo-Fi",
            folderURL: URL(fileURLWithPath: "/tmp/b"),
            artworkKey: "k2",
            tracks: []
        )

        let catalog = EditorialVinylFormatting.normalizedGenreCatalog(from: [albumA, albumB])
        #expect(catalog == ["HIP-HOP", "INSTRUMENTAL", "LO-FI"])
        #expect(EditorialVinylFormatting.albumMatchesGenre(albumA, selectedGenre: "HIP-HOP"))
        #expect(EditorialVinylFormatting.albumMatchesGenre(albumB, selectedGenre: "HIP HOP"))
        #expect(!EditorialVinylFormatting.albumMatchesGenre(albumA, selectedGenre: "LO-FI"))
    }

    @Test("Editorial navigation uses clear words without cryptic abbreviations")
    func navigationLabelsAreReadableWords() {
        let labels = EditorialVinylScreen.allCases.map(\.navigationLabel)
        #expect(labels == ["ARCHIVE", "ALBUM", "NOW PLAYING", "LYRICS", "QUEUE", "SOULSEEK"])

        let ruLabels = EditorialVinylScreen.allCases.map { $0.navigationLabel(l10n: .ru) }
        #expect(ruLabels == ["АРХИВ", "АЛЬБОМ", "ПЛЕЕР", "ТЕКСТ", "ОЧЕРЕДЬ", "SOULSEEK"])
    }

    @Test("AppLanguage persists and Russian pluralization/duration formatting are exact")
    @MainActor
    func localizationPersistsAndPluralizes() {
        let suiteName = "hush.tests.language.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = HushPreferences(userDefaults: defaults)
        #expect(prefs.appLanguage == .system)

        prefs.appLanguage = .ru
        #expect(HushPreferences(userDefaults: defaults).appLanguage == .ru)

        #expect(AppLanguage.system.resolved(preferredLanguages: ["ru-RU"]) == .ru)
        #expect(AppLanguage.system.resolved(preferredLanguages: ["en-US"]) == .en)

        let ru = HushStrings.ru
        #expect(ru.tracksPlainCount(1) == "1 ТРЕК")
        #expect(ru.tracksPlainCount(2) == "2 ТРЕКА")
        #expect(ru.tracksPlainCount(5) == "5 ТРЕКОВ")
        #expect(ru.tracksPlainCount(11) == "11 ТРЕКОВ")
        #expect(ru.tracksPlainCount(21) == "21 ТРЕК")

        #expect(ru.albumsPhrase(1) == "01 АЛЬБОМ")
        #expect(ru.albumsPhrase(2) == "02 АЛЬБОМА")
        #expect(ru.albumsPhrase(5) == "05 АЛЬБОМОВ")

        #expect(ru.formatAlbumDuration(3660) == "1 Ч 1 МИН")
        #expect(ru.formatAlbumDuration(2220) == "37 МИН")
        #expect(HushStrings.en.formatAlbumDuration(3660) == "1 HR 1 MIN")
        #expect(HushStrings.en.formatAlbumDuration(2220) == "37 MIN")

        #expect(ru.allFilterLabel(count: 22) == "ВСЕ (22)")
        #expect(ru.sortLabel(.recentlyAdded) == "НЕДАВНИЕ")
        #expect(ru.audioPathTitle == "АУДИОТРАКТ")
    }
}
