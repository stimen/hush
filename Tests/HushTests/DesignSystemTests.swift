import SwiftUI
import Testing
@testable import Hush

@Suite("DesignSystem Tests")
struct DesignSystemTests {
    @Test("ArtworkRadius maps exact specimen sizes to 6 / 8 / 10 / 12")
    func artworkRadiusMapping() {
        #expect(ArtworkRadius.radius(for: 36) == 6)
        #expect(ArtworkRadius.radius(for: 44) == 6)
        #expect(ArtworkRadius.radius(for: 168) == 8)
        #expect(ArtworkRadius.radius(for: 220) == 8)
        #expect(ArtworkRadius.radius(for: 240) == 10)
        #expect(ArtworkRadius.radius(for: 260) == 10)
        #expect(ArtworkRadius.radius(for: 320) == 12)
        #expect(ArtworkRadius.radius(for: 480) == 12)
    }

    @Test("ArtworkRadius handles boundary thresholds accurately")
    func artworkRadiusBoundaries() {
        #expect(ArtworkRadius.radius(for: 52) == 6)
        #expect(ArtworkRadius.radius(for: 53) == 8)
        #expect(ArtworkRadius.radius(for: 224) == 8)
        #expect(ArtworkRadius.radius(for: 225) == 10)
        #expect(ArtworkRadius.radius(for: 280) == 10)
        #expect(ArtworkRadius.radius(for: 281) == 12)

        #expect(ArtworkRadius.radius(for: ArtworkSizeTier.mini) == 6)
        #expect(ArtworkRadius.radius(for: ArtworkSizeTier.grid) == 8)
        #expect(ArtworkRadius.radius(for: ArtworkSizeTier.detail) == 10)
        #expect(ArtworkRadius.radius(for: ArtworkSizeTier.focus) == 12)
    }

    @Test("TimeFormatting formats track timecodes for seconds and hours")
    func formatTime() {
        #expect(TimeFormatting.formatTime(0) == "0:00")
        #expect(TimeFormatting.formatTime(5) == "0:05")
        #expect(TimeFormatting.formatTime(134) == "2:14")
        #expect(TimeFormatting.formatTime(275) == "4:35")
        #expect(TimeFormatting.formatTime(3725) == "1:02:05")
        #expect(TimeFormatting.formatTime(-12) == "0:00")
        #expect(TimeFormatting.formatTime(.nan) == "0:00")
        #expect(TimeFormatting.formatTime(.infinity) == "0:00")
    }

    @Test("TimeFormatting formats negative remaining timecodes")
    func formatRemaining() {
        #expect(TimeFormatting.formatRemaining(current: 134, total: 275) == "-2:21")
        #expect(TimeFormatting.formatRemaining(current: 0, total: 275) == "-4:35")
        #expect(TimeFormatting.formatRemaining(current: 275, total: 275) == "-0:00")
        #expect(TimeFormatting.formatRemaining(current: 300, total: 275) == "-0:00")
        #expect(TimeFormatting.formatRemaining(current: 5, total: 3725) == "-1:02:00")
        #expect(TimeFormatting.formatRemaining(current: .nan, total: 275) == "-0:00")
    }

    @Test("TimeFormatting formats album durations")
    func formatAlbumDuration() {
        #expect(TimeFormatting.formatAlbumDuration(0) == "0 min")
        #expect(TimeFormatting.formatAlbumDuration(42) == "1 min")
        #expect(TimeFormatting.formatAlbumDuration(57 * 60) == "57 min")
        #expect(TimeFormatting.formatAlbumDuration(60 * 60) == "1 hr")
        #expect(TimeFormatting.formatAlbumDuration(72 * 60) == "1 hr 12 min")
    }

    @Test("TimeFormatting formats file sizes")
    func formatFileSize() {
        #expect(TimeFormatting.formatFileSize(512) == "512 B")
        #expect(TimeFormatting.formatFileSize(420_000) == "420 KB")
        #expect(TimeFormatting.formatFileSize(42_800_000) == "42.8 MB")
        #expect(TimeFormatting.formatFileSize(1_140_000_000) == "1.14 GB")
    }

    @Test("Motion durations and reduceMotion helper match SPEC")
    func motionValues() {
        #expect(HushMotion.hover == 0.10)
        #expect(HushMotion.pressRelease == 0.14)
        #expect(HushMotion.focusEnterRouteA == 0.52)
        #expect(HushMotion.focusEnterRouteB == 0.42)
        #expect(HushMotion.focusExit == 0.38)
        #expect(HushMotion.artworkCrossfade == 0.65)
        #expect(HushMotion.gradientTransition == 2.5)
        #expect(HushMotion.idleDelay == 4.0)
        #expect(HushMotion.idleFadeOut == 0.80)
        #expect(HushMotion.idleFadeIn == 0.18)
        #expect(HushMotion.queueEnter == 0.28)
        #expect(HushMotion.queueExit == 0.22)
        #expect(HushMotion.miniPlayerAppear == 0.32)
        #expect(HushMotion.artworkDecodeFade == 0.14)
        #expect(HushMotion.reduceMotionFade == 0.15)

        let normal = HushMotion.easeSettle(duration: HushMotion.focusEnterRouteA)
        #expect(HushMotion.animation(normal, reduceMotion: false) == normal)
        #expect(
            HushMotion.animation(normal, reduceMotion: true)
                == Animation.easeOut(duration: HushMotion.reduceMotionFade)
        )
    }

    @Test("Typography tracking values match SPEC em conversions")
    func typographyTracking() {
        #expect(HushTextStyle.focusTitle.tracking == -0.65)
        #expect(HushTextStyle.pageTitle.tracking == -0.56)
        #expect(HushTextStyle.uiSectionCap.tracking == 0.66)
        #expect(HushTextStyle.monoTech.usesTabularDigits)
    }
}
