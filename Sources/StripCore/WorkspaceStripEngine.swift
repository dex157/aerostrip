import CoreGraphics
import Foundation

/// One window to capture for the strip: its expected size in points.
public struct WindowCaptureTarget: Equatable, Sendable {
    public let id: WindowID
    public let size: CGSize

    public init(id: WindowID, size: CGSize) {
        self.id = id
        self.size = size
    }
}

public struct StripRenderWindow: Equatable, Sendable {
    public let id: WindowID
    public let pid: ProcessID
    public let frameAX: CGRect

    public init(id: WindowID, pid: ProcessID, frameAX: CGRect) {
        self.id = id
        self.pid = pid
        self.frameAX = frameAX
    }
}

public struct StripRenderStage: Equatable, Sendable {
    public let key: String
    public let badgeText: String
    public let windows: [StripRenderWindow]

    public init(key: String, badgeText: String, windows: [StripRenderWindow]) {
        self.key = key
        self.badgeText = badgeText
        self.windows = windows
    }
}

/// One presentation sample. Translation belongs to the wrapper, while the
/// projection acts on the previous slot's corners before translation.
public struct StripMotionOrigin: Equatable, Sendable {
    public let centerY: CGFloat
    public let projection: StripProjection

    package let velocity: CGFloat
    package var timeToContact: TimeInterval = 0
    package let pinnedSlot: SlotQuad?

    package init(pinnedSlot: SlotQuad, panelY: CGFloat, timeToContact: TimeInterval = 0) {
        velocity = 0
        self.timeToContact = timeToContact
        self.pinnedSlot = pinnedSlot
        let outer = pinnedSlot.onLeft ? pinnedSlot.leftBottomY + pinnedSlot.leftTopY
                                      : pinnedSlot.rightBottomY + pinnedSlot.rightTopY
        centerY = outer / 2 - panelY
        projection = .identity
    }

    public init(centerY: CGFloat, projection: StripProjection = .identity, velocity: CGFloat = 0) {
        self.velocity = velocity
        pinnedSlot = nil
        self.centerY = centerY
        self.projection = projection
    }
}

public struct StripRenderModel: Equatable, Sendable {
    public let stages: [StripRenderStage]
    public let areaAX: CGRect
    public let panelFrameAppKit: CGRect
    public let onLeft: Bool
    package var shiftPlan: StripShiftPlan?
    package var shiftOrigins: [String: StripMotionOrigin] = [:]
    /// Only the first render after a direct system selection brings this card in from above.
    package var dropInStageKey: String?

    public init(
        stages: [StripRenderStage],
        areaAX: CGRect,
        panelFrameAppKit: CGRect,
        onLeft: Bool
    ) {
        self.stages = stages
        self.areaAX = areaAX
        self.panelFrameAppKit = panelFrameAppKit
        self.onLeft = onLeft
    }
}

public protocol WorkspaceSettingsProvider: AnyObject {
    var stripShadowsEnabled: Bool { get }
    var stripAnimationsEnabled: Bool { get }
}
