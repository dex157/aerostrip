import CoreGraphics

package typealias WindowID = UInt32
package typealias ProcessID = Int32

/// Shared conversion between AppKit coordinates (Y up) and Accessibility/CGWindowList coordinates (Y down).
package struct ScreenCoordinateSpace: Equatable, Sendable {
    package let primaryHeight: CGFloat

    package init(primaryHeight: CGFloat) {
        self.primaryHeight = primaryHeight
    }

    package func toAX(_ appKitRect: CGRect) -> CGRect { flipped(appKitRect) }

    func toAppKit(_ axRect: CGRect) -> CGRect { flipped(axRect) }

    private func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// A window as WindowServer reports it.
package struct DesktopWindowEntry: Equatable, Sendable {
    package let id: WindowID
    package let boundsAX: CGRect
    /// False for windows on a Space that is not showing.
    package let isOnScreen: Bool

    package init(id: WindowID, boundsAX: CGRect, isOnScreen: Bool = true) {
        self.id = id
        self.boundsAX = boundsAX
        self.isOnScreen = isOnScreen
    }
}
