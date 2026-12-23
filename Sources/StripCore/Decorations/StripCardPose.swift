import CoreGraphics

/// How a card and its decorations are placed at one moment.
struct StripCardPose: Sendable {
    /// Vertical distance from the card's resting place.
    let offsetY: CGFloat
    let projection: StripProjection
    /// Scale of the decoration group: the icons, the badges and the stage letter.
    let decorationScale: CGFloat
    /// In the decoration group's coordinates.
    let anchors: StripDecorationAnchors

    /// X of the center of a letter or an icon's picture, `width` wide in the group's coordinates. On every card their
    /// outer sides are on one vertical line: a little past the cards, but inside the visible part of the panel.
    func edgeX(width: CGFloat, in panel: StripPanelGeometry) -> CGFloat {
        let area = panel.decorationArea
        let side = anchors.topCorner.x * decorationScale, overhang = 4 * panel.iconScale, half = width * decorationScale / 2
        let center = anchors.onLeft ? side - overhang + half : side + overhang - half
        return min(max(center, area.lowerBound + half), area.upperBound - half) / decorationScale
    }

    /// A rectangle of the decoration group in panel coordinates.
    func panelFrame(of rect: CGRect) -> CGRect {
        rect.applying(CGAffineTransform(scaleX: decorationScale, y: decorationScale)).offsetBy(dx: 0, dy: offsetY)
    }
}

extension StripTrack<StripCardPose> {
    /// `startScale` is the scale of the decoration group when the shift began.
    init(_ slot: StripSlotLayout, at index: Int, timeline: StripShiftTimeline, shift: StripSlotShift?, startScale: CGFloat?) {
        func pose(offsetY: CGFloat, projection: StripProjection, scale: CGFloat) -> StripCardPose {
            let anchors = StripDecorationAnchors(slot: slot.geometry, content: slot.unionRect, projection: projection, scale: scale)
            return StripCardPose(offsetY: offsetY, projection: projection, decorationScale: scale, anchors: anchors)
        }
        let scale = slot.geometry.decorationScale
        let plan = timeline.plan
        let start = plan == nil ? scale : startScale ?? scale
        // A linked card can move even if its own target did not change.
        let moving = timeline.times.map { time in
            let remaining = plan?.remaining(at: time, index: index) ?? 0
            return pose(offsetY: plan?.offset(at: time, index: index) ?? 0,
                        projection: shift?.projection(at: time, remaining: remaining) ?? .identity,
                        scale: scale + (start - scale) * remaining)
        }
        self.init(moving: moving, resting: pose(offsetY: 0, projection: .identity, scale: scale), times: timeline.delays)
    }
}
