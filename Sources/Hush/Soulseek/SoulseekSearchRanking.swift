import Foundation

// MARK: - Edition, Honesty & Weight

public enum SoulseekEdition: String, Equatable, Hashable, Sendable {
    case studio
    case vinyl

    public var badge: String? {
        switch self {
        case .studio:
            return nil
        case .vinyl:
            return "Vinyl"
        }
    }
}

public enum SoulseekHonestyStatus: Equatable, Sendable {
    case verified
    case unconfirmed
    case suspicious(reason: String)

    public var badgeLabel: String? {
        switch self {
        case .verified:
            return nil
        case .unconfirmed:
            return "Формат не подтверждён"
        case .suspicious:
            return "Подозрительный источник"
        }
    }

    fileprivate var sortRank: Int {
        switch self {
        case .verified:
            return 0
        case .unconfirmed:
            return 1
        case .suspicious:
            return 2
        }
    }
}

public enum SoulseekWeightTier: Equatable, Hashable, Sendable {
    case sweetSpot
    case heavy
    case unconfirmed

    fileprivate var bucketKey: String {
        switch self {
        case .sweetSpot:
            return "sweet"
        case .heavy:
            return "heavy"
        case .unconfirmed:
            return "unconfirmed"
        }
    }
}

// MARK: - Query Intent

public struct SoulseekQueryIntent: Equatable, Sendable {
    public let prefersVinyl: Bool
    public let prefersHiRes: Bool
    public let wantsSingleTrack: Bool

    public init(query: String) {
        let lowercased = query.lowercased()
        let tokens = Set(
            lowercased.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        )

        let vinylTokens: Set<String> = ["vinyl", "винил", "lp", "rip"]
        self.prefersVinyl = !tokens.isDisjoint(with: vinylTokens)

        let hiResSubstrings = [
            "hi-res", "hires", "24/96", "24-96", "24/192", "96khz", "192khz"
        ]
        let hasHiResSubstring = hiResSubstrings.contains { lowercased.contains($0) }
        self.prefersHiRes = hasHiResSubstring || tokens.contains("dsd")

        let singleTokens: Set<String> = ["single", "сингл", "track", "трек"]
        self.wantsSingleTrack = !tokens.isDisjoint(with: singleTokens)
    }
}

// MARK: - Folder Evaluation

public struct SoulseekFolderEvaluation: Identifiable, Equatable, Sendable {
    public var id: String { album.id }
    public let album: SoulseekAlbumResult
    public let edition: SoulseekEdition
    public let isIncomplete: Bool
    public let missingTrackNumbers: [Int]
    public let hasCoverInFolder: Bool
    public let hasJunkFiles: Bool
    public let honesty: SoulseekHonestyStatus
    public let weightTier: SoulseekWeightTier
    public let hasLighterAlternative: Bool
    public let explanationLine: String

    public init(
        album: SoulseekAlbumResult,
        edition: SoulseekEdition,
        isIncomplete: Bool,
        missingTrackNumbers: [Int],
        hasCoverInFolder: Bool,
        hasJunkFiles: Bool,
        honesty: SoulseekHonestyStatus,
        weightTier: SoulseekWeightTier,
        hasLighterAlternative: Bool,
        explanationLine: String
    ) {
        self.album = album
        self.edition = edition
        self.isIncomplete = isIncomplete
        self.missingTrackNumbers = missingTrackNumbers
        self.hasCoverInFolder = hasCoverInFolder
        self.hasJunkFiles = hasJunkFiles
        self.honesty = honesty
        self.weightTier = weightTier
        self.hasLighterAlternative = hasLighterAlternative
        self.explanationLine = explanationLine
    }

    fileprivate func withLighterAlternative(_ flag: Bool) -> SoulseekFolderEvaluation {
        guard flag != hasLighterAlternative else { return self }
        let updatedLine = Self.makeExplanationLine(
            album: album,
            isIncomplete: isIncomplete,
            missingTrackNumbers: missingTrackNumbers,
            honesty: honesty,
            weightTier: weightTier,
            hasLighterAlternative: flag
        )
        return SoulseekFolderEvaluation(
            album: album,
            edition: edition,
            isIncomplete: isIncomplete,
            missingTrackNumbers: missingTrackNumbers,
            hasCoverInFolder: hasCoverInFolder,
            hasJunkFiles: hasJunkFiles,
            honesty: honesty,
            weightTier: weightTier,
            hasLighterAlternative: flag,
            explanationLine: updatedLine
        )
    }

    public static func detectTrackGaps(in files: [SoulseekSearchFile]) -> [Int] {
        var tracksByDisc: [String: Set<Int>] = [:]

        for file in files where file.isAudioFile {
            guard let parsed = parseDiscAndTrack(from: file) else { continue }
            tracksByDisc[parsed.discKey, default: []].insert(parsed.trackNumber)
        }

        var missing: Set<Int> = []
        for tracks in tracksByDisc.values where tracks.count >= 2 {
            guard let maxTrack = tracks.max(), maxTrack >= 2 else { continue }
            for number in 1...maxTrack where !tracks.contains(number) {
                missing.insert(number)
            }
        }

        return missing.sorted()
    }

    public static func detectEdition(folderPath: String) -> SoulseekEdition {
        let lower = folderPath.lowercased()
        let markers = [
            "vinyl",
            "винил",
            "lp rip",
            "vinyl rip",
            "[lp]",
            "(lp)",
            "pbthal"
        ]
        for marker in markers where lower.contains(marker) {
            return .vinyl
        }
        return .studio
    }

    public static func evaluateHonesty(files: [SoulseekSearchFile]) -> SoulseekHonestyStatus {
        for file in files {
            guard let duration = file.duration, duration >= 45 else { continue }

            if file.size > 0 {
                let impliedBitrate = (Double(file.size) * 8.0 / Double(duration)) / 1000.0
                if impliedBitrate < 320.0 {
                    return .suspicious(reason: "подозрительно низкий битрейт для FLAC")
                }
            }
            if let bitrate = file.bitrate, bitrate > 0, bitrate < 320 {
                return .suspicious(reason: "подозрительно низкий битрейт для FLAC")
            }
        }

        for file in files {
            guard
                let sampleRate = file.sampleRate, sampleRate >= 96_000,
                (file.bitDepth ?? 0) >= 24,
                let duration = file.duration, duration >= 45
            else {
                continue
            }

            if file.size > 0 {
                let impliedBitrate = (Double(file.size) * 8.0 / Double(duration)) / 1000.0
                if impliedBitrate < 1400.0 {
                    return .suspicious(reason: "битрейт уровня 16/44.1 при заявленном hi-res")
                }
            }
            if let bitrate = file.bitrate, bitrate > 0, bitrate < 1400 {
                return .suspicious(reason: "битрейт уровня 16/44.1 при заявленном hi-res")
            }
        }

        let hasConfirmedFormat = files.contains {
            ($0.bitDepth ?? 0) > 0 && ($0.sampleRate ?? 0) > 0
        }
        if !hasConfirmedFormat {
            return .unconfirmed
        }

        return .verified
    }

    fileprivate static func makeExplanationLine(
        album: SoulseekAlbumResult,
        isIncomplete: Bool,
        missingTrackNumbers: [Int],
        honesty: SoulseekHonestyStatus,
        weightTier: SoulseekWeightTier,
        hasLighterAlternative: Bool
    ) -> String {
        let formatLabel = compactFormatLabel(for: album)
        let availability = availabilityLabel(for: album)

        if case .suspicious = honesty {
            return ["Подозрительный источник", formatLabel].joined(separator: " · ")
        }

        if case .unconfirmed = honesty {
            var parts = ["Формат не подтверждён"]
            if isIncomplete, let missingSummary = formatMissingTracks(missingTrackNumbers) {
                parts.append("нет \(missingSummary)")
            }
            if let availability {
                parts.append(availability)
            }
            return parts.joined(separator: " · ")
        }

        if isIncomplete {
            if let missingSummary = formatMissingTracks(missingTrackNumbers) {
                return ["Неполный (нет \(missingSummary))", formatLabel].joined(separator: " · ")
            }
            return ["Неполный альбом", formatLabel].joined(separator: " · ")
        }

        if weightTier == .heavy {
            var parts = [formatLabel, "тяжёлый"]
            if hasLighterAlternative {
                parts.append("есть версия легче")
            } else if let availability {
                parts.append(availability)
            }
            return parts.joined(separator: " · ")
        }

        var parts = ["Полный альбом", formatLabel]
        if let availability {
            parts.append(availability)
        }
        return parts.joined(separator: " · ")
    }

    private static func compactFormatLabel(for album: SoulseekAlbumResult) -> String {
        if let depth = album.maxBitDepth, depth > 0,
           let rate = album.maxSampleRate, rate > 0 {
            let rateText: String
            if rate % 1000 == 0 {
                rateText = "\(rate / 1000)"
            } else {
                rateText = String(format: "%.1f", Double(rate) / 1000.0)
            }
            return "FLAC \(depth)/\(rateText)"
        }
        return "FLAC"
    }

    private static func availabilityLabel(for album: SoulseekAlbumResult) -> String? {
        if album.freeSlots {
            return "свободный слот"
        }
        if album.queueLength > 0 {
            return "очередь \(album.queueLength)"
        }
        return nil
    }

    private static func formatMissingTracks(_ numbers: [Int]) -> String? {
        guard !numbers.isEmpty else { return nil }
        let displayed = numbers.prefix(3).map { String(format: "%02d", $0) }
        if numbers.count > 3 {
            return displayed.joined(separator: ", ") + ", …"
        }
        return displayed.joined(separator: ", ")
    }

    private static func parseDiscAndTrack(
        from file: SoulseekSearchFile
    ) -> (discKey: String, trackNumber: Int)? {
        let baseName = stripExtension(from: file.fileName)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseName.isEmpty else { return nil }

        let baseFolder = file.folderPath.lowercased()

        // Disc-track prefix like "1-01 Track", "2.03 - Track", "1_02 Track"
        if let discTrack = parseDiscTrackPrefix(baseName) {
            return ("\(baseFolder)#d\(discTrack.disc)", discTrack.track)
        }

        // Plain leading track number like "01 Track", "01. Track", "01 - Track", "01_Track"
        if let track = parseLeadingTrackNumber(baseName) {
            return (baseFolder, track)
        }

        return nil
    }

    private static func parseDiscTrackPrefix(_ name: String) -> (disc: Int, track: Int)? {
        let chars = Array(name)
        guard chars.count >= 4 else { return nil }

        // Require single-digit disc (1...9), separator (- . _), and two-digit track (01...99)
        guard let disc = chars[0].wholeNumberValue, (1...9).contains(disc) else {
            return nil
        }
        let sep = chars[1]
        guard sep == "-" || sep == "." || sep == "_" else {
            return nil
        }
        guard
            let tens = chars[2].wholeNumberValue,
            let ones = chars[3].wholeNumberValue
        else {
            return nil
        }
        let track = tens * 10 + ones
        guard (1...99).contains(track) else { return nil }

        if chars.count > 4 {
            let next = chars[4]
            if next.isNumber || next.isLetter {
                return nil
            }
        }
        return (disc, track)
    }

    private static func parseLeadingTrackNumber(_ name: String) -> Int? {
        var digits = ""
        var index = name.startIndex

        while index < name.endIndex, name[index].isASCII, name[index].isNumber {
            digits.append(name[index])
            index = name.index(after: index)
            if digits.count > 3 {
                return nil
            }
        }

        guard !digits.isEmpty, let number = Int(digits), (1...199).contains(number) else {
            return nil
        }

        guard index < name.endIndex else {
            return number
        }

        let boundary = name[index]
        if boundary == " " || boundary == "." || boundary == "-" || boundary == "_" || boundary == "\t" {
            return number
        }
        return nil
    }

    private static func stripExtension(from fileName: String) -> String {
        guard let dotIndex = fileName.lastIndex(of: "."), dotIndex > fileName.startIndex else {
            return fileName
        }
        return String(fileName[..<dotIndex])
    }
}

// MARK: - Release Card & Ranked Results

public struct SoulseekReleaseCard: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayTitle: String
    public let edition: SoulseekEdition
    public let bestPeer: SoulseekFolderEvaluation
    public let alternativePeers: [SoulseekFolderEvaluation]

    public var totalPeerCount: Int { 1 + alternativePeers.count }
    public var explanationLine: String { bestPeer.explanationLine }
    public var isIncomplete: Bool { bestPeer.isIncomplete }
    public var honesty: SoulseekHonestyStatus { bestPeer.honesty }

    public init(
        id: String,
        displayTitle: String,
        edition: SoulseekEdition,
        bestPeer: SoulseekFolderEvaluation,
        alternativePeers: [SoulseekFolderEvaluation]
    ) {
        self.id = id
        self.displayTitle = displayTitle
        self.edition = edition
        self.bestPeer = bestPeer
        self.alternativePeers = alternativePeers
    }
}

public struct SoulseekRankedResults: Equatable, Sendable {
    public let intent: SoulseekQueryIntent
    public let primarySectionTitle: String
    public let primaryCards: [SoulseekReleaseCard]
    public let secondarySectionTitle: String
    public let secondaryCards: [SoulseekReleaseCard]

    public var allCards: [SoulseekReleaseCard] { primaryCards + secondaryCards }
    public var isEmpty: Bool { primaryCards.isEmpty && secondaryCards.isEmpty }

    public init(
        intent: SoulseekQueryIntent,
        primarySectionTitle: String,
        primaryCards: [SoulseekReleaseCard],
        secondarySectionTitle: String,
        secondaryCards: [SoulseekReleaseCard]
    ) {
        self.intent = intent
        self.primarySectionTitle = primarySectionTitle
        self.primaryCards = primaryCards
        self.secondarySectionTitle = secondarySectionTitle
        self.secondaryCards = secondaryCards
    }
}

// MARK: - Ranker

public enum SoulseekSearchRanker {
    private static let coverExtensions: Set<String> = ["jpg", "jpeg", "png"]
    private static let junkExtensions: Set<String> = ["txt", "url", "nfo", "html", "exe", "pdf"]

    private struct FolderBucket {
        let username: String
        let folderPath: String
        var hasCover = false
        var hasJunk = false
        var flacFiles: [SoulseekSearchFile] = []
    }

    private struct LighterAlternativeKey: Hashable {
        let albumKey: String
        let edition: SoulseekEdition
    }

    public static func rank(
        _ files: [SoulseekSearchFile],
        query: String,
        includeSingles: Bool = false
    ) -> SoulseekRankedResults {
        let intent = SoulseekQueryIntent(query: query)
        let allowSingles = includeSingles || intent.wantsSingleTrack

        var seenFileIDs: Set<String> = []
        var folders: [String: FolderBucket] = [:]

        for file in files {
            guard seenFileIDs.insert(file.id).inserted else { continue }

            let folderKey = "\(file.username)|\(file.folderPath)"
            var bucket = folders[folderKey] ?? FolderBucket(
                username: file.username,
                folderPath: file.folderPath
            )

            let ext = file.fileExtension
            if coverExtensions.contains(ext) {
                bucket.hasCover = true
            } else if junkExtensions.contains(ext) {
                bucket.hasJunk = true
            }

            if !file.locked && file.isFLAC {
                bucket.flacFiles.append(file)
            }

            folders[folderKey] = bucket
        }

        var evaluations: [SoulseekFolderEvaluation] = []
        evaluations.reserveCapacity(folders.count)

        for bucket in folders.values {
            guard !bucket.flacFiles.isEmpty else { continue }
            guard allowSingles || bucket.flacFiles.count >= 2 else { continue }

            let album = SoulseekAlbumResult(
                username: bucket.username,
                folderPath: bucket.folderPath,
                files: bucket.flacFiles
            )
            let edition = SoulseekFolderEvaluation.detectEdition(folderPath: bucket.folderPath)
            let missing = SoulseekFolderEvaluation.detectTrackGaps(in: album.files)
            let isIncomplete = !missing.isEmpty
            let honesty = SoulseekFolderEvaluation.evaluateHonesty(files: album.files)

            let weightTier: SoulseekWeightTier
            if let rate = album.maxSampleRate, rate >= 96_000 {
                weightTier = .heavy
            } else if honesty == .unconfirmed {
                weightTier = .unconfirmed
            } else {
                weightTier = .sweetSpot
            }

            let explanation = SoulseekFolderEvaluation.makeExplanationLine(
                album: album,
                isIncomplete: isIncomplete,
                missingTrackNumbers: missing,
                honesty: honesty,
                weightTier: weightTier,
                hasLighterAlternative: false
            )

            evaluations.append(
                SoulseekFolderEvaluation(
                    album: album,
                    edition: edition,
                    isIncomplete: isIncomplete,
                    missingTrackNumbers: missing,
                    hasCoverInFolder: bucket.hasCover,
                    hasJunkFiles: bucket.hasJunk,
                    honesty: honesty,
                    weightTier: weightTier,
                    hasLighterAlternative: false,
                    explanationLine: explanation
                )
            )
        }

        // Cross-check lighter alternatives: complete sweet-spot release exists for same edition
        // matching either by normalized folder name OR by track count + track durations (±3s).
        let completeSweetSpotEvaluations = evaluations.filter {
            !$0.isIncomplete && $0.weightTier == .sweetSpot
        }
        var sweetSpotCompleteKeys: Set<LighterAlternativeKey> = []
        for evaluation in completeSweetSpotEvaluations {
            let key = LighterAlternativeKey(
                albumKey: normalizedAlbumKey(from: evaluation.album.folderPath),
                edition: evaluation.edition
            )
            sweetSpotCompleteKeys.insert(key)
        }

        let annotatedEvaluations: [SoulseekFolderEvaluation] = evaluations.map { evaluation in
            guard evaluation.weightTier == .heavy else { return evaluation }
            let key = LighterAlternativeKey(
                albumKey: normalizedAlbumKey(from: evaluation.album.folderPath),
                edition: evaluation.edition
            )
            let hasLighterByName = sweetSpotCompleteKeys.contains(key)
            let hasLighterByTracklist = completeSweetSpotEvaluations.contains { lighter in
                lighter.edition == evaluation.edition
                    && matchesDurationProfile(lhs: evaluation.album.files, rhs: lighter.album.files)
            }
            if hasLighterByName || hasLighterByTracklist {
                return evaluation.withLighterAlternative(true)
            }
            return evaluation
        }

        // Group identical releases across peers into one card by tracklist fingerprint
        // (edition + weightTier + trackCount + durations/sizes within tolerance), NOT folder name.
        var clusters: [[SoulseekFolderEvaluation]] = []
        for evaluation in annotatedEvaluations {
            if let matchIndex = clusters.firstIndex(where: { cluster in
                guard let representative = cluster.first else { return false }
                return isSameReleaseFingerprint(representative, evaluation)
            }) {
                clusters[matchIndex].append(evaluation)
            } else {
                clusters.append([evaluation])
            }
        }

        var studioCards: [SoulseekReleaseCard] = []
        var vinylCards: [SoulseekReleaseCard] = []

        for peers in clusters {
            let sortedPeers = peers.sorted { lhs, rhs in
                isBetterPeerInsideCard(lhs, than: rhs)
            }
            guard let best = sortedPeers.first else { continue }
            let cardID = "\(best.edition.rawValue)|\(best.weightTier.bucketKey)|\(best.album.files.count)|\(best.album.id)"
            let card = SoulseekReleaseCard(
                id: cardID,
                displayTitle: best.album.displayFolderName,
                edition: best.edition,
                bestPeer: best,
                alternativePeers: Array(sortedPeers.dropFirst())
            )
            switch best.edition {
            case .studio:
                studioCards.append(card)
            case .vinyl:
                vinylCards.append(card)
            }
        }

        studioCards.sort { lhs, rhs in
            isHigherPriority(lhs.bestPeer, than: rhs.bestPeer, intent: intent)
        }
        vinylCards.sort { lhs, rhs in
            isHigherPriority(lhs.bestPeer, than: rhs.bestPeer, intent: intent)
        }

        if intent.prefersVinyl {
            return SoulseekRankedResults(
                intent: intent,
                primarySectionTitle: "Виниловые рипы",
                primaryCards: vinylCards,
                secondarySectionTitle: "Студийные релизы",
                secondaryCards: studioCards
            )
        }

        return SoulseekRankedResults(
            intent: intent,
            primarySectionTitle: "Студийные релизы",
            primaryCards: studioCards,
            secondarySectionTitle: "Виниловые рипы",
            secondaryCards: vinylCards
        )
    }

    /// Peer ranking INSIDE an already-collapsed release card:
    /// completeness & honesty first, then free slot -> queue -> upload speed (speed beats folder cleanliness).
    private static func isBetterPeerInsideCard(
        _ lhs: SoulseekFolderEvaluation,
        than rhs: SoulseekFolderEvaluation
    ) -> Bool {
        if lhs.isIncomplete != rhs.isIncomplete {
            return !lhs.isIncomplete && rhs.isIncomplete
        }
        if lhs.honesty.sortRank != rhs.honesty.sortRank {
            return lhs.honesty.sortRank < rhs.honesty.sortRank
        }
        if lhs.album.freeSlots != rhs.album.freeSlots {
            return lhs.album.freeSlots && !rhs.album.freeSlots
        }
        if lhs.album.queueLength != rhs.album.queueLength {
            return lhs.album.queueLength < rhs.album.queueLength
        }
        if lhs.album.uploadSpeed != rhs.album.uploadSpeed {
            return lhs.album.uploadSpeed > rhs.album.uploadSpeed
        }
        if lhs.hasCoverInFolder != rhs.hasCoverInFolder {
            return lhs.hasCoverInFolder && !rhs.hasCoverInFolder
        }
        if lhs.hasJunkFiles != rhs.hasJunkFiles {
            return !lhs.hasJunkFiles && rhs.hasJunkFiles
        }
        return lhs.album.username.localizedStandardCompare(rhs.album.username) == .orderedAscending
    }

    /// Tracklist fingerprint equivalence across peers regardless of folder naming.
    /// Compares edition, weight tier, track count, track durations (±3s), and file sizes (tolerance for tags/cover/FLAC level).
    private static func isSameReleaseFingerprint(
        _ lhs: SoulseekFolderEvaluation,
        _ rhs: SoulseekFolderEvaluation
    ) -> Bool {
        guard lhs.edition == rhs.edition,
              lhs.weightTier == rhs.weightTier,
              lhs.album.files.count == rhs.album.files.count,
              !lhs.album.files.isEmpty
        else {
            return false
        }

        let lhsFiles = lhs.album.files
        let rhsFiles = rhs.album.files

        let lhsDurations = lhsFiles.compactMap { $0.duration }.filter { $0 > 0 }.sorted()
        let rhsDurations = rhsFiles.compactMap { $0.duration }.filter { $0 > 0 }.sorted()
        let hasComparableDurations = lhsDurations.count == lhsFiles.count && rhsDurations.count == rhsFiles.count

        if hasComparableDurations {
            for (d1, d2) in zip(lhsDurations, rhsDurations) {
                if abs(d1 - d2) > 3 {
                    return false
                }
            }
        }

        // Compare sorted track sizes with tolerance for embedded cover art / FLAC compression level (max 512 KB or 10%)
        let lhsSizes = lhsFiles.map(\.size).sorted()
        let rhsSizes = rhsFiles.map(\.size).sorted()
        for (s1, s2) in zip(lhsSizes, rhsSizes) {
            let maxSize = max(s1, s2)
            let tolerance = max(Int64(512_000), Int64(Double(maxSize) * 0.10))
            if abs(s1 - s2) > tolerance {
                return false
            }
        }

        // Total album size sanity check (max 1 MB or 8%)
        let maxTotal = max(lhs.album.totalSize, rhs.album.totalSize)
        let totalTolerance = max(Int64(1_000_000), Int64(Double(maxTotal) * 0.08))
        return abs(lhs.album.totalSize - rhs.album.totalSize) <= totalTolerance
    }

    private static func matchesDurationProfile(
        lhs: [SoulseekSearchFile],
        rhs: [SoulseekSearchFile]
    ) -> Bool {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return false }
        let lhsDurations = lhs.compactMap { $0.duration }.filter { $0 > 0 }.sorted()
        let rhsDurations = rhs.compactMap { $0.duration }.filter { $0 > 0 }.sorted()
        guard lhsDurations.count == lhs.count, rhsDurations.count == rhs.count else {
            return false
        }
        return zip(lhsDurations, rhsDurations).allSatisfy { abs($0 - $1) <= 3 }
    }

    private static func isHigherPriority(
        _ lhs: SoulseekFolderEvaluation,
        than rhs: SoulseekFolderEvaluation,
        intent: SoulseekQueryIntent
    ) -> Bool {
        // 1. Completeness (tie-break: cover in folder)
        if lhs.isIncomplete != rhs.isIncomplete {
            return !lhs.isIncomplete && rhs.isIncomplete
        }
        if lhs.hasCoverInFolder != rhs.hasCoverInFolder {
            return lhs.hasCoverInFolder && !rhs.hasCoverInFolder
        }

        // 2. Honesty: verified > unconfirmed > suspicious
        if lhs.honesty.sortRank != rhs.honesty.sortRank {
            return lhs.honesty.sortRank < rhs.honesty.sortRank
        }

        // 3. Quality & weight (16/44.1, 16/48, 24/44.1, 24/48 all share .sweetSpot)
        let lhsWeightRank = weightSortRank(for: lhs, intent: intent)
        let rhsWeightRank = weightSortRank(for: rhs, intent: intent)
        if lhsWeightRank != rhsWeightRank {
            return lhsWeightRank < rhsWeightRank
        }

        // 4. Peer availability: freeSlots > queueLength > uploadSpeed
        if lhs.album.freeSlots != rhs.album.freeSlots {
            return lhs.album.freeSlots && !rhs.album.freeSlots
        }
        if lhs.album.queueLength != rhs.album.queueLength {
            return lhs.album.queueLength < rhs.album.queueLength
        }
        if lhs.album.uploadSpeed != rhs.album.uploadSpeed {
            return lhs.album.uploadSpeed > rhs.album.uploadSpeed
        }

        // 5. Folder cleanliness: no junk before junk
        if lhs.hasJunkFiles != rhs.hasJunkFiles {
            return !lhs.hasJunkFiles && rhs.hasJunkFiles
        }

        return lhs.album.displayFolderName.localizedStandardCompare(rhs.album.displayFolderName) == .orderedAscending
    }

    private static func weightSortRank(
        for evaluation: SoulseekFolderEvaluation,
        intent: SoulseekQueryIntent
    ) -> Int {
        if intent.prefersHiRes || intent.prefersVinyl {
            switch evaluation.weightTier {
            case .sweetSpot, .heavy:
                return 0
            case .unconfirmed:
                return 1
            }
        }

        switch evaluation.weightTier {
        case .sweetSpot:
            return 0
        case .unconfirmed:
            return 1
        case .heavy:
            return evaluation.hasLighterAlternative ? 3 : 2
        }
    }

    private static func normalizedAlbumKey(from folderPath: String) -> String {
        var rawSegments = folderPath
            .split(whereSeparator: { $0 == "\\" || $0 == "/" })
            .map(String.init)
            .filter { !$0.isEmpty }

        if let first = rawSegments.first, first.hasPrefix("@@") {
            rawSegments.removeFirst()
        }

        if let last = rawSegments.last, isDiscSubfolder(last), rawSegments.count >= 2 {
            rawSegments.removeLast()
        }

        let target = rawSegments.last ?? folderPath
        var cleaned = target.lowercased()

        // Strip common bracketed/parenthesized format tags so equivalent releases collapse
        let noiseTags = [
            "flac", "lossless", "16bit", "24bit", "16-44", "16-44.1", "16-48",
            "24-44", "24-44.1", "24-48", "24-96", "24-192", "44.1khz", "48khz",
            "96khz", "192khz", "hi-res", "hires", "web", "cd"
        ]
        for tag in noiseTags {
            cleaned = cleaned.replacingOccurrences(of: "[\(tag)]", with: " ")
            cleaned = cleaned.replacingOccurrences(of: "(\(tag))", with: " ")
        }

        let tokens = cleaned
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)

        return tokens.isEmpty ? cleaned.trimmingCharacters(in: .whitespacesAndNewlines) : tokens.joined(separator: " ")
    }

    private static func isDiscSubfolder(_ name: String) -> Bool {
        let lower = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let compact = lower.filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
        let prefixes = ["cd", "disc", "disk", "d"]
        for prefix in prefixes {
            if compact.hasPrefix(prefix) {
                let rest = compact.dropFirst(prefix.count)
                if !rest.isEmpty && rest.allSatisfy(\.isNumber) {
                    return true
                }
            }
        }
        return false
    }
}
