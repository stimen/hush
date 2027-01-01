import Foundation
import Observation
import SwiftUI

/// Outcome of stepping backward in the queue.
public enum PreviousStepResult: Equatable, Sendable {
    case restartCurrent
    case playTrack(Track)
    case none
}

/// Core state machine for Hush's honest playback queue.
///
/// Maintains strict separation between user-added tracks (`manualUpNext`) and
/// tracks from the active playback source (`source` / `sourceUpcoming`), ensuring
/// foreign tracks never pollute `FROM «ALBUM»` and playback stops cleanly by default.
@Observable
@MainActor
public final class QueueStore {
    public private(set) var nowPlaying: Track?
    public private(set) var history: [Track] = []
    public private(set) var manualUpNext: [Track] = []
    public private(set) var source: QueueSource?
    public private(set) var sourceUpcoming: [Track] = []
    public var endBehavior: QueueEndBehavior = .stop {
        didSet {
            if oldValue != endBehavior {
                notifyQueueChanged()
            }
        }
    }
    public private(set) var isShuffleEnabled: Bool = false

    private var sourceAlbumTracks: [Track] = []
    private var historyOrigins: [Bool] = []
    private var nowPlayingFromManualQueue: Bool = false
    private let maxHistoryCount: Int = 100

    /// Fired after any mutation that can change which file should sit in the gapless tail.
    @ObservationIgnored public var onQueueChanged: (@MainActor () -> Void)?

    public init(endBehavior: QueueEndBehavior = .stop) {
        self.endBehavior = endBehavior
    }

    public var hasManualUpNext: Bool {
        !manualUpNext.isEmpty
    }

    public var hasSourceUpcoming: Bool {
        !sourceUpcoming.isEmpty
    }

    public var canGoNext: Bool {
        if hasManualUpNext || hasSourceUpcoming {
            return true
        }
        switch endBehavior {
        case .stop:
            return false
        case .repeatSource:
            return !sourceAlbumTracks.isEmpty
        case .nextAlbum:
            return source != nil || nowPlaying != nil
        }
    }

    public var canGoPrevious: Bool {
        nowPlaying != nil
    }

    /// Starts playback of an album from an optional starting track, optionally shuffled.
    /// Preserves `manualUpNext` untouched and records the previous `nowPlaying` in `history`.
    @discardableResult
    public func playAlbum(_ album: Album, startingAt track: Track? = nil, shuffled: Bool = false) -> Track? {
        let albumTracks = album.tracks
        guard !albumTracks.isEmpty else {
            return nil
        }

        if let current = nowPlaying {
            pushToHistory(current, fromManualQueue: nowPlayingFromManualQueue)
        }

        sourceAlbumTracks = albumTracks
        isShuffleEnabled = shuffled
        source = shuffled
            ? .shuffledAlbum(id: album.id, title: album.title)
            : .album(id: album.id, title: album.title)

        let selectedIndex = track.flatMap { target in
            albumTracks.firstIndex(where: { $0.id == target.id })
        }

        if shuffled {
            if let selectedIndex {
                let first = albumTracks[selectedIndex]
                var remaining = albumTracks
                remaining.remove(at: selectedIndex)
                nowPlaying = first
                sourceUpcoming = remaining.shuffled()
            } else {
                var shuffledTracks = albumTracks.shuffled()
                nowPlaying = shuffledTracks.removeFirst()
                sourceUpcoming = shuffledTracks
            }
        } else {
            let startIndex = selectedIndex ?? 0
            nowPlaying = albumTracks[startIndex]
            let nextIndex = startIndex + 1
            sourceUpcoming = nextIndex < albumTracks.count
                ? Array(albumTracks[nextIndex...])
                : []
        }

        nowPlayingFromManualQueue = false
        notifyQueueChanged()
        return nowPlaying
    }

    /// Starts playback from an arbitrary track collection (e.g. an Artist discography or Songs table).
    @discardableResult
    public func playTracks(
        _ tracks: [Track],
        startingAt track: Track? = nil,
        sourceID: String,
        sourceTitle: String,
        shuffled: Bool = false
    ) -> Track? {
        guard !tracks.isEmpty else { return nil }

        if let current = nowPlaying {
            pushToHistory(current, fromManualQueue: nowPlayingFromManualQueue)
        }

        sourceAlbumTracks = tracks
        isShuffleEnabled = shuffled
        source = shuffled
            ? .shuffledAlbum(id: sourceID, title: sourceTitle)
            : .album(id: sourceID, title: sourceTitle)

        let selectedIndex = track.flatMap { target in
            tracks.firstIndex(where: { $0.id == target.id })
        }

        if shuffled {
            if let selectedIndex {
                let first = tracks[selectedIndex]
                var remaining = tracks
                remaining.remove(at: selectedIndex)
                nowPlaying = first
                sourceUpcoming = remaining.shuffled()
            } else {
                var shuffledTracks = tracks.shuffled()
                nowPlaying = shuffledTracks.removeFirst()
                sourceUpcoming = shuffledTracks
            }
        } else {
            let startIndex = selectedIndex ?? 0
            nowPlaying = tracks[startIndex]
            let nextIndex = startIndex + 1
            sourceUpcoming = nextIndex < tracks.count
                ? Array(tracks[nextIndex...])
                : []
        }

        nowPlayingFromManualQueue = false
        notifyQueueChanged()
        return nowPlaying
    }

    /// Toggles shuffle on the current album source while keeping `nowPlaying` intact.
    public func toggleShuffle() {
        isShuffleEnabled.toggle()

        guard let currentSource = source else {
            notifyQueueChanged()
            return
        }

        switch currentSource {
        case .album(let id, let title), .shuffledAlbum(let id, let title):
            source = isShuffleEnabled
                ? .shuffledAlbum(id: id, title: title)
                : .album(id: id, title: title)
        }

        if isShuffleEnabled {
            sourceUpcoming.shuffle()
        } else {
            restoreSourceOrderAfterNowPlaying()
        }
        notifyQueueChanged()
    }

    /// Inserts a track at the front of `manualUpNext` so it plays immediately after the current track.
    public func playNext(_ track: Track) {
        manualUpNext.insert(track, at: 0)
        notifyQueueChanged()
    }

    /// Appends a track to the end of `manualUpNext`.
    public func addToQueue(_ track: Track) {
        manualUpNext.append(track)
        notifyQueueChanged()
    }

    /// Removes all manually queued tracks without disturbing the active album source.
    public func clearManualUpNext() {
        manualUpNext.removeAll()
        notifyQueueChanged()
    }

    public func removeManualTrack(at offsets: IndexSet) {
        manualUpNext.remove(atOffsets: offsets)
        notifyQueueChanged()
    }

    public func removeManualTrack(id: String) {
        manualUpNext.removeAll { $0.id == id }
        notifyQueueChanged()
    }

    public func moveManualTracks(from offsets: IndexSet, to destination: Int) {
        manualUpNext.move(fromOffsets: offsets, toOffset: destination)
        notifyQueueChanged()
    }

    /// Jumps to a track in `manualUpNext`, discarding skipped items ahead of it while preserving `sourceUpcoming`.
    @discardableResult
    public func jumpToManualTrack(at index: Int) -> Track? {
        guard manualUpNext.indices.contains(index) else {
            return nil
        }

        if let current = nowPlaying {
            pushToHistory(current, fromManualQueue: nowPlayingFromManualQueue)
        }

        let selected = manualUpNext[index]
        manualUpNext.removeFirst(index + 1)
        nowPlaying = selected
        nowPlayingFromManualQueue = true
        notifyQueueChanged()
        return selected
    }

    /// Jumps to a track in `sourceUpcoming`, dropping tracks ahead of it in `sourceUpcoming`.
    @discardableResult
    public func jumpToSourceTrack(at index: Int) -> Track? {
        guard sourceUpcoming.indices.contains(index) else {
            return nil
        }

        if let current = nowPlaying {
            pushToHistory(current, fromManualQueue: nowPlayingFromManualQueue)
        }

        let selected = sourceUpcoming[index]
        sourceUpcoming.removeFirst(index + 1)
        nowPlaying = selected
        nowPlayingFromManualQueue = false
        notifyQueueChanged()
        return selected
    }

    /// The track that will play after `nowPlaying` without advancing the queue.
    /// Shuffle-repeat and shuffled next-album stay unknown until `advanceToNext`.
    public func peekNextTrack(nextAlbumFirstTrack: Track? = nil) -> Track? {
        if let first = manualUpNext.first {
            return first
        }
        if let first = sourceUpcoming.first {
            return first
        }
        switch endBehavior {
        case .stop:
            return nil
        case .repeatSource:
            guard !isShuffleEnabled else { return nil }
            return sourceAlbumTracks.first
        case .nextAlbum:
            guard !isShuffleEnabled else { return nil }
            return nextAlbumFirstTrack
        }
    }

    /// Advances playback to the next track according to honest queue priority:
    /// 1. `manualUpNext`
    /// 2. `sourceUpcoming`
    /// 3. `endBehavior` (`.stop`, `.repeatSource`, or `.nextAlbum`)
    @discardableResult
    public func advanceToNext(nextAlbumProvider: ((_ currentAlbumID: String) -> Album?)? = nil) -> Track? {
        if !manualUpNext.isEmpty {
            if let current = nowPlaying {
                pushToHistory(current, fromManualQueue: nowPlayingFromManualQueue)
            }
            let nextTrack = manualUpNext.removeFirst()
            nowPlaying = nextTrack
            nowPlayingFromManualQueue = true
            notifyQueueChanged()
            return nextTrack
        }

        if !sourceUpcoming.isEmpty {
            if let current = nowPlaying {
                pushToHistory(current, fromManualQueue: nowPlayingFromManualQueue)
            }
            let nextTrack = sourceUpcoming.removeFirst()
            nowPlaying = nextTrack
            nowPlayingFromManualQueue = false
            notifyQueueChanged()
            return nextTrack
        }

        switch endBehavior {
        case .stop:
            return nil

        case .repeatSource:
            guard !sourceAlbumTracks.isEmpty else {
                return nil
            }
            var rebuilt = isShuffleEnabled ? sourceAlbumTracks.shuffled() : sourceAlbumTracks
            let nextTrack = rebuilt.removeFirst()
            if let current = nowPlaying {
                pushToHistory(current, fromManualQueue: nowPlayingFromManualQueue)
            }
            sourceUpcoming = rebuilt
            nowPlaying = nextTrack
            nowPlayingFromManualQueue = false
            notifyQueueChanged()
            return nextTrack

        case .nextAlbum:
            guard let currentAlbumID = source?.albumID ?? nowPlaying?.albumID,
                  let nextAlbum = nextAlbumProvider?(currentAlbumID),
                  !nextAlbum.tracks.isEmpty else {
                return nil
            }
            return playAlbum(nextAlbum, startingAt: nil, shuffled: isShuffleEnabled)
        }
    }

    /// Steps backward: restarts the current track if past 3 seconds (or if history is empty),
    /// otherwise pops the previous track from `history` and returns the current track to its originating queue.
    @discardableResult
    public func stepToPrevious(currentPlaybackTime: TimeInterval) -> PreviousStepResult {
        guard let current = nowPlaying else {
            return .none
        }

        if currentPlaybackTime > 3.0 {
            return .restartCurrent
        }

        guard let previous = history.popLast() else {
            return .restartCurrent
        }
        let previousFromManual = historyOrigins.popLast() ?? false

        if !nowPlayingFromManualQueue, let source, current.albumID == source.albumID {
            sourceUpcoming.insert(current, at: 0)
        } else {
            manualUpNext.insert(current, at: 0)
        }

        nowPlaying = previous
        nowPlayingFromManualQueue = previousFromManual
        notifyQueueChanged()
        return .playTrack(previous)
    }

    /// Cycles end-of-queue behavior: `.stop` -> `.repeatSource` -> `.nextAlbum` -> `.stop`.
    public func cycleEndBehavior() {
        switch endBehavior {
        case .stop:
            endBehavior = .repeatSource
        case .repeatSource:
            endBehavior = .nextAlbum
        case .nextAlbum:
            endBehavior = .stop
        }
    }

    private func pushToHistory(_ track: Track, fromManualQueue: Bool) {
        history.append(track)
        historyOrigins.append(fromManualQueue)
        if history.count > maxHistoryCount {
            let overflow = history.count - maxHistoryCount
            history.removeFirst(overflow)
            historyOrigins.removeFirst(overflow)
        }
    }

    private func restoreSourceOrderAfterNowPlaying() {
        if !nowPlayingFromManualQueue,
           let current = nowPlaying,
           let currentIndex = sourceAlbumTracks.firstIndex(where: { $0.id == current.id }) {
            let nextIndex = currentIndex + 1
            sourceUpcoming = nextIndex < sourceAlbumTracks.count
                ? Array(sourceAlbumTracks[nextIndex...])
                : []
        } else {
            let remainingIDs = Set(sourceUpcoming.map(\.id))
            sourceUpcoming = sourceAlbumTracks.filter { remainingIDs.contains($0.id) }
        }
    }

    private func notifyQueueChanged() {
        onQueueChanged?()
    }
}
