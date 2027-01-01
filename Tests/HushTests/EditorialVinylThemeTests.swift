import Foundation
import SwiftUI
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

    @Test("Genre deduplication merges AMBIENT/AMBIENT MUSIC, R&B/RNB, and Drum & Bass/Drum and Bass without mutating search")
    func genreDedupMergesVariantsAndPreservesRawSearch() {
        let trackAmbient = Track(
            id: "t-amb",
            url: URL(fileURLWithPath: "/tmp/amb/01.flac"),
            title: "Drift",
            artist: "Brian Eno",
            albumArtist: "Brian Eno",
            albumTitle: "Ambient 1",
            albumID: "alb-amb",
            trackNumber: 1,
            discNumber: 1,
            year: 1978,
            duration: 210,
            format: AudioFormatInfo(codec: "FLAC", sampleRate: 44_100, bitDepth: 16, channels: 2),
            artworkKey: "k-amb"
        )
        let trackAmbientMusic = Track(
            id: "t-amb-music",
            url: URL(fileURLWithPath: "/tmp/ambm/01.flac"),
            title: "Selected Works",
            artist: "Aphex Twin",
            albumArtist: "Aphex Twin",
            albumTitle: "SAW II",
            albumID: "alb-amb-music",
            trackNumber: 1,
            discNumber: 1,
            year: 1994,
            duration: 240,
            format: AudioFormatInfo(codec: "FLAC", sampleRate: 44_100, bitDepth: 16, channels: 2),
            artworkKey: "k-ambm"
        )

        let albumAmbient = Album(
            id: "alb-amb",
            title: "Ambient 1",
            artist: "Brian Eno",
            year: 1978,
            genre: "Ambient, R&B",
            folderURL: URL(fileURLWithPath: "/tmp/amb"),
            artworkKey: "k-amb",
            tracks: [trackAmbient]
        )
        let albumAmbientMusic = Album(
            id: "alb-amb-music",
            title: "SAW II",
            artist: "Aphex Twin",
            year: 1994,
            genre: "Ambient Music; RNB, Drum & Bass",
            folderURL: URL(fileURLWithPath: "/tmp/ambm"),
            artworkKey: "k-ambm",
            tracks: [trackAmbientMusic]
        )
        let albumDnB = Album(
            id: "alb-dnb",
            title: "Timeless",
            artist: "Goldie",
            year: 1995,
            genre: "Drum and Bass",
            folderURL: URL(fileURLWithPath: "/tmp/dnb"),
            artworkKey: "k-dnb",
            tracks: []
        )

        // Dedup keys collapse redundant suffixes and conjunction variants
        #expect(EditorialVinylFormatting.genreDedupKey("AMBIENT") == EditorialVinylFormatting.genreDedupKey("AMBIENT MUSIC"))
        #expect(EditorialVinylFormatting.genreDedupKey("R&B") == EditorialVinylFormatting.genreDedupKey("RNB"))
        #expect(EditorialVinylFormatting.genreDedupKey("DRUM & BASS") == EditorialVinylFormatting.genreDedupKey("DRUM AND BASS"))

        // Chip catalog exposes one deduplicated chip per equivalence class
        let catalog = EditorialVinylFormatting.normalizedGenreCatalog(from: [albumAmbient, albumAmbientMusic, albumDnB])
        #expect(catalog.contains("AMBIENT"))
        #expect(!catalog.contains("AMBIENT MUSIC"))
        #expect(catalog.filter { EditorialVinylFormatting.genreDedupKey($0) == "RNB" }.count == 1)
        #expect(catalog.filter { EditorialVinylFormatting.genreDedupKey($0) == "DRUMNBASS" }.count == 1)

        // Selecting merged chip "AMBIENT" matches both raw tags ("Ambient" and "Ambient Music")
        #expect(EditorialVinylFormatting.albumMatchesGenre(albumAmbient, selectedGenre: "AMBIENT"))
        #expect(EditorialVinylFormatting.albumMatchesGenre(albumAmbientMusic, selectedGenre: "AMBIENT"))
        #expect(!EditorialVinylFormatting.albumMatchesGenre(albumDnB, selectedGenre: "AMBIENT"))
        #expect(EditorialVinylFormatting.albumMatchesGenre(albumAmbientMusic, selectedGenre: "DRUM AND BASS"))
        #expect(EditorialVinylFormatting.albumMatchesGenre(albumDnB, selectedGenre: "DRUM & BASS"))

        // Raw metadata and LibrarySearchIndex search by original tag ("Ambient Music") remain intact
        #expect(albumAmbientMusic.genre == "Ambient Music; RNB, Drum & Bass")
        let searchIndex = LibrarySearchIndex(albums: [albumAmbient, albumAmbientMusic, albumDnB])
        let rawTagResults = searchIndex.search("Ambient Music")
        #expect(rawTagResults.albums.contains(where: { $0.id == albumAmbientMusic.id }))
    }

    @Test("AppLanguage disambiguates playback status labels from transport action verbs")
    func playbackStatusAndTransportActionsAreDisambiguated() {
        let ru = HushStrings.ru
        #expect(ru.statusPaused != ru.actionPause)
        #expect(ru.statusPaused == "НА ПАУЗЕ")
        #expect(ru.actionPause == "ПАУЗА")
        #expect(ru.actionResume != ru.actionNext)
        #expect(ru.actionResume == "ПРОДОЛЖИТЬ")
        #expect(ru.actionNext == "ДАЛЕЕ")

        let en = HushStrings.en
        #expect(en.statusPaused != en.actionPause)
        #expect(en.statusPaused == "PAUSED")
        #expect(en.actionPause == "PAUSE")
        #expect(en.actionResume != en.actionNext)
    }

    @Test("EditorialVinylMotion tokens enforce MOTION.md timings, zero bounce, Reduce Motion nil, and scrubbing numeric cutoff")
    func editorialMotionSpecTokens() {
        #expect(EditorialVinylMotion.hoverEnterDuration == 0.05)
        #expect(EditorialVinylMotion.hoverExitDuration == 0.11)
        #expect(EditorialVinylMotion.numericDuration == 0.14)
        #expect(EditorialVinylMotion.settleDuration == 0.15)
        #expect(EditorialVinylMotion.snappyDuration == 0.16)

        // Base snappy curve has exact 0.16s duration and zero bounce
        #expect(HushMotion.baseSnappy == .snappy(duration: 0.16, extraBounce: 0))
        #expect(EditorialVinylMotion.segmentIndicator == .snappy(duration: 0.16, extraBounce: 0))

        // Reduce Motion returns nil (instant cut)
        #expect(EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: true) == nil)
        #expect(EditorialVinylMotion.animation(EditorialVinylMotion.stateChange, reduceMotion: false) == EditorialVinylMotion.stateChange)
        #expect(EditorialVinylMotion.hoverAnimation(isHovered: true, reduceMotion: true) == nil)
        #expect(EditorialVinylMotion.hoverAnimation(isHovered: false, reduceMotion: true) == nil)
        #expect(EditorialVinylMotion.hoverAnimation(isHovered: true, reduceMotion: false) != nil)
        #expect(EditorialVinylMotion.hoverAnimation(isHovered: false, reduceMotion: false) != nil)

        // Numeric transition disables (nil) during active scrubbing (isEnabled == false) and under Reduce Motion
        #expect(EditorialVinylMotion.numericAnimation(isEnabled: false, reduceMotion: false) == nil)
        #expect(EditorialVinylMotion.numericAnimation(isEnabled: true, reduceMotion: true) == nil)
        #expect(EditorialVinylMotion.numericAnimation(isEnabled: true, reduceMotion: false) == EditorialVinylMotion.numericTransition)
    }
}
