import AppKit
import CoreText
import ObjectiveC
import QuartzCore
import ScreenCaptureKit
import StripCore
import simd

/// Shared cache of window snapshots for the strip.
final class WindowSnapshotStore {
    private var images: [WindowID: WindowSnapshot] = [:]

    func image(for id: WindowID) -> CGImage? { images[id]?.image }
    /// A strip card tolerates a few points of difference; a stretched layout shows the silhouette instead.
    func thumbnailImage(for id: WindowID, matching size: CGSize) -> CGImage? { images[id]?.thumbnailImage(matching: size) }
    func setImage(_ snapshot: WindowSnapshot, for id: WindowID) { images[id] = snapshot }
    func prune(keeping alive: Set<WindowID>) {
        images = images.filter { alive.contains($0.key) }
    }
}

/// Captures snapshots through ScreenCaptureKit for the shared `WindowSnapshotStore`.
final class MacOSWindowCapture: @unchecked Sendable {
    private let store: WindowSnapshotStore
    var canCaptureWindowPreviews: Bool {
        CGPreflightScreenCaptureAccess()
    }
    private var windowCaptures: [UUID: (Set<WindowID>) -> Void] = [:]
    private var captureTasks: [UUID: Task<Void, Never>] = [:]
    private var timedOutWindow: WindowID?

    init(store: WindowSnapshotStore) {
        self.store = store
    }

    func hasSnapshot(for id: WindowID) -> Bool { store.image(for: id) != nil }
    func pruneSnapshots(keeping alive: Set<WindowID>) { store.prune(keeping: alive) }

    func captureWindows(
        _ targets: [WindowCaptureTarget],
        shouldPublish: @escaping (WindowID, CGSize) -> Bool,
        completion: @escaping (Set<WindowID>) -> Void
    ) {
        guard !targets.isEmpty, canCaptureWindowPreviews else { completion([]); return }
        let requestID = UUID()
        var captured: [WindowID: WindowSnapshot] = [:]
        var capturingWindow: WindowID?
        let finish = { [weak self] in
            guard let self, let notify = self.windowCaptures.removeValue(forKey: requestID) else { return }
            guard self.canCaptureWindowPreviews else { notify([]); return }
            var published: Set<WindowID> = []
            for (id, snapshot) in captured where shouldPublish(id, snapshot.windowSize) {
                self.store.setImage(snapshot, for: id)
                published.insert(id)
            }
            notify(published)
        }
        // Commit the available images and release the windows if ScreenCaptureKit stalls.
        let deadline = DispatchWorkItem { [weak self] in
            // A stall before any window (SCShareableContent) keeps the earlier stalled window.
            if let capturingWindow { self?.timedOutWindow = capturingWindow }
            finish()
        }
        windowCaptures[requestID] = { [weak self] ids in
            deadline.cancel()
            self?.captureTasks.removeValue(forKey: requestID)?.cancel()
            captured.removeAll()
            Log.debug("preview", "Strip window snapshots: \(ids.count) of \(targets.count)")
            completion(ids)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + min(Double(targets.count) * 0.2, 2.5), execute: deadline)
        captureTasks[requestID] = Task { @MainActor [weak self] in
            guard let self else { return }
            func mayContinue() -> Bool {
                guard self.windowCaptures[requestID] != nil else { return false }
                guard self.canCaptureWindowPreviews else {
                    self.windowCaptures.removeValue(forKey: requestID)?([])
                    return false
                }
                return true
            }
            guard mayContinue() else { return }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) else {
                if let completion = self.windowCaptures.removeValue(forKey: requestID) {
                    Log.warn("strip-proto", "ScreenCaptureKit unavailable — no Screen Recording permission?")
                    completion([])
                }
                return
            }
            guard self.windowCaptures[requestID] != nil else { return }
            let byID = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
            // Resume after a stalled window so it cannot consume the next deadline as well.
            let start = targets.firstIndex { $0.id == self.timedOutWindow }.map { $0 + 1 } ?? 0
            for index in targets.indices {
                guard self.windowCaptures[requestID] != nil else { return }
                let target = targets[(start + index) % targets.count]
                guard let window = byID[target.id], target.size.width >= 1, target.size.height >= 1,
                      WindowSnapshot.matches(window.frame.size, target.size) else { continue }
                let sourceSize = window.frame.size
                capturingWindow = target.id
                let filter = SCContentFilter(desktopIndependentWindow: window)
                let scale = max(1, CGFloat(filter.pointPixelScale))
                let config = SCStreamConfiguration()
                config.width = max(1, Int((target.size.width * scale).rounded()))
                config.height = max(1, Int((target.size.height * scale).rounded()))
                config.scalesToFit = true
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                config.ignoreGlobalClipSingleWindow = true
                // The request is alive, capture is allowed, and the window still has its owner and captured size.
                @MainActor func mayPublish() -> Bool {
                    mayContinue() && shouldPublish(target.id, sourceSize)
                }
                @MainActor func snapshot() async -> CGImage? {
                    guard mayPublish() else { return nil }
                    // The window may have resized during the capture: the frame then shows another geometry.
                    guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
                          mayPublish() else { return nil }
                    // Pixel analysis runs off the main actor.
                    let bitmap = await WindowSnapshotBitmap.copy(image, nominalSize: target.size)
                    return mayPublish() ? bitmap : nil
                }

                if let image = await snapshot(), self.windowCaptures[requestID] != nil {
                    captured[target.id] = WindowSnapshot(image: image, windowSize: sourceSize)
                }
            }
            if self.windowCaptures[requestID] != nil {
                // Only a request that got past the stalled window clears it; another branch's timeout stays.
                if targets.contains(where: { $0.id == self.timedOutWindow }) { self.timedOutWindow = nil }
                finish()
            }
        }
    }

    deinit {
        for task in captureTasks.values { task.cancel() }
    }
}
