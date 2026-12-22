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

/// Top left corners for tiles whose positions are unknown, relative to the workspace. AeroSpace reports each
/// window's size and parent layout but not the order, so equal-width windows of a nested column (or equal-height
/// ones of a nested row) are stacked while they fit in `available`, and the rest follow the root layout.
func packedOrigins(_ windows: [(layout: String, size: CGSize)], root: String, available: CGSize) -> [CGPoint] {
    let horizontal = root.hasPrefix("h_")
    let nested = horizontal ? "v_tiles" : "h_tiles"
    func along(_ size: CGSize) -> CGFloat { horizontal ? size.width : size.height }
    func across(_ size: CGSize) -> CGFloat { horizontal ? size.height : size.width }
    let limit = windows.reduce(across(available)) { max($0, across($1.size)) } + 2
    var cursor: CGFloat = 0
    var stacks: [(start: CGFloat, size: CGFloat, filled: CGFloat)] = []
    return windows.map { window in
        let size = along(window.size), length = across(window.size)
        var start = cursor, offset: CGFloat = 0
        if window.layout == nested, let i = stacks.firstIndex(where: { abs($0.size - size) <= 2 && $0.filled + length <= limit }) {
            (start, offset) = (stacks[i].start, stacks[i].filled)
            stacks[i].filled += length
        } else {
            if window.layout == nested { stacks.append((start, size, length)) }
            cursor += size
        }
        return horizontal ? CGPoint(x: start, y: offset) : CGPoint(x: offset, y: start)
    }
}

/// WindowServer reports the hiding corner for inactive workspaces. Keep the last on-screen
/// geometry, also across restarts, and guess from the layout only until the workspace has been seen.
struct WorkspaceLayout {
    /// What a restarted app needs to draw hidden workspaces as they were.
    struct Saved: Codable, Equatable {
        struct Entry: Codable, Equatable {
            let window: AeroWindow
            let frame: CGRect
            let z: Int
        }
        var entries: [Entry] = []
        var focused: [String: WindowID] = [:]
    }

    var saved: Saved {
        Saved(entries: seen.values.map { Saved.Entry(window: $0.window, frame: $0.frame, z: $0.z) }.sorted { $0.window.id < $1.window.id },
              focused: focused)
    }

    init(restoring saved: Saved = Saved()) {
        seen = Dictionary(saved.entries.map { ($0.window.id, ($0.window, $0.frame, $0.z)) }, uniquingKeysWith: { first, _ in first })
        focused = saved.focused
        unverified = Set(seen.keys)
    }


    var accordionPadding: CGFloat = 30
    var focused: [String: WindowID] = [:]
    private var seen: [WindowID: (window: AeroWindow, frame: CGRect, z: Int)] = [:]
    private var bounds: [WindowID: CGRect] = [:]
    /// Restored windows that may have been resized while AeroStrip was not running.
    private var unverified: Set<WindowID>

    mutating func record(_ windows: [AeroWindow], entries: [DesktopWindowEntry], current: String?, screens: [CGRect]) {
        let byID = Dictionary(windows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        seen = seen.filter { byID[$0.key] == $0.value.window }
        focused = focused.filter { byID[$0.value]?.workspace == $0.key }
        bounds.removeAll(keepingCapacity: true)
        for (z, entry) in entries.enumerated() {
            guard let window = byID[entry.id] else { continue }
            let frame = entry.boundsAX
            bounds[entry.id] = frame
            if unverified.remove(entry.id) != nil, let old = seen[entry.id]?.frame.size,
               abs(old.width - frame.width) > 2 || abs(old.height - frame.height) > 2 {
                seen[entry.id] = nil
            }
            guard window.workspace == current, frame.width > 1, frame.height > 1 else { continue }
            let shown = screens.reduce(CGFloat.zero) { sum, screen in
                let part = screen.intersection(frame)
                return part.isNull ? sum : sum + part.width * part.height
            }
            if shown >= frame.width * frame.height * 0.6 { seen[entry.id] = (window, frame, z) }
        }
    }

    func windows(_ group: [AeroWindow], in screen: CGRect) -> [StripRenderWindow] {
        guard let key = group.first?.workspace else { return [] }
        let front = focused[key]
        let anchor = group.compactMap { seen[$0.id]?.frame }.reduce(CGRect.null) { $0.union($1) }
        let base = anchor.isNull ? screen.origin : anchor.origin
        let unseen = group.filter { seen[$0.id] == nil && $0.layout.hasSuffix("_tiles") && bounds[$0.id] != nil }
        let root = group.lazy.compactMap(\.rootLayout).first ?? unseen.first?.layout ?? "h_tiles"
        let packed = packedOrigins(unseen.map { ($0.layout, bounds[$0.id]?.size ?? .zero) }, root: root, available: screen.size)
        // Tiles opened since the workspace was last seen go after the known ones.
        let start = anchor.isNull ? base : root.hasPrefix("h_") ? CGPoint(x: anchor.maxX, y: base.y) : CGPoint(x: base.x, y: anchor.maxY)
        let guessed = Dictionary(uniqueKeysWithValues: zip(unseen, packed).map {
            ($0.id, CGPoint(x: start.x + $1.x, y: start.y + $1.y))
        })
        let result: [StripRenderWindow] = group.compactMap { window in
            let saved = seen[window.id]?.frame
            guard let size = saved?.size ?? bounds[window.id]?.size, size.width > 1, size.height > 1 else { return nil }
            var point = guessed[window.id] ?? base
            if saved == nil, window.layout.hasSuffix("_accordion") {
                let stack = group.filter { $0.layout == window.layout }.map(\.id)
                let inset = accordionInset(window.id, in: stack, front: front)
                if window.layout == "v_accordion" { point.y += inset } else { point.x += inset }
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
