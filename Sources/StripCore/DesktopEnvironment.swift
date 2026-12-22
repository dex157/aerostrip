import CoreGraphics
import Foundation

public typealias WindowID = UInt32
public typealias ProcessID = Int32

/// Shared conversion between AppKit coordinates (Y up) and Accessibility/CGWindowList coordinates (Y down).
public struct ScreenCoordinateSpace: Equatable, Sendable {
    public let primaryHeight: CGFloat

    public init(primaryHeight: CGFloat) {
        self.primaryHeight = primaryHeight
    }

    public func toAX(_ appKitRect: CGRect) -> CGRect {
        CGRect(x: appKitRect.minX, y: primaryHeight - appKitRect.maxY, width: appKitRect.width, height: appKitRect.height)
    }

    public func toAppKit(_ axRect: CGRect) -> CGRect {
        CGRect(x: axRect.minX, y: primaryHeight - axRect.maxY, width: axRect.width, height: axRect.height)
    }

    public func toAX(_ appKitPoint: CGPoint) -> CGPoint {
        CGPoint(x: appKitPoint.x, y: primaryHeight - appKitPoint.y)
    }
}

public struct DisplayInfo: Equatable, Sendable {
    public let id: String
    public let name: String
    public let frameAX: CGRect
    public let visibleFrameAX: CGRect
    public let backingScaleFactor: CGFloat
    public let isPrimary: Bool

    public init(
        id: String? = nil,
        name: String = "Display",
        frameAX: CGRect,
        visibleFrameAX: CGRect,
        backingScaleFactor: CGFloat = 2,
        isPrimary: Bool = false
    ) {
        self.id = id ?? "\(Int(frameAX.minX)),\(Int(frameAX.minY))"
        self.name = name
        self.frameAX = frameAX
        self.visibleFrameAX = visibleFrameAX
        self.backingScaleFactor = backingScaleFactor
        self.isPrimary = isPrimary
    }
}

public struct DesktopWindowEntry: Equatable, Sendable {
    public let id: WindowID
    public let boundsAX: CGRect
    /// False for windows on a Space that is not showing.
    public let isOnScreen: Bool

    public init(id: WindowID, boundsAX: CGRect, isOnScreen: Bool = true) {
        self.id = id
        self.boundsAX = boundsAX
        self.isOnScreen = isOnScreen
    }
}
