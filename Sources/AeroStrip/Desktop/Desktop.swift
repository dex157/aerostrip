import AppKit
import StripCore

/// The display the strip sits on.
struct Display {
    let frameAX: CGRect
    /// Without the menu bar and the Dock.
    let visibleFrameAX: CGRect
    let coordinates: ScreenCoordinateSpace
}

/// What macOS knows about screens and windows.
enum Desktop {
    static func primaryDisplay() -> Display? {
        guard let screen = NSScreen.screens.first else { return nil }
        let space = ScreenCoordinateSpace(primaryHeight: screen.frame.height)
        return Display(frameAX: space.toAX(screen.frame), visibleFrameAX: space.toAX(screen.visibleFrame), coordinates: space)
    }

    /// The frames of all screens in AX coordinates.
    static func screenFrames() -> [CGRect] {
        let screens = NSScreen.screens.map(\.frame)
        let space = ScreenCoordinateSpace(primaryHeight: screens.first?.height ?? 0)
        return screens.map { space.toAX($0) }
    }

    /// Every layer-0 window WindowServer has, front to back. AeroSpace keeps hidden windows on screen in a
    /// corner, so they are listed too.
    static func windowList() -> [DesktopWindowEntry] { entries([.optionAll, .excludeDesktopElements]) }

    /// The layer-0 windows on the Spaces that are showing, front to back.
    static func windowsOnScreen() -> [DesktopWindowEntry] { entries([.optionOnScreenOnly, .excludeDesktopElements]) }

    /// One window, which is much faster to read than a list. Nil when it is gone.
    static func window(_ id: WindowID) -> DesktopWindowEntry? { entries(.optionIncludingWindow, relativeTo: id).first }

    private static func entries(_ options: CGWindowListOption, relativeTo window: WindowID = kCGNullWindowID) -> [DesktopWindowEntry] {
        guard let info = CGWindowListCopyWindowInfo(options, window) as? [[String: Any]] else { return [] }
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
    let fullScreen = Set(windows.filter { $0.layout == .nativeFullScreen }.map(\.id))
    return entries.contains {
        fullScreen.contains($0.id) && $0.isOnScreen && screen.contains(CGPoint(x: $0.boundsAX.midX, y: $0.boundsAX.midY))
    }
}
