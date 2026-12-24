import ApplicationServices
import StripCore

/// A hidden window to give the size that AeroSpace will give it once its workspace is shown. The app then draws itself at
/// that size, and its snapshot is real.
struct WindowResize: Equatable {
    let id: WindowID
    let pid: ProcessID
    /// Where AeroSpace has parked the window.
    let parkedAX: CGRect
    let size: CGSize

    /// Resizes the window if it is still parked. Without the Accessibility permission nothing happens. An app can take a while
    /// to answer, so do not call this on the main queue.
    func apply() {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        guard let windows = app.value(kAXWindowsAttribute) as? [AXUIElement],
              let index = indexOfWindow(at: parkedAX, in: windows.map(\.frameAX)) else {
            Log.debug("resize", "window \(id) not found, or not the only one there")
            return
        }
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        let error = AXUIElementSetAttributeValue(windows[index], kAXSizeAttribute as CFString, value)
        Log.debug("resize", "window \(id) to \(size.width)×\(size.height): \(error == .success ? "done" : "error \(error.rawValue)")")
    }
}

/// Accessibility has no public window number, so a window is known by its frame. Nil when none or several have it.
func indexOfWindow(at frame: CGRect, in frames: [CGRect?]) -> Int? {
    let matches = frames.indices.filter { index in
        frames[index].map {
            abs($0.minX - frame.minX) <= 1 && abs($0.minY - frame.minY) <= 1
                && abs($0.width - frame.width) <= 1 && abs($0.height - frame.height) <= 1
        } ?? false
    }
    return matches.count == 1 ? matches[0] : nil
}
