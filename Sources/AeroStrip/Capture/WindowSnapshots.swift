import CoreGraphics
import Foundation
import StripCore

/// Only windows on visible cards participate in capture. Keep their last good image while focused.
struct WindowSnapshots {
    private var images: [WindowID: (pid: ProcessID, snapshot: WindowSnapshot)] = [:]
    private var visible: [WindowID: (key: String, pid: ProcessID, size: CGSize, request: UUID?)] = [:]

    func thumbnailImage(for id: WindowID, matching size: CGSize) -> CGImage? {
        images[id]?.snapshot.thumbnailImage(matching: size)
    }

    mutating func prune(keeping windows: [AeroWindow]) {
        let owners = Dictionary(windows.map { ($0.id, $0.pid) }, uniquingKeysWith: { first, _ in first })
        images = images.filter { owners[$0.key] == $0.value.pid }
    }

    /// Entering the strip always needs a new frame, even when the previous image is usable.
    /// A timer tick refreshes settled cards without restarting an in-flight capture.
    mutating func begin(_ request: UUID, stages: [StripRenderStage], periodic: Bool) -> [StripRenderWindow] {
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

    mutating func publish(_ snapshot: WindowSnapshot, for id: WindowID, request: UUID) -> Bool {
        guard let target = visible[id], target.request == request else { return false }
        images[id] = (target.pid, snapshot)
        visible[id]?.request = nil
        return true
    }

    /// Failed or timed out windows can retry on the next refresh, without losing the cached image.
    mutating func finish(_ request: UUID) {
        visible = visible.filter { $0.value.request != request }
    }
}
