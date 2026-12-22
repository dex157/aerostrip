import Foundation

/// Keeps window positions between launches in `~/Library/Caches`. Losing the file only brings back guessed positions.
final class WorkspaceLayoutCache {
    private let url: URL
    private let queue = DispatchQueue(label: "io.github.dex157.aerostrip.layout-cache", qos: .utility)
    private var last = WorkspaceLayout.Saved()

    static var standard: WorkspaceLayoutCache {
        WorkspaceLayoutCache(directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("io.github.dex157.aerostrip"))
    }

    init(directory: URL) {
        url = directory.appendingPathComponent("layout.json")
    }

    /// What the file holds after the writes requested so far.
    func load() -> WorkspaceLayout.Saved {
        let data = queue.sync { try? Data(contentsOf: url) }
        last = data.flatMap { try? JSONDecoder().decode(WorkspaceLayout.Saved.self, from: $0) } ?? WorkspaceLayout.Saved()
        return last
    }

    /// Writes in the background, and only when something changed.
    func save(_ saved: WorkspaceLayout.Saved) {
        guard saved != last else { return }
        last = saved
        queue.async { [url] in
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(saved).write(to: url, options: .atomic)
            } catch {
                Log.warn("layout", "cannot save \(url.path): \(error.localizedDescription)")
            }
        }
    }
}
