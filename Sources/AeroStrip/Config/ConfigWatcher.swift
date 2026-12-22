import Foundation

/// Calls back on the main queue whenever the config file is saved: written in place, or replaced by an editor
/// that writes a new file and renames it over the old one.
final class ConfigWatcher {
    private var directory: DispatchSourceFileSystemObject?
    private var file: DispatchSourceFileSystemObject?
    private var pending = false
    private let url: URL
    private let onChange: () -> Void

    init(file url: URL, onChange: @escaping () -> Void) {
        self.url = url
        self.onChange = onChange
        directory = Self.source(url.deletingLastPathComponent().path, [.write]) { [weak self] in self?.changed() }
        watchFile()
    }

    deinit {
        directory?.cancel()
        file?.cancel()
    }

    private func watchFile() {
        file?.cancel()
        file = Self.source(url.path, [.write, .extend, .rename, .delete]) { [weak self] in self?.changed() }
    }

    private func changed() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            self.pending = false
            // A replaced file is a new inode: watch the new one.
            self.watchFile()
            self.onChange()
        }
    }

    private static func source(_ path: String, _ mask: DispatchSource.FileSystemEvent,
                               handler: @escaping () -> Void) -> DispatchSourceFileSystemObject? {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: mask, queue: .main)
        source.setEventHandler(handler: handler)
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }
}
