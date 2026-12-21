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
            return DesktopWindowEntry(id: WindowID(number), boundsAX: bounds)
        }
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
    var stripShadowsEnabled: Bool { config.shadows }
    var motionPhysics: MotionPhysics { config.physics }
    var windowSnapshotInterval: TimeInterval { config.snapshotInterval }
}
