import AppKit
import ScreenCaptureKit
import StripCore

/// Only windows on visible cards participate in capture. Keep their last good image while focused.
final class WindowSnapshotStore {
    private var images: [WindowID: (pid: ProcessID, snapshot: WindowSnapshot)] = [:]
    private var visible: [WindowID: (key: String, pid: ProcessID, size: CGSize, request: UUID?)] = [:]

    func thumbnailImage(for id: WindowID, matching size: CGSize) -> CGImage? {
        images[id]?.snapshot.thumbnailImage(matching: size)
    }

    func clear() {
        visible.removeAll()
        images.removeAll()
    }

    func prune(keeping windows: [AeroWindow]) {
        let owners = Dictionary(windows.map { ($0.id, $0.pid) }, uniquingKeysWith: { first, _ in first })
        images = images.filter { owners[$0.key] == $0.value.pid }
    }

    /// Entering the strip always needs a new frame, even when the previous image is usable.
    /// A timer tick refreshes settled cards without restarting an in-flight capture.
    func begin(_ request: UUID, stages: [StripRenderStage], periodic: Bool) -> [StripRenderWindow] {
        let previous = visible
        visible.removeAll(keepingCapacity: true)
        var targets: [StripRenderWindow] = []
        for stage in stages {
            for window in stage.windows.reversed() {
                let size = window.frameAX.size
                if let old = previous[window.id], old.key == stage.key, old.pid == window.pid,
                   old.size == size, !periodic || old.request != nil {
                    visible[window.id] = old
                } else {
                    visible[window.id] = (stage.key, window.pid, size, request)
                    targets.append(window)
                }
            }
        }
        return targets
    }

    func pending(_ id: WindowID, for request: UUID) -> Bool { visible[id]?.request == request }

    func publish(_ snapshot: WindowSnapshot, for id: WindowID, request: UUID) -> Bool {
        guard let target = visible[id], target.request == request else { return false }
        images[id] = (target.pid, snapshot)
        visible[id]?.request = nil
        return true
    }

    /// Failed or timed out windows can retry on the next refresh, without losing the cached image.
    func finish(_ request: UUID) {
        visible = visible.filter { $0.value.request != request }
    }
}

final class MacOSWindowCapture: @unchecked Sendable {
    private let store: WindowSnapshotStore
    private var captureTasks: [UUID: Task<Void, Never>] = [:]
    private var timedOutWindow: WindowID?

    init(store: WindowSnapshotStore) {
        self.store = store
    }

    /// Asks for the Screen Recording permission. macOS shows its dialog only the first time.
    static func requestAccess() {
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
    }

    /// Cancels captures in flight and keeps the images already taken.
    func pause() {
        for (request, task) in captureTasks {
            task.cancel()
            store.finish(request)
        }
        captureTasks.removeAll()
        timedOutWindow = nil
    }

    func stop() {
        pause()
        // A screenshot already in flight must not be published after capture is disabled.
        store.clear()
    }

    func update(_ stages: [StripRenderStage], periodic: Bool, onImage: @escaping (WindowID) -> Void) {
        let request = UUID()
        let targets = store.begin(request, stages: stages, periodic: periodic)
        guard !targets.isEmpty else { return }
        guard CGPreflightScreenCaptureAccess() else { store.finish(request); return }

        var capturingWindow: WindowID?
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, let task = self.captureTasks.removeValue(forKey: request) else { return }
            if let id = capturingWindow, self.store.pending(id, for: request) { self.timedOutWindow = id }
            self.store.finish(request)
            task.cancel()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + min(Double(targets.count) * 0.2, 2.5), execute: deadline)
        captureTasks[request] = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            var written = 0
            defer {
                deadline.cancel()
                self.captureTasks.removeValue(forKey: request)
                self.store.finish(request)
                Log.debug("preview", "Strip window snapshots: \(written) of \(targets.count)")
            }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) else {
                Log.warn("preview", "ScreenCaptureKit unavailable")
                return
            }
            let byID = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
            // Resume after a stalled window so it cannot consume the next deadline as well.
            let start = targets.firstIndex { $0.id == self.timedOutWindow }.map { $0 + 1 } ?? 0
            for index in targets.indices {
                guard !Task.isCancelled, CGPreflightScreenCaptureAccess() else { return }
                let target = targets[(start + index) % targets.count]
                let size = target.frameAX.size
                guard self.store.pending(target.id, for: request), let window = byID[target.id],
                      window.owningApplication?.processID == target.pid,
                      WindowSnapshot.matches(window.frame.size, size) else { continue }
                capturingWindow = target.id
                let filter = SCContentFilter(desktopIndependentWindow: window)
                let scale = max(1, CGFloat(filter.pointPixelScale))
                let config = SCStreamConfiguration()
                config.width = max(1, Int((size.width * scale).rounded()))
                config.height = max(1, Int((size.height * scale).rounded()))
                config.scalesToFit = true
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                config.ignoreGlobalClipSingleWindow = true
                guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
                      self.store.pending(target.id, for: request),
                      let bitmap = await WindowSnapshotBitmap.copy(image, nominalSize: size),
                      CGPreflightScreenCaptureAccess() else { continue }
                let snapshot = WindowSnapshot(image: bitmap, windowSize: window.frame.size)
                if self.store.publish(snapshot, for: target.id, request: request) {
                    written += 1
                    onImage(target.id)
                }
            }
            if !Task.isCancelled, targets.contains(where: { $0.id == self.timedOutWindow }) { self.timedOutWindow = nil }
        }
    }

    deinit {
        for task in captureTasks.values { task.cancel() }
    }
}
