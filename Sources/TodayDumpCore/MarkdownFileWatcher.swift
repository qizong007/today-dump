import Dispatch
import Foundation

/// Watches a directory for external Markdown edits (including atomic temp-file renames from Obsidian).
public final class DirectoryChangeWatcher: @unchecked Sendable {
    private var fileDescriptor: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private let queue = DispatchQueue(label: "com.todaydump.directory-watcher", qos: .utility)

    public init() {}

    deinit {
        stop()
    }

    public func watch(directoryURL: URL, onChange: @escaping @Sendable () -> Void) {
        stop()

        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let fd = open(directoryURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        fileDescriptor = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend, .attrib, .link],
            queue: queue
        )
        source.setEventHandler {
            onChange()
        }
        source.setCancelHandler { [fd] in
            close(fd)
        }
        self.source = source
        source.resume()
    }

    public func stop() {
        source?.cancel()
        source = nil
        fileDescriptor = -1
    }
}
