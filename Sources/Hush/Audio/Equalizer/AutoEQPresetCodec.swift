import Foundation

/// Parser and serializer for standard **AutoEQ / Equalizer APO (`.txt`)** parametric EQ files.
/// Supports `Preamp:` lines and `Filter N: ON/OFF <TYPE> Fc <Hz> [Gain <dB>] [Q <q>]`.
public enum AutoEQPresetCodec {
    public struct ParsedPreset: Equatable, Sendable {
        public let preampDB: Double
        public let bands: [EQBand]

        public init(preampDB: Double, bands: [EQBand]) {
            self.preampDB = preampDB
            self.bands = bands
        }
    }

    public enum CodecError: Error, LocalizedError, Equatable, Sendable {
        case emptyOrNoValidFilters

        public var errorDescription: String? {
            switch self {
            case .emptyOrNoValidFilters:
                return "No valid AutoEQ / Equalizer APO filters found in file."
            }
        }
    }

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// Parses an Equalizer APO / AutoEQ `.txt` string into `preampDB` and `[EQBand]`.
    public static func parse(_ text: String) throws -> ParsedPreset {
        var preampDB: Double = 0.0
        var hasPreamp = false
        var bands: [EQBand] = []

        for rawLine in text.components(separatedBy: .newlines) {
            // Strip comments (`#` or `//`).
            let stripped: String
            if let hashIdx = rawLine.firstIndex(of: "#") {
                stripped = String(rawLine[..<hashIdx])
            } else {
                stripped = rawLine
            }

            let line = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let lower = line.lowercased()
            if lower.hasPrefix("preamp:") {
                let valuePart = line.dropFirst("preamp:".count)
                    .trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: "dB", with: "", options: .caseInsensitive)
                    .replacingOccurrences(of: ",", with: ".")
                    .trimmingCharacters(in: .whitespaces)
                if let parsed = Double(valuePart) {
                    preampDB = EqualizerLimits.clampPreamp(parsed)
                    hasPreamp = true
                }
                continue
            }

            if lower.hasPrefix("filter"), let colonIdx = line.firstIndex(of: ":") {
                let rhs = String(line[line.index(after: colonIdx)...])
                    .trimmingCharacters(in: .whitespaces)
                if let band = parseFilterDirective(rhs) {
                    bands.append(band)
                }
            }
        }

        guard !bands.isEmpty || hasPreamp else {
            throw CodecError.emptyOrNoValidFilters
        }

        return ParsedPreset(preampDB: preampDB, bands: bands)
    }

    /// Exports `preampDB` and `bands` in canonical AutoEQ / Equalizer APO `.txt` format.
    public static func export(name: String? = nil, preampDB: Double, bands: [EQBand]) -> String {
        var lines: [String] = []
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("# Hush PEQ Preset: \(name)")
        }
        lines.append(String(format: "Preamp: %.2f dB", locale: posixLocale, EqualizerLimits.clampPreamp(preampDB)))

        for (index, band) in bands.enumerated() {
            let stateToken = band.isEnabled ? "ON" : "OFF"
            let code = band.type.apoCode
            let freqText = formatDecimal(band.frequency, maxFractionDigits: 2)
            let qText = formatDecimal(band.q, maxFractionDigits: 3)

            if band.type.usesGain {
                let gainText = String(format: "%.2f", locale: posixLocale, band.gainDB)
                lines.append("Filter \(index + 1): \(stateToken) \(code) Fc \(freqText) Hz Gain \(gainText) dB Q \(qText)")
            } else {
                lines.append("Filter \(index + 1): \(stateToken) \(code) Fc \(freqText) Hz Q \(qText)")
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Helpers

    private static func parseFilterDirective(_ directive: String) -> EQBand? {
        let tokens = directive
            .split(whereSeparator: \.isWhitespace)
            .map { String($0) }
        guard tokens.count >= 4 else { return nil }

        var idx = 0
        var isEnabled = true
        let firstUpper = tokens[0].uppercased()
        if firstUpper == "ON" {
            isEnabled = true
            idx = 1
        } else if firstUpper == "OFF" {
            isEnabled = false
            idx = 1
        }

        guard idx < tokens.count else { return nil }
        let typeToken = tokens[idx].uppercased()
        guard let filterType = mapAPOFilterType(typeToken) else { return nil }
        idx += 1

        var frequency: Double?
        var gainDB: Double = 0.0
        var q: Double = 1.0

        while idx < tokens.count {
            let key = tokens[idx].uppercased()
            switch key {
            case "FC":
                if idx + 1 < tokens.count, let val = parseNumber(tokens[idx + 1]) {
                    frequency = val
                    idx += 2
                    if idx < tokens.count && tokens[idx].lowercased() == "hz" {
                        idx += 1
                    }
                    continue
                }
            case "GAIN":
                if idx + 1 < tokens.count, let val = parseNumber(tokens[idx + 1]) {
                    gainDB = val
                    idx += 2
                    if idx < tokens.count && tokens[idx].lowercased() == "db" {
                        idx += 1
                    }
                    continue
                }
            case "Q":
                if idx + 1 < tokens.count, let val = parseNumber(tokens[idx + 1]) {
                    q = val
                    idx += 2
                    continue
                }
            case "BW":
                // Optional octave bandwidth conversion: Q = sqrt(2^BW) / (2^BW - 1)
                if idx + 2 < tokens.count, tokens[idx + 1].uppercased() == "OCT", let bw = parseNumber(tokens[idx + 2]), bw > 0 {
                    let twoPow = pow(2.0, bw)
                    q = sqrt(twoPow) / max(twoPow - 1.0, 1e-6)
                    idx += 3
                    continue
                }
            default:
                break
            }
            idx += 1
        }

        guard let freq = frequency, freq > 0 else { return nil }

        return EQBand(
            isEnabled: isEnabled,
            isSolo: false,
            type: filterType,
            frequency: freq,
            gainDB: filterType.usesGain ? gainDB : 0.0,
            q: q
        )
    }

    private static func mapAPOFilterType(_ token: String) -> EQFilterType? {
        switch token {
        case "PK", "PEQ", "PEAKING":
            return .peak
        case "LS", "LSC", "LSQ", "LOWSHELF":
            return .lowShelf
        case "HS", "HSC", "HSQ", "HIGHSHELF":
            return .highShelf
        case "LP", "LPQ", "LOWPASS":
            return .lowPass
        case "HP", "HPQ", "HIGHPASS":
            return .highPass
        case "NO", "NOTCH":
            return .notch
        case "BP", "BPQ", "BANDPASS":
            return .bandPass
        case "AP", "APQ", "ALLPASS":
            return .allPass
        default:
            return nil
        }
    }

    private static func parseNumber(_ raw: String) -> Double? {
        let cleaned = raw
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "Hz", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "dB", with: "", options: .caseInsensitive)
        return Double(cleaned)
    }

    private static func formatDecimal(_ value: Double, maxFractionDigits: Int) -> String {
        if abs(value.rounded() - value) < 0.005 {
            return "\(Int(value.rounded()))"
        }
        return String(format: "%.\(maxFractionDigits)f", locale: posixLocale, value)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }
}
