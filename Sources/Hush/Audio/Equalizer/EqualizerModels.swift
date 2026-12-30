import Foundation

// MARK: - Limits & Mode

/// Professional, unrestricted practical bounds for Hush's parametric equalizer.
public enum EqualizerLimits {
    public static let minFrequencyHz: Double = 10.0
    public static let maxFrequencyHz: Double = 24_000.0
    public static let minGainDB: Double = -24.0
    public static let maxGainDB: Double = 24.0
    public static let minQ: Double = 0.10
    public static let maxQ: Double = 30.0
    public static let minPreampDB: Double = -24.0
    public static let maxPreampDB: Double = 12.0

    /// Standard 10-band octave center frequencies for Simple graphic mode.
    public static let simpleBandFrequencies: [Double] = [
        31.25, 62.5, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000
    ]

    public static let simpleBandLabels: [String] = [
        "31", "62", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"
    ]

    /// Constant-Q width for octave graphic bands (`sqrt(2)` octave spacing -> Q ≈ 1.414).
    public static let simpleBandDefaultQ: Double = 1.414

    public static func clampFrequency(_ hz: Double) -> Double {
        guard hz.isFinite else { return 1_000 }
        return min(max(hz, minFrequencyHz), maxFrequencyHz)
    }

    public static func clampGain(_ db: Double) -> Double {
        guard db.isFinite else { return 0 }
        return min(max(db, minGainDB), maxGainDB)
    }

    public static func clampQ(_ q: Double) -> Double {
        guard q.isFinite else { return 1.0 }
        return min(max(q, minQ), maxQ)
    }

    public static func clampPreamp(_ db: Double) -> Double {
        guard db.isFinite else { return 0 }
        return min(max(db, minPreampDB), maxPreampDB)
    }
}

/// Active equalizer editing surface inside Settings (`⌘,`).
public enum EqualizerMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case simple
    case full

    public var id: String { rawValue }
}

/// Complete set of 2nd-order IIR biquad filter types (RBJ Audio EQ Cookbook).
public enum EQFilterType: String, CaseIterable, Identifiable, Codable, Sendable {
    case peak
    case lowShelf
    case highShelf
    case lowPass
    case highPass
    case notch
    case bandPass
    case allPass

    public var id: String { rawValue }

    /// Compact technical code matching studio PEQ & Equalizer APO notation.
    public var shortCode: String {
        switch self {
        case .peak: return "PK"
        case .lowShelf: return "LS"
        case .highShelf: return "HS"
        case .lowPass: return "LP"
        case .highPass: return "HP"
        case .notch: return "NO"
        case .bandPass: return "BP"
        case .allPass: return "AP"
        }
    }

    public var displayName: String {
        switch self {
        case .peak: return "Peak"
        case .lowShelf: return "Low Shelf"
        case .highShelf: return "High Shelf"
        case .lowPass: return "Low Pass"
        case .highPass: return "High Pass"
        case .notch: return "Notch"
        case .bandPass: return "Band Pass"
        case .allPass: return "All-Pass"
        }
    }

    /// Equalizer APO canonical filter code for `.txt` export.
    public var apoCode: String {
        switch self {
        case .peak: return "PK"
        case .lowShelf: return "LSC"
        case .highShelf: return "HSC"
        case .lowPass: return "LPQ"
        case .highPass: return "HPQ"
        case .notch: return "NO"
        case .bandPass: return "BP"
        case .allPass: return "AP"
        }
    }

    /// Whether `gainDB` meaningfully alters this filter's magnitude response.
    public var usesGain: Bool {
        switch self {
        case .peak, .lowShelf, .highShelf:
            return true
        case .lowPass, .highPass, .notch, .bandPass, .allPass:
            return false
        }
    }
}

// MARK: - Band & Preset Models

/// Single parametric equalizer filter band.
public struct EQBand: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var isEnabled: Bool
    public var isSolo: Bool
    public var type: EQFilterType
    public var frequency: Double
    public var gainDB: Double
    public var q: Double

    public init(
        id: UUID = UUID(),
        isEnabled: Bool = true,
        isSolo: Bool = false,
        type: EQFilterType = .peak,
        frequency: Double = 1_000,
        gainDB: Double = 0,
        q: Double = 1.0
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.isSolo = isSolo
        self.type = type
        self.frequency = EqualizerLimits.clampFrequency(frequency)
        self.gainDB = EqualizerLimits.clampGain(gainDB)
        self.q = EqualizerLimits.clampQ(q)
    }

    /// True if this band has a non-identity transfer function (non-zero gain for gain filters, or active non-gain filter).
    public var hasAudibleEffect: Bool {
        guard isEnabled else { return false }
        if type.usesGain {
            return abs(gainDB) >= 0.01
        }
        return true
    }

    /// Builds a flat 10-band graphic set with fixed octave frequencies.
    public static func makeDefaultSimpleBands() -> [EQBand] {
        EqualizerLimits.simpleBandFrequencies.map { freq in
            EQBand(
                isEnabled: true,
                isSolo: false,
                type: .peak,
                frequency: freq,
                gainDB: 0.0,
                q: EqualizerLimits.simpleBandDefaultQ
            )
        }
    }

    /// Builds a balanced 5-band starter parametric template for Full mode.
    public static func makeDefaultFullBands() -> [EQBand] {
        [
            EQBand(type: .lowShelf, frequency: 80, gainDB: 0.0, q: 0.71),
            EQBand(type: .peak, frequency: 250, gainDB: 0.0, q: 1.0),
            EQBand(type: .peak, frequency: 1_000, gainDB: 0.0, q: 1.0),
            EQBand(type: .peak, frequency: 4_000, gainDB: 0.0, q: 1.2),
            EQBand(type: .highShelf, frequency: 10_000, gainDB: 0.0, q: 0.71)
        ]
    }
}

/// Named equalizer preset supporting both Simple (10-band) and Full (unlimited PEQ) curves.
public struct EQPreset: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var name: String
    public var mode: EqualizerMode
    public var preampDB: Double
    public var bands: [EQBand]
    public var isBuiltIn: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        mode: EqualizerMode = .full,
        preampDB: Double = 0.0,
        bands: [EQBand],
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.mode = mode
        self.preampDB = EqualizerLimits.clampPreamp(preampDB)
        self.bands = bands
        self.isBuiltIn = isBuiltIn
    }

    public static let builtInPresets: [EQPreset] = [
        EQPreset(
            id: "builtin.flat",
            name: "Flat",
            mode: .full,
            preampDB: 0.0,
            bands: EQBand.makeDefaultFullBands(),
            isBuiltIn: true
        ),
        EQPreset(
            id: "builtin.dawn_pro2_reference",
            name: "Dawn Pro 2 — Studio Reference",
            mode: .full,
            preampDB: -1.8,
            bands: [
                EQBand(type: .lowShelf, frequency: 85, gainDB: 1.8, q: 0.71),
                EQBand(type: .peak, frequency: 210, gainDB: -1.0, q: 1.2),
                EQBand(type: .peak, frequency: 1_800, gainDB: 0.8, q: 1.4),
                EQBand(type: .peak, frequency: 5_800, gainDB: -1.4, q: 2.2),
                EQBand(type: .highShelf, frequency: 11_000, gainDB: 1.0, q: 0.71)
            ],
            isBuiltIn: true
        ),
        EQPreset(
            id: "builtin.harman_warmth",
            name: "Harman Sub-Bass Warmth",
            mode: .full,
            preampDB: -4.2,
            bands: [
                EQBand(type: .lowShelf, frequency: 105, gainDB: 4.0, q: 0.70),
                EQBand(type: .peak, frequency: 240, gainDB: -1.4, q: 1.1),
                EQBand(type: .peak, frequency: 3_000, gainDB: 1.5, q: 1.5),
                EQBand(type: .peak, frequency: 6_500, gainDB: -1.8, q: 2.5),
                EQBand(type: .highShelf, frequency: 12_000, gainDB: 0.8, q: 0.71)
            ],
            isBuiltIn: true
        ),
        EQPreset(
            id: "builtin.vocal_presence",
            name: "Vocal Presence",
            mode: .full,
            preampDB: -2.4,
            bands: [
                EQBand(type: .lowShelf, frequency: 90, gainDB: -1.2, q: 0.71),
                EQBand(type: .peak, frequency: 320, gainDB: -1.5, q: 1.2),
                EQBand(type: .peak, frequency: 2_600, gainDB: 2.4, q: 1.4),
                EQBand(type: .highShelf, frequency: 9_500, gainDB: 1.2, q: 0.71)
            ],
            isBuiltIn: true
        ),
        EQPreset(
            id: "builtin.late_night",
            name: "Late Night (Low Volume)",
            mode: .full,
            preampDB: -3.5,
            bands: [
                EQBand(type: .lowShelf, frequency: 95, gainDB: 3.5, q: 0.68),
                EQBand(type: .peak, frequency: 1_200, gainDB: -1.0, q: 0.9),
                EQBand(type: .highShelf, frequency: 8_500, gainDB: 2.2, q: 0.71)
            ],
            isBuiltIn: true
        ),
        EQPreset(
            id: "builtin.simple_vinyl_warm",
            name: "Simple — Analog Warmth",
            mode: .simple,
            preampDB: -2.5,
            bands: zip(EqualizerLimits.simpleBandFrequencies, [2.5, 2.0, 1.0, 0.0, -0.5, 0.0, 0.5, 0.5, -0.5, -1.0]).map { freq, gain in
                EQBand(type: .peak, frequency: freq, gainDB: gain, q: EqualizerLimits.simpleBandDefaultQ)
            },
            isBuiltIn: true
        )
    ]
}

/// Complete, self-contained equalizer state for a specific output device profile (or default profile).
public struct EQProfileState: Equatable, Codable, Sendable {
    public var isEnabled: Bool
    public var mode: EqualizerMode
    public var autoPreampEnabled: Bool
    public var manualPreampDB: Double
    public var simpleBands: [EQBand]
    public var fullBands: [EQBand]
    public var selectedPresetID: String?
    public var hardwareActivePresetName: String?

    public init(
        isEnabled: Bool = false,
        mode: EqualizerMode = .simple,
        autoPreampEnabled: Bool = true,
        manualPreampDB: Double = 0.0,
        simpleBands: [EQBand] = EQBand.makeDefaultSimpleBands(),
        fullBands: [EQBand] = EQBand.makeDefaultFullBands(),
        selectedPresetID: String? = "builtin.flat",
        hardwareActivePresetName: String? = nil
    ) {
        self.isEnabled = isEnabled
        self.mode = mode
        self.autoPreampEnabled = autoPreampEnabled
        self.manualPreampDB = EqualizerLimits.clampPreamp(manualPreampDB)
        self.simpleBands = simpleBands.count == EqualizerLimits.simpleBandFrequencies.count
            ? simpleBands
            : EQBand.makeDefaultSimpleBands()
        self.fullBands = fullBands
        self.selectedPresetID = selectedPresetID
        self.hardwareActivePresetName = hardwareActivePresetName
    }

    /// Active band list for the currently selected mode (`simple` vs `full`).
    public var activeBands: [EQBand] {
        switch mode {
        case .simple: return simpleBands
        case .full: return fullBands
        }
    }

    /// Bands that actually participate in audio processing (honoring `isSolo` in Full mode).
    public var effectiveProcessingBands: [EQBand] {
        let bands = activeBands
        if mode == .full, bands.contains(where: { $0.isSolo }) {
            return bands.filter { $0.isSolo && $0.isEnabled }
        }
        return bands.filter(\.isEnabled)
    }

    /// Effective preamp in dB (auto-computed headroom protection when `autoPreampEnabled` is true).
    public func effectivePreampDB(sampleRate: Double = 96_000) -> Double {
        if autoPreampEnabled {
            return BiquadMath.recommendedAutoPreampDB(bands: effectiveProcessingBands, sampleRate: sampleRate)
        }
        return EqualizerLimits.clampPreamp(manualPreampDB)
    }

    /// Produces the immutable DSP snapshot consumed by `AudioEngine` and `HushParametricEQAudioUnit`.
    public func makeDSPSnapshot(sampleRate: Double = 96_000) -> EqualizerDSPSnapshot {
        let bands = effectiveProcessingBands
        let preamp = effectivePreampDB(sampleRate: sampleRate)
        return EqualizerDSPSnapshot(
            isEnabled: isEnabled,
            mode: mode,
            preampDB: preamp,
            bands: bands,
            hardwareActivePresetName: hardwareActivePresetName
        )
    }
}

/// Immutable, `Sendable` DSP configuration snapshot passed from `EqualizerStore` -> `AudioEngine`.
public struct EqualizerDSPSnapshot: Equatable, Sendable {
    public let isEnabled: Bool
    public let mode: EqualizerMode
    public let preampDB: Double
    public let bands: [EQBand]
    public let hardwareActivePresetName: String?

    public static let bypassed = EqualizerDSPSnapshot(
        isEnabled: false,
        mode: .simple,
        preampDB: 0.0,
        bands: [],
        hardwareActivePresetName: nil
    )

    public init(
        isEnabled: Bool,
        mode: EqualizerMode,
        preampDB: Double,
        bands: [EQBand],
        hardwareActivePresetName: String? = nil
    ) {
        self.isEnabled = isEnabled
        self.mode = mode
        self.preampDB = EqualizerLimits.clampPreamp(preampDB)
        self.bands = bands
        self.hardwareActivePresetName = hardwareActivePresetName
    }

    /// Whether software DSP actually alters the signal path (requires `isEnabled` AND either non-zero preamp or at least one active band).
    public var isProcessingActive: Bool {
        guard isEnabled else { return false }
        if abs(preampDB) >= 0.01 { return true }
        return bands.contains(where: \.hasAudibleEffect)
    }

    /// Concise human-readable description for `AudioPathDiagnostics.activeDSPDescriptions`.
    public var dspDescription: String? {
        guard isProcessingActive else { return nil }
        let activeCount = bands.filter(\.hasAudibleEffect).count
        switch mode {
        case .simple:
            return activeCount > 0 ? "EQ Simple (\(activeCount)b)" : "EQ Preamp"
        case .full:
            return activeCount > 0 ? "PEQ (\(activeCount)b)" : "PEQ Preamp"
        }
    }
}
