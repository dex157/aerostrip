import Foundation

/// Keeps window positions between launches in `~/Library/Caches`. Losing the file only brings back guessed positions.
final class WorkspaceLayoutCache {
    private let url: URL
    private let queue = DispatchQueue(label: "io.github.dex157.aerostrip.layout-cache", qos: .utility)
    private var last = WorkspaceLayout.Saved()

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("io.github.dex157.aerostrip")) {
        url = directory.appendingPathComponent("layout.json")
    }

    func load() -> WorkspaceLayout.Saved {
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(WorkspaceLayout.Saved.self, from: data) else { return last }
        last = saved
        return saved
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

    /// Waits for pending writes.
    func flush() { queue.sync {} }
}
