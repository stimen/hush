import Foundation
@preconcurrency import WhisperKit

/// Progress updates emitted by on-device WhisperKit transcription.
public enum WhisperTranscriptionProgress: Sendable {
    case downloadingModel(progress: Double, variant: WhisperModelVariant)
    case preparingModel(variant: WhisperModelVariant)
    case transcribing(progress: Double, partialLines: [LyricsLine], variant: WhisperModelVariant)
}

/// Errors thrown by `WhisperLyricsTranscriber`.
public enum WhisperTranscriptionError: Error, LocalizedError, Sendable {
    case fileMissing
    case noVocalsDetected
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .fileMissing:
            return "Audio file is missing or unreadable."
        case .noVocalsDetected:
            return "No vocals were detected in this track."
        case .cancelled:
            return "Transcription cancelled."
        }
    }
}

/// Thread-safe cancellation flag shared across WhisperKit's synchronous callback boundary.
private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled: Bool = false

    func cancel() {
        lock.withLock { cancelled = true }
    }

    var isCancelled: Bool {
        lock.withLock { cancelled }
    }
}

/// On-device Apple Silicon (CoreML / ANE / Metal) WhisperKit transcriber for Hush.
/// Models are cached in `~/Library/Application Support/Hush/Models/WhisperKit` and loaded lazily on demand.
public actor WhisperLyricsTranscriber {
    public let modelsBaseURL: URL

    private var loadedPipeline: WhisperKit?
    private var loadedVariant: WhisperModelVariant?

    public init(modelsBaseURL: URL? = nil) {
        if let modelsBaseURL {
            self.modelsBaseURL = modelsBaseURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.modelsBaseURL = appSupport
                .appendingPathComponent("Hush", isDirectory: true)
                .appendingPathComponent("Models", isDirectory: true)
                .appendingPathComponent("WhisperKit", isDirectory: true)
        }
    }

    /// Checks whether the requested model variant folder is already cached locally on disk.
    public func isModelDownloaded(_ variant: WhisperModelVariant) -> Bool {
        locateLocalModelFolder(for: variant) != nil
    }

    /// Transcribes a local audio track (`.flac`, `.alac`, `.m4a`, `.wav`, `.mp3`, etc.) on-device
    /// into a synchronized `LyricsDocument` using WhisperKit.
    public func transcribe(
        track: Track,
        variant: WhisperModelVariant,
        onProgress: @escaping @Sendable (WhisperTranscriptionProgress) -> Void
    ) async throws -> LyricsDocument {
        guard FileManager.default.fileExists(atPath: track.url.path) else {
            throw WhisperTranscriptionError.fileMissing
        }

        try Task.checkCancellation()
        let pipeline = try await ensurePipeline(variant: variant, onProgress: onProgress)
        try Task.checkCancellation()

        onProgress(.transcribing(progress: 0.02, partialLines: [], variant: variant))

        let cancellationFlag = CancellationFlag()
        let totalDuration = max(1.0, track.duration)
        let options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: nil,
            temperature: 0.0,
            temperatureIncrementOnFallback: 0.2,
            temperatureFallbackCount: 3,
            usePrefillPrompt: true,
            usePrefillCache: true,
            detectLanguage: true,
            skipSpecialTokens: true,
            withoutTimestamps: false,
            wordTimestamps: false,
            suppressBlank: true,
            compressionRatioThreshold: 2.2,
            logProbThreshold: -1.0,
            firstTokenLogProbThreshold: -1.5,
            noSpeechThreshold: 0.65,
            chunkingStrategy: .vad
        )

        let rawResults: [TranscriptionResult] = try await withTaskCancellationHandler {
            try await pipeline.transcribe(
                audioPath: track.url.path,
                decodeOptions: options,
                callback: { progress in
                    if cancellationFlag.isCancelled || Task.isCancelled {
                        return false
                    }
                    let partialText = Self.cleanSegmentText(progress.text)
                    let estimatedRatio = min(
                        0.95,
                        max(0.05, Double(progress.windowId + 1) * 30.0 / totalDuration)
                    )
                    let previewLines: [LyricsLine] = partialText.isEmpty
                        ? []
                        : [LyricsLine(id: 0, startTime: nil, text: partialText)]
                    onProgress(.transcribing(progress: estimatedRatio, partialLines: previewLines, variant: variant))
                    return true
                }
            )
        } onCancel: {
            cancellationFlag.cancel()
        }

        try Task.checkCancellation()

        let segments = rawResults.flatMap(\.segments)
        let detectedLanguage = rawResults.first?.language
        let lines = Self.buildLyricsLines(from: segments)

        guard !lines.isEmpty else {
            throw WhisperTranscriptionError.noVocalsDetected
        }

        let formattedLRC = LRCParser.formatLRC(lines: lines)
        return LyricsDocument(
            lines: lines,
            isSynced: true,
            source: .whisperNeural,
            rawText: formattedLRC,
            language: detectedLanguage
        )
    }

    // MARK: - Pure Segment Cleaning & Formatting (unit-testable)

    /// Cleans raw Whisper segments into calm, readable synchronized `LyricsLine` entries:
    /// strips Whisper token tags (`<|...|>`) and non-vocal hallucinations (`[Music]`, `(Instrumental)`),
    /// deduplicates consecutive repeated hallucination loops, and sorts chronologically.
    public static func buildLyricsLines(from segments: [TranscriptionSegment]) -> [LyricsLine] {
        let sorted = segments.sorted { $0.start < $1.start }
        var cleaned: [(start: TimeInterval, text: String)] = []
        var lastNormalized = ""
        var consecutiveRepeatCount = 0

        for segment in sorted {
            // Skip high-confidence silence / instrumental segments.
            if segment.noSpeechProb > 0.78 && segment.avgLogprob < -0.9 {
                continue
            }

            let text = cleanSegmentText(segment.text)
            guard !text.isEmpty, !isNonVocalArtifact(text) else {
                continue
            }

            let normalized = text.lowercased()
            if normalized == lastNormalized {
                consecutiveRepeatCount += 1
                // Allow a chorus line repeated twice, suppress runaway Whisper hallucination loops.
                if consecutiveRepeatCount >= 2 {
                    continue
                }
            } else {
                lastNormalized = normalized
                consecutiveRepeatCount = 0
            }

            cleaned.append((start: max(0, TimeInterval(segment.start)), text: text))
        }

        return cleaned.enumerated().map { index, item in
            LyricsLine(id: index, startTime: item.start, text: item.text)
        }
    }

    public static func cleanSegmentText(_ raw: String) -> String {
        var text = raw
        // Strip any stray Whisper special tokens like `<|0.00|>`, `<|en|>`, `<|transcribe|>`.
        if let regex = try? NSRegularExpression(pattern: #"<\|[^|]+\|>"#) {
            let range = NSRange(text.startIndex..., in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        }
        return text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isNonVocalArtifact(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }

        // Reject pure punctuation / music note symbols.
        let letters = trimmed.unicodeScalars.filter { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }
        if letters.isEmpty { return true }

        // Reject bracketed sound descriptions like `[Music]`, `(music)`, `[Applause]`, `[Instrumental]`.
        if (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))
            || (trimmed.hasPrefix("(") && trimmed.hasSuffix(")"))
        {
            let inner = trimmed.dropFirst().dropLast().trimmingCharacters(in: .whitespaces).lowercased()
            let noiseWords = [
                "music", "instrumental", "applause", "silence", "cheering",
                "laughter", "singing", "vocals", "intro", "outro", "solo",
                "музыка", "инструментал", "аплодисменты", "тишина"
            ]
            if noiseWords.contains(where: { inner.contains($0) }) {
                return true
            }
        }

        return false
    }

    // MARK: - Pipeline Management

    private func ensurePipeline(
        variant: WhisperModelVariant,
        onProgress: @escaping @Sendable (WhisperTranscriptionProgress) -> Void
    ) async throws -> WhisperKit {
        if let loadedPipeline, loadedVariant == variant {
            return loadedPipeline
        }

        try FileManager.default.createDirectory(at: modelsBaseURL, withIntermediateDirectories: true)

        let modelFolderURL: URL
        if let existing = locateLocalModelFolder(for: variant) {
            modelFolderURL = existing
        } else {
            onProgress(.downloadingModel(progress: 0.0, variant: variant))
            modelFolderURL = try await WhisperKit.download(
                variant: variant.rawValue,
                downloadBase: modelsBaseURL,
                progressCallback: { progress in
                    let fraction = min(1.0, max(0.0, progress.fractionCompleted))
                    onProgress(.downloadingModel(progress: fraction, variant: variant))
                }
            )
        }

        try Task.checkCancellation()
        onProgress(.preparingModel(variant: variant))

        let config = WhisperKitConfig(
            model: variant.rawValue,
            downloadBase: modelsBaseURL,
            modelFolder: modelFolderURL.path,
            verbose: false,
            logLevel: .error,
            prewarm: true,
            load: true,
            download: false
        )
        let pipeline = try await WhisperKit(config)
        loadedPipeline = pipeline
        loadedVariant = variant
        return pipeline
    }

    private func locateLocalModelFolder(for variant: WhisperModelVariant) -> URL? {
        let candidate = modelsBaseURL
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent("argmaxinc", isDirectory: true)
            .appendingPathComponent("whisperkit-coreml", isDirectory: true)
            .appendingPathComponent(variant.rawValue, isDirectory: true)

        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
            // Confirm CoreML encoder exists inside so partial downloads are not treated as complete.
            let encoderPath = candidate.appendingPathComponent("AudioEncoder.mlmodelc").path
            if FileManager.default.fileExists(atPath: encoderPath) {
                return candidate
            }
        }
        return nil
    }
}
