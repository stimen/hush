import SwiftUI

/// Target for offline DSP audio quality inspection (`Track`, `Album`, or arbitrary folder/file `URL`).
public struct QualityInspectionRequest: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let subtitle: String
    public let targetURL: URL
    public let isDirectory: Bool

    public init(title: String, subtitle: String = "", targetURL: URL, isDirectory: Bool) {
        self.id = UUID()
        self.title = title
        self.subtitle = subtitle
        self.targetURL = targetURL
        self.isDirectory = isDirectory
    }

    public static func forAlbum(_ album: Album) -> QualityInspectionRequest {
        QualityInspectionRequest(
            title: album.title,
            subtitle: album.artist,
            targetURL: album.folderURL,
            isDirectory: true
        )
    }

    public static func forTrack(_ track: Track) -> QualityInspectionRequest {
        QualityInspectionRequest(
            title: track.title,
            subtitle: "\(track.artist) · \(track.albumTitle)",
            targetURL: track.url,
            isDirectory: false
        )
    }
}

/// Editorial Vinyl sheet presenting deterministic offline Fake-Lossless / DR / Bit-Depth analysis.
@MainActor
public struct EditorialQualityReportSheet: View {
    public let request: QualityInspectionRequest
    public let onClose: () -> Void

    @Environment(\.editorialPalette) private var palette
    @Environment(\.l10n) private var l10n

    @State private var isAnalyzing: Bool = true
    @State private var reports: [AudioQualityReport] = []
    @State private var overallVerdict: AudioQualityVerdict = .inconclusive
    @State private var averageDR: Int?

    public init(request: QualityInspectionRequest, onClose: @escaping () -> Void) {
        self.request = request
        self.onClose = onClose
    }

    private var isRU: Bool { l10n.language == .ru }

    public var body: some View {
        VStack(alignment: .leading, spacing: EditorialVinylSpacing.gutterLG) {
            headerBar

            if isAnalyzing {
                HStack(spacing: EditorialVinylSpacing.gutterMD) {
                    ProgressView()
                        .controlSize(.small)
                    Text(l10n.qualityAnalyzing)
                        .editorialLabelSM()
                        .foregroundStyle(palette.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 180, alignment: .center)
            } else {
                verdictBanner
                tracksTable
            }
        }
        .padding(EditorialVinylSpacing.gutterXL)
        .frame(minWidth: 680, idealWidth: 740, minHeight: 340, maxHeight: 560, alignment: .topLeading)
        .background(palette.canvas)
        .task(id: request.id) {
            isAnalyzing = true
            let url = request.targetURL
            let isDir = request.isDirectory
            let result: (reports: [AudioQualityReport], verdict: AudioQualityVerdict, avgDR: Int?) = await Task.detached(priority: .userInitiated) {
                if isDir {
                    let albumReport = AudioQualityInspector.inspectFolder(at: url, maxTracks: 12)
                    return (albumReport.trackReports, albumReport.overallVerdict, albumReport.averageDR)
                } else {
                    let single = AudioQualityInspector.inspectFile(at: url)
                    return ([single], single.verdict, single.dynamicRangeDR)
                }
            }.value
            reports = result.reports
            overallVerdict = result.verdict
            averageDR = result.avgDR
            isAnalyzing = false
        }
    }

    private var headerBar: some View {
        HStack(alignment: .firstTextBaseline, spacing: EditorialVinylSpacing.gutterMD) {
            VStack(alignment: .leading, spacing: 4) {
                Text(l10n.qualityInspectorTitle)
                    .font(EditorialVinylFont.labelSM(size: 10))
                    .tracking(1.0)
                    .foregroundStyle(palette.textMuted)
                Text(request.title.uppercased())
                    .editorialHeadlineMD()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                if !request.subtitle.isEmpty {
                    Text(request.subtitle.uppercased())
                        .editorialLabelSM()
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: EditorialVinylSpacing.gutterMD)

            EditorialOutlineButton(l10n.actionClose) {
                onClose()
            }
            .accessibilityLabel(l10n.actionClose)
        }
        .padding(.bottom, EditorialVinylSpacing.gutterSM)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.borderPrimary)
                .frame(height: EditorialVinylSpacing.borderPrimary)
        }
    }

    private var verdictBanner: some View {
        let accentColor: Color = overallVerdict.isSuspicious ? palette.vermilion : palette.textPrimary

        return HStack(spacing: EditorialVinylSpacing.gutterMD) {
            Rectangle()
                .fill(overallVerdict.isSuspicious ? palette.vermilion : palette.controlFill)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: EditorialVinylSpacing.gutterSM) {
                    Text(overallVerdict.shortBadge(isRU: isRU))
                        .editorialLabelSM()
                        .foregroundStyle(accentColor)

                    if let averageDR {
                        EditorialNumericBadge(String(format: "DR%02d", averageDR), inverted: !overallVerdict.isSuspicious)
                    }
                }

                Text(overallVerdict.explanation(isRU: isRU))
                    .font(EditorialVinylFont.bodyMD(size: 12))
                    .foregroundStyle(palette.textSecondary)
            }

            Spacer(minLength: 0)
        }
        .padding(EditorialVinylSpacing.gutterMD)
        .background(palette.surfaceElevated)
        .overlay {
            Rectangle()
                .strokeBorder(
                    overallVerdict.isSuspicious ? palette.vermilion.opacity(0.65) : palette.borderHairline,
                    lineWidth: EditorialVinylSpacing.borderSecondary
                )
        }
    }

    private var tracksTable: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: EditorialVinylSpacing.gutterSM) {
                Text(l10n.qualityColTrack)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(l10n.qualityColSpec)
                    .frame(width: 118, alignment: .trailing)
                Text(l10n.qualityColBandwidth)
                    .frame(width: 78, alignment: .trailing)
                Text(l10n.qualityColDR)
                    .frame(width: 48, alignment: .trailing)
                Text(l10n.qualityColPeakRMS)
                    .frame(width: 112, alignment: .trailing)
                Text(l10n.qualityColVerdict)
                    .frame(width: 148, alignment: .trailing)
            }
            .font(EditorialVinylFont.labelSM(size: 10))
            .foregroundStyle(palette.textMuted)
            .padding(.horizontal, EditorialVinylSpacing.gutterSM)
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.borderPrimary).frame(height: 1)
            }

            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(reports) { report in
                        HStack(spacing: EditorialVinylSpacing.gutterSM) {
                            Text(report.fileName)
                                .font(EditorialVinylFont.bodyMD(size: 12))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Text(specText(for: report))
                                .frame(width: 118, alignment: .trailing)
                                .foregroundStyle(palette.textSecondary)

                            Text(bandwidthText(for: report))
                                .frame(width: 78, alignment: .trailing)
                                .foregroundStyle(report.verdict.isSuspicious ? palette.vermilion : palette.textSecondary)

                            Text(report.drBadge ?? "--")
                                .frame(width: 48, alignment: .trailing)
                                .foregroundStyle(palette.textPrimary)

                            Text(peakRMSText(for: report))
                                .frame(width: 112, alignment: .trailing)
                                .foregroundStyle(report.clippedSamples > 0 ? palette.vermilion : palette.textMuted)

                            Text(report.verdict.shortBadge(isRU: isRU))
                                .frame(width: 148, alignment: .trailing)
                                .foregroundStyle(report.verdict.isSuspicious ? palette.vermilion : palette.textPrimary)
                        }
                        .font(EditorialVinylFont.labelSM(size: 10))
                        .monospacedDigit()
                        .padding(.horizontal, EditorialVinylSpacing.gutterSM)
                        .padding(.vertical, 7)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(palette.borderHairline).frame(height: 1)
                        }
                    }
                }
            }
        }
        .overlay {
            Rectangle().strokeBorder(palette.borderHairline, lineWidth: 1)
        }
    }

    private func specText(for report: AudioQualityReport) -> String {
        let khz = report.sampleRate > 0 ? String(format: "%.1f", report.sampleRate / 1000.0).replacingOccurrences(of: ".0", with: "") : "--"
        if let eff = report.effectiveBitDepth, report.claimedBitDepth > 0, eff != report.claimedBitDepth {
            return "\(report.codec) \(eff)→\(report.claimedBitDepth)b/\(khz)k"
        }
        if report.claimedBitDepth > 0 {
            return "\(report.codec) \(report.claimedBitDepth)/\(khz)"
        }
        return "\(report.codec) \(khz)k"
    }

    private func bandwidthText(for report: AudioQualityReport) -> String {
        guard let bw = report.estimatedBandwidthHz, bw > 0 else { return "--" }
        return String(format: "%.1f kHz", bw / 1000.0)
    }

    private func peakRMSText(for report: AudioQualityReport) -> String {
        guard let peak = report.peakDBFS, let rms = report.rmsDBFS else { return "--" }
        return String(format: "%.1f / %.1f dB", peak, rms)
    }
}
