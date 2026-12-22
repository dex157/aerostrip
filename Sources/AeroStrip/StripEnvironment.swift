import AppKit
import StripCore

/// The pointer position the strip's mouse handling reads.
protocol StripEnvironment: AnyObject {
    func mouseLocation() -> CGPoint
}

final class MacOSStripEnvironment: StripEnvironment {
    var coordinates: ScreenCoordinateSpace {
        ScreenCoordinateSpace(primaryHeight: NSScreen.screens.first?.frame.height ?? 0)
    }

    func primaryDisplay() -> DisplayInfo? {
        guard let screen = NSScreen.screens.first else { return nil }
        let space = coordinates
        let frameAX = space.toAX(screen.frame)
        return DisplayInfo(
            id: "\(Int(frameAX.minX)),\(Int(frameAX.minY))",
            name: screen.localizedName,
            frameAX: frameAX,
            visibleFrameAX: space.toAX(screen.visibleFrame),
            backingScaleFactor: screen.backingScaleFactor,
            isPrimary: true
        )
    }

    func mouseLocation() -> CGPoint { coordinates.toAX(NSEvent.mouseLocation) }

    /// Every layer-0 window WindowServer has, front to back. AeroSpace keeps hidden windows on screen in a
    /// corner, so they are listed too.
    static func windowList() -> [DesktopWindowEntry] {
        guard let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return info.compactMap { entry in
            guard let number = entry[kCGWindowNumber as String] as? Int,
                  entry[kCGWindowOwnerPID as String] is Int,
                  let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else { return nil }
            return DesktopWindowEntry(id: WindowID(number), boundsAX: bounds,
                                      isOnScreen: entry[kCGWindowIsOnscreen as String] as? Bool ?? false)
        }
    }
}

/// Whether `screen` is showing a macOS full-screen Space. AeroSpace's own `fullscreen` command does not count:
/// it only resizes the window inside its workspace.
func showsNativeFullScreen(on screen: CGRect, windows: [AeroWindow], entries: [DesktopWindowEntry]) -> Bool {
    let fullScreen = Set(windows.filter(\.isNativeFullScreen).map(\.id))
    return entries.contains {
        fullScreen.contains($0.id) && $0.isOnScreen && screen.contains(CGPoint(x: $0.boundsAX.midX, y: $0.boundsAX.midY))
    }
}

/// WindowServer reports the hiding corner for inactive workspaces. Keep the last on-screen
/// geometry and use the parent layout only until the workspace has been seen.
struct WorkspaceLayout {
    var accordionPadding: CGFloat = 30
    var focused: [String: WindowID] = [:]
    private var seen: [WindowID: (window: AeroWindow, frame: CGRect, z: Int)] = [:]
    private var bounds: [WindowID: CGRect] = [:]

    mutating func record(_ windows: [AeroWindow], entries: [DesktopWindowEntry], current: String?, screens: [CGRect]) {
        let byID = Dictionary(windows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        seen = seen.filter { byID[$0.key] == $0.value.window }
        focused = focused.filter { byID[$0.value]?.workspace == $0.key }
        bounds.removeAll(keepingCapacity: true)
        for (z, entry) in entries.enumerated() {
            guard let window = byID[entry.id] else { continue }
            let frame = entry.boundsAX
            bounds[entry.id] = frame
            guard window.workspace == current, frame.width > 1, frame.height > 1 else { continue }
            let shown = screens.reduce(CGFloat.zero) { sum, screen in
                let part = screen.intersection(frame)
                return part.isNull ? sum : sum + part.width * part.height
            }
            if shown >= frame.width * frame.height * 0.6 { seen[entry.id] = (window, frame, z) }
        }
    }

    func windows(_ group: [AeroWindow], at origin: CGPoint) -> [StripRenderWindow] {
        guard let key = group.first?.workspace else { return [] }
        let front = focused[key]
        var cursor = origin
        let anchor = group.compactMap { seen[$0.id]?.frame }.reduce(CGRect.null) { $0.union($1) }
        let base = anchor.isNull ? origin : anchor.origin
        let result: [StripRenderWindow] = group.compactMap { window in
            let saved = seen[window.id]?.frame
            guard let size = saved?.size ?? bounds[window.id]?.size, size.width > 1, size.height > 1 else { return nil }
            var point = cursor
            switch window.layout {
            case "v_accordion", "h_accordion":
                if saved == nil {
                    // list-windows exposes the parent layout but not the tree order.
                    let stack = group.filter { $0.layout == window.layout }.map(\.id)
                    let inset = accordionInset(window.id, in: stack, front: front)
                    point = base
                    if window.layout == "v_accordion" { point.y += inset } else { point.x += inset }
                }
            case "floating": point = base
            case "v_tiles": cursor.y += size.height
            default: cursor.x += size.width
            }
            return StripRenderWindow(id: window.id, pid: window.pid, frameAX: saved ?? CGRect(origin: point, size: size))
        }
        // Draw the focused window last even if WindowServer still reports the old order.
        func depth(_ window: StripRenderWindow) -> Int {
            if front == window.id { return -1 }
            return seen[window.id]?.z ?? Int.max
        }
        return result.sorted { depth($0) > depth($1) }
    }

    private func accordionInset(_ id: WindowID, in stack: [WindowID], front: WindowID?) -> CGFloat {
        guard let index = stack.firstIndex(of: id), index > 0 else { return 0 }
        if index == stack.count - 1 { return accordionPadding }
        let active = front.flatMap { stack.firstIndex(of: $0) } ?? stack.count - 1
        if index == active - 1 { return 0 }
        if index == active + 1 { return 2 * accordionPadding }
        return accordionPadding
    }
}

/// Fixed strip settings: defaults except the edge, which follows AeroSpace's reserved gap.
final class AeroStripSettings: WorkspaceSettingsProvider {
    /// Read from `~/.config/aerostrip/aerostrip.toml`; replaced on every save of the file.
    var config = AeroStripConfig.load()

    var stripEdge: StageStrip.Edge { config.edge }
    /// Base width; the panel follows the card size and perspective.
    var stripWidth: CGFloat { 150 }
    var stripPreviewMetrics: StripMetrics { config.metrics }
    var stripAnimationsEnabled: Bool { config.animations }
    var motionPhysics: MotionPhysics { config.physics }
    var windowSnapshotInterval: TimeInterval { config.snapshotInterval }
}
