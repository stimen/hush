import Foundation
import Testing
@testable import Hush

@Suite("Audio Engine & CoreAudio Monitor Tests")
struct AudioEngineTests {
    @Test("CoreAudioDeviceMonitor returns a non-empty output device name")
    func defaultOutputDeviceNameIsNonEmpty() {
        let name = CoreAudioDeviceMonitor.fetchDefaultOutputDeviceName()
        #expect(!name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    @Test("CoreAudioDeviceMonitor initializes with current output device name")
    @MainActor
    func monitorInitializesWithDeviceName() {
        let monitor = CoreAudioDeviceMonitor()
        #expect(!monitor.currentOutputDeviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        monitor.stopMonitoring()
    }

    @Test("AudioEngine.loadAndPlay throws fileMissing for non-existent file")
    @MainActor
    func loadAndPlayThrowsFileMissing() {
        let engine = AudioEngine()
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-nonexistent-\(UUID().uuidString).flac")

        do {
            _ = try engine.loadAndPlay(url: missingURL)
            Issue.record("Expected AudioEngineError.fileMissing to be thrown")
        } catch let error as AudioEngineError {
            #expect(error == .fileMissing(missingURL))
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("AudioEngine.loadAndPlay throws unreadableFile for invalid audio data")
    @MainActor
    func loadAndPlayThrowsUnreadableForInvalidData() throws {
        let engine = AudioEngine()
        let corruptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("hush-corrupt-\(UUID().uuidString).flac")
        try Data("not-an-audio-file".utf8).write(to: corruptURL)
        defer { try? FileManager.default.removeItem(at: corruptURL) }

        do {
            _ = try engine.loadAndPlay(url: corruptURL)
            Issue.record("Expected AudioEngineError.unreadableFile to be thrown")
        } catch let error as AudioEngineError {
            if case .unreadableFile(let url, _) = error {
                #expect(url == corruptURL)
            } else {
                Issue.record("Expected .unreadableFile, got \(error)")
            }
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("AudioEngine clamps volume between 0.0 and 1.0")
    @MainActor
    func volumeClamping() {
        let engine = AudioEngine()

        engine.setVolume(-0.5)
        #expect(engine.volume == 0.0)

        engine.setVolume(1.5)
        #expect(engine.volume == 1.0)

        engine.setVolume(0.42)
        #expect(engine.volume == 0.42)
    }

    @Test("PlaybackGenerationGuard invalidates superseded tokens")
    func generationGuardInvalidatesOldTokens() {
        let guardToken = PlaybackGenerationGuard()
        let gen1 = guardToken.advance()
        #expect(guardToken.isCurrent(gen1))

        let gen2 = guardToken.advance()
        #expect(!guardToken.isCurrent(gen1))
        #expect(guardToken.isCurrent(gen2))
    }

    @Test("AudioEngine.stop advances generation and clears playback state")
    @MainActor
    func stopAdvancesGenerationAndResetsState() {
        let engine = AudioEngine()
        var finishedCount = 0
        engine.onTrackFinished = {
            finishedCount += 1
        }

        let beforeStop = engine.currentGeneration
        engine.stop()
        let afterStop = engine.currentGeneration

        #expect(afterStop > beforeStop)
        #expect(!engine.isPlaying)
        #expect(engine.duration == 0)
        #expect(engine.anchor == nil)
        #expect(engine.currentTime() == 0)
        #expect(finishedCount == 0)
    }
}
