import CoreGraphics

/// A window to draw on a card.
package struct StripRenderWindow: Equatable, Sendable {
    package let id: WindowID
    package let pid: ProcessID
    /// Where the window is in its workspace, or will be once AeroSpace lays the workspace out.
    package let frameAX: CGRect
    /// The size of the window now. A window moved to a hidden workspace keeps its old size until the workspace is shown.
    package let windowSize: CGSize

    /// Without `windowSize` the window has the size of its frame.
    package init(id: WindowID, pid: ProcessID, frameAX: CGRect, windowSize: CGSize? = nil) {
        self.id = id
        self.pid = pid
        self.frameAX = frameAX
        self.windowSize = windowSize ?? frameAX.size
    }
}

/// A workspace to draw as a card. The key is also the card's label.
package struct StripRenderStage: Equatable, Sendable {
    package let key: String
    /// In draw order, with the topmost last.
    package let windows: [StripRenderWindow]

    package init(key: String, windows: [StripRenderWindow]) {
        self.key = key
        self.windows = windows
    }
}
