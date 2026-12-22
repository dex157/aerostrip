import CoreGraphics

/// A window to draw on a card.
package struct StripRenderWindow: Equatable, Sendable {
    package let id: WindowID
    package let pid: ProcessID
    package let frameAX: CGRect

    package init(id: WindowID, pid: ProcessID, frameAX: CGRect) {
        self.id = id
        self.pid = pid
        self.frameAX = frameAX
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
