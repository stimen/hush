import Foundation

/// Pure-Swift parser and serializer for synchronized `.lrc` and plain unsynced lyrics.
/// Supports `[mm:ss.xx]`, `[mm:ss.xxx]`, `[mm:ss:xx]`, `[mm:ss]`, multi-timestamp lines,
/// `[offset:+/-ms]` shifts, and stripping inline word-timing tags `<mm:ss.xx>`.
public enum LRCParser {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// Parses raw lyrics text (either `.lrc` or plain text) into a `LyricsDocument`.
    public static func parse(
        _ rawText: String,
        source: LyricsSource,
        language: String? = nil
    ) -> LyricsDocument? {
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.isEmpty else { return nil }

        let rawLines = normalized.components(separatedBy: "\n")
        var offsetSeconds: TimeInterval = 0
        var syncedEntries: [(time: TimeInterval, text: String, order: Int)] = []
        var orderCounter = 0

        for rawLine in rawLines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            // Check for `[offset:±ms]` tag (positive shifts lyrics earlier in standard LRC).
            if let offsetMs = parseOffsetTag(trimmed) {
                offsetSeconds = TimeInterval(offsetMs) / 1000.0
                continue
            }

            // Skip standard LRC metadata header lines (`[ar:...]`, `[ti:...]`, `[al:...]`, etc.).
            if isMetadataOnlyTag(trimmed) {
                continue
            }

            let extracted = extractLeadingTimestamps(from: trimmed)
            if !extracted.timestamps.isEmpty {
                let cleanedText = cleanInlineTags(extracted.remainder)
                guard !cleanedText.isEmpty else { continue }
                for timestamp in extracted.timestamps {
                    syncedEntries.append((time: timestamp, text: cleanedText, order: orderCounter))
                    orderCounter += 1
                }
            }
        }

        if !syncedEntries.isEmpty {
            let shifted = syncedEntries
                .map { entry in
                    (
                        time: max(0, entry.time - offsetSeconds),
                        text: entry.text,
                        order: entry.order
                    )
                }
                .sorted { lhs, rhs in
                    if abs(lhs.time - rhs.time) > 0.0005 {
                        return lhs.time < rhs.time
                    }
                    return lhs.order < rhs.order
                }

            let lines = shifted.enumerated().map { index, entry in
                LyricsLine(id: index, startTime: entry.time, text: entry.text)
            }
            return LyricsDocument(
                lines: lines,
                isSynced: true,
                source: source,
                rawText: normalized,
                language: language
            )
        }

        // Plain unsynced lyrics: preserve intentional stanza spacing gently, drop pure metadata headers.
        var plainLines: [LyricsLine] = []
        var previousWasEmpty = false
        for rawLine in rawLines {
            let trimmed = cleanInlineTags(rawLine.trimmingCharacters(in: .whitespaces))
            if trimmed.isEmpty {
                if !plainLines.isEmpty && !previousWasEmpty {
                    plainLines.append(LyricsLine(id: plainLines.count, startTime: nil, text: ""))
                    previousWasEmpty = true
                }
                continue
            }
            if isMetadataOnlyTag(trimmed) { continue }
            plainLines.append(LyricsLine(id: plainLines.count, startTime: nil, text: trimmed))
            previousWasEmpty = false
        }

        while plainLines.last?.text.isEmpty == true {
            plainLines.removeLast()
        }

        guard !plainLines.isEmpty else { return nil }

        return LyricsDocument(
            lines: plainLines,
            isSynced: false,
            source: source,
            rawText: normalized,
            language: language
        )
    }

    /// Formats synchronized `LyricsLine` entries into canonical `.lrc` format (`[mm:ss.xx] Line`).
    public static func formatLRC(lines: [LyricsLine]) -> String {
        lines.compactMap { line -> String? in
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            guard let start = line.startTime else { return text }
            let clamped = max(0, start)
            let minutes = Int(clamped) / 60
            let seconds = clamped - Double(minutes * 60)
            let stamp = String(format: "[%02d:%05.2f]", locale: posixLocale, minutes, seconds)
            return "\(stamp) \(text)"
        }
        .joined(separator: "\n")
    }

    // MARK: - Timestamp Parsing Helpers

    private static func extractLeadingTimestamps(from line: String) -> (timestamps: [TimeInterval], remainder: String) {
        var timestamps: [TimeInterval] = []
        var cursor = line.startIndex

        while cursor < line.endIndex {
            // Skip whitespace between adjacent timestamps.
            while cursor < line.endIndex, line[cursor].isWhitespace {
                cursor = line.index(after: cursor)
            }
            guard cursor < line.endIndex, line[cursor] == "[" else {
                break
            }
            guard let closeIndex = line[cursor...].firstIndex(of: "]") else {
                break
            }

            let inner = String(line[line.index(after: cursor)..<closeIndex])
            guard let parsedTime = parseTimestampContent(inner) else {
                break
            }
            timestamps.append(parsedTime)
            cursor = line.index(after: closeIndex)
        }

        let remainder = String(line[cursor...]).trimmingCharacters(in: .whitespaces)
        return (timestamps, remainder)
    }

    /// Parses `"mm:ss.xx"`, `"mm:ss.xxx"`, `"mm:ss:xx"`, or `"mm:ss"`.
    private static func parseTimestampContent(_ content: String) -> TimeInterval? {
        let trimmed = content.trimmingCharacters(in: .whitespaces)
        guard let firstColon = trimmed.firstIndex(of: ":") else { return nil }

        let minutePart = trimmed[..<firstColon]
        guard !minutePart.isEmpty,
              minutePart.allSatisfy(\.isNumber),
              let minutes = Int(minutePart)
        else {
            return nil
        }

        let afterMinutes = trimmed[trimmed.index(after: firstColon)...]
        guard !afterMinutes.isEmpty else { return nil }

        // Handle either `ss.xx` / `ss.xxx` / `ss` or `ss:xx` (centiseconds after second colon).
        let secondsPart: Substring
        let fractionPart: Substring?

        if let dot = afterMinutes.firstIndex(of: ".") {
            secondsPart = afterMinutes[..<dot]
            fractionPart = afterMinutes[afterMinutes.index(after: dot)...]
        } else if let secondColon = afterMinutes.firstIndex(of: ":") {
            secondsPart = afterMinutes[..<secondColon]
            fractionPart = afterMinutes[afterMinutes.index(after: secondColon)...]
        } else {
            secondsPart = afterMinutes
            fractionPart = nil
        }

        guard !secondsPart.isEmpty,
              secondsPart.allSatisfy(\.isNumber),
              let seconds = Int(secondsPart),
              seconds < 60
        else {
            return nil
        }

        var fractionalSeconds: TimeInterval = 0
        if let fractionPart, !fractionPart.isEmpty {
            guard fractionPart.allSatisfy(\.isNumber),
                  let fracInt = Int(fractionPart)
            else {
                return nil
            }
            let divisor = pow(10.0, Double(fractionPart.count))
            fractionalSeconds = Double(fracInt) / divisor
        }

        return Double(minutes * 60 + seconds) + fractionalSeconds
    }

    private static func parseOffsetTag(_ line: String) -> Int? {
        guard line.hasPrefix("["), line.hasSuffix("]") else { return nil }
        let inner = line.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
        let lower = inner.lowercased()
        guard lower.hasPrefix("offset:") else { return nil }
        let valueStr = inner.dropFirst("offset:".count).trimmingCharacters(in: .whitespaces)
        return Int(valueStr)
    }

    private static func isMetadataOnlyTag(_ line: String) -> Bool {
        guard line.hasPrefix("["), line.hasSuffix("]") else { return false }
        let inner = line.dropFirst().dropLast()
        guard let colon = inner.firstIndex(of: ":") else { return false }
        let key = inner[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        let knownKeys: Set<String> = ["ar", "ti", "al", "au", "by", "re", "ve", "length", "lang", "offset", "id"]
        return knownKeys.contains(key)
    }

    /// Strips extended LRC word-timing markers like `<01:23.45>` while preserving lyrics text.
    private static func cleanInlineTags(_ text: String) -> String {
        guard text.contains("<") else { return text }
        var output = ""
        output.reserveCapacity(text.count)
        var cursor = text.startIndex

        while cursor < text.endIndex {
            if text[cursor] == "<",
               let close = text[cursor...].firstIndex(of: ">")
            {
                let inner = String(text[text.index(after: cursor)..<close])
                if parseTimestampContent(inner) != nil {
                    cursor = text.index(after: close)
                    continue
                }
            }
            output.append(text[cursor])
            cursor = text.index(after: cursor)
        }

        return output
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }
}
