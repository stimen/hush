import Testing
@testable import Hush

@Test func smokeModelContract() {
    let fmt = AudioFormatInfo(codec: "FLAC", sampleRate: 96_000, bitDepth: 24, channels: 2)
    #expect(fmt.compactBadge == "FLAC 24/96")
    #expect(fmt.focusModeBadge == "FLAC · 24-bit / 96 kHz")
}
