import Foundation

/// Lightweight directory watcher using `DispatchSource` to reload Tome files edited outside Engram.
final class DirectoryWatcher {
    private let fd: Int32
    private let source: DispatchSourceFileSystemObject
    private var debounceWork: DispatchWorkItem?

    init?(url: URL, onChange: @escaping @MainActor () -> Void) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        self.fd = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .attrib],
            queue: .main
        )
        self.source = source
        source.setEventHandler { [weak self] in
            self?.debounceWork?.cancel()
            let work = DispatchWorkItem {
                MainActor.assumeIsolated { onChange() }
            }
            self?.debounceWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
    }

    deinit {
        debounceWork?.cancel()
        source.cancel()
    }
}
