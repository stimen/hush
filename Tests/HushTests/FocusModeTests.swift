import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import Hush

@Suite("FocusMode Tests")
@MainActor
struct FocusModeTests {

    // MARK: - Helpers

    private static func makeIsolatedPreferences() -> (preferences: HushPreferences, defaults: UserDefaults, suiteName: String) {
        let suiteName = "com.hush.tests.focusmode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let preferences = HushPreferences(userDefaults: defaults)
        return (preferences, defaults, suiteName)
    }

    private static func makeTrack(
        id: String,
        albumID: String,
        artworkKey: String,
        title: String = "Track"
    ) -> Track {
        Track(
            id: id,
            url: URL(fileURLWithPath: "/tmp/\(id).flac"),
            title: title,
            artist: "Biosphere",
            albumArtist: "Biosphere",
            albumTitle: "Substrata",
            albumID: albumID,
            trackNumber: 1,
            duration: 240,
            fileSize: 25_000_000,
            format: AudioFormatInfo(codec: "FLAC", sampleRate: 96_000, bitDepth: 24, channels: 2),
            artworkKey: artworkKey
        )
    }

    private static func makeSolidImage(r: UInt8, g: UInt8, b: UInt8, size: Int = 64) -> NSImage {
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            bytes[i] = r
            bytes[i + 1] = g
            bytes[i + 2] = b
            bytes[i + 3] = 255
        }
        return makeNSImage(fromRGBA: bytes, width: size, height: size)
    }

    private static func makeMultiRegionImage(size: Int = 64) -> NSImage {
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let idx = (y * size + x) * 4
                if y < size / 2 && x < size / 2 {
                    // Vivid crimson
                    bytes[idx] = 240
                    bytes[idx + 1] = 20
                    bytes[idx + 2] = 30
                } else if y < size / 2 {
                    // Vivid cyan-blue
                    bytes[idx] = 20
                    bytes[idx + 1] = 180
                    bytes[idx + 2] = 250
                } else {
                    // Vivid emerald
                    bytes[idx] = 30
                    bytes[idx + 1] = 220
                    bytes[idx + 2] = 90
                }
                bytes[idx + 3] = 255
            }
        }
        return makeNSImage(fromRGBA: bytes, width: size, height: size)
    }

    private static func makeNSImage(fromRGBA bytes: [UInt8], width: Int, height: Int) -> NSImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let data = Data(bytes) as CFData
        let provider = CGDataProvider(data: data)!
        let cgImage = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
        return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
    }

    private static func makeImageFile(r: UInt8, g: UInt8, b: UInt8, at url: URL) throws {
        let image = makeSolidImage(r: r, g: g, b: b, size: 64)
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:])
        else {
            Issue.record("Failed to encode test PNG image")
            return
        }
        try png.write(to: url)
    }

    // MARK: - AmbientNodeColor & Palette Extraction

    @Test("AmbientNodeColor.clamped enforces saturation <= 0.35 and 0.08 <= lightness <= 0.18")
    func ambientNodeColorClampingBounds() {
        let pureWhite = AmbientNodeColor.clamped(r: 1.0, g: 1.0, b: 1.0)
        #expect(pureWhite.saturation >= 0.0 && pureWhite.saturation <= 0.35)
        #expect(pureWhite.lightness >= 0.08 && pureWhite.lightness <= 0.18)
        #expect(pureWhite.saturation == 0.0)
        #expect(pureWhite.lightness == 0.18)

        let pureBlack = AmbientNodeColor.clamped(r: 0.0, g: 0.0, b: 0.0)
        #expect(pureBlack.saturation >= 0.0 && pureBlack.saturation <= 0.35)
        #expect(pureBlack.lightness >= 0.08 && pureBlack.lightness <= 0.18)
        #expect(pureBlack.saturation == 0.0)
        #expect(pureBlack.lightness == 0.08)

        let saturatedRed = AmbientNodeColor.clamped(r: 1.0, g: 0.0, b: 0.0)
        #expect(saturatedRed.saturation == 0.35)
        #expect(saturatedRed.lightness == 0.18)
        #expect(saturatedRed.hue >= 0.0 && saturatedRed.hue <= 1.0)

        let neonMagenta = AmbientNodeColor.clamped(r: 1.0, g: 0.0, b: 1.0)
        #expect(neonMagenta.saturation == 0.35)
        #expect(neonMagenta.lightness == 0.18)
        #expect(abs(neonMagenta.hue - (5.0 / 6.0)) < 0.001)
    }

    @Test("ArtworkPaletteExtractor clamps bright white and vibrant covers into atmospheric dark bounds")
    func paletteExtractorClampsAllExtractedNodes() {
        let whitePalette = ArtworkPaletteExtractor.extractPalette(from: Self.makeSolidImage(r: 255, g: 255, b: 255))
        for node in [whitePalette.primary, whitePalette.secondary, whitePalette.tertiary] {
            #expect(node.saturation >= 0.0 && node.saturation <= 0.35)
            #expect(node.lightness >= 0.08 && node.lightness <= 0.18)
        }

        let vibrantPalette = ArtworkPaletteExtractor.extractPalette(from: Self.makeMultiRegionImage())
        for node in [vibrantPalette.primary, vibrantPalette.secondary, vibrantPalette.tertiary] {
            #expect(node.saturation >= 0.0 && node.saturation <= 0.35)
            #expect(node.lightness >= 0.08 && node.lightness <= 0.18)
        }
        #expect(vibrantPalette.primary != vibrantPalette.secondary)
        #expect(vibrantPalette.secondary != vibrantPalette.tertiary)
    }

    // MARK: - FocusModeStore Track Change Invariant

    @Test("FocusModeStore.handleTrackChange preserves artwork and palette on same-album tracks and updates on different artworkKey")
    func handleTrackChangeRespectsArtworkKeyInvariant() async throws {
        let (preferences, defaults, suiteName) = Self.makeIsolatedPreferences()
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-focusmode-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempRoot)
        }

        let coverAURL = tempRoot.appendingPathComponent("coverA.png")
        let coverBURL = tempRoot.appendingPathComponent("coverB.png")
        try Self.makeImageFile(r: 220, g: 40, b: 50, at: coverAURL)
        try Self.makeImageFile(r: 30, g: 120, b: 220, at: coverBURL)

        let cache = ArtworkCache(diskDirectoryURL: tempRoot.appendingPathComponent("Cache", isDirectory: true))
        cache.registerSource(.imageFile(coverAURL), forKey: "albumA_key")
        cache.registerSource(.imageFile(coverBURL), forKey: "albumB_key")

        // Pre-populate 960px RAM cache so lookups are synchronous and deterministic.
        _ = await cache.loadImage(forKey: "albumA_key", pixelSize: 960)
        _ = await cache.loadImage(forKey: "albumB_key", pixelSize: 960)

        let track1AlbumA = Self.makeTrack(id: "t1", albumID: "albumA", artworkKey: "albumA_key", title: "Track 1")
        let track2AlbumA = Self.makeTrack(id: "t2", albumID: "albumA", artworkKey: "albumA_key", title: "Track 2")
        let track1AlbumB = Self.makeTrack(id: "t3", albumID: "albumB", artworkKey: "albumB_key", title: "Other Track")

        let store = FocusModeStore(preferences: preferences)
        store.present(route: .miniPlayer, track: track1AlbumA, isPlaying: true, artworkCache: cache)

        // Allow detached palette extraction for album A to settle.
        try await Task.sleep(for: .milliseconds(80))

        let initialImage = try #require(store.displayedArtworkImage)
        let initialPalette = store.palette
        #expect(store.activeArtworkKey == "albumA_key")
        #expect(store.crossfadeOpacity == 1.0)
        #expect(store.previousArtworkImage == nil)

        // Switching to another track in the same album with identical artworkKey must do NOTHING.
        store.handleTrackChange(track2AlbumA, artworkCache: cache)
        #expect(store.activeArtworkKey == "albumA_key")
        #expect(store.displayedArtworkImage === initialImage)
        #expect(store.previousArtworkImage == nil)
        #expect(store.crossfadeOpacity == 1.0)
        #expect(store.palette == initialPalette)

        // Switching to a track with a different artworkKey updates activeArtworkKey and crossfades.
        store.handleTrackChange(track1AlbumB, artworkCache: cache)
        #expect(store.activeArtworkKey == "albumB_key")
        #expect(store.previousArtworkImage === initialImage)
        #expect(store.displayedArtworkImage !== initialImage)
    }

    // MARK: - Exit Route Resolution

    @Test("FocusModeStore respects Route A and Route B for honest Esc return")
    func resolveExitRouteBehavior() {
        let (preferences, defaults, suiteName) = Self.makeIsolatedPreferences()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = FocusModeStore(preferences: preferences)
        let cache = ArtworkCache()
        let track1 = Self.makeTrack(id: "t1", albumID: "album-1", artworkKey: "art-1", title: "Track 1")

        // Route B (entered from Mini-Player): MUST return honestly to .miniPlayer
        // even if the playing album cell is visible on screen or open on Album Page.
        store.present(route: .miniPlayer, track: track1, isPlaying: true, artworkCache: cache)
        #expect(
            store.resolveExitRoute(
                currentAlbumID: "album-1",
                visibleAlbumIDs: ["album-1", "album-2"],
                selectedAlbumID: nil
            ) == .miniPlayer
        )
        #expect(
            store.resolveExitRoute(
                currentAlbumID: "album-1",
                visibleAlbumIDs: [],
                selectedAlbumID: "album-1"
            ) == .miniPlayer
        )

        // Route A (entered from Album Cell / Album Page):
        store.present(route: .albumCell(albumID: "album-1"), track: track1, isPlaying: true, artworkCache: cache)

        // Open on Album Page for the playing album -> .albumCell
        #expect(
            store.resolveExitRoute(
                currentAlbumID: "album-1",
                visibleAlbumIDs: [],
                selectedAlbumID: "album-1"
            ) == .albumCell(albumID: "album-1")
        )

        // Library grid with playing album visible -> .albumCell
        #expect(
            store.resolveExitRoute(
                currentAlbumID: "album-1",
                visibleAlbumIDs: ["album-1", "album-2"],
                selectedAlbumID: nil
            ) == .albumCell(albumID: "album-1")
        )

        // Library grid with playing album scrolled off-screen -> .miniPlayer
        #expect(
            store.resolveExitRoute(
                currentAlbumID: "album-1",
                visibleAlbumIDs: ["album-2", "album-3"],
                selectedAlbumID: nil
            ) == .miniPlayer
        )

        // Pre-fetched cell whose rect sits clipped behind the toolbar/mini-player -> .miniPlayer
        let workspace = CGRect(x: 220, y: 52, width: 980, height: 652)
        let clippedBehindMiniPlayer = CGRect(x: 248, y: 690, width: 170, height: 170)
        #expect(
            store.resolveExitRoute(
                currentAlbumID: "album-1",
                visibleAlbumIDs: ["album-1"],
                selectedAlbumID: nil,
                cellAnchorRect: clippedBehindMiniPlayer,
                visibleWorkspaceRect: workspace
            ) == .miniPlayer
        )

        // Cell solidly inside workspace viewport -> .albumCell
        let visibleCell = CGRect(x: 248, y: 120, width: 170, height: 170)
        #expect(
            store.resolveExitRoute(
                currentAlbumID: "album-1",
                visibleAlbumIDs: ["album-1"],
                selectedAlbumID: nil,
                cellAnchorRect: visibleCell,
                visibleWorkspaceRect: workspace
            ) == .albumCell(albumID: "album-1")
        )

        // Track advanced to a different album while in Focus Mode -> .miniPlayer (never jumps to wrong cell)
        #expect(
            store.resolveExitRoute(
                currentAlbumID: "album-2",
                visibleAlbumIDs: ["album-1", "album-2"],
                selectedAlbumID: nil
            ) == .miniPlayer
        )

        // No current album -> .miniPlayer
        #expect(
            store.resolveExitRoute(
                currentAlbumID: nil,
                visibleAlbumIDs: ["album-1"],
                selectedAlbumID: nil
            ) == .miniPlayer
        )

        // Entry route helper for ⌘E picks .albumCell when visible, else .miniPlayer
        #expect(
            store.resolveEntryRoute(
                currentAlbumID: "album-1",
                visibleAlbumIDs: ["album-1"],
                selectedAlbumID: nil,
                cellAnchorRect: visibleCell,
                visibleWorkspaceRect: workspace
            ) == .albumCell(albumID: "album-1")
        )
        #expect(
            store.resolveEntryRoute(
                currentAlbumID: "album-1",
                visibleAlbumIDs: ["album-1"],
                selectedAlbumID: nil,
                cellAnchorRect: clippedBehindMiniPlayer,
                visibleWorkspaceRect: workspace
            ) == .miniPlayer
        )
    }

    // MARK: - First-Time Hint Persistence

    @Test("dismissFirstTimeHint persists hasDismissedFocusHint = true")
    func dismissFirstTimeHintPersistsPreference() {
        let (preferences, defaults, suiteName) = Self.makeIsolatedPreferences()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(preferences.hasDismissedFocusHint == false)

        let store = FocusModeStore(preferences: preferences)
        #expect(store.showFirstTimeHint == true)

        store.dismissFirstTimeHint()

        #expect(store.showFirstTimeHint == false)
        #expect(preferences.hasDismissedFocusHint == true)

        let rehydratedStore = FocusModeStore(preferences: HushPreferences(userDefaults: defaults))
        #expect(rehydratedStore.showFirstTimeHint == false)
    }

    // MARK: - 4×4 MeshGradient Gas & Rhythm Medium

    @Test("AmbientGasMedium diffuses rhythm taps continuously in 4x4 mesh without restarting, respects ceiling 1.0, and decays cleanly")
    func meshGasMediumDiffusesContinuouslyAndRespectsCeiling() {
        let medium = AmbientGasMedium()
        let zeroState = medium.advance(to: 10.0)
        #expect(zeroState.innerDensity == 0.0)
        #expect(zeroState.outerDensity == 0.0)

        // Tap 1 injects inner density around the cover
        medium.injectTap(at: 10.0)
        let afterTap1 = medium.advance(to: 10.0)
        #expect(afterTap1.innerDensity > 0.50 && afterTap1.innerDensity < 0.70)
        #expect(medium.isActive(at: 10.0))

        // 180ms later: inner density diffuses outward into outerDensity
        let diffused = medium.advance(to: 10.18)
        #expect(diffused.innerDensity < afterTap1.innerDensity)
        #expect(diffused.outerDensity > afterTap1.outerDensity)

        // Tap 2 adds density into the existing medium without resetting or dropping outerDensity
        medium.injectTap(at: 10.18)
        let afterTap2 = medium.advance(to: 10.18)
        #expect(afterTap2.innerDensity > diffused.innerDensity)
        #expect(afterTap2.outerDensity >= diffused.outerDensity)

        // Rapid rhythm clicks smoothly respect the soft ceiling <= 1.0
        var t = 10.38
        for _ in 0..<10 {
            medium.injectTap(at: t)
            let s = medium.advance(to: t)
            #expect(s.innerDensity <= 1.0)
            #expect(s.outerDensity <= 1.0)
            t += 0.20
        }

        // Decays back to quiet silence after ~1.8s without snapping
        let settled = medium.advance(to: t + 1.8)
        #expect(settled.innerDensity < 0.02)
        #expect(settled.outerDensity < 0.04)
    }

    @Test("AmbientGasMeshBuilder maintains pinned 4x4 corners, non-folding boundaries, Reduce Motion lock, and outward tap displacement")
    func meshGradientBuilderGeometryAndDarkBlueM83PaletteInvariants() {
        // Dark-blue M83 ("Hurry Up, We're Dreaming") style palette
        let m83Palette = AmbientPalette(
            primary: AmbientNodeColor.clamped(r: 0.06, g: 0.12, b: 0.34),
            secondary: AmbientNodeColor.clamped(r: 0.16, g: 0.10, b: 0.30),
            tertiary: AmbientNodeColor.clamped(r: 0.05, g: 0.20, b: 0.32)
        )
        for node in [m83Palette.primary, m83Palette.secondary, m83Palette.tertiary] {
            #expect(node.saturation <= 0.35)
            #expect(node.lightness >= 0.08 && node.lightness <= 0.18)
        }

        let calm = AmbientGasState(innerDensity: 0, outerDensity: 0, biasAngle: 0)
        let pulsed = AmbientGasState(innerDensity: 0.85, outerDensity: 0.45, biasAngle: 0.5)

        let frameA = AmbientGasMeshBuilder.build(
            phase: 5.0,
            palette: m83Palette,
            medium: calm,
            parallax: .zero,
            reduceMotion: false
        )
        #expect(frameA.points.count == 16)
        #expect(frameA.colors.count == 16)

        // 4 corners strictly pinned so mesh never detaches from viewport edges
        #expect(frameA.points[0] == SIMD2<Float>(0, 0))
        #expect(frameA.points[3] == SIMD2<Float>(1, 0))
        #expect(frameA.points[12] == SIMD2<Float>(0, 1))
        #expect(frameA.points[15] == SIMD2<Float>(1, 1))

        // Edge points stay strictly on edges and ordered (no patch folding)
        #expect(frameA.points[1].y == 0 && frameA.points[2].y == 0)
        #expect(frameA.points[1].x < frameA.points[2].x)
        #expect(frameA.points[13].y == 1 && frameA.points[14].y == 1)
        #expect(frameA.points[13].x < frameA.points[14].x)
        #expect(frameA.points[4].x == 0 && frameA.points[8].x == 0)
        #expect(frameA.points[4].y < frameA.points[8].y)
        #expect(frameA.points[7].x == 1 && frameA.points[11].x == 1)
        #expect(frameA.points[7].y < frameA.points[11].y)

        // Rhythm tap pushes inner points outward away from center (0.5, 0.5)
        let framePulsed = AmbientGasMeshBuilder.build(
            phase: 5.0,
            palette: m83Palette,
            medium: pulsed,
            parallax: .zero,
            reduceMotion: false
        )
        #expect(framePulsed.points[5].x < frameA.points[5].x)
        #expect(framePulsed.points[6].x > frameA.points[6].x)

        // Reduce Motion locks drift across different phases
        let rm1 = AmbientGasMeshBuilder.build(phase: 1.0, palette: m83Palette, medium: calm, parallax: .zero, reduceMotion: true)
        let rm2 = AmbientGasMeshBuilder.build(phase: 14.0, palette: m83Palette, medium: calm, parallax: .zero, reduceMotion: true)
        #expect(rm1.points == rm2.points)
    }
}
