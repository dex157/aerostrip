import CoreGraphics
import Foundation
import ScreenCaptureKit
import StripCore

/// Takes the snapshots of the windows on visible cards. Used on the main thread only.
final class WindowCapture: @unchecked Sendable {
    private(set) var snapshots = WindowSnapshots()
    private var captureTasks: [UUID: Task<Void, Never>] = [:]
    private var timedOutWindow: WindowID?

    /// Asks for the Screen Recording permission. macOS shows its dialog only the first time.
    static func requestAccess() {
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
    }

    /// Cancels captures in flight, so that none of them is published, and keeps the images already taken.
    func pause() {
        for (request, task) in captureTasks {
            task.cancel()
            snapshots.finish(request)
        }
        captureTasks.removeAll()
        timedOutWindow = nil
    }

    func prune(keeping windows: [AeroWindow]) { snapshots.prune(keeping: windows) }

    func update(_ stages: [StripRenderStage], periodic: Bool, onImage: @escaping (WindowID, WindowSnapshots) -> Void) {
        let request = UUID()
        let targets = snapshots.begin(request, stages: stages, periodic: periodic)
        guard !targets.isEmpty else { return }
        guard CGPreflightScreenCaptureAccess() else { snapshots.finish(request); return }

        var capturingWindow: WindowID?
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, let task = self.captureTasks.removeValue(forKey: request) else { return }
            if let id = capturingWindow, self.snapshots.pending(id, for: request) { self.timedOutWindow = id }
            self.snapshots.finish(request)
            task.cancel()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + min(Double(targets.count) * 0.2, 2.5), execute: deadline)
        captureTasks[request] = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            var written = 0
            defer {
                deadline.cancel()
                self.captureTasks.removeValue(forKey: request)
                self.snapshots.finish(request)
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
                guard self.snapshots.pending(target.id, for: request), let window = byID[target.id],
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
                      self.snapshots.pending(target.id, for: request),
                      let bitmap = await WindowSnapshotBitmap.copy(image, nominalSize: size),
                      CGPreflightScreenCaptureAccess() else { continue }
                let snapshot = WindowSnapshot(image: bitmap, windowSize: window.frame.size)
                if self.snapshots.publish(snapshot, for: target.id, request: request) {
                    written += 1
                    onImage(target.id, self.snapshots)
                }
            }
            if !Task.isCancelled, targets.contains(where: { $0.id == self.timedOutWindow }) { self.timedOutWindow = nil }
        }
    }

    deinit {
        for task in captureTasks.values { task.cancel() }
    }
}
