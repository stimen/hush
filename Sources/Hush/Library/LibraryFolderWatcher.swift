import CoreServices
import Foundation

/// Incremental recursive directory watcher backed by macOS `FSEvents`.
/// Coalesces bursts of file creations/modifications/renames/deletions and notifies `@MainActor`
/// with the changed paths so `LibraryStore` can update incrementally without manual full rescans.
public final class LibraryFolderWatcher: @unchecked Sendable {
    public typealias ChangeHandler = @MainActor @Sendable (Set<String>) -> Void

    private static let watchedExtensions: Set<String> = LibraryScanner.supportedExtensions.union([
        "jpg", "jpeg", "png", "lrc", "cue"
    ])

    private let folderURL: URL
    private let debounceInterval: TimeInterval
    private let onPathsChanged: ChangeHandler
    private let queue = DispatchQueue(label: "com.hush.library.fsevents", qos: .utility)

    private var streamRef: FSEventStreamRef?
    private var pendingPaths: Set<String> = []
    private var debounceWorkItem: DispatchWorkItem?
    private var isStopped: Bool = false

    public init(
        folderURL: URL,
        debounceInterval: TimeInterval = 0.60,
        onPathsChanged: @escaping ChangeHandler
    ) {
        self.folderURL = folderURL.standardizedFileURL
        self.debounceInterval = max(0.02, debounceInterval)
        self.onPathsChanged = onPathsChanged
        start()
    }

    deinit {
        stopSynchronouslyIfNeeded()
    }

    public func stop() {
        queue.async { [weak self] in
            self?.teardownOnQueue()
        }
    }

    private func start() {
        let watchedPath = folderURL.path as CFString
        let pathsToWatch = [watchedPath] as CFArray

        let unmanagedSelf = Unmanaged.passUnretained(self)
        var context = FSEventStreamContext(
            version: 0,
            info: unmanagedSelf.toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, clientCallBackInfo, numEvents, eventPaths, eventFlags, _ in
            guard let clientCallBackInfo else { return }
            let watcher = Unmanaged<LibraryFolderWatcher>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
            guard !watcher.isStopped else { return }

            let cfArray = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
            guard let paths = cfArray as? [String] else { return }

            var relevant: [String] = []
            let count = min(numEvents, paths.count)
            for idx in 0..<count {
                let path = paths[idx]
                let flags = eventFlags[idx]
                if watcher.isRelevantEvent(path: path, flags: flags) {
                    relevant.append(URL(fileURLWithPath: path).standardizedFileURL.path)
                }
            }

            if !relevant.isEmpty {
                watcher.enqueueRelevantPaths(relevant)
            }
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
        )

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.15,
            flags
        ) else {
            return
        }

        streamRef = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    private func isRelevantEvent(path: String, flags: FSEventStreamEventFlags) -> Bool {
        let structuralFlags = FSEventStreamEventFlags(
            kFSEventStreamEventFlagMustScanSubDirs
                | kFSEventStreamEventFlagRootChanged
                | kFSEventStreamEventFlagItemIsDir
        )
        if (flags & structuralFlags) != 0 {
            let mutationFlags = FSEventStreamEventFlags(
                kFSEventStreamEventFlagItemCreated
                    | kFSEventStreamEventFlagItemRemoved
                    | kFSEventStreamEventFlagItemRenamed
                    | kFSEventStreamEventFlagMustScanSubDirs
                    | kFSEventStreamEventFlagRootChanged
            )
            if (flags & mutationFlags) != 0 {
                return true
            }
        }

        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent
        if name.hasPrefix(".") {
            return false
        }
        let ext = url.pathExtension.lowercased()
        return Self.watchedExtensions.contains(ext)
    }

    private func enqueueRelevantPaths(_ paths: [String]) {
        guard !isStopped else { return }
        for path in paths {
            pendingPaths.insert(path)
        }

        debounceWorkItem?.cancel()
        let interval = debounceInterval
        let handler = onPathsChanged
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isStopped, !self.pendingPaths.isEmpty else { return }
            let batch = self.pendingPaths
            self.pendingPaths.removeAll()
            Task { @MainActor in
                handler(batch)
            }
        }
        debounceWorkItem = item
        queue.asyncAfter(deadline: .now() + interval, execute: item)
    }

    private func teardownOnQueue() {
        guard !isStopped else { return }
        isStopped = true
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        pendingPaths.removeAll()

        if let stream = streamRef {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            streamRef = nil
        }
    }

    private func stopSynchronouslyIfNeeded() {
        if let stream = streamRef {
            isStopped = true
            debounceWorkItem?.cancel()
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            streamRef = nil
        }
    }
}
