import CoreFoundation
import Foundation
import IOKit
import IOKit.hid

// MARK: - Extensible Hardware PEQ Protocol & Capabilities

/// Physical PEQ constraints of an external USB DAC/amp with onboard DSP (e.g. Moondrop Dawn Pro 2, Qudelix, FiiO).
public struct HardwarePEQCapabilities: Equatable, Sendable {
    public let deviceModelName: String
    public let maxBands: Int
    public let supportedFilterTypes: Set<EQFilterType>
    public let frequencyRangeHz: ClosedRange<Double>
    public let gainRangeDB: ClosedRange<Double>
    public let qRange: ClosedRange<Double>
    public let preampRangeDB: ClosedRange<Double>
    public let slotCount: Int

    public init(
        deviceModelName: String,
        maxBands: Int,
        supportedFilterTypes: Set<EQFilterType>,
        frequencyRangeHz: ClosedRange<Double>,
        gainRangeDB: ClosedRange<Double>,
        qRange: ClosedRange<Double>,
        preampRangeDB: ClosedRange<Double>,
        slotCount: Int
    ) {
        self.deviceModelName = deviceModelName
        self.maxBands = maxBands
        self.supportedFilterTypes = supportedFilterTypes
        self.frequencyRangeHz = frequencyRangeHz
        self.gainRangeDB = gainRangeDB
        self.qRange = qRange
        self.preampRangeDB = preampRangeDB
        self.slotCount = slotCount
    }

    /// Moondrop Dawn Pro 2 onboard USB-HID PEQ profile (10 bands, Peak/LowShelf/HighShelf, ±12 dB, Q 0.25–16).
    public static let moondropDawnPro2 = HardwarePEQCapabilities(
        deviceModelName: "Moondrop Dawn Pro 2",
        maxBands: 10,
        supportedFilterTypes: [.peak, .lowShelf, .highShelf],
        frequencyRangeHz: 20.0...20_000.0,
        gainRangeDB: -12.0...12.0,
        qRange: 0.25...16.0,
        preampRangeDB: -12.0...6.0,
        slotCount: 5
    )

    /// Validates `bands` and `preampDB` against the DAC chip's physical constraints.
    public func validate(bands: [EQBand], preampDB: Double) -> [HardwarePEQValidationIssue] {
        var issues: [HardwarePEQValidationIssue] = []

        let activeBands = bands.filter(\.isEnabled)
        if activeBands.count > maxBands {
            issues.append(.tooManyBands(count: activeBands.count, limit: maxBands))
        }

        if !preampRangeDB.contains(preampDB) {
            issues.append(.preampOutOfRange(value: preampDB, range: preampRangeDB))
        }

        for (idx, band) in activeBands.enumerated() {
            if !supportedFilterTypes.contains(band.type) {
                issues.append(.unsupportedFilterType(bandID: band.id, bandIndex: idx + 1, type: band.type))
            }
            if !frequencyRangeHz.contains(band.frequency) {
                issues.append(.frequencyOutOfRange(bandID: band.id, bandIndex: idx + 1, value: band.frequency, range: frequencyRangeHz))
            }
            if band.type.usesGain && !gainRangeDB.contains(band.gainDB) {
                issues.append(.gainOutOfRange(bandID: band.id, bandIndex: idx + 1, value: band.gainDB, range: gainRangeDB))
            }
            if !qRange.contains(band.q) {
                issues.append(.qOutOfRange(bandID: band.id, bandIndex: idx + 1, value: band.q, range: qRange))
            }
        }

        return issues
    }

    /// Produces a hardware-compliant copy of `(preampDB, bands)` clamped/filtered to the chip's limits.
    public func fitted(preampDB: Double, bands: [EQBand]) -> (preampDB: Double, bands: [EQBand]) {
        let clampedPreamp = min(max(preampDB, preampRangeDB.lowerBound), preampRangeDB.upperBound)
        let compatible = bands
            .filter { $0.isEnabled && supportedFilterTypes.contains($0.type) }
            .prefix(maxBands)
            .map { band in
                EQBand(
                    id: band.id,
                    isEnabled: true,
                    isSolo: false,
                    type: band.type,
                    frequency: min(max(band.frequency, frequencyRangeHz.lowerBound), frequencyRangeHz.upperBound),
                    gainDB: band.type.usesGain ? min(max(band.gainDB, gainRangeDB.lowerBound), gainRangeDB.upperBound) : 0.0,
                    q: min(max(band.q, qRange.lowerBound), qRange.upperBound)
                )
            }
        return (clampedPreamp, Array(compatible))
    }
}

/// Specific compatibility violation against a hardware DAC's PEQ chip limits.
public enum HardwarePEQValidationIssue: Identifiable, Equatable, Sendable {
    case tooManyBands(count: Int, limit: Int)
    case preampOutOfRange(value: Double, range: ClosedRange<Double>)
    case unsupportedFilterType(bandID: UUID, bandIndex: Int, type: EQFilterType)
    case frequencyOutOfRange(bandID: UUID, bandIndex: Int, value: Double, range: ClosedRange<Double>)
    case gainOutOfRange(bandID: UUID, bandIndex: Int, value: Double, range: ClosedRange<Double>)
    case qOutOfRange(bandID: UUID, bandIndex: Int, value: Double, range: ClosedRange<Double>)

    public var id: String { summary }

    public var affectedBandID: UUID? {
        switch self {
        case .tooManyBands, .preampOutOfRange:
            return nil
        case .unsupportedFilterType(let id, _, _),
             .frequencyOutOfRange(let id, _, _, _),
             .gainOutOfRange(let id, _, _, _),
             .qOutOfRange(let id, _, _, _):
            return id
        }
    }

    public var summary: String {
        switch self {
        case .tooManyBands(let count, let limit):
            return "Active bands (\(count)) exceed hardware limit (\(limit))"
        case .preampOutOfRange(let value, let range):
            return String(format: "Preamp %.1f dB outside %.0f…+%.0f dB", value, range.lowerBound, range.upperBound)
        case .unsupportedFilterType(_, let idx, let type):
            return "Band \(idx) (\(type.shortCode)) unsupported by DAC chip"
        case .frequencyOutOfRange(_, let idx, let val, let range):
            return String(format: "Band %d freq %.0f Hz outside %.0f–%.0f Hz", idx, val, range.lowerBound, range.upperBound)
        case .gainOutOfRange(_, let idx, let val, let range):
            return String(format: "Band %d gain %.1f dB outside %.0f…+%.0f dB", idx, val, range.lowerBound, range.upperBound)
        case .qOutOfRange(_, let idx, let val, let range):
            return String(format: "Band %d Q %.2f outside %.2f–%.1f", idx, val, range.lowerBound, range.upperBound)
        }
    }
}

/// Single hardware PEQ slot stored inside an external DAC/amp.
public struct HardwarePEQSlot: Identifiable, Equatable, Codable, Sendable {
    public var id: Int { slotIndex }
    public let slotIndex: Int
    public var name: String
    public var preampDB: Double
    public var bands: [EQBand]
    public var isActive: Bool

    public init(
        slotIndex: Int,
        name: String,
        preampDB: Double,
        bands: [EQBand],
        isActive: Bool = true
    ) {
        self.slotIndex = slotIndex
        self.name = name
        self.preampDB = preampDB
        self.bands = bands
        self.isActive = isActive
    }
}

/// Errors surfaced during USB HID discovery, read, or write operations.
public enum HardwarePEQError: Error, LocalizedError, Equatable, Sendable {
    case deviceNotConnected(String)
    case hidAccessDenied(String)
    case protocolNotConfirmed(String)
    case incompatibleCurve([String])
    case ioFailed(String)

    public var errorDescription: String? {
        switch self {
        case .deviceNotConnected(let model):
            return "\(model) is not connected over USB HID."
        case .hidAccessDenied(let detail):
            return "USB HID access denied (\(detail)). Check macOS Input Monitoring / USB permissions."
        case .protocolNotConfirmed(let detail):
            return detail
        case .incompatibleCurve(let issues):
            return "Curve exceeds DAC hardware limits: \(issues.joined(separator: "; "))"
        case .ioFailed(let reason):
            return "USB HID transfer failed: \(reason)"
        }
    }
}

/// Extensible hardware-DAC PEQ driver contract (designed for Moondrop Dawn Pro 2, Qudelix 5K, FiiO, Tanchjim, etc.).
public protocol HardwarePEQDeviceProtocol: AnyObject, Sendable {
    var capabilities: HardwarePEQCapabilities { get }
    func isConnected() -> Bool
    func matches(coreAudioDevice: AudioOutputDevice) -> Bool
    func readSlots() async throws -> [HardwarePEQSlot]
    func writeSlot(_ slot: HardwarePEQSlot) async throws
}

// MARK: - Moondrop Dawn Pro 2 USB HID Driver

/// Production macOS `IOHIDManager` driver for Moondrop Dawn Pro 2 hardware PEQ.
/// Discovers the USB HID control interface by known Moondrop/Walkplay USB vendor IDs or product string,
/// encodes/decodes 64-byte HID PEQ packets, and reports clear diagnostics if the DAC is absent or
/// uses an unrecognized HID report layout.
public final class MoondropDawnPro2HardwarePEQDriver: HardwarePEQDeviceProtocol, @unchecked Sendable {
    public let capabilities: HardwarePEQCapabilities = .moondropDawnPro2

    // Known USB vendor IDs used by Moondrop / Walkplay / Ttgk CS43198 dongles.
    // 0x35D8 = Moondrop Dawn Pro 2 (PID 0x011D, vendor HID usage page 0xFF01, report ID 0x4B / 0x54).
    public static let knownVendorIDs: Set<Int> = [0x35D8, 0x2FC6, 0x3302, 0x152A]
    private static let reportLength = 64

    /// Builds `IOHIDManagerSetDeviceMatchingMultiple` criteria scoped to known DAC vendor IDs
    /// so macOS does not match keyboards/mice (which triggers TCC Input Monitoring denial `0xe00002e2`).
    public static func makeMatchingCriteria() -> CFArray {
        let dicts: [[String: Any]] = knownVendorIDs.sorted().map { vendorID in
            [kIOHIDVendorIDKey as String: vendorID]
        }
        return dicts as CFArray
    }

    /// Formats a signed `IOReturn` status code as an unsigned 32-bit hex string (e.g. `0xe00002e2`).
    public static func formatIOReturn(_ status: IOReturn) -> String {
        let unsigned = UInt32(bitPattern: status)
        return String(format: "0x%08x", unsigned)
    }

    // Walkplay / Moondrop Dawn Pro 2 HID PEQ command framing constants (verified on DAWN PRO2 fw 1.5, VID 0x35D8 PID 0x011D).
    private enum Command {
        static let reportID: UInt8 = 0x4B
        static let readFlag: UInt8 = 0x80
        static let writeFlag: UInt8 = 0x01
        static let flashEQ: UInt8 = 0x01
        static let globalGain: UInt8 = 0x03
        static let peqValues: UInt8 = 0x09
        static let tempWrite: UInt8 = 0x0A
        static let version: UInt8 = 0x0C
        static let activeSlot: UInt8 = 0x0F
        static let endByte: UInt8 = 0x00
    }

    private static let hardwareDesignSampleRate: Double = 96_000.0
    private static let q30Scale: Double = 1_073_741_824.0 // 2^30

    public init() {}

    public func matches(coreAudioDevice: AudioOutputDevice) -> Bool {
        let lowerName = coreAudioDevice.name.lowercased()
        let lowerUID = coreAudioDevice.uid.lowercased()
        return lowerName.contains("dawn pro 2")
            || lowerName.contains("dawn pro2")
            || lowerName.contains("moondrop dawn")
            || lowerUID.contains("dawn")
    }

    public func isConnected() -> Bool {
        withHIDDevice { _ in true } ?? false
    }

    public func readSlots() async throws -> [HardwarePEQSlot] {
        try await Task.detached(priority: .userInitiated) { [self] in
            try self.readSlotsSync()
        }.value
    }

    public func writeSlot(_ slot: HardwarePEQSlot) async throws {
        let issues = capabilities.validate(bands: slot.bands, preampDB: slot.preampDB)
        guard issues.isEmpty else {
            throw HardwarePEQError.incompatibleCurve(issues.map(\.summary))
        }

        try await Task.detached(priority: .userInitiated) { [self] in
            try self.writeSlotSync(slot)
        }.value
    }

    // MARK: - Packet Encoding (Pure, Unit-Testable)

    /// Computes the 20-byte little-endian Q30 IIR biquad payload (`[b0, b1, b2, -a1, -a2]`)
    /// at Dawn Pro 2's native 96 kHz DSP design rate.
    public static func encodeHardwareBiquadBytes(for band: EQBand) -> [UInt8] {
        let freq = min(max(band.frequency, 20.0), 20_000.0)
        let q = min(max(band.q, 0.25), 16.0)
        let gainDB = band.isEnabled ? band.gainDB : 0.0

        let aAmp = pow(10.0, gainDB / 40.0)
        let w0 = (2.0 * Double.pi * freq) / hardwareDesignSampleRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)

        let b0: Double
        let b1: Double
        let b2: Double
        let a0: Double
        let a1: Double
        let a2: Double

        switch band.type {
        case .lowShelf:
            let shelfAlpha = sinW0 / 2.0 * sqrt(max(0.0, (aAmp + 1.0 / aAmp) * (1.0 / q - 1.0) + 2.0))
            let s = 2.0 * sqrt(aAmp) * shelfAlpha
            b0 = aAmp * ((aAmp + 1.0) - (aAmp - 1.0) * cosW0 + s)
            b1 = 2.0 * aAmp * ((aAmp - 1.0) - (aAmp + 1.0) * cosW0)
            b2 = aAmp * ((aAmp + 1.0) - (aAmp - 1.0) * cosW0 - s)
            a0 = (aAmp + 1.0) + (aAmp - 1.0) * cosW0 + s
            a1 = -2.0 * ((aAmp - 1.0) + (aAmp + 1.0) * cosW0)
            a2 = (aAmp + 1.0) + (aAmp - 1.0) * cosW0 - s

        case .highShelf:
            let shelfAlpha = sinW0 / 2.0 * sqrt(max(0.0, (aAmp + 1.0 / aAmp) * (1.0 / q - 1.0) + 2.0))
            let s = 2.0 * sqrt(aAmp) * shelfAlpha
            b0 = aAmp * ((aAmp + 1.0) + (aAmp - 1.0) * cosW0 + s)
            b1 = -2.0 * aAmp * ((aAmp - 1.0) + (aAmp + 1.0) * cosW0)
            b2 = aAmp * ((aAmp + 1.0) + (aAmp - 1.0) * cosW0 - s)
            a0 = (aAmp + 1.0) - (aAmp - 1.0) * cosW0 + s
            a1 = 2.0 * ((aAmp - 1.0) - (aAmp + 1.0) * cosW0)
            a2 = (aAmp + 1.0) - (aAmp - 1.0) * cosW0 - s

        default: // .peak
            let alpha = sinW0 / (2.0 * q)
            b0 = 1.0 + alpha * aAmp
            b1 = -2.0 * cosW0
            b2 = 1.0 - alpha * aAmp
            a0 = 1.0 + alpha / aAmp
            a1 = -2.0 * cosW0
            a2 = 1.0 - alpha / aAmp
        }

        let normalized: [Double] = [b0 / a0, b1 / a0, b2 / a0, -(a1 / a0), -(a2 / a0)]
        var bytes: [UInt8] = []
        bytes.reserveCapacity(20)
        for coeff in normalized {
            let scaled = Int64((coeff * q30Scale).rounded())
            let clamped = Int32(clamping: scaled)
            let bits = UInt32(bitPattern: clamped)
            bytes.append(UInt8(bits & 0xFF))
            bytes.append(UInt8((bits >> 8) & 0xFF))
            bytes.append(UInt8((bits >> 16) & 0xFF))
            bytes.append(UInt8((bits >> 24) & 0xFF))
        }
        return bytes
    }

    /// Encodes a single PEQ band read request into a 64-byte Moondrop/Walkplay USB HID output report.
    public static func encodeBandReadRequest(bandIndex: Int) -> [UInt8] {
        var packet = [UInt8](repeating: 0, count: reportLength)
        packet[0] = Command.reportID
        packet[1] = Command.readFlag
        packet[2] = Command.peqValues
        packet[3] = 0x18
        packet[4] = 0x00
        packet[5] = UInt8(clamping: bandIndex)
        packet[6] = Command.endByte
        return packet
    }

    /// Encodes a single PEQ band into a 64-byte Moondrop/Walkplay USB HID output report (`CMD 0x09`).
    public static func encodeBandWriteReport(slotIndex: Int, bandIndex: Int, band: EQBand) -> [UInt8] {
        var packet = [UInt8](repeating: 0, count: reportLength)
        packet[0] = Command.reportID
        packet[1] = Command.writeFlag
        packet[2] = Command.peqValues
        packet[3] = 0x18 // bLength
        packet[4] = 0x00
        packet[5] = UInt8(clamping: bandIndex)
        packet[6] = 0x00
        packet[7] = 0x00

        // Bytes [8..<28]: 20-byte Q30 IIR biquad coefficients at 96 kHz
        let iirBytes = encodeHardwareBiquadBytes(for: band)
        for i in 0..<min(20, iirBytes.count) {
            packet[8 + i] = iirBytes[i]
        }

        // Bytes [28..29]: Frequency in Hz (UInt16 LE)
        let freqInt = UInt16(clamping: Int(band.frequency.rounded()))
        packet[28] = UInt8(freqInt & 0xFF)
        packet[29] = UInt8((freqInt >> 8) & 0xFF)

        // Bytes [30..31]: Q scaled by 256 (UInt16 LE)
        let qFixed = UInt16(clamping: Int((band.q * 256.0).rounded()))
        packet[30] = UInt8(qFixed & 0xFF)
        packet[31] = UInt8((qFixed >> 8) & 0xFF)

        // Bytes [32..33]: Gain scaled by 256 (signed Int16 LE, 0 dB when band is disabled)
        let effectiveGain = band.isEnabled ? band.gainDB : 0.0
        let gainFixed = Int16(clamping: Int((effectiveGain * 256.0).rounded()))
        let gainBits = UInt16(bitPattern: gainFixed)
        packet[32] = UInt8(gainBits & 0xFF)
        packet[33] = UInt8((gainBits >> 8) & 0xFF)

        // Byte [34]: Filter type (1 = LowShelf, 2 = Peak, 3 = HighShelf)
        let filterCode: UInt8
        switch band.type {
        case .lowShelf: filterCode = 0x01
        case .peak: filterCode = 0x02
        case .highShelf: filterCode = 0x03
        default: filterCode = 0x02
        }
        packet[34] = filterCode
        packet[35] = 0x00
        packet[36] = UInt8(clamping: slotIndex)
        packet[37] = Command.endByte

        return packet
    }

    /// Encodes global preamp/offset into a 64-byte Walkplay/Moondrop USB HID output report (`CMD 0x03`).
    public static func encodePreampReport(slotIndex: Int, preampDB: Double) -> [UInt8] {
        var packet = [UInt8](repeating: 0, count: reportLength)
        packet[0] = Command.reportID
        packet[1] = Command.writeFlag
        packet[2] = Command.globalGain
        packet[3] = 0x02
        packet[4] = 0x00
        let gainInt8 = Int8(clamping: Int(preampDB.rounded()))
        packet[5] = UInt8(bitPattern: gainInt8)
        return packet
    }

    /// Decodes a 64-byte Walkplay/Moondrop band report (`report[0] == 0x4B`, `report[2] == 0x09`) into an `EQBand`.
    public static func decodeBandReadReport(_ packet: [UInt8]) -> EQBand? {
        guard packet.count >= 37,
              packet[0] == Command.reportID,
              packet[2] == Command.peqValues else {
            return nil
        }

        let freq = Double(UInt16(packet[28]) | (UInt16(packet[29]) << 8))
        guard freq >= 10, freq <= 24_000 else { return nil }

        let qRaw = Double(UInt16(packet[30]) | (UInt16(packet[31]) << 8))
        let q = qRaw > 0 ? ((qRaw / 256.0) * 100.0).rounded() / 100.0 : 1.0

        let gainBits = UInt16(packet[32]) | (UInt16(packet[33]) << 8)
        let gainDB = ((Double(Int16(bitPattern: gainBits)) / 256.0) * 100.0).rounded() / 100.0

        let filterType: EQFilterType
        switch packet[34] {
        case 0x01: filterType = .lowShelf
        case 0x03: filterType = .highShelf
        default: filterType = .peak
        }

        return EQBand(
            isEnabled: true,
            isSolo: false,
            type: filterType,
            frequency: freq,
            gainDB: gainDB,
            q: q
        )
    }

    // MARK: - IOKit HID Operations

    private final class InputReportInbox {
        var reports: [[UInt8]] = []
    }

    private func sendAndAwaitInputReport(
        _ packet: [UInt8],
        on device: IOHIDDevice,
        inbox: InputReportInbox,
        expectedCommand: UInt8,
        timeoutSeconds: TimeInterval = 0.4,
        matcher: (([UInt8]) -> Bool)? = nil
    ) throws -> [UInt8]? {
        inbox.reports.removeAll(keepingCapacity: true)
        try sendOutputReport(packet, to: device)

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            CFRunLoopRunInMode(.defaultMode, 0.015, true)
            if let index = inbox.reports.firstIndex(where: { report in
                guard report.count >= 4,
                      report[0] == Command.reportID,
                      report[1] == Command.readFlag,
                      report[2] == expectedCommand else {
                    return false
                }
                return matcher?(report) ?? true
            }) {
                return inbox.reports.remove(at: index)
            }
        }
        return nil
    }

    private func withInputReportSession<T>(on device: IOHIDDevice, _ body: (InputReportInbox) throws -> T) rethrows -> T {
        let inbox = InputReportInbox()
        var reportBuffer = [UInt8](repeating: 0, count: Self.reportLength)
        let context = Unmanaged.passUnretained(inbox).toOpaque()

        return try reportBuffer.withUnsafeMutableBufferPointer { bufPtr in
            IOHIDDeviceRegisterInputReportCallback(
                device,
                bufPtr.baseAddress!,
                bufPtr.count,
                { ctx, _, _, _, _, report, reportLength in
                    guard let ctx, reportLength > 0 else { return }
                    let target = Unmanaged<InputReportInbox>.fromOpaque(ctx).takeUnretainedValue()
                    let bytes = Array(UnsafeBufferPointer(start: report, count: reportLength))
                    target.reports.append(bytes)
                },
                context
            )

            let runLoop = CFRunLoopGetCurrent()!
            IOHIDDeviceScheduleWithRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue)
            defer {
                IOHIDDeviceUnscheduleFromRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue)
            }

            return try body(inbox)
        }
    }

    private func readActiveSlotIndex(on device: IOHIDDevice, inbox: InputReportInbox) -> Int? {
        var req = [UInt8](repeating: 0, count: Self.reportLength)
        req[0] = Command.reportID
        req[1] = Command.readFlag
        req[2] = Command.activeSlot
        req[3] = Command.endByte
        guard let response = try? sendAndAwaitInputReport(
            req,
            on: device,
            inbox: inbox,
            expectedCommand: Command.activeSlot
        ), response.count >= 5 else {
            return nil
        }
        return Int(response[4])
    }

    private func readGlobalGainDB(on device: IOHIDDevice, inbox: InputReportInbox) -> Double {
        var req = [UInt8](repeating: 0, count: Self.reportLength)
        req[0] = Command.reportID
        req[1] = Command.readFlag
        req[2] = Command.globalGain
        req[3] = Command.endByte
        guard let response = try? sendAndAwaitInputReport(
            req,
            on: device,
            inbox: inbox,
            expectedCommand: Command.globalGain
        ), response.count >= 6 else {
            return 0.0
        }
        return Double(Int8(bitPattern: response[5]))
    }

    private func readSlotsSync() throws -> [HardwarePEQSlot] {
        try withOpenedHIDDevice { device in
            try withInputReportSession(on: device) { inbox in
                let activeSlot = readActiveSlotIndex(on: device, inbox: inbox) ?? 0
                var readBands: [EQBand] = []
                var reportedSlotIndex: Int?

                for bandIndex in 0..<capabilities.maxBands {
                    let req = Self.encodeBandReadRequest(bandIndex: bandIndex)
                    if let response = try sendAndAwaitInputReport(
                        req,
                        on: device,
                        inbox: inbox,
                        expectedCommand: Command.peqValues,
                        matcher: { $0.count >= 37 && Int($0[5]) == bandIndex }
                    ), let decoded = Self.decodeBandReadReport(response) {
                        readBands.append(decoded)
                        if reportedSlotIndex == nil {
                            reportedSlotIndex = Int(response[36])
                        }
                    }
                }

                guard !readBands.isEmpty else {
                    throw HardwarePEQError.protocolNotConfirmed(
                        "Connected \(capabilities.deviceModelName) HID interface did not return readable PEQ slots."
                    )
                }

                let preampDB = readGlobalGainDB(on: device, inbox: inbox)
                let resolvedSlot = reportedSlotIndex ?? activeSlot

                return [
                    HardwarePEQSlot(
                        slotIndex: resolvedSlot,
                        name: "DAC Slot \(resolvedSlot)",
                        preampDB: preampDB,
                        bands: readBands,
                        isActive: true
                    )
                ]
            }
        }
    }

    private func writeSlotSync(_ slot: HardwarePEQSlot) throws {
        try withOpenedHIDDevice { device in
            let targetSlotIndex: Int = withInputReportSession(on: device) { inbox in
                if let currentHardwareSlot = readActiveSlotIndex(on: device, inbox: inbox), slot.slotIndex == 0 {
                    return currentHardwareSlot
                }
                return slot.slotIndex
            }

            // 1. Write every hardware band slot with Q30 IIR coefficients (pad unused slots with 0 dB flat filters)
            let activeBands = Array(slot.bands.prefix(capabilities.maxBands))
            for idx in 0..<capabilities.maxBands {
                let band = idx < activeBands.count
                    ? activeBands[idx]
                    : EQBand(isEnabled: false, type: .peak, frequency: 1_000, gainDB: 0, q: 1.0)
                let bandPacket = Self.encodeBandWriteReport(slotIndex: targetSlotIndex, bandIndex: idx, band: band)
                try sendOutputReport(bandPacket, to: device)
                Thread.sleep(forTimeInterval: 0.02)
            }

            Thread.sleep(forTimeInterval: 0.08)

            // 2. Write global preamp / output gain offset (CMD 0x03)
            let preampPacket = Self.encodePreampReport(slotIndex: targetSlotIndex, preampDB: slot.preampDB)
            try sendOutputReport(preampPacket, to: device)
            Thread.sleep(forTimeInterval: 0.05)

            // 3. Apply registers (TEMP_WRITE 0x0A) then persist to flash (FLASH_EQ 0x01)
            var tempWritePacket = [UInt8](repeating: 0, count: Self.reportLength)
            tempWritePacket[0] = Command.reportID
            tempWritePacket[1] = Command.writeFlag
            tempWritePacket[2] = Command.tempWrite
            tempWritePacket[3] = 0x04
            tempWritePacket[4] = 0x00
            tempWritePacket[5] = 0x00
            tempWritePacket[6] = 0xFF
            tempWritePacket[7] = 0xFF
            tempWritePacket[8] = Command.endByte
            try sendOutputReport(tempWritePacket, to: device)
            Thread.sleep(forTimeInterval: 0.05)

            var flashPacket = [UInt8](repeating: 0, count: Self.reportLength)
            flashPacket[0] = Command.reportID
            flashPacket[1] = Command.writeFlag
            flashPacket[2] = Command.flashEQ
            flashPacket[3] = 0x01
            flashPacket[4] = Command.endByte
            try sendOutputReport(flashPacket, to: device)
        }
    }

    private func sendOutputReport(_ packet: [UInt8], to device: IOHIDDevice) throws {
        let status = packet.withUnsafeBytes { rawBuf -> IOReturn in
            guard let base = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                return kIOReturnBadArgument
            }
            return IOHIDDeviceSetReport(
                device,
                kIOHIDReportTypeOutput,
                CFIndex(packet[0]),
                base,
                packet.count
            )
        }
        guard status == kIOReturnSuccess else {
            throw HardwarePEQError.ioFailed("IOHIDDeviceSetReport failed (\(Self.formatIOReturn(status)))")
        }
    }

    private func withHIDDevice<T>(_ body: (IOHIDDevice) -> T) -> T? {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatchingMultiple(manager, Self.makeMatchingCriteria())
        guard IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            return nil
        }
        defer { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }

        guard let cfSet = IOHIDManagerCopyDevices(manager) else { return nil }
        for obj in (cfSet as NSSet) {
            let cfObj = obj as CFTypeRef
            guard CFGetTypeID(cfObj) == IOHIDDeviceGetTypeID() else { continue }
            let hidDevice = unsafeDowncast(cfObj, to: IOHIDDevice.self)
            if isDawnPro2HIDDevice(hidDevice) {
                return body(hidDevice)
            }
        }
        return nil
    }

    private func withOpenedHIDDevice<T>(_ body: (IOHIDDevice) throws -> T) throws -> T {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatchingMultiple(manager, Self.makeMatchingCriteria())
        let openManagerStatus = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openManagerStatus == kIOReturnSuccess else {
            throw HardwarePEQError.hidAccessDenied("IOHIDManagerOpen \(Self.formatIOReturn(openManagerStatus))")
        }
        defer { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }

        guard let cfSet = IOHIDManagerCopyDevices(manager) else {
            throw HardwarePEQError.deviceNotConnected(capabilities.deviceModelName)
        }

        var matchedDevice: IOHIDDevice?
        for obj in (cfSet as NSSet) {
            let cfObj = obj as CFTypeRef
            guard CFGetTypeID(cfObj) == IOHIDDeviceGetTypeID() else { continue }
            let hidDevice = unsafeDowncast(cfObj, to: IOHIDDevice.self)
            if isDawnPro2HIDDevice(hidDevice) {
                matchedDevice = hidDevice
                break
            }
        }

        guard let target = matchedDevice else {
            throw HardwarePEQError.deviceNotConnected(capabilities.deviceModelName)
        }

        let openDeviceStatus = IOHIDDeviceOpen(target, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openDeviceStatus == kIOReturnSuccess else {
            throw HardwarePEQError.hidAccessDenied("IOHIDDeviceOpen \(Self.formatIOReturn(openDeviceStatus))")
        }
        defer { IOHIDDeviceClose(target, IOOptionBits(kIOHIDOptionsTypeNone)) }

        return try body(target)
    }

    private func isDawnPro2HIDDevice(_ device: IOHIDDevice) -> Bool {
        let product = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String)?.lowercased() ?? ""
        let manufacturer = (IOHIDDeviceGetProperty(device, kIOHIDManufacturerKey as CFString) as? String)?.lowercased() ?? ""
        let vendorID = (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0

        if product.contains("dawn pro 2") || product.contains("dawn pro2") || product.contains("dawn pro") {
            return true
        }
        if manufacturer.contains("moondrop") && product.contains("dawn") {
            return true
        }
        if Self.knownVendorIDs.contains(vendorID) && (product.contains("moondrop") || manufacturer.contains("moondrop")) {
            return true
        }
        return false
    }
}
